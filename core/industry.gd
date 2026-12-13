extends RefCounted

const Rules := preload("res://data/industry_rules.gd")
const Recycling := preload("res://core/recycling.gd")
const LIMIT := 2147483647

const Production := preload("res://core/production.gd")
var production := Production.new()
var coins := 0
var products := {}
var discovered := {}
var rng := 1


func snapshot() -> Dictionary:
	return {"coins": coins, "products": products.duplicate(), "discovered": discovered.duplicate(), "rng": rng}


static func _int(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and value >= low and value <= high and value == int(value)


func restore(data: Variant) -> bool:
	if not data is Dictionary or not _int(data.get("coins"), 0, LIMIT) or not _int(data.get("rng"), 1, LIMIT - 1):
		return false
	if not data.get("products") is Dictionary or not data.get("discovered") is Dictionary:
		return false
	for id in data.discovered:
		if not Rules.RECIPES.has(id) or not data.discovered[id] is bool or not data.discovered[id]:
			return false
	var valid := {}
	for id in data.discovered:
		for grade in Rules.GRADES.size():
			valid[id + "/" + str(grade)] = true
	var stock := {}
	for key in data.products:
		if not valid.has(key) or not _int(data.products[key], 1, Rules.PRODUCT_LIMIT):
			return false
		stock[key] = int(data.products[key])
	if Recycling.total(stock) > Rules.PRODUCT_LIMIT:
		return false
	coins = int(data.coins)
	rng = int(data.rng)
	products = stock
	discovered = data.discovered.duplicate()
	return true


static func _error(code: StringName) -> Dictionary:
	return {"ok": false, "code": code, "data": {}, "events": []}


static func _success(world, event: StringName, data: Dictionary) -> Dictionary:
	return {"ok": true, "code": OK, "data": data,
		"events": [{"type": event, "tick": world.tick, "payload": data.duplicate(true)}]}


## 三种原料等权，归一化 L1 距离以交叉相乘比较，避免浮点等距误判。
func preview(world, payload: Dictionary) -> Dictionary:
	var amounts = payload.get("amounts")
	var target = payload.get("target", "")
	if not amounts is Array or amounts.size() != Rules.MATERIALS.size() or not target is String:
		return _error(&"invalid_payload")
	if target != "" and not discovered.has(target):
		return _error(&"not_discovered")
	var cost := {}
	var total := 0
	for i in amounts.size():
		if not amounts[i] is int or amounts[i] < 0 or amounts[i] > Rules.MAX_INPUT:
			return _error(&"invalid_payload")
		if amounts[i] > 0:
			cost[Rules.MATERIALS[i]] = amounts[i]
			total += amounts[i]
	if total == 0:
		return _error(&"no_recipe")
	if not world.can_afford(cost):
		return _error(&"insufficient_materials")
	var best := ""
	var distance := 0
	var denominator := 1
	var ids := Rules.RECIPES.keys()
	ids.sort()
	for id in ids:
		if target != "" and target != id:
			continue
		var minimum: Array = Rules.RECIPES[id].min
		var required := 0
		var valid := true
		for i in minimum.size():
			required += int(minimum[i])
			if amounts[i] < minimum[i]:
				valid = false
		if not valid:
			continue
		var diff := 0
		for i in minimum.size():
			diff += absi(amounts[i] * required - minimum[i] * total)
		if best.is_empty() or diff * denominator < distance * required:
			best = id
			distance = diff
			denominator = required
	if best.is_empty():
		return _error(&"no_recipe")
	if Recycling.total(products) + int(not production.job.is_empty()) >= Rules.PRODUCT_LIMIT:
		return _error(&"products_full")
	var recipe: Dictionary = Rules.RECIPES[best]
	var score := 0.0
	for i in amounts.size():
		score += float(recipe.weights[i]) * (1.0 - exp(-float(amounts[i] - recipe.min[i]) / 3.0))
	var chances := []
	for i in Rules.GRADES.size():
		chances.append(lerpf(Rules.BASIC[i], Rules.BOOSTED[i], clampf(score, 0.0, 1.0)))
	return {"ok": true, "product": best, "cost": cost, "chances": chances}


func manufacture(world, payload: Dictionary, automatic := false) -> Dictionary:
	var plan := preview(world, payload)
	if not plan.ok:
		return plan
	# 一次同步提交，只有成功生产才推进独立的 Park–Miller 随机序列。
	world.spend_materials(plan.cost)
	rng = (rng * 48271) % LIMIT
	var draw := float(rng) / LIMIT
	var grade := 0
	while grade < Rules.GRADES.size() - 1 and draw >= plan.chances[grade]:
		draw -= plan.chances[grade]
		grade += 1
	var key: String = plan.product + "/" + str(grade)
	products[key] = int(products.get(key, 0)) + 1
	discovered[plan.product] = true
	plan.grade = grade
	if not automatic:
		production.last = {"product": plan.product, "amounts": payload.amounts.duplicate(), "model": 1}
	return _success(world, &"manufactured", plan)


func collect(world, payload: Dictionary) -> Dictionary:
	var f: Dictionary = world.get_facility(str(payload.get("facility_id", "")))
	if f.is_empty():
		return _error(&"unknown_entity")
	if f.output.is_empty():
		return _error(&"empty_output")
	for key in f.output:
		if world.material_count(key) > LIMIT - int(f.output[key]):
			return _error(&"output_full")
	var gains: Dictionary = f.output.duplicate()
	world.add_materials(gains)
	f.output.clear()
	f.blocked = false
	return _success(world, &"output_collected", {"facility_id": f.id, "materials": gains})


func trade(world, payload: Dictionary) -> Dictionary:
	var action = payload.get("action")
	var id = payload.get("id")
	var count = payload.get("quantity", 1)
	if action not in ["buy", "sell"] or not id is String or not count is int or count < 1 or count > 999:
		return _error(&"invalid_payload")
	var i := Rules.MATERIALS.find(id)
	var price := 0
	if action == "buy":
		if i < 0:
			return _error(&"invalid_payload")
		price = Rules.BUY[i] * count
		if coins < price:
			return _error(&"insufficient_coins")
		if world.material_count(id) > LIMIT - count:
			return _error(&"output_full")
		world.add_materials({id: count})
		coins -= price
	else:
		if i < 0 and not products.has(id):
			return _error(&"unknown_entity")
		var stock: Dictionary = world.materials if i >= 0 else products
		if int(stock.get(id, 0)) - production.reserved(id) < count:
			return _error(&"insufficient_materials")
		price = count * (Rules.SELL[i] if i >= 0 else Rules.PRODUCT_PRICE[int(id.get_slice("/", 1))])
		if coins > LIMIT - price:
			return _error(&"output_full")
		stock[id] -= count
		if stock[id] == 0:
			stock.erase(id)
		coins += price
	return _success(world, &"traded", {"action": action, "id": id, "quantity": count, "price": price})


func view(world, payload: Dictionary) -> Dictionary:
	var data := snapshot()
	data.erase("rng")
	data.materials = world.materials.duplicate()
	for key in data.materials:
		data.materials[key] -= production.reserved(key)
	data.production = production.snapshot()
	data.production.status = production.status
	data.depots = world.logistics.depots.duplicate(true)
	data.upgrades = world.upgrades.duplicate()
	data.used = Recycling.total(products)
	var line: Dictionary = world.facilities.values()[0]
	data.facility = Recycling.view(world, line)
	data.cargo = world.cargo.duplicate()
	data.input = line.input.duplicate()
	data.job = line.job.get("items", {}).duplicate()
	data.preview = preview(world, payload)
	return data
