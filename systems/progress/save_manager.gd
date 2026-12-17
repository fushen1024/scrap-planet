class_name SaveManager
extends RefCounted

## 用户目录本身就是 1 号槽。旧版本不用搬迁文件，2、3 号槽各有自己的主档和备份。
const Codec := preload("res://systems/progress/save_codec.gd")
const Policy := preload("res://systems/progress/offline_policy.gd")
const Migration := preload("res://systems/progress/world_migration.gd")
const DepotUpgrade := preload("res://systems/progress/depot_line_upgrade.gd")
const PRE_MIGRATION := "pre_migration"
const FIELD_RUNTIME := "res://systems/world/field_sweeper_controller.gd"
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
# 仅进程内总量；不写文件，不记录存档名、内容、坐标或设备标识。
static var _save_metrics := {}


# 暂停票只在本进程有效。载入同一内容的第二个 Simulation 也不能领取或释放它。
static var _active_owner := 0
static var _solar_owner := 0
static var _depot_line_owner := 0
static var _sweeper_dispatch_owner := 0
static var _field_sweep_owner := 0
static var _field_attempt := 0
static var _lease_id := 0
static var _pause := {}


static func take_save_metrics() -> Dictionary:
	var result := _save_metrics
	_save_metrics = {}
	return result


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
		"seed": sim.state.world_seed, "schema": sim.storage_schema(), "digest": main.digest,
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
static func _revision(slot: int, files: Variant = null) -> String:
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
		if files is Dictionary:
			files[name] = digest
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
	if not _recover_depot_upgrade(slot):
		return {"ok": false, "error": "升版存档尚未核对，请勿用旧版打开"}
	return _open_continue(slot, now, {})


static func _open_continue(slot: int, now: int, expected: Dictionary) -> Dictionary:
	var revision := _revision(slot)
	if not expected.is_empty() and expected.revision != revision:
		return _stale()
	var main := _read(slot, SAVE)
	var backup := _read(slot, BACKUP)
	if revision.is_empty() or Codec.unknown_version(main) or Codec.unknown_version(backup) \
			or not _saved_role_pair(_depot_upgrade_state(slot), main, backup):
		return {"ok": false, "error": "存档已保护，请选择其他位置"}
	var sim := Simulation.new()
	var names := [SAVE, BACKUP] if expected.is_empty() else [SAVE]
	for name in names:
		var data := main if name == SAVE else backup
		if data.is_empty():
			continue
		if not sim._restore_session(data).ok:
			var conflict := Codec.migration_error(data)
			if not conflict.is_empty():
				return {"ok": false, "error": conflict}
			continue
		if revision != _revision(slot):
			return _stale()
		var wall: Variant = int(data.last_wall_time) if data.has("last_wall_time") else null
		var source := {"slot": slot, "generation": _generation, "revision": revision,
			"last_wall_time": wall, "tick": sim.state.tick}
		var plan := Policy.plan(wall, now, sim.state.tick)
		if not plan.ok:
			return {"ok": false, "error": "无法推进至目标时间"}
		var initial := sim.snapshot()
		var untouched := ""
		if plan.target_tick == sim.state.tick:
			untouched = JSON.stringify(initial, "", true, true).sha256_text()
		sim.state.industry.production._bind_pending(sim)
		sim.state.power.require_session()
		sim.set_meta(&"save_generation", -1)
		sim.set_meta(&"pending_continue", {"source": source.duplicate(), "name": name, "plan": plan,
			"world": sim.state.get_instance_id(), "unchanged": untouched, "player": _player_stamp(initial),
			"first_ending": data.schema_version >= 21 and sim.state.planet.completed_tick < 0})
		if sim.storage_schema() == Migration.FIELD_SWEEPER_SCHEMA and plan.target_tick > source.tick:
			if not Codec.valid_field_envelope(initial.get("field_sweeps")):
				return {"ok": false, "code": &"runtime_unavailable", "error": "野外派工协议不匹配，存档未修改"}
			_field_attempt += 1
			var scope := {"slot": slot, "generation": _generation, "revision": revision,
				"lease": _field_attempt, "candidate": sim.get_instance_id(), "world": sim.state.get_instance_id(),
				"source_tick": source.tick, "target_tick": plan.target_tick}
			if not sim.has_method(&"_bind_offline_field_evidence") \
					or not is_same(sim.call(&"_bind_offline_field_evidence", scope.duplicate()), true):
				return {"ok": false, "code": &"runtime_unavailable", "error": "野外作业证据不可用，存档未修改"}
			var pending: Dictionary = sim.get_meta(&"pending_continue")
			pending.field_scope = scope
			pending.field_before = initial.field_taken.duplicate()
			pending.field_assignments = initial.field_sweeps.assignments.duplicate(true)
			pending.field_protocol = Codec.field_envelope_version(initial.field_sweeps)
			var prior_jobs := {}
			for job in initial.field_sweeps.jobs:
				prior_jobs[job.device] = job.id
			pending.field_jobs = prior_jobs
		return {"ok": true, "error": "", "simulation": sim, "source": source, "now": now}
	return {"ok": false, "error": "读取失败，已保留原档"}


## 以已恢复的候选为基准，包含 v3 超额货舱等合法迁移结果。时效增益、艇货和水站
## 都可能随自动系统变化，不把它们当作玩家动作。零秒路径另核对完整快照。
static func _player_stamp(snapshot: Dictionary) -> String:
	var row := {}
	for key in ["schema_version", "world_seed", "generator_version", "world_size", "level_id", "map_id",
			"seed", "robot", "hp", "hp_max", "base_capacity", "cargo_capacity", "temp_capacity", "upgrades",
			"cargo", "visited", "waypoints", "unlocked_level", "field_taken", "gate_inside", "buff_timer"]:
		if snapshot.has(key):
			row[key] = snapshot[key]
	row.equipment = snapshot.water.equipment
	row.diving = snapshot.water.get("diving", false)
	return JSON.stringify(row, "", true, true).sha256_text()


## 校验通过后仅对比较用副本归一化领取集合，公开的玩家戳永不省略该字段。
static func _continued_player_stamp(sim: Simulation, claim: Dictionary, snap: Dictionary) -> String:
	if not claim.has("field_scope"):
		return _player_stamp(snap)
	if snap.get("schema_version") != Migration.FIELD_SWEEPER_SCHEMA or not sim.has_method(&"_checked_offline_field_delta"):
		return ""
	var raw = snap.get("field_sweeps")
	if Codec.field_envelope_version(raw) != claim.get("field_protocol") \
			or raw.assignments != claim.get("field_assignments"):
		return ""
	# 首期只续步开槽时已有的一趟，不能在离线期间把整地形分配变成新出发授权。
	var seen := {}
	for job in raw.jobs:
		if not job is Dictionary or not job.get("device") is String or not job.get("id") is String \
				or seen.has(job.device) or claim.field_jobs.get(job.device) != job.id:
			return ""
		seen[job.device] = true
	var geo = sim.state.water.geo
	if geo == null:
		return ""
	var original = claim.get("field_before")
	var after = snap.get("field_taken")
	var delta = sim.call(&"_checked_offline_field_delta", claim.field_scope.duplicate())
	if not original is Array or not after is Array or not delta is Array \
			or after.size() > geo.field_limit() or delta.size() > after.size():
		return ""
	var ids := {}
	for id in original:
		if not id is String or ids.has(id):
			return ""
		ids[id] = true
	for id in delta:
		if not id is String or id.is_empty() or ids.has(id) or geo.field_owner(id) <= 0:
			return ""
		ids[id] = true
	if after.size() != ids.size():
		return ""
	for id in after:
		if not id is String or not ids.erase(id):
			return ""
	if not ids.is_empty():
		return ""
	var compare := snap.duplicate()
	compare.field_taken = original
	return _player_stamp(compare)


## 复核同一槽、同一代、同一候选。磁盘来源从未混用 backup 的世界和 main 的水位。
static func _pending(source: Variant, sim: Simulation) -> Dictionary:
	if not source is Dictionary or sim == null or sim.state == null:
		return {}
	var claim: Dictionary = sim.get_meta(&"pending_continue", {})
	if claim.is_empty() or claim.source != source or source.generation != _generation \
			or claim.world != sim.state.get_instance_id() or sim.state.tick != claim.plan.target_tick:
		return {}
	var snapshot := sim.snapshot()
	if claim.get("player") != _continued_player_stamp(sim, claim, snapshot):
		return {}
	if not claim.unchanged.is_empty() and claim.unchanged != JSON.stringify(snapshot, "", true, true).sha256_text():
		return {}
	var slot: int = source.slot
	if source.revision != _revision(slot):
		return {}
	var current := _read(slot, claim.name)
	if current.is_empty() or Codec.unknown_version(current) or current.get("tick") != source.tick \
			or current.get("last_wall_time") != source.last_wall_time:
		return {}
	# 等级相同也可能先拆后升并消耗了套件，不能只比较最终等级。
	if sim.state.industry.has_bench_player_action():
		return {}
	# 即使试制、购图、编辑后又切回原版，候选仍不能夹带手动操作。
	if sim.state.industry.production.has_player_action():
		return {}
	# 只允许自动系统推进。按同一份已验证来源核对，步号正确也不能夹带移动或调查确认。
	if sim.state.industry.has_salvaged():
		return {}
	if sim.state.auxiliary.has_player_action():
		return {}
	if sim.state.ports.has_player_action() or sim.state.robot.pos != Vector2(current.robot.x, current.robot.y) \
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
		if sim.has_method(&"_clear_offline_field_evidence"):
			sim.call(&"_clear_offline_field_evidence")
	sim.set_meta(&"save_generation", _generation)
	_bind_ending(sim)
	# 仅成功发布/切换的会话替换选档缓存保护；摘要与取消不会重新绑定。
	var world := sim.state
	ConfigLoader._set_active_geography(sim, world.water.geo, world.world_seed, world.generator_version, world.world_size)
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
		# 换名失败时主档可能仍在，但旧备份已变化。只在主备仍匹配来源时提示可重试。
		var observed := _revision(source.slot)
		if observed.is_empty() or observed != source.revision:
			return {"ok": false, "error": "主档或备份未确认，请重新选档"}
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
	_depot_line_owner = 0
	_sweeper_dispatch_owner = 0
	ConfigLoader._set_active_geography()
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
	return _decode_save_text(f.get_as_text())


static func _decode_save_text(content: String) -> Dictionary:
	var parser := JSON.new()
	if parser.parse(content) != OK or not parser.data is Dictionary:
		return {}
	# 未来版本必须原样交给锁槽逻辑，不能因缺水位被误当作损坏档回退。
	var data: Dictionary = parser.data
	if Codec.unknown_version(data) or Codec.valid_checkpoint(data):
		return data
	# 可解析的 v45 即使坏水位也保留版本角色，不能误作空档被低版覆盖。
	var declared = data.get("schema_version")
	if (declared is int or declared is float) and declared == Migration.FIELD_SWEEPER_SCHEMA:
		return {"schema_version": declared, "last_wall_time": null}
	return {}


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
	if Codec.unknown_version(main) or Codec.unknown_version(backup) \
			or not _saved_role_pair(_depot_upgrade_state(active_slot), main, backup):
		return false
	for name in [SAVE, BACKUP]:
		var data := main if name == SAVE else backup
		if not data.is_empty() and sim.restore(data).ok:
			recovered = name == BACKUP
			sim.set_meta(&"save_generation", _generation)
			_bind_ending(sim)
			return true
		if not Codec.migration_error(data).is_empty():
			return false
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
	var total_devices: int = world.devices.size() + decoded.get("field_sweeps", []).size()
	for row in decoded.regions.values():
		total_devices += row.get("residents", []).size()
	var summary := {
		"level_id": world.level_id, "name": levels[world.level_id - 1].name,
		"world_seed": world.world_seed, "unlocked": decoded.unlocked, "devices": total_devices,
		"generator_version": world.generator_version, "world_size": world.world_size,

		"visited_count": decoded.visited.size(),
		"saved_at": int(saved) if (saved is float or saved is int) and saved > 0 and saved < 253402300800 else 0,
		"remaining": world.wastes.size(), "tick": world.tick,
	}
	var format := _schema_of(data)
	if format > WorldState.SCHEMA_VERSION:
		summary.storage_schema = format
	if format == Migration.FIELD_SWEEPER_SCHEMA:
		summary.field_protocol = decoded.get("field_envelope_version", 0)
	return summary


static func _verified(slot: int, name: String) -> bool:
	var file := _file(slot, name)
	return _checked.has(file) and _exists(slot, name) and FileAccess.get_sha256(file) == _checked[file].digest


static func _inspect(slot: int, copies := {}) -> Dictionary:
	var row := {"slot": slot, "status": "empty", "previous": {}, "saved_at": 0}
	var format := _depot_upgrade_state(slot)
	if format.kind == &"pending":
		row.status = "upgrade_pending"
		return row
	if format.kind == &"locked":
		row.status = "damaged"
		row.error = "升级记录异常，已保护存档"
		return row
	var main: Dictionary = _read(slot, SAVE) if copies.is_empty() else copies[SAVE].data
	var backup: Dictionary = _read(slot, BACKUP) if copies.is_empty() else copies[BACKUP].data
	if Codec.unknown_version(main) or Codec.unknown_version(backup):
		row.status = "future"
		return row
	if not _saved_role_pair(format, main, backup):
		row.status = "damaged"
		row.error = "主档与备份的保存格式不一致，已保护存档"
		return row
	if _exists(slot, SAVE) or _exists(slot, BACKUP) or _exists(slot, PREVIOUS):
		row.status = "damaged"
	for name in [SAVE, BACKUP]:
		var source := main if name == SAVE else backup
		var problem := {}
		var decoded := Codec.inspect_storage(source, problem)
		if not decoded.is_empty():
			row.merge(_summary(source, decoded), true)
			row.status = "ready" if name == SAVE else "backup"
			break
		if problem.has("error"):
			row.status = "damaged"
			row.error = problem.error
			return row
	if _exists(slot, PREVIOUS):
		var prior: Dictionary = _read(slot, PREVIOUS) if copies.is_empty() else copies[PREVIOUS].data
		var archive_problem := {}
		var verified := Codec.inspect_storage(prior, archive_problem)
		if not verified.is_empty():
			row.previous = _summary(prior, verified)
		else:
			row.archive_locked = true
			row.archive_error = archive_problem.get("error", "")
	return row


## 确认页读取的身份只用于已经是连续世界的槽，不给旧版换生成器。
static func prepare_continuity_restart(slot: int) -> Dictionary:
	var identity := _continuity_restart_source(slot)
	var copies := _read_continuity_restart(slot, identity)
	if copies.is_empty():
		return _stale()
	var row := _inspect(slot, copies)
	var origin := _restart_origin(row)
	if origin.is_empty() or row.get("generator_version") != ConfigLoader.CONTINUITY_GENERATOR_VERSION \
			or row.get("world_size") not in [ConfigLoader.DEFAULT_WORLD_SIZE, ConfigLoader.COMPACT_WORLD_SIZE] \
			or row.get("archive_locked", false) or identity != _continuity_restart_source(slot):
		return _stale()
	return {"ok": true, "source": {"identity": identity, "origin": origin}, "row": row}


static func _restart_origin(row: Dictionary) -> String:
	match row.status:
		"ready": return SAVE
		"backup": return BACKUP
	return ""


static func _continuity_restart_source(slot: int) -> Dictionary:
	if slot < 1 or slot > SLOT_COUNT:
		return {}
	var root := DirAccess.open(directory)
	if root == null or (slot != 1 and root.is_link("slot_%d" % slot)):
		return {}
	var dir := DirAccess.open(_folder(slot))
	if dir == null:
		return {}
	for name in [SAVE, BACKUP, PREVIOUS]:
		if dir.is_link(name) or dir.dir_exists(name):
			return {}
	var files := {SAVE: "-", BACKUP: "-"}
	var revision := _revision(slot, files)
	var archive := _rotation_digest(slot, dir, PREVIOUS)
	if revision.is_empty() or archive.is_empty():
		return {}
	files[PREVIOUS] = archive
	return {"revision": revision, "files": files, "generation": _generation}


## 只对确认的重启读原始字节。存在但打不开不是损坏备份或空档；摘要与解码必须来自同一份读取。
static func _read_continuity_restart(slot: int, identity: Dictionary) -> Dictionary:
	if identity.is_empty():
		return {}
	var dir := DirAccess.open(_folder(slot))
	if dir == null:
		return {}
	var copies := {}
	for name in [SAVE, BACKUP, PREVIOUS]:
		if dir.is_link(name) or dir.dir_exists(name):
			return {}
		var digest: String = identity.files[name]
		if digest == "-":
			if dir.file_exists(name):
				return {}
			copies[name] = {"text": "", "data": {}}
			continue
		var file := FileAccess.open(_file(slot, name), FileAccess.READ)
		if file == null:
			return {}
		var length := file.get_length()
		var bytes := file.get_buffer(length) if length > 0 else PackedByteArray()
		file.close()
		var hasher := HashingContext.new()
		if bytes.size() != length or hasher.start(HashingContext.HASH_SHA256) != OK \
				or (not bytes.is_empty() and hasher.update(bytes) != OK) or hasher.finish().hex_encode() != digest:
			return {}
		var content := bytes.get_string_from_utf8()
		copies[name] = {"text": content, "data": _decode_save_text(content)}
	return copies


## 仅在选定存档成功加载或新档安全落盘后，才提交切换。
## 空槽可显式指定世界；重启只可带确认凭证，以同一连续世界代和尺寸重开。
static func start_slot(slot: int, action: String, world_seed: int = ConfigLoader.DEFAULT_WORLD_SEED,
		generator_version := 0, world_size := Vector2i.ZERO, restart_source := {}) -> Dictionary:
	if slot < 1 or slot > SLOT_COUNT or action not in ["continue", "new", "replace", "restore"]:
		return {"ok": false, "error": "无效的存档操作"}
	if action == "continue" and not _recover_depot_upgrade(slot):
		return {"ok": false, "error": "升版存档尚未核对，请勿用旧版打开"}
	if action in ["new", "replace"] and (world_seed < 0 or world_seed > ConfigLoader.MAX_WORLD_SEED):
		return {"ok": false, "error": "种子超出范围"}
	var explicit := generator_version != 0 or world_size != Vector2i.ZERO
	var restarting_continuity := action == "replace" and explicit
	if explicit:
		if (action != "new" and not restarting_continuity) or not ConfigLoader.is_global(generator_version) \
				or world_size not in [ConfigLoader.DEFAULT_WORLD_SIZE, ConfigLoader.COMPACT_WORLD_SIZE]:
			return {"ok": false, "error": "无法指定此世界，请重新选档"}
	var restart_identity := {}
	var restart_copies := {}
	if restarting_continuity:
		restart_identity = _continuity_restart_source(slot)
		if generator_version != ConfigLoader.CONTINUITY_GENERATOR_VERSION or restart_identity.is_empty() \
				or restart_source.get("identity") != restart_identity:
			return _stale()
		restart_copies = _read_continuity_restart(slot, restart_identity)
		if restart_copies.is_empty():
			return _stale()
	elif not restart_source.is_empty():
		return _stale()
	var revision := _revision(slot) if action == "new" else str(restart_identity.get("revision", ""))
	if action == "new" and revision.is_empty():
		return _stale()
	var row := _inspect(slot, restart_copies)
	restart_copies.clear()
	if row.status in ["damaged", "future", "upgrade_pending"]:
		return {"ok": false, "error": row.get("error", "存档已保护，请选择其他位置")}
	if (row.status == "empty") != (action == "new"):
		return {"ok": false, "error": "存档已变化，请重新选择"}
	if action in ["restore", "replace"] and not row.get("archive_error", "").is_empty():
		return {"ok": false, "error": row.archive_error}
	if restarting_continuity and (row.get("generator_version") != generator_version \
			or row.get("world_size") != world_size or restart_source.get("origin") != _restart_origin(row)):
		return _stale()
	if action == "restore" and row.previous.is_empty():
		return {"ok": false, "error": "没有可恢复的旧档"}
	if row.get("storage_schema") == Migration.FIELD_SWEEPER_SCHEMA:
		if action == "replace" and not restarting_continuity:
			return _stale()
		if action == "restore" and (row.previous.get("storage_schema") != Migration.FIELD_SWEEPER_SCHEMA \
				or row.previous.get("world_size") != row.get("world_size") \
				or row.previous.get("field_protocol") != row.get("field_protocol")):
			return {"ok": false, "error": "保留的旧格式归档不能直接覆盖已升级存档"}
	if action in ["replace", "restore"] and row.get("archive_locked", false):
		return {"ok": false, "error": "旧档受保护，无法替换"}
	var sim := Simulation.new()
	var current := BACKUP if row.status == "backup" else SAVE
	if action in ["new", "replace"]:
		var cfg := ConfigLoader.load_level_config(0, world_seed, generator_version, world_size)
		if cfg.is_empty() or cfg.get("world_size", Vector2i.ZERO) != world_size \
				or (generator_version != 0 and cfg.get("generator_version") != generator_version):
			return {"ok": false, "error": "世界配置不可用，未写入存档"}
		sim.setup(cfg)
		# 只有玩家明确新建或替换时才开启；普通预览、旧档迁移与撤销替换均不追弹。
		if not sim.state.journal.set_guide(sim.state, {"world_seed": world_seed, "enabled": true}).ok:
			return {"ok": false, "error": "无法初始化成长手册"}
	else:
		var data := _read(slot, PREVIOUS if action == "restore" else current)
		if not sim._restore_session(data).ok:
			return {"ok": false, "error": "读取失败，已保留原档"}
		if action == "restore":
			# 手动恢复归档不会追发历史收益，也不能因回拨抹去该档的高水位。
			sim.set_meta(&"archive_wall", int(data.get("last_wall_time", 0)))
	# 已升版的槽允许按原按钮重开/恢复，但只改内容，不降低槽的保存格式。
	var selected_format := int(row.get("storage_schema", WorldState.SCHEMA_VERSION))
	if action in ["replace", "restore"] and selected_format > WorldState.SCHEMA_VERSION \
			and sim.storage_schema() < selected_format:
		var same_format := sim.snapshot()
		same_format.schema_version = selected_format
		if selected_format == Migration.FIELD_SWEEPER_SCHEMA:
			# 明确重开已升版的同槽，不是新槽升版；保留已确认格式，往返账从空开始。
			same_format.field_sweeps = Codec.new_field_envelope(int(row.field_protocol))
		if not sim._restore_session(same_format).ok:
			return _stale()
	if action == "new" and (_exists(slot, PREVIOUS) or _exists(slot, SAVE) or _exists(slot, BACKUP)):
		return _stale()
	if restarting_continuity and restart_identity != _continuity_restart_source(slot):
		return _stale()
	if action != "continue" and not _write(slot, sim, action != "new", 0, revision, restart_source):
		return {"ok": false, "error": "保存失败，请检查剩余空间"}
	return _activate(slot, row.status == "backup" and action == "continue", sim)


## 只在激活时绑定首达会话。换区沿用同一星球；复制候选、切槽、重载都不是旧事件的接受者。
static func _bind_ending(sim: Simulation) -> void:
	sim.state.power.require_session()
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


## 同代 load_into 也可读进度，但不会成为活动所有者。只读内存，不查询存档。
static func owns_active_session(sim: Simulation) -> bool:
	return sim != null and sim.get_instance_id() == _active_owner \
		and sim.get_meta(&"save_generation", -1) == _generation and not _session(sim).is_empty()


## v43 事务只由这个命令入口签发。提交标记不跨模拟、不跨调用，也不写入存档。
static func committing_depot_line(sim: Simulation) -> bool:
	return sim != null and _depot_line_owner != 0 and _depot_line_owner == sim.get_instance_id() \
		and owns_active_session(sim)


static func _depot_result(code: StringName) -> Dictionary:
	return {"ok": false, "code": code, "events": [], "data": {}}


static func _depot_upgrade_state(slot: int) -> Dictionary:
	var root := DirAccess.open(directory)
	if slot < 1 or slot > SLOT_COUNT or (slot != 1 and root != null and root.is_link("slot_%d" % slot)):
		return {"kind": &"locked"}
	var folder := _folder(slot)
	var depot := DepotUpgrade.state(folder, slot)
	var sweeper := DepotUpgrade.state(folder, slot, Migration.SWEEPER_SCHEMA)
	var field := DepotUpgrade.state(folder, slot, Migration.FIELD_SWEEPER_SCHEMA)
	if depot.kind == &"locked" or sweeper.kind == &"locked" or field.kind == &"locked" \
			or (depot.kind == &"pending" and (sweeper.kind != &"plain" or field.kind != &"plain")) \
			or (sweeper.kind == &"pending" and field.kind != &"plain"):
		return {"kind": &"locked"}
	if field.kind != &"plain":
		field.schema = Migration.FIELD_SWEEPER_SCHEMA
		field.field_protocol = int(field.marker.get("field_protocol", Migration.FIELD_SWEEPER_PRIOR_PROTOCOL))
		return field
	if sweeper.kind != &"plain":
		sweeper.schema = Migration.SWEEPER_SCHEMA
		return sweeper
	depot.schema = Migration.DRAIN_SCHEMA if depot.kind != &"plain" else WorldState.SCHEMA_VERSION
	return depot


## 选档列表只读。只有继续动作可以完成新版主备，或回滚未提交的意向。
static func _recover_depot_upgrade(slot: int) -> bool:
	var state := _depot_upgrade_state(slot)
	if state.kind != &"pending":
		return state.kind != &"locked"
	var result := DepotUpgrade.finish(_folder(slot), slot, state.schema)
	if result not in [&"committed", &"not_committed"]:
		return false
	for role in [SAVE, BACKUP]:
		_checked.erase(_file(slot, role))
	_writes[slot] = int(_writes.get(slot, 0)) + 1
	return true


static func _schema_of(data: Dictionary) -> int:
	var raw = data.get("schema_version", 0)
	return int(raw) if (raw is int or raw is float) and is_finite(float(raw)) \
		and raw >= 3 and raw <= Migration.FIELD_SWEEPER_SCHEMA and int(raw) == raw else 0


## 已升级槽只用同格式主/备；较旧正常角色混入时保护，不静默回退。
static func _saved_role_pair(format: Dictionary, primary: Dictionary, secondary: Dictionary) -> bool:
	return _depot_schema_pair(format, _schema_of(primary), _schema_of(secondary),
			Codec.field_envelope_version(primary.get("field_sweeps")), Codec.field_envelope_version(secondary.get("field_sweeps")))


static func _depot_schema_pair(format: Dictionary, primary: int, secondary: int,
		main_field := 0, back_field := 0) -> bool:
	var actual := maxi(primary, secondary)
	if actual == Migration.FIELD_SWEEPER_SCHEMA:
		var expected: int = format.get("field_protocol", 0)
		if format.kind != &"floor" or format.schema != actual \
				or expected not in [Migration.FIELD_SWEEPER_PRIOR_PROTOCOL, Migration.FIELD_SWEEPER_PROTOCOL] \
				or (primary == actual and main_field != expected) or (secondary == actual and back_field != expected):
			return false
	if format.kind not in [&"plain", &"floor"] or (format.kind == &"floor" and actual != format.schema):
		return false
	return actual <= WorldState.SCHEMA_VERSION or (primary in [0, actual] and secondary in [0, actual])


static func commit_depot_line(sim: Simulation, payload: Dictionary) -> Dictionary:
	var action = payload.get("action")
	var session := _session(sim)
	if not action is String or action not in ["start", "cancel", "disconnect"] \
			or _depot_line_owner != 0 or _sweeper_dispatch_owner != 0 or _field_sweep_owner != 0 or not owns_active_session(sim) or session.is_empty():
		return _depot_result(&"invalid_command")
	var slot := active_slot
	var identity := _continuity_restart_source(slot)
	if identity.is_empty() or session.revision != identity.revision:
		return _depot_result(&"stale_source")
	var copies := _read_continuity_restart(slot, identity)
	if copies.is_empty():
		return _depot_result(&"stale_source")
	var format := _depot_upgrade_state(slot)
	var old_schema := sim.storage_schema()
	if old_schema == 42 and action == "start" and format.kind == &"plain" \
			and not Codec.unknown_version(copies[SAVE].data) and not Codec.unknown_version(copies[BACKUP].data) \
			and (_schema_of(copies[SAVE].data) != 42 or Codec.inspect_storage(copies[SAVE].data).is_empty()):
		return _depot_result(&"v42_main_required")
	if Codec.unknown_version(copies[SAVE].data) or Codec.unknown_version(copies[BACKUP].data) \
			or not _saved_role_pair(format, copies[SAVE].data, copies[BACKUP].data):
		return _depot_result(&"restore_required")
	if old_schema not in [42, Migration.DRAIN_SCHEMA, Migration.SWEEPER_SCHEMA, Migration.FIELD_SWEEPER_SCHEMA] \
			or (old_schema == 42 and (format.kind != &"plain" or action != "start")) \
			or (old_schema > 42 and old_schema not in [_schema_of(copies[SAVE].data), _schema_of(copies[BACKUP].data)]):
		return _depot_result(&"invalid_command")
	copies.clear()
	var before := sim.snapshot()
	_depot_line_owner = sim.get_instance_id()
	var result := sim.submit({"type": "depot_line", "payload": payload})
	_depot_line_owner = 0
	if not result.ok:
		return result
	var target := maxi(old_schema, Migration.DRAIN_SCHEMA)
	var upgrade := {"identity": identity, "prior_format": format, "phase": &"not_committed",
		"source": old_schema, "target": target} if old_schema == 42 else {}
	if sim.storage_schema() == target and _write(slot, sim, false, 0, identity.revision, {}, upgrade):
		session.revision = _revision(slot)
		session.recorded = sim.state.planet.completed_tick
		if session.seen or session.recorded < 0:
			session.tick = sim.state.tick
		return result
	var phase: StringName = upgrade.get("phase", &"not_committed")
	if phase == &"not_committed" and identity == _continuity_restart_source(slot) \
			and _depot_upgrade_state(slot) == format and rollback_unwritten(sim, before):
		return _depot_result(&"write_failed")
	# 已写入的 v43 副本不从旧内存快照恢复。只允许从重新选档的恢复入口继续。
	sim.set_meta(&"resume_lock", 0)
	return _depot_result(&"pending_finalize" if phase == &"pending_finalize" else &"restore_required")


## 已签报价也只能由这一单次同步写盘入口消耗，不授权预览或离线副本。
static func committing_sweeper_dispatch(sim: Simulation) -> bool:
	return sim != null and _sweeper_dispatch_owner != 0 and _sweeper_dispatch_owner == sim.get_instance_id() \
		and owns_active_session(sim)


static func commit_sweeper_dispatch(sim: Simulation, payload: Dictionary) -> Dictionary:
	var session := _session(sim)
	if _sweeper_dispatch_owner != 0 or _depot_line_owner != 0 or _field_sweep_owner != 0 \
			or session.is_empty() or not owns_active_session(sim):
		return _depot_result(&"invalid_command")
	var slot := active_slot
	var identity := _continuity_restart_source(slot)
	if identity.is_empty() or session.revision != identity.revision:
		return _depot_result(&"stale_source")
	var copies := _read_continuity_restart(slot, identity)
	if copies.is_empty():
		return _depot_result(&"stale_source")
	var format := _depot_upgrade_state(slot)
	var old_schema := sim.storage_schema()
	var main := _schema_of(copies[SAVE].data)
	var back := _schema_of(copies[BACKUP].data)
	if Codec.unknown_version(copies[SAVE].data) or Codec.unknown_version(copies[BACKUP].data) \
			or not _saved_role_pair(format, copies[SAVE].data, copies[BACKUP].data):
		return _depot_result(&"restore_required")
	if old_schema not in [WorldState.SCHEMA_VERSION, Migration.DRAIN_SCHEMA, Migration.SWEEPER_SCHEMA, Migration.FIELD_SWEEPER_SCHEMA]:
		return _depot_result(&"invalid_command")
	if old_schema < Migration.SWEEPER_SCHEMA \
			and (main != old_schema or Codec.inspect_storage(copies[SAVE].data).is_empty()):
		return _depot_result(&"dispatch_main_required")
	if old_schema >= Migration.SWEEPER_SCHEMA and old_schema not in [main, back]:
		return _depot_result(&"restore_required")
	copies.clear()
	var before := sim.snapshot()
	_sweeper_dispatch_owner = sim.get_instance_id()
	var result := sim.submit({"type": "sweeper_dispatch", "payload": payload})
	_sweeper_dispatch_owner = 0
	if not result.ok:
		return result
	var upgrade := {"identity": identity, "prior_format": format, "phase": &"not_committed",
		"source": old_schema, "target": Migration.SWEEPER_SCHEMA} if old_schema < Migration.SWEEPER_SCHEMA else {}
	if sim.storage_schema() == maxi(old_schema, Migration.SWEEPER_SCHEMA) \
			and _write(slot, sim, false, 0, identity.revision, {}, upgrade):
		session.revision = _revision(slot)
		session.recorded = sim.state.planet.completed_tick
		if session.seen or session.recorded < 0:
			session.tick = sim.state.tick
		return result
	var phase: StringName = upgrade.get("phase", &"not_committed")
	if phase == &"not_committed" and identity == _continuity_restart_source(slot) \
			and _depot_upgrade_state(slot) == format and rollback_unwritten(sim, before):
		return _depot_result(&"write_failed")
	sim.set_meta(&"resume_lock", 0)
	return _depot_result(&"pending_finalize" if phase == &"pending_finalize" else &"restore_required")


## 只读能力。没有世界运行器、活动所有者、当前槽凭证时不允许确认。
static func field_sweep_capability(sim: Simulation) -> Dictionary:
	var result := {"ok": false, "code": &"invalid_command", "slot": 0, "source_generation": -1,
		"schema": 0, "field_protocol": 0, "target_schema": Migration.FIELD_SWEEPER_SCHEMA, "requires_upgrade": false,
		"cross_allowed": false}
	if sim == null or sim.state == null or not owns_active_session(sim):
		return result
	var schema := sim.storage_schema()
	result.slot = active_slot
	result.source_generation = _generation
	result.schema = schema
	result.requires_upgrade = schema < Migration.FIELD_SWEEPER_SCHEMA
	if not ResourceLoader.exists(FIELD_RUNTIME) or not sim.has_method(&"_field_stage_available") \
			or not is_same(sim.call(&"_field_stage_available"), true) \
			or not sim.has_method(&"_bind_offline_field_evidence") or not sim.has_method(&"_checked_offline_field_delta") \
			or not sim.has_method(&"field_envelope_version"):
		result.code = &"runtime_unavailable"
		return result
	if sim.state.generator_version != ConfigLoader.CONTINUITY_GENERATOR_VERSION \
			or schema not in [WorldState.SCHEMA_VERSION, Migration.DRAIN_SCHEMA,
				Migration.SWEEPER_SCHEMA, Migration.FIELD_SWEEPER_SCHEMA]:
		return result
	var origin := _session(sim)
	if origin.revision != _revision(active_slot):
		result.code = &"stale_source"
		return result
	var format := _depot_upgrade_state(active_slot)
	result.field_protocol = sim.call(&"field_envelope_version")
	if format.kind not in [&"plain", &"floor"] or (format.kind == &"floor" and format.schema != schema) \
			or (schema == Migration.FIELD_SWEEPER_SCHEMA and (format.kind != &"floor" \
				or result.field_protocol != format.get("field_protocol"))):
		result.code = &"restore_required"
		return result
	if result.requires_upgrade and recovered:
		result.code = &"field_main_required"
		return result
	result.ok = true
	result.cross_allowed = result.field_protocol != Migration.FIELD_SWEEPER_PRIOR_PROTOCOL
	result.code = &"ok"
	return result


## 唯一实机在本步从活动区移入现有已验证的跨区旅行账。
## 目标、身份、同意票、原有旅行/设备/外域任务均不可由这次首次落盘改写。
static func _field_cross_transferred(before: Dictionary, after: Dictionary, detail: Dictionary, quote: String) -> bool:
	var id = detail.get("device_id")
	var destination = detail.get("destination")
	var facility = detail.get("station")
	if not id is String or not destination is int or not facility is String or destination == before.get("level_id"):
		return false
	var field = after.get("field_sweeps")
	if Codec.field_envelope_version(field) != Migration.FIELD_SWEEPER_PROTOCOL:
		return false
	var previous: Dictionary = before.get("field_sweeps", Codec.new_field_envelope())
	if previous.jobs != field.jobs:
		return false
	var source_devices: Array = before.get("devices", []).duplicate(true)
	var departing := {}
	for index in source_devices.size():
		if source_devices[index].get("id") == id:
			departing = source_devices[index]
			source_devices.remove_at(index)
			break
	if departing.is_empty() or departing.get("cargo_used") != 0 or departing.get("cargo") != [] \
			or source_devices != after.get("devices"):
		return false
	var new_trips: Array = after.get("sweeper_transit", []).duplicate(true)
	var traveler := {}
	for index in new_trips.size():
		if new_trips[index].get("id") == id:
			traveler = new_trips[index]
			new_trips.remove_at(index)
			break
	if traveler.is_empty() or new_trips != before.get("sweeper_transit", []) \
			or not is_same(traveler.get("whole_region"), true) or not is_same(traveler.get("blocked"), false) \
			or traveler.get("source") != before.get("level_id") or traveler.get("target") != destination \
			or traveler.get("start_x") != departing.get("x") or traveler.get("start_y") != departing.get("y") \
			or traveler.get("grade") != departing.get("grade") or traveler.get("capacity") != departing.get("capacity") \
			or traveler.get("paused") != departing.get("paused") \
			or _history_digest(traveler.get("zones", {})) != _history_digest(departing.get("zones", {})) \
			or traveler.get("cursor") != 0 or traveler.get("offset") != 0.0:
		return false
	var old_assignments: Array = previous.assignments.filter(func(row): return row.device != id)
	var other_assignments: Array = []
	var owned := false
	for row in field.assignments:
		if row.get("device") == id:
			if owned or row.get("home") != destination or row.get("station") != facility \
					or row.get("consent") != quote or row.get("paused") != departing.get("paused"):
				return false
			owned = true
		else:
			other_assignments.append(row)
	return owned and old_assignments == other_assignments


## 域命令只能在本同步写盘入口消费报价，不信 UI/普通模拟/离线候选。
static func committing_field_sweep(sim: Simulation) -> bool:
	return sim != null and _field_sweep_owner != 0 and _field_sweep_owner == sim.get_instance_id() \
		and owns_active_session(sim)


static func commit_field_sweep(sim: Simulation, payload: Dictionary) -> Dictionary:
	var quote = payload.get("quote_id")
	if not quote is String or quote.length() != 64 or _field_sweep_owner != 0 \
			or _sweeper_dispatch_owner != 0 or _depot_line_owner != 0 or _solar_owner != 0:
		return _depot_result(&"invalid_command")
	for ch in quote:
		if not ch in "0123456789abcdef":
			return _depot_result(&"invalid_command")
	var cap := field_sweep_capability(sim)
	if not cap.ok:
		return _depot_result(cap.code)
	var slot: int = cap.slot
	var session := _session(sim)
	var identity := _continuity_restart_source(slot)
	if identity.is_empty() or session.revision != identity.revision:
		return _depot_result(&"stale_source")
	var copies := _read_continuity_restart(slot, identity)
	if copies.is_empty():
		return _depot_result(&"stale_source")
	var format := _depot_upgrade_state(slot)
	var main := _schema_of(copies[SAVE].data)
	var back := _schema_of(copies[BACKUP].data)
	if Codec.unknown_version(copies[SAVE].data) or Codec.unknown_version(copies[BACKUP].data) \
			or not _saved_role_pair(format, copies[SAVE].data, copies[BACKUP].data):
		return _depot_result(&"restore_required")
	var old_schema: int = cap.schema
	if cap.requires_upgrade and (main != old_schema or Codec.inspect_storage(copies[SAVE].data).is_empty()):
		return _depot_result(&"field_main_required")
	if old_schema not in [main, back]:
		return _depot_result(&"restore_required")
	copies.clear()
	var before := sim.snapshot()
	var upgrade := {"identity": identity, "prior_format": format, "phase": &"not_committed",
		"source": old_schema, "target": Migration.FIELD_SWEEPER_SCHEMA, "field": true,
		"consent": quote, "field_residents_before": before.devices.duplicate(true)} if cap.requires_upgrade else {}
	_field_sweep_owner = sim.get_instance_id()
	var result := sim.submit({"type": &"field_sweep", "payload": payload})
	var detail: Dictionary = result.get("data", {})
	var combined := is_same(detail.get("field_cross"), true)
	var proof_ok: bool = not combined or (cap.field_protocol != Migration.FIELD_SWEEPER_PRIOR_PROTOCOL \
		and _field_cross_transferred(before, sim.snapshot(), detail, quote))
	if combined and not upgrade.is_empty():
		upgrade.field_cross = proof_ok
	var saved: bool = result.ok and proof_ok and sim.storage_schema() == Migration.FIELD_SWEEPER_SCHEMA \
		and _write(slot, sim, false, 0, identity.revision, {}, upgrade)
	_field_sweep_owner = 0
	if saved:
		session.revision = _revision(slot)
		session.recorded = sim.state.planet.completed_tick
		if session.seen or session.recorded < 0:
			session.tick = sim.state.tick
		return result
	var phase: StringName = upgrade.get("phase", &"not_committed")
	if phase == &"not_committed" and identity == _continuity_restart_source(slot) and _depot_upgrade_state(slot) == format:
		if not result.ok and before == sim.snapshot():
			return result
		if rollback_unwritten(sim, before):
			return _depot_result(&"write_failed")
	# 磁盘可能已经写了新备。禁止旧内存会话抢写；从选档重新核实意向。
	sim.set_meta(&"resume_lock", 0)
	return _depot_result(&"pending_finalize" if phase == &"pending_finalize" else &"restore_required")


## 仅由 commit_solar 同步持有。影子能读报价，不持有付款权。
static func paying_solar(sim: Simulation) -> bool:
	return sim != null and _solar_owner != 0 and _solar_owner == _active_owner and _solar_owner == sim.get_instance_id()


## 选址确认必须仍在原会话。先查主备字节，再由 _write 在暂存后复查，落盘前不发布成功。
static func commit_solar(sim: Simulation, quote: Dictionary) -> Dictionary:
	var origin := _session(sim)
	if _solar_owner != 0 or origin.is_empty() or _active_owner != sim.get_instance_id() or sim.get_meta(&"save_generation", -1) != _generation \
			or origin.revision != _revision(active_slot) or origin.recorded != sim.state.planet.completed_tick:
		return {"ok": false, "code": &"stale_source", "events": [], "data": {}}
	var before := sim.snapshot()
	_solar_owner = sim.get_instance_id()
	var result := sim.submit({"type": "place_solar", "payload": quote})
	var written: bool = result.ok and _write(active_slot, sim, false, 0, origin.revision)
	_solar_owner = 0
	if not result.ok:
		return result
	if not written:
		var reverted := rollback_unwritten(sim, before)
		return {"ok": false, "code": &"save_failed" if reverted else &"reload_required", "events": [], "data": {}}
	origin.revision = _revision(active_slot)
	if origin.seen or origin.recorded < 0:
		origin.tick = sim.state.tick
	return result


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
	if _exists(slot, BACKUP):
		var old_digest := FileAccess.get_sha256(backup)
		if old_digest.is_empty() or old_digest == digest:
			return
		var head: Dictionary = _checked[main]
		var trusted := _verified(slot, BACKUP)
		if not trusted:
			var old := _read(slot, BACKUP)
			if Codec.unknown_version(old):
				return
			if (head.schema == Migration.FIELD_SWEEPER_SCHEMA or _schema_of(old) == Migration.FIELD_SWEEPER_SCHEMA) \
					and not _depot_schema_pair(_depot_upgrade_state(slot), head.schema, _schema_of(old),
						head.get("field_protocol", 0), Codec.field_envelope_version(old.get("field_sweeps"))):
				return
			if _legacy_source(old) and not _preserve_original(slot, BACKUP, old_digest):
				return
		else:
			var prior: Dictionary = _checked[backup]
			if (head.schema == Migration.FIELD_SWEEPER_SCHEMA or prior.schema == Migration.FIELD_SWEEPER_SCHEMA) \
					and not _depot_schema_pair(_depot_upgrade_state(slot), head.schema, prior.schema,
						head.get("field_protocol", 0), prior.get("field_protocol", 0)):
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
	var expected_revision: String = origin.revision if pending else ""
	# 观察副本即使能读出同代 v44，也不得用旧的在途/驻机进度覆盖已确认派遣。
	# _write 会对照当前主备核验此凭证；离线、归档与显式恢复走各自带凭证的入口。
	if sim.storage_schema() >= Migration.SWEEPER_SCHEMA:
		if not owns_active_session(sim):
			return false
		expected_revision = origin.revision
	if not _write(active_slot, sim, false, 0, expected_revision):
		return false
	if not origin.is_empty():
		origin.revision = _revision(active_slot)
		origin.recorded = sim.state.planet.completed_tick
		if not pending:
			origin.tick = sim.state.tick
	return true


static func _stage(slot: int, name: String, content: String) -> bool:
	if slot < 1 or slot > SLOT_COUNT or name not in [TEMP, PREVIOUS + ".tmp"]:
		return false
	var dir := DirAccess.open(_folder(slot))
	if dir == null or dir.is_link(name) or dir.dir_exists(name):
		return false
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
	out.first_gear = int(order.get("first_gear", WorldState.Water.DEEP))
	if order.stage == 2:
		out.claimed_gear = int(order.get("claimed_gear", WorldState.Water.DEEP))
		out.claimed_tick = int(order.claimed_tick)
		out.grant = {}
		for id in order.grant:
			out.grant[id] = int(order.grant[id])
	return out


## 即使上次读档失败，暂停时的自动保存也不能覆盖未来版本或唯一可恢复的文件。
## 只取已验证主档（或恢复用备份）上的独立机位。未选址的旧附场机组不受此门禁影响。
static func _solar_marks(data: Dictionary) -> Dictionary:
	var result := {}
	var sites: Dictionary = data.get("power", {}).get("sites", {})
	for key in sites:
		if sites[key].has("solar_anchor"):
			var a: Dictionary = sites[key].solar_anchor
			result[key] = Vector2i(int(a.x), int(a.y))
	return result


static func _keeps_solar(sim: Simulation, earlier: Dictionary, current: Dictionary) -> bool:
	if not paying_solar(sim):
		return current == earlier
	var key := str(sim.state.level_id)
	var remaining := current.duplicate()
	return not earlier.has(key) and remaining.erase(key) and remaining == earlier


## 只从已完整解码的候选取证。旧档的真实到访与容量要先做兼容转换，
## 不从最高编号、UI 摘要或未经核对的 JSON 里恢复。
static func _travel_marks(decoded: Dictionary) -> Dictionary:
	if decoded.is_empty():
		return {}
	var world: WorldState = decoded.world
	return {"seed": world.world_seed, "generator": world.generator_version, "size": world.world_size,
		"base": world.base_capacity, "legacy": decoded.unlocked, "visited": decoded.visited.duplicate(),
		"waypoints": decoded.waypoints.duplicate(), "wet": world.water.taken.duplicate(),
		"field": world.field_taken.duplicate()}


## 同一代次的另一读者也不能悄悄抹掉上次写盘后的新到访，或让野外和水域原生件重生。
## 只有明确替换/恢复整档才会跳过这一比较。
static func _keeps_travel(previous: Dictionary, next: Dictionary) -> bool:
	if previous.is_empty():
		return true
	for field in ["seed", "generator", "size", "base", "legacy"]:
		if previous[field] != next[field]:
			return false
	for field in ["visited", "waypoints", "wet", "field"]:
		for id in previous[field]:
			if not next[field].has(id):
				return false
	return true


static func _legacy_source(data: Dictionary) -> bool:
	var version = data.get("schema_version")
	return WorldState.SCHEMA_VERSION >= Migration.OPEN_SCHEMA and (version is int or version is float) \
		and is_finite(float(version)) and version >= 3 and version < Migration.OPEN_SCHEMA and int(version) == version


## 仅把严格前缀视为上次复制的未完成临时文件。分块读取，坏档不能迫使整份加载。
static func _migration_prefix(source: String, staging: String) -> bool:
	var original := FileAccess.open(source, FileAccess.READ)
	var partial := FileAccess.open(staging, FileAccess.READ)
	if original == null or partial == null:
		return false
	var remaining := partial.get_length()
	if remaining >= original.get_length():
		return false
	while remaining > 0:
		var amount := mini(remaining, 65536)
		var bytes := partial.get_buffer(amount)
		if bytes.size() != amount or bytes != original.get_buffer(amount):
			return false
		remaining -= amount
	return true


## 仅提交迁移时调用。来源固定为本槽的主、备或手动归档，绝不接受档案内的路径。
## 用原字节的哈希命名，换槽不共用，同内容即使从主档轮入备份也不再复制。
static func _preserve_original(slot: int, name: String, digest: String) -> bool:
	if slot < 1 or slot > SLOT_COUNT or name not in [SAVE, BACKUP, PREVIOUS] or digest.is_empty():
		return false
	var dir := DirAccess.open(_folder(slot))
	var source := _file(slot, name)
	if dir == null or dir.is_link(name) or dir.is_link(PRE_MIGRATION) or FileAccess.get_sha256(source) != digest:
		return false
	if not dir.dir_exists(PRE_MIGRATION) and dir.make_dir(PRE_MIGRATION) != OK:
		return false
	var copies := DirAccess.open(_file(slot, PRE_MIGRATION))
	if copies == null:
		return false
	var file := digest + ".json"
	var staging := file + ".part"
	var destination := _file(slot, PRE_MIGRATION).path_join(file)
	if copies.is_link(file) or copies.is_link(staging) or copies.dir_exists(file) or copies.dir_exists(staging):
		return false
	if copies.file_exists(file):
		return FileAccess.get_sha256(destination) == digest
	var staging_path := destination + ".part"
	# 完整副本可续交。只重建属于该原档的截断普通文件，不触及已完成副本或陌生内容。
	if copies.file_exists(staging):
		var staged_digest := FileAccess.get_sha256(staging_path)
		if staged_digest != digest:
			if staged_digest.is_empty() or not _migration_prefix(source, staging_path) \
					or copies.is_link(staging) or copies.dir_exists(staging) \
					or FileAccess.get_sha256(source) != digest or FileAccess.get_sha256(staging_path) != staged_digest \
					or copies.remove(staging) != OK:
				return false
	if not copies.file_exists(staging):
		var error := DirAccess.copy_absolute(ProjectSettings.globalize_path(source),
				ProjectSettings.globalize_path(staging_path))
		if error != OK:
			# 只清理本次新建失败的暂存，不清理原档或既有归档。
			if copies.file_exists(staging) and not copies.is_link(staging):
				copies.remove(staging)
			return false
	if FileAccess.get_sha256(staging_path) != digest or FileAccess.get_sha256(source) != digest \
			or copies.file_exists(file) or copies.rename(staging, file) != OK:
		return false
	return FileAccess.get_sha256(destination) == digest


## Windows rename 替换可能在拒绝移动源之前删除旧备份。每次写入单独创建
## 一个从不参与读档的同槽目录，不查询、复用或清理由其他写入留下的文件。
static func _rotation_digest(slot: int, dir: DirAccess, role: String) -> String:
	if dir.is_link(role) or dir.dir_exists(role):
		return ""
	return FileAccess.get_sha256(_file(slot, role)) if dir.file_exists(role) else "-"


static func _park_rotation(slot: int, dir: DirAccess, originals: Dictionary) -> String:
	for role in originals:
		if role not in [SAVE, BACKUP, PREVIOUS] or originals[role].is_empty() \
				or _rotation_digest(slot, dir, role) != originals[role]:
			return ""
	var nonce := Crypto.new().generate_random_bytes(16)
	if nonce.size() != 16:
		return ""
	var name := "pre_rotation_" + nonce.hex_encode()
	if dir.is_link(name) or dir.file_exists(name) or dir.dir_exists(name) or dir.make_dir(name) != OK:
		return ""
	var parked := DirAccess.open(_file(slot, name))
	if parked == null or dir.is_link(name):
		return ""
	for role in originals:
		if parked.file_exists(role) or parked.dir_exists(role) or parked.is_link(role):
			return ""
		var source := _file(slot, role)
		var copy := _file(slot, name.path_join(role))
		if DirAccess.copy_absolute(ProjectSettings.globalize_path(source), ProjectSettings.globalize_path(copy)) != OK \
				or dir.is_link(name) or parked.is_link(role) or FileAccess.get_sha256(copy) != originals[role] \
				or _rotation_digest(slot, dir, role) != originals[role]:
			return ""
	return name


static func _park_backup(slot: int, dir: DirAccess, digest: String) -> String:
	if dir.is_link(SAVE) or dir.is_link(TEMP):
		return ""
	return _park_rotation(slot, dir, {BACKUP: digest})


## 只处理当前写入创建且逐字节核验的副本。回填仅写空备档名；
## 二次 I/O 故障时原 P 仍留于隔离目录，下次正常写入不依赖它。
static func _finish_backup(slot: int, dir: DirAccess, name: String, originals: Dictionary, committed := "") -> void:
	if name.is_empty() or dir.is_link(name) or dir.is_link(SAVE) or dir.is_link(BACKUP) \
			or dir.dir_exists(SAVE) or dir.dir_exists(BACKUP):
		return
	var parked := DirAccess.open(_file(slot, name))
	var relative := name.path_join(BACKUP)
	var expected: String = originals[BACKUP]
	if parked == null or parked.is_link(BACKUP) or parked.dir_exists(BACKUP) \
			or FileAccess.get_sha256(_file(slot, relative)) != expected:
		return
	var main := FileAccess.get_sha256(_file(slot, SAVE)) if dir.file_exists(SAVE) else ""
	if committed.is_empty():
		if main != originals[SAVE]:
			return
		if not dir.file_exists(BACKUP):
			if dir.rename(relative, BACKUP) == OK and not dir.is_link(name):
				dir.remove(name)
			return
		if FileAccess.get_sha256(_file(slot, BACKUP)) != expected:
			return
	elif main != committed or not dir.file_exists(BACKUP) \
			or FileAccess.get_sha256(_file(slot, BACKUP)) != originals[SAVE]:
		return
	if parked.remove(BACKUP) == OK and not dir.is_link(name):
		dir.remove(name)


## 手动替换/恢复的保护只认当前一次独占目录。旧保护文件不是恢复入口。
static func _archive_roles_ok(dir: DirAccess) -> bool:
	for name in [SAVE, BACKUP, TEMP, PREVIOUS, PREVIOUS + ".tmp"]:
		if dir.is_link(name) or dir.dir_exists(name):
			return false
	return true


static func _restore_archive_member(slot: int, dir: DirAccess, parked: DirAccess, name: String,
		role: String, expected: String) -> void:
	if expected == "-" or dir.is_link(name) or parked.is_link(role) or parked.dir_exists(role) \
			or _rotation_digest(slot, dir, role) != "-":
		return
	var relative := name.path_join(role)
	if FileAccess.get_sha256(_file(slot, relative)) == expected:
		dir.rename(relative, role)


static func _discard_archive_escrow(slot: int, dir: DirAccess, parked: DirAccess, name: String,
		prior: Dictionary, candidate: String, rotate_main: bool) -> void:
	for role in [BACKUP if rotate_main else SAVE, PREVIOUS, "uncommitted.json"]:
		var digest: String = candidate if role == "uncommitted.json" else prior.get(role, "-")
		if digest != "-" and not dir.is_link(name) and not parked.is_link(role) and not parked.dir_exists(role) \
				and parked.file_exists(role) and FileAccess.get_sha256(_file(slot, name.path_join(role))) == digest:
			parked.remove(role)
	if not dir.is_link(name):
		dir.remove(name)


## 失败时只有可证的新主 N 可以撤回；O 只进空主名，旧 P/A 各只进空正规名。
## 如二次 I/O 失败，未恢复原件留在本次目录。读取和后续写入不会依赖它。
static func _finish_archive_rotation(slot: int, dir: DirAccess, name: String, prior: Dictionary,
		candidate: String, success: bool, installed := false, rotate_main := true) -> void:
	if name.is_empty() or dir.is_link(name) or not _archive_roles_ok(dir):
		return
	var parked := DirAccess.open(_file(slot, name))
	if parked == null:
		return
	var old_main: String = prior.get(SAVE, "-")
	var old_backup: String = prior.get(BACKUP, "-")
	var old_archive: String = prior.get(PREVIOUS, "-")
	var old_source := old_main if rotate_main else old_backup
	if success:
		if _rotation_digest(slot, dir, SAVE) == candidate and _rotation_digest(slot, dir, BACKUP) == old_source \
				and _rotation_digest(slot, dir, PREVIOUS) == old_source:
			_discard_archive_escrow(slot, dir, parked, name, prior, candidate, rotate_main)
		return
	if not rotate_main and _rotation_digest(slot, dir, BACKUP) != old_backup:
		return
	if installed and _rotation_digest(slot, dir, SAVE) == candidate \
			and _rotation_digest(slot, dir, BACKUP) == old_source \
			and not parked.file_exists("uncommitted.json") and not parked.dir_exists("uncommitted.json") \
			and not parked.is_link("uncommitted.json"):
		dir.rename(SAVE, name.path_join("uncommitted.json"))
	if rotate_main:
		if _rotation_digest(slot, dir, SAVE) == "-" and _rotation_digest(slot, dir, BACKUP) == old_main:
			dir.rename(BACKUP, SAVE)
		if _rotation_digest(slot, dir, SAVE) == old_main:
			_restore_archive_member(slot, dir, parked, name, BACKUP, old_backup)
	else:
		# 事故前便只能读正式备档。绝不消耗/晋升它；按原样保留缺主或坏主。
		_restore_archive_member(slot, dir, parked, name, SAVE, old_main)
	_restore_archive_member(slot, dir, parked, name, PREVIOUS, old_archive)
	if _rotation_digest(slot, dir, SAVE) == old_main and _rotation_digest(slot, dir, BACKUP) == old_backup \
			and _rotation_digest(slot, dir, PREVIOUS) == old_archive:
		_discard_archive_escrow(slot, dir, parked, name, prior, candidate, rotate_main)


static func _write(slot: int, sim: Simulation, archive: bool, checkpoint := 0,
		expected_revision := "", restart_source := {}, upgrade := {}) -> bool:
	# 连失败也记账；快照由模拟另计。编码后的事务包含校验读回、文件散列与轮换。
	var phase := [0, 0]
	var ok := _commit_slot(slot, sim, archive, checkpoint, expected_revision, phase, restart_source, upgrade)
	if phase[1] > 0:
		_save_metrics["save_write"] = int(_save_metrics.get("save_write", 0)) + (Time.get_ticks_usec() - phase[1])
		_save_metrics["save_encode"] = int(_save_metrics.get("save_encode", 0)) + (phase[1] - phase[0])
	return ok


## 首笔可以只确认到站排队。没有在途中时，正常驻机必须原位保留空舱。
static func _field_awaits_dock(previous: Array, data: Dictionary, assignment: Dictionary) -> bool:
	if not assignment.get("device") is String or data.get("level_id") != assignment.get("home"):
		return false
	for old in previous:
		if old.get("id") != assignment.device:
			continue
		if not is_same(old.get("stationed"), true) or old.get("cargo_used") != 0 or old.get("cargo") != []:
			return false
		for resident in data.get("devices", []):
			if resident.get("id") == assignment.device:
				return is_same(resident.get("stationed"), true) and resident.get("cargo_used") == 0 \
					and resident.get("cargo") == [] and resident.get("x") == old.get("x") \
					and resident.get("y") == old.get("y") and resident.get("grade") == old.get("grade") \
					and resident.get("capacity") == old.get("capacity")
		break
	return false


static func _commit_slot(slot: int, sim: Simulation, archive: bool, checkpoint: int,
		expected_revision: String, phase: Array, restart_source: Dictionary, upgrade: Dictionary) -> bool:
	if slot < 1 or slot > SLOT_COUNT:
		return false
	var folder := _folder(slot)
	var root := DirAccess.open(directory)
	if slot != 1 and root != null and root.is_link("slot_%d" % slot):
		return false
	if not DirAccess.dir_exists_absolute(folder) and DirAccess.make_dir_recursive_absolute(folder) != OK:
		return false
	var revision := _revision(slot)
	if revision.is_empty() or (not expected_revision.is_empty() and revision != expected_revision):
		return false
	var strict_restart := not restart_source.is_empty()
	var origin := {}
	var copies := {}
	if strict_restart:
		origin = restart_source.identity
		copies = _read_continuity_restart(slot, origin)
		if copies.is_empty():
			return false
	var known := not strict_restart and _verified(slot, SAVE)
	var known_backup := not strict_restart and _verified(slot, BACKUP)
	var previous: Dictionary = copies[SAVE].data if strict_restart else ({} if known else _read(slot, SAVE))
	var backup: Dictionary = copies[BACKUP].data if strict_restart else ({} if known_backup else _read(slot, BACKUP))
	if Codec.unknown_version(previous) or Codec.unknown_version(backup):
		return false
	# 可选格式不通过全局默认抬升。合法的 v43 普通写入只能延续已经写入的 v43 槽。
	var format := _depot_upgrade_state(slot)
	var desired := sim.storage_schema()
	var main_schema := int(_checked[_file(slot, SAVE)].get("schema", 42)) if known else _schema_of(previous)
	var back_schema := int(_checked[_file(slot, BACKUP)].get("schema", 42)) if known_backup else _schema_of(backup)
	var main_field: int = _checked[_file(slot, SAVE)].get("field_protocol", 0) if known \
		else Codec.field_envelope_version(previous.get("field_sweeps"))
	var back_field: int = _checked[_file(slot, BACKUP)].get("field_protocol", 0) if known_backup \
		else Codec.field_envelope_version(backup.get("field_sweeps"))
	if not _depot_schema_pair(format, main_schema, back_schema, main_field, back_field):
		return false
	var old_format := maxi(WorldState.SCHEMA_VERSION, maxi(main_schema, back_schema))
	if desired not in [WorldState.SCHEMA_VERSION, Migration.DRAIN_SCHEMA, Migration.SWEEPER_SCHEMA, Migration.FIELD_SWEEPER_SCHEMA] \
			or (upgrade.is_empty() and desired != old_format):
		return false
	if not upgrade.is_empty() and (format != upgrade.prior_format or desired != upgrade.target \
			or main_schema != upgrade.source or old_format != upgrade.source or desired <= old_format \
			or archive or not restart_source.is_empty() or upgrade.identity != _continuity_restart_source(slot)):
		return false
	var originals := {}
	if _legacy_source(previous):
		originals[SAVE] = FileAccess.get_sha256(_file(slot, SAVE))
		# 初次迁移将覆盖旧 .bak，即使旧备份已经损坏也原样保留。
		if _exists(slot, BACKUP):
			originals[BACKUP] = FileAccess.get_sha256(_file(slot, BACKUP))
	elif _legacy_source(backup):
		originals[BACKUP] = FileAccess.get_sha256(_file(slot, BACKUP))
	var archive_digest := ""
	if archive and _exists(slot, PREVIOUS):
		archive_digest = origin.files[PREVIOUS] if strict_restart else FileAccess.get_sha256(_file(slot, PREVIOUS))
		var earlier_archive: Dictionary = copies[PREVIOUS].data if strict_restart else _read(slot, PREVIOUS)
		if archive_digest.is_empty() or Codec.unknown_version(earlier_archive) or Codec.inspect_storage(earlier_archive).is_empty():
			return false
		if _legacy_source(earlier_archive):
			originals[PREVIOUS] = archive_digest
	if strict_restart:
		var actual_archive := archive_digest if not archive_digest.is_empty() else "-"
		if not archive or actual_archive != origin.files[PREVIOUS]:
			return false
	var problem := {}
	var inspected := {} if known else Codec.inspect_storage(previous, problem)
	if problem.has("error"):
		return false
	var rotate := known or not inspected.is_empty()
	var old_source := SAVE if rotate else BACKUP
	if strict_restart and (old_source != restart_source.origin \
			or str(copies[old_source].text).sha256_text() != origin.files[old_source]):
		return false
	if not rotate and originals.has(BACKUP) and _exists(slot, SAVE):
		originals[SAVE] = FileAccess.get_sha256(_file(slot, SAVE))
	if not rotate and (_exists(slot, SAVE) or _exists(slot, BACKUP) or archive):
		if not known_backup:
			inspected = Codec.inspect_storage(backup)
			if inspected.is_empty():
				return false
	var data := sim.snapshot()
	if data.get("schema_version") != desired:
		return false
	if not upgrade.is_empty() and desired == Migration.SWEEPER_SCHEMA \
			and (not data.get("sweeper_transit") is Array or data.sweeper_transit.is_empty()):
		return false
	if desired == Migration.FIELD_SWEEPER_SCHEMA:
		var field = data.get("field_sweeps")
		var field_protocol := Codec.field_envelope_version(field)
		if field_protocol == 0 \
				or (upgrade.is_empty() and field_protocol != format.get("field_protocol")) \
				or (not upgrade.is_empty() and field_protocol != Migration.FIELD_SWEEPER_PROTOCOL):
			return false
		if not upgrade.is_empty():
			if not committing_field_sweep(sim) or not is_same(upgrade.get("field"), true) \
					or field.jobs.size() > 1 or field.assignments.size() != 1 \
					or not field.assignments[0] is Dictionary or field.assignments[0].get("consent") != upgrade.get("consent"):
				return false
			if is_same(upgrade.get("field_cross"), true):
				if not field.jobs.is_empty():
					return false
			elif field.jobs.is_empty() and not _field_awaits_dock(upgrade.field_residents_before, data, field.assignments[0]):
				return false
	var history := _history_digest(data.planet.archive)
	var marks := _journal_marks(data)
	var survey := _survey_marks(data.recovery)
	var solar := _solar_marks(data)
	var travel_before := {}
	if not archive:
		# 同代另一读者可能仍持有未达世界。只有玩家主动替换/恢复旧档可以改变已确认的历史。
		var issued := _file(slot, SAVE if rotate else BACKUP)
		var trusted := known if rotate else known_backup
		var prior := previous if rotate else backup
		travel_before = _checked[issued].travel if trusted else _travel_marks(inspected)
		var anchored: Dictionary = _checked[issued].solar if trusted else _solar_marks(prior)
		if not _keeps_solar(sim, anchored, solar):
			return false
		# 带地面机位的普通保存只属于活动会话。离线事务另有来源票，仍须逐项保留原机位。
		if not solar.is_empty() and checkpoint == 0:
			var owner := _session(sim)
			if owner.is_empty() or slot != active_slot or sim.get_instance_id() != _active_owner:
				return false
			expected_revision = owner.revision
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
	# 常规保存维护该世界的最高水位；离线事务只结至准备时刻；真实检查点不被可计收益的时长上限截断。
	if checkpoint != 0 and checkpoint <= wall:
		return false
	data.last_wall_time = checkpoint if checkpoint != 0 else maxi(wall, data.saved_at)
	phase[0] = Time.get_ticks_usec()
	var content := JSON.stringify(data, "", true, true)
	phase[1] = Time.get_ticks_usec()
	if not upgrade.is_empty():
		# 首次 v43 不使用普通 TEMP 或主→备轮换。整个候选先按现行读取器核验。
		var parsed = JSON.parse_string(content)
		if not parsed is Dictionary:
			return false
		var checked := Codec.inspect_storage(parsed)
		var travel := _travel_marks(checked)
		if travel.is_empty() or not _keeps_travel(travel_before, travel) \
				or upgrade.identity != _continuity_restart_source(slot) \
				or (desired != Migration.FIELD_SWEEPER_SCHEMA \
					and not _preserve_original(slot, SAVE, upgrade.identity.files[SAVE])):
			return false
		upgrade.phase = DepotUpgrade.begin(folder, slot, upgrade.identity.files, content, upgrade.source)
		if upgrade.phase != &"committed":
			return false
		var first := {"digest": content.sha256_text(), "saved_at": data.saved_at, "wall": data.last_wall_time,
			"history": history, "journal": marks, "survey": survey, "solar": solar, "travel": travel, "schema": desired,
			"field_protocol": Codec.field_envelope_version(data.get("field_sweeps"))}
		_checked[_file(slot, SAVE)] = first
		_checked[_file(slot, BACKUP)] = first.duplicate(true)
		_writes[slot] = int(_writes.get(slot, 0)) + 1
		return true
	if not _stage(slot, TEMP, content):
		return false
	var travel := _travel_marks(Codec.inspect_storage(_read(slot, TEMP)))
	if travel.is_empty() or not _keeps_travel(travel_before, travel):
		return false
	var dir := DirAccess.open(folder)
	if dir == null:
		return false
	if archive:
		# 替换前额外保留完整旧进度。自动保存只轮换 .bak，永远不会写这份归档。
		var old: String = copies[old_source].text if strict_restart else FileAccess.get_file_as_string(_file(slot, old_source))
		var staging := PREVIOUS + ".tmp"
		if not _stage(slot, staging, old) or Codec.inspect_storage(_read(slot, staging)).is_empty():
			return false
		if dir.dir_exists(PREVIOUS):
			return false
	# 不在两次文件提交之间让出主线程。复核涵盖暂存、反序列化所耗的时间。
	var digest := content.sha256_text()
	if not expected_revision.is_empty() and expected_revision != revision:
		return false
	if not originals.is_empty():
		if revision != _revision(slot) or digest != FileAccess.get_sha256(_file(slot, TEMP)):
			return false
		for name in originals:
			if not _preserve_original(slot, name, originals[name]):
				return false
	var prior := {}
	if digest != FileAccess.get_sha256(_file(slot, TEMP)) or revision != _revision(slot, prior):
		return false
	if archive:
		if _exists(slot, PREVIOUS) != (not archive_digest.is_empty()) \
				or (not archive_digest.is_empty() and FileAccess.get_sha256(_file(slot, PREVIOUS)) != archive_digest):
			return false
		if FileAccess.get_sha256(_file(slot, PREVIOUS + ".tmp")) != FileAccess.get_sha256(_file(slot, SAVE if rotate else BACKUP)):
			return false
	var main_path := _file(slot, SAVE)
	var backup_path := _file(slot, BACKUP)
	var archive_escrow := ""
	var escrow := ""
	if OS.get_name() == "Windows" and archive:
		if not _archive_roles_ok(dir):
			return false
		var histories := {}
		var replaced: String = BACKUP if rotate else SAVE
		if prior.has(replaced):
			histories[replaced] = prior[replaced]
		if not archive_digest.is_empty():
			histories[PREVIOUS] = archive_digest
			prior[PREVIOUS] = archive_digest
		archive_escrow = _park_rotation(slot, dir, histories)
		if archive_escrow.is_empty() or not _archive_roles_ok(dir) or revision != _revision(slot) \
				or _rotation_digest(slot, dir, PREVIOUS) != prior.get(PREVIOUS, "-") \
				or _rotation_digest(slot, dir, TEMP) != digest \
				or _rotation_digest(slot, dir, PREVIOUS + ".tmp") != prior[SAVE if rotate else BACKUP]:
			return false
	if OS.get_name() == "Windows" and not archive and rotate and prior.has(BACKUP):
		escrow = _park_backup(slot, dir, prior[BACKUP])
		if escrow.is_empty() or revision != _revision(slot) \
				or digest != FileAccess.get_sha256(_file(slot, TEMP)) \
				or dir.is_link(SAVE) or dir.is_link(BACKUP) or dir.is_link(TEMP):
			return false
	if rotate:
		if dir.rename(SAVE, BACKUP) != OK:
			if not archive_escrow.is_empty():
				_finish_archive_rotation(slot, dir, archive_escrow, prior, digest, false)
			else:
				_finish_backup(slot, dir, escrow, prior)
			return false
		_checked.erase(backup_path)
		if known:
			_checked[backup_path] = _checked[main_path]
	elif dir.file_exists(SAVE) and dir.remove(SAVE) != OK:
		if not archive_escrow.is_empty():
			_finish_archive_rotation(slot, dir, archive_escrow, prior, digest, false, false, false)
		return false
	_checked.erase(main_path)
	if dir.rename(TEMP, SAVE) != OK:
		if not archive_escrow.is_empty():
			_finish_archive_rotation(slot, dir, archive_escrow, prior, digest, false, false, rotate)
			return false
		# 还原主档名；若文件系统仍阻止更名，load_into 也可直接读有效备份。
		if rotate and not dir.file_exists(SAVE) and (escrow.is_empty() or not dir.dir_exists(SAVE) and not dir.is_link(SAVE)):
			dir.rename(BACKUP, SAVE)
		_finish_backup(slot, dir, escrow, prior)
		return false
	if archive and dir.rename(PREVIOUS + ".tmp", PREVIOUS) != OK:
		if not archive_escrow.is_empty():
			_finish_archive_rotation(slot, dir, archive_escrow, prior, digest, false, true, rotate)
		else:
			# 其他平台的归档路径保持原操作。
			dir.rename(BACKUP, SAVE)
		return false
	if not archive_escrow.is_empty():
		_finish_archive_rotation(slot, dir, archive_escrow, prior, digest, true, false, rotate)
	_finish_backup(slot, dir, escrow, prior, digest)
	_checked[main_path] = {"digest": digest, "saved_at": data.saved_at, "wall": data.last_wall_time, "history": history,
		"journal": marks, "survey": survey, "solar": solar, "travel": travel, "schema": desired,
			"field_protocol": Codec.field_envelope_version(data.get("field_sweeps"))}
	_writes[slot] = int(_writes.get(slot, 0)) + 1
	return true
