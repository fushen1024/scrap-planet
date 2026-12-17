extends SceneTree

## BM 07.2. Only the disposable instrumented copy calls _checkpoint.
## No hooks in the actual game, no engine termination or OS process lookup from this script.
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const START := 1700000000
const S := SaveManager.SAVE
const B := SaveManager.BACKUP
const T := SaveManager.TEMP
const A := SaveManager.PREVIOUS
const FILES := [S, B, T, A]
const LABELS := ["verified", "moved", "installed"]
const POT := {"broken_chair": 1}
const YIELD := {"metal": 1, "organic": 1}
var profile := ""
var nonce := ""
var phase := ""
var test_dir := ""
var mode := ""
var wanted := {}
var job: Settlement
var generation := 0
var hit := false


func _init() -> void:
	nonce = OS.get_environment("BM_NONCE")
	phase = OS.get_environment("BM_PHASE")
	mode = OS.get_environment("BM_MODE")
	profile = OS.get_environment("APPDATA").replace("\\", "/").simplify_path()
	var app := ProjectSettings.globalize_path("user://").simplify_path().trim_suffix("/")
	var project := ProjectSettings.globalize_path("res://").simplify_path().trim_suffix("/")
	if OS.get_name() != "Windows" or nonce.length() != 64 or not nonce.is_valid_hex_number(false) \
			or profile.get_file() != "bm-" + nonce or not profile.get_base_dir().get_file().begins_with("bm-proof-") \
			or project.get_base_dir() != profile.get_base_dir() or project.get_file() != ("stage" if mode == "arm" else "clean") \
			or app != profile.path_join("Godot/app_userdata/废物星球") or WorldState.SCHEMA_VERSION != 40 \
			or mode not in ["control", "arm", "cold"] or (mode != "control" and phase not in LABELS):
		quit(21)
		return
	SaveManager.use_test_directory()
	if mode == "cold":
		# Never use an absolute save path or an arbitrary slot supplied by the caller.
		var leaf := OS.get_environment("BM_PREVIOUS_LEAF")
		var parts := leaf.split("-")
		if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int() \
				or str(int(parts[0])) + "-" + str(int(parts[1])) != leaf or leaf.contains("/") \
				or int(parts[0]) <= 0 or int(parts[1]) <= 0 or not DirAccess.dir_exists_absolute(app.path_join("tests").path_join(leaf)):
			quit(22)
			return
		SaveManager.directory = "user://tests/" + leaf
	test_dir = ProjectSettings.globalize_path(SaveManager.directory).simplify_path()
	if not SaveManager.is_test_directory() or test_dir.get_base_dir() != app.path_join("tests") \
			or not SaveManager.set_test_time(START) or not _run():
		print("BM FAIL ", mode, " ", phase)
		quit(23)
		return
	print("BM OK ", mode, " ", phase)
	quit(0)


func _run() -> bool:
	if mode == "control":
		if not _seed() or not _copy("before"):
			return false
	else:
		wanted = JSON.parse_string(OS.get_environment("BM_EXPECTED"))
		if mode == "arm":
			return _arm()
		if _fingerprints() != wanted:
			return false
	if not _copy("opened"):
		return false
	var already := phase == "installed"
	var result := _settle(START + 3)
	if not _valid(result, 0 if already else 3, 0 if already else 1) or not _copy("settled"):
		return false
	var world := _world(result.simulation)
	var first: Dictionary = result.report
	var same := _settle(START + 3)
	if not _valid(same, 0, 0) or _world(same.simulation) != world or not _copy("same"):
		return false
	var later := _settle(START + 4)
	if not _valid(later, 1, 0) or not _copy("later"):
		return false
	var summary := {"leaf":test_dir.get_file(), "world":world, "first":first, "same":same.report,
		"later":later.report, "next_world":_world(later.simulation), "balance":later.simulation.state.industry.coins}
	return _write("results.json", JSON.stringify(summary, "", true, true))


func _move(sim: Simulation, direction: Vector2) -> bool:
	if not sim.submit({"type":"set_move_input", "payload":{"direction":direction}}).ok:
		return false
	sim.advance_to(sim.state.tick + 1)
	return true


func _walk(sim: Simulation, goal: Vector2) -> bool:
	var begin := Vector2i(sim.state.robot.pos)
	var nav := sim.state.water.navigation_map(sim.map)
	var path := nav.find_path(begin, Vector2i(goal), false)
	if path.is_empty() and begin != Vector2i(goal):
		return false
	for cell in path:
		var point := Vector2(cell) + Vector2(0.5, 0.5)
		for i in 100:
			var delta: Vector2 = point - sim.state.robot.pos
			if delta.length() < 0.075:
				break
			if i == 99 or not _move(sim, (delta * 4.0).limit_length()):
				return false
	return _move(sim, Vector2.ZERO)


func _seed() -> bool:
	var old := SaveManager.start_slot(1, "new", 38157)
	if not old.ok:
		return false
	old.simulation.advance_to(13)
	if not SaveManager.save(old.simulation):
		return false
	var started := SaveManager.start_slot(1, "replace", 2024)
	if not started.ok:
		return false
	var sim: Simulation = started.simulation
	var w := sim.state
	var facility: Dictionary = w.facilities.values()[0]
	var goal := Vector2.ZERO
	var best := INF
	for waste in w.wastes.values():
		var distance: float = w.robot.pos.distance_to(waste.pos)
		if distance < best:
			best = distance
			goal = waste.pos
	if best == INF or not _walk(sim, goal) or not _walk(sim, facility.pos) or w.cargo != POT \
			or not SaveManager.save(sim):
		return false
	if not sim.submit({"type":"unload_cargo","payload":{"facility_id":facility.id}}).ok:
		return false
	sim.advance_to(w.tick + 1)
	print("BM O tick=",w.tick, " input=",facility.input, " job=",facility.job)
	return w.cargo.is_empty() and facility.input == POT and facility.job.get("remaining") == 59 \
		and facility.output.is_empty() and SaveManager.save(sim)


func _settle(now: int) -> Dictionary:
	if not SaveManager.set_test_time(now):
		return {}
	job = Settlement.new()
	var result := job.begin(1, now)
	for i in 100:
		if result.phase != &"running":
			return result
		if not result.report.is_empty() or not result.archive.is_empty() or result.simulation != null:
			return {}
		result = job.pump()
	return {}


func _valid(row: Dictionary, seconds: int, batches: int) -> bool:
	if row.get("phase") != &"done" or not row.ok or row.credited_seconds != seconds \
			or row.completed_ticks != seconds * 30 or not row.archive.is_empty() \
			or (seconds == 0 and not row.report.is_empty()) or row.report.get("processed", 0) != batches:
		return false
	var w: WorldState = row.simulation.state
	var f: Dictionary = w.facilities.values()[0]
	print("BM loaded ", w.tick, " elapsed=",seconds, " processed=",batches, " output=",f.output)
	for ledger in [w.materials, w.industry.products, w.cargo, f.input, f.output]:
		for amount in ledger.values():
			if amount < 0:
				return false
	return w.world_seed == 2024 and w.industry.coins == 0 and w.cargo.is_empty() and w.materials.is_empty() \
		and w.industry.products.is_empty() and f.output == YIELD and f.input.is_empty() and f.job.is_empty()


func _world(sim: Simulation) -> String:
	return JSON.stringify(sim.snapshot(), "", true, true).sha256_text()


func _fingerprints() -> Dictionary:
	var d := DirAccess.open(test_dir)
	if not d:
		return {}
	d.include_hidden = true
	if not d.get_directories().is_empty():
		return {}
	var seen := {}
	for k in d.get_files():
		if k not in FILES or d.is_link(k):
			return {}
		seen[k] = FileAccess.get_sha256(test_dir.path_join(k))
	return seen


func _copy(label: String) -> bool:
	var path := profile.path_join(label)
	var seen := _fingerprints()
	if seen.is_empty() or DirAccess.make_dir_absolute(path) != OK:
		return false
	for k in seen:
		if DirAccess.copy_absolute(test_dir.path_join(k), path.path_join(k)) != OK \
				or FileAccess.get_sha256(path.path_join(k)) != seen[k]:
			return false
	return true


func _write(label: String, value: String) -> bool:
	var path := profile.path_join(label)
	if FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path):
		return false
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file or not file.store_string(value):
		return false
	file.flush()
	var correct := file.get_error() == OK
	file.close()
	return correct and FileAccess.get_file_as_string(path) == value


func _arm() -> bool:
	for name in [S, B, A]:
		if DirAccess.copy_absolute(profile.path_join("source").path_join(name), test_dir.path_join(name)) != OK:
			return false
	if _fingerprints() != JSON.parse_string(OS.get_environment("BM_BEFORE")) or not _copy("before"):
		return false
	generation = SaveManager.current_generation()
	Engine.set_meta(&"bm_watch", Callable(self, "_checkpoint"))
	_settle(START + 3)
	Engine.remove_meta(&"bm_watch")
	# The controller did not intervene. This trial is invalid, including a self-timeout.
	return false


func _checkpoint(boundary: String) -> void:
	if mode != "arm" or hit or phase != boundary:
		return
	hit = true
	var row := job.progress()
	var installed := boundary == "installed"
	var committed := 1 if installed else 0
	if row.phase != &"running" or row.simulation != null or not row.archive.is_empty() or not row.report.is_empty() \
			or generation != SaveManager.current_generation() or SaveManager._active_owner != 0 \
			or SaveManager.active_slot != 1 or _fingerprints() != wanted or SaveManager._writes.get(1, 0) != committed:
		return
	if installed:
		if not SaveManager._verified(1, S):
			return
		var checked: Dictionary = SaveManager._checked[SaveManager.path(S)]
		if checked.digest != wanted[S] or checked.wall != START + 3 or checked.saved_at != START + 3:
			return
	var receipt := {"domain":"BM-fault-v1", "nonce":nonce, "phase":phase, "pid":OS.get_process_id(),
		"tests":test_dir, "project":ProjectSettings.globalize_path("res://").simplify_path().trim_suffix("/"),
		"files":wanted, "generation":generation, "writes":committed, "status":"running-no-publish",
		"writer":FileAccess.get_sha256("res://systems/progress/save_manager.gd")}
	var raw := JSON.stringify(receipt, "", true, true)
	if not _write("ready.json",raw) or not _write("sealed",nonce + ":" + raw.sha256_text()):
		return
	# Bounded voluntary pause only. No live handle is held on the test save files.
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < 60000:
		if FileAccess.file_exists(profile.path_join("let-exit")):
			break
		OS.delay_msec(20)
