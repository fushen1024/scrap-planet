extends RefCounted

## 栖地、库存和投放门槛来自模拟；只保留选项。共享苗种不代表可跨生境投放。
const Visuals := preload("res://scenes/game/habitat_visuals.gd")
const FIBER := preload("res://assets/materials/plant_fiber.png")
const RESIN := preload("res://assets/materials/bio_resin.png")
const RULES := preload("res://data/industry_rules.gd")
var active := false
var west := false
var details := false
var service := ""
var kelp := preload("res://scenes/game/kelp_panel.gd").new()
var receipt := {}
var _selected := 0
var _quantity := 1
var _place := Vector2i(-1, -1)
var _textures := {}
var _levels := ConfigLoader.load_level_list()


func open(view: Dictionary) -> void:
	close()
	active = true
	refresh(view)


func close() -> void:
	active = false
	_place = Vector2i(-1, -1)
	_zone(false)


func _zone(water: bool) -> void:
	west = water
	_service("")
	details = false
	_select(0)


static func _can_visit(view: Dictionary) -> bool:
	return view.ecology.level_id == 1 and view.water.home and view.water.gear >= 1 \
		and view.ecology.west_water.get("supported", false)


func refresh(view: Dictionary) -> bool:
	if not active:
		return false
	var place := Vector2i(view.ecology.world_seed, view.ecology.level_id)
	if _place == place and (not west or _can_visit(view)):
		return false
	_place = place
	# 只有西侧生成水面有独立地形切片，内陆水格不是西岸生态园。
	_zone(_can_visit(view) and view.water.has("tiles") and view.water.form != WorldState.Water.LAND)
	return true


func context(view: Dictionary) -> Dictionary:
	return view.ecology.west_water if west and _can_visit(view) else view.ecology


func _select(i: int) -> void:
	_selected = i
	_quantity = 1


func _adjust(delta: int) -> void:
	_quantity += delta


func _toggle() -> void:
	details = not details


static func _payload(eco: Dictionary, row: Dictionary, count: int) -> Dictionary:
	var payload := {"world_seed": eco.world_seed, "level_id": eco.level_id, "species": row.species, "quantity": count}
	if eco.profile == "west_water":
		payload.zone = "west_water"
	return payload


static func _verb(row: Dictionary) -> String:
	return "放归" if row.action == "release" else "种植"


func introduced(view: Dictionary, info: Dictionary) -> String:
	for row in context(view).rows:
		if row.species == info.species:
			return "已%s %s ×%d" % [_verb(row), row.name, info.quantity]
	return "已投放 %d 份" % info.quantity


func rejection(code: StringName) -> String:
	match code:
		&"insufficient_coins": return "星际币不足，可先出售材料"
		&"stock_full": return "苗种已满，先投放一些"
		&"habitat_mismatch": return "请重新查看本地栖地"
		&"industrial_load": return "本区工业负荷待治理"
		&"equipment_required": return "先到回收页安装水域装备"
		&"unsuitable_habitat": return "先清理水域废品" if west else "清理废品，提高本地质量"
		&"host_missing": return "宿主不足，点物种卡查看"
		&"population_limit": return "本区种群容量不足"
		&"reserved_founders": return "请保留勘测岸的起步苗种"
		&"insufficient_specimens": return "请先购买或减少投放量"
		&"cleanup_required": return "清空本区废品后再采收"
		&"ecology_incomplete": return "采收需草 6、花 4、蝶 4"
		&"no_surplus": return "留 6 株草，等待自然生长"
		&"output_full": return "材料库存已满"
		&"insufficient_materials": return "每批精制需要 3 份纤维"
		_: return "条件已变化，请重新选择"


static func _gear(row: Dictionary) -> String:
	return "需潜水" if row.required_gear == 2 else "需浮航"


static func _progress(eco: Dictionary, row: Dictionary, gear: int) -> String:
	if gear < row.required_gear:
		return _gear(row) + "模块"
	if eco.industrial_load > 0:
		return "工业负荷过高"
	if eco.quality < row.required_quality:
		return "先清理废品"
	if row.quantity >= row.limit:
		return "已达种群上限"
	if row.reason == &"host_missing":
		return "需%s ×%d" % [row.host_name, row.required_host]
	if row.quantity > 0 and row.quantity < row.pair_min:
		return "还需 %d 只配对" % (row.pair_min - row.quantity)
	var ticks: int = row.period_ticks - row.elapsed
	var seconds := ceili(float(ticks) / Simulation.STEPS_PER_SECOND)
	return "%d 秒后 +1" % seconds if row.quantity > 0 else "每 %d 秒 +1" % seconds


func _species(panel, row: Dictionary, i: int, pitch: int) -> void:
	var x := 10 + i * pitch
	panel._button(x, 53, pitch - 4, "", _select.bind(i), i == _selected)
	var id: String = row.species
	if not _textures.has(id):
		var path := Visuals.sprite_path(id)
		if not path.is_empty():
			_textures[id] = load(path)
	var icon: Texture2D = _textures.get(id)
	if icon != null:
		var frame := Visuals.sprite_region(id)
		if frame.has_area():
			panel.draw_texture_rect_region(icon, Rect2(x + 2, 55, 18, 18), frame)
		else:
			panel._icon(icon, x + 2, 55, 18)
	panel._text(x + 20, 68, pitch - 26, "%s %d/%d" % [row.name, row.quantity, row.limit], panel.LIGHT, true, 10)


func _caption(eco: Dictionary) -> String:
	var name: String = ("替代·" if eco.get("fallback", false) else "") + eco.label
	return "%02d %s · 清洁%d%% · 质量%.2f%%" % [
		eco.level_id, name, floori(eco.cleanliness * 0.01), eco.quality * 0.01]


func _site(id: int) -> String:
	return str(_levels[id - 1].name) if id >= 1 and id <= _levels.size() else "当前区域"


func _card(panel, eco: Dictionary, row: Dictionary) -> String:
	var site := "西部水域" if west else _site(eco.level_id)
	var conditions := "无需装备" if row.required_gear == 0 else _gear(row) + "模块"
	var host := "无需宿主" if row.required_host == 0 else "宿主 %s ×%d" % [row.host_name, row.required_host]
	var cycle := ceili(float(row.period_ticks) / Simulation.STEPS_PER_SECOND)
	var growth := "%d 只起繁殖" % row.pair_min if row.pair_min > 1 else "单株可生长"
	panel._text(9, 88, 294, "%s · %s需质量 %d%% · %s" % [
		site, _verb(row), ceili(row.required_quality * 0.01), conditions], panel.MINT, true)
	panel._text(9, 106, 294, "单价 %d 币 · 持有 %d/%d · 本地目标 %d" % [
		row.price, row.stock, row.stock_limit, row.goal], panel.GOLD, true)
	panel._text(9, 124, 294, "%s · %s" % [host, growth], panel.LIGHT, true)
	panel._text(9, 142, 294, "适宜时每 %d 秒 +1 · 本地上限 %d" % [cycle, row.limit], panel.DIM, true)
	if eco.get("fallback", false):
		return "按实际地形改用替代群落"
	if row.get("reserved_founders", 0) > 0:
		return "为 %02d 区保留 %d 份" % [panel.data.recovery_order.bank, row.reserved_founders]
	if eco.profile == "meadow":
		return "采收需清空废品、质量达90%"
	return "同种苗共享，种群按栖地分开"


func _materials(panel, eco: Dictionary) -> void:
	var stock: Dictionary = panel.data.ecology
	panel._button(9, 124, 58, "", _service.bind("fiber"), stock.plant_fiber > 0)
	panel._icon(FIBER, 10, 127, 15)
	var held := str(stock.plant_fiber) if stock.plant_fiber < 1000 else "千+"
	panel._text(25, 139, 41, "%s 卖>" % held, panel.LIGHT, true, 10)
	panel._icon(RESIN, 68, 127, 14)
	panel._text(83, 139, 27, str(stock.bio_resin), panel.LIGHT, false, 10)
	if west and eco.profile == "west_water" and eco.get("kelp", {}).get("supported", false):
		panel._button(111, 124, 91, "近海藻床 >", _service.bind("kelp"), true)
	elif eco.supported and eco.industrial_load > 0:
		panel._button(111, 124, 91, "治理负荷 >", panel.planet.show_filter.bind(eco.remediation), true)
	elif eco.supported and eco.profile == "meadow" and not eco.rows.is_empty() and eco.rows[0].species == "fiber_grass":
		var cut := mini(eco.harvestable, RULES.REFINING_BATCH.plant_fiber)
		panel._button(111, 124, 91, "采 %d 纤维" % cut if cut > 0 else "采集纤维",
			panel._send.bind("harvest_fiber", _payload(eco, eco.rows[0], cut)), false, cut > 0)
	else:
		panel._text(111, 139, 91, "此地不采纤维", panel.DIM, true, 10)
	panel._button(207, 124, 93, "炼 3纤维→3树脂", panel._send.bind("refine_fiber", {"batches": 1}),
		stock.can_refine, stock.can_refine)


func _pending(panel, eco: Dictionary) -> String:
	var industrial: bool = eco.profile == "industrial"
	var site := _site(eco.level_id)
	panel._text(10, 52, 292, "%02d 区 · %s" % [eco.level_id, site], panel.GOLD, true)
	var fitted: bool = industrial and eco.remediation.installed
	var label := "已安装净化滤芯" if fitted else ("工业区待治理" if industrial else "暂无适配栖地")
	panel._text(10, 73, 292, label, panel.MINT if fitted else panel.ALERT, true)
	var hint := "工业用地无需引种 · 质量门槛 90%" if industrial else "本地不可引种或采收"
	panel._text(10, 92, 292, hint, panel.LIGHT, true)
	var tip := "达标需清空原废品、治理全部负荷" if industrial else "草、花、蝶苗种可回 01 或 02 区购买"
	panel._text(10, 111, 292, tip, panel.DIM, true, 10)
	_materials(panel, eco)
	return "已保留苗种，可精制纤维"


func _service(page: String) -> void:
	service = page
	kelp.clear()
	receipt = {}


func _fiber(panel) -> String:
	var offer: Dictionary = panel.data.fiber_offer
	var held: int = panel.data.ecology.plant_fiber
	var can_sell: bool = not offer.quote.is_empty()
	panel._icon(FIBER, 17, 40, 34)
	panel._text(60, 53, 232, "植物纤维  ·  仅供出售，不可买入", panel.MINT)
	panel._text(60, 70, 232, "库存 %d  ·  可售 %d  ·  每份 %d 币" % [held, offer.available, offer.price], panel.GOLD)
	panel._text(10, 93, 292, "河岸留草 6 株，只采收多余的草", panel.LIGHT, true)
	panel._text(10, 111, 292, "也可留 3 份纤维，在生态园精制 3 份树脂", panel.DIM, true, 10)
	panel._button(10, 124, 92, "精炼站 >", panel.refinery.open, true)
	panel._button(109, 124, 86, "采收机 >", panel.harvester.open.bind(panel), true)
	panel._button(201, 124, 99, "卖 1  +%d 币" % offer.price, panel._send.bind("trade", offer.quote), can_sell, can_sell)
	if offer.reason == &"output_full":
		return "星际币已达上限"
	return "每次只卖一份" if can_sell else "请先采收河岸的多余纤维"


func _grant_line(panel, grant: Dictionary) -> String:
	var parts := PackedStringArray()
	for row in panel.data.ecology.rows:
		if grant.has(row.species):
			parts.append("%s ×%d" % [row.name, grant[row.species]])
	return "  ".join(parts)


func survey_rejection(code: StringName) -> String:
	match code:
		&"wrong_bank": return "请回到委托所在河岸"
		&"insufficient_cleanup": return "还有原生废品未清理"
		&"unsuitable_habitat": return "请先治理河岸，提高质量"
		&"self_sufficient": return "种群与苗种已够起步"
		&"sufficient_assets": return "现有资产已足够购苗"
		&"module_affordable": return "可先备料制作水域模块"
		&"pending_goods": return "还有货物待处理"
		&"out_of_range": return "请靠近陆地测点后再勘测"
		&"stock_full": return "苗种空间不足"
		&"claimed": return "本次委托已结单"
		_: return "条件变化，请重新核对"


func _survey(panel) -> String:
	var order: Dictionary = panel.data.get("recovery_order", {})
	if not receipt.is_empty() and order.get("stage") == 2:
		panel._text(9, 55, 294, "河岸勘测  ·  已完成两处调查", panel.MINT, true)
		panel._text(9, 79, 294, "已入库：" + _grant_line(panel, receipt), panel.GOLD, true)
		panel._text(9, 101, 294, "%02d 区先留足一草一花两蝶，苗种不可售卖" % order.bank, panel.LIGHT, true)
		panel._text(9, 123, 294, "先种草和花，花满 3 株后成对放蝶", panel.DIM, true)
		return "只补一次缺额，不发放星际币"
	if not order.get("available", false):
		panel._text(9, 70, 294, "本地暂无复育委托", panel.LIGHT, true)
		panel._text(9, 98, 294, survey_rejection(order.get("reason", &"")), panel.ALERT, true)
		return "可回生态园查看当地种群"
	var ready: bool = order.ready and not order.quote.is_empty()
	panel._text(9, 47, 294, "%02d 区 · 河岸复育委托  ·  已勘测 %d/2" % [order.level_id, order.stage], panel.MINT, true)
	for i in 2:
		var point: Vector2 = order.points[i]
		var current: bool = order.stage == i
		var text := "%s  (%.1f, %.1f)" % ["首点" if i == 0 else "次点", point.x, point.y]
		var x := 10 + i * 147
		panel.draw_rect(Rect2(x, 54, 144, 23), Color("286158") if current else panel.DARK)
		panel._text(x, 70, 144, text, panel.LIGHT if current else panel.DIM, true)
	panel._text(9, 94, 294, "结单补足：" + _grant_line(panel, order.grant), panel.GOLD, true)
	var note := "须先留足本岸一草一花两蝶 · 不可卖，不发币"
	if order.has("module"):
		note = ("尚无浮航" if order.module == "float" else "浅水已清，尚无潜水") + " · 仅补本岸苗种，不送装备或币"
	panel._text(9, 111, 294, note, panel.DIM, true, 10)
	panel._button(10, 124, 88, "取消追踪", panel.survey_requested.emit.bind(false))
	panel._text(100, 139, 98, "可勘测" if ready else "靠近至 %.1f 格" % order.range,
		panel.MINT if ready else panel.DIM, true, 10)
	if ready:
		var claim := "勘测首点" if order.stage == 0 else "勘测并领苗"
		panel._button(201, 124, 99, claim, panel._send.bind("survey_recovery", order.quote), true)
	else:
		panel._button(201, 124, 99, "前往%s" % ("首点" if order.stage == 0 else "次点"), panel.survey_requested.emit.bind(true), true)
	return "到达后需手动确认，不会自动结单" if ready else "按小地图标记手动前往，点左上角返回"


func paint(panel) -> String:
	if service == "kelp":
		return kelp.paint(panel, context(panel.data))
	if service == "fiber":
		return _fiber(panel)
	if service == "survey":
		return _survey(panel)
	var eco := context(panel.data)
	if not eco.supported or eco.rows.is_empty():
		return _pending(panel, eco)
	var row: Dictionary = eco.rows[_selected]
	var has_water: bool = not panel.data.ecology.west_water.is_empty() and panel.data.water.home
	panel._text(8, 45, 217 if has_water else 296, _caption(eco), panel.MINT, true, 10)
	if has_water:
		var ready := _can_visit(panel.data)
		var label := "回河岸" if west else ("西部水域" if ready else "水域需浮航")
		panel._button(228, 29, 72, label, _zone.bind(not west), false, ready)
	var pitch := floori(294.0 / eco.rows.size())
	for i in eco.rows.size():
		_species(panel, eco.rows[i], i, pitch)
	if details:
		return _card(panel, eco, row)

	panel._text(9, 87, 83, "持有 %d/%d" % [row.stock, row.stock_limit], panel.LIGHT, true, 10)
	var gear: int = panel.data.water.gear
	var suitable: bool = eco.quality >= row.required_quality and eco.industrial_load == 0 and gear >= row.required_gear
	if not west and panel.data.get("recovery_order", {}).get("available", false) and not panel.notice.is_empty():
		# 购买后立刻出现勘测资格时，回执与入口要同时可见。
		panel._text(92, 87, 209, panel.notice, panel.GOLD, true, 10)
	else:
		panel._text(92, 87, 101, "需质量 %d%%" % ceili(row.required_quality * 0.01),
			panel.DIM if suitable else panel.ALERT, true, 10)
		panel._text(198, 87, 103, _progress(eco, row, gear), panel.MINT if suitable else panel.ALERT, true, 10)

	var batch := _payload(eco, row, _quantity)
	var price: int = _quantity * row.price
	var can_buy: bool = row.can_buy and eco.coins >= price and row.stock + _quantity <= row.stock_limit
	var usable: int = row.stock - row.get("reserved_founders", 0)
	var can_use: bool = suitable and row.can_introduce and usable >= _quantity and row.quantity + _quantity <= row.limit
	panel._button(9, 94, 23, "-", _adjust.bind(-1), false, _quantity > 1)
	panel._text(33, 109, 29, str(_quantity), panel.GOLD, true)
	panel._button(63, 94, 23, "+", _adjust.bind(1), false, _quantity < row.limit)
	panel._button(92, 94, 101, "买 %d 份  -%d 币" % [_quantity, price],
		panel._send.bind("buy_specimen", batch), false, can_buy)
	panel._button(199, 94, 101, "%s %d 份" % [_verb(row), _quantity],
		panel._send.bind("introduce_species", batch), true, can_use)
	_materials(panel, eco)
	if row.get("reserved_founders", 0) > 0:
		return "为 %02d 区保留 %d 份" % [panel.data.recovery_order.bank, row.reserved_founders]
	if row.reason == &"host_missing" or not suitable:
		return rejection(row.reason)
	if row.quantity < row.limit and row.quantity + _quantity > row.limit:
		return "请减少投放量，避免超过上限"
	if not can_buy and not can_use and row.quantity < row.goal:
		if row.stock + _quantity > row.stock_limit:
			return rejection(&"stock_full")
		return "请减少投放量" if row.stock > 0 else rejection(&"insufficient_coins")
	if eco.profile != "meadow":
		return "恢复目标 %d · 质量 %d%%" % [row.goal, ceili(eco.goals.quality * 0.01)]
	if eco.refine_reason == &"output_full":
		return rejection(eco.refine_reason)
	if eco.can_refine:
		return "3 纤维精制 3 树脂"
	if eco.harvestable > 0:
		return "只采余量，留 6 株草"
	return rejection(eco.harvest_reason)


func footer(panel, message: String, color: Color) -> void:
	if not service.is_empty():
		panel._button(9, 156, 72, "回生态园", _service.bind(""))
		panel._text(84, 171, 218, message, color, true, 10)
		return
	panel._button(9, 156, 72, "回商城", close)
	var eco := context(panel.data)
	if eco.supported and not eco.rows.is_empty():
		var order: Dictionary = panel.data.get("recovery_order", {})
		if not west and not details and order.get("available", false):
			panel._button(84, 156, 143, "河岸复育委托 >", _service.bind("survey"), true)
		elif not west and not details and order.get("reason") == &"module_affordable" and panel.notice.is_empty():
			var next := "浮航" if order.module == "float" else "潜水"
			panel._text(83, 171, 146, "可先备料制作" + next + "模块", panel.GOLD, true, 10)
		else:
			panel._text(83, 171, 146, message, color, true, 10)
		panel._button(231, 156, 71, "返回操作" if details else "物种卡 >", _toggle, details)
	elif eco.profile == "industrial":
		panel._text(83, 171, 146, message, color, true, 10)
		var label := "治理详情" if eco.remediation.installed else "工业治理 >"
		panel._button(231, 156, 71, label, panel.planet.show_filter.bind(eco.remediation), not eco.remediation.installed)
	else:
		panel._text(84, 171, 218, message, color, true, 10)
