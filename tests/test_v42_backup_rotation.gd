extends SceneTree
## 合成旧轮换残件不改变正式读档、换档或下次写入。
const START := 1700000000
const ESCROW := "pre_rotation_00000000000000000000000000000000"
const OLD_MARK := "save_v1.rotate"
var passed := 0
var failed := 0
func _init() -> void:
	call_deferred("_run")
func ck(label: String, ok: bool) -> bool:
	print("[PASS] " if ok else "[FAIL] ", label)
	passed += int(ok)
	failed += int(not ok)
	return ok
func sha(path: String) -> String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "-"
func put(path: String, bytes: PackedByteArray) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	var ok := f.store_buffer(bytes)
	f.close()
	return ok
func _run() -> void:
	for label in ["plain", "replace", "restore", "gap", "corrupt_main", "only_escrow", "lock_main", "lock_temp"]:
		_case(label)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if passed == 40 and failed == 0 else 1)
func _case(label: String) -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		ck(label + " isolated profile", false)
		return
	var folder := SaveManager.directory
	var dir := DirAccess.open(folder)
	var first := SaveManager.start_slot(1, "new", 38157, ConfigLoader.GLOBAL_GENERATOR_VERSION, ConfigLoader.DEFAULT_WORLD_SIZE)
	if not ck(label + " creates canonical v42/gen3 test slot", first.ok and dir != null):
		return
	var sim: Simulation = first.simulation
	var primary := SaveManager.path(SaveManager.SAVE)
	var backup := SaveManager.path(SaveManager.BACKUP)
	var saved := SaveManager.path(SaveManager.TEMP)
	var the_archive := SaveManager.path(SaveManager.PREVIOUS)
	var legacy_marker := SaveManager.path(OLD_MARK)
	sim.state.add_materials({"metal":1})
	var set := SaveManager.set_test_time(START + 1) and SaveManager.save(sim)
	if label in ["replace", "restore"] and set:
		var swap := SaveManager.start_slot(1, "replace")
		set = swap.ok and SaveManager._read(1, SaveManager.BACKUP).get("world_seed") == 38157
		if label == "restore" and set:
			var peer: Simulation = swap.simulation
			peer.advance_to(60)
			set = SaveManager.set_test_time(START + 2) and SaveManager.save(peer)
			var reverted := SaveManager.start_slot(1, "restore") if set else {}
			set = reverted.get("ok", false) and SaveManager._read(1, SaveManager.BACKUP).get("tick") == 60 \
				and SaveManager._read(1, SaveManager.SAVE).get("tick") == 0
	var bytes := FileAccess.get_file_as_bytes(primary)
	var other := folder.path_join("slot_2")
	var canary := other.path_join(SaveManager.SAVE)
	var held := folder.path_join(ESCROW).path_join(SaveManager.BACKUP)
	var hold_bytes := bytes if label in ["gap", "corrupt_main", "only_escrow"] else bytes.slice(0, bytes.size() >> 1)
	set = set and dir.make_dir("slot_2") == OK and put(canary, bytes) \
		and dir.make_dir(ESCROW) == OK and put(held, hold_bytes) and put(legacy_marker, "partial\n".to_utf8_buffer())
	match label:
		"gap":
			set = set and dir.rename(SaveManager.SAVE, SaveManager.BACKUP) == OK and put(saved, bytes)
		"corrupt_main":
			set = set and put(primary, "{".to_utf8_buffer())
		"only_escrow":
			set = set and dir.remove(SaveManager.SAVE) == OK and dir.remove(SaveManager.BACKUP) == OK
	if not ck(label + " sets exact legitimate state plus a pre-existing interrupted artifact", set):
		return
	var archive_sha := sha(the_archive)
	var before := [sha(primary), sha(backup), sha(held), sha(legacy_marker)]
	var opened := SaveManager.start_slot(1, "continue")
	var read_ok: bool = not opened.ok if label == "only_escrow" else (opened.ok \
		and SaveManager.recovered == (label in ["gap", "corrupt_main"]))
	if label == "corrupt_main" and opened.ok:
		read_ok = read_ok and opened.simulation.state.material_count("metal") == 0
	if label == "gap" and opened.ok:
		read_ok = read_ok and opened.simulation.state.material_count("metal") == 1
	if not ck(label + " continue only considers canonical names, with read-only hashes",
			read_ok and before == [sha(primary), sha(backup), sha(held), sha(legacy_marker)]):
		return
	var committed := SaveManager.set_test_time(START + 3)
	var protected := true
	if OS.get_name() == "Windows" and label in ["lock_main", "lock_temp"] and committed:
		var lock_ready := label == "lock_main" or put(saved, "{}".to_utf8_buffer())
		var held_file := FileAccess.open(primary if label == "lock_main" else saved, FileAccess.READ) if lock_ready else null
		protected = held_file != null
		if held_file != null:
			var writer: Simulation = opened.simulation
			writer.state.add_materials({"plastic":1})
			protected = not SaveManager.save(writer) and before[0] == sha(primary) and before[1] == sha(backup) \
				and SaveManager._read(1, SaveManager.TEMP).get("last_wall_time") == START + 3
			held_file.close()
	if label == "only_escrow":
		committed = committed and SaveManager.start_slot(1, "new").ok
	else:
		committed = committed and SaveManager.save(opened.simulation)
	ck(label + " next normal write works without using or modifying interrupted files; actual lock denial preserves P", committed and protected)
	var expected_backup: String = before[1] if label in ["gap", "corrupt_main", "only_escrow"] else before[0]
	var folders := 0
	for name in dir.get_directories():
		if name.begins_with("pre_rotation_"):
			folders += 1
	ck(label + " exact original, no extra transient copy, normal rotated backup, previous/other slot unchanged",
		committed and sha(primary) != "-" and sha(backup) == expected_backup and FileAccess.get_file_as_bytes(held) == hold_bytes \
		and FileAccess.get_file_as_bytes(canary) == bytes and sha(the_archive) == archive_sha \
		and sha(legacy_marker) == before[3] and folders == 1)
