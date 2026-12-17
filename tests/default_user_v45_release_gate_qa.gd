extends SceneTree

## Disposable-profile acceptance. Seed, materials and the starting position are fixtures;
## the root, slot writer, surrounding terrain, touches, consent, and cold reader are real.
const SEED := 38157
const OTHER_SEED := 11
const TARGET := 12
const DEV := "dev_0"
const SHAPE := Vector2i(512, 256)
const Up := preload("res://systems/progress/depot_line_upgrade.gd")
const ROLES := [SaveManager.SAVE, SaveManager.BACKUP, SaveManager.PREVIOUS,
	Up.FLOOR, Up.SWEEPER_FLOOR, Up.FIELD_FLOOR, Up.FIELD_INTENT]
const WITNESS := "user://qa_default_v45_disposable.json"
var game: GameRoot
var passed := 0
var failed := 0


func _init() -> void:
	call_deferred("_run")


func _check(label: String, ok: bool) -> bool:
	print("  [PASS] " if ok else "  [FAIL] ", label)
	passed += int(ok)
	failed += int(not ok)
	return ok


func _done() -> void:
	if is_instance_valid(game):
		game.free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))


func _absolute(path: String) -> String:
	return path.replace("\\", "/").simplify_path().trim_suffix("/").to_lower()


func _isolated() -> bool:
	var marker := OS.get_environment("SCRAP45_DEFAULT_QA_ROOT")
	if marker.is_empty() or OS.get_name() != "Windows":
		return false
	var expected := _absolute(marker)
	if not expected.get_file().begins_with("v45-default-user-qa-") or not DirAccess.dir_exists_absolute(expected):
		return false
	for key in ["APPDATA", "LOCALAPPDATA", "USERPROFILE", "HOME", "TEMP", "TMP"]:
		if _absolute(OS.get_environment(key)) != expected:
			return false
	var actual := _absolute(OS.get_user_data_dir())
	return not actual.is_empty() and actual.begins_with(expected + "/") \
		and actual == _absolute(ProjectSettings.globalize_path("user://")) \
		and SaveManager.directory == "user://" and not SaveManager.is_test_directory()


func _file_sha(path: String) -> String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "-"


func _roles(folder: String) -> Dictionary:
	var result := {}
	for name in ROLES:
		result[name] = _file_sha(folder.path_join(name))
	return result


func _untouched(old: Dictionary, other: Dictionary) -> bool:
	return _roles("user://") == old and _roles("user://slot_2") == other


func _cross(sim: Simulation, dir: Vector2, target: int) -> bool:
	sim.submit({"type": &"set_move_input", "payload": {"direction": dir}})
	var seen := 0
	for event in sim.advance_to(sim.state.tick + 7):
		if event.type == &"road_crossed" and event.payload.level_id == target:
			seen += 1
	sim.reset_move_input()
	return seen == 1 and sim.state.level_id == target


func _tap(local: Vector2) -> void:
	for down in [true, false]:
		var touch := InputEventScreenTouch.new()
		touch.index = 0
		touch.position = game._hud.get_transform() * local
		touch.pressed = down
		game._input(touch)


func _open_field_button() -> void:
	game._open_workshop(7)
	await process_frame
	var panel = game._workshop
	panel.tap(panel._origin() + Vector2(250, 103))
	await process_frame


func _preview(sim: Simulation) -> bool:
	await _open_field_button()
	if not game._hud.is_zone_atlas_open():
		return false
	var atlas = game._hud._atlas
	_tap(atlas.projection.project(Vector2(game._geo.district(TARGET).get_center())))
	# Freeze simulation stepping so the test measures acceptance, not machine load.
	# Pump the same continuation GameRoot._process uses while its atlas is open.
	for _i in 600:
		if game._sweeper_preview.get("phase") != &"pending":
			break
		game._apply_field_sweep_preview(sim.pump_field_sweep_quote())
		if _i % 8 == 0:
			await process_frame
	await process_frame
	return atlas.zone_region() == TARGET and atlas._zone_phase == &"field_dispatch_ready" \
		and atlas.zone_name() == ConfigLoader.load_level_list()[TARGET - 1].name \
		and atlas._zone_receipt.contains("1 号存档") and atlas._zone_receipt.contains("备份") \
		and atlas._zone_receipt.contains("v45") and atlas.button(&"zone_confirm").has_area()


func _floor() -> Dictionary:
	var stamp := Up.state("user://", 1, Up.FIELD_SCHEMA)
	return stamp.get("marker", {}) if stamp.get("kind") == &"floor" else {}


func _run() -> void:
	# This assertion MUST precede all SaveManager operations and scene creation.
	if not _check("strict isolated normal user://; never the real user's appdata", _isolated()):
		await _done()
		return
	var args := OS.get_cmdline_user_args()
	if not _check("one known phase only; no debug test-directory flags",
			args.size() == 1 and args[0] in ["--closed", "--produce", "--resume"]):
		await _done()
		return
	game = load("res://scenes/game/game.tscn").instantiate() as GameRoot
	root.add_child(game)
	game.set_process(false)
	game._audio_enabled = false
	game._vibration_enabled = false
	if not _check("real GameRoot boot opens normal slot picker, retains default namespace",
			game._slots.visible and SaveManager.directory == "user://" and not SaveManager.is_test_directory()):
		await _done()
		return
	if args[0] == "--resume":
		await _resume()
	else:
		await _produce(args[0] == "--closed")
	await _done()


func _produce(closed: bool) -> void:
	if not _check("unique profile owns only empty synthetic slots",
			not FileAccess.file_exists(WITNESS) and SaveManager.slots().all(func(row): return row.status == "empty")):
		return
	var sentinel := SaveManager.start_slot(2, "new", OTHER_SEED, 4, SHAPE)
	if not _check("second slot controls unintended writes", sentinel.ok):
		return
	var other := _roles("user://slot_2")
	var normal := SaveManager.start_slot(1, "new", SEED, 4, SHAPE)
	if not _check("plain opt-out game creates and writes v42 only",
			normal.ok and normal.simulation.storage_schema() == 42 and _floor().is_empty()):
		return
	var sim: Simulation = normal.simulation
	sim.state.robot.pos = Vector2(19.5, 63.5)
	if not _check("live drive to district 12 and back before authorizing remote work",
			_cross(sim, Vector2.DOWN, TARGET) and _cross(sim, Vector2.UP, 1)):
		return
	sim.state.robot.pos = sim.state.facilities.values()[0].pos
	sim.state.add_materials({"metal": 6, "plastic": 4})
	if not _check("ordinary craft and confirmed v42 save with a real main and backup",
			sim.submit({"type": &"craft_device"}).ok and SaveManager.save(sim)
			and sim.snapshot().journal.entries.has("device_crafted") and _file_sha(SaveManager.path(SaveManager.BACKUP)) != "-"):
		return
	game._start_session(sim)
	await process_frame
	var old := _roles("user://")
	var cap := SaveManager.field_sweep_capability(sim)
	if closed:
		await _open_field_button()
		var direct := SaveManager.commit_field_sweep(sim, {"quote_id": "0".repeat(64)})
		_check("unreleased gate: unchanged normal v42, no active field button or transaction",
			not cap.ok and cap.code == &"runtime_unavailable" and not game._hud.is_zone_atlas_open()
			and not direct.ok and not is_same(sim.query({"kind": &"industry"}).get("field_sweep_available"), true)
			and _untouched(old, other) and sim.storage_schema() == 42 and _floor().is_empty())
		return
	var shadow := Simulation.new()
	if not _check("release gate offers this active real-namespace slot, not a loaded shadow",
			cap.ok and cap.slot == 1 and cap.schema == 42 and cap.requires_upgrade
			and SaveManager.load_into(shadow) and not SaveManager.field_sweep_capability(shadow).ok
			and SaveManager.owns_active_session(sim)):
		return
	if not _check("named district, route and explicit slot-and-backup consent before touching disk",
			await _preview(sim) and _untouched(old, other) and sim.storage_schema() == 42):
		return
	game._hud.zone_confirm_requested.emit(game._sweeper_request)
	if not _check("a bare confirm signal is not a consumed player touch",
			game._hud.is_zone_atlas_open() and _untouched(old, other)):
		return
	game._exit_overlay()
	await process_frame
	if not _check("back cancels without floor, intent, or any new save",
			not game._hud.is_zone_atlas_open() and _untouched(old, other) and _floor().is_empty()):
		return
	if not _check("fresh consent still names the same district and slot", await _preview(sim)):
		return
	var consent: String = game._sweeper_preview.payload.quote_id
	_tap(game._hud._atlas.button(&"zone_confirm").get_center())
	await process_frame
	var stamp := _floor()
	var disk := SaveManager._read(1, SaveManager.SAVE)
	if not _check("one real touch promotes only active slot, copies valid v45 protocol 3 to both roles",
			sim.storage_schema() == 45 and not stamp.is_empty() and disk.get("schema_version") == 45
			and disk.get("field_sweeps", {}).get("version") == 3
			and FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) == FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP))
			and _roles("user://slot_2") == other and not game._hud.is_zone_atlas_open()):
		return
	var field: Dictionary = disk.field_sweeps
	if not _check("one exact cross-district physical owner and durable consent, no in-place clone",
			field.assignments.size() == 1 and field.assignments[0].consent == consent and field.assignments[0].home == TARGET
			and field.jobs.is_empty() and sim.state.devices.is_empty() and sim._sweeper_transit.contains(DEV)):
		return
	var archive := "user://".path_join(Up.FIELD_PREIMAGE + str(stamp.nonce))
	var backup_ok := DirAccess.dir_exists_absolute(archive)
	for name in [SaveManager.SAVE, SaveManager.BACKUP, SaveManager.PREVIOUS, Up.FLOOR, Up.SWEEPER_FLOOR]:
		backup_ok = backup_ok and old[name] == _file_sha(archive.path_join(name))
	if not _check("dedicated archive matches every pre-upgrade role, including absent roles", backup_ok):
		return
	var witness := FileAccess.open(WITNESS, FileAccess.WRITE)
	if _check("isolated cold-process handoff only", witness != null):
		witness.store_string(JSON.stringify({"slot": _roles("user://"), "other": other,
			"consent": consent, "archive": archive, "old": old}))
		witness.close()


func _resume() -> void:
	var witness = JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
	if not _check("new OS process sees same isolated bytes and unchanged sentinel before reading",
			witness is Dictionary and _untouched(witness.get("slot", {}), witness.get("other", {}))):
		return
	var opened := SaveManager.start_slot(1, "continue")
	if not _check("normal cold slot reader binds exact v45 transfer and original consent", opened.ok):
		return
	var sim: Simulation = opened.simulation
	game._start_session(sim)
	var field = sim.snapshot().get("field_sweeps", {})
	if not _check("cold scene one traveler and one assignment, not a local clone",
			sim.storage_schema() == 45 and field.get("version") == 3 and sim.state.devices.is_empty()
			and sim._sweeper_transit.contains(DEV) and field.assignments.size() == 1
			and field.assignments[0].consent == witness.consent and field.assignments[0].home == TARGET):
		return
	var steps := 0
	var arrivals := 0
	var receipts := 0
	while steps < 2400 and receipts == 0:
		for event in sim.advance_to(sim.state.tick + 1):
			arrivals += int(event.type == &"sweeper_arrived")
			if event.type == &"field_sweeper_unloaded" and event.payload.level_id == TARGET:
				receipts += 1
		steps += 1
	_check("cold continuation carries out real work in the named district",
			arrivals == 1 and receipts == 1 and not sim._sweeper_transit.contains(DEV)
			and _roles("user://slot_2") == witness.other
			and witness.old[SaveManager.SAVE] == _file_sha(str(witness.archive).path_join(SaveManager.SAVE)))
