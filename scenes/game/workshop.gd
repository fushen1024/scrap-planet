extends Control

## 子面板只持有表单与展示数据，命令由 GameRoot 转发。
signal requested(command: Dictionary)
signal changed
signal layout_requested(kind: String, value: Variant)
const A := preload("res://data/automation_rules.gd")
const PLAN_ICON := preload("res://assets/ui/automation_blueprint.png")
const DEPOT_ICON := preload("res://assets/industry/logistics_storehouse.png")
const ROBOT_ICON := preload("res://assets/automation/field_collector_east.png")
const LOCAL_ICON := preload("res://assets/ui/base_local.png")
const REMOTE_ICON := preload("res://assets/ui/base_remote.png")
const HUB_ICON := preload("res://assets/industry/freight_transfer_hub.png")
const BOX_ICON := preload("res://assets/logistics/shipment_crate.png")
const BASES_PER_PAGE := 3
const ALERT := Color("ffab8c")
var selected_base := 0
var book := 0
var rev := 1
var robot := 0
var depot := 0
var _rename := LineEdit.new()
var _confirm_delete := false


const FLOAT_ICON := preload("res://assets/modules/float_module.png")
const DIVE_ICON := preload("res://assets/modules/dive_module.png")


func _ready() -> void:
	_defs.merge(WorldState.Water.GOODS)
	_rename.add_theme_font_override("font", FONT)
	_rename.add_theme_font_size_override("font_size", 12)
	_rename.max_length = 10
	_rename.size = Vector2(224, 26)
	_rename.hide()
	add_child(_rename)
	_rename.text_submitted.connect(func(_value): _finish_name())
	visibility_changed.connect(func():
		_rename.hide()
		_confirm_delete = false
		_buttons.clear())

const R := preload("res://data/industry_rules.gd")
const FONT := preload("res://assets/fonts/fusion-pixel-12px-zh_hans.ttf")
const FACTORY := preload("res://assets/industry/starter_recycling_station.png")
const BENCH := preload("res://assets/industry/fabrication_workbench.png")
const COIN := preload("res://assets/trade/star_coin.png")
const MATERIALS := [preload("res://assets/materials/aluminum.png"),
	preload("res://assets/materials/bio_resin.png"), preload("res://assets/materials/bio_mineral.png")]
const PRODUCTS := {
	"bearing": preload("res://assets/equipment/sealed_bearing.png"),
	"casing": preload("res://assets/materials/dismantled_housing.png"),
	"filter": preload("res://assets/equipment/dust_filter_pack.png"),
}
const LIGHT := Color("e7f3ee")
const MINT := Color("8ce9ba")
const GOLD := Color("ffcf78")
const DIM := Color("a3b9cc")
const DARK := Color("101c2b")
const SIZE := Vector2(312, 184)

var tab := 0
var amounts := [0, 0, 0]
var target := ""
var page := 0
var detail_page := 0
var _defs := ConfigLoader.load_waste_defs()
var _icons := {}
var data := {}
var notice := ""
var _buttons := []


func filters() -> Dictionary:
	return {"kind": &"industry", "amounts": amounts.duplicate(), "target": target}


func refresh(view: Dictionary) -> void:
	data = view
	var plans: Dictionary = data.production.plans
	book = clampi(book, 0, maxi(0, plans.size() - 1))
	if not plans.is_empty():
		rev = clampi(rev, 1, plans[_id()].versions.size())
	robot = clampi(robot, 0, maxi(0, data.fleet.size() - 1))
	depot = clampi(depot, 0, maxi(0, data.depots.size() - 1))
	page = clampi(page, 0, maxi(data.products.size() - 1, 0))
	queue_redraw()


func _origin() -> Vector2:
	return ((size - SIZE) / 2.0).floor()


func tap(point: Vector2) -> void:
	if _rename.visible and _rename.get_rect().has_point(point):
		return
	for item in _buttons:
		if item.rect.has_point(point - _origin()):
			notice = ""
			# 同帧多指命中同一旧按钮时，只接受首次操作，刷新后再开放。
			_buttons.clear()
			item.click.call()
			if visible:
				changed.emit()
			return


func _text(x: int, y: int, width: int, label: String, color := LIGHT, center := false, px := 11) -> void:
	var alignment := HORIZONTAL_ALIGNMENT_CENTER if center else HORIZONTAL_ALIGNMENT_LEFT
	draw_string(FONT, Vector2(x, y), label, alignment, width, px, color)


func _button(x: int, y: int, w: int, label: String, click: Callable, active := false, enabled := true) -> void:
	var rect := Rect2(x, y, w, 22)
	var bg := Color("287060") if active else Color("29445b")
	var edge := MINT if active else Color("56758a")
	draw_rect(rect, bg if enabled else Color("1c2c3e"))
	draw_rect(rect, edge if enabled else Color("35465a"), false, 1)
	_text(x, y + 15, w, label, LIGHT if enabled else Color("8194aa"), true)
	if enabled:
		_buttons.append({"rect": rect, "click": click})


func _icon(tex: Texture2D, x: int, y: int, side: int) -> void:
	var factor := float(side) / maxf(tex.get_width(), tex.get_height())
	var extent := (tex.get_size() * factor).round()
	draw_texture_rect(tex, Rect2(Vector2(x, y) + ((Vector2.ONE * side - extent) / 2).floor(), extent), false)


func _draw() -> void:
	_buttons.clear()
	if data.is_empty():
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color("07101cbd"))
	draw_set_transform(_origin())
	draw_rect(Rect2(0, 0, 312, 184), DARK)
	draw_rect(Rect2(0, 0, 312, 184), Color("638497"), false, 1)
	if _rename.visible:
		_rename.position = _origin() + Vector2(44, 71)
		_text(25, 49, 262, "图纸名称 · 最多十字", MINT, true)
		_button(43, 118, 108, "取消", _rename.hide)
		_button(161, 118, 108, "保存名称", _finish_name, true)
		return
	var tabs := ["回收", "制造", "交易", "改装"] if tab < 5 or tab == 9 else ["图纸", "产线", "机队", "物流"]
	for i in 4:
		var index := i if tab < 5 or tab == 9 else i + 5
		_button(5 + 42 * i, 5, 40, tabs[i], _select_tab.bind(index), tab == index or (tab == 4 and i == 0) or (tab == 10 and index == 8))
	_button(173, 5, 39, "自动" if tab < 5 or tab == 9 else "工坊", _select_tab.bind(5 if tab < 5 or tab == 9 else 0))
	_icon(COIN, 215, 9, 13)
	_text(230, 20, 33, str(data.coins) if data.coins < 10000 else "%dk" % floori(data.coins / 1000.0), GOLD, false, 10)
	_button(264, 5, 43, "返回", hide)
	draw_rect(Rect2(5, 31, 302, 121), Color("192b3c"))
	var tip := ""
	match tab:
		0: tip = _recycle()
		1: tip = _manufacture()
		2: tip = _market()
		3: tip = _upgrades()
		4: tip = _inventory()
		5: tip = _library()
		6: tip = _line()
		7: tip = _fleet()
		8: tip = _logistics()
		9: tip = _water()
		10: tip = _dispatch()
	_text(6, 172, 300, tip if notice.is_empty() else notice, DIM if notice.is_empty() else GOLD, true)


func _select_tab(index: int) -> void:
	_confirm_delete = false
	tab = index


func _send(kind: String, payload: Dictionary) -> void:
	requested.emit({"type": kind, "payload": payload})


func _page(delta: int) -> void:
	detail_page += delta


func _inventory() -> String:
	var ids: Array = data.cargo.keys()
	for id in data.input:
		if id not in ids:
			ids.append(id)
	ids.sort()
	var pages := maxi(1, ceili(ids.size() / 8.0))
	detail_page = clampi(detail_page, 0, pages - 1)
	for column in 2:
		var x := 10 + column * 151
		if column == 1 and ids.size() - detail_page * 8 <= 4:
			continue
		_text(x, 45, 70, "废品", DIM, false, 10)
		for j in 3:
			_text(x + 84 + j * 21, 45, 21, ["舱", "场", "制"][j], DIM, true, 10)
	for i in mini(8, ids.size() - detail_page * 8):
		var id: String = ids[detail_page * 8 + i]
		var x := 10 + floori(i / 4.0) * 151
		var y := 49 + (i % 4) * 18
		if not _icons.has(id):
			_icons[id] = load(_defs[id].texture)
		_icon(_icons[id], x, y, 15)
		_text(x + 17, y + 12, 67, _defs[id].display_name, LIGHT, false, 10)
		var stocks := [data.cargo, data.input, data.job]
		for j in 3:
			_text(x + 84 + j * 21, y + 12, 21, str(stocks[j].get(id, 0)), MINT if j == 2 else GOLD, true, 10)
	if ids.is_empty():
		_text(8, 88, 295, "货舱与处理场暂无废品", DIM, true)
	_button(10, 125, 85, "回收进度", _select_tab.bind(0))
	_button(180, 125, 32, "<", _page.bind(-1), false, detail_page > 0)
	_text(212, 140, 54, "%d/%d" % [detail_page + 1, pages], LIGHT, true)
	_button(267, 125, 32, ">", _page.bind(1), false, detail_page + 1 < pages)
	return "舱 = 随身件数   场 = 等待及在制   制 = 加工中"


func _recycle() -> String:
	var f: Dictionary = data.facility
	_icon(FACTORY, 12, 39, 67)
	_button(137, 83, 80, "水域装备", _select_tab.bind(9), true)
	_button(222, 83, 78, "废品明细", _select_tab.bind(4))
	_text(89, 51, 208, "普通处理场   入料 %d / %d 格" % [f.input, f.limit])
	var status := "等待卸货"
	if f.blocked:
		status = "出料空间不足"
	elif f.remaining > 0:
		status = "拆解中   %.1f 秒" % (float(f.remaining) / Simulation.STEPS_PER_SECOND)
	elif f.input > 0:
		status = "准备开工"
	_text(89, 70, 206, status, GOLD if f.blocked else MINT)
	draw_rect(Rect2(89, 76, 205, 5), DARK)
	if f.remaining > 0:
		draw_rect(Rect2(89, 76, floori(205 * (1.0 - float(f.remaining) / f.duration)), 5), MINT)
	_text(78, 98, 59, "出料 %d" % f.used, DIM)
	for i in 3:
		_icon(MATERIALS[i], 12 + 68 * i, 109, 16)
		_text(31 + 68 * i, 122, 48, "%s %d" % [R.NAMES[i], f.output.get(R.MATERIALS[i], 0)])
	_button(222, 107, 78, "全部收取", _send.bind("collect_output", {"facility_id": f.id}), true, f.used > 0)
	_text(13, 143, 287, "库存    金属 %d      塑料 %d      有机 %d" % [
		data.materials.get("metal", 0), data.materials.get("plastic", 0), data.materials.get("organic", 0)], DIM)
	return "收取材料后自动续作" if f.blocked else "每批最多 %d 格  ·  收取后可制造或交易" % f.batch


func _adjust(i: int, delta: int) -> void:
	amounts[i] = clampi(amounts[i] + delta, 0, R.MAX_INPUT)


func _cycle_target() -> void:
	var options: Array = data.discovered.keys()
	options.sort()
	options.push_front("")
	target = options[(options.find(target) + 1) % options.size()]


func _reset() -> void:
	amounts = [0, 0, 0]


func _manufacture() -> String:
	for i in 3:
		var y := 37 + i * 29
		var have: int = data.materials.get(R.MATERIALS[i], 0)
		_icon(MATERIALS[i], 10, y + 3, 16)
		_text(29, y + 15, 59, "%s %d" % [R.NAMES[i], have])
		_button(88, y, 24, "-", _adjust.bind(i, -1), false, amounts[i] > 0)
		_text(112, y + 15, 26, str(amounts[i]), GOLD, true)
		_button(138, y, 24, "+", _adjust.bind(i, 1), false, amounts[i] < mini(have, R.MAX_INPUT))
	_button(10, 124, 104, "自由探索 >" if target == "" else R.RECIPES[target].name + " >", _cycle_target)
	_button(117, 124, 45, "清零", _reset)
	var plan: Dictionary = data.preview
	if plan.ok:
		var id: String = plan.product
		_icon(PRODUCTS[id], 171, 35, 22)
		_text(198, 51, 101, R.RECIPES[id].name, MINT)
		for i in 5:
			_text(179, 67 + 13 * i, 118, "%s   %5.1f%%" % [R.GRADES[i], plan.chances[i] * 100], DIM, false, 10)
	else:
		_icon(BENCH, 201, 40, 67)
		_text(171, 117, 132, "选择原料与用量", DIM, true)
	_button(174, 124, 126, "制造 1 件", _send.bind("manufacture",
		{"amounts": amounts.duplicate(), "target": target}), true, plan.ok)
	if plan.ok:
		return "将消耗所选全部原料  ·  成品 %d / %d" % [data.used, R.PRODUCT_LIMIT]
	if plan.code == &"products_full":
		return "成品已满，请先出售"
	if plan.code == &"insufficient_materials":
		return "库存不足，请调整投入"
	if target != "":
		var minimum: Array = R.RECIPES[target].min
		return "定向最低投入   金属 %d   塑料 %d   有机 %d" % minimum
	return "试试 2 金属 + 1 塑料，制成后点自动存图"


func _turn(delta: int) -> void:
	page += delta


func _market() -> String:
	for i in 3:
		var y := 35 + i * 27
		var id: String = R.MATERIALS[i]
		var count: int = data.materials.get(id, 0)
		_icon(MATERIALS[i], 11, y + 3, 16)
		_text(31, y + 15, 92, "%s  × %d" % [R.NAMES[i], count])
		_button(126, y, 84, "卖 1  +%d" % R.SELL[i], _send.bind("trade", {"action": "sell", "id": id}), false, count > 0)
		_button(214, y, 86, "买 1  -%d" % R.BUY[i], _send.bind("trade", {"action": "buy", "id": id}), false, data.coins >= R.BUY[i])
	draw_rect(Rect2(11, 115, 289, 1), Color("496076"))
	if data.products.is_empty():
		_text(10, 137, 292, "暂无成品  ·  前往制造", DIM, true)
	else:
		var keys: Array = data.products.keys()
		keys.sort()
		var key: String = keys[page]
		var id := key.get_slice("/", 0)
		var grade := int(key.get_slice("/", 1))
		_button(10, 122, 23, "<", _turn.bind(-1), false, page > 0)
		_icon(PRODUCTS[id], 37, 124, 18)
		_text(58, 137, 130, "%s%s × %d" % [R.GRADES[grade], R.RECIPES[id].name, data.products[key]], GOLD)
		_button(187, 122, 23, ">", _turn.bind(1), false, page + 1 < keys.size())
		_button(214, 122, 86, "卖 1  +%d" % R.PRODUCT_PRICE[grade], _send.bind("trade", {"action": "sell", "id": key}), true)
	return "星际商城  ·  售出材料或成品赚取星际币"


func _upgrades() -> String:
	for i in 3:
		var kind: String = ["capacity", "speed", "magnet"][i]
		var level: int = data.upgrades.get(kind, 0)
		var y := 40 + i * 36
		var full := level >= R.UPGRADE_PRICE.size()
		_text(13, y + 15, 90, "%s  Lv.%d" % [Simulation.UPGRADE_NAMES[kind], level], MINT)
		_text(103, y + 15, 91, ["容量 +4 格", "速度 +13%", "半径 +28%"][i] if not full else "已达上限", DIM)
		_button(197, y, 102, "已满级" if full else "升级  -%d" % R.UPGRADE_PRICE[level],
			_send.bind("upgrade", {"kind": kind, "payment": "coins"}), true, not full and data.coins >= R.UPGRADE_PRICE[level])
	return "靠近处理场用星际币改装，或在地图上用材料升级"

func _id() -> String:
	var ids: Array = data.production.plans.keys()
	ids.sort()
	return "" if ids.is_empty() else ids[book]


func _switch_book(delta: int) -> void:
	book += delta
	rev = data.production.plans[_id()].versions.size()
	_confirm_delete = false


func _switch_version(delta: int) -> void:
	rev += delta
	_confirm_delete = false


func _plan(action: String, label := "") -> void:
	if action == "delete" and not _confirm_delete:
		_confirm_delete = true
		notice = "再点删除将移除此图纸的全部版本"
		return
	_confirm_delete = false
	var before: int = data.production.serial
	var old_rev := 0
	if not _id().is_empty():
		old_rev = data.production.plans[_id()].versions.size()
	_send("blueprint", {"action": action, "id": _id(), "rev": rev, "name": label})
	if data.production.serial > before:
		var ids: Array = data.production.plans.keys()
		ids.sort()
		book = ids.find("plan_%d" % data.production.serial)
		rev = 1
	elif action == "update" and not _id().is_empty() and data.production.plans[_id()].versions.size() > old_rev:
		rev = old_rev + 1
	if action == "start" and not _id().is_empty():
		tab = 6


func _begin_name() -> void:
	_rename.text = data.production.plans[_id()].name
	_rename.show()
	_rename.grab_focus()
	_rename.select_all()


func _finish_name() -> void:
	_rename.release_focus()
	_rename.hide()
	_plan("rename", _rename.text.strip_edges())
	queue_redraw()


func _library() -> String:
	var b: Dictionary = data.production
	var sample := "先手动制造一件成品"
	if not b.last.is_empty():
		sample = "上次  %s  %d/%d/%d" % [R.RECIPES[b.last.product].name, b.last.amounts[0], b.last.amounts[1], b.last.amounts[2]]
	_text(10, 52, 184, sample, GOLD)
	_button(193, 36, 53, "新存", _plan.bind("save"), true, not b.last.is_empty())
	_button(249, 36, 52, "更新", _plan.bind("update"), false, not b.last.is_empty() and not b.plans.is_empty())
	if b.plans.is_empty():
		_icon(PLAN_ICON, 38, 77, 44)
		_text(93, 93, 202, "图纸库为空", MINT)
		_text(93, 111, 204, "手动制造后点新存，记录实际用量", DIM, false, 10)
		return "返回工坊  ·  制造成功后可保存多份配方"
	var row: Dictionary = b.plans[_id()]
	var formula: Dictionary = row.versions[rev - 1]
	_button(10, 63, 25, "<", _switch_book.bind(-1), false, book > 0)
	_text(37, 78, 146, "%s %d/%d" % [row.name, book + 1, b.plans.size()], MINT, true)
	_button(185, 63, 25, ">", _switch_book.bind(1), false, book + 1 < b.plans.size())
	_button(216, 63, 23, "-", _switch_version.bind(-1), false, rev > 1)
	_text(239, 78, 38, "V%d" % rev, GOLD, true)
	_button(278, 63, 23, "+", _switch_version.bind(1), false, rev < row.versions.size())
	_icon(PRODUCTS[formula.product], 12, 91, 21)
	_text(35, 106, 73, R.RECIPES[formula.product].name)
	for i in 3:
		_icon(MATERIALS[i], 113 + i * 61, 92, 16)
		_text(134 + i * 61, 106, 36, str(formula.amounts[i]))
	_button(10, 122, 49, "命名", _begin_name)
	_button(62, 122, 49, "复制", _plan.bind("copy"))
	_button(114, 122, 54, "确认删" if _confirm_delete else "删除", _plan.bind("delete"))
	_button(172, 122, 129, "使用此版自动生产", _plan.bind("start"), true)
	return "新存或更新使用上次手动配方  ·  金属 / 塑料 / 有机"


func _ref_name(ref: Dictionary) -> String:
	if ref.is_empty():
		return "未指定"
	return "%s  V%d" % [data.production.plans[ref.id].name, ref.rev]


func _line() -> String:
	var b: Dictionary = data.production
	_icon(BENCH, 12, 42, 63)
	_text(81, 51, 219, "当前  " + _ref_name(b.job))
	_text(81, 69, 219, "下一批  " + (_ref_name(b.selected) if b.running else "已停止"), DIM)
	_text(81, 88, 220, "%s    成品 %d/%d" % [b.status, data.used, R.PRODUCT_LIMIT], GOLD)
	draw_rect(Rect2(82, 95, 212, 6), DARK)
	if not b.job.is_empty():
		var progress := 1.0 - float(b.job.remaining) / A.PRODUCTION_TICKS
		draw_rect(Rect2(82, 95, floori(212 * progress), 6), MINT)
	_button(12, 120, 86, "选择图纸", _select_tab.bind(5))
	_button(102, 120, 91, "本批后停机", _plan.bind("stop"), false, b.running)
	_button(197, 120, 103, "出售成品", _select_tab.bind(2), true, data.used > 0)
	return "每件 3 秒  ·  预留原料及仓位  ·  缺料或满仓时等待"


func _device(action: String) -> void:
	_send("device", {"id": data.fleet[robot].id, "action": action})


func _fleet() -> String:
	if data.fleet.is_empty():
		_icon(ROBOT_ICON, 22, 39, 56)
		_button(10, 102, 81, "基地调度", _open_dispatch)
		_text(100, 78, 201, "本区暂无清扫机", MINT)
		_text(100, 99, 201, "回处理场，点地图右下造清扫机", DIM)
		return "首台需 6 金属和 4 塑料  ·  当前仅限陆地"
	var d: Dictionary = data.fleet[robot]
	_button(10, 36, 25, "<", func(): robot -= 1, false, robot > 0)
	_text(37, 51, 131, "清扫机 %d / %d" % [robot + 1, data.fleet.size()], MINT, true)
	_button(172, 36, 25, ">", func(): robot += 1, false, robot + 1 < data.fleet.size())
	_button(202, 36, 98, "继续作业" if d.paused else "召回待命", _device.bind("pause"))
	_icon(ROBOT_ICON, 21, 59, 34)
	_button(10, 94, 59, "调度", _open_dispatch)
	var stationed: bool = d.get("stationed", false)
	_button(202, 65, 98, "改为随行" if stationed else "驻留本区", _device.bind("station"), stationed, d.has("stationed"))
	var state_text := "待命" if d.paused and d.mode == "idle" else str({"collect": "采集", "return": "返航", "idle": "寻物"}.get(d.mode))
	_text(76, 80, 125, "%s  %s  %d/%d 格" % [R.GRADES[d.grade], state_text, d.used, d.capacity], GOLD)
	var zone := "全区" if d.zone.is_empty() else "(%d,%d)" % [int(d.zone.x), int(d.zone.y)]
	_text(76, 109, 224, "%s  %s  半径%d格  %.1f格/秒" % ["驻留" if stationed else "随行", zone, A.RANGES[d.grade], A.SPEED[d.grade]], MINT if stationed else DIM)
	_button(10, 121, 83, "指定作业区", layout_requested.emit.bind("zone", d.id))
	_button(97, 121, 76, "恢复全区", _device.bind("clear_zone"), false, not d.zone.is_empty())
	var maxed: bool = d.grade >= A.UPGRADES.size()
	_button(177, 121, 123, "已满级" if maxed else "升级  -%d 币" % A.UPGRADES[d.grade], _device.bind("upgrade"), true, not maxed)
	return "驻留设备会留在本区，按当前设置作业" if stationed else "此机随你换区  ·  点驻留本区可让它留下"


func _logistics() -> String:
	_icon(DEPOT_ICON, 13, 33, 62)
	_button(10, 94, 72, "基地调度", _open_dispatch)
	var items: Array = data.depots
	if items.is_empty():
		_text(91, 63, 210, "普通场  >  物流仓  >  工坊", MINT)
		_text(91, 85, 210, "建仓后连接，自动领取出料")
		_text(91, 102, 210, "每格 1 币，每包最多 6 份", DIM)
	else:
		var d: Dictionary = items[depot]
		_button(89, 37, 25, "<", func(): depot -= 1, false, depot > 0)
		_button(275, 37, 25, ">", func(): depot += 1, false, depot + 1 < items.size())
		_text(115, 52, 160, "物流仓 %d / %d" % [depot + 1, items.size()], MINT, true)
		var status := "等待连接"
		if d.connected:
			status = "工坊库存已满" if d.blocked else ("运输中" if d.remaining > 0 else "等待出料")
		_text(88, 78, 213, "(%d,%d)  %s" % [int(d.pos.x), int(d.pos.y), status], GOLD)
		_text(88, 102, 214, "在途  金属 %d  塑料 %d  有机 %d" % [d.packet.get("metal", 0), d.packet.get("plastic", 0), d.packet.get("organic", 0)])
	_button(10, 122, 148, "建仓  3 金属 2 塑料", layout_requested.emit.bind("depot", 0), true, items.size() < A.MAX_DEPOTS)
	var linked: bool = not items.is_empty() and items[depot].connected
	_button(162, 122, 139, "已连接" if linked else "预览路线与费用", layout_requested.emit.bind("route", depot), false, not linked and not items.is_empty())
	if not data.remote.is_empty():
		return "远区运行中 · %d 座基地  ·  点基地调度查看" % data.remote.size()
	return "接线后离区继续供料 · 单种材料满 99 份时等待"


func _open_dispatch() -> void:
	_select_tab(10)
	var here: int = data.get("current_region", 0)
	var freight: Dictionary = data.get("freight", {})
	selected_base = freight.get("target", 0)
	if selected_base == 0:
		for route in freight.get("lines", []):
			if route.source == here or route.target == here or route.get("planned") == here:
				selected_base = route.target if route.source == here else route.source
				return
		for base in data.get("outposts", []):
			if base.id != here:
				selected_base = base.id
				break


func _choose_base(id: int) -> void:
	selected_base = id


func _base_list(bases: Array, here: int) -> Dictionary:
	var index := maxi(0, bases.find_custom(func(row): return row.id == selected_base))
	var first := index - index % BASES_PER_PAGE
	var pages := ceili(float(bases.size()) / BASES_PER_PAGE)
	var next := mini(first + BASES_PER_PAGE, bases.size())
	_button(9, 35, 27, "<", _choose_base.bind(bases[maxi(first - BASES_PER_PAGE, 0)].id), false, first > 0)
	_text(37, 50, 90, "基地调度  %d/%d" % [floori(float(first) / BASES_PER_PAGE) + 1, pages], MINT, true)
	_button(128, 35, 27, ">", _choose_base.bind(bases[mini(next, bases.size() - 1)].id), false, next < bases.size())
	for i in range(first, next):
		var base: Dictionary = bases[i]
		var local: bool = base.id == here
		var active := index == i
		var y := 60 + 30 * (i - first)
		var box := Rect2(9, y, 146, 28)
		draw_rect(box, Color("22534f") if active else Color("112136"))
		draw_rect(Rect2(9, y, 2, 28), MINT if active else Color("42637e"))
		_icon(LOCAL_ICON if local else REMOTE_ICON, 14, y + 5, 18)
		_text(35, y + 11, 98, "%02d  %s" % [base.id, base.name], LIGHT)
		if local:
			_text(127, y + 11, 28, "本区", GOLD)
		var detail := "驻%d台  余%d件" if base.stationed < 100 else "驻%d台 余%d件"
		_text(35, y + 25, 91, detail % [base.stationed, base.remaining], MINT if active else DIM)
		if base.blocked:
			_text(127, y + 25, 28, "仓满", ALERT)
		_buttons.append({"rect": box, "click": _choose_base.bind(base.id)})
	return bases[index]


func _draw_transit(source: int, dest: int, line: Dictionary) -> void:
	var loaded: bool = line.get("units", 0) > 0
	var blocked: bool = line.get("blocked", false)
	var color := ALERT if blocked else (MINT if loaded else DIM)
	var progress := 0.0
	if loaded:
		progress = clampf(1.0 - float(line.remaining) / maxi(1, line.duration), 0.0, 1.0)
	_text(166, 49, 133, "%02d 区   >   %02d 区" % [source, dest], color, true)
	_icon(HUB_ICON, 164, 51, 38)
	_icon(FACTORY, 262, 51, 38)
	for x in range(204, 260, 5):
		draw_rect(Rect2(x, 70, 3, 2), color if x <= 204 + progress * 55 else Color("4b7081"))
	if loaded:
		_icon(BOX_ICON, 199 + roundi(progress * 49), 62, 16)
	var state := "等候废品入场"
	if line.is_empty():
		state = "普通废品配送"
	elif blocked:
		state = "收货场已满 · 等待卸货"
	elif loaded:
		state = "%d 格  ·  还需 %.1f 秒" % [line.units, ceilf(line.remaining / 3.0) / 10.0]
	_text(166, 95, 133, state, color, true)


func _dispatch() -> String:
	var bases: Array = data.get("outposts", [])
	var here: int = data.get("current_region", 0)
	if bases.is_empty() or here <= 0:
		_icon(HUB_ICON, 31, 45, 80)
		_text(120, 83, 178, "暂无基地信息", DIM)
		_button(119, 98, 128, "回到物流", _select_tab.bind(8))
		return "前往其他区域后可查看远区基地"
	var freight: Dictionary = data.get("freight", {})
	var target: int = freight.get("target", 0)
	var base := _base_list(bases, here)
	var from_here := {}
	var from_there := {}
	var incoming := {}
	for route in freight.get("lines", []):
		if route.source == here:
			from_here = route
		if route.source == base.id:
			from_there = route
		if route.target == here or route.get("planned", route.target) == here:
			incoming = route
	var local: bool = base.id == here
	# 计划目标可能已经改变或清空，点旧目的地仍需看见最后一车的进度。
	var outbound: bool = local or base.id == target or base.id == from_here.get("target")
	var line := from_here if outbound else from_there
	if line.is_empty() and (local or incoming.get("source") == base.id):
		line = incoming
	draw_rect(Rect2(160, 35, 143, 113), Color("102237"))
	if not line.is_empty():
		_draw_transit(line.source, line.target, line)
	elif local:
		_icon(HUB_ICON, 189, 28, 84)
		_text(166, 94, 133, "本区暂无运输", DIM, true)
	else:
		_draw_transit(here, base.id, {})
	var status := "本区未发车"
	if not line.is_empty() and line.source != here and line.target != here:
		status = "远区配送"
		if line.get("stopping", false):
			var planned: int = line.get("planned", 0)
			status = "送达后停运" if planned == 0 else "下一车送 %02d 区" % planned
	elif not incoming.is_empty():
		status = "本区接收中"
	elif target > 0:
		status = ("下一车送 %02d 区" if from_here.get("stopping", false) else "本区发往 %02d 区") % target
	elif not from_here.is_empty():
		status = "送达后停运"
	_text(166, 113, 133, status, GOLD, true)
	if target > 0 and (local or base.id == target):
		_button(166, 122, 131, "停止发货", _send.bind("freight", {"target": 0}))
		return "停运后在途废品仍会送达  ·  点其他基地改线"
	if not line.is_empty() and line.source != here:
		_button(166, 122, 131, "查看本区", _choose_base.bind(here), false, not local)
		return "在发货区管理线路  ·  车辆会等待收货场腾出空间" if line.blocked else "前往 %02d 区管理这条线路" % line.source
	if not freight.get("connected", false):
		_button(166, 122, 131, "前往物流接线", _select_tab.bind(8), true)
		return "发货前，先在本区建仓并接通处理场"
	if local:
		_button(166, 122, 131, "选取外区基地", Callable(), false, false)
		return "点左侧其他基地设为收货场" if bases.size() > 1 else "先驾驶机器人前往其他区域，再安排配送"
	var allowed := incoming.is_empty() and from_there.is_empty()
	var action := "改送" if target > 0 else "发往"
	_button(166, 122, 131, "%s %02d 区" % [action, base.id], _send.bind("freight", {"target": base.id}), allowed, allowed)
	if not allowed:
		return "本区收货中，不能同时发货" if not incoming.is_empty() else "该区正在发货，不能同时收货"
	if from_here.get("stopping", false) and target == 0:
		return "正在送完最后一车，可重新设置发货目标"
	if base.blocked:
		return "目标仓满，先前往收货区检查出料"
	return "改线前先送完在途废品" if not from_here.is_empty() else "自动运送普通废品，由目标处理场拆解"


func _water() -> String:
	var info: Dictionary = data.water
	for i in 2:
		var y := 35 + 34 * i
		var costs := WorldState.Water.FLOAT if i == 0 else WorldState.Water.DIVE
		var installed: bool = info.gear > i
		var unlocked: bool = info.gear == i
		_icon(FLOAT_ICON if i == 0 else DIVE_ICON, 9, y, 30)
		_text(42, y + 13, 155, "浮航模块 · 河流与镜湖" if i == 0 else "潜水模块 · 外海海床", MINT)
		_text(42, y + 27, 162, "金属 %d   塑料 %d   有机 %d" % [costs.metal, costs.plastic, costs.organic], DIM, false, 10)
		var action := "已安装" if installed else ("制作并安装" if unlocked else "需要浮航")
		_button(205, y + 4, 94, action, _send.bind("water_module", {"module": "float" if i == 0 else "dive"}), unlocked, unlocked)
	var f: Dictionary = info.station
	var status := "入料 %d/6  出料 %d" % [f.input, f.used]
	if f.blocked:
		status = "仓满，请先收取"
	elif f.remaining > 0:
		status = "拆解中  %.1f 秒" % (f.remaining / 30.0)
	_text(12, 117, 187, "首区水域站   " + status, GOLD, false, 10)
	_button(205, 103, 94, "收取水域材料", _send.bind("collect_output", {"facility_id": WorldState.Water.WET}), true, f.used > 0 and info.home)
	_text(12, 142, 287, "可用库存   金属 %d    塑料 %d    有机 %d" % [data.materials.get("metal", 0), data.materials.get("plastic", 0), data.materials.get("organic", 0)], LIGHT)
	return "首区基地往西入河 · 岔口向北进湖，向西入海"
