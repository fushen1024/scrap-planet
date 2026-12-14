extends RefCounted

## 工坊只保留草稿和可撤销的断线确认。站址与接线均在地图按原报价确认。
const R := preload("res://data/industry_rules.gd")
const STATION := preload("res://assets/industry/renewable_refiner.png")
var active := false
var grade := -1
var keep := 0
var enabled := false
var depot := 0
var pending := {}
var _place := Vector2i(-1, -1)
var _baseline := {}


func open() -> void:
	close()
	active = true


func close() -> void:
	active = false
	grade = -1
	keep = 0
	enabled = false
	depot = 0
	pending = {}
	_baseline = {}
	_place = Vector2i(-1, -1)


static func _kit(i: int) -> String:
	return "factory_kit/%d" % i


func refresh(view: Dictionary) -> bool:
	if not active:
		return false
	var row: Dictionary = view.refinery
	var key := Vector2i(row.world_seed, row.level_id)
	if _place.x >= 0 and key != _place:
		close()
		return true
	_place = key
	if not row.installed:
		if grade >= 0 and not row.kits.has(_kit(grade)):
			grade = -1
			return true
		if grade < 0:
			for i in R.GRADES.size():
				if row.kits.get(_kit(i), 0) > 0:
					grade = i
					break
		return false
	var state := {"enabled": row.enabled, "keep": row.keep}
	if state != _baseline:
		_baseline = state
		enabled = row.enabled
		keep = row.keep
	depot = row.route.index if not row.route.is_empty() else clampi(depot, 0, maxi(0, view.depots.size() - 1))
	if not pending.is_empty() and pending != row.disconnect_quote:
		pending = {}
		return true
	return false


static func rejection(code: StringName) -> String:
	match code:
		&"insufficient_coins": return "星际币不足"
		&"output_full": return "树脂库存已满，先消耗再领"
		&"depot_busy": return "仓包未到，暂不能断线"
		&"insufficient_materials": return "没有可用套件"
		&"unchanged": return "设置未改变"
		_: return "条件有变化，请重新核对"


func _assembly(panel, row: Dictionary) -> String:
	panel.draw_texture_rect(STATION, Rect2(13, 36, 54, 38), false)
	panel._text(71, 48, 229, "%02d 区 · 精炼站 · 每区一座" % row.level_id, panel.MINT, true)
	panel._text(71, 66, 229, "3 纤维 → 3 树脂 · 满电 %d 步" % row.period_ticks, panel.LIGHT, true, 10)
	panel._text(9, 83, 293, "制造台套件  ·  仅列可用数，确认建站扣 1 件", panel.DIM, true, 10)
	for i in R.GRADES.size():
		var count: int = row.kits.get(_kit(i), 0)
		panel._button(10 + 59 * i, 89, 55, "%s %d" % [R.GRADES[i], count], _select.bind(i), grade == i, count > 0)
	var ready: bool = row.supported and grade >= 0 and row.kits.get(_kit(grade), 0) > 0
	var cost := "用%s套件 ×1 · 不扣币" % R.GRADES[grade] if grade >= 0 else "先到制造 > 工业链制件"
	panel._text(10, 139, 188, cost, panel.GOLD, true, 10)
	panel._button(201, 124, 99, "选址 3×3 >", panel.layout_requested.emit.bind("refinery", _kit(grade)), ready, ready)
	return "建好默认停机，仓库接线另付" if row.supported else "请在可建站的陆地操作"


func _select(i: int) -> void:
	grade = i


func _adjust(amount: int) -> void:
	keep = clampi(keep + amount, 0, 99)


func _apply(panel, row: Dictionary) -> void:
	panel._send("set_refinery", {"world_seed": row.world_seed, "level_id": row.level_id,
		"enabled": enabled, "keep": keep})


func _disconnect(panel, order: Dictionary) -> void:
	if pending.is_empty():
		pending = order.duplicate(true)
	else:
		var bid := pending
		pending = {}
		panel._send("disconnect_refinery", bid)


static func _status(row: Dictionary, power: Dictionary) -> String:
	if not row.enabled:
		return "停机" if row.job.is_empty() else "停机 · 保留在制"
	if row.reason == &"output_full":
		return "出料箱满"
	if row.reason == &"insufficient_materials":
		return "等料 · 留 %d" % row.keep
	if power.efficiency <= 0.0:
		return "等电"
	if row.job.is_empty():
		return "就绪"
	return "余 %d 步 · %d%% 供电" % [row.job.remaining, floori(power.efficiency * 100.0)]


static func _line(row: Dictionary, depots: Array, selected: int) -> String:
	if row.route.is_empty():
		if depots.is_empty():
			return "未接仓 · 可手领，或到「自动 / 物流」建仓"
		var pos: Vector2 = depots[selected].pos
		return "未接仓 · 仓 %d (%d,%d) · 每格 1 币" % [selected + 1, int(pos.x), int(pos.y)]
	var state := "等待发货"
	if row.blocked:
		state = "到仓待收 · 需 3 空位"
	elif row.packet > 0:
		state = "在途 %d 份 · 余 %d 步" % [row.packet, row.remaining]
	return "仓 %d · %d 格 · %s" % [row.route.index + 1, row.route.length, state]


func _controls(panel, row: Dictionary) -> void:
	panel._button(9, 94, 29, "-10", _adjust.bind(-10), false, keep > 0)
	panel._button(41, 94, 27, "-", _adjust.bind(-1), false, keep > 0)
	panel._text(69, 109, 49, "留 %d" % keep, panel.GOLD, true)
	panel._button(119, 94, 27, "+", _adjust.bind(1), false, keep < 99)
	panel._button(149, 94, 31, "+10", _adjust.bind(10), false, keep < 99)
	panel._button(183, 94, 53, "开" if enabled else "关", func(): enabled = not enabled, enabled)
	var dirty: bool = enabled != row.enabled or keep != row.keep
	panel._button(240, 94, 61, "应用", _apply.bind(panel, row), dirty, dirty)


func paint(panel) -> String:
	var row: Dictionary = panel.data.refinery
	if not row.installed:
		return _assembly(panel, row)
	var eco: Dictionary = panel.data.ecology
	var depots: Array = panel.data.depots
	var linked: bool = not row.route.is_empty()
	var pick: bool = not row.collect_quote.is_empty()
	panel.draw_texture_rect(STATION, Rect2(11, 34, 41, 29), false)
	panel._text(54, 46, 247, "%02d 区 · 精炼站 · %s" % [row.level_id, _status(row, panel.data.power)], panel.MINT, true)
	panel._text(53, 65, 248, "纤维 %d · 在制 %d · 箱 %d/%d · 库存树脂 %d" % [
		eco.plant_fiber, row.input, row.output, row.limit, eco.bio_resin], panel.LIGHT, true, 10)
	panel._text(10, 84, 292, _line(row, depots, depot), panel.ALERT if row.blocked else panel.GOLD, true, 10)
	if not pending.is_empty():
		panel._text(9, 109, 292, "断开仓 %d，不退 %d 币。重接需再付费。" % [
			depot + 1, row.route.price], panel.ALERT, true)
		panel._button(10, 124, 90, "取消", func(): pending = {})
		panel._button(200, 124, 101, "确认断线", _disconnect.bind(panel, pending), true)
		return "断线后需手动领取出料"
	_controls(panel, row)
	panel._button(9, 124, 91, "手领 %d 树脂" % row.output, panel._send.bind("collect_refinery", row.collect_quote), pick, pick)
	panel._button(105, 124, 91, "仓 %d / %d >" % [depot + 1, depots.size()] if not depots.is_empty() else "未建仓",
		func(): depot = (depot + 1) % depots.size(), false, not linked and depots.size() > 1)
	if linked:
		panel._button(201, 124, 100, "断开专线" if row.packet == 0 else "待到仓", _disconnect.bind(panel, row.disconnect_quote),
			false, not row.disconnect_quote.is_empty())
	else:
		panel._button(201, 124, 100, "预览接线 >", panel.layout_requested.emit.bind("refinery_route", depot),
			not depots.is_empty(), not depots.is_empty())
	if row.output > 0 and not pick:
		return "库存空间不足，先消耗树脂"
	if enabled != row.enabled or keep != row.keep:
		return "应用后生效 · 保护纤维最低库存"
	return "停机保留在制，已接线仍发货" if linked else "满电每 %d 步，3 纤维炼 3 树脂" % row.period_ticks
