extends RefCounted

## 05.3 只保存选择和未付款的报价。所有产能、地形倍率、可用库存与开关均来自模拟。
const FUELS := {"organic": "有机", "kelp_biomass": "海藻"}
const ART := {
	"solar": preload("res://assets/industry/solar_array.png"),
	"wind": preload("res://assets/industry/wind_turbine_base.png"),
	"hydro": preload("res://assets/industry/hydro_generator.png"),
	"biomass": preload("res://assets/industry/biomass_generator.png"),
}
const ROTOR := preload("res://assets/industry/wind_turbine_rotor.png")
var active := false
var selected := 0
var pending := {}
var retiring := {}
var _identity := Vector2i(-1, -1)


func open(grid: Dictionary) -> void:
	close()
	active = true
	_identity = Vector2i(grid.world_seed, grid.level_id)
	for i in grid.offers.size():
		if grid.offers[i].kind == grid.installed.get("kind"):
			selected = i
			break


func close() -> void:
	active = false
	selected = 0
	pending = {}
	retiring = {}


func expire_if_changed(grid: Dictionary) -> bool:
	if not active:
		return false
	if grid.is_empty() or _identity != Vector2i(grid.world_seed, grid.level_id):
		close()
		return true
	if not retiring.is_empty() and retiring != grid.get("retire_quote", {}):
		retiring = {}
		return true
	if not pending.is_empty() and (not grid.installed.is_empty() or pending != grid.offers[selected]):
		pending = {}
		return true
	return false


func _select(index: int) -> void:
	selected = index
	_cancel()


func _review(offer: Dictionary) -> void:
	pending = offer.duplicate(true)


func _cancel() -> void:
	pending = {}
	retiring = {}


func _review_retirement(quote: Dictionary) -> void:
	retiring = quote.duplicate()


func _retire(panel) -> void:
	if not active or retiring.is_empty() or expire_if_changed(panel.data.power):
		return
	var order := retiring
	retiring = {}
	panel._send("retire_biomass", order)


func _retirement(panel) -> String:
	var loss := "本炉已空" if retiring.fuel_left == 0 else "%s余 %d 步作废" % [
		FUELS[retiring.active_fuel_id], retiring.fuel_left]
	panel._text(10, 98, 292, "%02d 区 · 报废生物质机，不退款、不返料" % retiring.level_id, panel.GOLD, true)
	panel._text(10, 115, 292, "%s · 本区仍有 %d 项负荷" % [loss, retiring.remaining_load], panel.LIGHT, true)
	panel._button(10, 121, 128, "取消", _cancel)
	panel._button(173, 121, 128, "确认报废", _retire.bind(panel), true)
	return "空出本机位 · 重新装机须再次付料"


func _confirm(panel) -> void:
	if not active or pending.is_empty() or expire_if_changed(panel.data.power):
		return
	var order := {"world_seed": _identity.x, "level_id": _identity.y, "kind": pending.kind}
	pending = {}
	panel._send("power_install", order)


static func rejection(code: StringName) -> String:
	match code:
		&"site_occupied": return "本区已有发电机"
		&"terrain_forbidden": return "当前地形无法安装"
		&"insufficient_materials": return "可用材料不足，请检查产线预留"
		&"unchanged": return "开关状态未变化"
		&"unknown_entity": return "找不到这台发电机"
		_: return "区域已变，请重新查看供电"


static func _percent(grid: Dictionary) -> int:
	return clampi(floori(float(grid.efficiency) * 100.0), 0, 100)


static func entry(grid: Dictionary) -> String:
	if grid.demand > 0 and grid.efficiency < 1:
		return "停电 · 供电 >" if grid.supply == 0 else "供电效率%d%% >" % _percent(grid)
	return "全局供电 >"


static func _status(grid: Dictionary) -> String:
	if grid.demand > 0 and grid.efficiency < 1:
		var reason := "产线缺电" if grid.supply > 0 else "产线停电"
		if grid.fuel_starved:
			reason = "电网燃料不足"
		return reason + " · 机器人可照常移动"
	if grid.demand == 0:
		return "当前无负载 · 已装 %d 台发电机" % grid.sites.size()
	return "供电充足 · 已装 %d 台发电机" % grid.sites.size()


static func _art(panel, kind: String) -> void:
	panel.draw_rect(Rect2(10, 87, 52, 60), panel.DARK)
	var tex: Texture2D = ART[kind]
	var corner := Vector2(36, 119) - (tex.get_size() * 0.5).floor()
	panel.draw_texture(tex, corner)
	if kind == "wind":
		panel.draw_texture(ROTOR, corner + Vector2(2, -4))


static func _fuel_plate(site: Dictionary) -> String:
	# 上一份已付的余燃与下一次允许扣的材料独立；停机、缺料都不能改写本炉。
	var active_name := "空" if site.active_fuel_id == "" else "%s余%d步" % [
		FUELS[site.active_fuel_id], site.fuel_left]
	return "本炉 %s  ·  下炉 %s %d步/份" % [active_name, FUELS[site.fuel_id], site.fuel_ticks]


static func _choose_fuel(panel, payload: Dictionary) -> void:
	if panel.data.power.installed.get("fuel_id") != payload.fuel_id:
		panel._send("set_biomass_fuel", payload)


static func _biomass(panel, grid: Dictionary, site: Dictionary) -> String:
	var nameplate := "%02d 区  地形 ×%.2f  额定 %d · %s" % [grid.level_id, site.terrain_permille / 1000.0, site.power,
		"已开启" if site.enabled else "已关闭"]
	panel._text(70, 99, 231, nameplate, panel.MINT if site.enabled else panel.GOLD)
	panel._text(70, 116, 231, _fuel_plate(site))
	var x := 70
	for id in FUELS:
		var have: int = grid.fuel_stocks[id]
		var label := "%s %s" % [FUELS[id], str(have) if have < 10000 else "9999+"]
		var payload := {"world_seed": grid.world_seed, "level_id": grid.level_id,
			"source_id": site.source_id, "fuel_id": id}
		panel._button(x, 121, 68, label, _choose_fuel.bind(panel, payload), site.fuel_id == id)
		x += 72
	if grid.fuel_stocks[site.fuel_id] == 0:
		return "下炉缺%s · 不自动改烧%s" % [FUELS[site.fuel_id], "有机" if site.fuel_id == "kelp_biomass" else "海藻"]
	return "点库存选下炉 · 缺电才扣料，缺料不换"


## 地面安装沿用工坊放置层；旧的附场按钮不参与这笔交易。
func begin_site(game, offer: Variant) -> bool:
	var grid: Dictionary = game.sim.query({"kind": "power"})
	if not active or not pending.is_empty() or expire_if_changed(grid) or not grid.installed.is_empty() \
			or grid.offers[selected] != offer or offer.kind != "solar" or not offer.allowed or not offer.affordable:
		game._workshop.notice = "机位或材料有变化，请重选"
		return false
	game._joystick.release_all()
	game.sim.reset_move_input()
	game._joystick.hide()
	game._hud.layout_prompt = "太阳能 · 点 3×3 空地底边中格"
	game._hud.layout_detail = "下方留一格 · 无需接线"
	return true


func preview_site(game, point: Vector2) -> void:
	var q: Dictionary = game.sim.query({"kind": "solar_site_quote", "position": point})
	var hud = game._hud
	game._world_view.layout_preview = {"target": "solar", "position": point, "valid": not q.is_empty()}
	hud.layout_warning = q.is_empty()
	if q.is_empty():
		hud.layout_prompt = "此处不可安装，请另选空地"
		hud.layout_detail = "避开建筑、道路、栖地和废品"
		return
	hud.layout_prompt = "太阳能 (%d,%d) · 额定 %d" % [int(point.x), int(point.y), q.power]
	hud.layout_detail = "本区限一台 · 无需接线"
	hud.layout_confirm = "付%d金属%d塑料" % [q.cost.metal, q.cost.plastic]
	game._pending_layout = {"type": "place_solar", "payload": q}


func return_to_grid(game) -> void:
	game._cancel_overlay()
	game._open_workshop(0)
	open(game._workshop.data.power)
	game._refresh_workshop()


func confirm_site(game) -> void:
	var quote: Dictionary = game._pending_layout.payload
	var result := SaveManager.commit_solar(game.sim, quote)
	if not result.ok and result.code in [&"stale_source", &"reload_required"]:
		game._resume_conflict()
		return
	return_to_grid(game)
	game._hud.refresh(game.sim.query())
	if not result.ok:
		game._workshop.notice = "保存失败，未扣料" if result.code == &"save_failed" else "场址或材料变化，请重新选址"
		game._play_sfx("deny")
		return
	game._save_timer = -1.0
	game._dispatch_events(result.events)
	game._workshop.notice = "已接入全局供电 · 无需接线"


func paint(panel) -> String:
	var grid: Dictionary = panel.data.power
	var shortfall: bool = grid.demand > 0 and grid.efficiency < 1
	var color: Color = panel.ALERT if shortfall else panel.MINT
	panel._text(12, 49, 194, "全局  供 %d / 需 %d  效率 %d%%" % [
		grid.supply, grid.demand, _percent(grid)], color)
	panel.draw_rect(Rect2(12, 53, 190, 3), panel.DARK)
	panel.draw_rect(Rect2(12, 53, floori(190.0 * grid.efficiency), 3), color)
	var base := "基础 %d · 关闭" % grid.base_supply if grid.starter_enabled else "基础关 · 开启"
	panel._button(211, 35, 91, base, panel._send.bind("set_power", {
		"source_id": "starter", "enabled": not grid.starter_enabled}), grid.starter_enabled, pending.is_empty() and retiring.is_empty())

	var current: Dictionary = grid.installed
	for i in grid.offers.size():
		var option: Dictionary = grid.offers[i]
		var label: String = option.name + (" 已装" if current.get("kind") == option.kind else "")
		panel._button(10 + 74 * i, 61, 70, label, _select.bind(i), selected == i, pending.is_empty() or selected == i)
	var offer: Dictionary = grid.offers[selected]
	if not retiring.is_empty():
		return _retirement(panel)
	var installed: bool = current.get("kind") == offer.kind
	if installed and not grid.get("retire_quote", {}).is_empty():
		panel._text(9, 99, 56, "停用中", panel.GOLD, true)
		panel._button(9, 113, 55, "报废 >", _review_retirement.bind(grid.retire_quote))
	else:
		_art(panel, offer.kind)
	if installed:
		panel._button(215, 121, 86, "关闭机组" if current.enabled else "开启机组",
			panel._send.bind("set_power", {"source_id": current.source_id, "enabled": not current.enabled}), current.enabled)
		if current.kind == "biomass":
			return _biomass(panel, grid, current)
	var terrain := "地形 ×%.2f" % (float(offer.terrain_permille) / 1000.0)
	panel._text(70, 99, 231, "%02d 区  %s   %s   额定 %d" % [
		grid.level_id, offer.name, terrain, offer.power], panel.LIGHT)
	if not pending.is_empty():
		panel._text(70, 116, 230, "扣除金属 %d、塑料 %d，占用本区唯一机位" % [
			offer.cost.metal, offer.cost.plastic], panel.GOLD)
		panel._button(116, 121, 86, "确认扣料", _confirm.bind(panel), true)
		panel._button(214, 121, 87, "取消", _cancel)
		if offer.kind == "biomass":
			return "默认有机，可切海藻 · 缺电才补燃"
		return "请确认发电机类型与材料数量"
	if installed:
		var state := "机组已开启" if current.enabled else "机组已关闭"
		panel._text(70, 116, 229, state, panel.MINT if current.enabled else panel.GOLD)
		var location := "已接入全局供电"
		if current.has("position"):
			location = "地面机位 (%d,%d)" % [int(current.position.x), int(current.position.y)]
		panel._text(70, 136, 141, location, panel.DIM, false, 10)
		return _status(grid)

	var cost := "安装  金属 %d · 塑料 %d" % [offer.cost.metal, offer.cost.plastic]
	if offer.kind == "solar" and current.is_empty():
		cost += " · 本区限一台"
	panel._text(70, 116, 231, cost, panel.GOLD)
	var blocked := ""
	if not current.is_empty():
		blocked = "本区机位已占用"
	elif not offer.allowed:
		blocked = "当前地形不适用"
	elif not offer.affordable:
		blocked = "可用材料不足"
	var note := "本区限装一台"
	if offer.kind == "biomass":
		note = "有机或海藻 %d步/份" % offer.fuel_ticks
	if offer.kind == "solar" and blocked.is_empty():
		panel._button(70, 121, 137, "选址安装 · 无需接线", panel.layout_requested.emit.bind("solar", offer))
	else:
		panel._text(70, 136, 140, note if blocked.is_empty() else blocked,
			panel.DIM if blocked.is_empty() else panel.ALERT)
	var fixed := "附场安装预览" if offer.kind == "solar" else "安装预览"
	panel._button(215, 121, 86, fixed, _review.bind(offer), true, blocked.is_empty())
	return _status(grid)
