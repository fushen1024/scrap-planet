extends RefCounted

## 教学动画只画示意，不提交移动、拾取、卸货或造机。成就、能力和历史均来自当前存档。
const Collection := preload("res://data/collection_rules.gd")
const FIRST_COST := Collection.RECIPES[Collection.RECIPE_SWEEPER].cost
const SITE := preload("res://assets/logistics/placement_clear.png")
const Rules := preload("res://data/milestone_rules.gd")
const CATEGORIES := ["salvage", "mechanics", "industry", "ecology", "rebirth"]
const ICONS := [
	preload("res://assets/ui/capability_salvage.png"),
	preload("res://assets/ui/capability_mechanics.png"),
	preload("res://assets/ui/capability_industry.png"),
	preload("res://assets/ui/capability_ecology.png"),
	preload("res://assets/ui/capability_rebirth.png"),
]
const EARNED := preload("res://assets/ui/achievement_earned.png")
const LOCKED := preload("res://assets/ui/achievement_locked.png")
const STICK := preload("res://assets/ui/joystick_base.png")
const THUMB := preload("res://assets/ui/joystick_thumb.png")
const ROBOT := preload("res://assets/robot/collector_east.png")
const CAN := preload("res://assets/waste/crushed_can.png")
const UNLOAD := preload("res://assets/ui/unload_button_ready.png")
const FINISH := preload("res://assets/ui/unload_button_done.png")
const SAND := preload("res://assets/ground/sand_gravel.png")
const ROAD := preload("res://assets/ground/asphalt_plain.png")
const LESSONS := [
	["移动", "在左下方按住摇杆，朝废品拖动。", "拖得越远，移动越快。松手停止。"],
	["吸附", "靠近废品，它会自动进入货舱。", "满载仍能移动。点地图，普通货回场，水域货回水域站。"],
	["卸货", "靠近处理场，点亮起的右下角卸货键。", "等加工结束，到工坊 → 回收 → 全部收取。"],
	["造清扫机", "收取材料后，靠近处理场点右下角「造清扫机」。", "点可达的空地放置陆地清扫机。取消不扣材料。"],
]
const PER_PAGE := 3
var active := false
var page := "tutorial"
var step := 0
var category := 0
var sheet := 0
var elapsed := 0.0
var _opening := false


func open() -> void:
	close()
	active = true
	_opening = true


func close() -> void:
	active = false
	page = "tutorial"
	step = 0
	category = 0
	sheet = 0
	elapsed = 0.0
	_opening = false


func refresh(journal: Dictionary) -> void:
	if active and _opening:
		_opening = false
		if not journal.guide_enabled:
			_tab("abilities")


func _tab(name: String) -> void:
	page = name
	elapsed = 0.0


func _lesson(index: int) -> void:
	step = index
	_tab("tutorial")


func _toggle(panel, enabled: bool) -> void:
	panel._send("set_guide", {"world_seed": panel.data.journal.world_seed, "enabled": enabled})


func changed(enabled: bool) -> void:
	if enabled:
		_lesson(0)
	else:
		_tab("abilities")


func _advance(panel) -> void:
	if step < LESSONS.size() - 1:
		_lesson(step + 1)
	elif panel.data.journal.guide_enabled:
		_toggle(panel, false)
	else:
		_tab("abilities")


func _choose(index: int) -> void:
	category = index


func _turn(offset: int) -> void:
	sheet += offset


func paint(panel) -> void:
	var journal: Dictionary = panel.data.journal
	panel._button(9, 5, 68, "新手引导", _tab.bind("tutorial"), page == "tutorial")
	panel._button(82, 5, 68, "能力图", _tab.bind("abilities"), page == "abilities")
	panel._button(155, 5, 68, "成就", _tab.bind("achievements"), page == "achievements")
	panel._button(236, 5, 67, "回星球", close)
	panel.draw_rect(Rect2(6, 31, 300, 120), Color("192b3c"))
	if page == "tutorial":
		_tutorial(panel, journal)
		return
	if page == "abilities":
		_abilities(panel, journal)
	else:
		_achievements(panel, journal)
	panel._button(211, 156, 92, "继续游戏", panel.hide, true)


func _tutorial(panel, journal: Dictionary) -> void:
	var lesson: Array = LESSONS[step]
	var enabled: bool = journal.guide_enabled
	var state := "提示已开" if enabled else "仅回看 · 提示已关"
	panel._text(12, 48, 108, "%d / %d · %s" % [step + 1, LESSONS.size(), lesson[0]], panel.MINT, false, 12)
	panel._text(122, 48, 107, state, panel.DIM, true, 10)
	panel._button(233, 32, 68, "重播", _lesson.bind(step))
	_demonstrate(panel)
	panel._text(10, 124, 292, lesson[1], panel.LIGHT, true, 12)
	var alert: bool = not panel.notice.is_empty()
	panel._text(10, 143, 292, panel.notice if alert else lesson[2], panel.ALERT if alert else panel.DIM, true, 10)
	panel._button(9, 156, 92, "跳过引导" if enabled else "开启引导", _toggle.bind(panel, not enabled))
	panel._button(110, 156, 92, "上一步", _lesson.bind(step - 1), false, step > 0)
	panel._button(211, 156, 92, "下一步" if step < LESSONS.size() - 1 else "完成引导", _advance.bind(panel), true)


func _demonstrate(panel) -> void:
	var progress := smoothstep(0.0, 1.15, fmod(elapsed, 2.2))
	for row in 3:
		for col in 18:
			panel.draw_texture(ROAD if row == 1 else SAND, Vector2(12 + 16 * col, 58 + 16 * row))
	if step == 3:
		_sweeper(panel, progress)
		return
	panel.draw_texture(STICK, Vector2(18, 64))
	var travel := roundi(sin(progress * PI) * 10) if step == 0 else 0
	panel.draw_texture(THUMB, Vector2(28 + travel, 74))
	panel.draw_texture(panel.FACTORY, Vector2(202, 58))
	var start_x: int = [63, 117, 117][step]
	var end_x: int = [110, 117, 183][step]
	var robot := roundi(lerpf(start_x, end_x, progress))
	panel.draw_texture(ROBOT, Vector2(robot, 73))
	if step == 0:
		panel._text(53, 71, 74, "→", panel.DARK, true, 14)
		panel.draw_texture(CAN, Vector2(151, 77))
	elif step == 1:
		if progress < 0.95:
			panel.draw_texture(CAN, Vector2(roundi(lerpf(160, 130, progress)), 77))
		else:
			panel._text(133, 72, 47, "+1", panel.DARK, true, 12)
	else:
		panel.draw_texture(FINISH if progress > 0.98 else UNLOAD, Vector2(268, 74))
		if progress > 0.82:
			panel.draw_texture(CAN, Vector2(199, 70))


func _sweeper(panel, progress: float) -> void:
	# 续造会涨价，示意只标基础配方，不冒充玩家当前报价。
	panel.draw_rect(Rect2(16, 62, 104, 40), panel.DARK)
	panel._text(16, 76, 104, "首台用料", panel.GOLD, true)
	for i in 2:
		var x := 19 + i * 51
		var id: String = panel.R.MATERIALS[i]
		panel.draw_texture(panel.MATERIALS[i], Vector2(x, 81))
		panel._text(x + 17, 94, 32, "%s%d" % [panel.R.NAMES[i], FIRST_COST[id]], panel.LIGHT, false, 10)
	panel.draw_texture(panel.FACTORY, Vector2(166, 58))
	var near := smoothstep(0.0, 0.5, progress)
	panel.draw_texture(ROBOT, Vector2(roundi(lerpf(121, 142, near)), 71))
	if progress >= 0.5:
		panel.draw_rect(Rect2(245, 66, 32, 32), panel.MINT, false, 2)
		panel.draw_texture(SITE if progress < 0.85 else panel.ROBOT_ICON, Vector2(251, 72))


func _abilities(panel, journal: Dictionary) -> void:
	for i in CATEGORIES.size():
		var key: String = CATEGORIES[i]
		var x := 10 + i * 59
		panel._icon(ICONS[i], x + 15, 33, 24)
		panel._button(x, 58, 55, Rules.ABILITIES[key].name, _choose.bind(i), category == i)
		panel.draw_rect(Rect2(x, 83, 55, 2), panel.MINT if journal.abilities[key] else Color("4a5d6e"))
	var id: String = CATEGORIES[category]
	var available: bool = journal.abilities[id]
	panel._text(9, 103, 294, "%s · %s" % [Rules.ABILITIES[id].name, "已具备" if available else "尚未具备"],
		panel.MINT if available else panel.GOLD, true, 12)
	panel._text(9, 122, 294, Rules.ABILITIES[id].description, panel.LIGHT, true)
	panel._text(9, 143, 294, "绿线表示已具备 · 不用科技点，无需按顺序达成", panel.DIM, true, 10)
	var status := "引导提示已开" if journal.guide_enabled else "引导已关 · 点新手引导可重开"
	panel._text(9, 171, 195, status, panel.DIM, true, 10)


static func where_label(level: int) -> String:
	if level == 0:
		return "全局"
	return "西水" if level == 21 else "%02d 区" % level


func _achievements(panel, journal: Dictionary) -> void:
	var pages := ceili((Rules.ORDER.size() + 1.0) / PER_PAGE)
	for line in PER_PAGE:
		var index := sheet * PER_PAGE + line
		if index > Rules.ORDER.size():
			break
		# 首次恢复以已落盘档案为准；重开和教学演示都不是成就事件。
		var archived := index == Rules.ORDER.size()
		var id: String = "planet_restored" if archived else Rules.ORDER[index]
		var rule: Dictionary = Rules.RULES[id]
		var entry: Dictionary = panel.planet.record if archived else journal.entries.get(id, {})
		var has: bool = not entry.is_empty()
		var y := 32 + line * 40
		panel._icon(EARNED if has else LOCKED, 11, y + 6, 24)
		panel._text(40, y + 15, 99, rule.name, panel.MINT if has else panel.LIGHT)
		var status := "尚未达成"
		if has:
			var where := "全星球" if archived else where_label(entry.level_id)
			if id == "waste_collected" and entry.level_id == 0:
				where = "野外"
			status = "%s · 第 %d 步" % [where, entry.tick]
		panel._text(140, y + 15, 161, status, panel.GOLD if has else panel.DIM, true, 10)
		panel._text(40, y + 31, 262, rule.description, panel.DIM, false, 10)
		if line < PER_PAGE - 1 and index < Rules.ORDER.size():
			panel.draw_rect(Rect2(12, y + 37, 288, 1), Color("314b5d"))
	panel._button(9, 156, 65, "上页", _turn.bind(-1), false, sheet > 0)
	panel._text(77, 171, 53, "%d / %d" % [sheet + 1, pages], panel.LIGHT, true)
	panel._button(134, 156, 65, "下页", _turn.bind(1), false, sheet + 1 < pages)
