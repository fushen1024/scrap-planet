extends RefCounted

## 集运站与普通场之间仅有一条固定线路。拆除前复核上一次绘制的报价。
const Station := preload("res://core/field_station.gd")
const ROSE := Color("ff9db4")
const STRIP := Color("233d51")
var active := false
var pending := {}
var _place := Vector2i(-1, -1)


func open() -> void:
	close()
	active = true


func close() -> void:
	active = false
	pending = {}
	_place = Vector2i(-1, -1)


func refresh(view: Dictionary) -> bool:
	if not active:
		return false
	var row: Dictionary = view.get("field_station", {})
	if row.is_empty():
		close()
		return true
	var here := Vector2i(row.world_seed, row.level_id)
	if _place.x >= 0 and _place != here:
		close()
		return true
	_place = here
	if not pending.is_empty() and pending != row.get("remove_quote", {}):
		pending = {}
		return true
	return false


static func rejection(code: StringName) -> String:
	match code:
		&"out_of_range": return "靠近站点下方交接口，避开障碍"
		&"wet_only": return "水域专属废品请交水域站"
		&"empty_cargo": return "货舱空，先收集普通废品"
		&"output_full": return "余位不足，等专线运走存货"
		&"insufficient_coins": return "余额不足，可改选近处空地"
		_: return "条件已变化，请重新核对"


func _review(quote: Dictionary) -> void:
	pending = quote.duplicate(true)


func _remove(panel) -> void:
	var quote := pending
	pending = {}
	if not quote.is_empty():
		panel._send("field_station", quote)


static func _plan(panel, row: Dictionary) -> String:
	panel._text(76, 48, 222, "%02d 区 · 野外集运站" % row.level_id, ROSE)
	panel._text(76, 66, 222, "清扫机和你都能就近交货，专线运回普通场", panel.LIGHT, false, 10)
	panel.draw_rect(Rect2(10, 79, 291, 34), STRIP)
	panel._text(12, 93, 285, "建站 %d 币   +   专线每格 %d 币" % [Station.BASE_PRICE, Station.A.PRICE_PER_CELL], panel.GOLD, true)
	panel._text(12, 107, 285, "暂存 %d 格  ·  每包最多 %d 格  ·  每区限建一座" % [Station.INPUT_LIMIT, Station.A.PACKET], panel.LIGHT, true, 10)
	panel._text(10, 136, 176, "选址看总价 · 拆除不退费", panel.DIM, true, 10)
	panel._button(188, 121, 113, "选址 3×3 >", panel.layout_requested.emit.bind("field_station", 0), row.supported, row.supported)
	return "可先预览，确认建站才扣费" if row.supported else "本区暂不可建站"


static func _line(panel, row: Dictionary) -> void:
	var ink: Color = panel.ALERT if row.blocked else panel.GOLD
	var detail := "等待交货" if row.enabled else "暂停发车"
	if row.blocked:
		detail = "待卸 %d 格 · 普通场满" % row.count
	elif row.count > 0:
		detail = "在途 %d 格 · 余 %.1f 秒" % [row.count, float(row.remaining) / Simulation.STEPS_PER_SECOND]
	elif row.enabled and row.used > 0:
		detail = "准备发车"
	panel.draw_rect(Rect2(10, 75, 291, 23), STRIP)
	panel._text(12, 90, 38, "站口", ROSE, true, 10)
	panel._text(113, 90, 44, "普通场", panel.MINT, true, 10)
	panel.draw_rect(Rect2(48, 86, 62, 2), panel.DIM.darkened(0.3))
	for i in 4:
		panel.draw_rect(Rect2(110 - i, 86 - i, 1, 2 + 2 * i), panel.MINT)
	if row.count > 0:
		var progress := clampf(1.0 - float(row.remaining) / maxi(1, row.ticks), 0, 1)
		panel._icon(panel.BOX_ICON, 43 + roundi(progress * 54), 79, 15)
	panel._text(158, 90, 141, detail, ink if row.count > 0 else panel.DIM, true, 10)


func paint(panel) -> String:
	var row: Dictionary = panel.data.field_station
	panel.draw_texture_rect(panel.HUB_ICON, Rect2(13, 38, 54, 33), false)
	if not row.installed:
		return _plan(panel, row)
	var port: Vector2 = row.port
	panel._text(73, 48, 229, "%02d 区 · 集运站   站口 (%d,%d)" % [row.level_id, int(port.x), int(port.y)], ROSE)
	var mode := "运行中" if row.enabled else "已停发"
	panel._text(73, 65, 229, "暂存 %d/%d 格  ·  专线 %d 格  ·  %s" % [row.used, row.capacity, row.cells, mode], panel.LIGHT, false, 10)
	_line(panel, row)
	if not pending.is_empty():
		panel._text(10, 113, 291, "拆除集运站及专线？建站费和线路费均不退还", panel.ALERT, true, 10)
		panel._button(10, 122, 140, "取消", _review.bind({}))
		panel._button(160, 122, 141, "确认拆除", _remove.bind(panel))
		return "重新建站时需按新址付费"
	var advice := "清扫机就近交货 · 满仓时改回普通场"
	if row.blocked:
		advice = "货物保留在终点，检查普通场出料与供电"
	elif not row.enabled:
		advice = "清扫机改回普通场 · 在途货包继续配送"
	elif row.within_range:
		advice = "已到站口 · 你和清扫机均可交普通货"
	panel._text(10, 113, 291, advice, panel.ALERT if row.blocked else panel.LIGHT, true, 10)
	var ready: bool = not row.unload_quote.is_empty()
	panel._button(10, 122, 84, "交普通货", panel._send.bind("field_station", row.unload_quote), ready, ready)
	panel._button(100, 122, 64, "暂停" if row.enabled else "恢复",
		panel._send.bind("field_station", row.toggle_quote), not row.enabled, not row.toggle_quote.is_empty())
	panel._button(170, 122, 62, "迁址 >", panel.layout_requested.emit.bind("field_station", "move"), false, row.can_move)
	panel._button(238, 122, 63, "拆除 >", _review.bind(row.remove_quote), false, not row.remove_quote.is_empty())
	if not row.can_move:
		return "站内和在途货物清空后可迁址或拆除"
	if not ready:
		return rejection(row.unload_reason)
	return "迁址只收新专线全价，旧线不退"
