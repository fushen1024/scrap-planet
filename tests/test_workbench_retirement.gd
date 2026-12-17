extends "res://tests/test_workbench_integration.gd"

## AU / 05.1 / 06.2。仅边界夹具预置套件；零资产再生的证据另见 test_workbench_recovery_journey。
const ACTION := "retire_workbench"
const Executor := preload("res://systems/progress/offline_executor.gd")
const RetirementRoute := preload("res://tests/test_planet_integration.gd")
const RetirementHistory := preload("res://tests/test_recovery_integration.gd")


func _init() -> void:
	SaveManager.use_test_directory()
	var ok := _local() and _production() and _ownership() and _sources()
	_check("只拆本地空闲改装，不动其他负荷、批次、图纸或库存", ok)
	_check("真实两秒结算拒绝夹带拆台，旧主档不变", _cold("retire"))
	_check("拆后再升虽回到二级，仍须拒绝消耗的新套件", _cold("both"))
	_check("只升级不拆台也不能经由冷候选落盘", _cold("upgrade"))
	_check("失败的伪拆除和查询不影响正常结算", _cold("normal"))
	_check("已授权自动生产可在离线完成最后一批并正常保存", _cold("production"))
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != 27))


func _offer(s: Simulation) -> Dictionary:
	return s.query({"kind": "industry"}).get("bench_retire_quote", {})


func _refused(s: Simulation, q: Dictionary) -> bool:
	var before := s.snapshot()
	var denied := s.submit({"type": ACTION, "payload": q})
	return not denied.ok and denied.events.is_empty() and denied.data.is_empty() and s.snapshot() == before


func _upgrade_kit() -> bool:
	return _cmd("upgrade_workbench", _quote()).ok


func _local() -> bool:
	_new()
	var travel_ready := RetirementRoute.legacy_fixture_access(sim, 2)
	if not _check("一级无报价；真实升级后可预览拆除",
			travel_ready and _offer(sim).is_empty() and _refused(sim, {}) and _upgrade_kit() and not _offer(sim).is_empty()):
		return false
	var q := _offer(sim)
	var before := sim.snapshot()
	var exact := true
	for key in q:
		var less := q.duplicate()
		less.erase(key)
		exact = exact and _refused(sim, less) and _refused(sim, q.merged({key: null}, true))
	for change in [{"world_seed": 42}, {"level_id": 1.0}, {"site": Vector2.INF}, {"from_level": 1},
			{"remaining_load": 1}, {"quote_id": "invalid"}, {"refund": 12}, {"to_level": 2}]:
		exact = exact and _refused(sim, q.merged(change, true))
	_check("只读报价、缺键、异型、冒领退款、改位置及冒充负荷一概拒绝", exact and q == _offer(sim)
		and q.remaining_load == 0 and before == sim.snapshot())
	var prior := RetirementHistory.historic_profile(_json(before), 37, 2)
	_check("旧 v37 二级台正常恢复，重开不能用旧确认", sim.restore(prior).ok and _refused(sim, q)
		and sim.snapshot().industry == before.industry and not _offer(sim).is_empty())
	q = _offer(sim)
	var move := sim.query({"kind": "relocation", "target": "facility", "position": MOVED})
	if not _check("实际迁址使确认过期", _cmd("move_facility", move).ok and _refused(sim, q)
			and _offer(sim).site == MOVED):
		return false
	q = _offer(sim)
	if not _check("异区不拆，邻区预览不发单", _cmd("fast_travel", {"id": 2}).ok and sim.state.level_id == 2
			and _refused(sim, q) and _offer(sim).is_empty()):
		return false
	var neighbor := sim.query({"kind": "neighbor", "id": 1})
	if not _check("预览与返回均拒绝旧确认", neighbor.has("simulation") and _offer(neighbor.simulation).is_empty()
			and _refused(neighbor.simulation, q) and _cmd("fast_travel", {"id": 1}).ok and sim.state.level_id == 1
			and _refused(sim, q)):
		return false
	q = _offer(sim)
	before = sim.snapshot()
	var done := _cmd(ACTION, q)
	before.industry.bench_level = 1
	if not _check("只降回一级，现有套件、商单、电网、设备和图纸原样保留", done.ok and done.events.size() == 1
			and done.events[0].type == &"workbench_retired" and sim.snapshot() == before
			and _refused(sim, q) and _offer(sim).is_empty() and sim.query({"kind": "industry"}).next_bench_ticks == 90):
		return false
	var spare := _quote(SPARE)
	if not _check("重新改装实扣一件新套件；同刻旧拆单不复活", _upgrade_kit()
			and sim.state.industry.products == {SPARE: 1} and _refused(sim, q)):
		return false
	return _check("再次拆除也不能重放先前未变数量的升台报价", _cmd(ACTION, _offer(sim)).ok
		and _deny(spare) and _cmd("upgrade_workbench", _quote(SPARE)).ok and sim.state.industry.products.is_empty())


func _production() -> bool:
	_new()
	var start := {"action": "start", "id": "plan_1", "rev": 1}
	var stop := {"action": "stop"}
	if not _cmd("manufacture", {"amounts": [2, 1, 0]}).ok or not _cmd("blueprint", {"action": "save"}).ok:
		return false
	var plans: Dictionary = sim.snapshot().production.plans
	if not _cmd("blueprint", start).ok:
		return false
	sim.advance_to(1)
	if not _check("升级前的 90 步旧批已持有真实预留，发出停机仍须等批次结束", _upgrade_kit()
			and _cmd("blueprint", stop).ok and sim.state.industry.production.job.pre_upgrade
			and sim.state.industry.production.reserved("metal") == 2 and _offer(sim).is_empty() and _refused(sim, {})):
		return false
	sim.advance_to(90)
	var q := _offer(sim)
	if not _check("已停机可以核对，重新启动后再关停也要重核", not q.is_empty()
			and _cmd("blueprint", start).ok and _offer(sim).is_empty() and _refused(sim, q)
			and _cmd("blueprint", stop).ok and _refused(sim, q) and _cmd("blueprint", start).ok):
		return false
	sim.advance_to(91)
	if not _check("新批 75 步，停电后发出本批后停机",
			_cmd("set_power", {"source_id": "starter", "enabled": false}).ok and _cmd("blueprint", stop).ok):
		return false
	var job: Dictionary = sim.snapshot().production.job
	var metal := sim.state.material_count("metal")
	var plastic := sim.state.material_count("plastic")
	sim.advance_to(141)
	if not _check("停电期间原批不被取消或提速", job.remaining == 74 and sim.snapshot().production.job == job
			and sim.state.industry.production.reserved("metal") == 2
			and sim.state.industry.production.reserved("plastic") == 1
			and sim.state.material_count("metal") == metal and sim.state.material_count("plastic") == plastic
			and _offer(sim).is_empty() and _refused(sim, q)
			and _cmd("set_power", {"source_id": "starter", "enabled": true}).ok):
		return false
	sim.advance_to(215)
	if not _check("通电并释放预留后才能拆台，保留图纸与版次", sim.state.industry.production.job.is_empty()
			and sim.state.industry.production.reserved("metal") == 0 and sim.state.industry.production.reserved("plastic") == 0
			and sim.state.material_count("metal") == metal - 2 and sim.state.material_count("plastic") == plastic - 1
			and _cmd(ACTION, _offer(sim)).ok and sim.snapshot().production.plans == plans and _cmd("blueprint", start).ok):
		return false
	sim.advance_to(216)
	return _check("原图纸按一级 90 步启动新批", sim.state.industry.production.job.remaining == 89)


func _ownership() -> bool:
	_new()
	if not _upgrade_kit() or not SaveManager.save(sim):
		return false
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok:
		return false
	sim = opened.simulation
	var q := _offer(sim)
	var paused := SaveManager.suspend(sim)
	if not _check("挂起中的源世界不允许确认", not q.is_empty() and paused.ok and _offer(sim).is_empty()
			and _refused(sim, q) and SaveManager.cancel_suspend(sim, paused.lease)):
		return false
	var waiting := SaveManager.prepare_continue(1, 1700000030)
	if not _check("未接管的冷候选不发拆单且不能提交", waiting.ok and _offer(waiting.simulation).is_empty()
			and _refused(waiting.simulation, q)):
		return false
	var other := SaveManager.start_slot(2, "new")
	return _check("切档后旧会话不可拆台", other.ok and _refused(sim, q) and _offer(sim).is_empty())


func _sources() -> bool:
	_new()
	if not _upgrade_kit():
		return false
	var q := _offer(sim)
	var req := {"kind": "biomass", "world_seed": sim.state.world_seed, "level_id": 1}
	if not _check("新增生物质负荷须重新核对；预告仍余一项", _cmd("power_install", req).ok and _refused(sim, q)
			and _offer(sim).remaining_load == 1):
		return false
	var before := sim.snapshot()
	if not _check("拆台不变机组、燃料、电源开关或剩余治理义务", _cmd(ACTION, _offer(sim)).ok
			and sim.snapshot().power == before.power and sim.query({"kind": "remediation"}).sources == ["biomass"]
			and sim.query({"kind": "ecology"}).industrial_load == 1 and _upgrade_kit()):
		return false
	q = _offer(sim)
	var made := _cmd("manufacture", {"amounts": [0, 1, 2]})
	if not made.ok:
		return false
	var filter := sim.query({"kind": "remediation_quote", "filter": "filter/%d" % made.data.grade})
	return _check("已有整站滤芯时不得拆台，不产生孤立治理记录", _cmd("install_filter", filter).ok
		and _offer(sim).is_empty() and _refused(sim, q) and sim.query({"kind": "remediation"}).installed)


## 使用正式冷启动候选和执行器签发的正时长票，而不是比较最终等级或手造票。
func _cold_ticket(opened: Dictionary) -> Dictionary:
	var source: Dictionary = opened.source
	var plan := SaveManager.Policy.plan(source.last_wall_time, opened.now, source.tick)
	var s: Simulation = opened.simulation
	var job := Executor.new()
	var out := job.begin(plan, source, s._advance_automation, Simulation.OFFLINE_SLICE)
	while out.phase == &"running":
		out = job.pump(source)
	return job.take_candidate(source, s.state.tick)


func _cold(kind: String) -> bool:
	SaveManager.use_test_directory()
	_new()
	if kind != "upgrade" and not _upgrade_kit():
		return false
	if kind == "production":
		if not _cmd("manufacture", {"amounts": [2, 1, 0]}).ok or not _cmd("blueprint", {"action": "save"}).ok \
				or not _cmd("blueprint", {"action": "start", "id": "plan_1", "rev": 1}).ok:
			return false
		sim.advance_to(20)
		if not _cmd("blueprint", {"action": "stop"}).ok or sim.state.industry.production.job.remaining != 55:
			return false
	if not SaveManager.is_test_directory() or not SaveManager.save(sim):
		return false
	var before := sim.snapshot()
	var path := SaveManager.path(SaveManager.SAVE)
	var digest := FileAccess.get_sha256(path)
	var generation := SaveManager.current_generation()
	var opened := SaveManager.prepare_continue(1, 1700000002)
	if digest.is_empty() or not opened.ok or opened.source.last_wall_time != 1700000000:
		return false
	var s: Simulation = opened.simulation
	var ticket := _cold_ticket(opened)
	var w := s.state
	if not ticket.ok or ticket.plan.credited_seconds != 2 or w.tick != before.tick + 60 or not _offer(s).is_empty():
		return false
	var q: Dictionary = w.industry.bench_retire_quote(w)
	if kind != "upgrade" and (q.is_empty() or not _refused(s, q)):
		return false
	if kind in ["retire", "both"] and not w.industry.retire_workbench(w, q).ok:
		return false
	if kind in ["upgrade", "both"]:
		var upgrade: Dictionary = w.industry.workbench_quote(w, {"kit": KIT})
		if upgrade.is_empty() or not w.industry.upgrade_workbench(w, upgrade).ok \
				or w.industry.products.get(KIT, 0) != before.industry.products[KIT] - 1:
			return false
	elif kind == "normal" and w.industry.retire_workbench(w, q.merged({"refund": 5})).ok:
		return false
	var done := SaveManager.commit_continue(ticket, s)
	var same := FileAccess.get_sha256(path) == digest and generation == SaveManager.current_generation()
	var again := SaveManager.start_slot(1, "continue")
	if not again.ok or SaveManager.recovered:
		return false
	var disk: Dictionary = again.simulation.snapshot()
	print("AU COLD mode=", kind, " commit=", done.ok, " unchanged=", same, " tick=", disk.tick,
		" level=", disk.industry.bench_level, " kits=", disk.industry.products.get(KIT, 0))
	if kind in ["retire", "upgrade", "both"]:
		return not done.ok and done.get("code") == &"stale_source" and same and disk == before
	# 离线不推进玩家的增益计时。用同一自动内核分成两段独立核对整份结果。
	if not sim._advance_automation(before.tick, before.tick + 30).ok \
			or not sim._advance_automation(before.tick + 30, before.tick + 60).ok:
		return false
	if kind == "production" and (not disk.production.job.is_empty() or disk.industry.products == before.industry.products):
		return false
	return done.ok and not same and disk == sim.snapshot() and disk == s.snapshot()
