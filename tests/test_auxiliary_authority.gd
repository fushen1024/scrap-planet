extends "res://tests/test_auxiliary_storage.gd"

## BV1: 隔离槽；此用例只检查无权世界不发单，不执行未授权业务。
const Executor := preload("res://systems/progress/offline_executor.gd")


func _pair() -> Array:
	return [FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)),
		FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP))]


func _at_test_site(sim: Simulation) -> Vector2:
	var current: Vector2 = _row(sim).position
	for y in range(26, 40):
		for x in range(4, 24):
			var point := Vector2(float(x) + 0.5, float(y) + 0.5)
			if Sites._clear_peer(point, current) and Sites.validate_auxiliary(sim.state, sim.map, point):
				return point
	return Vector2.INF


func _row(sim: Simulation) -> Dictionary:
	return sim.query({"kind": "auxiliary"})


func _ask(sim: Simulation, request: Dictionary) -> Dictionary:
	return sim.query({"kind": "auxiliary_quote", "request": request})


func _readonly_row(row: Dictionary) -> bool:
	var line: Dictionary = row.get("link", {})
	return not row.is_empty() and row.installed and not line.is_empty() \
		and row.unload_quote.is_empty() and row.collect_quote.is_empty() \
		and line.quote.is_empty() and line.remove_quote.is_empty()


func _read_only(sim: Simulation, request: Dictionary) -> bool:
	var domain := sim.state.auxiliary
	var before := sim.snapshot()
	var standalone := _row(sim)
	var embedded: Dictionary = sim.query({"kind": "industry", "auxiliary": true}).get("auxiliary", {})
	var absent := _ask(sim, request).is_empty() and domain.quote(sim.state, sim.map, request).is_empty()
	return absent and _readonly_row(standalone) and _readonly_row(embedded) \
		and standalone == embedded and sim.snapshot() == before


func _empty() -> Simulation:
	var sim := _built(1, true)
	if sim != null:
		sim.advance_to(60)
		if _action(sim, {"action": "collect"}) and SaveManager.save(sim):
			return sim
	return null


func _session() -> void:
	var live := _empty()
	if not _check("隔离槽建台、加工与领取后有可核对的空台", live != null and _row(live).used == 0):
		return
	var req := {"action": "move", "position": _at_test_site(live)}
	var q := _ask(live, req)
	var disk := _pair()
	var old := live.snapshot()
	var gen := SaveManager.current_generation()
	if not _check("当前前台与领域层发同一合法迁址单，主备均存在", not q.is_empty()
			and live.state.auxiliary.quote(live.state, live.map, req) == q and disk.all(func(d): return not d.is_empty())):
		return
	var shadow := Simulation.new()
	_check("同代 load_into 仍读完整位置与路线，但不签工坊票", SaveManager.load_into(shadow)
		and shadow.snapshot() == old and _row(shadow).link.path == _row(live).link.path
		and _read_only(shadow, req) and _pair() == disk and SaveManager.current_generation() == gen)
	var detached := Simulation.new()
	if _check("独立 restore 仍可在自身场景签发，不改变当前槽", detached.restore(old).ok
			and not _ask(detached, req).is_empty() and _pair() == disk):
		var observer: WeakRef = weakref(detached)
		var retired := detached.state
		var map := detached.map
		detached = null
		_check("旧世界仍被观察时，owner 释放不留下手工签发权", observer.get_ref() == null
			and retired.auxiliary.quote(retired, map, req).is_empty() and _pair() == disk)
	var parked := SaveManager.suspend(live)
	if not _check("前台能正常进入暂停并持有现场", parked.ok):
		return
	_check("热暂停源的三种报价视图均无可执行票", _read_only(live, req))
	var input := {"action": "move"}
	var denied := live.submit({"type": "auxiliary", "payload": input})
	var domain_denied := live.state.auxiliary.command(live.state, live.map, input)
	_check("未获手工资格的两道入口均拒绝无单请求，不发回执", not denied.ok and not domain_denied.ok
		and denied.code == &"invalid_command" and domain_denied.code == &"invalid_command"
		and denied.events.is_empty() and domain_denied.events.is_empty() and live.snapshot() == old)
	if not _check("合法取消暂停后能正常签发", SaveManager.cancel_suspend(live, parked.lease)
			and not _ask(live, req).is_empty()):
		return
	var opening := SaveManager.prepare_continue(1, START)
	if not _check("已准备同秒继续，候选与源使用同一存档", opening.ok):
		return
	var candidate: Simulation = opening.simulation
	var pause_disk := _pair()
	_check("零秒候选只读而源会话仍能签发", _read_only(candidate, req)
		and not _ask(live, req).is_empty() and _pair() == pause_disk)
	var active := SaveManager.activate_continue(opening.source, candidate)
	if not _check("零秒接管不写盘，新前台可报价，原前台失去权限", active.ok
			and not _ask(candidate, req).is_empty() and _read_only(live, req) and _pair() == pause_disk):
		if not active.ok:
			return
	var previous := candidate.state
	var map := candidate.map
	var before_region: Vector2 = _row(candidate).position
	if not _check("真实换区后旧世界不签，邻区预览亦不签", _move(candidate, 2)
			and previous.auxiliary.quote(previous, map, req).is_empty()
			and _ask(candidate, req).is_empty()):
		return
	var preview: Simulation = candidate.query({"kind": "neighbor", "id": 1}).get("simulation")
	_check("邻区地图保留，但不给辅助台工坊入口", preview != null \
		and preview.query({"kind": "auxiliary"}).is_empty() and _ask(preview, req).is_empty())
	_check("真实返回原区重新签单，合法迁址仍可保存", _move(candidate, 1) \
		and _row(candidate).position == before_region and _action(candidate, req) \
		and _row(candidate).position == req.position and SaveManager.save(candidate))


func _offline() -> void:
	var live := _built(6)
	if not _check("实际交入六件尾料，仅写隔离槽", live != null and SaveManager.save(live)):
		return
	var disk := _pair()
	var opening := SaveManager.prepare_continue(1, START + 2)
	if not _check("冷继续读取合法加工候选", opening.ok):
		return
	var candidate: Simulation = opening.simulation
	var source: Dictionary = opening.source
	var plan := SaveManager.Policy.plan(source.last_wall_time, opening.now, source.tick)
	var job := Executor.new()
	var progress := job.begin(plan, source, candidate._advance_automation, Simulation.OFFLINE_SLICE)
	while progress.phase == &"running":
		progress = job.pump(source)
	var req := {"action": "collect"}
	var ticket := job.take_candidate(source, candidate.state.tick)
	if not _check("离线实际加工六十步，十二份成品保留在辅助台", ticket.ok
			and candidate.state.tick == 60 and _row(candidate).output == {"organic": 12}
			and candidate.state.material_count("organic") == 0):
		return
	_check("候选运作时不得人工领取，主备仍保持原字节", _read_only(candidate, req) and _pair() == disk)
	var active := SaveManager.commit_continue(ticket, candidate)
	if not _check("只含正常加工的候选可落盘，旧主档确为新备份", active.ok and _pair().back() == disk.front()):
		return
	_check("接管后确能领取且不会重复入账", _action(candidate, req) and not _action(candidate, req)
		and candidate.state.material_count("organic") == 12 and SaveManager.save(candidate))


func _rollback() -> void:
	var live := _empty()
	if not _check("建立另一个可持久化的空台以检查正常回滚", live != null):
		return
	var before := live.snapshot()
	var disk := _pair()
	var gen := SaveManager.current_generation()
	var req := {"action": "move", "position": _at_test_site(live)}
	var q := _ask(live, req)
	var staging := SaveManager.path(SaveManager.TEMP)
	if not _check("合法迁址与单次暂存故障均已就绪", SaveManager.is_test_directory() and not q.is_empty()
			and DirAccess.make_dir_absolute(staging) == OK):
		return
	var result := live.submit({"type": "auxiliary", "payload": q})
	var blocked: bool = result.ok and not SaveManager.save(live)
	var rolled: bool = blocked and SaveManager.rollback_unwritten(live, before)
	var removed := DirAccess.remove_absolute(staging) == OK
	if not _check("失败不轮换主备，回滚复原原台且维持会话代号", rolled and removed
			and _pair() == disk and live.snapshot() == before and SaveManager.current_generation() == gen):
		return
	var fresh := _ask(live, req)
	if not _check("回滚后新世界可签新单，现场能重试保存", not fresh.is_empty()
			and fresh != q and _action(live, req) and SaveManager.save(live)):
		return
	var reopened := SaveManager.start_slot(1, "continue")
	_check("正式重开保留新址与手工迁址权限", reopened.ok and _row(reopened.simulation).position == req.position
		and not _ask(reopened.simulation, {"action": "move", "position": _at_test_site(reopened.simulation)}).is_empty())


func _init() -> void:
	_session()
	_offline()
	_rollback()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
