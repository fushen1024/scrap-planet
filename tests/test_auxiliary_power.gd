extends SceneTree

## 辅助处理台只占本步准备的额外负载。独立夹具造料，不代替正式旅程与存档验收。
const R := preload("res://data/power_rules.gd")
const SEED := 38157
const EXPECTED := 39
const KIT := "factory_kit/0"
const Sites := preload("res://core/refinery_sites.gd")
const HistoryFixture := preload("res://tests/test_planet_integration.gd")
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _fresh() -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	return sim


func _baseline() -> bool:
	var w := _fresh().state
	var p := w.power
	if not _check("首帧可区分辅助处理台与旧线负载，调度前没有授权", p.view(w).get("auxiliary_lines") == 0
			and R.max_auxiliary() == 20 and not p.auxiliary_grant(w.tick, 0, 0)):
		return false
	w.tick += 1
	var before := p.snapshot()
	var valid := true
	for n in [false, true, -1, 1, 20, 21, 0.0, INF, "0", null]:
		var denied: Dictionary = p.step(w, 1, 0, 0, n)
		valid = valid and not denied.ok and denied.code == &"invalid_load" and denied.work_units == 0
	_check("未装机、类型伪装和越界不挤占模拟时钟", valid and p.snapshot() == before)
	_check("普通线仍限 22 台，不可借用辅助台配额", R.max_lines() == 22 and not p.step(w, 23).ok
		and p.snapshot() == before)
	var ordinary := p.step(w, 22)
	_check("两参兼容，普通线 528 点需求，其他三类为零", ordinary.ok and ordinary.lines == 22
		and ordinary.demand == 528 and ordinary.auxiliary_lines == 0
		and ordinary.harvester_lines == 0 and ordinary.refinery_lines == 0)
	w.tick += 1
	var four := p.step(w, 0, 0, 0)
	_check("旧四参空载不烧料、不增需求、不伪发辅助台授权", four.ok and four.demand == 0
		and four.fuel_spent == 0 and four.supply == 96 and not p.auxiliary_grant(w.tick, 1, four.work_units))
	w.tick += 1
	_check("真空闲可跳步且清理旧授权", p.advance_idle(w, w.tick - 1) and p.view(w).auxiliary_lines == 0
		and not p.auxiliary_grant(w.tick - 1, 0, four.work_units))
	return true


func _action(sim: Simulation, request: Dictionary) -> bool:
	var w := sim.state
	var q := w.auxiliary.quote(w, sim.map, request)
	return not q.is_empty() and w.auxiliary.command(w, sim.map, q).ok


func _load_cans(sim: Simulation, n := 6) -> bool:
	var w := sim.state
	w.robot.pos = w.auxiliary.view(w).port
	w.cargo = {"crushed_can": n}
	return _action(sim, {"action": "unload"}) and w.cargo.is_empty()


func _build(sim: Simulation, n := 6) -> bool:
	var w := sim.state
	w.industry.discovered = {"factory_kit": true}
	w.industry.products = {KIT: 1}
	for y in range(6, 60):
		for x in range(4, 60):
			var pos := Vector2(x, y) + Vector2.ONE * 0.5
			if Sites.validate_auxiliary(w, sim.map, pos):
				return _action(sim, {"action": "build", "position": pos, "kit": KIT}) and (n == 0 or _load_cans(sim, n))
	return false


func _unbound() -> void:
	var bare := WorldState.new()
	bare.setup(ConfigLoader.load_level_config(0, SEED))
	bare.tick = 100
	_check("旧裸世界无设备仍可空跳，不能虚报一台", not bare.power.step(bare, 0, 0, 0, 1).ok
		and bare.power.advance_idle(bare, 0) and bare.power.snapshot().grid.last_tick == 100)
	var sim := _fresh()
	var w := sim.state
	var valid := _build(sim)
	var raw := w.power.snapshot()
	valid = valid and w.power.restore(raw, 0, 1, {}, WorldState.SCHEMA_VERSION)
	w.tick = 100
	_check("未绑定电网仍复核实际待加工输入，禁止讨电或空跳", valid and not w.power.advance_idle(w, 0)
		and not w.power.step(w, 0, 0, 0, 1).ok and w.power.snapshot() == raw)


func _grant() -> void:
	var sim := _fresh()
	var w := sim.state
	var p := w.power
	if not _check("真实安装卸料，库存进入独立辅助台，未经准备不算本步功率", _build(sim)
			and w.auxiliary.view(w).input == 6 and w.auxiliary.prepared_count(w) == 0):
		return
	var before := p.snapshot()
	w.tick += 1
	_check("有待加工输入时不得空载跳步，也不能提前申请功率", not p.advance_idle(w, 0)
		and not p.step(w, 0, 0, 0, 1).ok and p.snapshot() == before)
	if not _check("准备状态同一时钟只记一台", w.auxiliary.prepare(w) == 1
			and w.auxiliary.prepared_count(w) == 1 and not p.advance_idle(w, 0) and p.snapshot() == before):
		return
	var other := WorldState.Power.new()
	_check("不能漏报、混用旧额度或在未绑定的旁路电网调度", not p.step(w, 1).ok
		and not p.step(w, 0, 1, 0, 0).ok and not p.step(w, 0, 0, 1, 0).ok
		and not p.step(w, 23, 0, 0, 1).ok and not other.step(w, 0, 0, 0, 1).ok
		and p.snapshot() == before and other.snapshot().grid.last_tick == -1)
	var strict := true
	for n in [true, false, 1.0, -1, 2, 20, 21, "1", null, []]:
		var failed_load := p.step(w, 22, 0, 0, n)
		strict = strict and not failed_load.ok and failed_load.code == &"invalid_load" and failed_load.work_units == 0
	_check("已有真负载时伪整数、加倍、超额全部拒绝，不消耗调度", strict and p.snapshot() == before)
	var grant := p.step(w, 22, 0, 0, 1)
	if not _check("22 旧线与 1 个辅助台同调度，不挤占普通线口径", grant.ok and grant.lines == 23
			and grant.auxiliary_lines == 1 and grant.demand == 552 and grant.work_units == 173913
			and p.view(w).lines == 23 and p.view(w).auxiliary_lines == 1 and p.view(w).demand == 552):
		return
	var units: int = grant.work_units
	grant.work_units += 1
	grant.auxiliary_lines = 2
	var saved := p.snapshot()
	_check("调度回执不能篡改；错类、跨步、伪类型与错量无效", p.auxiliary_grant(w.tick, 1, units)
		and not p.harvester_grant(w.tick, 1, units) and not p.refinery_grant(w.tick, 1, units)
		and not p.auxiliary_grant(w.tick - 1, 1, units) and not p.auxiliary_grant(w.tick, 2, units)
		and not p.auxiliary_grant(w.tick, 1, units + 1) and not p.auxiliary_grant(1.0, 1, units)
		and not p.auxiliary_grant(w.tick, true, units) and not p.auxiliary_grant(w.tick, 1, float(units)))
	_check("同帧重入不能重算功率或清原授权", not p.step(w, 22, 0, 0, 1).ok and p.snapshot() == saved
		and p.auxiliary_grant(w.tick, 1, units))
	var copy := WorldState.Power.new()
	_check("重开保留分数余量，不从硬盘恢复瞬时功率或授权", copy.restore(saved, w.tick, 1, {}, 29)
		and copy.snapshot() == saved and copy.view(w).auxiliary_lines == 0
		and not copy.auxiliary_grant(w.tick, 1, units) and not saved.has("auxiliary_lines"))
	var events := []
	_check("有效份额只能用于当前批次，结算后不重复申报", w.auxiliary.consume(w, units, events)
		and events.is_empty() and w.auxiliary.prepared_count(w) == 0 and not p.step(w, 0).ok)
	w.tick += 1
	_check("前一帧授权不是下一帧电力，已开工任务也不允许跳过", not p.auxiliary_grant(w.tick, 1, units)
		and not p.advance_idle(w, w.tick - 1) and p.snapshot() == saved)


func _switch(sim: Simulation, enabled: bool) -> bool:
	return sim.submit({"type": "set_power", "payload": {"source_id": "starter", "enabled": enabled}}).ok


func _plant(sim: Simulation, kind: String) -> bool:
	var w := sim.state
	w.add_materials({"metal": 3, "plastic": 2})
	var req := {"world_seed": w.world_seed, "level_id": w.level_id, "kind": kind}
	return sim.submit({"type": "power_install", "payload": req}).ok


func _sharing() -> void:
	var sim := _fresh()
	var w := sim.state
	if not _check("装台未卸料，安装太阳能后关闭基地", _build(sim, 0) and _plant(sim, "solar") and _switch(sim, false)):
		return
	sim.advance_to(1)
	var p := w.power
	_check("空台没有启动功耗，太阳能为被动供给", p.view(w).lines == 0 and p.view(w).auxiliary_lines == 0
		and p.view(w).supply == 24 and p.view(w).demand == 0 and w.auxiliary.can_idle_skip(w))
	if not _check("卸货入台立刻阻止空跳", _load_cans(sim) and sim._automation_idle_until(200) == w.tick):
		return
	# 普通场与辅助台分别有一批六件。二者都应受同一个半速授权约束。
	var normal: Dictionary = w.facilities.values()[0]
	normal.input = {"crushed_can": 6}
	sim.advance_to(2)
	var shared := sim.query({"kind": "power"})
	_check("普通场与辅助台共享 24/48 功率，旧线统计独立", shared == sim.query({"kind": "industry"}).power
		and shared.lines == 2 and shared.auxiliary_lines == 1 and shared.refinery_lines == 0
		and shared.harvester_lines == 0 and shared.supply == 24 and shared.demand == 48
		and shared.efficiency == 0.5 and p.auxiliary_grant(w.tick, 1, 500000))
	_check("首个半步都没提前出货", normal.job.get("work_credit") == 500000
		and w.auxiliary.view(w).remaining == 60 and w.auxiliary.view(w).output.is_empty())
	sim.advance_to(120)
	_check("累计 119 个半步仍缺最后半步", w.auxiliary.view(w).remaining == 1
		and w.auxiliary.view(w).used == 0 and normal.job.remaining == 1 and normal.output.is_empty())
	sim.advance_to(121)
	_check("第 120 个半步同刻出货，两处各六金属而非直接入库", w.auxiliary.view(w).output == {"metal": 6}
		and normal.output == {"metal": 6} and w.material_count("metal") == 0)
	sim.advance_to(122)
	_check("只余成品的台不吃电，离线可跳且不会自动入库", p.view(w).lines == 0
		and p.view(w).auxiliary_lines == 0 and p.view(w).demand == 0 and w.auxiliary.can_idle_skip(w)
		and w.auxiliary.view(w).used == 6 and w.material_count("metal") == 0)


func _fuel() -> void:
	var sim := _fresh()
	var w := sim.state
	var p := w.power
	var select := {"world_seed": SEED, "level_id": 1, "source_id": "region_01", "fuel_id": "kelp_biomass"}
	if not _check("仅辅助台需电，生物质机组预选藻材", _build(sim) and _plant(sim, "biomass")
			and _switch(sim, false) and p.set_biomass_fuel(w, select).ok):
		return
	w.add_materials({"organic": 1})
	sim.advance_to(2)
	var off := p.view(w)
	_check("断电计入真实需求而不借有机，任务保持原工时", off.supply == 0 and off.demand == 24
		and off.fuel_starved and off.auxiliary_lines == 1 and off.efficiency == 0.0
		and w.auxiliary.view(w).remaining == 60 and w.material_count("organic") == 1
		and p.auxiliary_grant(w.tick, 1, 0) and not p.auxiliary_grant(w.tick, 1, 1000000))
	w.add_materials({"kelp_biomass": 1})
	sim.advance_to(3)
	var paid := p.view(w)
	_check("增补一份藻材，真实负载点燃一炉，首次扣料只记一遍", paid.demand == 24 and paid.supply == 48
		and paid.installed.fuel_left == 299 and paid.installed.active_fuel_id == "kelp_biomass"
		and not w.materials.has("kelp_biomass") and p.fuel_totals() == {"organic": 0, "kelp_biomass": 1}
		and w.auxiliary.view(w).remaining == 59)
	select.fuel_id = "organic"
	if not _check("仅改下炉，已付藻炉与当步授权不变", p.set_biomass_fuel(w, select).ok
			and p.auxiliary_grant(w.tick, 1, 1000000) and p.view(w).auxiliary_lines == 1):
		return
	sim.advance_to(62)
	_check("一批工作六十步完工，余炉二百四十步，不烧下炉", w.auxiliary.view(w).output == {"metal": 6}
		and p.view(w).installed.fuel_left == 240 and p.has_paid_kelp() and w.material_count("organic") == 1)
	sim.advance_to(70)
	var idle := p.view(w)
	_check("零负载不伪报生物质供电，不损失余炉", idle.auxiliary_lines == 0 and idle.supply_milli == 0
		and idle.demand == 0 and idle.installed.fuel_left == 240 and idle.installed.fuel_id == "organic"
		and idle.installed.active_fuel_id == "kelp_biomass" and p.fuel_totals() == {"organic": 0, "kelp_biomass": 1})
	var busy := w.auxiliary.snapshot()
	w.tick = 700
	_check("只余待取成品时空跳，不消耗炉时或搬运货物", p.advance_idle(w, 70)
		and busy == w.auxiliary.snapshot() and p.view(w).installed.fuel_left == 240 and p.has_paid_kelp()
		and not p.auxiliary_grant(70, 0, 1000000))


func _remote() -> void:
	var sim := _fresh()
	var can_revisit := HistoryFixture.legacy_fixture_access(sim, 2)
	var first := sim.state
	if not _check("跨区前已有首区台在制需求", can_revisit and _build(sim)
			and sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok):
		return
	var current := sim.state
	var p := current.power
	first.tick += 1
	var before := p.snapshot()
	_check("旧实例不能消费共享功率，跨区仍有真实任务时不跳步", current.auxiliary == first.auxiliary
		and p == first.power and not p.step(first, 0, 0, 0, 1).ok and not p.advance_idle(first, 0)
		and p.snapshot() == before and not current.auxiliary.can_idle_skip(current)
		and sim._automation_idle_until(60) == current.tick)
	if not _check("二区按真实地图和第二套件安装，重新卸料", _build(sim)):
		return
	sim.advance_to(59)
	var supply := p.view(current)
	_check("两区各一台并网，不重复计算基地或远程台", supply.auxiliary_lines == 2 and supply.lines == 2
		and supply.base_supply == 96 and supply.supply == 96 and supply.demand == 48
		and p.auxiliary_grant(59, 2, 1000000) and current.auxiliary.view(current).remaining == 1)
	sim.advance_to(61)
	_check("两台停机需电归零，货物各自留仓", p.view(current).demand == 0
		and current.auxiliary.view(current).output == {"metal": 6}
		and sim.load_level(ConfigLoader.load_level_config(0, SEED)).ok
		and sim.state.auxiliary.view(sim.state).output == {"metal": 6} and sim.state.material_count("metal") == 0)


func _init() -> void:
	SaveManager.use_test_directory()
	if _baseline():
		_unbound()
		_grant()
		_sharing()
		_fuel()
		_remote()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if passed == EXPECTED and failed == 0 else 1)
