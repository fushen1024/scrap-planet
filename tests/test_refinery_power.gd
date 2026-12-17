extends SceneTree

## 精炼完成、进入出料箱、发车和实际送达是不同的事实。只在隔离槽使用。
const Fixture := preload("res://tests/test_refinery_integration.gd")
const Report := preload("res://systems/progress/offline_report.gd")
const Policy := preload("res://systems/progress/offline_policy.gd")
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const START := 1700000000
const EXPECTED := 21
var passed := 0
var failed := 0
var sim := Simulation.new()
var wall := START


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	sim.setup(ConfigLoader.load_level_config(0, 38157))
	_filter()
	_loads()
	sim = Fixture.built()
	if _check("真实扣套件安装一站，初态不耗电", sim != null and not _view().enabled):
		_dispatch()
		_processing()
		_transit()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if not failed and passed == EXPECTED else 1)


func _filter() -> void:
	var report := Report.new()
	report.begin(sim, Policy.plan(START, START + 1, 0))
	var load := {"level_id": 1, "facility_id": "refiner_01_01", "materials": {"bio_resin": 3}, "automatic": true}
	var done := {"type": &"refinery_finished", "tick": 1, "payload": load.merged({"cost": {"plant_fiber": 3}})}
	var arrived := {"type": &"refinery_arrived", "tick": 1, "payload": load.merged({"index": 0})}
	var events := [done, arrived, arrived, done]
	for name in [&"refinery_sent", &"refinery_collected", &"fiber_refined", &"traded"]:
		events.append({"type": name, "tick": 2, "payload": arrived.payload})
	for patch in [{"automatic": false}, {"automatic": 1}, {"level_id": 2}, {"facility_id": "fake"}, {"facility_id": true},
			{"materials": {"bio_resin": true}}, {"materials": {"bio_resin": 3.0}}]:
		for original in [done, arrived]:
			events.append({"type": original.type, "tick": 3, "payload": original.payload.merged(patch, true)})
	events.append({"type": done.type, "tick": 4, "payload": done.payload.merged({"cost": {}}, true)})
	events.append({"type": arrived.type, "tick": 4, "payload": arrived.payload.merged({"index": 6}, true)})
	report.record(events)
	report.record(events)
	sim.advance_to(30)
	var r := report.finish(sim)
	_check("无实站时同形、手领、发车、商会或重复事件都不能伪造自动收据",
		r.get("refined") == 0 and r.get("refinery_deliveries") == 0 and r.shipped == 0
		and r.material_delta.is_empty() and r.produced == 0 and r.processed == 0)


func _loads() -> void:
	var w := sim.state
	if not _check("普通线、采纤线、精炼线可分读", w.power.view(w).get("refinery_lines") == 0):
		return
	w.tick += 1
	var before := w.power.snapshot()
	var valid := true
	for n in [false, true, -1, 1, 20, 21, 0.0, INF, "0", null]:
		var result := w.power.step(w, 1, 0, n)
		valid = valid and not result.ok and result.code == &"invalid_load" and result.work_units == 0
	_check("未登记台数与错型负载不占用调度步", valid and w.power.snapshot() == before)
	_check("22 普通线仍是硬上限；旧三参、两参调用有效", not w.power.step(w, 23, 0).ok
		and w.power.step(w, 22).demand == 528 and w.power.view(w).refinery_lines == 0)


func _view() -> Dictionary:
	return sim.query({"kind": "refinery"})


func _cmd(action: String, data: Dictionary) -> bool:
	return sim.submit({"type": action, "payload": data}).ok


func _enable(enabled: bool, keep := 0) -> bool:
	return _cmd("set_refinery", {"level_id": 1, "world_seed": 38157, "enabled": enabled, "keep": keep})


func _dispatch() -> void:
	var probe := Simulation.new()
	if not _check("仅真实已启动有原料的精炼站不能当作空载跳步", _enable(true)
			and sim._automation_idle_until(90) == sim.state.tick and probe.restore(sim.snapshot()).ok):
		return
	var w := probe.state
	var previous: Dictionary = w.power.snapshot()
	w.tick += 1
	var other := preload("res://core/power_system.gd").new()
	if not _check("本步真实准备一台，漏报、多报、借采纤额度和跨网均拒", w.refineries.prepare(w) == 1
			and not w.power.step(w, 0).ok and not w.power.step(w, 0, 0, 2).ok
			and not w.power.step(w, 0, 1, 0).ok and not other.step(w, 0, 0, 1).ok
			and not w.power.step(w, 23, 0, 1).ok and w.power.snapshot() == previous):
		return
	_check("已准备精炼任务不能绕过调度空跳", not w.power.advance_idle(w, w.tick - 1) and w.power.snapshot() == previous)
	var grant: Dictionary = w.power.step(w, 22, 0, 1)
	if not _check("22 常规线与一台已登记精炼站可一起分电", grant.ok and grant.lines == 23
			and grant.refinery_lines == 1 and grant.harvester_lines == 0 and grant.demand == 552):
		return
	var amount: int = grant.work_units
	grant.work_units += 1
	_check("调度回执拒过期、错型、错量及重复调度", w.power.refinery_grant(w.tick, 1, amount)
		and not w.power.refinery_grant(w.tick, true, amount) and not w.power.refinery_grant(w.tick - 1, 1, amount)
		and not w.power.refinery_grant(w.tick, 1, grant.work_units) and not w.power.step(w, 22, 0, 1).ok)


## 从同一真实 v25 档走两条路径；不比较只随在线玩家变化的拾取计时器。
func _compare(seconds: int) -> Dictionary:
	# 同一场景使用同一个保存代次，重开接着走。另一个场景再换全新隔离槽。
	if not SaveManager.set_test_time(wall):
		return {}
	var online := Simulation.new()
	var original := sim.snapshot()
	if not SaveManager.save(sim):
		print("无法保存精炼起点，步号 ", sim.state.tick)
		return {}
	if not online.restore(original).ok:
		print("无法重建在线对照，步号 ", sim.state.tick)
		return {}
	var ledger := Report.new()
	ledger.begin(online, Policy.plan(wall, wall + seconds, sim.state.tick))
	var events := online.advance_to(sim.state.tick + seconds * Simulation.STEPS_PER_SECOND)
	var receipts := events.filter(func(e): return e.type in [&"refinery_finished", &"refinery_arrived", &"refinery_sent"])
	var wrong_dock := {"type": &"refinery_arrived", "tick": sim.state.tick + 1,
		"payload": {"level_id": 1, "facility_id": "refiner_01_01", "automatic": true,
			"index": 1, "materials": {"bio_resin": 3}}}
	ledger.record([wrong_dock] + receipts + receipts)
	ledger.record(receipts)
	var duplicate := ledger.finish(online)
	var job := Settlement.new()
	wall += seconds
	SaveManager.set_test_time(wall)
	var row := job.begin(1)
	for i in 200:
		if row.phase != &"running":
			break
		row = job.pump()
	if row.phase != &"done" or sim.snapshot() != original:
		print("离线候选未提交或污染起点：", row.phase, " ", row.code)
		return {}
	if duplicate.refined != row.report.refined or duplicate.refinery_deliveries != row.report.refinery_deliveries:
		print("重复收据或发车混入统计")
		return {}
	var after: Dictionary = row.simulation.snapshot()
	var expected := online.snapshot()
	for key in ["tick", "power", "production", "industry", "materials", "refineries", "harvesters", "journal"]:
		if after[key] != expected[key]:
			print("线上与离线不一致：", key)
			return {}
	var reopened := Settlement.new().begin(1)
	if reopened.phase != &"done" or not reopened.report.is_empty() or reopened.simulation.snapshot() != after:
		print("同一墙钟重复领取或快照不一致：", reopened.phase)
		return {}
	sim = reopened.simulation
	return row.report


func _processing() -> void:
	sim.state.add_materials({"metal": 7, "plastic": 4})
	if not _check("一台太阳能同时供精炼与真实制造", _cmd("power_install", {"world_seed": 38157, "level_id": 1, "kind": "solar"})
			and _cmd("set_power", {"source_id": "starter", "enabled": false})
			and _cmd("manufacture", {"amounts": [2, 1, 0]}) and _cmd("blueprint", {"action": "save"})
			and _cmd("blueprint", {"action": "start", "id": "plan_1", "rev": 1})):
		return
	sim.advance_to(1)
	var power := sim.query({"kind": "power"})
	if not _check("24 供 48 需，第一步精炼制造都保留半步工作", power.lines == 2 and power.refinery_lines == 1
			and power.supply == 24 and power.demand == 48 and power.efficiency == 0.5
			and _view().job.get("work_credit") == 500000 and sim.snapshot().production.job.get("work_credit") == 500000):
		return
	var r := _compare(9)
	if not _check("两批精炼、一次制造，出料箱不算送达或全局树脂", r.get("refined") == 2 and r.produced == 1 and r.shipped == 0
			and r.material_delta == {"metal": -2, "plastic": -1, "plant_fiber": -3} and _view().output == 6
			and sim.state.material_count("bio_resin") == 0):
		return
	var prior := sim.snapshot()
	sim.advance_to(sim.state.tick + 120)
	_check("出料满仓精炼停止，不耗电也不装入第三批", _view().reason == &"output_full"
		and sim.query({"kind": "power"}).refinery_lines == 0 and sim.snapshot().refineries == prior.refineries
		and sim.state.material_count("plant_fiber") == 6)
	var report := Report.new()
	var base := sim.state.tick
	_enable(false)
	report.begin(sim, Policy.plan(START, START + 1, base))
	sim.advance_to(base + 1)
	var claim := sim.submit({"type": "collect_refinery", "payload": _view().collect_quote})
	report.record(claim.events)
	sim.advance_to(base + 30)
	r = report.finish(sim)
	_check("真实手提只变库存，不冒充精炼或运输", claim.ok and r.refined == 0 and r.shipped == 0
		and r.material_delta == {"bio_resin": 6})


func _transit() -> void:
	SaveManager.use_test_directory()
	wall = START
	sim = Fixture.built()
	if sim == null:
		return
	sim.state.add_materials({"metal": 3, "plastic": 2})
	if not _check("单批专线按真实路径接入独立仓", _cmd("depot", {"position": Fixture.DEPOT})
			and _cmd("connect_refinery", sim.query({"kind": "refinery_route", "index": 0})) and _enable(true, 9)):
		return
	var r := _compare(3)
	if not _check("完工发车当步只有一批精炼，包仍在途", r.get("refined") == 1 and r.shipped == 0
			and r.refinery_deliveries == 0 and r.material_delta == {"plant_fiber": -3} and _view().packet == 3):
		return
	var transit := _view()
	if not _check("关机断电后在途包不能被空闲快进跳过", _enable(false)
			and _cmd("set_power", {"source_id": "starter", "enabled": false})
			and sim._automation_idle_until(sim.state.tick + 120) == sim.state.tick):
		return
	sim.advance_to(sim.state.tick + 1)
	_check("断电不减速货运，包移动一步且不占精炼功率", _view().remaining == transit.remaining - 1
		and sim.query({"kind": "power"}).demand == 0)
	# 只在隔离槽制造仓位边界；容量未足时整包保留，不把到站误记成入库。
	sim.state.materials["bio_resin"] = 97
	r = _compare(ceili(float(transit.remaining) / 30.0) + 1)
	if not _check("只余两格拒收三件，离线报告不显示送达", r.get("shipped") == 0 and r.refined == 0
			and r.material_delta.is_empty() and _view().blocked and _view().packet == 3):
		return
	sim.state.materials["bio_resin"] = 96
	r = _compare(1)
	_check("释放容量后实收一车，重开不重报，不与普通或跨区到货重复",
		r.get("refinery_deliveries") == 1 and r.shipped == 1 and r.local_deliveries == 0
		and r.remote_deliveries == 0 and r.refined == 0 and r.material_delta == {"bio_resin": 3}
		and sim.state.material_count("bio_resin") == 99 and _view().packet == 0)
