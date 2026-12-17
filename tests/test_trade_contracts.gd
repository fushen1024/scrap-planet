extends SceneTree

## 商会交易合约单测。使用独立账本，不经场景，不占用玩家存档。
const Market := preload("res://core/merchants.gd")
const HAUL := "salvage_union"
const GUILD := "growers_guild"
const LIMIT := 2147483647
var world: WorldState
var market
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
	world = WorldState.new()
	world.setup(ConfigLoader.load_level_config(0))
	world.add_materials({"metal": 15, "plastic": 8, "organic": 8})
	world.industry.coins = 100
	market = Market.new()


func _rule(id := "metal", minimum := 4, keep := 3, priority := HAUL) -> Dictionary:
	return {"world_seed": world.world_seed, "id": id, "min_price": minimum,
		"keep": keep, "priority": priority, "enabled": true}


func _basic() -> void:
	_new()
	var board: Dictionary = market.view(world)
	if not _check("商会现货和跨品订单均在看板上，默认不代卖", board.get("rules") == {}
			and board.get("next_auto_ticks") == 150 and board.merchants[0].has("order")
			and board.merchants[0].has("supplies")):
		return
	var order: Dictionary = board.merchants[0].order.quote
	_check("货运首单两金属一塑料 19 币含奖励", order.get("price") == 19 and market.fulfill(world, order).ok
		and world.industry.coins == 119 and world.material_count("metal") == 13 and world.material_count("plastic") == 7)
	var pack: Dictionary = market.buy_quote(world, {"merchant_id": HAUL, "id": "metal"})
	_check("每次只买真实整包，库存与余额同步", pack.get("price") == 39 and market.buy(world, pack).ok
		and world.industry.coins == 80 and world.material_count("metal") == 17)
	_check("配置指定货号、保留量和底价", market.set_auto_sale(world, _rule()).ok)
	world.tick = 150
	var events: Array = market.step_auto(world)
	_check("跨阶只卖达标前缀，不按均价出售尾件", events.size() == 1 and events[0].payload.automatic
		and events[0].payload.price == 28 and world.industry.coins == 108 and world.material_count("metal") == 11)


func _all() -> Array:
	return [world.to_save(), market.snapshot(world.tick), market.trade_snapshot(world.tick)]


func _order(id := HAUL) -> Dictionary:
	return market.order_quote(world, {"merchant_id": id})


func _buy() -> Dictionary:
	return market.buy_quote(world, {"merchant_id": HAUL, "id": "metal"})


func _refused(method: StringName, bid: Dictionary) -> bool:
	var before := _all()
	var result: Dictionary = market.call(method, world, bid)
	return not result.ok and result.events.is_empty() and result.data.is_empty() and before == _all()


func _tamper(method: StringName, bid: Dictionary) -> bool:
	if bid.is_empty() or not _refused(method, bid.merged({"other": 1})):
		return false
	for field in bid:
		var change := bid.duplicate(true)
		change.erase(field)
		if not _refused(method, change):
			return false
		change = bid.duplicate(true)
		if bid[field] is int:
			change[field] = float(bid[field])
		elif bid[field] is Array:
			change[field].reverse()
		else:
			change[field] = "forged"
		if not _refused(method, change):
			return false
	return true


func _tamper_lines(order: Dictionary) -> bool:
	for i in order.lines.size():
		for field in order.lines[i]:
			var bad := order.duplicate(true)
			var value = bad.lines[i][field]
			bad.lines[i][field] = float(value) if value is int else "plastic/0"
			if not _refused(&"fulfill", bad):
				return false
			bad.lines[i][field] = true
			if not _refused(&"fulfill", bad):
				return false
	return true


func _quotes() -> void:
	_new()
	var order := _order()
	var buy := _buy()
	_check("整包与订单签名不同，逐键删改、等值浮点、额外字段均拒绝", _tamper(&"buy", buy) and _tamper(&"fulfill", order)
		and _refused(&"buy", order) and _refused(&"fulfill", buy))
	_check("整单每一行的数量、库存、需求和价格都要严格匹配", _tamper_lines(order))
	var bad := order.duplicate(true)
	bad.lines[1] = bad.lines[0]
	_check("复制首行不能省掉塑料，伪造奖励不能领币", _refused(&"fulfill", bad)
		and _refused(&"fulfill", order.merged({"bonus": 30, "price": 46, "coin_delta": 46}, true)))
	var board: Dictionary = market.view(world)
	board.merchants[0].order.lines.clear()
	board.merchants[0].supplies[0].price = 0
	_check("展示行与可提交的订单、整包报价互相隔离", board.merchants[0].order.quote == order
		and board.merchants[0].supplies[0].quote == buy and _buy() == buy and _order() == order)
	var second := WorldState.new()
	second.setup(ConfigLoader.load_level_config(0))
	second.add_materials(world.materials)
	second.industry.coins = 100
	var original := world
	world = second
	_check("同种同余额同库存，别的会话不接受旧确认", _refused(&"fulfill", order) and _refused(&"buy", buy)
		and _order().price == order.price and _buy().price == buy.price)
	world = original
	world.tick = 1799
	_check("最后一步仍有效，未交不罚", _order() == order and _buy() == buy and world.industry.coins == 100)
	world.tick = 3600
	_check("隔轮同价也不能重放，未接订单不锁库", _refused(&"fulfill", order) and _refused(&"buy", buy)
		and _order().price == order.price and _buy().price == buy.price and world.industry.coins == 100
		and world.materials == {"metal": 15, "plastic": 8, "organic": 8})


func _atomicity() -> void:
	_new()
	var bid := _buy()
	world.industry.coins = 38
	_check("差一币买不了，保留整包库存", _refused(&"buy", bid) and _buy().is_empty()
		and market.view(world).merchants[0].supplies[0].reason == &"insufficient_coins")
	world.industry.coins = 39
	world.materials.metal = LIMIT - 3
	_check("差一格不能买半包", _buy().is_empty() and market.view(world).merchants[0].supplies[0].reason == &"output_full"
		and _refused(&"buy", bid))
	world.materials.metal -= 1
	_check("恰满可买且不占用收购档", market.buy(world, _buy()).ok and world.materials.metal == LIMIT
		and world.industry.coins == 0 and market.snapshot(0).stock.is_empty())
	_new()
	var order := _order()
	world.industry.production.job = {"cost": {"plastic": 8}}
	_check("第二行被生产预留，整单不能交且第一行未扣", _refused(&"fulfill", order)
		and _order().is_empty() and market.view(world).merchants[0].order.reason == &"insufficient_materials")
	world.industry.production.job.clear()
	world.industry.coins = LIMIT - 18
	_check("算入奖金后余额超一，整单拒绝", _refused(&"fulfill", order)
		and _order().is_empty() and market.view(world).merchants[0].order.reason == &"output_full")
	world.industry.coins -= 1
	_check("含奖恰好封顶，奖励仅一次", market.fulfill(world, _order()).ok and world.industry.coins == LIMIT
		and _refused(&"fulfill", order) and market.view(world).merchants[0].order.reason == &"order_fulfilled")
	_new()
	order = _order()
	var sale: Dictionary = market.quote(world, {"merchant_id": HAUL, "id": "metal", "quantity": 11})
	_check("手卖占用同一需求，余量不够整单时不可超卖", market.sell(world, sale).ok and _refused(&"fulfill", order)
		and market.view(world).merchants[0].order.reason == &"demand_exhausted" and not _order(GUILD).is_empty())
	world.tick = 1800
	world.industry.products = {"bearing/0": 1, "bearing/1": 1}
	order = _order()
	world.industry.production.job = {"cost": {"bearing/0": 1}}
	_check("订单要求普通轴承，已预留时不可偷换优秀档", not order.is_empty() and _order().is_empty()
		and _refused(&"fulfill", order) and world.industry.products["bearing/1"] == 1)


func _invalid_rules() -> bool:
	var cases := {"id": ["", "bearing", "bearing/00", "bearing/5", "plant_fiber", "bio_resin", true],
		"priority": ["none", true, 0], "enabled": [0, 1, "true", null], "world_seed": [true, 0, 2024.0],
		"min_price": [true, "1", 1.0, 0, -1, LIMIT + 1], "keep": [true, "0", 0.0, -1, LIMIT + 1]}
	for field in cases:
		for value in cases[field]:
			if not _refused(&"set_auto_sale", _rule().merged({field: value}, true)):
				return false
	return _refused(&"set_auto_sale", _rule().merged({"max": 8}))


func _auto() -> void:
	_new()
	_check("未知货号、错品质、伪造类型、超限或外来规则不能生效", _invalid_rules())
	var first := _rule("metal", 1, 3, GUILD)
	_check("用户可指定低价商会优先，同一规则不重复写入", market.set_auto_sale(world, first).ok
		and _refused(&"set_auto_sale", first))
	first.keep = 12
	world.industry.production.job = {"cost": {"metal": 2}}
	world.tick = 149
	_check("未到窗口不能提早成交，改动传入参数不污染规则", market.step_auto(world).is_empty()
		and world.materials.metal == 15 and market.view(world).rules.metal.keep == 3)
	world.tick = 150
	var events: Array = market.step_auto(world)
	_check("优先园艺远程售六件，余四件再卖货运，留三另保生产两件", events.size() == 2
		and events[0].payload.merchant_id == GUILD and events[0].payload.quantity == 6
		and events[1].payload.merchant_id == HAUL and events[1].payload.quantity == 4
		and world.materials.metal == 5 and world.industry.production.reserved("metal") == 2)
	world.industry.production.job.clear()
	_check("同一步释放预留也不重卖", market.step_auto(world).is_empty() and world.materials.metal == 5)
	world.tick = 300
	_check("下一窗口只卖释放的两件", market.step_auto(world).size() == 1 and world.materials.metal == 3)
	_new()
	world.industry.products = {"bearing/0": 3, "bearing/1": 1}
	world.industry.production.job = {"cost": {"bearing/0": 1}}
	var rule := _rule("bearing/0", 1, 1)
	_check("配置指定普通轴承，不能隐式改卖优秀档", market.set_auto_sale(world, rule).ok)
	world.tick = 150
	events = market.step_auto(world)
	_check("成品按品质扣预留及保留，另一品质未动", events.size() == 1 and events[0].payload.id == "bearing/0"
		and events[0].payload.quantity == 1 and world.industry.products == {"bearing/0": 2, "bearing/1": 1})
	world.industry.production.job.clear()
	rule.enabled = false
	world.tick = 1800
	_check("停用后明确删除规则，跨轮绝不代卖", market.set_auto_sale(world, rule).ok
		and market.trade_snapshot(world.tick).rules.is_empty() and market.step_auto(world).is_empty())
	_new()
	world.industry.coins = LIMIT - 6
	world.tick = 150
	_check("币余额只够一件，不能溢出或白扣", market.set_auto_sale(world, _rule()).ok
		and market.step_auto(world).size() == 1 and world.industry.coins == LIMIT and world.materials.metal == 14)


func _bad_rows(raw: Dictionary) -> bool:
	for change in [{"epoch": 1}, {"version": 2}, {"extra": 1}, {"rules": {"metal": {"keep": 0}}},
			{"rules": {"metal": {"keep": 0, "min_price": 1, "priority": "other"}}},
			{"rules": {"metal": {"keep": 0.5, "min_price": 1, "priority": HAUL}}},
			{"rules": {"bearing/00": {"keep": 1, "min_price": 1, "priority": GUILD}}},
			{"fulfilled": {HAUL: "bad"}}, {"fulfilled": {"other": "other:0"}},
			{"purchased": {HAUL: {"organic": 1}}}, {"purchased": {HAUL: {"metal": false}}},
			{"purchased": {GUILD: {"organic": 0}}}, {"purchased": {GUILD: {"organic": 3}}},
			{"purchased": {HAUL: {}}}]:
		if market.restore_trade(raw.merged(change, true), world.tick, 17) or market.trade_snapshot(world.tick) != raw:
			return false
	return true


func _persist() -> void:
	_new()
	if not _check("准备已购、已交、有规则的运行档", market.buy(world, _buy()).ok and market.fulfill(world, _order()).ok
			and market.set_auto_sale(world, _rule("metal", 1, 0)).ok):
		return
	world.tick = 150
	var raw: Dictionary = market.trade_snapshot(150)
	_check("逐项拒绝畸形规则、版本、超购和外来订单，原账不变", _bad_rows(raw))
	var other = Market.new()
	_check("未满足本轮累计交货量不能伪造履约", not other.restore_trade(raw, 150, 17))
	_check("旧档非空扩展不能降级", not market.restore_trade(raw, 150, 16) and market.trade_snapshot(150) == raw)
	_check("JSON 重开同步重建供货、订单、规则，恢复窗口不再卖货", other.restore(market.snapshot(150), 150)
		and other.restore_trade(JSON.parse_string(JSON.stringify(raw)), 150, 17)
		and other.trade_snapshot(150) == raw and other.step_auto(world).is_empty())
	raw.rules.metal.keep = 9
	raw.purchased.clear()
	raw.fulfilled.clear()
	_check("修改快照不影响已购、已交和规则", other.view(world).rules.metal.keep == 0
		and other.view(world).merchants[0].supplies[0].remaining == 1 and other.view(world).merchants[0].order.fulfilled)
	world.tick = 1800
	var fresh: Dictionary = other.trade_snapshot(1800)
	_check("跨轮仅刷新库存和订单；自动规则保留且仍能成交", fresh.epoch == 1 and fresh.purchased.is_empty()
		and fresh.fulfilled.is_empty() and fresh.rules.has("metal") and not other.step_auto(world).is_empty())


func _init() -> void:
	SaveManager.use_test_directory()
	_basic()
	_quotes()
	_atomicity()
	_auto()
	_persist()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
