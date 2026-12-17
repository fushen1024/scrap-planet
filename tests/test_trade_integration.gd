extends SceneTree

## 商会扩展只走 Simulation 入口。用内存夹具准备库存和星际币，不借真实存档。
const EXPECTED := 35
const HAUL := "salvage_union"
const MarketFixture := preload("res://tests/test_merchant_integration.gd")
const EMPTY := {"version": 1, "epoch": 0, "purchased": {}, "fulfilled": {}, "rules": {}}
var sim: Simulation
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


func _new() -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))


func _cmd(kind: String, payload: Dictionary) -> Dictionary:
	return sim.submit({"type": kind, "payload": payload})


func _refused(kind: String, payload: Dictionary) -> bool:
	var before := sim.snapshot()
	var result := _cmd(kind, payload)
	return not result.ok and result.events.is_empty() and result.data.is_empty() and sim.snapshot() == before


func _reject(data: Dictionary, code := &"invalid_save") -> bool:
	var before := sim.snapshot()
	var result := sim.restore(data)
	return not result.ok and result.code == code and sim.snapshot() == before


func _versions() -> void:
	_new()
	var raw := sim.snapshot()
	if not _check("v17 默认无购入、订单和自动规则", raw.schema_version >= 17 and raw.get("trade") == EMPTY):
		return
	var missing := raw.duplicate(true)
	missing.erase("trade")
	_check("新档缺账、空值和错误轮次拒绝且不污染现场", _reject(missing)
		and _reject(raw.merged({"trade": null}, true)) and _reject(raw.merged({"trade": EMPTY.merged({"epoch": 1}, true)}, true)))
	var future := raw.duplicate(true)
	future.trade.version = 2
	_check("未来交易子版本保护，不按损坏档回退", _reject(future, &"unsupported_save_version"))
	sim.state.add_materials({"metal": 2})
	var q := sim.query({"kind": "merchant_quote", "merchant_id": HAUL, "id": "metal", "quantity": 1})
	if not _check("先使用旧商会出售接口", _cmd("merchant_sale", q).ok):
		return
	var legacy := MarketFixture.early_market_frame(sim.snapshot(), 16)
	legacy.erase("trade")
	_check("v16 迁移不重置旧需求和币，不自动开启交易", sim.restore(legacy).ok and sim.snapshot().trade == EMPTY
		and sim.snapshot().merchants == legacy.merchants and sim.state.industry.coins == 6)
	var no_eco := legacy.duplicate(true)
	no_eco.erase("ecology")
	_check("v16 仍须有生态账，不能借空值注入交易", _reject(no_eco) and _reject(legacy.merged({"trade": null})))
	_check("旧档显式同轮空表可经 JSON 恢复", sim.restore(JSON.parse_string(JSON.stringify(legacy.merged({"trade": EMPTY}), "", true, true))).ok)
	if not _check("切换区域不产生第二份交易表", MarketFixture.prepare_market_travel(sim)
			and MarketFixture.travel_at_same_tick(sim, 2)
			and not sim.snapshot().regions["1"].has("trade")):
		return
	var illicit := sim.snapshot()
	illicit.regions["1"].trade = EMPTY.duplicate(true)
	_check("区域账注入拒绝", _reject(illicit))


func _buy() -> Dictionary:
	return sim.query({"kind": "merchant_buy_quote", "merchant_id": HAUL, "id": "metal"})


func _order() -> Dictionary:
	return sim.query({"kind": "merchant_order_quote", "merchant_id": HAUL})


func _receipt(result: Dictionary, action: String, delta: int) -> bool:
	return result.ok and result.events.size() == 1 and result.events[0].type == &"traded" \
		and result.events[0].tick == sim.state.tick and result.events[0].payload.action == action \
		and result.events[0].payload.coin_delta == delta and result.events[0].payload.price == absi(delta) \
		and not result.events[0].payload.has("quote_id")


func _market() -> void:
	_new()
	var route_ready := MarketFixture.prepare_market_travel(sim)
	sim.state.industry.coins = 100
	sim.state.add_materials({"metal": 2, "plastic": 1})
	var before := sim.snapshot()
	var buy := _buy()
	var order := _order()
	if not _check("有库存才出订单，有余额才出整包报价", route_ready and buy.get("price") == 39 and order.get("price") == 19):
		return
	var plain := sim.query({"kind": "merchants"})
	_check("默认及非布尔选项只给稳定看板，不包含临时确认", plain.merchants[0].supplies[0].quote.is_empty()
		and plain.merchants[0].order.quote.is_empty() and sim.query({"kind": "merchants", "trade_quotes": 1}) == plain
		and sim.query({"kind": "industry", "merchant": {}, "trade_quotes": "true"}).market == plain)
	var board := sim.query({"kind": "merchants", "trade_quotes": true})
	var panel := sim.query({"kind": "industry", "merchant": {}, "trade_quotes": true})
	_check("显式操作看板、工坊和专用询价同源，询价不改账", panel.market == board and board.merchants[0].supplies[0].quote == buy
		and board.merchants[0].order.quote == order and before == sim.snapshot())
	board.merchants[0].supplies[0].quote.price = 1
	_check("修改界面副本、伪造价格或跨动作提交均拒绝", _buy() == buy and _refused("merchant_buy", order)
		and _refused("merchant_order", buy) and _refused("merchant_buy", board.merchants[0].supplies[0].quote))
	_check("同一存档重开，旧整包和订单都不能重放", sim.restore(before).ok
		and _refused("merchant_buy", buy) and _refused("merchant_order", order))
	buy = _buy()
	order = _order()
	_check("交单逐项扣料共用收购档，回执一次，不能重复交付", _receipt(_cmd("merchant_order", order), "order", 19)
		and sim.state.industry.coins == 119 and sim.state.material_count("metal") == 0
		and sim.state.material_count("plastic") == 0 and sim.snapshot().merchants.stock == {HAUL: {"metal": 2, "plastic": 1}}
		and _refused("merchant_order", order))
	_check("库存变动使旧采购失效，重询后只扣一包", _refused("merchant_buy", buy)
		and _receipt(_cmd("merchant_buy", _buy()), "buy", -39) and sim.state.material_count("metal") == 4
		and sim.state.industry.coins == 80 and sim.snapshot().trade.purchased == {HAUL: {"metal": 1}})
	var pending := _buy()
	var raw := sim.snapshot()
	var normal := sim.query({"kind": "merchants"})
	_check("明细经 JSON 往返；同种重载看板相等，但旧确认失效", sim.restore(JSON.parse_string(JSON.stringify(raw, "", true, true))).ok
		and sim.snapshot().trade == raw.trade and sim.query({"kind": "merchants"}) == normal
		and _refused("merchant_buy", pending) and not _buy().is_empty())
	var forged := raw.duplicate(true)
	forged.merchants.stock[HAUL].metal = 1
	var downgrade := MarketFixture.early_market_frame(raw, 16)
	var control := downgrade.duplicate(true)
	control.erase("trade")
	_check("交单要有同轮完整收购记录，非空账禁止伪装 v16", _reject(forged)
		and Simulation.new().restore(control).ok and _reject(downgrade))
	var other := raw.duplicate(true)
	other.trade.purchased[HAUL].metal = 3
	_check("超量采购、未知字段原子拒绝", _reject(other)
		and _reject(raw.merged({"trade": raw.trade.merged({"extra": 1})}, true)))
	pending = _buy()
	_check("切区继承订单和余货但不继承旧确认", MarketFixture.travel_at_same_tick(sim, 2)
		and _refused("merchant_buy", pending) and _buy().remaining == 1 and _order().is_empty())
	_check("最后一包售罄后无借口重购", _receipt(_cmd("merchant_buy", _buy()), "buy", -39)
		and _buy().is_empty() and sim.state.material_count("metal") == 8 and sim.state.industry.coins == 41)
	sim.advance_to(1800)
	_check("轮换只刷新本轮采购和订单，不赠送材料或币", sim.snapshot().trade == EMPTY.merged({"epoch": 1}, true)
		and sim.state.material_count("metal") == 8 and sim.state.industry.coins == 41)


func _rule(id := "metal", minimum := 4, keep := 3, enabled := true) -> Dictionary:
	return {"world_seed": sim.state.world_seed, "id": id, "min_price": minimum, "keep": keep,
		"priority": HAUL, "enabled": enabled}


func _automatic() -> void:
	_new()
	var route_ready := MarketFixture.prepare_market_travel(sim)
	sim.state.add_materials({"metal": 15})
	_check("拒绝跨世界或不合法规则", _refused("set_auto_sale", _rule().merged({"world_seed": -1}, true))
		and _refused("set_auto_sale", _rule("metal", 0)))
	var set_rule := _cmd("set_auto_sale", _rule())
	if not _check("只登记规则，不立即变现", set_rule.ok and set_rule.events.size() == 1
			and set_rule.events[0].type == &"auto_sale_changed" and sim.state.industry.coins == 0):
		return
	_check("换区后 149 步仍不成交", route_ready and sim.state.tick == 0 and MarketFixture.travel_at_same_tick(sim, 2)
		and sim.advance_to(149).all(func(e): return e.type != &"traded") and sim.state.tick == 149
		and sim.state.industry.coins == 0 and sim.state.material_count("metal") == 15)
	var copy := Simulation.new()
	if not _check("交易窗口前一步能完整重开", copy.restore(JSON.parse_string(JSON.stringify(sim.snapshot(), "", true, true))).ok
			and copy.state.level_id == 2 and copy.state.tick == 149):
		return
	var events := sim.advance_to(150)
	var trades := events.filter(func(e): return e.type == &"traded")
	_check("第 150 步只卖一次，拒绝用均价越过底价", trades.size() == 1 and trades[0].tick == 150
		and trades[0].payload.automatic and trades[0].payload.action == "sell" and trades[0].payload.price == 40
		and sim.state.industry.coins == 40 and sim.state.material_count("metal") == 7)
	_check("跨区重开得相同事件和余额，同步数不重卖", copy.advance_to(150) == events
		and copy.snapshot() == sim.snapshot() and sim.advance_to(150).is_empty())
	var bad := sim.snapshot()
	bad.trade.rules.metal.keep = true
	_check("保留量伪造不污染原有规则", _reject(bad))
	_check("停用即删除，后续即使轮换也不代卖", _cmd("set_auto_sale", _rule("metal", 4, 3, false)).ok
		and sim.snapshot().trade.rules.is_empty() and sim.advance_to(1800).all(func(e): return e.type != &"traded")
		and sim.state.industry.coins == 40 and sim.state.material_count("metal") == 7)

	_new()
	sim.state.industry.coins = 2147483642
	sim.state.add_materials({"metal": 10})
	_check("币上限容不下首件时，不扣货也不越过底价", _cmd("set_auto_sale", _rule()).ok
		and sim.advance_to(150).all(func(e): return e.type != &"traded") and sim.state.material_count("metal") == 10
		and sim.state.industry.coins == 2147483642 and sim.snapshot().merchants.stock.is_empty())


func _launch() -> bool:
	return _cmd("manufacture", {"amounts": [2, 1, 0]}).ok and _cmd("blueprint", {"action": "save"}).ok \
		and _cmd("blueprint", {"action": "start", "id": "plan_1", "rev": 1}).ok


func _production() -> void:
	_new()
	sim.state.add_materials({"metal": 7, "plastic": 2})
	sim.advance_to(149)
	if not _check("建立真实用料预留与零留存规则", _launch() and _cmd("set_auto_sale", _rule("metal", 1, 0)).ok):
		return
	sim.advance_to(150)
	_check("自动销售不挪用在制原料", sim.state.material_count("metal") == 2
		and sim.state.industry.production.reserved("metal") == 2 and sim.state.industry.coins == 18)
	_new()
	sim.state.add_materials({"metal": 4, "plastic": 2})
	sim.advance_to(60)
	if not _check("第 60 步启用 90 步自动生产", _launch()):
		return
	var first: String = sim.state.industry.products.keys()[0]
	var q := sim.query({"kind": "merchant_quote", "merchant_id": HAUL, "id": first, "quantity": 1})
	var ready: bool = _cmd("merchant_sale", q).ok
	for i in 5:
		ready = ready and _cmd("set_auto_sale", _rule("bearing/%d" % i, 1, 0)).ok
	var events := sim.advance_to(150).filter(func(e): return e.type in [&"auto_finished", &"traded"])
	_check("先制造再自动出售：同 tick 成品可售，事件严格顺序", ready and events.size() == 2
		and events[0].type == &"auto_finished" and events[1].type == &"traded" and events[1].payload.automatic
		and events[0].tick == 150 and events[1].tick == 150 and sim.state.industry.products.is_empty())


func _init() -> void:
	SaveManager.use_test_directory()
	_versions()
	_market()
	_automatic()
	_production()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))
