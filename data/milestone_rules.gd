extends RefCounted

## G11 / 10.2。面板顺序不是解锁顺序；没有科技点、计时奖励或消费达标条件。
## 前十二项只接 Simulation 已提交的事件。首通单独取已验证的 Planet 档案，不抄进第二份账。
const R := preload("res://data/industry_rules.gd")
const M := preload("res://data/merchant_rules.gd")
const H := preload("res://data/biome_habitat_rules.gd")
const C := preload("res://data/collection_rules.gd")
const ORDER := ["waste_collected", "cargo_unloaded", "batch_completed", "output_collected", "manufactured",
	"device_crafted", "manual_sale", "order", "auto_finished", "auto_sale", "species_introduced", "filter_installed"]
const ABILITIES := {
	"salvage": {"name": "拾荒", "description": "拥有主机器人和处理场"},
	"mechanics": {"name": "机械", "description": "造清扫机、装水域模块或升级主机"},
	"industry": {"name": "工业", "description": "发现任一制造配方"},
	"ecology": {"name": "生态", "description": "在一处栖地实际引入物种"},
	"rebirth": {"name": "重生", "description": "全星球生态首次真正达标"},
}
const RULES := {
	"waste_collected": {"category": "salvage", "name": "第一件收藏", "description": "用主机器人吸附一件废品"},
	"cargo_unloaded": {"category": "salvage", "name": "空出货舱", "description": "把废品交给处理场"},
	"batch_completed": {"category": "salvage", "name": "变废为材", "description": "让处理场完成一批回收"},
	"output_collected": {"category": "salvage", "name": "材料到手", "description": "亲自领取处理场的产物"},
	"manufactured": {"category": "industry", "name": "试制成功", "description": "在工坊亲手制造一件成品"},
	"device_crafted": {"category": "mechanics", "name": "清扫搭档", "description": "靠近处理场，造一台陆地清扫机"},
	"manual_sale": {"category": "industry", "name": "开张了", "description": "手动卖出一笔材料或成品"},
	"order": {"category": "industry", "name": "如约交货", "description": "交齐一份商会订单并收到货款"},
	"auto_finished": {"category": "industry", "name": "照图开工", "description": "让自动产线按图纸完成一件成品"},
	"auto_sale": {"category": "industry", "name": "自动进账", "description": "让售卖规则实际成交一次"},
	"species_introduced": {"category": "ecology", "name": "落地生根", "description": "完成一次种植或放归"},
	"filter_installed": {"category": "ecology", "name": "清洁生产", "description": "用净化滤芯完成一处工业治理"},
	"planet_restored": {"category": "rebirth", "name": "星球重生", "description": "让全星球的清理、栖地和工业同时达标"},
}


static func abilities(world, has_remote := false) -> Dictionary:
	var mechanical: bool = has_remote or not world.devices.is_empty() or world.water.equipment > 0
	for kind in C.UPGRADE_KINDS:
		mechanical = mechanical or world.upgrades.get(kind, 0) > 0
	return {"salvage": not world.robot.is_empty() and not world.facilities.is_empty(), "mechanics": mechanical,
		"industry": not world.industry.discovered.is_empty(), "ecology": world.ecology.plot_count() > 0,
		"rebirth": world.planet.completed_tick >= 0}


static func _positive(n: Variant) -> bool:
	return n is int and n > 0 and n <= 2147483647


static func _id(value: Variant) -> bool:
	return value is String and not value.is_empty()


static func _goods(value: Variant, filter_only := false) -> bool:
	if not value is String:
		return false
	if not filter_only and value in R.MATERIALS:
		return true
	var product: String = value.get_slice("/", 0)
	if not R.RECIPES.has(product) or (filter_only and product != "filter"):
		return false
	for grade in R.GRADES.size():
		if value == "%s/%d" % [product, grade]:
			return true
	return false


static func _stock(stock: Variant) -> bool:
	if not stock is Dictionary or stock.is_empty() or stock.size() > R.MATERIALS.size() + R.SUBSTITUTIONS.size():
		return false
	for id in stock:
		if (id not in R.MATERIALS and not R.SUBSTITUTIONS.has(id)) or not _positive(stock[id]):
			return false
	return true


## 订单报价同样有 action 和 coin_delta，但只在实际交货后才去掉 quote_id。
static func _order(data: Dictionary, tick: int) -> bool:
	var merchant = data.get("merchant_id")
	if merchant not in M.MERCHANTS or not data.get("epoch") is int or tick < 0 \
			or data.epoch != floori(float(tick) / M.VISIT_TICKS) or data.get("order_id") != "%s:%d" % [merchant, data.epoch] \
			or not _positive(data.get("coin_delta")) or data.coin_delta != data.price or data.get("bonus") != M.ORDER_BONUS \
			or not data.get("lines") is Array:
		return false
	var cycle: Array = M.ORDERS[merchant]
	var expected: Dictionary = cycle[data.epoch % cycle.size()]
	if data.lines.size() != expected.size():
		return false
	var seen := {}
	var total := M.ORDER_BONUS
	for line in data.lines:
		if not line is Dictionary or not expected.has(line.get("id")) or seen.has(line.id) \
				or not _positive(line.get("quantity")) or line.quantity != expected[line.id] or not _positive(line.get("price")):
			return false
		seen[line.id] = true
		total += int(line.price)
	return data.price == total


## 海藻不在常规货架。只识别园艺商会按当轮单价付讫的西水回执，不从库存或报价倒推。
static func _kelp_sale(data: Dictionary, tick: int) -> String:
	if tick < 0 or not is_same(data.get("action"), "sell") or not is_same(data.get("merchant_id"), M.KELP.merchant_id) \
			or not is_same(data.get("zone"), "west_water") or not is_same(data.get("level_id"), 1) \
			or not _positive(data.get("quantity")) or not is_same(data.get("coin_delta"), data.price):
		return ""
	@warning_ignore("integer_division")
	var epoch: int = tick / M.VISIT_TICKS
	var docked: bool = M.MERCHANTS[epoch % M.MERCHANTS.size()] == M.KELP.merchant_id
	var unit: int = M.KELP.docked if docked else M.KELP.remote
	if not is_same(data.get("docked"), docked) or data.price != unit * data.quantity:
		return ""
	if data.has("automatic"):
		# 自动批售只在结算窗口发生，不能把改过标志的手动单据当成自动成交。
		if data.size() == 10 and is_same(data.automatic, true) and tick > 0 and tick % M.AUTO_TICKS == 0:
			return "auto_sale"
		return ""
	if data.size() == 12 and data.quantity == 1 and _positive(data.get("available")) \
			and is_same(data.get("epoch"), epoch) and data.get("world_seed") is int \
			and data.world_seed >= 0 and data.world_seed <= ConfigLoader.MAX_WORLD_SEED:
		return "manual_sale"
	return ""


static func _trade(data: Dictionary, tick: int) -> String:
	if data.has("quote_id") or not _positive(data.get("price")):
		return ""
	if is_same(data.get("id"), M.KELP.id):
		return _kelp_sale(data, tick)
	if data.get("id") == "plant_fiber":
		# 只认常驻纤维售点的单件实收，不让报价、伪造自动成交或商会外来字段通过。
		if data.size() == 4 and is_same(data.get("action"), "sell") and is_same(data.get("quantity"), 1) \
				and is_same(data.price, R.FIBER_SELL):
			return "manual_sale"
		return ""
	if data.get("action") == "order":
		return "order" if _order(data, tick) else ""
	if data.get("action") != "sell" or not _goods(data.get("id")) or not _positive(data.get("quantity")):
		return ""
	if not data.has("automatic"):
		return "manual_sale"
	return "auto_sale" if is_same(data.automatic, true) and data.get("merchant_id") in M.MERCHANTS else ""


## 只做事件分类，发生时间、首条去重与地点归属由 Journal 验证。不从库存反推完成记录。
static func for_event(event: Dictionary) -> String:
	var kind = event.get("type")
	if not (kind is String or kind is StringName) or not event.get("payload") is Dictionary:
		return ""
	var data: Dictionary = event.payload
	var ok := false
	match kind:
		&"waste_collected":
			ok = _id(data.get("waste_id")) and _id(data.get("item_id")) and _positive(data.get("quantity"))
		&"cargo_unloaded":
			if not _id(data.get("facility_id")) or not data.get("moved") is Array or data.moved.is_empty():
				return ""
			for row in data.moved:
				if not row is Dictionary or not _id(row.get("item_id")) or not _positive(row.get("quantity")):
					return ""
			ok = true
		&"batch_completed", &"output_collected":
			ok = _id(data.get("facility_id")) and _stock(data.get("materials"))
		&"manufactured", &"auto_finished":
			ok = R.RECIPES.has(data.get("product")) and data.get("grade") is int and data.grade >= 0 \
				and data.grade < R.GRADES.size() and _stock(data.get("cost"))
			if kind == &"auto_finished":
				ok = ok and _id(data.get("id")) and _positive(data.get("rev"))
		&"device_crafted":
			ok = _id(data.get("device_id")) and C.RECIPES.has(data.get("recipe_id")) and _stock(data.get("cost"))
		&"traded":
			return _trade(data, event.tick if event.get("tick") is int else -1)
		&"species_introduced":
			ok = _positive(data.get("level_id")) and H.TYPES.has(data.get("species")) and _positive(data.get("quantity"))
		&"filter_installed":
			ok = _positive(data.get("level_id")) and _goods(data.get("filter"), true) and is_same(data.get("quantity"), 1) \
				and _positive(data.get("previous_load")) and is_same(data.get("industrial_load"), 0)
	return str(kind) if ok else ""
