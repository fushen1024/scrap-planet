extends SceneTree

## 只使用独立测试目录的合成 v41 档；不读取或修改真实玩家档。
const START := 1700000000
const DIR := "pre_migration"
var passed := 0
var failed := 0

func _init() -> void:
	call_deferred("_run")

func _check(label: String, ok: bool) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	passed += int(ok)
	failed += int(not ok)

func _put(file: String, bytes: PackedByteArray) -> bool:
	var f := FileAccess.open(file, FileAccess.WRITE)
	if f == null:
		return false
	var ok := f.store_buffer(bytes)
	f.close()
	return ok

func _run() -> void:
	for scenario in ["truncated_main", "truncated_backup", "empty", "complete", "foreign_part", "part_dir", "final_dir", "foreign_final"]:
		_case(scenario)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if passed == 56 and failed == 0 else 1)

func _case(scenario: String) -> void:
	SaveManager.use_test_directory()
	var root_path := SaveManager.directory.path_join("part-" + scenario)
	if not SaveManager.is_test_directory() or DirAccess.dir_exists_absolute(root_path) \
			or DirAccess.make_dir_absolute(root_path) != OK:
		_check(scenario + " isolated profile creation", false)
		return
	SaveManager.directory = root_path
	var engine := Simulation.new()
	engine.setup(ConfigLoader.load_level_config(0, ConfigLoader.DEFAULT_WORLD_SEED, 1))
	var legacy := engine.snapshot()
	legacy.schema_version = 41
	legacy.unlocked_level = 3
	legacy.erase("visited")
	legacy.erase("waypoints")
	legacy.water.erase("diving")
	legacy.saved_at = START
	legacy.last_wall_time = START
	var earlier := legacy.duplicate(true)
	earlier.saved_at -= 1
	earlier.last_wall_time -= 1
	var primary := SaveManager.path(SaveManager.SAVE)
	var backup := SaveManager.path(SaveManager.BACKUP)
	# JSON trailing spaces are legal. Force the same snapshot through two 64 KiB comparison blocks.
	var padding := " ".repeat(140000) if scenario in ["truncated_main", "foreign_part"] else ""
	var main_bytes := (JSON.stringify(legacy, "", true, true) + padding + "\n").to_utf8_buffer()
	var backup_bytes := JSON.stringify(earlier, "", true, true).to_utf8_buffer()
	var migration := root_path.path_join(DIR)
	var other_slot := root_path.path_join("slot_2")
	var other_main := other_slot.path_join(SaveManager.SAVE)
	var other_backup := other_slot.path_join(SaveManager.BACKUP)
	var written := SaveManager.set_test_time(START) and _put(primary, main_bytes) \
		and _put(backup, backup_bytes) and DirAccess.make_dir_absolute(migration) == OK \
		and DirAccess.make_dir_absolute(other_slot) == OK and _put(other_main, backup_bytes) \
		and _put(other_backup, main_bytes)
	_check(scenario + " writes authentic v41 shape with distinct original bytes", written)
	if not written:
		return
	var a := FileAccess.get_sha256(primary)
	var b := FileAccess.get_sha256(backup)
	var from_backup := scenario == "truncated_backup"
	var expected_bytes := backup_bytes if from_backup else main_bytes
	var final := migration.path_join((b if from_backup else a) + ".json")
	var part := final + ".part"
	var foreign := "different file, not a prefix".to_utf8_buffer()
	var foreign_partial := PackedByteArray()
	var ok := false
	match scenario:
		"truncated_main", "truncated_backup":
			var cut := expected_bytes.size() >> 1
			if scenario == "truncated_main":
				print("MULTI_PREFIX valid_file_bytes=", expected_bytes.size(), " part_bytes=", cut)
			ok = (scenario != "truncated_main" or (expected_bytes.size() > 131072 and cut > 65536)) \
				and _put(part, expected_bytes.slice(0, cut))
		"empty":
			ok = _put(part, PackedByteArray())
		"complete":
			ok = _put(part, expected_bytes)
		"foreign_part":
			const AT := 65536 + 32
			foreign_partial = expected_bytes.slice(0, expected_bytes.size() >> 1)
			if foreign_partial.size() > AT:
				foreign_partial[AT] ^= 1
				print("MULTI_PREFIX foreign_file_bytes=", expected_bytes.size(), " part_bytes=", foreign_partial.size(), " first_difference=", AT)
				ok = expected_bytes.size() > 131072 and foreign_partial.slice(0, AT) == expected_bytes.slice(0, AT) \
					and foreign_partial[AT] != expected_bytes[AT] and _put(part, foreign_partial)
		"part_dir":
			ok = DirAccess.make_dir_absolute(part) == OK
		"final_dir":
			ok = DirAccess.make_dir_absolute(final) == OK
		"foreign_final":
			ok = _put(final, foreign)
	_check(scenario + " plants only the expected digest's reserved artifact", ok)
	var sentinel := migration.path_join("other.part")
	var sentinel_ok := _put(sentinel, foreign)
	var opened := SaveManager.start_slot(1, "continue")
	_check(scenario + " reads correct permissions before any write", opened.ok and sentinel_ok \
		and opened.simulation.snapshot().visited == [1] and opened.simulation.snapshot().waypoints == [1, 2, 3])
	if not opened.ok:
		return
	_check(scenario + " continue left main and backup byte-for-byte unchanged",
		FileAccess.get_file_as_bytes(primary) == main_bytes and FileAccess.get_file_as_bytes(backup) == backup_bytes)
	var before: Dictionary = opened.simulation.snapshot()
	var committed := SaveManager.save(opened.simulation)
	var should_commit := scenario in ["truncated_main", "truncated_backup", "empty", "complete"]
	_check(scenario + " official save " + ("recovers" if should_commit else "refuses suspicious artifact"),
		committed == should_commit)
	var exact := FileAccess.get_file_as_bytes(sentinel) == foreign \
		and FileAccess.get_file_as_bytes(other_main) == backup_bytes \
		and FileAccess.get_file_as_bytes(other_backup) == main_bytes \
		and not DirAccess.dir_exists_absolute(other_slot.path_join(DIR))
	if should_commit:
		var latest := SaveManager._read(1, SaveManager.SAVE)
		_check(scenario + " both digest copies and old rotating backup are exact",
			committed and latest.get("schema_version") == 42 and FileAccess.get_file_as_bytes(backup) == main_bytes \
			and FileAccess.get_file_as_bytes(migration.path_join(a + ".json")) == main_bytes \
			and FileAccess.get_file_as_bytes(migration.path_join(b + ".json")) == backup_bytes)
		var reopened := SaveManager.start_slot(1, "continue")
		_check(scenario + " reopen has the same state; repeat save preserves both migration copies and other slot",
			exact and not FileAccess.file_exists(part) and reopened.ok and reopened.simulation.snapshot() == before \
			and SaveManager.save(reopened.simulation) and DirAccess.get_files_at(migration).size() == 3 \
			and FileAccess.get_sha256(migration.path_join(a + ".json")) == a \
			and FileAccess.get_sha256(migration.path_join(b + ".json")) == b \
			and FileAccess.get_file_as_bytes(other_main) == backup_bytes \
			and FileAccess.get_file_as_bytes(other_backup) == main_bytes)
	else:
		_check(scenario + " refusal keeps both originals safe",
			FileAccess.get_file_as_bytes(primary) == main_bytes and FileAccess.get_file_as_bytes(backup) == backup_bytes \
			and SaveManager.start_slot(1, "continue").ok)
		_check(scenario + " does not remove foreign bytes or non-file objects",
			exact and ((scenario == "foreign_part" and FileAccess.get_file_as_bytes(part) == foreign_partial) \
				or (scenario == "part_dir" and DirAccess.dir_exists_absolute(part)) \
				or (scenario == "final_dir" and DirAccess.dir_exists_absolute(final)) \
				or (scenario == "foreign_final" and FileAccess.get_file_as_bytes(final) == foreign)))
