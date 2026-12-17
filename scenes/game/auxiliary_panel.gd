extends RefCounted

## 一区一台。只提交绘制时的报价；接线、拆线和整台拆除各自确认。
const R := preload("res://data/industry_rules.gd")
const BOUND_HINT := "先到辅助台停发，等货送达再拆线"
const MACHINE := preload("res://assets/industry/advanced_recovery_plant.png")
var active := false
var grade := -1
var routing := false
var pending := {}
var removing := false
var retire_review := {}
var _place := Vector2i(-1, -1)


func open() -> void:
	close()
	active = true


func close() -> void:
	active = false
	_leave_route()
	retire_review = {}
	grade = -1
	_place = Vector2i(-1, -1)


static func _kit(index: int) -> String:
	return "factory_kit/%d" % index


func refresh(view: Dictionary) -> bool:
	if not active:
		return false
	var row: Dictionary = view.get("auxiliary", {})
	if row.is_empty():
		close()
		return true
	var key := Vector2i(row.world_seed, row.level_id)
	if _place.x >= 0 and key != _place:
		close()
		return true
	_place = key
	if not retire_review.is_empty() and retire_review != row.get("retire_quote", {}):
		_cancel_retire()
		return true
	if routing:
		var link: Dictionary = row.get("link", {})
		if not row.installed or link.is_empty():
			_leave_route()
			return true
		if not pending.is_empty() and pending != (link.remove_quote if removing else link.quote):
			_cancel()
			return true
	if row.installed:
		grade = -1
	elif grade >= 0 and row.kits.get(_kit(grade), 0) <= 0:
		grade = -1
		return true
	elif grade < 0:
		for i in R.GRADES.size():
			if row.kits.get(_kit(i), 0) > 0:
				grade = i
				break
	return false


static func rejection(code: StringName) -> String:
	match code:
		&"out_of_range": return "请靠近台前交料口，避开障碍"
		&"wet_only": return "水域专属废品请交水域站"
		&"empty_cargo": return "货舱空，靠近普通废品收集"
		&"empty_output": return "本台还没有产出"
		&"output_full": return "空间不足，先腾出仓位"
		&"insufficient_materials": return "没有可用套件"
		_: return "条件已变化，请重新核对"


func _assembly(panel, row: Dictionary) -> String:
	panel._text(72, 48, 226, "%02d 区 · 辅助通用处理台" % row.level_id, panel.MINT, true)
	panel._text(72, 66, 226, "每区一台 · 普通废品 · 可接物流", panel.LIGHT, true, 10)
	panel._text(9, 83, 293, "制造台套件  ·  仅列可用数，确认建台扣 1 件", panel.DIM, true, 10)
	for i in R.GRADES.size():
		var count: int = row.kits.get(_kit(i), 0)
		panel._button(10 + 59 * i, 89, 55, "%s %d" % [R.GRADES[i], count], _select.bind(i), grade == i, count > 0)
	var ready: bool = row.supported and grade >= 0 and row.kits.get(_kit(grade), 0) > 0
	var cost := "用%s套件 ×1 · 不扣币" % R.GRADES[grade] if grade >= 0 else "先到制造 > 工业链制件"
	panel._text(10, 139, 188, cost, panel.GOLD, true, 10)
	panel._button(201, 124, 99, "选址 3×3 >", panel.layout_requested.emit.bind("auxiliary", _kit(grade)), ready, ready)
	return "建好后可接本区普通场" if row.supported else "请在可建台的陆地区域操作"


func _select(i: int) -> void:
	grade = i


static func _status(row: Dictionary, power: Dictionary) -> String:
	if row.blocked or row.used >= row.capacity:
		return "出料空间不足 · 请先收取"
	if row.remaining <= 0:
		return "准备加工" if row.input > 0 else "等候交料 · 满电 %d 步" % row.duration
	if power.efficiency <= 0.0:
		return "停电 · 保留剩余 %d 步" % row.remaining
	return "效率 %d%% · 余 %d / %d 步" % [floori(100 * power.efficiency), row.remaining, row.duration]


func _open_route() -> void:
	routing = true


func _cancel() -> void:
	pending = {}
	removing = false


func _leave_route() -> void:
	_cancel()
	routing = false


func _review(quote: Dictionary, remove: bool) -> void:
	pending = quote.duplicate(true)
	removing = remove


func _submit(panel) -> void:
	var order := pending
	_cancel()
	if not order.is_empty():
		panel._send("auxiliary", order)


## 两条独立方向按剩余步数画包的位置。到站堵塞时保留末端的货物标记。
static func _lane(panel, y: int, packet: Dictionary, link: Dictionary, inbound: bool) -> void:
	var loaded: bool = packet.count > 0
	var ink: Color = panel.MINT if inbound else panel.GOLD
	var detail := "待发" if link.enabled else "暂停"
	if not link.connected:
		detail = "多余废品" if inbound else "回收材料"
	elif packet.blocked:
		ink = panel.ALERT
		detail = "待卸 %d · %s" % [packet.count, "入料满" if inbound else "出料满"]
	elif loaded:
		detail = "%d 在途 · 余 %d 步" % [packet.count, packet.remaining]
	panel.draw_rect(Rect2(10, y, 291, 22), Color("20364a"))
	panel._text(14, y + 15, 41, "普通场", panel.LIGHT, true, 10)
	panel._text(126, y + 15, 41, "辅助台", panel.LIGHT, true, 10)
	panel.draw_rect(Rect2(58, y + 10, 65, 2), ink.darkened(0.45))
	var tip := 123 if inbound else 57
	for i in 4:
		panel.draw_rect(Rect2(tip + (-i if inbound else i), y + 10 - i, 1, 2 + 2 * i), ink)
	if loaded:
		var part := clampf(1.0 - float(packet.remaining) / maxi(1, link.ticks), 0.0, 1.0)
		var x := 63 + roundi(51 * (part if inbound else 1.0 - part))
		panel.draw_rect(Rect2(x, y + 8, 6, 6), ink)
	panel._text(169, y + 15, 129, detail, ink if loaded or not link.connected else panel.DIM, true, 10)


static func move_hint(reason: StringName) -> String:
	match reason:
		&"ok": return "空台免费迁址 · 新线另付"
		&"output": return "迁址前先到台口领取出料"
		&"processing": return "迁址前请保持供电，等加工结束"
		&"connected": return BOUND_HINT
		_: return "正在交料或状态变化，请重试"


func _route(panel, row: Dictionary) -> String:
	var link: Dictionary = row.link
	var title := "未接线"
	if link.connected:
		title = "运行中" if link.enabled else "已暂停"
	panel._text(11, 47, 156, "%02d 区物流 · %s" % [row.level_id, title], panel.MINT)
	panel._text(162, 47, 140, "%d 格 · 单程 %d 步" % [link.cells, link.ticks] if link.cells > 0 else "路线不可达", panel.DIM, true, 10)
	_lane(panel, 53, link.feed, link, true)
	_lane(panel, 78, link.back, link, false)
	if not pending.is_empty():
		var question := "拆线不退费 · 再次接入需重新付费" if removing else "一次支付 %d 币 · 支付后余 %d 币" % [link.price, link.coins - link.price]
		panel._text(10, 115, 291, question, panel.ALERT if removing else panel.GOLD, true, 10)
		panel._button(10, 122, 140, "取消", _cancel)
		panel._button(160, 122, 141, "确认拆线" if removing else "确认接线", _submit.bind(panel), not removing)
		return "拆线后仍可手动交领" if removing else "仅分未预留废品 · 产物回普通场"
	var ready: bool = not link.quote.is_empty()
	if not link.connected:
		var fee := "接线 %d 币 · 持有 %d 币" % [link.price, link.coins]
		if link.cells <= 0:
			fee = "本区普通场与辅助台之间没有可用路线"
		elif link.coins < link.price:
			fee += " · 还差 %d 币" % (link.price - link.coins)
		panel._text(10, 115, 291, fee, panel.GOLD, true, 10)
		var movable: bool = row.move_reason == &"ok"
		panel._button(10, 122, 92, "回辅助台", _leave_route)
		panel._button(109, 122, 92, "迁址 >", panel.layout_requested.emit.bind("auxiliary", "move"), false, movable)
		panel._button(208, 122, 93, "核对接线 >", _review.bind(link.quote, false), ready, ready)
		return move_hint(row.move_reason)
	var can_remove: bool = not link.remove_quote.is_empty()
	var advice := "暂停只停发车 · 在途货物继续送达"
	if link.back.blocked:
		advice = "普通场出料位不足 · 请领取普通场出料"
	elif link.feed.blocked:
		advice = "辅助台入料位不足 · 请检查供电和出料"
	panel._text(10, 115, 291, advice, panel.LIGHT, true, 10)
	panel._button(10, 122, 92, "回辅助台", _leave_route)
	panel._button(109, 122, 92, "暂停" if link.enabled else "恢复", panel._send.bind("auxiliary", link.quote), not link.enabled, ready)
	panel._button(208, 122, 93, "拆线 >", _review.bind(link.remove_quote, true), false, can_remove)
	return "迁址先拆线 · 不退费" if can_remove else "在途货物全部送达后才能拆线"


static func _retire_hint(reason: StringName) -> String:
	match reason:
		&"connected": return "拆台前须拆除专线"
		&"output": return "拆台前先领完出料"
		&"processing": return "拆台前请保持供电，等加工结束"
		&"reserved": return "交料完成后才可拆台"
		&"manual_locked": return "仅当前游戏可以拆台"
		_: return ""


func _review_retire(quote: Dictionary) -> void:
	retire_review = quote.duplicate(true)


func _cancel_retire() -> void:
	retire_review = {}


func _submit_retire(panel) -> void:
	var quote := retire_review
	_cancel_retire()
	if not quote.is_empty():
		panel._send("auxiliary", quote)


func _retirement(panel) -> String:
	panel._text(10, 68, 291, "拆除本区辅助台？", panel.ALERT, true)
	panel._text(10, 97, 291, "不返套件，不退币料", panel.GOLD, true)
	panel._button(10, 122, 140, "取消", _cancel_retire)
	panel._button(160, 122, 141, "确认拆台", _submit_retire.bind(panel))
	return "此操作不是拆线"


func paint(panel) -> String:
	var row: Dictionary = panel.data.auxiliary
	if not retire_review.is_empty():
		return _retirement(panel)
	if routing and not row.get("link", {}).is_empty():
		return _route(panel, row)
	panel.draw_texture_rect(MACHINE, Rect2(13, 39, 54, 33), false)
	if not row.installed:
		return _assembly(panel, row)
	var mouth: Vector2 = row.port
	var grade_name: String = R.GRADES[int(row.kit.get_slice("/", 1))]
	panel._text(71, 48, 232, "%02d 区 · 辅助台   台口 (%d,%d)" % [row.level_id, int(mouth.x), int(mouth.y)], panel.MINT, true)
	panel._text(71, 65, 232, "入料 %d/%d 格 · %s" % [row.input, row.limit, _status(row, panel.data.power)],
		panel.GOLD if row.blocked else panel.LIGHT, true, 10)
	panel.draw_rect(Rect2(73, 72, 225, 4), panel.DARK)
	if row.remaining > 0:
		panel.draw_rect(Rect2(73, 72, floori(225 * (1.0 - float(row.remaining) / row.duration)), 4), panel.MINT)
	panel._text(12, 94, 91, "出料 %d/%d" % [row.used, row.capacity], panel.GOLD)
	for i in 3:
		panel._icon(panel.MATERIALS[i], 95 + i * 70, 81, 16)
		panel._text(112 + i * 70, 94, 49, "%s %d" % [R.NAMES[i], row.output.get(R.MATERIALS[i], 0)], panel.LIGHT, false, 10)
	var access := "已到台口" if row.within_range else "需靠近台口"
	var link: Dictionary = row.get("link", {})
	var connected: bool = link.get("connected", false)
	var mode := "手动交领"
	if connected:
		mode = "自动往返" if link.enabled else "物流暂停"
		if link.feed.blocked or link.back.blocked:
			mode = "物流待卸"
	panel._text(10, 113, 292, "%s · %s套件 · 每批 %d 格 · %s" % [access, grade_name, row.batch, mode], panel.DIM, true, 10)
	panel._button(10, 122, 73, "交普通货", panel._send.bind("auxiliary", row.unload_quote),
		not row.unload_quote.is_empty(), not row.unload_quote.is_empty())
	panel._button(88, 122, 74, "物流 >" if connected else "接线/迁址 >", _open_route, connected, not link.is_empty())
	panel._button(167, 122, 70, "领取出料", panel._send.bind("auxiliary", row.collect_quote),
		not row.collect_quote.is_empty(), not row.collect_quote.is_empty())
	var quote: Dictionary = row.get("retire_quote", {})
	panel._button(242, 122, 59, "拆台 >", _review_retire.bind(quote), false, not quote.is_empty())
	if not row.within_range:
		return rejection(&"out_of_range")
	if row.unload_reason == &"wet_only":
		return rejection(row.unload_reason)
	if row.used > 0 and row.collect_quote.is_empty():
		return rejection(row.collect_reason)
	if row.unload_reason == &"output_full":
		return "入料已满，请等加工腾位"
	var retire_hint := _retire_hint(row.get("retire_reason", &"unknown_entity"))
	return "水域专属废品仍须送水域站" if retire_hint.is_empty() else retire_hint
