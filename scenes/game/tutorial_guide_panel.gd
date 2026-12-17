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
# IDs are local display state; no tutorial pop-up IDs enter the save format.
const POPUP_HINTS := {
	&"welcome": ["开始拾荒", "拖左下摇杆，靠近废品。", "松手停车，满仓回站。", 0],
	&"collected": ["把废品带回站", "靠近处理场，点卸货按钮。", "也可看小地图找回去的路。", 2],
	&"unloaded": ["加工不是自动领料", "进工坊的处理场查看批次。", "加工完后记得领取材料。", 2],
	&"fleet": ["清扫机已到手", "工坊的清扫机页可改作业范围。", "到访后再尝试跨区派工。", 7],
	&"water": ["水域作业", "浮航和潜航的装备条件不同。", "海床废品要走水域处理站。", 8],
	&"atlas": ["用大地图规划路线", "点右上小地图，打开世界地图。", "玩家导航与清扫机派工不同。", 4],
}
const ADVANCED := [
	["地图与导航", "点右上小地图，打开世界地图。", "选目的地后查看对应路线和通行条件。", "按地图提示前往；没到过的区域先探索。", "画给玩家的导航不是清扫机派工。"],
	["工坊与配方", "处理站回收的材料可用于制造。", "工作台查看已有配方、条件和材料。", "先手动试配或解锁，再选品质与用途。", "缺蓝图或设备时，先看该项目的提示。"],
	["自动制造与电力", "解锁后在工坊查看自动制造和供电。", "先选已知配方，再备料并检查电力。", "缺电、缺料或成品存满时，查看停机原因。", "生物质燃料与供电设备不是开局就有。"],
	["清扫机派工", "先造一台清扫机，再进入工坊机队页。", "确认范围前，先看能否到达且有处理站。", "跨区作业需满足地图和设备要求。", "确认后看返站和卸货状态，不只看位置。"],
	["浮航、潜航与水域", "依工坊模块提示装配浮航或潜航装备。", "浮航可水上移动；潜航才可去更深水域。", "能下潜时点潜航，返程点上浮。", "水域废品到水域处理站加工、领取。"],
	["商人与商城", "从工坊对应入口看可买卖的货物和报价。", "星际币、库存和蓝图条件以界面为准。", "配方蓝图与商人物品不是同一类商品。", "自动出售需自行设置，注意保留自用材料。"],
	["仓库、分拣和货运", "建好起点和目标站，再看可连接的线路。", "核对货种、数量、费用与收货空间后确认。", "发出不等于入库；到箱后可能要手动领。", "停止发货后，也要留意最后一批在途货。"],
	["海藻与生态", "有了合适设备，再从海藻床或生态页入手。", "按提示调节养护、投放或采收条件。", "观察当前区域生态情况，不只盯着库存。", "生态设施、样本和海藻都要按条件解锁。"],
	["治理与星球目标", "在星球页看区域指标和当前治理任务。", "污染源不同，先核对可用的治理设施。", "能力图看已具备什么，成就页看已完成什么。", "没有科技点，也不必按固定顺序点科技。"],
	["基地与装备升级", "在初始 HUD 找到仓、速、磁升级。", "先看升级费用和等级，再按需要投资。", "基地设备可按需求建造、迁移或拆除。", "作业或线路占用时，先解除再调整。"],
	["商会订单", "进入商人页，查看已出现的商会订单。", "先核对材料、品质、数量与报酬。", "备齐再交单；单卖货物不算提交订单。", "订单是可选内容，不必清完才继续。"],
	["存档和离线结算", "点游戏顶部「存档」可返回选档页。", "保存失败会留在原档；可再试一次。", "离线最多计入两小时，只结算自动化。", "超出时段不会下次补算，旧收益不回退。"],
]
const PER_PAGE := 3
const TOPICS_PER_PAGE := 6
var catalog_page := 0
var advanced_step := 0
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
	catalog_page = 0
	advanced_step = 0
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


func open_catalog() -> void:
	_tab("catalog")


func open_hint(index: int) -> void:
	open()
	_opening = false
	if index < LESSONS.size():
		_lesson(index)
	else:
		_open_advanced(index - LESSONS.size())


func _open_advanced(index: int) -> void:
	advanced_step = clampi(index, 0, ADVANCED.size() - 1)
	_tab("advanced")


func _turn_catalog(offset: int) -> void:
	catalog_page = clampi(catalog_page + offset, 0, ceili((LESSONS.size() + ADVANCED.size()) / float(TOPICS_PER_PAGE)) - 1)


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
	panel._button(236, 5, 67, "回星球" if panel.planet.active else "回工坊", close)
	panel.draw_rect(Rect2(6, 31, 300, 120), Color("192b3c"))
	if page == "tutorial":
		_tutorial(panel, journal)
		return
	if page == "catalog":
		_catalog(panel)
		return
	if page == "advanced":
		_advanced(panel)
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
	panel._text(111, 48, 64, state, panel.DIM, true, 9)
	panel._button(177, 32, 49, "目录", open_catalog)
	panel._button(233, 32, 68, "重播", _lesson.bind(step))
	_demonstrate(panel)
	panel._text(10, 124, 292, lesson[1], panel.LIGHT, true, 12)
	var alert: bool = not panel.notice.is_empty()
	panel._text(10, 143, 292, panel.notice if alert else lesson[2], panel.ALERT if alert else panel.DIM, true, 10)
	panel._button(9, 156, 92, "跳过引导" if enabled else "开启引导", _toggle.bind(panel, not enabled))
	panel._button(110, 156, 92, "上一步", _lesson.bind(step - 1), false, step > 0)
	panel._button(211, 156, 92, "下一步" if step < LESSONS.size() - 1 else "完成引导", _advance.bind(panel), true)


func _catalog(panel) -> void:
	var count := LESSONS.size() + ADVANCED.size()
	var pages := ceili(count / float(TOPICS_PER_PAGE))
	panel._text(10, 47, 292, "玩法手册 · 后续课程需按游戏条件解锁", panel.MINT, true, 11)
	for slot in TOPICS_PER_PAGE:
		var index := catalog_page * TOPICS_PER_PAGE + slot
		if index >= count:
			break
		var starter := index < LESSONS.size()
		var item: Array = LESSONS[index] if starter else ADVANCED[index - LESSONS.size()]
		var action := _lesson.bind(index) if starter else _open_advanced.bind(index - LESSONS.size())
		var x := 10 + (slot % 2) * 148
		var y := 53 + floori(slot / 2.0) * 29
		panel._button(x, y, 141, "%02d  %s" % [index + 1, item[0]], action)
	panel._button(9, 156, 66, "上一页", _turn_catalog.bind(-1), false, catalog_page > 0)
	panel._text(77, 171, 55, "%d / %d" % [catalog_page + 1, pages], panel.LIGHT, true)
	panel._button(135, 156, 66, "下一页", _turn_catalog.bind(1), false, catalog_page + 1 < pages)
	panel._button(211, 156, 92, "返回游戏", panel.hide, true)


func _advanced(panel) -> void:
	var lesson: Array = ADVANCED[advanced_step]
	panel._text(12, 50, 270, lesson[0], panel.MINT, false, 15)
	for i in range(4):
		panel.draw_rect(Rect2(14, 62 + 20 * i, 2, 11), panel.MINT)
		panel._text(22, 73 + 20 * i, 274, lesson[i + 1], panel.LIGHT if i < 3 else panel.DIM, false, 11)
	panel._button(9, 156, 92, "回目录", open_catalog, true)
	panel._button(110, 156, 92, "上一课", _open_advanced.bind(advanced_step - 1), false, advanced_step > 0)
	panel._button(211, 156, 92, "下一课", _open_advanced.bind(advanced_step + 1), false, advanced_step + 1 < ADVANCED.size())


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
	panel._text(9, 171, 113, status, panel.DIM, true, 9)
	panel._button(126, 156, 77, "玩法目录", open_catalog)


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
