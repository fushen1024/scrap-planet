extends RefCounted

## 每局共享一份商会账本。轮次只取决于 tick；查询跨轮不写账，首笔成交再换轮。
const R := preload("res://data/industry_rules.gd")
const M := preload("res://data/merchant_rules.gd")
const Catalog := preload("res://core/industrial_catalog.gd")
const LIMIT := 2147483647
const AUTO_TICKS := M.AUTO_TICKS
static var _catalog_ok := Catalog.valid(R.RECIPES)
var _epoch := -1
var _stock := {}
var _purchased := {}
var _fulfilled := {}
var _rules := {}
var _last_auto_tick := -1
var _license_tick := -1
var _kelp_license_tick := -1
var _license_loaded := false
var _kelp_receipts := 0
var _active_id := 0


## 换区时钱包共享、材料复制。只允许当前激活的世界交割藻材，避免旧引用使用旧库存。
## 记录实例号而非对象引用，预览副本和未激活的读档候选不绑定。
func bind_active(world: WorldState) -> void:
	if world != null and world.merchants == self:
		_active_id = world.get_instance_id()


@warning_ignore("integer_division")
static func _round_at(tick: int) -> int:
	return tick / M.VISIT_TICKS


static func _docked(merchant_id: String, epoch: int) -> bool:
	return M.MERCHANTS[epoch % M.MERCHANTS.size()] == merchant_id


## 每币放大 PACK_SIZE 倍后比较整包价与常驻价，拆包后不丢失余数。
static func _raw_cost(index: int) -> int:
	var price: int = R.BUY[index] * M.PACK_SIZE
	var id: String = R.MATERIALS[index]
	for merchant_id in M.MERCHANTS:
		var pack: Dictionary = M.SUPPLIES[merchant_id].get(id, {})
		if not pack.is_empty():
			price = mini(price, pack.price)
	return price


@warning_ignore("integer_division")
static func _cap(cost: int) -> int:
	return (cost - 1) / M.PACK_SIZE


## 展开完整装配链，按实际零件数量累加；配置异常时仅按本级原料保守封顶。
static func _purchase_cost(product: String, depth := 1) -> int:
	var recipe: Dictionary = R.RECIPES[product]
	var cost := 0
	for i in R.MATERIALS.size():
		cost += int(recipe.min[i]) * _raw_cost(i)
	if _catalog_ok and depth < R.MAX_STAGES:
		for part in recipe.get("parts", {}):
			cost = mini(LIMIT, cost + int(recipe.parts[part]) * _purchase_cost(part, depth + 1))
	return cost


static func _terms(merchant_id: String, id: String) -> Dictionary:
	if not M.PREFERENCES.has(merchant_id):
		return {}
	var index := R.MATERIALS.find(id)
	if index >= 0:
		var preferred: bool = id in M.PREFERENCES[merchant_id]
		var raw := _raw_cost(index)
		return {"base": R.SELL[index], "cap": _cap(raw), "cost": raw,
			"band": M.MATERIAL_BAND * (2 if preferred else 1),
			"preference": M.FAVORED_MATERIAL_PERCENT if preferred else 100}
	var product := id.get_slice("/", 0)
	if not R.RECIPES.has(product):
		return {}
	var grade := R.GRADES.size()
	for i in R.GRADES.size():
		if id == "%s/%d" % [product, i]:
			grade = i
			break
	if grade >= R.GRADES.size():
		return {}
	var cost := _purchase_cost(product)
	var favored: bool = product in M.PREFERENCES[merchant_id]
	return {"base": R.product_price(product, grade), "cap": _cap(cost) - (R.GRADES.size() - 1 - grade), "cost": cost,
		"band": M.PRODUCT_BAND * (2 if favored else 1),
		"preference": M.FAVORED_PRODUCT_PERCENT if favored else 100}


@warning_ignore("integer_division")
static func _unit_price(terms: Dictionary, docked: bool, sold: int) -> int:
	var band: int = sold / int(terms.band)
	if band >= M.DEMAND_PERCENT.size():
		return 0
	var factor: int = terms.preference * M.DEMAND_PERCENT[band] * (100 if docked else M.REMOTE_PERCENT)
	return mini(terms.cap, maxi(1, int(terms.base) * factor / 1000000))


func _acquired(epoch: int, merchant_id: String, id: String) -> int:
	if epoch != _epoch:
		return 0
	return _stock.get(merchant_id, {}).get(id, 0)


static func _available(world, id: String) -> int:
	var stock: Dictionary = world.materials if id in R.MATERIALS else world.industry.products
	return int(stock.get(id, 0)) - world.industry.production.reserved(id)


func view(world, include_quotes := true) -> Dictionary:
	var epoch := _round_at(world.tick)
	var ids := R.MATERIALS.duplicate()
	var products := R.RECIPES.keys()
	products.sort()
	for product in products:
		for grade in R.GRADES.size():
			ids.append("%s/%d" % [product, grade])
	var merchants := []
	for merchant_id in M.MERCHANTS:
		var docked := _docked(merchant_id, epoch)
		var offers := []
		for id in ids:
			var terms := _terms(merchant_id, id)
			var sold := _acquired(epoch, merchant_id, id)
			offers.append({"id": id, "available": _available(world, id),
				"remaining": terms.band * M.DEMAND_PERCENT.size() - sold,
				"unit_price": _unit_price(terms, docked, sold)})
		var supplies := []
		for id in M.SUPPLIES[merchant_id]:
			supplies.append(_pack(world, merchant_id, id, include_quotes))
		merchants.append({"merchant_id": merchant_id, "name": M.NAMES[merchant_id], "docked": docked,
			"offers": offers, "supplies": supplies, "order": _order(world, merchant_id, include_quotes),
			"blueprint": harvester_offer(world, include_quotes) if merchant_id == M.HARVESTER.merchant_id else {},
			"kelp_blueprint": kelp_blueprint_offer(world, include_quotes) if merchant_id == M.KELP_HARVESTER.merchant_id else {}})
	return {"epoch": epoch, "remaining_ticks": M.VISIT_TICKS - world.tick % M.VISIT_TICKS,
		"merchants": merchants, "world_seed": world.world_seed, "rules": _rules.duplicate(true),
		"next_auto_ticks": AUTO_TICKS - world.tick % AUTO_TICKS}


## 订单和手动/自动售卖共用分档报价。仅按已核定的需求上限循环。
func _line(world, merchant_id: String, id: String, quantity: int) -> Dictionary:
	var terms := _terms(merchant_id, id)
	if terms.is_empty() or quantity < 1:
		return {}
	var epoch := _round_at(world.tick)
	var sold := _acquired(epoch, merchant_id, id)
	var remaining: int = terms.band * M.DEMAND_PERCENT.size() - sold
	var row := {"id": id, "quantity": quantity, "available": _available(world, id), "remaining": remaining,
		"first_price": 0, "last_price": 0, "price": 0}
	if quantity > remaining:
		return row
	var docked := _docked(merchant_id, epoch)
	var total := 0
	for i in quantity:
		var price := _unit_price(terms, docked, sold + i)
		if price <= 0 or total > LIMIT - price:
			return {}
		if i == 0:
			row.first_price = price
		row.last_price = price
		total += price
	row.price = total
	return row


## 绑定本次激活的 WorldState 和整张报价；该标识不进入事件和持久化数据。
static func _seal(world, merchant_id: String, data: Dictionary) -> Dictionary:
	data["world_seed"] = world.world_seed
	data["epoch"] = _round_at(world.tick)
	data["merchant_id"] = merchant_id
	data["quote_id"] = ("%d:" % world.get_instance_id() + JSON.stringify(data)).sha256_text()
	return data


## 园艺商会在首区无限量回收已采入库的藻材，不消耗普通货号的需求。
## 绑定本次激活、成交序号与本轮库存。卖出再补齐时仍须重新询价；序号不进存档。
func kelp_offer(world) -> Dictionary:
	var item: Dictionary = M.KELP
	var docked := _docked(item.merchant_id, _round_at(world.tick))
	var price: int = item.docked if docked else item.remote
	var held = world.materials.get(item.id, 0)
	var available := 0
	if held is int and held > 0 and held <= LIMIT:
		available = maxi(0, held - world.industry.production.reserved(item.id))
	var reason := &"ok"
	var bid := {}
	if world.merchants != self or _active_id != world.get_instance_id() \
			or world.level_id != 1 or world.map_id != "level_1" \
			or not world.water.active or world.water.world_seed != world.world_seed:
		reason = &"habitat_mismatch"
	elif available < 1 or world.materials.is_read_only():
		reason = &"insufficient_materials"
	elif world.industry.coins > LIMIT - price:
		reason = &"output_full"
	else:
		bid = _seal(world, item.merchant_id, {"id": item.id, "level_id": world.level_id, "zone": "west_water",
			"action": "sell", "quantity": 1, "available": available, "docked": docked, "price": price, "coin_delta": price})
		# 同轮点火再采回同量也不能重用旧报价；仅切换下炉选料不失效。
		var scope := "%d:%d:%d:%d:%d:%d:" % [get_instance_id(), _kelp_receipts, held, world.industry.coins,
			world.power.get_instance_id(), world.power.fuel_totals()[item.id]]
		bid["quote_id"] = (scope + str(bid.quote_id)).sha256_text()
	return {"id": item.id, "merchant_id": item.merchant_id, "name": M.NAMES[item.merchant_id], "quantity": 1,
		"docked": docked, "price": price, "available": available, "reason": reason, "quote": bid}


func quote(world, payload: Dictionary) -> Dictionary:
	var merchant_id = payload.get("merchant_id")
	var id = payload.get("id")
	var quantity = payload.get("quantity")
	if not merchant_id is String or not id is String or not quantity is int:
		return {}
	if id == M.KELP.id:
		return kelp_offer(world).quote if merchant_id == M.KELP.merchant_id and quantity == 1 else {}
	var row := _line(world, merchant_id, id, quantity)
	if row.is_empty() or row.price == 0 or quantity > row.available:
		return {}
	return _seal(world, merchant_id, row)


static func _fail(code: StringName) -> Dictionary:
	return {"ok": false, "code": code, "data": {}, "events": []}


## 只按服务端重算结果的结构遍历，不将浮点、布尔、StringName 等同于约定的原始类型。
static func _same(expected: Variant, given: Variant) -> bool:
	if typeof(expected) != typeof(given):
		return false
	if expected is Dictionary:
		if expected.size() != given.size():
			return false
		for key in given:
			if not key is String or not expected.has(key) or not _same(expected[key], given[key]):
				return false
		return true
	if expected is Array:
		if expected.size() != given.size():
			return false
		for i in expected.size():
			if not _same(expected[i], given[i]):
				return false
		return true
	return expected == given


static func _receipt(world, data: Dictionary) -> Dictionary:
	data.erase("quote_id")
	return {"ok": true, "code": OK, "data": data,
		"events": [{"type": &"traded", "tick": world.tick, "payload": data.duplicate(true)}]}


func _roll(epoch: int) -> void:
	if _epoch != epoch:
		_stock.clear()
		_purchased.clear()
		_fulfilled.clear()
		_epoch = epoch


## 进入提交区之前必须校验整笔交割，包括最后一行和总余额。
func _deliver(world, merchant_id: String, row: Dictionary) -> void:
	var id: String = row.id
	var stock: Dictionary = world.materials if id in R.MATERIALS else world.industry.products
	stock[id] -= row.quantity
	if stock[id] == 0:
		stock.erase(id)
	if not _stock.has(merchant_id):
		_stock[merchant_id] = {}
	_stock[merchant_id][id] = _acquired(_epoch, merchant_id, id) + row.quantity


func sell(world, payload: Dictionary) -> Dictionary:
	var current := quote(world, payload)
	if current.is_empty() or not _same(current, payload):
		return _fail(&"quote_changed")
	if world.industry.coins > LIMIT - current.price:
		return _fail(&"output_full")
	if current.id == M.KELP.id:
		if not world.spend_materials({current.id: 1}):
			return _fail(&"insufficient_materials")
		if world.material_count(current.id) == 0:
			world.materials.erase(current.id)
		world.industry.coins += current.price
		_kelp_receipts += 1
		return _receipt(world, current)
	_roll(current.epoch)
	_deliver(world, current.merchant_id, current)
	world.industry.coins += current.price
	current.action = "sell"
	return _receipt(world, current)


func _pack(world, merchant_id: String, id: String, include_quotes := true) -> Dictionary:
	var item: Dictionary = M.SUPPLIES[merchant_id][id]
	var epoch := _round_at(world.tick)
	var taken: int = _purchased.get(merchant_id, {}).get(id, 0) if epoch == _epoch else 0
	var count: int = world.material_count(id)
	var row := {"id": id, "quantity": M.PACK_SIZE, "price": item.price, "remaining": item.packs - taken}
	var reason := &"ok"
	if row.remaining <= 0:
		reason = &"sold_out"
	elif world.industry.coins < row.price:
		reason = &"insufficient_coins"
	elif count > LIMIT - M.PACK_SIZE:
		reason = &"output_full"
	var bid := {}
	if include_quotes and reason == &"ok":
		bid = _seal(world, merchant_id, row.merged({"action": "buy", "coin_delta": -item.price, "owned": count}))
	row.reason = reason
	row.quote = bid
	return row


## 06.2 / G10：由园艺商会永久授权，不是每轮可采购的整包物品。
## 正式成交只登记许可，不复制制造样本、零件库存、设备或自动售卖规则。
func has_harvester_license() -> bool:
	return _license_tick >= 0


func purchase_tick() -> int:
	return _license_tick


func harvester_offer(world, include_quotes := true) -> Dictionary:
	return _license_offer(world, M.HARVESTER, has_harvester_license(), include_quotes)


func kelp_purchase_tick() -> int:
	return _kelp_license_tick


func kelp_blueprint_offer(world, include_quotes := true) -> Dictionary:
	return _license_offer(world, M.KELP_HARVESTER, kelp_purchase_tick() >= 0, include_quotes)


func _license_offer(world, item: Dictionary, owned: bool, include_quotes: bool) -> Dictionary:
	var docked := _docked(item.merchant_id, _round_at(world.tick))
	var reason := &"ok"
	if owned:
		reason = &"already_owned"
	elif item.id == M.KELP_HARVESTER.id and (_active_id != world.get_instance_id() or world.merchants != self):
		reason = &"habitat_mismatch"
	elif world.industry.coins < item.price:
		reason = &"insufficient_coins"
	var bid := {}
	if include_quotes and reason == &"ok" and world.merchants == self:
		bid = _seal(world, item.merchant_id, {"id": item.id, "quantity": 1, "price": item.price,
			"action": "buy", "coin_delta": -item.price, "docked": docked, "balance": world.industry.coins})
	return {"id": item.id, "name": item.name, "merchant_id": item.merchant_id, "quantity": 1,
		"price": item.price, "docked": docked, "owned": owned, "reason": reason, "quote": bid}


func buy_quote(world, payload: Dictionary) -> Dictionary:
	var merchant_id = payload.get("merchant_id")
	var id = payload.get("id")
	if not merchant_id is String or not id is String:
		return {}
	if merchant_id == M.HARVESTER.merchant_id and id == M.HARVESTER.id:
		return harvester_offer(world).quote
	if merchant_id == M.KELP_HARVESTER.merchant_id and id == M.KELP_HARVESTER.id:
		return kelp_blueprint_offer(world).quote
	if not M.SUPPLIES.get(merchant_id, {}).has(id):
		return {}
	return _pack(world, merchant_id, id).quote


func buy(world, payload: Dictionary) -> Dictionary:
	var current := buy_quote(world, payload)
	if current.is_empty() or not _same(current, payload):
		return _fail(&"quote_changed")
	if current.id in [M.HARVESTER.id, M.KELP_HARVESTER.id]:
		if current.id == M.KELP_HARVESTER.id:
			_kelp_license_tick = world.tick
		else:
			_license_tick = world.tick
		world.industry.coins -= current.price
		return _receipt(world, current)
	_roll(current.epoch)
	var merchant_id: String = current.merchant_id
	if not _purchased.has(merchant_id):
		_purchased[merchant_id] = {}
	_purchased[merchant_id][current.id] = _purchased[merchant_id].get(current.id, 0) + 1
	world.add_materials({current.id: current.quantity})
	world.industry.coins -= current.price
	return _receipt(world, current)


static func _order_id(merchant_id: String, epoch: int) -> String:
	return "%s:%d" % [merchant_id, epoch]


static func _basket(merchant_id: String, epoch: int) -> Dictionary:
	var cycle: Array = M.ORDERS[merchant_id]
	return cycle[epoch % cycle.size()]


func _order(world, merchant_id: String, include_quotes := true) -> Dictionary:
	var epoch := _round_at(world.tick)
	var complete := epoch == _epoch and _fulfilled.has(merchant_id)
	var basket := _basket(merchant_id, epoch)
	var rows := []
	var total := M.ORDER_BONUS
	var cost := 0
	var reason := &"ok"
	# 配置用唯一货号做键。同一物品不可分成两行重复使用本档余量。
	for id in basket:
		var line := _line(world, merchant_id, id, basket[id])
		rows.append(line)
		if line.is_empty() or line.price <= 0 or line.price > LIMIT - total:
			reason = &"demand_exhausted"
			continue
		if line.available < line.quantity and reason == &"ok":
			reason = &"insufficient_materials"
		cost += int(_terms(merchant_id, id).cost) * int(line.quantity)
		total += int(line.price)
	# 奖励也算进整篮子的回售价，不能将供货拆包或装配后无成本换币。
	if reason == &"demand_exhausted" or total * M.PACK_SIZE >= cost:
		total = 0
		reason = &"demand_exhausted"
	if complete:
		reason = &"order_fulfilled"
	elif world.industry.coins > LIMIT - total:
		reason = &"output_full"
	var row := {"order_id": _order_id(merchant_id, epoch), "lines": rows, "bonus": M.ORDER_BONUS, "price": total}
	var bid := {}
	if include_quotes and reason == &"ok":
		bid = _seal(world, merchant_id, row.duplicate(true).merged({"action": "order", "coin_delta": total}))
	row.fulfilled = complete
	row.reason = reason
	row.quote = bid
	return row


func order_quote(world, payload: Dictionary) -> Dictionary:
	var merchant_id = payload.get("merchant_id")
	if not merchant_id is String or not M.ORDERS.has(merchant_id):
		return {}
	return _order(world, merchant_id).quote


func fulfill(world, payload: Dictionary) -> Dictionary:
	var current := order_quote(world, payload)
	if current.is_empty() or not _same(current, payload):
		return _fail(&"quote_changed")
	_roll(current.epoch)
	for line in current.lines:
		_deliver(world, current.merchant_id, line)
	_fulfilled[current.merchant_id] = current.order_id
	world.industry.coins += current.price
	return _receipt(world, current)


static func _rule(id: Variant, row: Variant, saved: bool) -> Dictionary:
	if not id is String or _terms(M.MERCHANTS[0], id).is_empty() or not row is Dictionary or row.size() != 3:
		return {}
	if not row.get("priority") is String or row.priority not in M.MERCHANTS:
		return {}
	if not saved and (not row.get("min_price") is int or not row.get("keep") is int):
		return {}
	if not _integer(row.get("min_price"), 1, LIMIT) or not _integer(row.get("keep"), 0, LIMIT):
		return {}
	return {"min_price": int(row.min_price), "keep": int(row.keep), "priority": row.priority}


func set_auto_sale(world, payload: Dictionary) -> Dictionary:
	if payload.size() != 6 or not payload.get("world_seed") is int or not payload.get("enabled") is bool:
		return _fail(&"invalid_payload")
	if payload.world_seed != world.world_seed:
		return _fail(&"quote_changed")
	var id = payload.get("id")
	var rule := _rule(id, {"min_price": payload.get("min_price"), "keep": payload.get("keep"),
		"priority": payload.get("priority")}, false)
	if rule.is_empty():
		return _fail(&"invalid_payload")
	if payload.enabled:
		if _rules.get(id) == rule:
			return _fail(&"unchanged")
		_rules[id] = rule
	elif not _rules.erase(id):
		return _fail(&"unchanged")
	return {"ok": true, "code": OK, "data": payload.duplicate(),
		"events": [{"type": &"auto_sale_changed", "tick": world.tick, "payload": payload.duplicate()}]}


## 每个货号按首选商会、其余商会顺序依次尝试。先扣制造预留，再扣用户保留。
func _auto_count(world, merchant_id: String, id: String, rule: Dictionary) -> int:
	var epoch := _round_at(world.tick)
	var sold := _acquired(epoch, merchant_id, id)
	var terms := _terms(merchant_id, id)
	var n := mini(_available(world, id) - rule.keep, terms.band * M.DEMAND_PERCENT.size() - sold)
	var docked := _docked(merchant_id, epoch)
	var room: int = LIMIT - world.industry.coins
	var count := 0
	while count < n:
		var price := _unit_price(terms, docked, sold + count)
		if price < rule.min_price or price > room:
			break
		room -= price
		count += 1
	return count


func step_auto(world) -> Array:
	if world.tick <= _last_auto_tick or world.tick <= 0 or world.tick > LIMIT or world.tick % AUTO_TICKS != 0:
		return []
	_last_auto_tick = world.tick
	var events := []
	var ids := _rules.keys()
	ids.sort()
	for id in ids:
		var rule: Dictionary = _rules[id]
		var order := M.MERCHANTS.duplicate()
		order.erase(rule.priority)
		order.push_front(rule.priority)
		for merchant_id in order:
			var n := _auto_count(world, merchant_id, id, rule)
			if n <= 0:
				continue
			var bid := quote(world, {"merchant_id": merchant_id, "id": id, "quantity": n})
			var result := sell(world, bid)
			if result.ok:
				result.events[0].payload.automatic = true
				events.append_array(result.events)
	return events


func snapshot(tick: int) -> Dictionary:
	var epoch := _round_at(tick)
	return {"epoch": epoch, "stock": _stock.duplicate(true) if epoch == _epoch else {}}


static func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and value >= low and value <= high and int(value) == value


func restore(raw: Variant, tick: int) -> bool:
	var epoch := _round_at(tick)
	if tick < 0 or not raw is Dictionary or raw.size() != 2 or not _integer(raw.get("epoch"), epoch, epoch):
		return false
	if not raw.get("stock") is Dictionary or raw.stock.size() > M.MERCHANTS.size():
		return false
	var decoded := {}
	for merchant_id in raw.stock:
		var row = raw.stock[merchant_id]
		if not merchant_id is String or merchant_id not in M.MERCHANTS or not row is Dictionary or row.is_empty():
			return false
		if row.size() > R.MATERIALS.size() + R.RECIPES.size() * R.GRADES.size():
			return false
		decoded[merchant_id] = {}
		for id in row:
			if not id is String:
				return false
			var terms := _terms(merchant_id, id)
			if terms.is_empty() or not _integer(row[id], 1, terms.band * M.DEMAND_PERCENT.size()):
				return false
			decoded[merchant_id][id] = int(row[id])
	_epoch = epoch
	_stock = decoded
	_purchased.clear()
	_fulfilled.clear()
	_rules.clear()
	_last_auto_tick = tick
	return true


## 许可跨轮、跨区共用，独立于每轮清空的供货和需求。仅记录获得时间，
## 不从已有转子、配方等库存反推，不从存档读取价格、等级或可售数量。
func license_snapshot() -> Dictionary:
	var row := {"version": 1, "purchased_tick": _license_tick}
	if _kelp_license_tick >= 0:
		row["kelp_tick"] = _kelp_license_tick
	return row


func restore_license(raw: Variant, tick: int, version: int) -> bool:
	if _license_loaded or has_harvester_license() or _kelp_license_tick >= 0 or tick < 0 or tick > LIMIT \
			or version < 3 or version > WorldState.SCHEMA_VERSION:
		return false
	if raw == null and version < 24:
		raw = {"version": 1, "purchased_tick": -1}
	if not raw is Dictionary or raw.size() != 2 + int(raw.has("kelp_tick")) \
			or not _integer(raw.get("version"), 1, 1) or not _integer(raw.get("purchased_tick"), -1, tick) \
			or (version < 24 and raw.purchased_tick != -1):
		return false
	# v33 未购买时沿用旧结构。显式写入的凭据必须是已发生的交易时间。
	if raw.has("kelp_tick") and (version < 33 or not _integer(raw.kelp_tick, 0, tick)):
		return false
	_kelp_license_tick = int(raw.get("kelp_tick", -1))
	_license_tick = int(raw.purchased_tick)
	_license_loaded = true
	return true


func trade_snapshot(tick: int) -> Dictionary:
	var epoch := _round_at(tick)
	return {"version": 1, "epoch": epoch, "purchased": _purchased.duplicate(true) if epoch == _epoch else {},
		"fulfilled": _fulfilled.duplicate() if epoch == _epoch else {}, "rules": _rules.duplicate(true)}


## 必须在基础商会账之后恢复。已交订单要能从本轮该商会的实际收购量中逐行核证。
func restore_trade(raw: Variant, tick: int, version: int) -> bool:
	if tick < 0 or tick > LIMIT or version < 3 or version > WorldState.SCHEMA_VERSION:
		return false
	var epoch := _round_at(tick)
	if _epoch != -1 and _epoch != epoch:
		return false
	if version < 17 and raw == null:
		raw = {"version": 1, "epoch": epoch, "purchased": {}, "fulfilled": {}, "rules": {}}
	if not raw is Dictionary or raw.size() != 5 or not _integer(raw.get("version"), 1, 1) \
			or not _integer(raw.get("epoch"), epoch, epoch):
		return false
	for field in ["purchased", "fulfilled", "rules"]:
		if not raw.get(field) is Dictionary or (version < 17 and not raw[field].is_empty()):
			return false
	if raw.rules.size() > R.MATERIALS.size() + R.RECIPES.size() * R.GRADES.size() \
			or raw.fulfilled.size() > M.MERCHANTS.size() or raw.purchased.size() > M.MERCHANTS.size():
		return false
	var rules := {}
	for id in raw.rules:
		var rule := _rule(id, raw.rules[id], true)
		if rule.is_empty():
			return false
		rules[id] = rule
	var purchased := {}
	for merchant_id in raw.purchased:
		var amounts = raw.purchased[merchant_id]
		if not merchant_id is String or not M.SUPPLIES.has(merchant_id) or not amounts is Dictionary \
				or amounts.is_empty() or amounts.size() > M.SUPPLIES[merchant_id].size():
			return false
		purchased[merchant_id] = {}
		for id in amounts:
			if not id is String or not M.SUPPLIES[merchant_id].has(id) \
					or not _integer(amounts[id], 1, M.SUPPLIES[merchant_id][id].packs):
				return false
			purchased[merchant_id][id] = int(amounts[id])
	for merchant_id in raw.fulfilled:
		if not merchant_id is String or not M.ORDERS.has(merchant_id) or not raw.fulfilled[merchant_id] is String \
				or raw.fulfilled[merchant_id] != _order_id(merchant_id, epoch):
			return false
		var basket := _basket(merchant_id, epoch)
		for id in basket:
			if _acquired(epoch, merchant_id, id) < basket[id]:
				return false
	_epoch = epoch
	_purchased = purchased
	_fulfilled = raw.fulfilled.duplicate()
	_rules = rules
	_last_auto_tick = tick
	return true
