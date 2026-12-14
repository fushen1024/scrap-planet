class_name SaveManager
extends RefCounted

## 用户目录本身就是 1 号槽。旧版本不用搬迁文件，2、3 号槽各有自己的主档和备份。
const Codec := preload("res://systems/progress/save_codec.gd")
const Policy := preload("res://systems/progress/offline_policy.gd")
const SAVE := "save_v1.json"
const BACKUP := "save_v1.bak.json"
const TEMP := "save_v1.tmp.json"
const PREVIOUS := "previous.json"
const SLOT_COUNT := 3
static var directory := "user://"
static var active_slot := 1
static var recovered := false
static var _generation := 0
static var _test_time := 1700000000
# 路径对应的文件内容必须与上次写盘校验一致，才省去重复解析。更换文件或备份都会失效。
static var _checked := {}
static var _writes := {}


# 暂停票只在本进程有效。载入同一内容的第二个 Simulation 也不能领取或释放它。
static var _active_owner := 0
static var _lease_id := 0
static var _pause := {}


static func _suspend_error(code: StringName) -> Dictionary:
	var message := "存档已变化，请重新选择"
	if code == &"unbound":
		message = "未绑定当前档"
	elif code == &"write_failed":
		message = "保存失败，已保留当前进度"
	return {"ok": false, "lease": 0, "code": code, "error": message}


## 前台会话在第一次失焦或暂停时同步保存。旧进程对象在正时长交接后不再有写权限。
static func suspend(sim: Simulation) -> Dictionary:
	if sim == null or sim.state == null or sim.has_meta(&"pending_continue") or sim.has_meta(&"resume_lock"):
		return _suspend_error(&"stale_source")
	if is_test_directory() and not sim.has_meta(&"save_generation") and not sim.has_meta(&"ending_session"):
		return _suspend_error(&"unbound")
	var origin := _session(sim)
	if origin.is_empty() or _active_owner != sim.get_instance_id() or not _pause.is_empty() \
			or sim.get_meta(&"save_generation", -1) != _generation or origin.revision != _revision(active_slot):
		sim.set_meta(&"resume_lock", 0)
		return _suspend_error(&"stale_source")
	var slot := active_slot
	if not _write(slot, sim, false, 0, origin.revision):
		if origin.revision == _revision(slot):
			return _suspend_error(&"write_failed")
		sim.set_meta(&"resume_lock", 0)
		return _suspend_error(&"stale_source")
	var revision := _revision(slot)
	if revision.is_empty() or not _verified(slot, SAVE):
		sim.set_meta(&"resume_lock", 0)
		return _suspend_error(&"stale_source")
	origin.revision = revision
	origin.recorded = sim.state.planet.completed_tick
	if origin.seen or origin.recorded < 0:
		origin.tick = sim.state.tick
	var main: Dictionary = _checked[_file(slot, SAVE)]
	_lease_id += 1
	_pause = {"lease": _lease_id, "owner": _active_owner, "world": sim.state.get_instance_id(),
		"seed": sim.state.world_seed, "schema": WorldState.SCHEMA_VERSION, "digest": main.digest,
		"saved_at": main.saved_at, "source": {"slot": slot, "generation": _generation,
			"revision": revision, "tick": sim.state.tick, "last_wall_time": main.wall}}
	sim.set_meta(&"resume_lock", _lease_id)
	return {"ok": true, "lease": _lease_id, "code": &"ok", "error": ""}


## 伪造/串会话的请求不消耗真票；真票仅可尝试一次。来源冲突时不解锁旧模拟。
static func _take_pause(sim: Simulation, lease: Variant) -> Dictionary:
	if _pause.is_empty() or not lease is int or lease != _pause.lease or sim == null \
			or sim.get_instance_id() != _pause.owner or sim.get_meta(&"resume_lock", 0) != lease:
		return {}
	var claim := _pause
	_pause = {}
	var source: Dictionary = claim.source
	if sim.state == null or sim.state.get_instance_id() != claim.world or sim.state.world_seed != claim.seed \
			or _active_owner != claim.owner or sim.get_meta(&"save_generation", -1) != _generation \
			or active_slot != source.slot or _generation != source.generation or sim.state.tick != source.tick \
			or not _verified(active_slot, SAVE) or _checked[_file(active_slot, SAVE)].digest != claim.digest \
			or _revision(active_slot) != source.revision:
		return {}
	# 不用 JSON 反序列化后再比较浮点。原世界按写盘同样的排序和精度重建主档字节。
	var snapshot := sim.snapshot()
	snapshot.saved_at = claim.saved_at
	snapshot.last_wall_time = source.last_wall_time
	if snapshot.schema_version != claim.schema or JSON.stringify(snapshot, "", true, true).sha256_text() != claim.digest:
		return {}
	return source


## 只有失焦、没有系统暂停时仍是原现场。不能把焦点时间当成离线产量。
static func cancel_suspend(sim: Simulation, lease: Variant) -> bool:
	if _take_pause(sim, lease).is_empty():
		return false
	sim.remove_meta(&"resume_lock")
	return true


## 零秒/回拨只归还当前世界；正秒限用原主档。普通选档的备份回退不适用于进程内续算。
static func prepare_resume(sim: Simulation, lease: Variant, now: Variant = null) -> Dictionary:
	var source := _take_pause(sim, lease)
	if source.is_empty() or (now != null and not is_test_directory()):
		return _stale()
	if now == null:
		now = _clock()
	if not now is int:
		return _stale()
	var plan := Policy.plan(source.last_wall_time, now, source.tick)
	if not plan.ok:
		return _stale()
	if plan.credited_seconds == 0:
		sim.remove_meta(&"resume_lock")
		return {"ok": true, "code": plan.code, "skip": true, "error": "", "now": now,
			"source": source, "simulation": sim}
	var opened := _open_continue(source.slot, now, source)
	if not opened.ok or opened.source != source:
		return _stale()
	opened.skip = false
	opened.code = &"ok"
	return opened


static func current_generation() -> int:
	return _generation


static func set_test_time(now: int) -> bool:
	if not is_test_directory() or now < 1 or now > Policy.MAX_WALL_TIME:
		return false
	_test_time = now
	return true


static func _clock() -> int:
	return _test_time if is_test_directory() else int(Time.get_unix_time_from_system())


## 同步主线程重新核对文件。相同步号、时间及世界种子并不能证明内容未变。
## 主备两份都参与哈希；_writes 也会让本进程内字节碰巧一致的保存作废旧票。
static func _revision(slot: int) -> String:
	var marks := [directory, active_slot, slot, _writes.get(slot, 0)]
	for name in [SAVE, BACKUP]:
		var path_name := _file(slot, name)
		if DirAccess.dir_exists_absolute(path_name):
			return ""
		if not _exists(slot, name):
			marks.append("-")
			continue
		var digest := FileAccess.get_sha256(path_name)
		if digest.is_empty():
			return ""
		marks.append(digest)
	return JSON.stringify(marks).sha256_text()


static func _stale() -> Dictionary:
	return {"ok": false, "code": &"stale_source", "error": "存档已变化，请重新选择"}


## 候选独享模拟和来源凭证，既不切槽，也不能经由常规自动保存抢先写入。
static func prepare_continue(slot: int, now: Variant = null) -> Dictionary:
	if slot < 1 or slot > SLOT_COUNT:
		return _stale()
	if now == null:
		now = _clock()
	elif not is_test_directory():
		return _stale()
	if not now is int or now < 1 or now > Policy.MAX_WALL_TIME:
		return {"ok": false, "error": "系统时间无效"}
	return _open_continue(slot, now, {})


static func _open_continue(slot: int, now: int, expected: Dictionary) -> Dictionary:
	var revision := _revision(slot)
	if not expected.is_empty() and expected.revision != revision:
		return _stale()
	var main := _read(slot, SAVE)
	var backup := _read(slot, BACKUP)
	if revision.is_empty() or Codec.unknown_version(main) or Codec.unknown_version(backup):
		return {"ok": false, "error": "存档已保护，请选择其他位置"}
	var sim := Simulation.new()
	var names := [SAVE, BACKUP] if expected.is_empty() else [SAVE]
	for name in names:
		var data := main if name == SAVE else backup
		if data.is_empty() or not sim.restore(data).ok:
			continue
		if revision != _revision(slot):
			return _stale()
		var wall: Variant = int(data.last_wall_time) if data.has("last_wall_time") else null
		var source := {"slot": slot, "generation": _generation, "revision": revision,
			"last_wall_time": wall, "tick": sim.state.tick}
		var plan := Policy.plan(wall, now, sim.state.tick)
		if not plan.ok:
			return {"ok": false, "error": "无法推进至目标时间"}
		var untouched := ""
		if plan.target_tick == sim.state.tick:
			untouched = JSON.stringify(sim.snapshot(), "", true, true).sha256_text()
		sim.set_meta(&"save_generation", -1)
		sim.set_meta(&"pending_continue", {"source": source.duplicate(), "name": name, "plan": plan,
			"world": sim.state.get_instance_id(), "unchanged": untouched,
			"first_ending": data.schema_version >= 21 and sim.state.planet.completed_tick < 0})
		return {"ok": true, "error": "", "simulation": sim, "source": source, "now": now}
	return {"ok": false, "error": "读取失败，已保留原档"}


## 复核同一槽、同一代、同一候选。磁盘来源从未混用 backup 的世界和 main 的水位。
static func _pending(source: Variant, sim: Simulation) -> Dictionary:
	if not source is Dictionary or sim == null or sim.state == null:
		return {}
	var claim: Dictionary = sim.get_meta(&"pending_continue", {})
	if claim.is_empty() or claim.source != source or source.generation != _generation \
			or claim.world != sim.state.get_instance_id() or sim.state.tick != claim.plan.target_tick:
		return {}
	if not claim.unchanged.is_empty() and claim.unchanged != JSON.stringify(sim.snapshot(), "", true, true).sha256_text():
		return {}
	var slot: int = source.slot
	if source.revision != _revision(slot):
		return {}
	var current := _read(slot, claim.name)
	if current.is_empty() or Codec.unknown_version(current) or current.get("tick") != source.tick \
			or current.get("last_wall_time") != source.last_wall_time:
		return {}
	# 只允许自动系统推进。按同一份已验证来源核对，步号正确也不能夹带移动或调查确认。
	if sim.state.robot.pos != Vector2(current.robot.x, current.robot.y) \
			or _survey_marks(current.get("recovery", {})) != _survey_marks(sim.state.recovery.snapshot()):
		return {}
	return claim


static func _activate(slot: int, backup: bool, sim: Simulation) -> Dictionary:
	active_slot = slot
	_active_owner = sim.get_instance_id()
	_pause = {}
	recovered = backup
	_generation += 1
	if sim.has_meta(&"pending_continue"):
		sim.remove_meta(&"pending_continue")
	sim.set_meta(&"save_generation", _generation)
	_bind_ending(sim)
	return {"ok": true, "error": "", "simulation": sim}


## 只在 TEMP 校验、来源复核和主档更名均成功后，才允许上层显示结算回执。
static func commit_continue(ticket: Dictionary, candidate: Simulation, ending: Dictionary = {}) -> Dictionary:
	if not is_same(ticket.get("ok"), true) or not ticket.get("tick") is int \
			or not is_same(ticket.get("phase", &"taken"), &"taken"):
		return _stale()
	var claim := _pending(ticket.get("source"), candidate)
	if claim.is_empty() or ticket.get("plan") != claim.plan or ticket.tick != candidate.state.tick:
		return _stale()
	var source: Dictionary = claim.source
	if not is_same(ticket.get("code", claim.plan.code), claim.plan.code) \
			or not Policy.can_commit(claim.plan, source.last_wall_time, source.tick, ticket.tick):
		return _stale()
	var archive := {}
	if claim.first_ending and not ending.is_empty():
		archive = _first_archive(candidate, ending, source.tick + 1)
	if not _write(source.slot, candidate, false, claim.plan.checkpoint, source.revision):
		return {"ok": false, "error": "保存失败，原进度可重试"}
	if not archive.is_empty() and _history_matches(source.slot, archive):
		_mirror_ending(source.slot)
	else:
		archive = {}
	var result := _activate(source.slot, claim.name == BACKUP, candidate)
	result.archive = archive
	return result


## 同一秒或系统时钟回拨：不写入、不发奖励，仍须在启用候选前复核来源。
static func activate_continue(source: Dictionary, candidate: Simulation) -> Dictionary:
	var claim := _pending(source, candidate)
	if claim.is_empty() or claim.plan.checkpoint != source.last_wall_time:
		return _stale()
	return _activate(source.slot, claim.name == BACKUP, candidate)


static func use_test_directory() -> void:
	_test_time = 1700000000
	_active_owner = 0
	_pause = {}
	_checked.clear()
	_writes.clear()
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
	# 未来版本必须原样交给锁槽逻辑，不能因缺水位被误当作损坏档回退。
	var data: Dictionary = parser.data
	return data if Codec.unknown_version(data) or Codec.valid_checkpoint(data) else {}


static func _exists(slot: int, name: String) -> bool:
	return FileAccess.file_exists(_file(slot, name))


static func has_save() -> bool:
	return _exists(active_slot, SAVE) or _exists(active_slot, BACKUP)


static func load_into(sim: Simulation) -> bool:
	if sim.has_meta(&"resume_lock") or sim.has_meta(&"pending_continue"):
		return false
	recovered = false
	# 与选档、写盘一致：任一份属于未知版本，禁止把旧进度当作本次会话。
	var main := _read(active_slot, SAVE)
	var backup := _read(active_slot, BACKUP)
	if Codec.unknown_version(main) or Codec.unknown_version(backup):
		return false
	for name in [SAVE, BACKUP]:
		var data := main if name == SAVE else backup
		if not data.is_empty() and sim.restore(data).ok:
			recovered = name == BACKUP
			sim.set_meta(&"save_generation", _generation)
			_bind_ending(sim)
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
		"world_seed": world.world_seed, "unlocked": decoded.unlocked, "devices": total_devices,
		"saved_at": int(saved) if (saved is float or saved is int) and saved > 0 and saved < 253402300800 else 0,
		"remaining": world.wastes.size(), "tick": world.tick,
	}


static func _verified(slot: int, name: String) -> bool:
	var file := _file(slot, name)
	return _checked.has(file) and _exists(slot, name) and FileAccess.get_sha256(file) == _checked[file].digest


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
static func start_slot(slot: int, action: String, world_seed: int = ConfigLoader.DEFAULT_WORLD_SEED) -> Dictionary:
	if slot < 1 or slot > SLOT_COUNT or action not in ["continue", "new", "replace", "restore"]:
		return {"ok": false, "error": "无效的存档操作"}
	if action in ["new", "replace"] and (world_seed < 0 or world_seed > ConfigLoader.MAX_WORLD_SEED):
		return {"ok": false, "error": "种子超出范围"}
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
		sim.setup(ConfigLoader.load_level_config(0, world_seed))
		# 只有玩家明确新建或替换时才开启；普通预览、旧档迁移与撤销替换均不追弹。
		if not sim.state.journal.set_guide(sim.state, {"world_seed": world_seed, "enabled": true}).ok:
			return {"ok": false, "error": "无法初始化成长手册"}
	else:
		var data := _read(slot, PREVIOUS if action == "restore" else current)
		if not sim.restore(data).ok:
			return {"ok": false, "error": "读取失败，已保留原档"}
		if action == "restore":
			# 手动恢复归档不会追发历史收益，也不能因回拨抹去该档的高水位。
			sim.set_meta(&"archive_wall", int(data.get("last_wall_time", 0)))
	if action != "continue" and not _write(slot, sim, action != "new"):
		return {"ok": false, "error": "保存失败，请检查剩余空间"}
	return _activate(slot, row.status == "backup" and action == "continue", sim)


## 只在激活时绑定首达会话。换区沿用同一星球；复制候选、切槽、重载都不是旧事件的接受者。
static func _bind_ending(sim: Simulation) -> void:
	var planet := sim.state.planet
	sim.set_meta(&"ending_session", {"owner": sim.get_instance_id(), "planet": planet.get_instance_id(),
		"slot": active_slot, "generation": _generation, "seed": sim.state.world_seed,
		"tick": sim.state.tick, "recorded": planet.completed_tick, "seen": planet.completed_tick >= 0,
		"revision": _revision(active_slot)})


static func _session(sim: Simulation) -> Dictionary:
	if sim == null or sim.state == null or sim.has_meta(&"pending_continue") or sim.has_meta(&"resume_lock"):
		return {}
	var origin: Dictionary = sim.get_meta(&"ending_session", {})
	if origin.is_empty() or origin.generation != _generation or origin.slot != active_slot \
			or origin.seed != sim.state.world_seed or origin.owner != sim.get_instance_id() \
			or origin.planet != sim.state.planet.get_instance_id() or origin.revision.is_empty():
		return {}
	return origin


## 普通命令保存失败后恢复提交前的世界。只把原会话重新绑定到同一份未写入的进度。
static func rollback_unwritten(sim: Simulation, before: Dictionary) -> bool:
	var origin := _session(sim)
	if origin.is_empty() or before.get("world_seed") != origin.seed or before.get("tick", -1) < origin.tick \
			or before.get("tick", -1) > sim.state.tick or not before.get("planet") is Dictionary \
			or before.planet.get("completed_tick") != origin.recorded or not sim.restore(before).ok:
		return false
	origin.planet = sim.state.planet.get_instance_id()
	return true


## 事件仅作触发器，历史来自星球自身，不能用事件夹带的统计或仅凭本帧完成率播放。
static func _first_archive(sim: Simulation, event: Dictionary, earliest: int) -> Dictionary:
	if event.get("type") != &"planet_restored" or not event.get("tick") is int or event.tick < earliest \
			or event.tick > sim.state.tick or event.tick != sim.state.planet.completed_tick \
			or not event.get("payload") is Dictionary or not event.payload.get("world_seed") is int \
			or event.payload.world_seed != sim.state.world_seed:
		return {}
	var archive := sim.query({"kind": "planet_archive"})
	return archive.duplicate(true) if archive.get("tick") == event.tick else {}


## JSON 载入的数值是浮点型。经相同的磁盘格式规范化后再比较，不能只比较种子和首达步。
static func _history_digest(history: Dictionary) -> String:
	if history.is_empty():
		return ""
	var normalized: Variant = JSON.parse_string(JSON.stringify(history, "", true, true))
	return JSON.stringify(normalized, "", true, true).sha256_text()


static func _history_matches(slot: int, history: Dictionary) -> bool:
	return _verified(slot, SAVE) and _checked[_file(slot, SAVE)].history == _history_digest(history)


## 主档已按常规流程验证并提交，首通时额外将完全相同的字节写到备份。
## 先暂存再校验再换名；磁盘不足等原因不能补镜像时仍保留原有效备份。
static func _mirror_ending(slot: int) -> void:
	var main := _file(slot, SAVE)
	var backup := _file(slot, BACKUP)
	var revision := _revision(slot)
	if revision.is_empty() or not _verified(slot, SAVE):
		return
	var digest: String = _checked[main].digest
	if _exists(slot, BACKUP) and (FileAccess.get_sha256(backup) == digest \
			or (not _verified(slot, BACKUP) and Codec.unknown_version(_read(slot, BACKUP)))):
		return
	var content := FileAccess.get_file_as_string(main)
	if content.sha256_text() != digest or not _stage(slot, TEMP, content) \
			or FileAccess.get_sha256(_file(slot, TEMP)) != digest or _revision(slot) != revision:
		return
	var dir := DirAccess.open(_folder(slot))
	if dir != null and dir.rename(TEMP, BACKUP) == OK:
		_checked[backup] = _checked[main]


## 必须在同一会话第一次接到达成事件时调用。失败允许该会话重试，但重载只读取历史。
static func confirm_ending(sim: Simulation, event: Dictionary) -> Dictionary:
	var origin := _session(sim)
	var denied := {"ok": false, "error": "首达记录未确认", "archive": {}}
	if origin.is_empty() or origin.seen or origin.revision != _revision(active_slot):
		return denied
	var archive := _first_archive(sim, event, origin.tick)
	if archive.is_empty():
		return denied
	# 允许同一世界的普通保存抢先成功，不在确认时重复轮换。
	if origin.recorded < 0 and not _write(active_slot, sim, false, 0, origin.revision):
		return {"ok": false, "error": "保存失败，请检查剩余空间", "archive": {}}
	if not _history_matches(active_slot, archive):
		return denied
	_mirror_ending(active_slot)
	_bind_ending(sim)
	return {"ok": true, "error": "", "archive": archive}


static func save(sim: Simulation) -> bool:
	# 防止切换档位前排队的旧自动保存覆盖新进度。
	if sim.has_meta(&"resume_lock") or sim.has_meta(&"pending_continue") \
			or sim.get_meta(&"save_generation", _generation) != _generation:
		return false
	var origin := _session(sim)
	var pending: bool = not origin.is_empty() and not origin.seen and sim.state.planet.completed_tick >= 0
	if not _write(active_slot, sim, false, 0, origin.revision if pending else ""):
		return false
	if not origin.is_empty():
		origin.revision = _revision(active_slot)
		origin.recorded = sim.state.planet.completed_tick
		if not pending:
			origin.tick = sim.state.tick
	return true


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


## 只比较已核验的首次事实，不缓存模拟或整份快照。JSON 重读后整数会变为浮点数。
static func _journal_marks(data: Dictionary) -> Dictionary:
	if not data.get("journal") is Dictionary:
		return {}
	var current_log: Dictionary = data.journal
	var stamps := {}
	for id in current_log.entries:
		var row: Dictionary = current_log.entries[id]
		stamps[id] = Vector4i(int(row.tick), int(row.level_id), int(row.visited_mask), int(row.cleared_mask))
	return {"seed": int(current_log.world_seed), "guide": current_log.guide_enabled,
		"entries": stamps, "first_mask": int(current_log.get("first_mask", 0))}


static func _keeps_journal(slot: int, sim: Simulation, prior: Dictionary, next: Dictionary) -> bool:
	if prior.is_empty():
		return true
	if next.is_empty() or next.seed != prior.seed:
		return false
	for id in prior.entries:
		if next.entries.get(id) != prior.entries[id]:
			return false
	# 引导允许主动开关，但不能被更早读取的旧会话偷偷改回。
	if next.guide != prior.guide:
		var origin := _session(sim)
		return not origin.is_empty() and origin.slot == slot and origin.revision == _revision(slot)
	return true


## 只保留已核验的收据。旧档/未接单为空，首点后仅可追加终点，不从现有库存倒推。
static func _survey_marks(order: Dictionary) -> Dictionary:
	if order.get("stage", 0) == 0:
		return {}
	var out := {"bank": Vector3i(int(order.world_seed), int(order.level_id), int(order.first_tick))}
	if order.stage == 2:
		out.claimed_tick = int(order.claimed_tick)
		out.grant = {}
		for id in order.grant:
			out.grant[id] = int(order.grant[id])
	return out


## 即使上次读档失败，暂停时的自动保存也不能覆盖未来版本或唯一可恢复的文件。
static func _write(slot: int, sim: Simulation, archive: bool, checkpoint := 0, expected_revision := "") -> bool:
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
	var history := _history_digest(data.planet.archive)
	var marks := _journal_marks(data)
	var survey := _survey_marks(data.recovery)
	if not archive:
		# 同代另一读者可能仍持有未达世界。只有玩家主动替换/恢复旧档可以改变已确认的历史。
		var issued := _file(slot, SAVE if rotate else BACKUP)
		var trusted := known if rotate else known_backup
		var prior := previous if rotate else backup
		var recorded: String = _checked[issued].history if trusted \
			else _history_digest(prior.get("planet", {}).get("archive", {}))
		if not recorded.is_empty() and recorded != history:
			return false
		var earlier: Dictionary = _checked[issued].journal if trusted else _journal_marks(prior)
		# 已签发回顾不能移入同一步稍后发生的交易；v21 首达迁移前没有任何里程碑收据。
		if not recorded.is_empty() and earlier.get("first_mask", 0) != marks.first_mask:
			return false
		if not _keeps_journal(slot, sim, earlier, marks):
			return false
		var ledger: Dictionary = _checked[issued].survey if trusted else _survey_marks(prior.get("recovery", {}))
		for key in ledger:
			if ledger[key] != survey.get(key):
				return false
	data.saved_at = _clock()
	if data.saved_at < 1 or data.saved_at > Policy.MAX_WALL_TIME:
		return false
	var wall := 0
	if archive:
		wall = sim.get_meta(&"archive_wall", 0)
	elif rotate:
		wall = _checked[_file(slot, SAVE)].wall if known else int(previous.get("last_wall_time", 0))
	else:
		wall = _checked[_file(slot, BACKUP)].wall if known_backup else int(backup.get("last_wall_time", 0))
	# 常规保存维护该世界的最高水位；离线事务只结至准备时刻，绝不截断为 12 小时。
	if checkpoint != 0 and checkpoint <= wall:
		return false
	data.last_wall_time = checkpoint if checkpoint != 0 else maxi(wall, data.saved_at)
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
	# 不在两次文件提交之间让出主线程。复核涵盖暂存、反序列化所耗的时间。
	var digest := content.sha256_text()
	if not expected_revision.is_empty() and (digest != FileAccess.get_sha256(_file(slot, TEMP)) \
			or expected_revision != _revision(slot)):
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
		# 还原主档名；若文件系统仍阻止更名，load_into 也可直接读有效备份。
		if rotate and not dir.file_exists(SAVE):
			dir.rename(BACKUP, SAVE)
		return false
	if archive and dir.rename(PREVIOUS + ".tmp", PREVIOUS) != OK:
		# 提交归档失败时回到原进度，避免确认恢复时只剩一份误写的新局。
		dir.rename(BACKUP, SAVE)
		return false
	_checked[main_path] = {"digest": digest, "saved_at": data.saved_at, "wall": data.last_wall_time, "history": history,
		"journal": marks, "survey": survey}
	_writes[slot] = int(_writes.get(slot, 0)) + 1
	return true
