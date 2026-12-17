extends SceneTree

## Private desktop validator, not a game entry point. Never select a live slot, write a
## migrated save or advance the clock. The host compares digests to the exact input bytes.
const Codec := preload("res://systems/progress/save_codec.gd")
const CAP := 16 * 1024 * 1024
var passed := 0
var failed := 0


func _valid(row: Variant, highest: int) -> bool:
	if not row is Dictionary or highest < 4 or highest > 10 or Codec.unknown_version(row) \
			or not Codec.valid_checkpoint(row) or row.schema_version > highest:
		return false
	var copy := Simulation.new()
	return copy.restore(row).ok


func _digest(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	if ctx.start(HashingContext.HASH_SHA256) != OK or ctx.update(bytes) != OK:
		return ""
	return ctx.finish().hex_encode()


func _verify(folder: String, highest: int) -> String:
	if not folder.is_absolute_path() or folder.get_file() != "payload" or highest < 4 or highest > 10:
		return ""
	var directory := DirAccess.open(folder)
	if directory == null or not directory.get_directories().is_empty():
		return ""
	var files := directory.get_files()
	if files.is_empty() or files.size() > 9:
		return ""
	var marks := PackedStringArray()
	for i in 9:
		var name := "%d.bin" % i
		if not files.has(name):
			continue
		if directory.is_link(name):
			return ""
		var file := FileAccess.open(folder.path_join(name), FileAccess.READ)
		if file == null or file.get_length() <= 0 or file.get_length() > CAP:
			return ""
		var size := file.get_length()
		var data := file.get_buffer(size)
		file.close()
		var parser := JSON.new()
		if data.size() != size or parser.parse(data.get_string_from_utf8()) != OK or not _valid(parser.data, highest):
			return ""
		var sha := _digest(data)
		if sha.length() != 64:
			return ""
		marks.append("%d:%s" % [i, sha])
	return ",".join(marks) if marks.size() == files.size() else ""


func _sample(version: int) -> Dictionary:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	var raw := sim.snapshot()
	var first := {"industry": 5, "depots": 6, "production": 6, "water": 7, "freight": 10, "world_seed": 11,
		"merchants": 14, "power": 15, "ecology": 16, "trade": 17, "remediation": 21, "planet": 21, "journal": 22,
		"recovery": 23, "harvester_license": 24, "harvesters": 24, "refineries": 25}
	for field in first:
		if version < first[field]:
			raw.erase(field)
	raw.schema_version = version
	raw.saved_at = 1700000000
	if version == 3:
		raw.pollution = sim.state.pollution.to_array()
		for field in ["regions", "generator_version", "unlocked_level", "gate_inside", "base_capacity", "buff_timer"]:
			raw.erase(field)
	if raw.has("industry"):
		raw.industry.erase("bench_level")
	return JSON.parse_string(JSON.stringify(raw, "", true, true))


func _check(condition: bool) -> void:
	if condition:
		passed += 1
	else:
		failed += 1


func _self_test() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	for v in range(3, 11):
		var raw := _sample(v)
		var original := raw.duplicate(true)
		_check(_valid(raw, maxi(v, 4)) and original == raw)
	_check(not _valid(_sample(10), 9))
	_check(not _valid(_sample(10).merged({"last_wall_time": 1700000000}), 10))
	_check(not _valid(_sample(10).merged({"schema_version": WorldState.SCHEMA_VERSION + 1}, true), 10))
	_check(not _valid(_sample(10).merged({"robot": {}}, true), 10))
	_check(not _valid({"schema_version": 10}, 10))
	_check(not _valid([], 10))
	_check(not _valid(_sample(10).merged({"schema_version": true}, true), 10))
	var folder := ProjectSettings.globalize_path(SaveManager.directory.path_join("payload"))
	if DirAccess.make_dir_absolute(folder) != OK:
		quit(1)
		return
	_check(_verify(folder, 10).is_empty())
	var marks := PackedStringArray()
	for i in 9:
		var data := (JSON.stringify(_sample(10 - i % 8), "", true, true) + "\r\n").to_utf8_buffer()
		var file := FileAccess.open(folder.path_join("%d.bin" % i), FileAccess.WRITE)
		if file == null:
			quit(1)
			return
		file.store_buffer(data)
		file.close()
		marks.append("%d:%s" % [i, _digest(data)])
	_check(_verify(folder, 10) == ",".join(marks))
	_check(_verify(folder, 9).is_empty())
	var corrupt := FileAccess.open(folder.path_join("8.bin"), FileAccess.WRITE)
	if corrupt == null:
		quit(1)
		return
	corrupt.store_string("{}")
	corrupt.close()
	_check(_verify(folder, 10).is_empty())
	print("BACKUP_SYNTHETIC passed=%d failed=%d" % [passed, failed])
	quit(0 if passed == 19 and failed == 0 else 1)


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 1 and args[0] == "--self-test":
		_self_test()
		return
	if args.size() == 3 and args[0] == "--check" and args[2].is_valid_int():
		var result := _verify(args[1].replace("\\", "/"), int(args[2]))
		if not result.is_empty():
			print("BACKUP_VALID ", result)
			quit(0)
			return
	quit(1)
