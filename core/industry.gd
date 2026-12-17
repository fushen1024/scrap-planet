extends RefCounted

const Rules := preload("res://data/industry_rules.gd")
const Recycling := preload("res://core/recycling.gd")
const Catalog := preload("res://core/industrial_catalog.gd")
const Equivalence := preload("res://core/material_equivalence.gd")
const LIMIT := 2147483647
const FIBER_SELL := Rules.FIBER_SELL
const KIT_RECLAIM_OUTPUT := "precision_rotor/0"

const Production := preload("res://core/production.gd")
var production := Production.new()
var coins := 0
var _fiber_receipt := 0
var _salvage_owner := 0
var _salvage_count := 0
# 本次正式模拟所有者，不进入快照。跨区时工业账不变，活动 world 随模拟更新。
var _mall_owner: WeakRef
var bench_level := 1
# 生效期只属于当前会话，切区、读档和改装都会失效；不增加存档字段。
var _bench_owner := 0
var _bench_revision := 0
var _bench_player_action := false
var products := {}
var discovered := {}
var rng := 1
var _catalog_ok := Catalog.valid(Rules.RECIPES)


func snapshot() -> Dictionary:
	return {"coins": coins, "products": products.duplicate(), "discovered": discovered.duplicate(),
		"rng": rng, "bench_level": bench_level}


static func _int(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and value >= low and value <= high and value == int(value)


func restore(data: Variant, version := 18) -> bool:
	if not data is Dictionary or not _int(data.get("coins"), 0, LIMIT) or not _int(data.get("rng"), 1, LIMIT - 1):
		return false
	if not data.get("products") is Dictionary or not data.get("discovered") is Dictionary:
		return false
	for id in data.discovered:
		if not Rules.RECIPES.has(id) or not data.discovered[id] is bool or not data.discovered[id]:
			return false
	var level = data.get("bench_level", 1)
	if (version >= 18 and not data.has("bench_level")) or not _int(level, 1, 2):
		return false
	if level == 2 and (version < 18 or not data.discovered.has("factory_kit")):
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
	bench_level = int(level)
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
	var inputs := Equivalence.resolve(payload.get("amounts"), payload.get("substitutions", {}))
	if inputs.is_empty() or payload.has("mapping") or payload.has("effective"):
		return _error(&"invalid_payload")
	var amounts: Array = inputs.effective
	var target = payload.get("target", "")
	var line = payload.get("line", "")
	if line not in ["", "industrial"] or not _catalog_ok:
		return _error(&"invalid_payload")
	var industrial: bool = line == "industrial"
	var parts := Catalog.analyze(payload.get("parts", {}))
	if parts.is_empty() or (not industrial and not parts.parts.is_empty()):
		return _error(&"invalid_payload")
	if not target is String:
		return _error(&"invalid_payload")
	if target != "" and not discovered.has(target):
		return _error(&"not_discovered")
	var cost: Dictionary = inputs.cost
	var total := 0
	for amount in amounts:
		total += int(amount)
	if total == 0:
		return _error(&"no_recipe")
	if not world.can_afford(cost):
		return _error(&"insufficient_materials")
	for key in parts.parts:
		if int(products.get(key, 0)) - production.reserved(key) < parts.parts[key]:
			return _error(&"insufficient_parts")
	var best := ""
	var distance := 0
	var denominator := 1
	var ids := Rules.RECIPES.keys()
	ids.sort()
	for id in ids:
		if target != "" and target != id:
			continue
		var candidate: Dictionary = Rules.RECIPES[id]
		if candidate.has("parts") != industrial or candidate.get("parts", {}) != parts.totals:
			continue
		var minimum: Array = candidate.min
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
	# 使用零件会释放仓位，只有净增的在制批次需额外预留一个位置。
	if parts.parts.is_empty() and Recycling.total(products) + production.reserved_slots() >= Rules.PRODUCT_LIMIT:
		return _error(&"products_full")
	var recipe: Dictionary = Rules.RECIPES[best]
	var score := 0.0
	for i in amounts.size():
		score += float(recipe.weights[i]) * (1.0 - exp(-float(amounts[i] - recipe.min[i]) / 3.0))
	score += (1.0 - score) * float(parts.bonus)
	var chances := []
	for i in Rules.GRADES.size():
		chances.append(lerpf(Rules.BASIC[i], Rules.BOOSTED[i], clampf(score, 0.0, 1.0)))
	var result := {"ok": true, "product": best, "cost": cost, "chances": chances}
	if not inputs.substitutions.is_empty():
		result.effective = inputs.effective
		result.substitutions = inputs.substitutions
		result.mapping = inputs.mapping
	if industrial:
		result.parts = parts.parts
	return result


func manufacture(world, payload: Dictionary, receipt: Variant = false) -> Dictionary:
	if world.industry != self:
		return _error(&"invalid_payload")
	var automatic := not is_same(receipt, false)
	var batch := production._take_completion(world, payload, receipt) if automatic else {}
	if automatic and batch.is_empty():
		return _error(&"invalid_payload")
	var plan := preview(world, payload)
	if not plan.ok:
		return plan
	if automatic and (batch.cost != plan.cost or batch.get("parts") != plan.get("parts")):
		return _error(&"invalid_payload")
	# 一次同步提交，只有成功生产才推进独立的 Park–Miller 随机序列。
	if not world.spend_materials(plan.cost):
		return _error(&"insufficient_materials")
	for part in plan.get("parts", {}):
		products[part] -= plan.parts[part]
		if products[part] == 0:
			products.erase(part)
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
		production._manual_success()
		production.last = {"product": plan.product, "amounts": payload.amounts.duplicate(), "model": 1}
		if plan.has("parts"):
			production.last.model = 2
			production.last.parts = plan.parts.duplicate()
		if plan.has("substitutions"):
			production.last.model = 3
			production.last.substitutions = plan.substitutions.duplicate()
			production.last.mapping = plan.mapping.duplicate()
	return _success(world, &"manufactured", plan)


## 再生加工只转换实际库存，不从种群估算产出。每次最多处理 MAX_INPUT 份。
func refine_fiber(world, batches: Variant) -> Dictionary:
	if not batches is int or batches < 1 or batches > Rules.MAX_INPUT:
		return _error(&"invalid_payload")
	var fiber: int = batches * Rules.REFINING_BATCH.plant_fiber
	var resin: int = batches * Rules.REFINING_BATCH.bio_resin
	if fiber > Rules.MAX_INPUT or resin > Rules.MAX_INPUT:
		return _error(&"invalid_payload")
	if world.material_count("bio_resin") > LIMIT - resin:
		return _error(&"output_full")
	if not world.spend_materials({"plant_fiber": fiber}):
		return _error(&"insufficient_materials")
	world.add_materials({"bio_resin": resin})
	return _success(world, &"fiber_refined", {"cost": {"plant_fiber": fiber}, "materials": {"bio_resin": resin}})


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


## 06.2 只从已采收入库的原纤维逐件回购；不加入三原料或商会清单，不接自动销售。
## 单据绑定当前存档实例和可售数。成交序号不入档；读档换实例自动使旧确认失效。
func fiber_offer(world) -> Dictionary:
	var available: int = maxi(0, world.material_count("plant_fiber") - production.reserved("plant_fiber"))
	var result := {"price": FIBER_SELL, "available": available, "reason": &"ok", "quote": {}}
	if world.industry != self or available == 0 or world.materials.is_read_only():
		result.reason = &"insufficient_materials"
	elif coins > LIMIT - FIBER_SELL:
		result.reason = &"output_full"
	else:
		var quote := {"world_seed": world.world_seed, "level_id": world.level_id, "available": available,
			"action": "sell", "id": "plant_fiber", "quantity": 1, "price": FIBER_SELL}
		var scope := "%d:%d:%d:" % [world.get_instance_id(), get_instance_id(), _fiber_receipt]
		quote["quote_id"] = (scope + JSON.stringify(quote)).sha256_text()
		result.quote = quote
	return result


func _sell_fiber(world, payload: Dictionary) -> Dictionary:
	var current: Dictionary = fiber_offer(world).quote
	if current.is_empty():
		return _error(&"quote_changed")
	if current.size() != payload.size():
		return _error(&"invalid_payload")
	for key in payload:
		if not key is String or not current.has(key) or typeof(payload[key]) != typeof(current[key]):
			return _error(&"invalid_payload")
		if payload[key] != current[key]:
			return _error(&"quote_changed")
	if not world.spend_materials({"plant_fiber": 1}):
		return _error(&"insufficient_materials")
	if world.material_count("plant_fiber") == 0:
		world.materials.erase("plant_fiber")
	coins += FIBER_SELL
	_fiber_receipt += 1
	return _success(world, &"traded", {"action": "sell", "id": "plant_fiber", "quantity": 1, "price": FIBER_SELL})


## G05：成品按“产品/品质”堆叠。只拆自由库存，不把图纸、已安装设备或未来产物视作实物。
## 以下两个凭证仅属于本次模拟；读档即换实例，不写入存档。
func bind_salvage(world: WorldState) -> void:
	if world != null and world.industry == self:
		_salvage_owner = world.get_instance_id()


func has_salvaged() -> bool:
	return _salvage_count > 0


## 产线开工后以 job 的锁定件为准；等待开工或已换排程时，另保护将开批的同品质件。
func _salvage_held(sku: String) -> int:
	var held := production.reserved(sku)
	if not production.running:
		return held
	var ref := production.plan_ref(production.selected)
	if ref.is_empty() or (production.job.get("id") == ref.id and production.job.get("rev") == ref.rev):
		return held
	return held + int(production.version(ref).get("parts", {}).get(sku, 0))


func salvage_quote(world: WorldState, sku: Variant) -> Dictionary:
	if world == null or world.industry != self or world.get_instance_id() != _salvage_owner \
			or not sku is String or not is_same(discovered.get("precision_rotor"), true) \
			or products.is_read_only() or world.materials.is_read_only():
		return {}
	var count = products.get(sku, 0)
	var metal = world.materials.get("metal", 0)
	if not count is int or count < 1 or count > Rules.PRODUCT_LIMIT or not metal is int \
			or metal < 0 or metal > LIMIT - Rules.ROTOR_RECOVERY_METAL:
		return {}
	for grade in Rules.GRADES.size():
		if sku != "precision_rotor/%d" % grade:
			continue
		var held := _salvage_held(sku)
		if held < 0 or count <= held:
			return {}
		var q := {"world_seed": world.world_seed, "level_id": world.level_id, "id": sku,
			"available": count - held, "quantity": 1, "metal": Rules.ROTOR_RECOVERY_METAL, "before": metal,
			"price": Rules.product_price("precision_rotor", grade)}
		# 新成品只能由制造产生；制造必推进 rng。即使卖掉后补成同档同量，旧票也不能复用。
		var scope := "%d:%d:%d:%d:%d:" % [_salvage_owner, get_instance_id(), _salvage_count, rng, held]
		q["quote_id"] = (scope + JSON.stringify(q, "", true, true)).sha256_text()
		return q
	return {}


func salvage_rotor(world: WorldState, payload: Dictionary) -> Dictionary:
	var q := salvage_quote(world, payload.get("id"))
	if q.is_empty() or q.size() != payload.size():
		return _error(&"quote_changed")
	for key in payload:
		if not key is String or not q.has(key) or not is_same(payload[key], q[key]):
			return _error(&"quote_changed")
	products[q.id] -= 1
	if products[q.id] == 0:
		products.erase(q.id)
	# 非废品回收，不走收益道具、回收场或商会，也不动生产手样。
	var gains := {"metal": q.metal}
	world.add_materials(gains)
	_salvage_count += 1
	return _success(world, &"rotor_salvaged", {"id": q.id, "quantity": 1, "materials": gains})


## 只接受由发现记录和有限的成品货号构成的实际库存。拒绝异常值而不是宽容转换。
func _kit_stock_total() -> int:
	if products.is_read_only() or products.size() > Rules.PRODUCT_LIMIT:
		return -1
	var total := 0
	for key in products:
		if not key is String:
			return -1
		var product: String = key.get_slice("/", 0)
		var suffix: String = key.get_slice("/", 1)
		if not Rules.RECIPES.has(product) or not is_same(discovered.get(product), true) \
				or not suffix.is_valid_int():
			return -1
		var grade := int(suffix)
		var count = products[key]
		if grade < 0 or grade >= Rules.GRADES.size() or key != "%s/%d" % [product, grade] \
				or not count is int or count < 1 or count > Rules.PRODUCT_LIMIT - total:
			return -1
		total += count
	return total


func kit_reclaim_quote(world: WorldState, sku: Variant) -> Dictionary:
	# 与商城购图共用同一手工会话凭据；选档副本和远区工人均不持有它。
	var sim := _mall_session(world)
	if sim == null or not sku is String or not products.has(sku) \
			or not is_same(discovered.get("factory_kit"), true) or not is_same(discovered.get("precision_rotor"), true):
		return {}
	var grade := int(sku.get_slice("/", 1))
	if grade < 0 or grade >= Rules.GRADES.size() or sku != "factory_kit/%d" % grade:
		return {}
	var total := _kit_stock_total()
	if total < 1 or total + production.reserved_slots() > Rules.PRODUCT_LIMIT:
		return {}
	# 与转子一样，当前工单与已选择的下一张图各自保护实物，不接触预留件。
	var held := _salvage_held(sku)
	var count: int = products[sku]
	if held < 0 or count <= held:
		return {}
	var quote := {"world_seed": world.world_seed, "level_id": world.level_id, "id": sku, "available": count - held,
		"quantity": 1, "output_id": KIT_RECLAIM_OUTPUT, "output_quantity": 1, "price": Rules.product_price("factory_kit", grade)}
	# 制造随机状态区分同档同量的新件，不依赖普通时钟。两种拆解共享序号，防止无制造的等量补货。
	var scope := "%d:%d:%d:%d:%d:%d:%d:%d:" % [sim.get_instance_id(), world.get_instance_id(), get_instance_id(),
		_salvage_count, rng, held, total, products.get(KIT_RECLAIM_OUTPUT, 0)]
	quote["quote_id"] = (scope + JSON.stringify(quote, "", true, true)).sha256_text()
	return quote


func reclaim_kit(world: WorldState, payload: Dictionary) -> Dictionary:
	if _mall_session(world) == null:
		return _error(&"invalid_command")
	var quote := kit_reclaim_quote(world, payload.get("id"))
	if quote.is_empty() or not _same_manual_quote(quote, payload):
		return _error(&"quote_changed")
	# 校验后的两个货号不同，先扣套件后入普通零件；满仓等量仍可成交。
	products[quote.id] -= 1
	if products[quote.id] == 0:
		products.erase(quote.id)
	products[KIT_RECLAIM_OUTPUT] = int(products.get(KIT_RECLAIM_OUTPUT, 0)) + 1
	_salvage_count += 1
	var result := _success(world, &"kit_reclaimed", {"id": quote.id, "quantity": 1,
		"products": {KIT_RECLAIM_OUTPUT: 1}})
	result.code = &"ok"
	return result


## 正式新建或解档才绑定；远区派工和邻区预览只装配世界，不能取得商城权限。
func bind_mall(world: WorldState, sim: Simulation) -> void:
	if world != null and world.industry == self and sim != null and sim.state == world \
			and (_mall_owner == null or _mall_owner.get_ref() == sim):
		_mall_owner = weakref(sim)


func _mall_session(world: WorldState) -> Simulation:
	if world == null or world.industry != self or _mall_owner == null:
		return null
	var sim := _mall_owner.get_ref() as Simulation
	return sim if sim != null and sim.state == world and sim._mall_manual() else null


func mall_blueprint_offer(world: WorldState) -> Dictionary:
	var sim := _mall_session(world)
	if sim == null:
		return {}
	var item := Rules.MALL_BEARING
	var plan_id := "plan_%d" % (production.serial + 1)
	var reason := &"ok"
	if not is_same(discovered.get(item.recipe.product), true):
		reason = &"not_discovered"
	elif production.has_paid_sku(item.id) or production.has_formula(item.recipe):
		reason = &"already_owned"
	elif not production.has_room() or production.plans.has(plan_id):
		reason = &"library_full"
	elif coins < item.price:
		reason = &"insufficient_coins"
	var quote := {}
	if reason == &"ok":
		quote = {"action": "buy", "id": item.id, "quantity": 1, "price": item.price,
			"plan_id": plan_id, "recipe": item.recipe.duplicate(true), "balance": coins,
			"library_size": production.plans.size(), "world_seed": world.world_seed, "level_id": world.level_id}
		# 普通推进与商会换班不改变商城票；回滚、重开或换区会换掉世界实例。
		var scope := "%d:%d:%d:" % [sim.get_instance_id(), world.get_instance_id(), get_instance_id()]
		quote["quote_id"] = (scope + JSON.stringify(quote, "", true, true)).sha256_text()
	return {"id": item.id, "name": item.name, "price": item.price, "recipe": item.recipe.duplicate(true),
		"reason": reason, "quote": quote}


## 按出票结构递归比对，拒绝用浮点、布尔或 StringName 冒充整数和字符串。
static func _same_manual_quote(expected: Variant, given: Variant) -> bool:
	if typeof(expected) != typeof(given):
		return false
	if expected is Dictionary:
		if expected.size() != given.size():
			return false
		for key in given:
			if not key is String or not expected.has(key) or not _same_manual_quote(expected[key], given[key]):
				return false
		return true
	if expected is Array:
		if expected.size() != given.size():
			return false
		for i in expected.size():
			if not _same_manual_quote(expected[i], given[i]):
				return false
		return true
	return expected == given


func buy_mall_blueprint(world: WorldState, payload: Dictionary) -> Dictionary:
	var offer := mall_blueprint_offer(world)
	if offer.is_empty():
		return _error(&"invalid_command")
	if offer.quote.is_empty() or not _same_manual_quote(offer.quote, payload):
		return _error(&"quote_changed")
	var item := Rules.MALL_BEARING
	var plan_id: String = offer.quote.plan_id
	# 写的全是固定商品数据：不信任确认单的配方、金额或来源。校验后没有可失败的操作。
	production.serial += 1
	production.plans[plan_id] = {"name": item.name, "versions": [item.recipe.duplicate(true)],
		"source": {"sku": item.id, "tick": world.tick}}
	coins -= item.price
	production._manual_success()
	var result := _success(world, &"traded", {"action": "buy", "id": item.id,
		"quantity": 1, "price": item.price, "plan_id": plan_id})
	result.code = &"ok"
	return result


func trade(world, payload: Dictionary) -> Dictionary:
	if payload.get("id") == "plant_fiber" or payload.has("quote_id"):
		return _sell_fiber(world, payload)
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
		price = count * (Rules.SELL[i] if i >= 0 else Rules.product_price(id.get_slice("/", 0), int(id.get_slice("/", 1))))
		if coins > LIMIT - price:
			return _error(&"output_full")
		stock[id] -= count
		if stock[id] == 0:
			stock.erase(id)
		coins += price
	return _success(world, &"traded", {"action": action, "id": id, "quantity": count, "price": price})


## G05 / 05.1：首区已有处理场的附属制造台，沿用原占位，搬迁时跟随处理场。
## 改装作用于共用的自动产线；不会给其他区域复制一座新建筑。
func bench_here(world) -> bool:
	if world.level_id != 1 or world.map_id != "level_1" or world.facilities.size() != 1:
		return false
	var base: Dictionary = world.facilities.get("facility_starter", {})
	return base.get("id") == "facility_starter" and base.get("pos") is Vector2 and base.pos.is_finite()


func bind_bench(world) -> void:
	if world.industry == self:
		_bench_owner = world.get_instance_id()
		invalidate_bench()


func invalidate_bench() -> void:
	_bench_revision += 1


## 只记录实际完成的手动升降。查询、激活与自动生产不会置位；拆后再升也不清除。
func has_bench_player_action() -> bool:
	return _bench_player_action


func _bench_seal(world, quote: Dictionary) -> String:
	var scope := "%d:%d:%d:" % [world.get_instance_id(), get_instance_id(), _bench_revision]
	return (scope + JSON.stringify(quote)).sha256_text()


func workbench_quote(world, payload: Dictionary) -> Dictionary:
	if world.industry != self or bench_level != 1 or not bench_here(world) or not discovered.has("factory_kit"):
		return {}
	var kit = payload.get("kit")
	if not kit is String or not products.has(kit):
		return {}
	for grade in Rules.GRADES.size():
		if kit != "factory_kit/%d" % grade:
			continue
		var available := int(products[kit]) - production.reserved(kit)
		if available < 1:
			return {}
		var quote := {"world_seed": world.world_seed, "level_id": world.level_id,
			"site": world.facilities.facility_starter.pos, "kit": kit, "available": available,
			"from_level": 1, "to_level": 2}
		# 读档或切换区域会替换世界实例，旧确认不能跨实例，即使同种子同库存。
		quote["quote_id"] = _bench_seal(world, quote)
		return quote
	return {}


func upgrade_workbench(world, payload: Dictionary) -> Dictionary:
	var current := workbench_quote(world, payload)
	if current.is_empty():
		return _error(&"quote_changed")
	if current.size() != payload.size():
		return _error(&"invalid_payload")
	for key in payload:
		if not key is String or not current.has(key) or typeof(payload[key]) != typeof(current[key]):
			return _error(&"invalid_payload")
		if payload[key] != current[key]:
			return _error(&"quote_changed")
	# 校验全部完成才消费指定单件，不替换同类品质，不另扣币或原料。
	products[current.kit] -= 1
	if products[current.kit] == 0:
		products.erase(current.kit)
	bench_level = 2
	_bench_player_action = true
	invalidate_bench()
	if not production.job.is_empty():
		production.job["pre_upgrade"] = true
	return _success(world, &"workbench_upgraded", {"level_id": current.level_id, "site": current.site,
		"kit": current.kit, "from_level": current.from_level, "to_level": bench_level,
		"bench_ticks": Production.duration(bench_level, production.job),
		"next_bench_ticks": Production.duration(bench_level)})


## 只移除实际二级改装。停机不会取消最后一批，预留原料、零件和仓位均随工单释放。
## 已治理的站须保留实际治理对象，不拆成孤立的滤芯存档。
func bench_retire_quote(world) -> Dictionary:
	if world == null or world.industry != self or world.get_instance_id() != _bench_owner \
			or not bench_here(world) or bench_level != 2 or not discovered.has("factory_kit") \
			or production.running or not production.job.is_empty() or world.remediation.installed_for(1):
		return {}
	var load_after: int = world.remediation.load_for(world, 1) - 1
	if load_after < 0:
		return {}
	var quote := {"world_seed": world.world_seed, "level_id": 1, "site": world.facilities.facility_starter.pos,
		"from_level": 2, "to_level": 1, "remaining_load": load_after}
	quote["quote_id"] = _bench_seal(world, quote)
	return quote


func retire_workbench(world, payload: Dictionary) -> Dictionary:
	var current := bench_retire_quote(world)
	if current.is_empty():
		return _error(&"quote_changed")
	if current.size() != payload.size():
		return _error(&"invalid_payload")
	for key in payload:
		if not key is String or not current.has(key) or typeof(payload[key]) != typeof(current[key]):
			return _error(&"invalid_payload")
		if payload[key] != current[key]:
			return _error(&"quote_changed")
	bench_level = 1
	_bench_player_action = true
	invalidate_bench()
	return _success(world, &"workbench_retired", {"level_id": 1, "site": current.site, "from_level": 2,
		"to_level": 1, "remaining_load": current.remaining_load, "next_bench_ticks": Production.duration(1)})


func view(world, payload: Dictionary) -> Dictionary:
	var data := snapshot()
	data.erase("rng")
	data.materials = world.materials.duplicate()
	for key in data.materials:
		data.materials[key] -= production.reserved(key)
	for key in data.products.keys():
		data.products[key] -= production.reserved(key)
		if data.products[key] == 0:
			data.products.erase(key)
	data.fiber_offer = fiber_offer(world)
	data.bench_here = bench_here(world)
	data.bench_ticks = Production.duration(bench_level, production.job)
	data.next_bench_ticks = Production.duration(bench_level)
	data.bench_quotes = {}
	if data.bench_here and bench_level == 1:
		for grade in Rules.GRADES.size():
			var key := "factory_kit/%d" % grade
			if data.products.has(key):
				var quote := workbench_quote(world, {"kit": key})
				if not quote.is_empty():
					data.bench_quotes[key] = quote
	data.product_prices = {}
	for key in data.products:
		data.product_prices[key] = Rules.product_price(key.get_slice("/", 0), int(key.get_slice("/", 1)))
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
