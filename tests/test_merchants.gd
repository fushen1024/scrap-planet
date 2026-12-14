extends SceneTree

const Merchants := preload("res://core/merchants.gd")
const R := preload("res://data/industry_rules.gd")
const FREIGHT := "salvage_union"
const GUILD := "growers_guild"
var market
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
	sim.state.add_materials({"metal": 18, "plastic": 10, "organic": 10})
	market = Merchants.new()


func _offer(merchant: String, id: String, quantity: int = 1) -> Dictionary:
	return market.quote(sim.state, {"merchant_id": merchant, "id": id, "quantity": quantity})


func _all() -> Array:
	return [sim.snapshot(), market.snapshot(sim.state.tick)]


func _refused(payload: Dictionary) -> bool:
	var before := _all()
	var result: Dictionary = market.sell(sim.state, payload)
	return not result.ok and result.events.is_empty() and result.data.is_empty() and before == _all()


func _schedule() -> void:
	_new()
	var before := _all()
	var board: Dictionary = market.view(sim.state)
	if not _check("两家商会同场报价，首轮货运靠港、园艺远程", board.get("merchants", []).size() == 2
			and board.merchants[0].merchant_id == FREIGHT and board.merchants[0].docked
			and board.merchants[1].merchant_id == GUILD and not board.merchants[1].docked):
		return
	var initial := _offer(FREIGHT, "metal")
	var guild := _offer(GUILD, "metal")
	_check("商会按货品偏好给出不同价格及收购量", initial.price > guild.price and initial.remaining > guild.remaining
		and _offer(GUILD, "organic").price > _offer(FREIGHT, "organic").price)
	board.merchants[0].offers.clear()
	_check("询价和修改视图不改变库存与报价", before == _all() and initial == _offer(FREIGHT, "metal")
		and market.view(sim.state).merchants[0].offers.size() > 0)
	sim.state.tick = 1799
	_check("到访最后一步仍可按原价确认", market.view(sim.state).remaining_ticks == 1 and _offer(FREIGHT, "metal") == initial)
	sim.state.tick = 1800
	board = market.view(sim.state)
	_check("到访轮换不接收上轮报价", board.epoch == 1 and not board.merchants[0].docked
		and board.merchants[1].docked and _refused(initial))
	_check("离港后仍可远程出售", market.sell(sim.state, _offer(FREIGHT, "metal")).ok)
	sim.state.tick = 3600
	_check("需求恢复但相同价格也不能重用旧报价", _offer(FREIGHT, "metal").remaining == initial.remaining
		and _offer(FREIGHT, "metal").price == initial.price and _refused(initial))


func _pricing() -> void:
	_new()
	var quote := _offer(FREIGHT, "metal", 9)
	if not _check("9 份跨三档 4×6 + 4×4 + 1×3，不能整批套首价", quote.get("price") == 43
			and quote.first_price == 6 and quote.last_price == 3 and quote.available == 18 and quote.remaining == 12):
		return
	var other := _offer(GUILD, "metal")
	var result: Dictionary = market.sell(sim.state, quote)
	_check("成交只扣一次并发出同额事件", result.ok and sim.state.material_count("metal") == 9
		and sim.state.industry.coins == 43 and result.events.size() == 1 and result.events[0].type == &"traded"
		and result.events[0].payload == result.data and result.data.action == "sell" and result.data.price == 43
		and result.data.merchant_id == FREIGHT and result.data.id == "metal" and result.data.quantity == 9)
	_check("相同报价不可二次成交，其他商会仍保有原需求", _refused(quote) and _offer(GUILD, "metal").remaining == other.remaining)
	_check("需求仅余 3 份，整批超过拒绝而非部分结算", _offer(FREIGHT, "metal", 4).is_empty()
		and _offer(FREIGHT, "metal", 3).price == 9)
	_check("满额后暂停收购，常驻商城仍能兜底", market.sell(sim.state, _offer(FREIGHT, "metal", 3)).ok
		and _offer(FREIGHT, "metal").is_empty()
		and sim.submit({"type": "trade", "payload": {"action": "sell", "id": "metal"}}).ok
		and sim.state.industry.coins == 55 and sim.state.material_count("metal") == 5)
	_new()
	for i in 9:
		market.sell(sim.state, _offer(FREIGHT, "metal"))
	_check("拆成 9 次出售与同轮整批净额相同", sim.state.industry.coins == 43 and _offer(FREIGHT, "metal").remaining == 3)


func _atomicity() -> void:
	_new()
	var q := _offer(FREIGHT, "metal", 3)
	var valid := not q.is_empty()
	for field in q:
		var tampered := q.duplicate()
		tampered[field] = float(q[field]) if q[field] is int else "bad"
		valid = valid and _refused(tampered)
		tampered.erase(field)
		valid = valid and _refused(tampered)
	_check("报价缺字段、等值浮点冒充整数、非法标识均不改账", valid)
	var changed := {"merchant_id": GUILD, "world_seed": 123, "epoch": 1, "id": "plastic", "quantity": 2,
		"available": 3, "remaining": 1, "price": 99, "first_price": 99, "last_price": 99, "extra": true}
	valid = true
	for key in changed:
		valid = valid and _refused(q.merged({key: changed[key]}, true))
	_check("确认时逐项重核参数、库存、需求及报价", valid)
	valid = true
	for amount in [0, -1, 1.0, 1.5, true, "3", null, 9223372036854775807]:
		valid = valid and market.quote(sim.state, {"merchant_id": FREIGHT, "id": "metal", "quantity": amount}).is_empty()
	_check("不接受非法数量、未知商会、未知货品或不足库存", valid and _offer("bad", "metal").is_empty()
		and _offer(FREIGHT, "filter/99").is_empty() and _offer(FREIGHT, "bearing/0").is_empty())
	sim.state.industry.coins = 2147483647 - 17
	_check("余额溢出整笔拒绝，商会库存亦不变", _refused(q))
	sim.state.industry.coins -= 1
	_check("恰好达到余额上限可成交", market.sell(sim.state, q).ok and sim.state.industry.coins == 2147483647)
	_new()
	q = _offer(FREIGHT, "metal", 3)
	sim.submit({"type": "trade", "payload": {"action": "sell", "id": "metal"}})
	_check("另一笔交易改变可用量，需重新确认", _refused(q))
	sim.state.industry.production.job = {"cost": {"metal": 15}}
	_check("产线预留不可卖；只卖剩余可用量", _offer(FREIGHT, "metal", 3).is_empty()
		and market.sell(sim.state, _offer(FREIGHT, "metal", 2)).ok and sim.state.material_count("metal") == 15)


func _grades() -> void:
	_new()
	var industry := sim.state.industry
	industry.products = {"bearing/0": 2, "bearing/1": 2, "bearing/4": 2}
	industry.discovered = {"bearing": true}
	var q := _offer(FREIGHT, "bearing/4", 2)
	_check("同品不同品质报价、库存和收购量独立", q.price > _offer(FREIGHT, "bearing/0", 2).price
		and market.sell(sim.state, q).ok and industry.products == {"bearing/0": 2, "bearing/1": 2}
		and _offer(FREIGHT, "bearing/0").remaining == q.remaining)
	industry.production.job = {"cost": {"bearing/1": 1}}
	_check("成品按品质扣除预留", _offer(FREIGHT, "bearing/1", 2).is_empty()
		and market.sell(sim.state, _offer(FREIGHT, "bearing/1")).ok and industry.products["bearing/1"] == 1)
	_new()
	# 逐层展开的独立验算：坯 30；转子 30+29；套件 59+36。
	var costs := {"bearing": 29, "casing": 28, "filter": 25, "alloy_blank": 30, "precision_rotor": 59, "factory_kit": 95}
	var valid := true
	for epoch in 2:
		sim.state.tick = epoch * 1800
		for merchant in [FREIGHT, GUILD]:
			for i in R.MATERIALS.size():
				var price: int = _offer(merchant, R.MATERIALS[i]).price
				valid = valid and price > 0 and price < R.BUY[i]
			for product in R.RECIPES:
				var previous := 0
				var cost: int = costs.get(product, 0)
				for grade in R.GRADES.size():
					var id := "%s/%d" % [product, grade]
					sim.state.industry.products = {id: 1}
					var ask := _offer(merchant, id)
					valid = valid and not ask.is_empty() and ask.price > previous and ask.price < cost
					previous = ask.get("price", 0)
	_check("全档品质单价递增；靠港与远程最高价均低于买料成本", valid)


func _catalog_prices() -> void:
	_new()
	# 偏好商会靠港首档加价 25%，各档给更高品质预留至少一币空间。
	var expected := {
		"bearing": [12, 16, 20, 25, 28],
		"casing": [12, 16, 20, 25, 27],
		"filter": [12, 16, 20, 23, 24],
		"alloy_blank": [12, 15, 17, 21, 25],
		"precision_rotor": [23, 27, 31, 36, 41],
		"factory_kit": [36, 40, 45, 51, 60],
	}
	var consistent := true
	for product in expected:
		var garden: bool = product in ["filter", "factory_kit"]
		sim.state.tick = 1800 if garden else 0
		var merchant := GUILD if garden else FREIGHT
		var board: Dictionary = market.view(sim.state)
		var entries: Array = board.merchants[1 if garden else 0].offers
		var prices := []
		for grade in 5:
			var id := "%s/%d" % [product, grade]
			sim.state.industry.products = {id: 1}
			var q := _offer(merchant, id)
			prices.append(q.get("price", -1))
			var line := entries.filter(func(row): return row.id == id)
			consistent = consistent and line.size() == 1 and line[0].unit_price == q.get("price") \
				and line[0].remaining == q.get("remaining")
		_check("%s 五档报价含上游成本与品质上界" % R.RECIPES[product].name, prices == expected[product])
	var receipt: Dictionary = market.sell(sim.state, _offer(GUILD, "factory_kit/4"))
	_check("商会看板、询价、套件实付金额一致", consistent and receipt.ok and receipt.data.price == 60
		and sim.state.industry.coins == 60 and sim.state.industry.products.is_empty())


func _persistence() -> void:
	_new()
	market.sell(sim.state, _offer(FREIGHT, "metal", 5))
	market.sell(sim.state, _offer(GUILD, "organic", 2))
	var saved: Dictionary = market.snapshot(0)
	var copy = Merchants.new()
	_check("JSON 往返保留商会库存、剩余需求及报价", copy.restore(JSON.parse_string(JSON.stringify(saved)), 0)
		and copy.snapshot(0) == saved and copy.view(sim.state) == market.view(sim.state))
	saved.stock[FREIGHT].metal = 1
	_check("快照与运行中库存无共享引用", _offer(FREIGHT, "metal").remaining == 7)
	var before := _all()
	var safe := true
	for bad in [null, {}, {"epoch": 0}, {"epoch": 1, "stock": {}}, {"epoch": 0.1, "stock": {}},
			{"epoch": 0, "stock": {"other": {"metal": 1}}}, {"epoch": 0, "stock": {FREIGHT: {"missing": 1}}},
			{"epoch": 0, "stock": {FREIGHT: {"metal": 13}}}, {"epoch": 0, "stock": {FREIGHT: {"metal": 0}}},
			{"epoch": 0, "stock": {FREIGHT: {"metal": 1.1}}}, {"epoch": 0, "stock": {FREIGHT: {"metal": true}}}]:
		safe = safe and not market.restore(bad, 0) and _all() == before
	_check("坏档、错轮、未定义货物或库存越界不替换现状", safe)
	_check("跨轮无交易自动清空库存，旧档不得倒灌", market.snapshot(3600) == {"epoch": 2, "stock": {}}
		and not copy.restore(market.snapshot(0), 3600))


func _init() -> void:
	SaveManager.use_test_directory()
	_schedule()
	_pricing()
	_atomicity()
	_grades()
	_catalog_prices()
	_persistence()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
