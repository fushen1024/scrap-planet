extends SceneTree

## 05.4 独立核账：夹具只预置报价所需货号和周转金；所有交易均走 Simulation。
## 按四件装均摊成本验算，保留四倍整数精度，不能用常驻商城单件价作下限。
const R := preload("res://data/industry_rules.gd")
const HAUL := "salvage_union"
const GROW := "growers_guild"
const PACK := {"metal": 39, "plastic": 35, "organic": 31}
const STOCK := {HAUL: {"metal": 2, "plastic": 1}, GROW: {"organic": 2}}
const COST4 := {"bearing": 113, "casing": 109, "filter": 97,
	"alloy_blank": 117, "precision_rotor": 230, "factory_kit": 370}
const ORDERS := [
	{HAUL: {"metal": 2, "plastic": 1}, GROW: {"organic": 2, "plastic": 1}},
	{HAUL: {"bearing/0": 1, "metal": 1}, GROW: {"filter/0": 1, "organic": 1}},
]
var sim := Simulation.new()
var passed := 0
var failed := 0


func _check(ok: bool, label: String) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _new() -> void:
	sim.setup(ConfigLoader.load_level_config(0))
	sim.state.industry.coins = 1000


func _submit(kind: String, payload: Dictionary) -> Dictionary:
	return sim.submit({"type": kind, "payload": payload})


func _reject(kind: String, payload: Dictionary) -> bool:
	var before := sim.snapshot()
	var result := _submit(kind, payload)
	return not result.ok and result.events.is_empty() and before == sim.snapshot()


func _merchant(mid: String) -> Dictionary:
	for merchant in sim.query({"kind": "merchants", "trade_quotes": true}).merchants:
		if merchant.merchant_id == mid:
			return merchant
	return {}


func _quote(mid: String, id: String, qty: int) -> Dictionary:
	return sim.query({"kind": "merchant_quote", "merchant_id": mid, "id": id, "quantity": qty})


func _balance(id: String) -> int:
	if PACK.has(id):
		return sim.state.material_count(id)
	return sim.state.industry.products.get(id, 0)


func _cost4(id: String, depth := 0) -> int:
	if PACK.has(id):
		return PACK[id]
	var base := id.get_slice("/", 0)
	if depth >= 3 or not R.RECIPES.has(base):
		return -1
	var recipe: Dictionary = R.RECIPES[base]
	var cost := 0
	for i in R.MATERIALS.size():
		cost += int(recipe.min[i]) * int(PACK.get(R.MATERIALS[i], 0))
	for part in recipe.get("parts", {}):
		var upstream := _cost4(part, depth + 1)
		if upstream <= 0:
			return -1
		cost += upstream * int(recipe.parts[part])
	return cost


## 两商会 × 靠港/远程 × 33 货号。逐项询价全部前缀，再按需求整批成交。
func _sweep(row: Dictionary, mid: String, ceiling: int) -> bool:
	var id: String = row.id
	var total := 0
	var last := row.unit_price as int
	var qty: int = row.remaining
	if qty <= 0 or last <= 0 or 4 * last >= ceiling:
		return false
	for n in range(1, qty + 1):
		var q := _quote(mid, id, n)
		if q.is_empty() or q.first_price != row.unit_price or q.last_price <= 0 or q.last_price > last:
			return false
		last = q.last_price
		total += last
		if q.price != total:
			return false
	var before := _balance(id)
	var wallet: int = sim.state.industry.coins
	var sold := _submit("merchant_sale", _quote(mid, id, qty))
	return sold.ok and sold.data.price == total and sim.state.industry.coins == wallet + total \
		and _balance(id) == before - qty and _quote(mid, id, 1).is_empty()


func _catalog(epoch: int) -> bool:
	_new()
	sim.advance_to(1800 * epoch)
	var keys := PACK.keys()
	for product in R.RECIPES:
		if _cost4(product) != COST4.get(product):
			return false
		sim.state.industry.discovered[product] = true
		for grade in R.GRADES.size():
			keys.append("%s/%d" % [product, grade])
	if keys.size() != 33 or R.GRADES.size() != 5:
		return false
	var board := sim.query({"kind": "merchants"})
	if board.epoch != epoch or board.merchants.size() != 2:
		return false
	for merchant in board.merchants:
		var mid: String = merchant.merchant_id
		if merchant.docked != (mid == [HAUL, GROW][epoch]) or merchant.offers.size() != keys.size():
			return false
		var seen := {}
		for row in merchant.offers:
			var id: String = row.id
			if id not in keys or seen.has(id):
				return false
			seen[id] = true
			# 逐货号备货，库存和成品槽数从不超限。
			if PACK.has(id):
				sim.state.add_materials({id: row.remaining + 1})
			else:
				sim.state.industry.products = {id: row.remaining + 1}
			var floor4 := _cost4(id)
			if not _sweep(row, mid, floor4):
				print("报价/最终账目不符 ", epoch, " ", mid, " ", id, " 成本×4=", floor4, " ", row)
				return false
			var before: int = sim.state.industry.coins
			var retail := _submit("trade", {"action": "sell", "id": id})
			if not retail.ok or retail.data.price * 4 >= floor4 or sim.state.industry.coins != before + retail.data.price \
					or _balance(id) != 0:
				return false
	return true


func _reload() -> bool:
	var copy := Simulation.new()
	if not copy.restore(JSON.parse_string(JSON.stringify(sim.snapshot()))).ok:
		return false
	sim = copy
	return true


func _purchases() -> bool:
	_new()
	for id in PACK:
		var coins: int = sim.state.industry.coins
		if not _submit("trade", {"action": "buy", "id": id, "quantity": 4}).ok \
				or coins - sim.state.industry.coins != PACK[id] + 1 or _balance(id) != 4:
			return false
	for id in ["plant_fiber", "bio_resin", "factory_kit/0"]:
		if not _reject("trade", {"action": "buy", "id": id}):
			return false
	for epoch in 2:
		sim.advance_to(1800 * epoch)
		var paid: int = sim.state.industry.coins
		for mid in STOCK:
			if _merchant(mid).supplies.size() != STOCK[mid].size():
				return false
			for id in STOCK[mid]:
				var count: int = STOCK[mid][id]
				var ask := {"kind": "merchant_buy_quote", "merchant_id": mid, "id": id}
				for i in count:
					var available: Array = _merchant(mid).supplies.filter(func(row): return row.id == id)
					var q := sim.query(ask)
					if available.size() != 1 or q.is_empty() or available[0].quote != q or available[0].quantity != 4 \
							or available[0].remaining != count - i or available[0].price != PACK[id]:
						return false
					if not _reject("merchant_buy", q.merged({"price": PACK[id] - 1}, true)):
						return false
					var units := _balance(id)
					var coins: int = sim.state.industry.coins
					var bought := _submit("merchant_buy", q)
					if not bought.ok or bought.data.price != PACK[id] or sim.state.industry.coins != coins - PACK[id] \
							or _balance(id) != units + 4 or not _reject("merchant_buy", q):
						return false
				if not sim.query(ask).is_empty():
					return false
		if paid - sim.state.industry.coins != 175 or not _reload():
			return false
		sim.advance_to(1800 * (epoch + 1) - 1)
		for mid in STOCK:
			for row in _merchant(mid).supplies:
				if row.remaining != 0 or not row.quote.is_empty():
					return false
	return true


func _deliver(mid: String, recipe: Dictionary) -> bool:
	var order: Dictionary = _merchant(mid).order
	var ask := {"kind": "merchant_order_quote", "merchant_id": mid}
	var q := sim.query(ask)
	if q.is_empty() or order.quote != q or order.fulfilled or order.bonus != 3 or order.lines.size() != recipe.size():
		return false
	var expected := 3
	var cost := 0
	var balances := {}
	var demand := {}
	for line in order.lines:
		var id: String = line.id
		if balances.has(id) or recipe.get(id) != line.quantity:
			return false
		var direct := _quote(mid, id, line.quantity)
		if direct.is_empty():
			return false
		expected += direct.price
		cost += _cost4(id) * int(line.quantity)
		balances[id] = _balance(id) - int(line.quantity)
		demand[id] = int(direct.remaining) - int(line.quantity)
	if order.price != expected or 4 * expected >= cost or not _reject("merchant_order", q.merged({"price": expected + 1}, true)):
		print("订单总额或成本异常 ", mid, " ", order, " 总成本×4=", cost)
		return false
	var coins: int = sim.state.industry.coins
	var paid := _submit("merchant_order", q)
	if not paid.ok or paid.data.price != expected or sim.state.industry.coins != coins + expected \
			or not _reject("merchant_order", q) or not sim.query(ask).is_empty():
		return false
	for id in balances:
		if _balance(id) != balances[id] or _quote(mid, id, 1).get("remaining") != demand[id]:
			return false
	return _merchant(mid).order.fulfilled


func _orders(cross: bool) -> bool:
	_new()
	# 特意留有足够交第二单的同级库存，避免把缺料误认为防重成功。
	sim.state.add_materials({"metal": 24, "plastic": 24, "organic": 24})
	sim.state.industry.discovered = {"bearing": true, "filter": true}
	sim.state.industry.products = {"bearing/0": 4, "filter/0": 4, "bearing/1": 1, "filter/1": 1}
	for epoch in 2:
		sim.advance_to(1800 * epoch)
		for mid in STOCK:
			# 先消耗偏好材料首档的三件，让偶数轮订单跨档，不能整单套用最高价。
			var key := "metal" if mid == HAUL else "organic"
			if cross and not _submit("merchant_sale", _quote(mid, key, 3)).ok:
				return false
			if not _deliver(mid, ORDERS[epoch][mid]):
				return false
		var coins: int = sim.state.industry.coins
		if not _reload():
			return false
		sim.advance_to(1800 * (epoch + 1) - 1)
		for mid in STOCK:
			var order: Dictionary = _merchant(mid).order
			if not order.fulfilled or not order.quote.is_empty() or sim.state.industry.coins != coins:
				return false
	sim.advance_to(3600)
	return _balance("bearing/1") == 1 and _balance("filter/1") == 1 \
		and not _merchant(HAUL).order.fulfilled and not _merchant(GROW).order.fulfilled


func _auto(priority: String) -> bool:
	_new()
	sim.state.add_materials({"metal": 15})
	var all := _quote(HAUL, "metal", 12)
	var prefix := _quote(HAUL, "metal", 8)
	if all.get("price") != 52 or all.last_price != 3 or prefix.get("price") != 40 or prefix.last_price != 4:
		return false
	var rule := {"world_seed": sim.state.world_seed, "id": "metal", "enabled": true,
		"min_price": 4, "keep": 3, "priority": priority}
	if not _submit("set_auto_sale", rule).ok:
		return false
	sim.advance_to(149)
	if _balance("metal") != 15 or sim.state.industry.coins != 1000:
		return false
	var deals := sim.advance_to(150).filter(func(e): return e.type == &"traded")
	if deals.size() != 1:
		return false
	var data: Dictionary = deals[0].payload
	if not data.automatic or data.merchant_id != HAUL or data.quantity != 8 or data.price != 40:
		return false
	sim.advance_to(300)
	return _balance("metal") == 7 and sim.state.industry.coins == 1040 and _quote(HAUL, "metal", 1).price == 3


## 每货号把最高首价本身设为限价。靠港/远程各跑一次，下一件低一币也不能混入。
func _auto_catalog(epoch: int) -> bool:
	_new()
	var haul: Array = _merchant(HAUL).offers
	var grow: Array = _merchant(GROW).offers
	if haul.size() != 33 or grow.size() != haul.size():
		return false
	for i in haul.size():
		# 每轮第 12 次定时交易恰逢换轮；分组保证只测试指定轮次。
		if i % 11 == 0:
			_new()
			sim.advance_to(1800 * epoch)
		var id: String = haul[i].id
		var preferred := HAUL if haul[i].remaining > grow[i].remaining else GROW
		var qty := maxi(haul[i].remaining, grow[i].remaining)
		if PACK.has(id):
			sim.state.add_materials({id: qty + 1})
		else:
			sim.state.industry.discovered[id.get_slice("/", 0)] = true
			sim.state.industry.products = {id: qty + 1}
		var best := _quote(preferred, id, 1)
		if best.is_empty():
			return false
		# 传说滤芯封顶后两家可能同价；首选达限后次选也可按该价成交。
		var count := 0
		var bids := []
		for mid in [preferred, GROW if preferred == HAUL else HAUL]:
			var bid := {}
			for n in range(1, qty - count + 1):
				var next := _quote(mid, id, n)
				if next.is_empty() or next.last_price < best.first_price:
					break
				bid = next
			if not bid.is_empty():
				count += bid.quantity
				bids.append(bid)
		var rule := {"world_seed": sim.state.world_seed, "id": id, "enabled": true,
			"min_price": best.first_price, "keep": 1, "priority": preferred}
		if not _submit("set_auto_sale", rule).ok:
			return false
		var wallet: int = sim.state.industry.coins
		var events := sim.advance_to(sim.state.tick + 150).filter(func(e): return e.type == &"traded")
		if events.size() != bids.size() or sim.state.industry.coins != wallet + count * best.first_price \
				or _balance(id) != qty + 1 - count:
			print("限价前缀不符 ", epoch, " ", id, " ", bids, " ", events)
			return false
		for j in bids.size():
			var actual: Dictionary = events[j].payload
			if not actual.automatic or actual.id != id or actual.price != bids[j].price \
					or actual.quantity != bids[j].quantity or actual.merchant_id != bids[j].merchant_id:
				return false
		rule.enabled = false
		if not _submit("set_auto_sale", rule).ok:
			return false
	return true


func _init() -> void:
	SaveManager.use_test_directory()
	for epoch in 2:
		_check(_catalog(epoch), "轮次%d：两商会全部33货号跨档逐件询价及实收，均低于递归购料成本" % epoch)
	_new()
	var first := _merchant(HAUL)
	if _check(first.has("supplies") and first.has("order"), "商会提供四件装和本轮订单"):
		_check(_purchases(), "两轮各五包限购，靠港及远程同价，读档不补货")
		_check(_orders(false), "两轮四单最高报价加奖励仍低于递归购料成本")
		_check(_orders(true), "跨档订单逐项扣货和需求，读档不重复收款，满轮才补货")
		for epoch in 2:
			_check(_auto_catalog(epoch), "轮次%d：33货号最高限价逐项实收，只成交最高价前缀" % epoch)
	_check(_auto(HAUL), "货运首选：尾价低于底价，即使整批均价达标也不卖")
	_check(_auto(GROW), "园艺首选：首选低于底价改投货运，不使用整批均价")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
