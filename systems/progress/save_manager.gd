class_name SaveManager
extends RefCounted

## 用户目录本身就是 1 号槽。旧版本不用搬迁文件，2、3 号槽各有自己的主档和备份。
const Codec := preload("res://systems/progress/save_codec.gd")
const SAVE := "save_v1.json"
const BACKUP := "save_v1.bak.json"
const TEMP := "save_v1.tmp.json"
const PREVIOUS := "previous.json"
const SLOT_COUNT := 3
static var directory := "user://"
static var active_slot := 1
static var recovered := false
static var _generation := 0
# 路径对应的文件内容必须与上次写盘校验一致，才省去重复解析。更换文件或备份都会失效。
static var _checked := {}


static func use_test_directory() -> void:
	_checked.clear()
	directory = "user://tests/%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	DirAccess.make_dir_recursive_absolute(directory)
	active_slot = 1
	recovered = false
	_generation += 1


static func is_test_directory() -> bool:
	return directory.begins_with("user://tests/")


static func _folder(slot: int) -> String:
	return directory if slot == 1 else directory.path_join("slot_%d" % slot)


static func _file(slot: int, name: String) -> String:
	return _folder(slot).path_join(name)


static func path(name: String) -> String:
	if name == "settings.cfg":
		return directory.path_join(name)
	return _file(active_slot, name)


static func _read(slot: int, name: String) -> Dictionary:
	var f := FileAccess.open(_file(slot, name), FileAccess.READ)
	if f == null:
		return {}
	var parser := JSON.new()
	if parser.parse(f.get_as_text()) != OK or not parser.data is Dictionary:
		return {}
	return parser.data


static func _exists(slot: int, name: String) -> bool:
	return FileAccess.file_exists(_file(slot, name))


static func has_save() -> bool:
	return _exists(active_slot, SAVE) or _exists(active_slot, BACKUP)


static func load_into(sim: Simulation) -> bool:
	recovered = false
	for name in [SAVE, BACKUP]:
		var data := _read(active_slot, name)
		if Codec.unknown_version(data):
			return false
		if not data.is_empty() and sim.restore(data).ok:
			recovered = name == BACKUP
			return true
	return false


## 选档只返回已校验的摘要，读取其它档案不会修改当前模拟、目录或恢复标志。
static func slots() -> Array:
	var rows := []
	for slot in range(1, SLOT_COUNT + 1):
		rows.append(_inspect(slot))
	return rows


static func _summary(data: Dictionary, decoded: Dictionary) -> Dictionary:
	var saved = data.get("saved_at", 0)
	var world: WorldState = decoded.world
	var levels := ConfigLoader.load_level_list()
	var total_devices := world.devices.size()
	for row in decoded.regions.values():
		total_devices += row.get("residents", []).size()
	return {
		"level_id": world.level_id, "name": levels[world.level_id - 1].name,
		"unlocked": decoded.unlocked, "devices": total_devices,
		"saved_at": int(saved) if (saved is float or saved is int) and saved > 0 and saved < 253402300800 else 0,
		"remaining": world.wastes.size(), "tick": world.tick,
	}


static func _verified(slot: int, name: String) -> bool:
	var file := _file(slot, name)
	return _checked.has(file) and _exists(slot, name) and FileAccess.get_sha256(file) == _checked[file]


static func _inspect(slot: int) -> Dictionary:
	var row := {"slot": slot, "status": "empty", "previous": {}, "saved_at": 0}
	var main := _read(slot, SAVE)
	var backup := _read(slot, BACKUP)
	if Codec.unknown_version(main) or Codec.unknown_version(backup):
		row.status = "future"
		return row
	if _exists(slot, SAVE) or _exists(slot, BACKUP) or _exists(slot, PREVIOUS):
		row.status = "damaged"
	for name in [SAVE, BACKUP]:
		var source := main if name == SAVE else backup
		var decoded := Codec.decode(source)
		if not decoded.is_empty():
			row.merge(_summary(source, decoded), true)
			row.status = "ready" if name == SAVE else "backup"
			break
	if _exists(slot, PREVIOUS):
		var prior := _read(slot, PREVIOUS)
		var verified := Codec.decode(prior)
		if not verified.is_empty():
			row.previous = _summary(prior, verified)
		else:
			row.archive_locked = true
	return row


## 仅在选定存档成功加载或新档安全落盘后，才提交切换。
static func start_slot(slot: int, action: String) -> Dictionary:
	if slot < 1 or slot > SLOT_COUNT or action not in ["continue", "new", "replace", "restore"]:
		return {"ok": false, "error": "无效的存档操作"}
	var row := _inspect(slot)
	if row.status in ["damaged", "future"]:
		return {"ok": false, "error": "存档已保护，请选择其他位置"}
	if (row.status == "empty") != (action == "new"):
		return {"ok": false, "error": "存档已变化，请重新选择"}
	if action == "restore" and row.previous.is_empty():
		return {"ok": false, "error": "没有可恢复的旧档"}
	if action in ["replace", "restore"] and row.get("archive_locked", false):
		return {"ok": false, "error": "旧档受保护，无法替换"}
	var sim := Simulation.new()
	var current := BACKUP if row.status == "backup" else SAVE
	if action in ["new", "replace"]:
		sim.setup(ConfigLoader.load_level_config(0))
	elif not sim.restore(_read(slot, PREVIOUS if action == "restore" else current)).ok:
		return {"ok": false, "error": "读取失败，已保留原档"}
	if action != "continue" and not _write(slot, sim, action != "new"):
		return {"ok": false, "error": "保存失败，请检查剩余空间"}
	active_slot = slot
	recovered = row.status == "backup" and action == "continue"
	_generation += 1
	sim.set_meta(&"save_generation", _generation)
	return {"ok": true, "simulation": sim, "error": ""}


static func save(sim: Simulation) -> bool:
	# 防止切换档位前排队的旧自动保存覆盖新进度。
	if sim.get_meta(&"save_generation", _generation) != _generation:
		return false
	return _write(active_slot, sim, false)


static func _stage(slot: int, name: String, content: String) -> bool:
	var file := _file(slot, name)
	var f := FileAccess.open(file, FileAccess.WRITE)
	if f == null:
		return false
	var stored := f.store_string(content)
	f.flush()
	var err := f.get_error()
	f.close()
	return stored and err == OK and FileAccess.get_file_as_string(file) == content


## 即使上次读档失败，暂停时的自动保存也不能覆盖未来版本或唯一可恢复的文件。
static func _write(slot: int, sim: Simulation, archive: bool) -> bool:
	var folder := _folder(slot)
	if not DirAccess.dir_exists_absolute(folder) and DirAccess.make_dir_recursive_absolute(folder) != OK:
		return false
	var known := _verified(slot, SAVE)
	var known_backup := _verified(slot, BACKUP)
	var previous := {} if known else _read(slot, SAVE)
	var backup := {} if known_backup else _read(slot, BACKUP)
	if Codec.unknown_version(previous) or Codec.unknown_version(backup):
		return false
	var rotate := known or not Codec.decode(previous).is_empty()
	if not rotate and (_exists(slot, SAVE) or _exists(slot, BACKUP) or archive):
		if not known_backup and Codec.decode(backup).is_empty():
			return false
	var data := sim.snapshot()
	data.saved_at = int(Time.get_unix_time_from_system())
	var content := JSON.stringify(data, "", true, true)
	if not _stage(slot, TEMP, content) or Codec.decode(_read(slot, TEMP)).is_empty():
		return false
	var dir := DirAccess.open(folder)
	if dir == null:
		return false
	if archive:
		# 替换前额外保留完整旧进度。自动保存只轮换 .bak，永远不会写这份归档。
		var old := FileAccess.get_file_as_string(_file(slot, SAVE if rotate else BACKUP))
		var staging := PREVIOUS + ".tmp"
		if not _stage(slot, staging, old) or Codec.decode(_read(slot, staging)).is_empty():
			return false
		if dir.dir_exists(PREVIOUS):
			return false
	var main_path := _file(slot, SAVE)
	var backup_path := _file(slot, BACKUP)
	if rotate:
		if dir.rename(SAVE, BACKUP) != OK:
			return false
		_checked.erase(backup_path)
		if known:
			_checked[backup_path] = _checked[main_path]
	elif dir.file_exists(SAVE) and dir.remove(SAVE) != OK:
		return false
	_checked.erase(main_path)
	if dir.rename(TEMP, SAVE) != OK:
		# 正式名空缺时 load_into 仍可直接读取备份。
		return false
	if archive and dir.rename(PREVIOUS + ".tmp", PREVIOUS) != OK:
		# 提交归档失败时回到原进度，避免确认恢复时只剩一份误写的新局。
		dir.rename(BACKUP, SAVE)
		return false
	_checked[main_path] = content.sha256_text()
	return true
