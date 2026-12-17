extends SceneTree
# Disposable BG proof. No hooks in SaveManager, no discovery or backing-up from a sidecar.
const Settle := preload("res://systems/progress/offline_settlement.gd")
const Codec := preload("res://systems/progress/save_codec.gd")
const S := SaveManager.SAVE
const B := SaveManager.BACKUP
const T := SaveManager.TEMP
const A := SaveManager.PREVIOUS
const WHEN := 1700000000
const PAY := "prior.bin"
const META := "witness.json"
const MARK := "complete.sha256"
const ROOT_LABEL := "bg-proof-"
var home := ""
var lane := ""
var guard: Dictionary = {}
var receipt := PackedByteArray()
var marker := PackedByteArray()
var box := ""
var test := ""

func _init() -> void:
	home = OS.get_environment("APPDATA").replace("\\", "/").simplify_path()
	lane = OS.get_environment("BG_LANE")
	var mode := OS.get_environment("BG_MODE")
	var root := ProjectSettings.globalize_path("res://").simplify_path().trim_suffix("/")
	if OS.get_name() != "Windows" or not home.get_file().begins_with("run-") \
			or not home.get_base_dir().get_file().begins_with(ROOT_LABEL) or root != home.get_base_dir().path_join("g") \
			or not ProjectSettings.globalize_path("user://").simplify_path().begins_with(home + "/") \
			or lane not in ["alternate", "ordinary"] or WorldState.SCHEMA_VERSION != 39:
		quit(41)
		return
	var ok := _dispatch(mode)
	print("BG ", lane, " ", mode, " ", "PASS" if ok else "FAIL", " pid=", OS.get_process_id())
	quit(0 if ok else 42)

func _fresh() -> bool:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory() or not SaveManager.set_test_time(WHEN):
		return false
	test = ProjectSettings.globalize_path(SaveManager.directory)
	if not test.begins_with(home + "/"):
		return false
	print("SANDBOX ", test.get_file())
	return true

func _dispatch(mode: String) -> bool:
	if mode == "control":
		return _fresh() and _control()
	# This receipt is pinned OUTSIDE the game and the rescue directory before the denied transaction.
	# Never reconstruct pins from the candidate, from a sidecar, or by choosing the highest tick.
	var raw := OS.get_environment("BG_WITNESS")
	if raw.is_empty():
		return false
	guard = JSON.parse_string(raw)
	if guard.size() != 9 or guard.protocol != 1 or guard.slot != 1 or guard.domain != "BG-EXPERIMENT" \
			or guard.lane != lane or guard.nonce.length() != 32 or not guard.nonce.is_valid_hex_number(false):
		return false
	receipt = raw.to_utf8_buffer()
	marker = raw.sha256_text().to_utf8_buffer()
	box = "bg-" + guard.nonce
	if mode == "negatives":
		return _negative()
	if not _fresh() or not _clone(home.path_join("input"), test):
		return false
	match mode:
		"preserve":
			return _preserve()
		"deny":
			return _deny()
		"recover":
			var gen := SaveManager.current_generation()
			return _recover(2) and not _recover(2) and gen == SaveManager.current_generation() \
				and SaveManager.active_slot == 1 and _post(true)
		"cold":
			return _cold()
		"measure":
			return _measure()
	return false

func _listing(root: String, files: Array, folders: Array) -> bool:
	var d := DirAccess.open(root)
	if not d:
		return false
	d.include_hidden = true
	var here := Array(d.get_files())
	var sub := Array(d.get_directories())
	if here.size() != files.size() or sub.size() != folders.size():
		return false
	for k in files:
		if not here.has(k) or d.is_link(k):
			return false
	for k in folders:
		if not sub.has(k) or d.is_link(k):
			return false
	return true

# Input cloning is for this controller's newly created isolated fixtures only.
func _clone(src: String, dst: String) -> bool:
	var d := DirAccess.open(src)
	if not d or not _listing(dst, [], []):
		return false
	d.include_hidden = true
	for k in d.get_files():
		if d.is_link(k) or DirAccess.copy_absolute(src.path_join(k), dst.path_join(k)) != OK:
			return false
	for k in d.get_directories():
		if d.is_link(k) or DirAccess.make_dir_absolute(dst.path_join(k)) != OK or not _clone(src.path_join(k), dst.path_join(k)):
			return false
	return true

func _settle(slot: int, now: int) -> Dictionary:
	if not SaveManager.set_test_time(now):
		return {}
	var job := Settle.new()
	var r := job.begin(slot, now)
	for i in 64:
		if r.phase != &"running":
			break
		if r.simulation != null or not r.archive.is_empty() or not r.report.is_empty():
			return {}
		r = job.pump()
	return r

func _control() -> bool:
	var old := SaveManager.start_slot(1, "new", 38157)
	if not old.ok:
		return false
	old.simulation.advance_to(13)
	if not SaveManager.save(old.simulation):
		return false
	var newer := SaveManager.start_slot(1, "replace", 2024)
	if not newer.ok:
		return false
	if lane == "ordinary":
		newer.simulation.advance_to(27)
		if not SaveManager.save(newer.simulation):
			return false
	var before := home.path_join("before")
	if not _listing(test, [S, B, A], []) or DirAccess.make_dir_absolute(before) != OK or not _clone(test, before):
		return false
	var r := _settle(1, WHEN + 3)
	return r.get("phase") == &"done" and r.credited_seconds == 3 and r.completed_ticks == 90 \
		and r.archive.is_empty() and r.simulation.state.tick == (90 if lane == "alternate" else 117) \
		and _listing(test, [S, B, A], [])

func _valid(raw: PackedByteArray) -> bool:
	var parser := JSON.new()
	if raw.is_empty() or parser.parse(raw.get_string_from_utf8()) != OK or not parser.data is Dictionary:
		return false
	var row: Dictionary = parser.data
	return not Codec.unknown_version(row) and Codec.valid_checkpoint(row) \
		and row.get("schema_version") == 39 and Simulation.new().restore(row).ok

func _matches(raw: PackedByteArray, pin: Dictionary) -> bool:
	var h := HashingContext.new()
	return raw.size() == pin.size_bytes and h.start(HashingContext.HASH_SHA256) == OK \
		and h.update(raw) == OK and h.finish().hex_encode() == pin.sha256 and _valid(raw)

func _safe(path: String, item: Dictionary) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var f := FileAccess.open(path, FileAccess.READ)
	if not f or f.get_length() != item.size_bytes or f.get_length() < 1 or f.get_length() > 262144:
		return false
	var raw := f.get_buffer(f.get_length())
	f.close()
	if not _matches(raw, item):
		return false
	var row: Dictionary = JSON.parse_string(raw.get_string_from_utf8())
	return row.world_seed == item.seed and row.schema_version == item.schema and row.tick == item.tick \
		and row.saved_at == item.saved_at and row.last_wall_time == item.wall and FileAccess.get_sha256(path) == item.sha256

func _put(path: String, bytes: PackedByteArray) -> bool:
	# No no-replace primitive assumed. Only single-writer proof inside a directory just created by this process.
	if bytes.is_empty() or FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path):
		return false
	var f := FileAccess.open(path, FileAccess.WRITE)
	if not f or not f.store_buffer(bytes):
		return false
	f.flush()
	var err := f.get_error()
	f.close()
	return err == OK and FileAccess.get_file_as_bytes(path) == bytes

func _same(path: String, wanted: PackedByteArray) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	return f != null and f.get_length() == wanted.size() and f.get_buffer(wanted.size()) == wanted

func _rescue() -> bool:
	var r := test.path_join(box)
	return _listing(r, [PAY, META, MARK], []) and _same(r.path_join(META), receipt) \
		and _same(r.path_join(MARK), marker) and _safe(r.path_join(PAY), guard.P)

func _base() -> bool:
	return SaveManager.active_slot == 1 and not SaveManager.recovered \
		and _safe(test.path_join(S), guard.O) and _safe(test.path_join(A), guard.A)

func _before(staged: bool) -> bool:
	return _listing(test, [S, B, A], [box] if staged else []) and _base() \
		and _safe(test.path_join(B), guard.P) and (not staged or _rescue())

func _preserve() -> bool:
	var d := DirAccess.open(test)
	var r := test.path_join(box)
	var gen := SaveManager.current_generation()
	var rev := SaveManager._revision(1)
	if not d or rev.is_empty() or not _before(false) or d.make_dir(box) != OK or d.is_link(box) or not _listing(r, [], []):
		return false
	var bytes := FileAccess.get_file_as_bytes(test.path_join(B))
	if not _matches(bytes, guard.P) or not _put(r.path_join(PAY), bytes) or not _safe(r.path_join(PAY), guard.P) \
			or not _put(r.path_join(META), receipt) or not _put(r.path_join(MARK), marker):
		return false
	return _before(true) and rev == SaveManager._revision(1) and gen == SaveManager.current_generation()

func _post(exported: bool) -> bool:
	var dirs := [box, "slot_2"] if exported else [box]
	return _listing(test, [S, T, A], dirs) and _base() and _safe(test.path_join(T), guard.N) and _rescue() \
		and (not exported or (_listing(test.path_join("slot_2"), [S], []) and _safe(test.path_join("slot_2").path_join(S), guard.P)))

func _deny() -> bool:
	var gen := SaveManager.current_generation()
	var rev := SaveManager._revision(1)
	if rev.is_empty() or not _before(true) or rev != SaveManager._revision(1):
		return false
	var hold := FileAccess.open(SaveManager.path(S), FileAccess.READ)
	if not hold:
		return false
	var row := _settle(1, WHEN + 3)
	hold.close()
	print("DENIAL ", row.get("phase"), " ", row.get("code"), " no_candidate=", row.get("simulation") == null, " report=", row.get("report"), " archive=", row.get("archive"))
	return row.get("phase") == &"failed" and row.code == &"commit_failed" and row.simulation == null \
		and row.report.is_empty() and row.archive.is_empty() and SaveManager.current_generation() == gen \
		and rev != SaveManager._revision(1) and _post(false)

# Export into a separate sacrificial empty test slot only; no repaired B or implicit opening.
func _recover(selected: int) -> bool:
	if selected != 2 or not SaveManager.is_test_directory() or SaveManager._active_owner != 0 \
			or not SaveManager._pause.is_empty() or guard.P.wall != WHEN or not _post(false):
		return false
	var rows := SaveManager.slots()
	if rows[0].status != "ready" or rows[1].status != "empty":
		return false
	var rev := SaveManager._revision(1)
	var gen := SaveManager.current_generation()
	var raw := FileAccess.get_file_as_bytes(test.path_join(box).path_join(PAY))
	if rev.is_empty() or not _matches(raw, guard.P) or not _post(false) or rev != SaveManager._revision(1) or gen != SaveManager.current_generation():
		return false
	var root := DirAccess.open(test)
	var dst := test.path_join("slot_2")
	if not root or root.make_dir("slot_2") != OK or root.is_link("slot_2") or not _listing(dst, [], []):
		return false
	return _put(dst.path_join(S), raw) and _post(true) and rev == SaveManager._revision(1) and gen == SaveManager.current_generation()

func _cold() -> bool:
	if not _post(true):
		return false
	for slot in [1, 2]:
		var wanted: Dictionary = guard.O if slot == 1 else guard.P
		var row := _settle(slot, WHEN)
		if row.get("phase") != &"done" or row.credited_seconds != 0 or row.completed_ticks != 0 \
				or not row.archive.is_empty() or not row.report.is_empty() or SaveManager.recovered \
				or row.simulation.state.world_seed != wanted.seed or row.simulation.state.tick != wanted.tick \
				or SaveManager.active_slot != slot:
			return false
		print("COLD slot=", slot, " seed=", row.simulation.state.world_seed, " tick=", row.simulation.state.tick, " credited=0")
	return _safe(test.path_join(S), guard.O) and _safe(test.path_join(T), guard.N) and _safe(test.path_join(A), guard.A) \
		and _rescue() and _safe(test.path_join("slot_2").path_join(S), guard.P) and _listing(test, [S, T, A], [box, "slot_2"])

func _negative() -> bool:
	var root := home.path_join("input")
	var d := DirAccess.open(root)
	if not d or d.get_directories().size() == 0:
		return false
	for label in d.get_directories():
		if not _fresh() or not _clone(root.path_join(label), test):
			return false
		var generation := SaveManager.current_generation()
		if label == "hot_session" and not SaveManager.start_slot(1, "continue").ok:
			return false
		if label == "hot_session":
			generation = SaveManager.current_generation()
		if label == "missing_anchor":
			receipt = PackedByteArray()
		if label == "rescue_future_protocol":
			var altered: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(test.path_join(box).path_join(META)))
			if altered.protocol != 2 or not _safe(test.path_join(box).path_join(PAY), guard.P):
				return false
		elif label in ["rescue_future_child", "rescue_future_outer"]:
			var bytes := FileAccess.get_file_as_bytes(test.path_join(box).path_join(PAY))
			var parsed: Dictionary = JSON.parse_string(bytes.get_string_from_utf8())
			if not Codec.unknown_version(parsed) or _valid(bytes):
				return false
		var selection := 1 if label == "source_selected" else (0 if label == "no_selection" else 2)
		if _recover(selection) or generation != SaveManager.current_generation() or SaveManager.active_slot != 1:
			return false
		if label == "missing_anchor":
			receipt = OS.get_environment("BG_WITNESS").to_utf8_buffer()
		var rows := SaveManager.slots()
		var locked := 0
		if label.begins_with("future_src_"):
			locked = 1
		if label.begins_with("future_dst_"):
			locked = 2
		if locked != 0 and (rows[locked - 1].status != "future" or SaveManager.prepare_continue(locked, WHEN).ok \
				or SaveManager.start_slot(locked, "continue").ok or SaveManager.start_slot(locked, "replace").ok):
			return false
		if label.begins_with("rescue_") and (rows[0].status != "ready" or rows[0].world_seed != guard.O.seed or rows[1].status != "empty"):
			return false
		print("REJECT ", label, " canonical=", rows[0].status, "/", rows[1].status, " lock=", locked)
	return true

func _measure() -> bool:
	var samples := []
	for i in 6:
		if i != 0 and (not _fresh() or not _clone(home.path_join("input"), test)):
			return false
		var start := Time.get_ticks_usec()
		if not _preserve():
			return false
		var elapsed := Time.get_ticks_usec() - start
		if i > 0:
			samples.append(elapsed)
	print("PREFLIGHT ", guard.P.size_bytes, " bytes usec(warm)=", JSON.stringify(samples))
	return true
