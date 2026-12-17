extends RefCounted

## 实时页只读模拟的面积加权分；档案只读 GameRoot 已确认落盘的首达快照。
const Habitats := preload("res://data/biome_habitat_rules.gd")
const Rules := preload("res://data/industry_rules.gd")
const EARLY := preload("res://assets/ui/planet_early.png")
const RESTORED := preload("res://assets/ui/planet_restored.png")
const FITTED := preload("res://assets/industry/retrofit/starter_recycling_station_filtered.png")
const SOURCES := {"industrial": "工业用地", "workbench": "二级工作台", "biomass": "生物质机组"}
const Geo := preload("res://systems/world/world_geography.gd")
var _geo: Geo
var recap := preload("res://scenes/game/planet_recap.gd").new()
var active := false
var mode := ""
var first := false
var live := {}
var record := {}
var focus := ""
var grade := -1
var pending := {}
var _place := Vector2i(-1, -1)
var _levels := ConfigLoader.load_level_list()


func close() -> void:
	_geo = null
	recap.close()
	active = false
	mode = ""
	first = false
	pending = {}
	grade = -1
	_place = Vector2i(-1, -1)
	live = {}
	record = {}


func open(celebrate := false, geo: Geo = null) -> void:
	close()
	_geo = geo
	active = true
	mode = "archive" if celebrate else "live"
	first = celebrate


func show_filter(info: Dictionary) -> void:
	active = true
	mode = "filter"
	first = false
	pending = {}
	grade = -1
	for i in Rules.GRADES.size():
		if info.quotes.has(_key(i)):
			grade = i
			break


func _browse(page: String) -> void:
	recap.close()
	first = false
	mode = page
	pending = {}


func _replay(panel) -> void:
	if not active or mode != "archive" or record.is_empty():
		return
	if recap.start(_place.x, record, panel.data.get("journal", {}), _geo):
		mode = "recap"
		first = false


func _turn(offset: int) -> void:
	var index := _levels.size() if focus == "west_water" else int(focus.get_slice("_", 1)) - 1
	index = posmod(index + offset, _levels.size() + 1)
	focus = "west_water" if index == _levels.size() else "region_%d" % (index + 1)


func refresh(info: Dictionary, state: Dictionary, saved: Dictionary) -> bool:
	live = state
	record = saved
	var place := Vector2i(info.world_seed, info.level_id)
	if place != _place:
		var changed := _place.y != -1
		_place = place
		focus = "region_%d" % info.level_id
		if changed:
			_browse("live")
			return true
	if not pending.is_empty() and pending != info.quotes.get(_key(grade), {}):
		pending = {}
		return true
	return false


static func _key(i: int) -> String:
	return "filter/%d" % i


func _select(i: int) -> void:
	grade = i


func _review(quote: Dictionary) -> void:
	pending = quote.duplicate(true)


func _confirm(panel) -> void:
	if not active or mode != "filter" or pending.is_empty():
		return
	var quote := pending
	pending = {}
	panel._send("install_filter", quote)


static func _percent(state: Dictionary) -> String:
	return "%.2f%%" % (state.display_basis_points * 0.01)


func _region_title() -> String:
	if focus == "west_water":
		return "西部水域"
	var id := int(focus.get_slice("_", 1))
	return "%02d %s" % [id, _levels[id - 1].name]


static func _species(row: Dictionary) -> String:
	var requirements := PackedStringArray()
	for id in row.goals:
		requirements.append("%s %d/%d" % [Habitats.TYPES[id].name, row.populations.get(id, 0), row.goals[id]])
	return "工业用地 · 无种群要求" if requirements.is_empty() else "   ".join(requirements)


func _overview(panel, info: Dictionary) -> void:
	var done := 0
	for region in live.regions.values():
		if region.complete:
			done += 1
	panel._icon(RESTORED if live.complete and not record.is_empty() else EARLY, 8, 5, 43)
	panel._text(55, 19, 162, "星球恢复 · 实时 %s" % _percent(live), panel.MINT, false, 12)
	panel._button(222, 2, 80, "成长手册", panel.guide.open, true)
	panel.draw_rect(Rect2(55, 25, 244, 4), Color("29445b"))
	panel.draw_rect(Rect2(55, 25, floori(244 * live.display_basis_points * 0.0001), 4), panel.MINT)
	panel._text(55, 44, 245, "按面积加权 %d 格 · %d/%d 区达标" % [live.area, done, live.regions.size()], panel.LIGHT)
	panel._text(8, 63, 296, "各地清空废品 · 质量≥90% · 种群达标 · 零负荷", panel.DIM, true, 10)
	panel.draw_rect(Rect2(7, 70, 298, 61), Color("192f41"))
	var row: Dictionary = live.regions[focus]
	panel._button(9, 93, 25, "<", _turn.bind(-1))
	panel._button(278, 93, 25, ">", _turn.bind(1))
	panel._text(35, 86, 242, "%s · %d 格 · %s" % [_region_title(), row.area, _percent(row)],
		panel.MINT if row.complete else panel.GOLD, true)
	if not row.visited:
		var visit_note := "尚未到访 · 面积仍计入总分"
		if row.has("field_remaining"):
			visit_note = "中心未访 · 野外余 %d/%d · 计入总分" % [row.field_remaining, row.field_total]
		panel._text(35, 108, 242, visit_note, panel.DIM, true, 10)
	else:
		# 野外已计入总数；不再另加一遍，也不把中心清空写成全域清空。
		var counts := "废品余 %d/%d" % [row.remaining, row.total]
		if row.has("field_remaining"):
			counts = "余%d/%d 含野外%d/%d" % [row.remaining, row.total, row.field_remaining, row.field_total]
		panel._text(35, 104, 242, "%s · 质量%.2f%% · 负荷%d" % [
			counts, row.quality * 0.01, row.industrial_load], panel.LIGHT, true, 10)
		panel._text(35, 122, 242, _species(row), panel.DIM, true, 10)
	var tip := "各区取最低项 · 有未治负荷则当地得分为零"
	if not record.is_empty():
		tip = "已恢复 · 可以继续经营" if live.complete else "实时分已回落 · 首次恢复档案仍保留"
	elif live.complete:
		tip = "已达标 · 首次档案待保存"
	panel._text(8, 147, 296, tip, panel.DIM if record.is_empty() else panel.GOLD, true, 10)
	var label := "%02d 区治理" % info.level_id
	panel._button(9, 156, 92, label, show_filter.bind(info), info.industrial_load > 0)
	panel._button(110, 156, 92, "首次档案", _browse.bind("archive"), false, not record.is_empty())


func _archive(panel) -> void:
	var amount := 0
	for region in record.regions.values():
		for count in region.populations.values():
			amount += count
	panel._icon(RESTORED, 12, 9, 61)
	panel._text(77, 29, 223, "星球首次恢复" if first else "恢复档案 · 首次达标", panel.MINT, false, 15)
	panel._text(77, 48, 223, "第 %d 步 · 已存档" % record.tick, panel.GOLD)
	panel._text(77, 65, 223, "%d 区 · %d 格全部达标" % [record.regions.size(), record.area], panel.LIGHT)
	panel.draw_rect(Rect2(9, 75, 294, 47), Color("192f41"))
	panel._text(9, 93, 294, "已清理原生废品 %d 件" % record.total, panel.LIGHT, true)
	panel._text(9, 111, 294, "动植物总数 %d · 未治负荷 0" % amount, panel.MINT, true)
	var status := "仍达标" if live.complete else "现已回落，档案保留"
	panel._text(8, 141, 296, "实时 %s · %s" % [_percent(live), status], panel.LIGHT if live.complete else panel.ALERT, true)
	panel._button(9, 156, 92, "实时进度", _browse.bind("live"))
	panel._button(110, 156, 92, "回顾历程", _replay.bind(panel), true)


func _filter(panel, info: Dictionary) -> void:
	var sources := PackedStringArray()
	for source in info.sources:
		sources.append(SOURCES[source])
	var title := "%02d 区 · %s" % [info.level_id, _levels[info.level_id - 1].name]
	panel._icon(FITTED if info.installed else panel.FACTORY, 10, 4, 51)
	panel._text(66, 20, 237, title + " · 治理", panel.MINT, false, 12)
	panel._text(66, 39, 237, "处理场 (%.1f, %.1f)  ·  负荷 %d" % [info.site.x, info.site.y, info.industrial_load], panel.LIGHT)
	var source_label := "本区暂无需治理的来源" if sources.is_empty() else "治理对象  " + " / ".join(sources)
	panel._text(9, 62, 294, source_label, panel.DIM, true)
	panel.draw_rect(Rect2(9, 69, 294, 1), Color("496076"))
	var tip := ""
	if info.installed:
		var installed := int(info.filter.get_slice("/", 1))
		panel._text(9, 96, 294, "已安装 · %s净化滤芯" % Rules.GRADES[installed], panel.MINT, true, 13)
		panel._text(9, 122, 294, "本区负荷已治理，不再消耗滤芯", panel.LIGHT, true)
	elif sources.is_empty() or not info.supported:
		panel._text(9, 100, 294, "无需安装 · 不消耗材料", panel.MINT, true, 13)
		panel._text(9, 126, 294, "工业用地、二级工作台或生物质机组需治理", panel.DIM, true)
	elif pending.is_empty():
		panel._text(9, 82, 294, "可用净化滤芯 · 不含预留 · 每区只需一件", panel.DIM, true, 10)
		for i in Rules.GRADES.size():
			var count: int = info.quotes.get(_key(i), {}).get("available", 0)
			panel._button(10 + i * 59, 87, 55, "%s ×%d" % [Rules.GRADES[i], count], _select.bind(i), grade == i, count > 0)
		var quote: Dictionary = info.quotes.get(_key(grade), {})
		var price := "需净化滤芯 ×1" if quote.is_empty() else "消耗 %s净化滤芯 ×1" % Rules.GRADES[grade]
		panel._icon(panel.PRODUCTS.filter, 12, 122, 24)
		panel._text(40, 139, 158, price, panel.GOLD if not quote.is_empty() else panel.DIM)
		panel._button(202, 124, 99, "核对安装", _review.bind(quote), true, not quote.is_empty())
		tip = "制造：塑料1 有机2"
	else:
		panel._text(9, 91, 294, "仅消耗 %s净化滤芯 ×1 · 不可拆回" % Rules.GRADES[grade], panel.GOLD, true)
		panel._text(9, 110, 294, "本区未治负荷 %d → 0 · 不另扣币" % info.industrial_load, panel.LIGHT, true)
		panel._icon(panel.PRODUCTS.filter, 12, 122, 24)
		panel._text(40, 139, 158, "可用 %d → %d" % [pending.available, pending.available - 1], panel.DIM)
		panel._button(202, 124, 99, "确认安装", _confirm.bind(panel), true)
	var review := not pending.is_empty()
	panel._button(9, 156, 89, "取消" if review else "回星球", _browse.bind("filter" if review else "live"))
	panel._text(99, 171, 110, tip if panel.notice.is_empty() else panel.notice,
		panel.DIM if panel.notice.is_empty() else panel.GOLD, true, 10)


func paint(panel) -> void:
	var info: Dictionary = panel.data.ecology.remediation
	if live.is_empty() or info.is_empty():
		panel._text(8, 92, 296, "暂时无法读取本次星球进度", panel.ALERT, true)
	elif mode == "filter":
		_filter(panel, info)
	elif mode == "recap" and not record.is_empty():
		recap.paint(panel, _browse.bind("archive"))
	elif mode == "archive" and not record.is_empty():
		_archive(panel)
	else:
		_overview(panel, info)
	var review := mode in ["archive", "recap"]
	panel._button(211, 156, 92, "继续经营" if review else "继续游戏", panel.hide, review)
