extends RefCounted

## 藻床只保留已查看的报价和未提交的转子选择。生长、位置、可采量和仓位均以当前模拟为准。
const BED := preload("res://assets/flora/coastal_kelp_loose.png")
const PACK := preload("res://assets/flora/coastal_kelp_pack.png")
const GOODS := preload("res://assets/materials/algae.png")
const RULES := preload("res://data/industry_rules.gd")
const MARKET := preload("res://data/merchant_rules.gd")
const PLAN := preload("res://assets/ui/automation_blueprint.png")
const ROTOR := preload("res://assets/materials/precision_rotor.png")
var farm_open := false
var sale_draft := {}
var order := {}
var buying := false
var grade := -1
var pending := {}
var expired := false


func clear() -> void:
	farm_open = false
	sale_draft = {}
	order = {}
	grade = -1
	pending = {}
	expired = false


func expire_if_changed(view: Dictionary) -> bool:
	if farm_open:
		var farm: Dictionary = view.ecology.west_water.get("kelp", {}).get("farm", {})
		if farm.is_empty():
			clear()
			return true
		var quote: Dictionary = farm.blueprint.quote if buying else farm.quotes.get(_key(grade), {})
		var changed := not order.is_empty() and order != quote
		if changed:
			_cancel()
		if not farm.quotes.has(_key(grade)):
			grade = -1
			for i in RULES.GRADES.size():
				if farm.quotes.has(_key(i)):
					grade = i
					break
		return changed
	if pending.is_empty():
		return false
	var bed: Dictionary = view.ecology.west_water.get("kelp", {})
	if pending == bed.get("sale_offer", {}).get("quote", {}):
		return false
	# 旧确认键和采摘键共用位置。报价过期后，先留在核价页，不得穿透为采摘。
	pending = {}
	expired = true
	return true


func _preview(quote: Dictionary) -> void:
	pending = quote.duplicate(true)
	expired = false


func _confirm(panel) -> void:
	var quote := pending
	clear()
	if not quote.is_empty():
		panel._send("merchant_sale", quote)


static func rejection(code: StringName) -> String:
	match code:
		&"equipment_required": return "工坊 > 回收 > 水域装备，先安装潜水模块"
		&"cleanup_required": return "先清空西部河、湖和海里的原生废品"
		&"unsuitable_habitat": return "请先检查西部水域质量"
		&"ecology_incomplete": return "先恢复种群：海藻 6 株、浮叶 4 株、礁鱼 4 只"
		&"no_surplus": return "已到保护线，等待海藻自然生长"
		&"output_full": return "海藻库存已满，请先出售"
		&"out_of_range": return "请浮航靠近标记的海藻"
		&"habitat_mismatch": return "仅限首区西部近海"
		_: return "藻床已变化，请重新查看"


func _trade(panel, offer: Dictionary) -> String:
	var vacant: bool = offer.quote.is_empty()
	var channel := "到港" if offer.docked else "远程"
	panel._icon(PACK, 13, 38, 34)
	panel._text(55, 50, 237, "%s · %s收购" % [offer.name, channel], panel.MINT)
	panel._text(55, 69, 237, "海藻  ×1  ·  当前可售 %d 份" % offer.available, panel.LIGHT)
	panel._button(10, 124, 88, "取消", clear)
	if expired:
		panel._text(9, 91, 294, "原报价已失效 · 本次未出售", panel.ALERT, true)
		panel._text(9, 109, 294, "当前单价 %d 星际币" % offer.price, panel.GOLD, true)
		panel._button(106, 124, 91, "重新核价", _preview.bind(offer.quote), not vacant, not vacant)
		return "请按本轮价格重新核对"
	panel._text(9, 93, 294, "卖出 1 份海藻，实收 %d 星际币" % offer.price, panel.GOLD, true)
	panel._text(9, 111, 294, "成交后剩余可售 %d 份" % (offer.available - 1), panel.DIM, true, 10)
	panel._button(201, 124, 99, "确认卖出", _confirm.bind(panel), true)
	return "只卖库存，不会采摘藻床"


func _open_farm() -> void:
	clear()
	farm_open = true


static func _key(i: int) -> String:
	return "precision_rotor/%d" % i


func _select(i: int) -> void:
	grade = i


func _review(quote: Dictionary, purchase: bool) -> void:
	order = quote.duplicate(true)
	buying = purchase


func _cancel() -> void:
	order = {}


func _commit(panel) -> void:
	var ticket := order
	_cancel()
	if not ticket.is_empty():
		panel._send("merchant_buy" if buying else "install_kelp_farm", ticket)


func _design(panel, farm: Dictionary) -> String:
	var plan: Dictionary = farm.blueprint
	var checking := not order.is_empty()
	var channel := "到港" if plan.docked else "远程"
	panel._icon(PLAN, 13, 37, 36)
	panel._text(54, 48, 242, "园艺商会 · %s图纸" % channel, panel.MINT)
	panel._text(54, 68, 242, "近海采藻机  ×1  ·  %d 星际币" % plan.price, panel.GOLD)
	panel.draw_line(Vector2(13, 77), Vector2(297, 77), Color("355465"))
	panel._text(9, 93, 294, "西岸复育达标后，消耗 1 枚精密转子安装", panel.LIGHT, true, 10)
	panel._text(9, 111, 294, "只采保护线以上的海藻 · 产物可出售或发电", panel.DIM, true, 10)
	if checking:
		panel._button(10, 124, 86, "取消", _cancel)
		panel._text(97, 139, 104, "余 %d 币" % (panel.data.coins - plan.price), panel.GOLD, true, 10)
		panel._button(204, 124, 96, "确认购买", _commit.bind(panel), true)
		return "永久图纸 · 转子需另行制造"
	var ready: bool = not plan.quote.is_empty()
	panel._button(10, 124, 86, "回藻床", clear)
	if not ready and panel.data.coins < plan.price:
		panel._text(97, 139, 104, "还差 %d 币" % (plan.price - panel.data.coins), panel.ALERT, true, 10)
	panel._button(204, 124, 96, "核对购买", _review.bind(plan.quote, true), ready, ready)
	return "图纸一次购入 · 只供近海使用"


func _install(panel, farm: Dictionary) -> String:
	var checking := not order.is_empty()
	var selected: Dictionary = farm.quotes.get(_key(grade), {})
	panel._icon(ROTOR, 12, 38, 31)
	panel._text(48, 48, 250, "近海采藻机  ·  图纸已购", panel.MINT)
	panel._text(48, 65, 250, "装机消耗 1 枚精密转子 · 装后不可更换", panel.LIGHT, false, 10)
	var detail := rejection(farm.reason)
	if farm.reason == &"insufficient_materials":
		detail = "工坊 > 制造 > 工业链，制作精密转子"
	elif not selected.is_empty():
		detail = "%s转子  ·  满电 %d 秒采 1 份" % [RULES.GRADES[grade], int(farm.periods[grade]) / 30]
	panel._text(9, 81, 294, detail, panel.GOLD if not selected.is_empty() else panel.ALERT, true, 10)
	for i in RULES.GRADES.size():
		var key := _key(i)
		var available: bool = farm.quotes.has(key)
		var n: int = panel.data.products.get(key, 0)
		panel._button(10 + 59 * i, 87, 55, "%s %d" % [RULES.GRADES[i], n], _select.bind(i),
			grade == i, available and not checking)
	if checking:
		panel._button(10, 124, 86, "取消", _cancel)
		panel._text(97, 139, 104, "扣%s ×1" % RULES.GRADES[grade], panel.GOLD, true, 10)
		panel._button(204, 124, 96, "确认安装", _commit.bind(panel), true)
		return "安装后待命 · 手动开启"
	panel._button(10, 124, 86, "回藻床", clear)
	panel._button(204, 124, 96, "核对安装", _review.bind(selected, false), not selected.is_empty(), not selected.is_empty())
	return "已预留的转子不能用于装机"


static func _setting(farm: Dictionary, field: String, value: Variant) -> Dictionary:
	var payload := {"world_seed": farm.world_seed, "level_id": farm.level_id,
		"enabled": farm.enabled, "keep": farm.keep, "quota": farm.quota}
	payload[field] = value
	return payload


func _operations(panel, farm: Dictionary) -> String:
	var efficiency: float = panel.data.power.efficiency
	var status := "待命"
	var ink: Color = panel.DIM
	if farm.quota == 0:
		status = "配额已用完"
	elif farm.enabled:
		ink = panel.GOLD
		if farm.reason == &"no_surplus":
			status = "等待生长"
		elif farm.reason == &"output_full":
			status = "海藻满仓"
		elif farm.reason != &"ok":
			status = "等待复育"
		elif efficiency <= 0.0:
			status = "停电"
			ink = panel.ALERT
		else:
			status = "采收中"
			ink = panel.MINT
	panel._icon(PACK, 12, 36, 30)
	panel._text(48, 47, 159, "%s采藻机 · %s" % [RULES.GRADES[farm.grade], status], ink)
	panel._text(207, 47, 93, "电力 %d%%" % floori(efficiency * 100), panel.LIGHT, true, 10)
	panel.draw_rect(Rect2(48, 55, 251, 5), Color("334f62"))
	var length := floori(251 * (1.0 - float(farm.remaining) / farm.period_ticks))
	if length > 0:
		panel.draw_rect(Rect2(48, 55, length, 5), ink)
	panel._text(9, 79, 294, "藻床 %d 株  ·  库存 %d  ·  余 %d / %d 步" % [
		farm.population, farm.stored, farm.remaining, farm.period_ticks], panel.LIGHT, true, 10)
	var keep: int = 6 if farm.keep >= 11 else farm.keep + 1
	var quota: int = -1
	for n in [3, 6, 12]:
		if farm.quota < n:
			quota = n
			break
	var label := "不限" if farm.quota == -1 else "余 %d 份" % farm.quota
	panel._button(10, 89, 142, "保护 %d 株  >" % farm.keep, panel._send.bind("set_kelp_farm", _setting(farm, "keep", keep)))
	panel._button(158, 89, 142, "配额 %s  >" % label, panel._send.bind("set_kelp_farm", _setting(farm, "quota", quota)), farm.quota == 0)
	panel._button(10, 124, 86, "回藻床", clear)
	panel._button(102, 124, 96, "自动卖 · 开" if farm.sale.enabled else "自动卖 · 关", _edit_sale.bind(farm.sale), farm.sale.enabled)
	panel._button(204, 124, 96, "暂停" if farm.enabled else "开启", panel._send.bind("set_kelp_farm",
		_setting(farm, "enabled", not farm.enabled)), not farm.enabled and farm.quota != 0, farm.quota != 0)
	if farm.quota == 0:
		return "先重设配额，再开启"
	if status == "等待生长":
		return "超过 %d 株后自动恢复" % farm.keep
	return "点击轮换 · 设置立即生效"


func _edit_sale(rule: Dictionary) -> void:
	sale_draft = {"enabled": rule.enabled, "keep": rule.keep, "min_price": rule.min_price}


func _change_sale(field: String, value: Variant) -> void:
	sale_draft[field] = value


func _cancel_sale() -> void:
	sale_draft = {}


func _save_sale(panel, farm: Dictionary) -> void:
	var payload := sale_draft.merged({"world_seed": farm.world_seed, "level_id": farm.level_id})
	_cancel_sale()
	panel._send("set_kelp_sale", payload)


func _sale(panel, farm: Dictionary) -> String:
	var sale: Dictionary = farm.sale
	var run: bool = sale_draft.enabled
	var keep: int = sale_draft.keep
	var price: int = sale_draft.min_price
	var changed: bool = run != sale.enabled or (run and (keep != sale.keep or price != sale.min_price))
	panel._icon(GOODS, 11, 34, 26)
	panel._text(40, 50, 165, "园艺商会 · %s %d 币/份" % ["到港" if sale.docked else "远程", sale.price], panel.GOLD, false, 10)
	panel._button(204, 35, 96, "自动卖 · 开" if run else "自动卖 · 关", _change_sale.bind("enabled", not run), run)
	panel._button(10, 66, 40, "−", _change_sale.bind("keep", keep - 1), false, keep > 0)
	panel._text(51, 82, 86, "留 %d 份" % keep, panel.LIGHT, true)
	panel._button(138, 66, 40, "+", _change_sale.bind("keep", keep + 1), false, keep < 99)
	var next_price: int = MARKET.KELP.docked if price == MARKET.KELP.remote else MARKET.KELP.remote
	panel._button(184, 66, 116, "底价 %d 币  >" % price, _change_sale.bind("min_price", next_price))
	var count := maxi(0, mini(sale.room, sale.available - keep))
	var note := "关闭后不再自动出售" if sale.enabled else "点右上角开启自动出售"
	if run:
		note = "按现价可卖 %d 份 · 收入 %d 币" % [count, count * sale.price]
		if sale.price < price:
			note = "未达底价 · 等商会到港"
		elif sale.available <= keep:
			note = "库存未超留量 · 等待入库"
		elif sale.room == 0:
			note = "星际币已满 · 暂停出售"
	panel._text(9, 108, 294, "可用 %d 份  ·  %s" % [sale.available, note], panel.MINT if run else panel.DIM, true, 10)
	panel._button(10, 124, 86, "取消", _cancel_sale)
	panel._text(97, 139, 106, "每 %d 秒核价" % roundi(float(MARKET.AUTO_TICKS) / WorldState.TICKS_PER_SECOND), panel.DIM, true, 10)
	panel._button(204, 124, 96, "保存规则", _save_sale.bind(panel, farm), changed, changed)
	return "停机也卖 · 留量不限制手卖和发电"


func _farm(panel, farm: Dictionary) -> String:
	if farm.installed:
		return _operations(panel, farm) if sale_draft.is_empty() else _sale(panel, farm)
	if not farm.blueprint.owned:
		return _design(panel, farm)
	return _install(panel, farm)


func paint(panel, sea: Dictionary) -> String:
	var bed: Dictionary = sea.get("kelp", {})
	if not bed.get("supported", false):
		panel._text(9, 90, 294, "本地没有西部近海藻床", panel.DIM, true)
		return "请返回西部水域"
	var offer: Dictionary = bed.sale_offer
	if expired or not pending.is_empty():
		return _trade(panel, offer)
	var farm: Dictionary = bed.get("farm", {})
	if farm_open and not farm.is_empty():
		return _farm(panel, farm)
	panel._icon(BED, 11, 34, 27)
	panel._text(41, 50, 159, "藻床 %d 株 · 留 %d · 可采 %d" % [
		bed.population, bed.keep, bed.surplus], panel.MINT, false, 10)
	if not farm.is_empty():
		panel._button(209, 35, 91, "采藻机 >", _open_farm, farm.installed)
	var line := rejection(bed.reason)
	if bed.available:
		var step := "已到达" if bed.ready else "浮航前往"
		line = "%s (%.1f, %.1f)  ·  同水面 %.1f 格内采收" % [step, bed.target.x, bed.target.y, bed.range]
	panel._text(10, 72, 292, line, panel.LIGHT if bed.available else panel.ALERT, true, 10)
	panel.draw_line(Vector2(15, 80), Vector2(296, 80), Color("355465"))
	panel._icon(GOODS, 14, 85, 29)
	panel._text(45, 96, 253, "海藻库存 %d  ·  可售 %d 份" % [bed.stored, offer.available], panel.LIGHT)
	panel._text(45, 113, 253, "%s · %s  %d 币 / 份" % [offer.name, "到港" if offer.docked else "远程", offer.price], panel.GOLD)
	var tracking: bool = panel.kelp_tracking
	var sale: bool = not offer.quote.is_empty()
	var cut: bool = bed.ready and not bed.quote.is_empty()
	panel._button(10, 124, 88, "取消追踪" if tracking else "追踪藻床",
		panel.kelp_requested.emit.bind(not tracking), bed.available and not cut, tracking or bed.available)
	panel._button(106, 124, 91, "卖 1 · 核价", _preview.bind(offer.quote), false, sale)
	panel._button(201, 124, 99, "实采 1 份", panel._send.bind("harvest_kelp", bed.quote), cut, cut)
	if offer.reason == &"output_full":
		return "星际币已满，无法售出"
	if cut:
		return "手动采收，产物直接入库"
	return "追踪只标点，请自行驾驶" if bed.available else "采收留 6 株 · 不占原废货舱"
