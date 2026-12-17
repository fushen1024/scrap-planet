extends SceneTree

## 07.2 合成仅备档可读时的手动归档：Windows 真锁，其他平台仅正常提交。
const START := 1700000000
const ACTION_SEED := 195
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

func put(path: String, data: PackedByteArray) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	var ok := f.store_buffer(data)
	f.close()
	return ok

func _run() -> void:
	if OS.get_name() != "Windows":
		print("非 Windows：不验证文件共享锁，只执行正式归档提交。")
	for action in ["replace", "restore"]:
		for primary in ["missing", "damaged"]:
			for boundary in (["control", "temp", "archive_temp"] if primary == "damaged" else ["control", "archive_temp"]):
				_case(action, primary, boundary)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if passed == 60 and failed == 0 else 1)

func _case(action: String, primary_shape: String, requested_boundary: String) -> void:
	SaveManager.use_test_directory()
	var boundary := requested_boundary if OS.get_name() == "Windows" else "control"
	var label := action + "/" + primary_shape + "/" + requested_boundary
	if not ck(label + " isolated synthetic slot only", SaveManager.is_test_directory()):
		return
	var first := SaveManager.start_slot(1, "new", 38157, ConfigLoader.GLOBAL_GENERATOR_VERSION, ConfigLoader.DEFAULT_WORLD_SIZE)
	if not first.ok:
		ck(label + " fixture initial slot", false)
		return
	var a_sim: Simulation = first.simulation
	a_sim.state.add_materials({"organic":11})
	var ready := SaveManager.set_test_time(START + 1) and SaveManager.save(a_sim)
	var current := SaveManager.start_slot(1, "replace", 790) if ready else {}
	if not current.get("ok", false):
		ck(label + " fixture archives the original world using actual replace", false)
		return
	var sim: Simulation = current.simulation
	sim.state.add_materials({"metal":2})
	ready = SaveManager.set_test_time(START + 2) and SaveManager.save(sim)
	sim.state.add_materials({"plastic":4})
	ready = ready and SaveManager.set_test_time(START + 3) and SaveManager.save(sim)
	var primary := SaveManager.path(SaveManager.SAVE)
	var backup := SaveManager.path(SaveManager.BACKUP)
	var archive := SaveManager.path(SaveManager.PREVIOUS)
	var staged := SaveManager.path(SaveManager.TEMP)
	var archive_stage := SaveManager.path(SaveManager.PREVIOUS + ".tmp")
	var selected: Array[String] = [primary, backup, archive]
	var o := sha(primary)
	var a := sha(archive)
	var source_o := FileAccess.get_file_as_bytes(primary)
	var original_archive := FileAccess.get_file_as_bytes(archive)
	var dir := DirAccess.open(SaveManager.directory)
	ready = ready and put(backup, source_o) and (dir.remove(SaveManager.SAVE) == OK if primary_shape == "missing"
		else put(primary, "{isolated-invalid-primary\n".to_utf8_buffer()))
	var d := sha(primary)
	var original := FileAccess.get_file_as_bytes(primary)
	var original_backup := FileAccess.get_file_as_bytes(backup)
	var other := SaveManager.directory.path_join("slot_2")
	var canary := other.path_join(SaveManager.SAVE)
	var other_ready := DirAccess.make_dir_absolute(other) == OK and put(canary, original_archive)
	var stranded := SaveManager.directory.path_join("pre_rotation_00000000000000000000000000000000")
	var orphan := stranded.path_join(SaveManager.PREVIOUS)
	var unread := original_archive.slice(0, original_archive.size() >> 1)
	other_ready = other_ready and DirAccess.make_dir_absolute(stranded) == OK and put(orphan, unread)
	if not ck(label + " only canonical backup O is readable, with old archive A and adjacent slot pinned",
			ready and other_ready and o != "-" and a != "-" and o != a and sha(backup) == o
			and SaveManager._read(1, SaveManager.SAVE).is_empty()
			and SaveManager._read(1, SaveManager.BACKUP).get("world_seed") == 790
			and SaveManager._read(1, SaveManager.PREVIOUS).get("world_seed") == 38157
			and SaveManager.slots()[0].status == "backup"):
		return
	var owner: int = SaveManager._active_owner
	var generation: int = SaveManager._generation
	var writes: int = SaveManager._writes[1]
	var hold: FileAccess = null
	var allowed := SaveManager.set_test_time(START + 4)
	if boundary in ["temp", "archive_temp"]:
		allowed = allowed and put(staged if boundary == "temp" else archive_stage, "{}".to_utf8_buffer())
	if boundary != "control" and allowed:
		var lock_path := staged if boundary == "temp" else archive_stage
		hold = FileAccess.open(lock_path, FileAccess.READ)
		allowed = hold != null
	if not ck(label + " preselected real file handle, without altering canonical inputs", allowed
			and FileAccess.get_file_as_bytes(primary) == original
			and FileAccess.get_file_as_bytes(backup) == original_backup
			and FileAccess.get_file_as_bytes(archive) == original_archive):
		return
	var result := SaveManager.start_slot(1, action, ACTION_SEED)
	var now: Array[String] = []
	for item in selected:
		now.append(sha(item))
	var temp_sha := sha(staged)
	var previous_temp_sha := sha(archive_stage)
	var temp_wall := int(SaveManager._read(1, SaveManager.TEMP).get("last_wall_time", 0))
	var owner_same := SaveManager._active_owner == owner and SaveManager._generation == generation
	var write_delta: int = SaveManager._writes[1] - writes
	var old_bytes_intact := sha(primary) == d and FileAccess.get_file_as_bytes(primary) == original \
		and FileAccess.get_file_as_bytes(backup) == original_backup and FileAccess.get_file_as_bytes(archive) == original_archive
	if hold != null:
		hold.close()
	print("ARCHIVE_CASE ", JSON.stringify({"action":action,"phase":boundary,"result":result.ok,
		"before":[d,o,a],"primary_shape":primary_shape,"after":now,"temp":temp_sha,"previous_tmp":previous_temp_sha,
		"staged_watermark":temp_wall,"owner_same":owner_same,"writes_added":write_delta}))
	if boundary == "control":
		var expected := ACTION_SEED if action == "replace" else 38157
		ck(label + " normal operation commits N then archives O without changing adjacent slot",
			result.ok and not owner_same and write_delta == 1 and now[0] != o and now[0] != "-"
			and now[1] == o and now[2] == o and temp_sha == "-" and previous_temp_sha == "-"
			and SaveManager._read(1, SaveManager.SAVE).get("world_seed") == expected
			and FileAccess.get_file_as_bytes(canary) == original_archive)
		var reopened := SaveManager.start_slot(1, "continue")
		ck(label + " canonical reopen keeps confirmed selected world", reopened.ok and reopened.simulation.state.world_seed == expected)
		ck(label + " archived O is exact; no stale copy read or removed, no new residuals",
			FileAccess.get_file_as_bytes(archive) == source_o and FileAccess.get_file_as_bytes(backup) == source_o
			and _unchanged_orphan(orphan, unread))
		return
	var real_boundary := previous_temp_sha == o and (temp_sha == "-" if boundary == "archive_temp"
		else (temp_sha != "-" and temp_wall == START + 4))
	ck(label + " forced requested post-staging rename was reached; failure emits no activation or write count",
		not result.ok and real_boundary and owner_same and write_delta == 0)
	ck(label + " failed operation retains the original canonical main, backup, and archive exact bytes",
		old_bytes_intact and FileAccess.get_file_as_bytes(canary) == original_archive and _unchanged_orphan(orphan, unread))
	var reopened := SaveManager.start_slot(1, "continue")
	var reverts_to_o: bool = reopened.ok and reopened.simulation.state.world_seed == 790 \
		and reopened.simulation.state.materials.get("metal", 0) == 2 \
		and reopened.simulation.state.materials.get("plastic", 0) == 4
	var only_backup := SaveManager.recovered
	var retry := SaveManager.start_slot(1, action, ACTION_SEED) if reverts_to_o else {}
	print("ARCHIVE_RETRY ", JSON.stringify({"action":action,"primary_shape":primary_shape,"phase":boundary,"continued_O":reverts_to_o,"from_backup":only_backup,
		"ok":retry.get("ok",false),"main":sha(primary),"backup":sha(backup),"archive":sha(archive)}))
	ck(label + " release lock, continue O through canonical files, then retry same formal action",
		reverts_to_o and only_backup and retry.get("ok",false) and sha(backup) == o and sha(archive) == o
		and FileAccess.get_file_as_bytes(canary) == original_archive and _unchanged_orphan(orphan, unread))


func _unchanged_orphan(path: String, content: PackedByteArray) -> bool:
	var count := 0
	for name in DirAccess.get_directories_at(SaveManager.directory):
		if name.begins_with("pre_rotation_"):
			count += 1
	return count == 1 and FileAccess.get_file_as_bytes(path) == content
