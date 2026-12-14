extends RefCounted

## 水面机有自己的泊口、作业状态和机舱。这里只保存还没付款的选择。
const R := preload("res://data/industry_rules.gd")
const BOAT := preload("res://assets/equipment/water_skimmer.png")
const ROTOR := preload("res://assets/materials/precision_rotor.png")
const DEEP_BLUE := Color("8cd8ff")
const RAIL := Color("354f65")
var upgrading := false
var deep_grade := -1
var active := false
var grade := -1
var pending := {}
var _place := Vector2i(-1, -1)


func open() -> void:
	close()
	active = true


func close() -> void:
	active = false
	upgrading = false
	deep_grade = -1
	grade = -1
	pending = {}
	_place = Vector2i(-1, -1)


static func _key(i: int, deep := false) -> String:
	return ("precision_rotor/%d" if deep else "casing/%d") % i


func request(row: Dictionary) -> Dictionary:
	if not active or row.is_empty():
		return {}
	if upgrading:
		if row.upgrade_reason != &"ok":
			return {}
		var chosen_rotor := _available(row.rotors, true)
		return {"action": "upgrade", "rotor": _key(chosen_rotor, true)} if chosen_rotor >= 0 else {}
	if row.installed or row.build_reason != &"ok":
		return {}
	var chosen := _available(row.casings)
	if chosen < 0:
		return {}
	return {"action": "build", "casing": _key(chosen)}


func _available(stock: Dictionary, deep := false) -> int:
	var chosen := deep_grade if deep else grade
	if chosen >= 0 and stock.get(_key(chosen, deep), 0) > 0:
		return chosen
	for i in R.GRADES.size():
		if stock.get(_key(i, deep), 0) > 0:
			return i
	return -1


func refresh(view: Dictionary) -> bool:
	if not active:
		return false
	var row: Dictionary = view.get("skimmer", {})
	if row.is_empty():
		close()
		return true
	var key := Vector2i(row.world_seed, row.level_id)
	if _place.x >= 0 and key != _place:
		close()
		return true
	_place = key
	var was := grade
	grade = row.grade if row.installed else _available(row.casings)
	var former := deep_grade
	if upgrading and (row.upgraded or not row.installed):
		# 成功时 _confirm 已清空原单；不得用旧单覆盖新机体状态。
		var stale := not pending.is_empty()
		_leave_refit()
		return stale
	if upgrading:
		deep_grade = _available(row.rotors, true)
	if (not pending.is_empty() and pending != view.get("skimmer_order", {})) \
			or (was >= 0 and grade != was) or (former >= 0 and deep_grade != former):
		pending = {}
		return true
	return false


static func rejection(code: StringName, deep := false) -> String:
	match code:
		&"wrong_region": return "请回 01 区西岸水域站"
		&"needs_float": return "先到水域装备安装浮航模块"
		&"out_of_range": return "请在首区靠近西岸水域站"
		&"insufficient_products": return "请先制造精密转子" if deep else "先到制造制壳 · 金属1 塑料2"
		&"not_built": return "请先建造水面机"
		&"already_upgraded": return "潜航改装已完成"
		&"needs_dive": return "先为主机安装潜水模块"
		&"not_idle": return "召回待命 · 等空舱靠泊再改装"
		&"already_built": return "首区水面机已建成"
		_: return "条件已变化，请重新核对"


func _enter_refit() -> void:
	upgrading = true


func _leave_refit() -> void:
	upgrading = false
	deep_grade = -1
	pending = {}


func _select(i: int) -> void:
	if upgrading:
		deep_grade = i
	else:
		grade = i


func _review(order: Dictionary) -> void:
	pending = order.duplicate(true)


func _cancel() -> void:
	pending = {}


func _confirm(panel) -> void:
	if not active or pending.is_empty():
		return
	var order := pending
	pending = {}
	panel._send("skimmer", order)


func _assembly(panel, row: Dictionary) -> String:
	var order: Dictionary = panel.data.get("skimmer_order", {})
	panel._text(64, 46, 236, "首区西岸 · 水面清扫机", panel.MINT, true)
	panel._text(64, 64, 236, "每趟 1 件 · 送水域站 · 不潜水", panel.LIGHT, true, 10)
	if not pending.is_empty():
		panel._text(10, 87, 292, "扣%s防水外壳 ×1 · 不扣币" % R.GRADES[grade], panel.GOLD, true)
		panel._text(10, 107, 292, "西岸泊口下水 · 建成后待命", panel.LIGHT, true)
		panel._button(10, 122, 141, "取消", _cancel)
		panel._button(161, 122, 140, "确认建造", _confirm.bind(panel), true)
		return "机体与主机独立 · 仅作业水面"
	panel._text(9, 82, 294, "需浮航与防水外壳 ×1 · 仅列可用数", panel.DIM, true, 10)
	for i in R.GRADES.size():
		var count: int = row.casings.get(_key(i), 0)
		panel._button(10 + 59 * i, 89, 55, "%s %d" % [R.GRADES[i], count], _select.bind(i), grade == i, count > 0)
	var label := "首区近岸核对造价"
	if not order.is_empty():
		label = "%d 步/格 · 拾取 %d 步" % [order.edge_ticks, order.pick_ticks]
	panel._text(9, 137, 186, label, panel.GOLD, true, 10)
	panel._button(200, 122, 100, "预览建造", _review.bind(order), not order.is_empty(), not order.is_empty())
	return rejection(row.build_reason) if order.is_empty() else "西岸泊口下水 · 首区限一台"


func _refit(panel, row: Dictionary) -> String:
	var order: Dictionary = panel.data.get("skimmer_order", {})
	panel._icon(ROTOR, 16, 35, 38)
	panel._text(64, 46, 236, "西岸泊口 · 潜航改装", panel.MINT, true)
	panel._text(64, 64, 236, "先清浅水 · 沉船残骸每件占 3 格", panel.LIGHT, true, 10)
	if not pending.is_empty():
		panel._text(10, 87, 292, "扣%s精密转子 ×1 · 不扣币" % R.GRADES[deep_grade], panel.GOLD, true)
		panel._text(10, 107, 292, "浅水仍用%s外壳 · 改装后待命" % R.GRADES[row.grade], panel.LIGHT, true, 10)
		panel._button(10, 122, 141, "取消", _cancel)
		panel._button(161, 122, 140, "确认改装", _confirm.bind(panel), true)
		return "深水航次 · 每格 %d 步 · 拾取 %d 步" % [pending.edge_ticks, pending.pick_ticks]
	panel._text(9, 82, 294, "需主机潜水与精密转子 ×1 · 仅列可用数", panel.DIM, true, 10)
	for i in R.GRADES.size():
		var count: int = row.rotors.get(_key(i, true), 0)
		panel._button(10 + 59 * i, 89, 55, "%s %d" % [R.GRADES[i], count], _select.bind(i), deep_grade == i, count > 0)
	panel._button(10, 122, 141, "回水面机", _leave_refit)
	panel._button(161, 122, 140, "核对改装", _review.bind(order), not order.is_empty(), not order.is_empty())
	if order.is_empty():
		return rejection(row.upgrade_reason, true)
	return "深水航次 · 每格 %d 步 · 拾取 %d 步" % [order.edge_ticks, order.pick_ticks]


static func _activity(row: Dictionary) -> String:
	match row.phase:
		"outbound": return "驶向目标"
		"picking": return "拾取中"
		"returning": return "返航" if row.working else "召回中"
		"blocked": return "靠泊等仓位"
		_:
			if not row.working:
				return "待命"
			if row.remaining > 0 or (row.upgraded and row.deep_remaining > 0):
				return "寻物"
			return "水域已清" if row.deep_remaining == 0 else "浅水已清"


func voyage(row: Dictionary) -> String:
	# 深水航次途经河面：实际所在水层决定船的形态，不以安装或目标深度代替。
	return ("潜航" if row.submerged else "水面") + " · " + _activity(row)


func rates(row: Dictionary) -> Vector2i:
	if row.target_deep:
		return Vector2i(row.deep_edge_ticks, row.deep_pick_ticks)
	return Vector2i(row.edge_ticks, row.pick_ticks)


func _rate_summary(row: Dictionary) -> String:
	# 待命时还没有目标，预告下一趟的作业层。返航时仍按原航次计速。
	if row.phase == "idle" and row.remaining == 0:
		if row.deep_remaining == 0:
			return "水域已清"
		if not row.upgraded:
			return "深水需潜航改装"
		return "深水 %d步/格 · 拾取%d步" % [row.deep_edge_ticks, row.deep_pick_ticks]
	var speed := rates(row)
	var job := "深水" if row.target_deep else "浅水"
	return "%s %d步/格 · 拾取%d步" % [job, speed.x, speed.y]


func hold(row: Dictionary) -> String:
	if row.cargo.is_empty():
		return "空舱"
	var item: Dictionary = WorldState.Water.GOODS[row.cargo.keys()[0]]
	return "%s ×1 (%d格)" % [item.display_name, item.units]


func station_status(station: Dictionary, grid: Dictionary) -> String:
	if station.blocked:
		return "等出料位"
	if station.remaining > 0:
		return "停电" if grid.efficiency <= 0 else "余 %d 步" % station.remaining
	if station.used > 0 and station.input == 0:
		return "可领取"
	return "待加工" if station.input else "待料"


## 三条轨道分别表示当前批次的加工进度、已占入料格与已占成品格。
## 满站和余位不足都是阻塞，不能把尚在船上的货计入入料。
func _meter(panel, x: int, label: String, fraction: float, tint: Color) -> void:
	panel._text(x, 106, 89, label, tint, true, 10)
	panel.draw_rect(Rect2(x, 111, 89, 3), RAIL)
	var fill := floori(89 * clampf(fraction, 0.0, 1.0))
	if fill > 0:
		panel.draw_rect(Rect2(x, 111, fill, 3), tint)


func _station(panel, station: Dictionary, waiting: bool) -> void:
	var grid: Dictionary = panel.data.power
	var stalled: bool = station.blocked or (station.remaining > 0 and grid.efficiency <= 0)
	var progress := 0.0
	if station.remaining > 0:
		progress = 1.0 - float(station.remaining) / station.duration
	_meter(panel, 10, "水域站 " + station_status(station, grid), progress, panel.GOLD if stalled else panel.MINT)
	_meter(panel, 109, "入料 %d/%d 格" % [station.input, station.limit], float(station.input) / station.limit,
		panel.GOLD if waiting or station.input == station.limit else DEEP_BLUE)
	_meter(panel, 212, "出料 %d/%d" % [station.used, station.capacity], float(station.used) / station.capacity,
		panel.GOLD if station.blocked or station.used == station.capacity else panel.MINT)


func _guidance(row: Dictionary, station: Dictionary, grid: Dictionary) -> String:
	if row.level_id != 1:
		return "机体驻守西岸 · 回首区可操作"
	if station.blocked or station.used == station.capacity:
		return "出料空间不足 · 去水域站收取"
	if station.remaining > 0 and grid.efficiency <= 0:
		return "水域站停电 · 回收页检查电网"
	if row.phase == "blocked":
		return "余货留舱 · 等水域站腾位"
	if row.phase == "returning" and not row.working:
		return "不再接新目标 · 返航后待命"
	if row.phase == "idle":
		if station.used > 0:
			return "已有成品 · 去水域站收取"
		if row.remaining == 0 and row.deep_remaining == 0:
			return "西岸已清 · 等待加工" if station.input else "西岸水域已清理完毕"
		if row.remaining == 0 and not row.upgraded:
			return "浅水已清 · 潜航改装可捞残骸"
		if not row.working:
			return "开始作业 · 优先清理浅水" if row.remaining > 0 else "开始作业 · 打捞深水残骸"
	return "送站后仍需加工 · 不直接入库"


func paint(panel) -> String:
	var row: Dictionary = panel.data.skimmer
	if upgrading:
		return _refit(panel, row)
	panel.draw_texture_rect(BOAT, Rect2(13, 35, 44, 35), false, Color("85d4ff") if row.submerged else Color.WHITE)
	if not row.installed:
		return _assembly(panel, row)
	var station: Dictionary = panel.data.water.station
	var pos: Vector2 = row.position
	var tint: Color = DEEP_BLUE if row.submerged else panel.MINT
	panel._text(63, 46, 164, "%s艇 · %s" % [R.GRADES[row.grade], voyage(row)],
		panel.GOLD if row.phase == "blocked" else tint)
	panel._text(228, 46, 73, "(%.1f,%.1f)" % [pos.x, pos.y], panel.DIM, true, 10)
	var part: String = "%s转子" % R.GRADES[row.deep_grade] if row.upgraded else "需改装"
	panel._text(63, 63, 77, "浅水余 %d 件" % row.remaining, panel.MINT, false, 10)
	panel._text(146, 63, 78, "深水余 %d 件" % row.deep_remaining, DEEP_BLUE, false, 10)
	panel._text(228, 63, 73, part, panel.LIGHT, true, 10)
	panel.draw_rect(Rect2(10, 71, 291, 19), panel.DARK)
	panel._text(15, 84, 137, "机舱 " + hold(row), panel.DIM if row.cargo.is_empty() else panel.GOLD, false, 10)
	panel._text(153, 84, 145, _rate_summary(row), panel.LIGHT, true, 10)
	_station(panel, station, row.phase == "blocked")
	panel._button(10, 122, 89, "水域站 >", panel._select_tab.bind(9))
	panel._button(104, 122, 98, "已改装" if row.upgraded else "潜航改装", _enter_refit, false, not row.upgraded)
	panel._button(207, 122, 94, "召回待命" if row.working else "开始作业",
		panel._send.bind("skimmer", row.working_quote), not row.working, not row.working_quote.is_empty())
	return _guidance(row, station, panel.data.power)
