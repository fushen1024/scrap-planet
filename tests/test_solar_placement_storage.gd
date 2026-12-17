extends "res://tests/test_solar_placement.gd"

## BF 独立夹具：伪造输入只送解码器，写盘只在临时槽。
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const CLOCK := 1700000000


func _bad(s: Simulation, raw: Dictionary, reason := &"invalid_save") -> bool:
	var before := s.snapshot()
	var reply := s.restore(raw)
	return not reply.ok and reply.code == reason and before == s.snapshot()


## Restore historical waypoint evidence through the real codec before making v42 changes.
func _historical(data: Dictionary, version: int, last := 1) -> Dictionary:
	var legacy := data.duplicate(true)
	legacy.schema_version = version
	legacy.unlocked_level = last
	legacy.erase("visited")
	legacy.erase("waypoints")
	legacy.water.erase("diving")
	return legacy


func _storage() -> void:
	var s := _fresh()
	var p := _site(s)
	if not _check("通过真实命令创建现场机组", _place(s, _ask(s, p)).ok):
		return
	var raw := s.snapshot()
	var a := {"version": 1, "x": int(p.x), "y": int(p.y)}
	var clone := Simulation.new()
	if not _check("当前版本能还原真实可建的太阳能锚点", raw.schema_version >= 40 and clone.restore(raw).ok
			and clone.query({"kind": "power"}).installed.position == p):
		return
	_check("读写精确保留一份全局锚点", clone.snapshot().power == raw.power
		and raw.power.sites["1"] == {"kind": "solar", "enabled": true, "solar_anchor": a})
	var bad := raw.duplicate(true)
	var invalid := true
	for key in [null, [], {}, true, {"x": 1, "y": 1}, a.merged({"other": 0})]:
		bad.power.sites["1"].solar_anchor = key
		invalid = invalid and _bad(clone, bad)
	for x in [-1, 65536, true, null, 5.5, "3", NAN, INF, []]:
		bad.power.sites["1"].solar_anchor = a.merged({"x": x}, true)
		invalid = invalid and _bad(clone, bad)
	_check("版本、字段、整格范围及精度严格校验", invalid)
	bad = raw.duplicate(true)
	bad.power.sites["1"].kind = "wind"
	_check("非太阳能不能借用场址", _bad(clone, bad))
	bad = raw.duplicate(true)
	bad.power.sites["1"].solar_anchor.version = 2
	_check("未知协议属于未来存档", _bad(clone, bad, &"unsupported_save_version"))
	invalid = true
	# 38157 使用生成器 v2；v3–10 必须先被未来生成器保护，v11–39 则是已知格式错误。
	for version in range(3, 40):
		var reason := &"unsupported_save_version" if version < 11 else &"invalid_save"
		invalid = invalid and _bad(clone, _historical(raw,version), reason)
	_check("不能降版本偷带位置", invalid)
	bad = raw.duplicate(true)
	bad.power.sites["1"].erase("solar_anchor")
	invalid = true
	for row in [bad, bad.water, bad.industry, bad.power, bad.power.grid, bad.power.sites, bad.production]:
		row["solar_anchor"] = a
		invalid = invalid and _bad(clone, bad)
		row["solar_anchor"] = a.merged({"version": 2}, true)
		invalid = invalid and _bad(clone, bad, &"unsupported_save_version")
		row.erase("solar_anchor")
	_check("错位锚点不能静默丢弃，未来错位必须锁槽", invalid)
	var legacy := _historical(bad,39)
	_check("旧附场机位不补坐标、不占地、不重复发电", clone.restore(legacy).ok
		and not clone.query({"kind": "power"}).installed.has("position") and clone.query({"kind": "power"}).supply == 120
		and Base.valid_depot_site(clone.state, clone.map, p) and _ask(clone, p).is_empty())
	_check("迁移后的附场数据可再读", clone.restore(clone.snapshot()).ok and clone.snapshot().power == legacy.power)


func _cache() -> void:
	var s := _fresh()
	if not _check("只恢复旧快移权，不预先登记第二区到访",
			s.restore(_historical(s.snapshot(),41,2)).ok
			and s.query({"kind":&"visited"}) == {1:true} and s.query({"kind":&"waypoints"}) == {1:true,2:true}):
		return
	var p := _site(s)
	var old := s.state
	if not _check("远区夹具：首区已占地，二区仍可选址", _place(s, _ask(s, p)).ok):
		return
	if not _check("正常加载目标区域", s.load_level(ConfigLoader.load_level_config(1, SEED)).ok
			and s.query({"kind":&"visited"}) == {1:true,2:true}):
		return
	var other := _site(s)
	_check("旧世界失效，异区沿用同一账本，不能复制机组", _ask(s, other).size() > 0
		and s.query({"kind": "power"}).installed.is_empty() and s.query({"kind": "power"}).supply == 120
		and not old.power.set_enabled(old, {"source_id": "region_01", "enabled": false}).ok)
	var raw := s.snapshot()
	var reader := Simulation.new()
	if not _check("热缓存前后均可读合法远区机位", reader.restore(raw).ok and reader.restore(raw).ok
			and reader.snapshot().power == raw.power):
		return
	var bad := raw.duplicate(true)
	var plant: Vector2 = old.facilities.values()[0].pos
	bad.power.sites["1"].solar_anchor = {"version": 1, "x": int(plant.x), "y": int(plant.y)}
	_check("仅改全局锚点压住首区主场，不能借缓存过关", _bad(reader, bad))
	bad = raw.duplicate(true)
	bad.regions["1"]["solar_anchor"] = bad.power.sites["1"].solar_anchor.duplicate()
	_check("分区不得藏第二份坐标", _bad(reader, bad))
	var side := s.query({"kind": "neighbor", "id": 1})
	if not _check("邻区只读副本存在", side.has("simulation")):
		return
	var preview: Simulation = side.simulation
	preview.state.add_materials(COST)
	_check("邻区预览也不能直调机位", _locked(preview, p, _ask(s, other)))
	if not _check("第二区安装并保存两处独立实体", _place(s, _ask(s, other)).ok
			and reader.restore(s.snapshot()).ok and reader.query({"kind": "power"}).sites.size() == 2):
		return
	_check("回访只认原址，两区供电不重复计算", reader.load_level(ConfigLoader.load_level_config(0, SEED)).ok
		and reader.query({"kind": "power"}).installed.position == p and reader.snapshot().power == s.snapshot().power)
	# 非首岸，避开首岸固定需要验证的港网分支。
	var second_area := reader.snapshot()
	var second_plant: Vector2 = s._first_facility().pos
	var plain := second_area.duplicate(true)
	plain.power.sites["2"].erase("solar_anchor")
	if not _check("第二区区域行相同，先按无坐标机位热读", reader.restore(plain).ok and reader.restore(plain).ok):
		return
	bad = second_area.duplicate(true)
	bad.power.sites["2"].solar_anchor = {"version": 1, "x": int(second_plant.x), "y": int(second_plant.y)}
	_check("不能复用无坐标缓存放行二区冲突，正确锚点仍可读", _bad(reader, bad)
		and reader.restore(second_area).ok and reader.snapshot().power == second_area.power)


func _session() -> Simulation:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		return null
	var opened := SaveManager.start_slot(1, "new", SEED)
	if not opened.ok:
		return null
	var s: Simulation = opened.simulation
	s.state.add_materials({"metal": 12, "plastic": 8, "organic": 4})
	return s if SaveManager.save(s) else null


func _locked(s: Simulation, p: Vector2, q: Dictionary) -> bool:
	var w := s.state
	var before := s.snapshot()
	return _ask(s, p).is_empty() and _reject(s, q) and not SaveManager.commit_solar(s, q).ok \
		and not s.submit({"type": "power_install", "payload": _fixed(s)}).ok \
		and w.power.solar_quote(w, p).is_empty() and not w.power.place_solar(w, q).ok \
		and not WorldState.Power.new().install(w, _fixed(s)).ok \
		and not w.power.install(w, _fixed(s)).ok and not w.power.set_enabled(w, {"source_id": "starter", "enabled": false}).ok \
		and not w.power.restore(w.power.snapshot().merged({"starter_enabled": false}, true), w.tick, w.level_id,
			s.snapshot().regions, WorldState.SCHEMA_VERSION) \
		and before == s.snapshot()


func _pending(hot: bool) -> bool:
	var s := _session()
	if s == null:
		return false
	var p := _site(s)
	var q := _ask(s, p)
	var hold := SaveManager.suspend(s) if hot else {}
	if q.is_empty() or (hot and (not hold.ok or not _locked(s, p, q))):
		return false
	var old := SaveManager._revision(1)
	var task := Settlement.new()
	var opened := task.begin_resume(s, hold.lease, CLOCK + 2) if hot else task.begin(1, CLOCK + 2)
	if opened.phase != &"running" or not _locked(task._candidate, p, q) or old != SaveManager._revision(1):
		return false
	var settled := task.pump()
	for i in 30:
		if settled.phase != &"running":
			break
		settled = task.pump()
	if not settled.ok or settled.phase != &"done" or settled.simulation.state.tick != 60:
		return false
	var next: Simulation = settled.simulation
	return next.query({"kind": "power"}).sites.is_empty() and not _ask(next, p).is_empty() \
		and next.state.material_count("metal") == 12 and _reject(next, q) and _locked(s, p, q)


func _write_temp(name: String, text: String) -> bool:
	if not SaveManager.is_test_directory():
		return false
	var f := FileAccess.open(SaveManager.path(name), FileAccess.WRITE)
	if f == null:
		return false
	var ok := f.store_string(text)
	f.close()
	return ok


func _future(target: String, mode: String) -> bool:
	var s := _session()
	if s == null or not SaveManager.commit_solar(s, _ask(s, _site(s))).ok or not SaveManager.save(s):
		return false
	var future := SaveManager._read(1, SaveManager.SAVE)
	if mode == "future":
		future.schema_version = SaveManager.Migration.SWEEPER_SCHEMA + 1
	elif mode == "alias":
		future.water["solar_anchor"] = {"version": 2, "x": 4, "y": 12}
	else:
		future.power.sites["1"].solar_anchor.version = 2
	if not _write_temp(target, JSON.stringify(future, "", true, true)):
		return false
	var rev := SaveManager._revision(1)
	return SaveManager.slots()[0].status == "future" and not SaveManager.prepare_continue(1, CLOCK + 1).ok \
		and not SaveManager.start_slot(1, "continue").ok and not SaveManager.start_slot(1, "replace").ok \
		and not SaveManager.save(s) and not SaveManager.load_into(Simulation.new()) and SaveManager._revision(1) == rev


func _transaction() -> void:
	var s := _session()
	if not _check("独立主备档就绪", s != null):
		return
	var p := _site(s)
	# 与源档处在同代且内容相同的第二个读者不是选档会话的所有人。
	var shadow := Simulation.new()
	var same_source := SaveManager._revision(1)
	if not _check("另一读者不能借同代主备确认", SaveManager.load_into(shadow)
			and not _ask(shadow, p).is_empty() and not SaveManager.commit_solar(shadow, _ask(shadow, p)).ok
			and shadow.snapshot() == s.snapshot() and same_source == SaveManager._revision(1)):
		return
	s.advance_to(3)
	var q := _ask(s, p)
	var revision := SaveManager._revision(1)
	var photo := s.snapshot()
	var prior := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	var tmp := SaveManager.path(SaveManager.TEMP)
	if not _check("仅测试目录阻塞写盘", SaveManager.is_test_directory() and not q.is_empty()
			and DirAccess.make_dir_absolute(tmp) == OK):
		return
	var denied: Dictionary = SaveManager.commit_solar(s, q)
	_check("断写同时回滚机位、原料、历史、主备并废旧单", not denied.ok and denied.code == &"save_failed"
		and denied.events.is_empty() and s.state.tick == 3 and s.snapshot() == photo and revision == SaveManager._revision(1) and _reject(s, q))
	if not _check("恢复测试目录后可按新报价重试", DirAccess.remove_absolute(tmp) == OK and SaveManager.set_test_time(CLOCK - 120)):
		return
	var fresh := _ask(s, p)
	var committed: Dictionary = SaveManager.commit_solar(s, fresh)
	var row := SaveManager._read(1, SaveManager.SAVE)
	var after := SaveManager._revision(1)
	if not _check("确认只付一次，高水位及备份保留", committed.ok and row.saved_at == CLOCK - 120 and row.last_wall_time == CLOCK
			and row.power.sites["1"].solar_anchor.x == int(p.x) and s.state.material_count("metal") == 9
			and s.state.material_count("plastic") == 6 and prior == FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP))
			and not SaveManager.commit_solar(s, fresh).ok and SaveManager._revision(1) == after):
		return
	var same := SaveManager.start_slot(1, "continue")
	_check("重新载入仍是同一实体，不借恢复补料", same.ok and not SaveManager.recovered and same.simulation.snapshot() == s.snapshot())
	for path in [SaveManager.SAVE, SaveManager.BACKUP]:
		s = _session()
		if s == null:
			_check("来源测试世界准备", false)
			return
		q = _ask(s, p)
		photo = s.snapshot()
		var original := FileAccess.get_file_as_string(SaveManager.path(path))
		var changed := not original.is_empty() and _write_temp(path, original + "\n")
		var actual := SaveManager._revision(1)
		var stale: Dictionary = SaveManager.commit_solar(s, q)
		_check("相同步号只改字节仍拒绝覆盖 " + path, changed and not stale.ok and stale.code == &"stale_source"
			and actual == SaveManager._revision(1) and s.snapshot() == photo)


## 同代二读者可核价，但不能将直调、通用保存或预付的旧世界伪装成前台确认。
func _shadow() -> void:
	var live := _session()
	var shadow := Simulation.new()
	if not _check("影子与前台读取同一主档", live != null and SaveManager.load_into(shadow)
			and shadow.snapshot() == live.snapshot() and shadow.get_meta(&"save_generation") == live.get_meta(&"save_generation")):
		return
	var p := _site(live)
	var q := _ask(shadow, p)
	var origin := _pair(1)
	var old := shadow.snapshot()
	var bypass := _place(shadow, q)
	var wrote := SaveManager.save(shadow) if bypass.ok else false
	_check("影子直调不能扣料，不能经普通保存借走机位", not q.is_empty() and not bypass.ok
		and not wrote and old == shadow.snapshot() and origin == _pair(1)
		and not shadow.state.power.place_solar(shadow.state, q).ok and old == shadow.snapshot())
	_check("真实托管者也必须走同源支付事务", _reject(live, _ask(live, p)) and old == live.snapshot())
	var loose := _fresh()
	if not _check("未托管纯领域可测试场址", _place(loose, _ask(loose, p)).ok):
		return
	_check("不同模拟不能带新机组覆盖前台档", not SaveManager.save(loose) and _pair(1) == origin)
	if not _check("真正前台重新签发并且仅写一次", SaveManager.commit_solar(live, _ask(live, p)).ok
			and _pair(1).back() == origin.front() and live.state.material_count("metal") == 9):
		return
	var after := _pair(1)
	_check("同代旧影子不能覆盖已付款机组", not SaveManager.save(shadow) and _pair(1) == after
		and SaveManager._read(1, SaveManager.SAVE).power.sites["1"].solar_anchor.x == int(p.x))


func _anchored_resume(hot: bool) -> bool:
	var s := _session()
	if s == null:
		return false
	var p := _site(s)
	var q := _ask(s, p)
	if not SaveManager.commit_solar(s, q).ok or not SaveManager.save(s):
		return false
	var hold := SaveManager.suspend(s) if hot else {}
	if hot and not hold.ok:
		return false
	var task := Settlement.new()
	var start := task.begin_resume(s, hold.lease, CLOCK + 2) if hot else task.begin(1, CLOCK + 2)
	if start.phase != &"running":
		return false
	var settled := task.pump()
	for i in 30:
		if settled.phase != &"running":
			break
		settled = task.pump()
	if not settled.ok or settled.phase != &"done":
		return false
	var next: Simulation = settled.simulation
	if next.state.tick != 60 or next.state.material_count("metal") != 9 or next.state.material_count("plastic") != 6 \
			or next.query({"kind": "power"}).installed.get("position") != p or SaveManager.save(s) or not SaveManager.save(next):
		return false
	var installed := _pair(1)
	if not _write_temp(SaveManager.SAVE, "{"):
		return false
	var restored := SaveManager.start_slot(1, "continue")
	if not restored.ok or not SaveManager.recovered or restored.simulation.snapshot() != next.snapshot():
		return false
	var shadow := Simulation.new()
	if not SaveManager.load_into(shadow) or SaveManager.save(shadow) or not SaveManager.save(restored.simulation):
		return false
	var final := SaveManager.start_slot(1, "continue")
	return final.ok and not SaveManager.recovered and final.simulation.snapshot() == next.snapshot() \
		and installed.back() == _pair(1).back()


func _only_world(pending: bool) -> WorldState:
	var s := _session()
	if s == null:
		return null
	if pending:
		var opened := SaveManager.prepare_continue(1, CLOCK + 2)
		return opened.simulation.state if opened.ok else null
	return s.state


func _detached() -> bool:
	var p := _site(_fresh())
	var solo := _fresh().state
	var request := {"world_seed": SEED, "level_id": 1, "kind": "solar"}
	if not solo.power.solar_quote(solo, p).is_empty() or not solo.power.install(solo, request).ok:
		return false
	for pending in [false, true]:
		var w := _only_world(pending)
		if w == null or not w.power.solar_quote(w, p).is_empty() or w.power.install(w, request).ok \
				or w.material_count("metal") != 12:
			return false
	return true


func _pair(slot: int) -> Array:
	var hashes := []
	for name in [SaveManager.SAVE, SaveManager.BACKUP]:
		var file := SaveManager._file(slot, name)
		hashes.append(FileAccess.get_sha256(file) if FileAccess.file_exists(file) else "-")
	return hashes


func _switch_slot() -> bool:
	var s := _session()
	if s == null:
		return false
	var p := _site(s)
	var q := _ask(s, p)
	var a := _pair(1)
	var other := SaveManager.start_slot(2, "new", SEED)
	if not other.ok:
		return false
	var b := _pair(2)
	var next: Simulation = other.simulation
	next.state.add_materials({"metal": 12, "plastic": 8, "organic": 4})
	return not q.is_empty() and _locked(s, p, q) and not _ask(next, p).is_empty() \
		and not SaveManager.commit_solar(next, q).ok and _reject(next, q) \
		and not a.has("-") and b.front() != "-" and a == _pair(1) and b == _pair(2)


func _init() -> void:
	SaveManager.use_test_directory()
	_storage()
	_cache()
	_check("冷候选无手动权限，不误伤正常 60 步结算", _pending(false))
	_check("暂停源与恢复候选无手动权限，恢复后新签有效", _pending(true))
	_transaction()
	_shadow()
	_check("带机位冷继续：60 步、有效备份回退和持有者单次恢复", _anchored_resume(false))
	_check("带机位热恢复：60 步、有效备份回退和持有者单次恢复", _anchored_resume(true))
	_check("只保留世界时：纯域保留附场旧命令，前台和候选不得借此解锁", _detached())
	_check("同种换槽：旧会话和新会话都不能借用旧单", _switch_slot())
	for mode in ["future", "protocol", "alias"]:
		_check("未来档保护主备两侧 " + mode, _future(SaveManager.SAVE, mode) and _future(SaveManager.BACKUP, mode))
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed != 0))
