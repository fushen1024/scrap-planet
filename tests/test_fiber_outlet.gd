extends "res://tests/test_renewable_industry.gd"

## 单独测试报价、库存预留及上限边界，含隔离夹具；无注资路线见 test_recovery_economy。
const Badges := preload("res://data/milestone_rules.gd")
const FIBER := "plant_fiber"
const RECEIPT := {"action": "sell", "id": FIBER, "quantity": 1, "price": 2}


func _offer() -> Dictionary:
	return sim.query({"kind": "industry"}).get("fiber_offer", {})


func _start_sale() -> bool:
	sim.setup(ConfigLoader.load_level_config(0))
	var w := sim.state
	if not _check(_offer().get("price") == 2 and _offer().available == 0 and _offer().quote.is_empty()
			and _offer().reason == &"insufficient_materials", "空库存只报单价，不产生可成交凭据"):
		return false
	w.add_materials({FIBER: 3, "metal": 1})
	w.industry.coins = 99
	var initial := sim.snapshot()
	var q: Dictionary = _offer().quote
	if not _check(not q.is_empty() and q.quantity == 1 and q.price == 2 and q.available == 3
			and q == _offer().quote and _offer().reason == &"ok" and sim.snapshot() == initial,
			"报价固定单件两币，当前未预留三份，重复查询不碰状态"):
		return false
	var bad := _reject("trade", RECEIPT) and _reject("trade", {"action": "buy", "id": FIBER}) \
		and _reject("trade", {"action": "sell", "id": FIBER})
	for changed in [{"id": "metal"}, {"action": "buy"}, {"available": 4}, {"price": 1}, {"quantity": 2},
			{"quantity": 1.0}, {"price": 2.0}, {"automatic": true}, {"quote_id": ""}, {"level_id": 2},
			{"world_seed": 0}, {"level_id": 1.0}, {"price": true}]:
		bad = bad and _reject("trade", q.merged(changed, true))
	for field in q:
		var missing := q.duplicate()
		missing.erase(field)
		bad = bad and _reject("trade", missing)
	_check(bad and sim.query({"kind": "journal"}).entries.is_empty(),
		"拒绝无报价、假单价、换货、跨区、缺项、伪类型、自动与虚假买入，不记首卖")
	var clone := Simulation.new()
	if not clone.restore(JSON.parse_string(JSON.stringify(initial))).ok:
		return false
	sim = clone
	_check(_reject("trade", q), "同种同库存读档也会失效")
	q = _offer().quote
	if not _check(_command("refine_fiber", {"batches": 1}).ok and _reject("trade", q)
			and sim.state.material_count(FIBER) == 0 and sim.state.material_count("bio_resin") == 3
			and _reject("trade", {"action": "sell", "id": "bio_resin"}), "先精炼不能再卖旧纤维，树脂不进入回购"):
		return false
	sim.state.add_materials({FIBER: 2})
	q = _offer().quote
	var sold := _command("trade", q)
	if not _check(sold.ok and sold.data == RECEIPT and sold.events.size() == 1 and sold.events[0].type == &"traded"
			and sold.events[0].payload == RECEIPT and sim.state.industry.coins == 101
			and _offer().available == 1 and sim.state.material_count(FIBER) == 1 and _reject("trade", q),
			"单件真实入账一次，仍有余货也不能重放"):
		return false
	var entry: Dictionary = sim.query({"kind": "journal"}).entries.get("manual_sale", {})
	_check(entry.get("level_id") == 0 and entry.get("tick") == sim.state.tick
		and Badges.for_event(sold.events[0]) == "manual_sale", "实卖纤维计入全局首次手卖")
	var false_sale := Badges.for_event({"type": &"traded", "payload": q}).is_empty()
	for altered in [{"automatic": true}, {"automatic": false}, {"price": 2.0}, {"price": 3},
			{"action": "buy"}, {"merchant_id": "salvage_union"}, {"quantity": true}, {"quantity": 2}]:
		false_sale = false_sale and Badges.for_event({"type": &"traded", "payload": RECEIPT.merged(altered, true)}).is_empty()
	_check(false_sale, "报价、买入、非实价和自动成交都不识别为纤维手卖")
	sim.advance_to(sim.state.tick + 1)
	return _check(_command("trade", _offer().quote).ok and _offer().quote.is_empty()
		and not sim.state.materials.has(FIBER) and sim.state.industry.coins == 103
		and sim.query({"kind": "journal"}).entries.manual_sale == entry, "最后一件清栈，不重记首卖")


func _limits() -> void:
	sim.setup(ConfigLoader.load_level_config(0))
	var w := sim.state
	w.add_materials({FIBER: 2})
	# 当前配方尚不消耗原纤维；单独覆盖未来配方预留，非生产或通关夹具。
	var q: Dictionary = _offer().quote
	w.industry.production.job = {"cost": {FIBER: 2}}
	_check(_reject("trade", q) and _offer().available == 0 and _offer().quote.is_empty(),
		"查询和执行都不能抢占在制成本")
	w.industry.production.job.clear()
	w.industry.coins = 2147483645
	q = _offer().quote
	w.industry.coins += 1
	_check(_reject("trade", q) and _offer().reason == &"output_full" and _offer().quote.is_empty()
		and w.material_count(FIBER) == 2, "余额将溢出时不收货")
	w.industry.coins -= 1
	_check(_command("trade", _offer().quote).ok and w.industry.coins == 2147483647
		and w.material_count(FIBER) == 1 and _offer().quote.is_empty(), "刚好到达余额上限，再卖不通过")
	var denied := true
	for mid in ["salvage_union", "growers_guild"]:
		denied = denied and sim.query({"kind": "merchant_buy_quote", "merchant_id": mid, "id": FIBER}).is_empty() \
			and sim.query({"kind": "merchant_quote", "merchant_id": mid, "id": FIBER, "quantity": 1}).is_empty() \
			and _reject("set_auto_sale", {"world_seed": w.world_seed, "id": FIBER,
				"enabled": true, "min_price": 1, "keep": 0, "priority": mid})
	_check(denied and IndustryRules.MATERIALS == ["metal", "plastic", "organic"]
		and IndustryRules.BUY == [10, 9, 8] and IndustryRules.SELL == [3, 2, 2],
		"原价表与两个商会继续排除纤维，无批购或自动回售")


func _init() -> void:
	if _check(_start_sale(), "常驻售点只接收持有的纤维"):
		_limits()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
