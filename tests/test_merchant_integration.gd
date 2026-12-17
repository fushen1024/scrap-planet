extends SceneTree

## 只走模拟入口。商会是全局经济状态，不是区块状态，也不从种子推断档位身份。
const HAUL := "salvage_union"
const GUILD := "growers_guild"
const Historical := preload("res://tests/test_recovery_integration.gd")
const LegacyFixture := preload("res://tests/test_planet_integration.gd")
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)
	return ok


func _new() -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	sim.state.add_materials({"metal": 30, "plastic": 10})
	return sim


## v13/v16 夹具去除未来字段，但保留商会/交易账供测试显式检查或注入断言。
static func early_market_frame(data: Dictionary, version: int) -> Dictionary:
	var legacy := Historical.historic_profile(data, version, 1)
	legacy.industry.erase("bench_level")
	for key in ["remediation", "planet", "journal", "recovery", "harvester_license", "harvesters", "refineries"]:
		legacy.erase(key)
	if version == 13:
		legacy.erase("power")
		legacy.erase("ecology")
	else:
		legacy.ecology.version = 1
	return legacy


## 在发报价之前导入历史通行许可（不伪造到访），并验证原始时钟与全局账未变。
static func prepare_market_travel(sim: Simulation) -> bool:
	var before := sim.snapshot()
	if not LegacyFixture.legacy_fixture_access(sim, 2):
		return false
	var after := sim.snapshot()
	return after.tick == before.tick and after.merchants == before.merchants and after.trade == before.trade


static func travel_at_same_tick(sim: Simulation, id: int) -> bool:
	var start := sim.state.tick
	var result := sim.submit({"type": &"fast_travel", "payload": {"id": id}})
	return result.ok and sim.state.level_id == id and sim.state.visited.has(id) and sim.state.tick == start \
			and result.events.size() == 1 and result.events[0].type == &"fast_traveled" and result.events[0].tick == start


func _quote(sim: Simulation, n := 1) -> Dictionary:
	return sim.query({"kind": "merchant_quote", "merchant_id": HAUL, "id": "metal", "quantity": n})


func _sell(sim: Simulation, q: Dictionary) -> Dictionary:
	return sim.submit({"type": "merchant_sale", "payload": q})


func _reject(sim: Simulation, q: Dictionary) -> bool:
	var before := sim.snapshot()
	var result := _sell(sim, q)
	return not result.ok and result.code in [&"quote_changed", &"invalid_payload"] and result.events.is_empty() \
		and result.data.is_empty() and sim.snapshot() == before


func _board() -> void:
	var sim := _new()
	var before := sim.snapshot()
	var board := sim.query({"kind": "merchants"})
	var pick := {"merchant_id": HAUL, "id": "metal", "quantity": 9}
	var panel := sim.query({"kind": "industry", "merchant": pick})
	var q := _quote(sim, 9)
	if not _check("工坊与独立报价使用同一商会视图", board.get("merchants", []).size() == 2 and not q.is_empty()
			and panel.get("market") == board and panel.get("merchant_quote") == q):
		return
	_check("常规面板不附带商会，空查询只返回看板", not sim.query({"kind": "industry"}).has("market")
		and sim.query({"kind": "industry", "merchant": {}}).merchant_quote.is_empty())
	var first: Dictionary = board.merchants[0].offers[0]
	_check("两商会同列 33 种货号，首项可卖量含可用库存", board.merchants[0].offers.size() == 33
		and board.merchants[1].offers.size() == 33 and first == {"id": "metal", "available": 30, "remaining": 12, "unit_price": 6})
	board.merchants[0].offers.clear()
	panel.market.merchants.clear()
	panel.merchant_quote.price = 1
	_check("修改界面副本不污染二次报价或存档", sim.snapshot() == before and _quote(sim, 9) == q and q.price == 43)
	var invalid := true
	for key in q:
		invalid = invalid and _reject(sim, q.merged({key: true}, true))
	_check("逐字段拒绝布尔值，不把 true 当成 1", invalid and sim.query({"kind": "merchant_quote",
		"merchant_id": HAUL, "id": "metal", "quantity": true}).is_empty())
	var sold := _sell(sim, q)
	_check("正式入口 9 件售价 43，事件、库存与币同步", sold.ok and sold.events.size() == 1
		and sold.events[0].type == &"traded" and sold.events[0].payload.price == 43
		and sim.state.industry.coins == 43 and sim.state.material_count("metal") == 21)
	_check("不能重复交货，余 3 件的尾价为 3", _reject(sim, q) and _quote(sim, 3).price == 9
		and _quote(sim, 4).is_empty() and sim.snapshot().merchants.stock == {HAUL: {"metal": 9}})


func _regions_and_sessions() -> void:
	var sim := _new()
	if not _check("全局账本首次成交", prepare_market_travel(sim) and _sell(sim, _quote(sim, 5)).ok):
		return
	var before := sim.snapshot()
	var quote := _quote(sim)
	var clone := Simulation.new()
	_check("同种、同库存、同轮次的其他实例不接受本档报价", clone.restore(before).ok
		and clone.snapshot() == before and _reject(clone, quote) and _quote(clone).price == quote.price)
	_check("原档重载也使旧确认失效", sim.restore(before).ok and _reject(sim, quote))
	quote = _quote(sim)
	_check("换区携带余额和需求，不复用旧确认单", travel_at_same_tick(sim, 2)
		and _reject(sim, quote) and _quote(sim).remaining == 7 and sim.state.industry.coins == 28
		and not sim.snapshot().regions["1"].has("merchants"))
	_check("第二区出售后首区可见相同需求，往返不会复活报价", _sell(sim, _quote(sim, 3)).ok
		and travel_at_same_tick(sim, 1) and _quote(sim).remaining == 4
		and _quote(sim).price == 3 and sim.state.industry.coins == 40 and _reject(sim, quote))
	sim.setup(ConfigLoader.load_level_config(0))
	_check("同种新档没有继承旧账", sim.snapshot().merchants == {"epoch": 0, "stock": {}} and sim.state.industry.coins == 0)


func _saves() -> void:
	var sim := _new()
	var old := early_market_frame(sim.snapshot(), 13)
	old.erase("merchants")
	old.erase("trade")
	old.tick = 1807
	old.industry.coins = 91
	old.industry.products = {"factory_kit/4": 1}
	old.industry.discovered = {"factory_kit": true}
	if not _check("v13 工业档保留成品和币，按当前时间建立 v14 空账本", sim.restore(old).ok
			and sim.snapshot().schema_version >= 14 and sim.snapshot().get("merchants") == {"epoch": 1, "stock": {}}
			and sim.state.industry.coins == 91 and sim.state.industry.products == old.industry.products):
		return
	var q := sim.query({"kind": "merchant_quote", "merchant_id": GUILD, "id": "factory_kit/4", "quantity": 1})
	var sold := _sell(sim, q)
	var raw := sim.snapshot()
	var copy := Simulation.new()
	_check("工业品出售后 JSON 重开不重复收款", sold.ok and copy.restore(JSON.parse_string(JSON.stringify(raw))).ok
		and copy.snapshot().merchants == {"epoch": 1, "stock": {GUILD: {"factory_kit/4": 1}}}
		and copy.state.industry.coins == 151 and copy.state.industry.products.is_empty() and _reject(copy, q))
	var intact := true
	for bad in [null, {}, {"epoch": 0, "stock": {}}, {"epoch": 1, "stock": {HAUL: {"metal": false}}},
			{"epoch": 1, "stock": {GUILD: {"factory_kit/4": 7}}}, {"epoch": 1, "stock": {"other": {}}}]:
		intact = intact and not sim.restore(raw.merged({"merchants": bad}, true)).ok and sim.snapshot() == raw
	var missing := raw.duplicate(true)
	missing.erase("merchants")
	_check("v14 缺账、错轮、布尔数量与超量均拒绝，原档不变", intact and not sim.restore(missing).ok and sim.snapshot() == raw)
	var downgrade := early_market_frame(raw, 13)
	downgrade.erase("trade")
	var control := downgrade.duplicate(true)
	control.erase("merchants")
	_check("不能把已有收购记录的存档伪装成旧格式重置需求", Simulation.new().restore(control).ok
		and not sim.restore(downgrade).ok and sim.snapshot() == raw)


func _turnover() -> void:
	var sim := _new()
	if not _check("轮次末尾准备成交", _sell(sim, _quote(sim, 4)).ok):
		return
	sim.advance_to(1799)
	var q := _quote(sim)
	var next := sim.advance_to(1800)
	_check("轮换到访只刷新采购需求，不自动收入、不接受旧价", q.price == 4 and _reject(sim, q)
		and _quote(sim).remaining == 12 and sim.snapshot().merchants == {"epoch": 1, "stock": {}}
		and sim.state.industry.coins == 24 and next.all(func(e): return e.type != &"traded"))
	_check("重复推进不重置新轮账本", _sell(sim, _quote(sim, 2)).ok and sim.advance_to(1800).is_empty()
		and _quote(sim).remaining == 10 and sim.snapshot().merchants.stock == {HAUL: {"metal": 2}})


func _init() -> void:
	SaveManager.use_test_directory()
	_board()
	_regions_and_sessions()
	_saves()
	_turnover()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == 20 else 1)
