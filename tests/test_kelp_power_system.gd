extends SceneTree

## 只在隔离世界检查燃料选择、交割、余炉与交易防重放；直接注入库存不作为正式玩家旅程。
const SEED := 38157
const Near := preload("res://tests/test_planet_integration.gd")
const KELP := "kelp_biomass"
const ORGANIC := "organic"
const EMPTY := {ORGANIC: 0, KELP: 0}
const EXPECTED := 47
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _request(w: WorldState, fuel_id := KELP) -> Dictionary:
	return {"world_seed": w.world_seed, "level_id": w.level_id, "source_id": "region_%02d" % w.level_id,
		"fuel_id": fuel_id}


func _plant(w: WorldState, kind := "biomass") -> bool:
	w.add_materials({"metal": 3, "plastic": 2})
	return w.power.install(w, {"world_seed": w.world_seed, "level_id": w.level_id, "kind": kind}).ok


func _fixture(legacy_travel := false) -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	# 只为同拍换区夹具恢复历史通行权，未到访的二区仍没有访问记录。
	if legacy_travel and not Near.legacy_fixture_access(sim, 2):
		return null
	return sim


func _next(w: WorldState, count := 5) -> Dictionary:
	w.tick += 1
	return w.power.step(w, count)


func _denied(w: WorldState, payload: Variant) -> bool:
	var original := w.power.snapshot()
	var before := w.power.fuel_totals()
	var held := w.materials.duplicate()
	var result := w.power.set_biomass_fuel(w, payload)
	return not result.ok and result.events.is_empty() and result.data.is_empty() and before == w.power.fuel_totals() \
		and original == w.power.snapshot() and held == w.materials


func _commands() -> void:
	var sim := _fixture(true)
	if sim == null:
		_check("同拍切区电网夹具可读", false)
		return
	var w := sim.state
	var p := w.power
	var req := _request(w)
	_check("空机位不可选料", _denied(w, req))
	_check("真实河岸装机默认开启，旧站点结构不变", _plant(w)
		and p.snapshot().sites == {"1": {"kind": "biomass", "enabled": true}})
	var initial := p.view(w)
	if not _check("默认下炉有机，尚无已付炉、存货和扣料", initial.installed.get("fuel_id") == ORGANIC
			and initial.installed.get("active_fuel_id") == "" and initial.installed.fuel_left == 0
			and initial.get("fuel_stocks") == EMPTY and initial.installed.fuel_ticks == 300
			and initial.fuel_available == 0 and p.fuel_totals() == EMPTY and not p.has_paid_kelp()):
		return
	var strict := _denied(w, []) and _denied(w, null)
	for key in req:
		var missing := req.duplicate()
		missing.erase(key)
		strict = strict and _denied(w, missing) and _denied(w, req.merged({key: null}, true))
	for patch in [{"world_seed": 1}, {"world_seed": float(SEED)}, {"world_seed": true}, {"level_id": 1.0},
			{"level_id": true}, {"level_id": 2}, {"source_id": "region_02"}, {"source_id": "region_1"},
			{"source_id": "starter"}, {"source_id": &"region_01"}, {"fuel_id": &"kelp_biomass"},
			{"fuel_id": ""}, {"fuel_id": "plant_fiber"}, {"fuel_id": 1}, {"fuel_id": false},
			{"active_fuel_id": KELP}, {"fuel_left": 300}, {"enabled": true}, {"price": 0}]:
		strict = strict and _denied(w, req.merged(patch, true))
	_check("严格四键，拒绝越区、伪类型、改炉时和旧控制字段，失败无副作用", strict)
	_check("重复选择不发事件", _denied(w, _request(w, ORGANIC))
		and p.set_biomass_fuel(w, _request(w, ORGANIC)).code == &"unchanged")
	var before := w.materials.duplicate()
	var result := sim.submit({"type": "set_biomass_fuel", "payload": req})
	var exact := {"action": "set_biomass_fuel", "level_id": 1, "source_id": "region_01", "fuel_id": KELP}
	_check("无藻仍可选择，仅回一条设置事件，不收费不偷扣", result.ok and result.data == exact
		and result.events == [{"type": &"power_changed", "tick": 0, "payload": exact}]
		and before == w.materials and p.fuel_totals() == EMPTY)
	var data: Dictionary = sim.query({"kind": "industry"}).power
	_check("工坊与读模型同源，选料标志只出现在海藻模式", data == sim.query({"kind": "power"})
		and data.installed.fuel_id == KELP and data.sites[0] == data.installed
		and p.snapshot().sites == {"1": {"kind": "biomass", "enabled": true, "fuel_id": KELP}})
	data.sites[0].fuel_id = ORGANIC
	data.fuel_stocks[KELP] = 100
	p.fuel_totals()[KELP] = 200
	p.snapshot().sites["1"].fuel_id = ORGANIC
	_check("视图、消耗表和快照不泄漏写权限", p.view(w).installed.fuel_id == KELP
		and p.view(w).fuel_stocks == EMPTY and p.fuel_totals() == EMPTY and _denied(w, req))
	_check("改回有机删除可选键，恢复旧站点结构", p.set_biomass_fuel(w, _request(w, ORGANIC)).ok
		and p.snapshot().sites == {"1": {"kind": "biomass", "enabled": true}})
	var solar := _fixture().state
	_check("同区域太阳能不接受选料", _plant(solar, "solar") and _denied(solar, req)
		and not solar.power.view(solar).installed.has("fuel_id"))
	var plain := WorldState.new()
	plain.setup(ConfigLoader.load_level_config(0, SEED))
	_check("未绑定的独立对象只有旧控制，不能启用新燃料", _plant(plain) and _denied(plain, req)
		and not p.set_biomass_fuel(plain, req).ok)
	plain.power.bind_active(plain)
	_check("纯域夹具显式绑定后可用", plain.power.set_biomass_fuel(plain, req).ok)
	_check("换区后旧首区引用不能再改共用电网", sim.query({"kind": "visited"}) == {1: true}
		and sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok
		and sim.query({"kind": "visited"}) == {1: true, 2: true}
		and sim.state.power == p and _denied(w, req) and _denied(sim.state, req))
	var snapshot := p.snapshot()
	w.tick = 1
	_check("脱离的首区不能用闲置跳步抢走当前电网时钟", not p.advance_idle(w, 0) and p.snapshot() == snapshot)
	w.tick = 0
	_check("回到相同区域仍拒绝脱离的旧实例", sim.load_level(ConfigLoader.load_level_config(0, SEED)).ok
		and sim.state != w and _denied(w, req) and sim.state.power.set_biomass_fuel(sim.state, req).ok)


func _usage() -> void:
	var w := _fixture().state
	var p := w.power
	w.add_materials({ORGANIC: 2, KELP: 1})
	w.industry.production.job = {"cost": {ORGANIC: 1, KELP: 1}}
	if not _check("可用数分别扣掉预留，顶层旧有机读数与本机下炉读数独立", _plant(w)
			and p.set_biomass_fuel(w, _request(w)).ok and p.view(w).fuel_stocks == {ORGANIC: 1, KELP: 0}
			and p.view(w).fuel_available == 1 and p.view(w).installed.fuel_available == 0):
		return
	var starved := _next(w)
	_check("已选海藻而库存全被预留，不偷用有机，不虚报消耗", starved.ok and starved.fuel_starved
		and starved.supply == 96 and starved.work_units == 800000 and p.fuel_totals() == EMPTY
		and w.material_count(KELP) == 1 and w.material_count(ORGANIC) == 2)
	w.industry.production.job.clear()
	_check("负荷恰由基地覆盖，不预烧", _next(w, 4).fuel_spent == 0 and not p.has_paid_kelp()
		and p.fuel_totals() == EMPTY and p.view(w).installed.fuel_available == 1)
	var paid := _next(w)
	_check("第一次缺电精确扣藻一份，清零删键，不扣有机", paid.ok and paid.supply == 144
		and paid.fuel_spent == 1 and paid.fuel_cost == {KELP: 1} and p.fuel_totals() == {ORGANIC: 0, KELP: 1}
		and not w.materials.has(KELP) and w.material_count(ORGANIC) == 2 and p.has_paid_kelp())
	var before := p.snapshot()
	var observed := p.view(w)
	_check("同帧重入与越限拒绝，不重计消耗或推进", not p.step(w, 5).ok and not p.step(w, 23).ok
		and p.fuel_totals() == {ORGANIC: 0, KELP: 1} and p.snapshot() == before)
	_check("改下炉为有机，余炉仍是原有 299 步海藻", p.set_biomass_fuel(w, _request(w, ORGANIC)).ok
		and p.snapshot().grid == before.grid and p.view(w).installed.fuel_id == ORGANIC
		and p.view(w).installed.active_fuel_id == KELP and p.view(w).installed.fuel_left == 299)
	var changed := p.view(w)
	_check("仅改下炉选料不抹掉本步实测供需和有效调度", changed.supply == observed.supply
		and changed.demand == observed.demand and changed.lines == observed.lines and changed.efficiency == observed.efficiency
		and p.refinery_grant(w.tick, 0, paid.work_units) and p.harvester_grant(w.tick, 0, paid.work_units))
	_check("停机保留已扣的藻炉", p.set_enabled(w, {"source_id": "region_01", "enabled": false}).ok
		and _next(w).supply == 96 and p.view(w).installed.fuel_left == 299 and p.has_paid_kelp())
	var old := w.tick
	w.tick += 999
	_check("离线闲置跳步不减已付燃料、不加流水", p.advance_idle(w, old)
		and p.view(w).installed.active_fuel_id == KELP and p.view(w).installed.fuel_left == 299
		and p.fuel_totals() == {ORGANIC: 0, KELP: 1})
	var stable: bool = p.set_enabled(w, {"source_id": "region_01", "enabled": true}).ok
	for i in 299:
		var step := _next(w)
		stable = stable and step.ok and step.supply == 144 and step.fuel_spent == 0
	_check("余下 299 次有效供能不重扣，恰好用尽后清除已付来源", stable
		and not p.has_paid_kelp() and p.view(w).installed.active_fuel_id == ""
		and p.view(w).installed.fuel_left == 0 and not p.snapshot().grid.has("kelp_paid"))
	_check("新炉首次取有机，两项消耗各一", _next(w).fuel_cost == {ORGANIC: 1}
		and p.view(w).installed.active_fuel_id == ORGANIC and p.view(w).installed.fuel_left == 299
		and w.material_count(ORGANIC) == 1 and p.fuel_totals() == {ORGANIC: 1, KELP: 1})
	_check("旧有机余炉不因下炉切为藻而更名", p.set_biomass_fuel(w, _request(w)).ok
		and _next(w).supply == 144 and p.view(w).installed.active_fuel_id == ORGANIC
		and p.view(w).installed.fuel_left == 298 and not p.has_paid_kelp())


func _mixed() -> void:
	var sim := _fixture(true)
	if sim == null:
		_check("双炉同拍夹具可读", false)
		return
	var w := sim.state
	if not _check("首区选藻异区有机，共享同一调度器", _plant(w)
			and w.power.set_biomass_fuel(w, _request(w)).ok and sim.query({"kind": "visited"}) == {1: true}
			and sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok
			and sim.query({"kind": "visited"}) == {1: true, 2: true} and sim.state.tick == 0
			and w.power == sim.state.power and _plant(sim.state)):
		return
	var p := w.power
	w = sim.state
	w.add_materials({ORGANIC: 2, KELP: 1})
	var both := _next(w, 8)
	_check("异区两台同帧真实扣料，按种类聚合", both.ok and both.fuel_spent == 2
		and both.supply == 192 and both.fuel_cost == {ORGANIC: 1, KELP: 1}
		and p.fuel_totals() == both.fuel_cost and w.material_count(ORGANIC) == 1 and not w.materials.has(KELP))
	var report := p.view(w)
	_check("远区与本地各读正确来源与余量", report.sites[0].fuel_id == KELP
		and report.sites[0].active_fuel_id == KELP and report.sites[0].fuel_available == 0
		and report.sites[1].fuel_id == ORGANIC and report.sites[1].active_fuel_id == ORGANIC
		and report.installed == report.sites[1] and report.installed.fuel_available == 1)
	_check("下步只需一台时按编号消费已付炉时", _next(w, 6).fuel_spent == 0
		and p.view(w).sites[0].fuel_left == 298 and p.view(w).sites[1].fuel_left == 299
		and p.fuel_totals() == {ORGANIC: 1, KELP: 1})


func _storage() -> void:
	var w := _fixture().state
	var p := w.power
	w.add_materials({KELP: 1})
	if not _check("模拟海藻模式已扣一炉", _plant(w) and p.set_biomass_fuel(w, _request(w)).ok
			and _next(w).fuel_spent == 1 and p.has_paid_kelp()):
		return
	var raw := p.snapshot()
	var json: Dictionary = JSON.parse_string(JSON.stringify(raw))
	var other := WorldState.Power.new()
	_check("v28 海藻炉时和下炉选料可同时持久化且不存累计量", raw.size() == 3
		and raw.grid.kelp_paid == {"region_01": true} and raw.grid.fuel == {"region_01": 299}
		and other.restore(json, w.tick, 1, {}, 28) and other.snapshot() == raw and other.fuel_totals() == EMPTY)
	var current: Dictionary = raw.duplicate(true)
	current.sites["1"].erase("fuel_id")
	_check("v27 拒绝伪装成有机站的藻炉余时", not other.restore(current, w.tick, 1, {}, 27))
	_check("v28 允许下一炉有机和当前已付海藻分离", other.restore(current, w.tick, 1, {}, 28)
		and other.has_paid_kelp() and other.view(w).installed.active_fuel_id == KELP
		and other.view(w).installed.fuel_id == ORGANIC)
	var next: Dictionary = raw.duplicate(true)
	next.grid.erase("kelp_paid")
	_check("v27 拒绝只有新选料但未烧藻", not other.restore(next, w.tick, 1, {}, 27))
	_check("v28 允许下一炉海藻和当前已付有机分离", other.restore(next, w.tick, 1, {}, 28)
		and not other.has_paid_kelp() and other.view(w).installed.active_fuel_id == ORGANIC
		and other.view(w).installed.fuel_id == KELP)
	next.sites["1"].erase("fuel_id")
	var legacy := true
	for version in range(15, 29):
		legacy = legacy and other.restore(next, w.tick, 1, {}, version) and other.snapshot() == next \
			and other.view(w).installed.active_fuel_id == ORGANIC and other.view(w).installed.fuel_id == ORGANIC
	_check("v15–28 原双字段生物质机组仍原样回读有机余炉", legacy)
	var strict := true
	for value in [ORGANIC, "plant_fiber", "", &"kelp_biomass", 1, 0.0, false, null, [], {}]:
		var broken := raw.duplicate(true)
		broken.sites["1"].fuel_id = value
		strict = strict and not p.restore(broken, w.tick, 1, {}, 28)
	for patch in [{"enabled": 1}, {"kind": "wind"}, {"kind": "solar"}, {"active_fuel_id": KELP},
			{"fuel_left": 300}, {"fuel_ticks": 1}, {"fuel_available": 10}]:
		var broken := next.duplicate(true)
		broken.grid.fuel = {}
		broken.sites["1"] = raw.sites["1"].merged(patch, true)
		strict = strict and not p.restore(broken, w.tick, 1, {}, 28)
	_check("拒绝显式默认值、伪类型、非生物质选料和伪造读数；失败不清流水", strict and p.snapshot() == raw
		and p.fuel_totals() == {ORGANIC: 0, KELP: 1})
	_check("只有已到访的远区可以恢复炉时与下炉选择", not other.restore(raw, w.tick, 2, {}, 28)
		and other.restore(raw, w.tick, 2, {"1": {"level_id": 1}}, 28) and other.snapshot() == raw)
	_check("重载同一对象只清运行流水，已付炉仍可用", p.restore(json, w.tick, 1, {}, 28)
		and p.fuel_totals() == EMPTY and p.has_paid_kelp() and p.snapshot() == raw)
	p.bind_active(w)
	_check("重开后从第 298 步余额继续供电，无需第二份货", _next(w).supply == 144
		and p.view(w).installed.fuel_left == 298 and p.fuel_totals() == EMPTY and not w.materials.has(KELP))


func _trade() -> void:
	var sim := _fixture()
	var w := sim.state
	var p := w.power
	w.add_materials({KELP: 1, "metal": 1})
	_plant(w)
	var before: Dictionary = w.merchants.kelp_offer(w).quote
	var metal: Dictionary = sim.query({"kind": "merchant_quote", "merchant_id": "salvage_union",
		"id": "metal", "quantity": 1})
	_check("免费改料和被动供电未耗藻，现价仍有效", not before.is_empty()
		and p.set_biomass_fuel(w, _request(w)).ok and _next(w, 4).fuel_spent == 0
		and w.merchants.kelp_offer(w).quote == before)
	_check("真扣一份后卖单消失", _next(w).fuel_spent == 1 and w.merchants.kelp_offer(w).quote.is_empty())
	w.add_materials({KELP: 1})
	var again: Dictionary = w.merchants.kelp_offer(w).quote
	var original := sim.snapshot()
	var stale := sim.submit({"type": "merchant_sale", "payload": before})
	_check("同轮同量同币补回，旧报价不能复活", not stale.ok and stale.events.is_empty()
		and sim.snapshot() == original and again.quote_id != before.quote_id and again.price == before.price)
	_check("新报价可卖，普通三十三货号不受藻材耗用影响", sim.submit({"type": "merchant_sale", "payload": again}).ok
		and sim.submit({"type": "merchant_sale", "payload": metal}).ok and w.industry.coins == again.price + metal.price)
	var reverse := _fixture()
	w = reverse.state
	w.add_materials({KELP: 1, ORGANIC: 1})
	_plant(w)
	w.power.set_biomass_fuel(w, _request(w))
	var sale := reverse.submit({"type": "merchant_sale", "payload": w.merchants.kelp_offer(w).quote})
	var grant := _next(w)
	_check("先卖后发电不能重复花掉同一份藻材", sale.ok and grant.fuel_spent == 0 and grant.fuel_starved
		and grant.supply == 96 and w.material_count(ORGANIC) == 1 and w.power.fuel_totals() == EMPTY)


func _init() -> void:
	SaveManager.use_test_directory()
	_commands()
	_usage()
	_mixed()
	_storage()
	_trade()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if passed == EXPECTED and failed == 0 else 1)
