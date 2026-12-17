extends RefCounted

## 只持有表单与一次性报价；价格、需求、可售库存和换班均取自模拟。
const R := preload("res://data/industry_rules.gd")
const M := preload("res://data/merchant_rules.gd")
const PAD := preload("res://assets/trade/merchant_landing_pad.png")
const SHIPS := [preload("res://assets/trade/salvage_freighter.png"),
	preload("res://assets/trade/greenhouse_courier.png")]
const PORTRAITS := [preload("res://assets/trade/salvage_union_portrait.png"),
	preload("res://assets/trade/growers_guild_portrait.png")]

var active := false
var pending := {}
var mode := "sale"
var _supply := 0
var _seller := 0
var _item := "metal"
var _quantity := 1


func open() -> void:
	active = true
	_mode("sale")
	_seller = 0
	_choose("metal")


func close() -> void:
	active = false
	pending = {}


func request() -> Dictionary:
	return {"merchant_id": M.MERCHANTS[_seller], "id": _item, "quantity": _quantity}


func expire_if_changed(view: Dictionary) -> bool:
	if pending.is_empty():
		return false
	var quote: Dictionary = view.get("merchant_quote", {})
	var merchants: Array = view.get("market", {}).get("merchants", [])
	if mode != "sale" and merchants.size() > _seller:
		var row: Dictionary = merchants[_seller]
		if mode == "buy" and pending.get("id") == M.KELP_HARVESTER.id:
			quote = row.get("kelp_blueprint", {}).get("quote", {})
		elif mode == "buy" and pending.get("id") == M.UNION_BEARING.id:
			quote = row.get("production_blueprint", {}).get("quote", {})
		elif mode == "buy":
			quote = row.supplies[_supply].quote if _supply < row.supplies.size() else {}
		else:
			quote = row.order.quote
	if pending == quote:
		return false
	pending = {}
	return true


func _choose(id: String) -> void:
	_item = id
	_quantity = 1


func _switch(index: int) -> void:
	_seller = index
	_supply = 0
	_quantity = 1


func _set_count(count: int) -> void:
	_quantity = count


func _review(quote: Dictionary) -> void:
	# 冻结刚才绘出的整份报价；下一次刷新若已失效，不静默换价。
	pending = quote.duplicate(true)


func _cancel() -> void:
	pending = {}


func _confirm(panel) -> void:
	if pending.is_empty():
		return
	var exact := pending
	pending = {}
	_quantity = 1
	panel._send("merchant_" + mode, exact)


func _title(panel, x: int, y: int, width: int, suffix := "", id := "") -> void:
	if id.is_empty():
		id = _item
	var index := R.MATERIALS.find(id)
	var label: String
	var tex: Texture2D
	if index >= 0:
		label = R.NAMES[index]
		tex = panel.MATERIALS[index]
	else:
		var product := id.get_slice("/", 0)
		var grade := int(id.get_slice("/", 1))
		label = R.GRADES[grade] + R.RECIPES[product].name
		tex = panel.PRODUCTS[product]
	panel._icon(tex, x, y - 13, 17)
	panel._text(x + 21, y, width - 21, label + suffix, panel.LIGHT, true)


func _unit(quote: Dictionary) -> String:
	if quote.first_price == quote.last_price:
		return "单价 %d" % quote.first_price
	return "单价 %d → %d" % [quote.first_price, quote.last_price]


func _channel(row: Dictionary) -> String:
	return "%s · %s" % [row.name, "停靠" if row.docked else "远程"]


func rejection(reason: StringName, kind := "") -> String:
	match reason:
		&"insufficient_coins": return "星际币不足，可先出售物品"
		&"insufficient_materials": return "可交库存不足，请备齐两项"
		&"demand_exhausted": return "本轮余下需求不足，换班后再看"
		&"order_fulfilled": return "本轮订单已交付"
		&"sold_out": return "本轮已售罄，换班后补货"
		&"output_full": return "材料库存已满" if kind == "merchant_buy" else "星际币余额已满"
		_: return "报价已变化，请重新核对"


func footer(panel, message: String, color: Color) -> void:
	panel._button(9, 156, 72, "回商城", close)
	if not pending.is_empty():
		panel._text(84, 171, 218, message, color, true, 10)
		return
	panel._button(85, 156, 45, "出售", _mode.bind("sale"), mode == "sale")
	panel._button(134, 156, 47, "采购", _mode.bind("buy"), mode == "buy")
	panel._button(185, 156, 46, "订单", _mode.bind("order"), mode == "order")
	panel._button(235, 156, 68, "自动出售", panel.auto_sale.open.bind(panel))


func _mode(next: String) -> void:
	mode = next
	_supply = 0


func _pick_supply(index: int) -> void:
	_supply = index


func _summary(panel, label: String, color: Color) -> void:
	if panel.notice.is_empty():
		panel._text(94, 142, 206, label, color, true)
	else:
		panel._text(94, 135, 206, label, color, true, 10)
		panel._text(94, 148, 206, panel.notice, panel.GOLD, true, 10)


func _order_lines(panel, lines: Array) -> void:
	for i in lines.size():
		var line: Dictionary = lines[i]
		var y := 73 + i * 21
		var left := 94 if line.id in R.MATERIALS else 122
		_title(panel, 94, y, left, " ×%d" % line.quantity, line.id)
		var enough: bool = line.available >= line.quantity and line.remaining >= line.quantity
		panel._text(95 + left, y, 207 - left, "有%d  还收%d" % [line.available, line.remaining],
			panel.DIM if enough else panel.ALERT, true, 10)


func _preview(panel, row: Dictionary) -> String:
	var title := "核对交易"
	var confirm := "确认出售"
	var tip := "换班或库存变化后需重新核对"
	if mode == "buy" and pending.id == M.KELP_HARVESTER.id:
		title = "核对图纸"
		confirm = "购买图纸"
		tip = "西岸复育后，用精密转子装机"
		panel._icon(panel.PLAN_ICON, 94, 59, 23)
		panel._text(120, 75, 179, "近海采藻机 · 永久图纸", panel.MINT, true, 11)
		panel._text(94, 94, 206, "授权后可在近海藻床安装", panel.LIGHT, true, 10)
		panel._text(94, 114, 206, "支付 %d 币 · 余 %d 币" % [pending.price, panel.data.coins - pending.price], panel.GOLD, true)
	elif mode == "buy" and pending.id == M.UNION_BEARING.id:
		title = "核对生产图纸"
		confirm = "购买图纸"
		tip = "只购配方，不送成品。删除不退款"
		panel._icon(panel.PLAN_ICON, 94, 59, 23)
		panel._text(120, 75, 179, "同盟轴承 V1 · 可研究", panel.MINT, true)
		panel._text(94, 94, 206, "金属 %d   塑料 %d   有机 %d" % pending.recipe.amounts, panel.LIGHT, true)
		panel._text(94, 114, 206, "支付 %d 币 · 余 %d 币" % [pending.price, pending.balance - pending.price], panel.GOLD, true)
	elif mode == "buy":
		title = "核对采购"
		confirm = "确认采购"
		tip = "整包立即入库，换班后需重新核对"
		_title(panel, 108, 72, 182, "  × %d" % pending.quantity, pending.id)
		panel._text(94, 92, 206, "货架 %d 包 · 购后余 %d 币" % [
			pending.remaining, panel.data.coins - pending.price], panel.DIM, true, 10)
		panel._text(94, 113, 206, "合计  -%d 星际币" % pending.price, panel.GOLD, true, 13)
	elif mode == "order":
		title = "核对订单"
		confirm = "确认交付"
		tip = "整单自愿交付，换班过期不罚款"
		_order_lines(panel, pending.lines)
		panel._text(94, 114, 206, "共 +%d 币  ·  含奖励 %d" % [pending.price, pending.bonus], panel.GOLD, true)
	else:
		_title(panel, 108, 72, 182, "  × %d" % pending.quantity)
		panel._text(94, 92, 206, _unit(pending) + " 星际币", panel.DIM, true)
		panel._text(94, 113, 206, "合计  +%d 星际币" % pending.price, panel.GOLD, true, 13)
	panel._text(12, 49, 288, "%s    %s" % [title, _channel(row)], panel.MINT, true, 12)
	panel._button(94, 124, 101, confirm, _confirm.bind(panel), true)
	panel._button(202, 124, 98, "取消", _cancel)
	return tip


func _buy(panel, supplies: Array) -> void:
	var bag: Dictionary = supplies[_supply]
	var many := supplies.size() > 1
	var previous := posmod(_supply - 1, supplies.size())
	var next := (_supply + 1) % supplies.size()
	panel._button(94, 60, 25, "<", _pick_supply.bind(previous), false, many)
	_title(panel, 124, 75, 144, " ×%d" % bag.quantity, bag.id)
	panel._button(273, 60, 27, ">", _pick_supply.bind(next), false, many)
	panel._text(94, 97, 206, "余 %d 包  ·  可用 %d 件" % [
		bag.remaining, panel.data.materials.get(bag.id, 0)], panel.DIM, true, 10)
	panel._text(94, 116, 124, "每包 %d 币" % bag.price, panel.GOLD, true)
	var ready: bool = not bag.quote.is_empty()
	panel._button(223, 101, 77, "核对采购", _review.bind(bag.quote), true, ready)
	var timer := ceili(float(panel.data.market.remaining_ticks) / Simulation.STEPS_PER_SECOND)
	_summary(panel, "整包入库，%d 秒后换班" % timer if ready else rejection(bag.reason, "merchant_buy"),
		panel.DIM if ready else panel.ALERT)


func _order(panel, order: Dictionary) -> void:
	_order_lines(panel, order.lines)
	var ready: bool = not order.quote.is_empty()
	var total := "共 +%d 币 · 含奖励 %d" % [order.price, order.bonus]
	if order.fulfilled:
		total = "本轮已交付"
	elif order.price <= 0:
		total = "暂无报价"
	panel._text(94, 116, 125, total, panel.GOLD, true, 10)
	panel._button(223, 101, 77, "核对订单", _review.bind(order.quote), true, ready)
	var help := "可选订单，过期无罚款" if ready else rejection(order.reason)
	if order.fulfilled:
		help = "换班后有新单，也可换家商会"
	_summary(panel, help, panel.DIM if ready or order.fulfilled else panel.ALERT)


func _open_bearing(panel, plan: Dictionary) -> void:
	if not plan.quote.is_empty():
		_review(plan.quote)
		return
	match plan.reason:
		&"not_discovered": panel.notice = "请先用金属2、塑料1试制轴承"
		&"library_full": panel.notice = "图纸库已满，无法新增"
		&"already_owned": panel.notice = "库中已有相同配比，可直接选用"
		_: panel.notice = rejection(plan.reason, "merchant_buy")


func _open_sea(panel, plan: Dictionary) -> void:
	if not plan.owned:
		if plan.quote.is_empty():
			panel.notice = "采藻图纸还差 %d 币" % (plan.price - panel.data.coins)
		else:
			_review(plan.quote)
		return
	if not panel.ecology._can_visit(panel.data):
		panel.notice = "请回首区，安装浮航后前往西岸"
		return
	close()
	panel.ecology.open(panel.data)
	panel.ecology._zone(true)
	panel.ecology._service("kelp")
	panel.ecology.kelp._open_farm()


func paint(panel) -> String:
	var market: Dictionary = panel.data.market
	var row: Dictionary = market.merchants[_seller]
	var bearing: Dictionary = row.get("production_blueprint", {})
	var buying: bool = mode == "buy" and pending.is_empty()
	var plans: bool = buying and (not bearing.is_empty() or not row.get("kelp_blueprint", {}).is_empty())
	if plans:
		panel._icon(panel.PLAN_ICON, 34, 59, 35)
	elif row.docked and pending.is_empty():
		panel.draw_texture_rect(PAD, Rect2(10, 83, 80, 43), false)
		panel.draw_texture(SHIPS[_seller], Vector2(9, 60))
	else:
		panel.draw_texture(PORTRAITS[_seller], Vector2(22, 60))
	var seconds := ceili(float(market.remaining_ticks) / Simulation.STEPS_PER_SECOND)
	if buying and not bearing.is_empty():
		var label := "已有同配图" if bearing.reason == &"already_owned" else "轴承图 %d币" % bearing.price
		panel._text(8, 115, 82, "生产图纸", panel.DIM, true, 10)
		panel._button(10, 126, 80, label, _open_bearing.bind(panel, bearing), not bearing.quote.is_empty())
	elif buying and not row.get("blueprint", {}).is_empty():
		if plans:
			var label := "采藻机 >" if row.kelp_blueprint.owned else "采藻 %d币" % row.kelp_blueprint.price
			panel._button(10, 99, 80, label, _open_sea.bind(panel, row.kelp_blueprint), true)
		panel._button(10, 126, 80, "采纤机 >", panel.harvester.open.bind(panel), true)
	else:
		panel._text(8, 142, 82, "换班 %d 秒" % seconds, panel.DIM, true, 10)
	if not pending.is_empty():
		return _preview(panel, row)

	for i in market.merchants.size():
		panel._button(10 + 147 * i, 34, 144, _channel(market.merchants[i]), _switch.bind(i), i == _seller)
	if mode == "buy":
		_buy(panel, row.supplies)
	elif mode == "order":
		_order(panel, row.order)
	else:
		_sale(panel, row)
	return ""


func _sale(panel, row: Dictionary) -> void:
	# 原料可随时比较；成品按在库品质逐项选。售空后保留所选货号，不自动跳到别的货。
	var keys := []
	var offer: Dictionary
	for entry in row.offers:
		if entry.id == _item:
			offer = entry
		if entry.id == _item or entry.id in R.MATERIALS or panel.data.products.has(entry.id):
			keys.append(entry.id)
	var index := keys.find(_item)
	panel._button(94, 60, 25, "<", _choose.bind(keys[index - 1]))
	_title(panel, 124, 75, 144)
	panel._button(273, 60, 27, ">", _choose.bind(keys[(index + 1) % keys.size()]))
	panel._text(94, 97, 206, "可售 %d  ·  还收 %d  ·  首件 %d" % [
		offer.available, offer.remaining, offer.unit_price], panel.DIM, true, 10)

	var limit := mini(offer.available, offer.remaining)
	var quote: Dictionary = panel.data.merchant_quote
	panel._button(95, 101, 23, "-", _set_count.bind(_quantity - 1), false, _quantity > 1)
	panel._text(120, 116, 28, str(_quantity), panel.LIGHT, true)
	panel._button(149, 101, 23, "+", _set_count.bind(_quantity + 1), false, _quantity < limit)
	panel._button(176, 101, 43, "最多", _set_count.bind(limit), false, limit > 0 and limit != _quantity)
	panel._button(223, 101, 77, "核对报价", _review.bind(quote), true, not quote.is_empty())
	if not quote.is_empty():
		_summary(panel, "%s  ·  共 %d 币" % [_unit(quote), quote.price], panel.GOLD)
	else:
		var reason := "数量过多，请减少或点最多"
		if offer.remaining == 0:
			reason = "本轮收满，试试另一家商会"
		elif offer.available == 0:
			reason = "暂无可售库存"
		_summary(panel, reason, panel.ALERT)
