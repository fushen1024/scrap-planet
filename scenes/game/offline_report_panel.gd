extends RefCounted

## 只展示结算进度和提交后的净变化，不持有候选世界，不发放物资。
const Rules := preload("res://data/industry_rules.gd")
const Fuel := preload("res://data/power_rules.gd")
const Policy := preload("res://systems/progress/offline_policy.gd")
const CLOCK := preload("res://assets/ui/return_clock.png")
const CAP := preload("res://assets/ui/return_cap.png")
const VERIFIED := preload("res://assets/ui/save_verified.png")
const OUTPOST := preload("res://assets/ui/return_outpost.png")
const RECYCLE := preload("res://assets/ui/capability_salvage.png")
const FACTORY := preload("res://assets/ui/capability_industry.png")
const CRATE := preload("res://assets/logistics/shipment_crate.png")
const MARKET := preload("res://assets/industry/interstellar_trade_office.png")
const REFINERY := preload("res://assets/industry/renewable_refiner.png")
const FLOATING_DRUM := preload("res://assets/waste/floating_drum.png")
const WRECK := preload("res://assets/waste/wreck_fragment.png")
const COIN := preload("res://assets/trade/star_coin.png")
const SIZE := Vector2(304, 174)
const PAGE_SIZE := 5
const ISSUES_PER_PAGE := 3
var phase := &""
var report := {}
var rows := []
var issues := []
var page := 0
var drawn := false
var slot := 0
var completed_ticks := 0
var total_ticks := 0
var credited_seconds := 0
var capped := false


func reset() -> void:
	phase = &""
	report = {}
	rows.clear()
	issues.clear()
	page = 0
	drawn = false
	slot = 0
	completed_ticks = 0
	total_ticks = 0
	credited_seconds = 0
	capped = false


func update(progress: Dictionary) -> void:
	phase = &"running"
	completed_ticks = progress.completed_ticks
	total_ticks = progress.total_ticks
	credited_seconds = progress.credited_seconds
	capped = progress.capped


func show_report(data: Dictionary) -> void:
	page = 0
	rows.clear()
	issues.clear()
	phase = &"done"
	drawn = false
	completed_ticks = total_ticks
	report = data.duplicate(true)
	credited_seconds = report.credited_seconds
	capped = report.capped
	var blockers = report.get("blockers")
	if blockers is Array:
		for row in blockers:
			if row is Dictionary and _has_text(row.get("place")) and _has_text(row.get("reason")) and _has_text(row.get("action")):
				issues.append(row)
	_inventory(report.material_delta, false)
	_inventory(report.product_delta, true)


static func _has_text(value: Variant) -> bool:
	return value is String and not value.strip_edges().is_empty() and not value.contains("\n")


static func _signed(amount: int) -> String:
	return ("+" if amount > 0 else "") + str(amount)


static func _label(key: String, product: bool) -> String:
	if product:
		var recipe: Dictionary = Rules.RECIPES[key.get_slice("/", 0)]
		return "%s · %s" % [Rules.GRADES[int(key.get_slice("/", 1))], recipe.name]
	var index := Rules.MATERIALS.find(key)
	if index >= 0:
		return Rules.NAMES[index]
	return {"plant_fiber": "植物纤维", "bio_resin": "生物树脂", "kelp_biomass": "海藻原料"}.get(key, key)


func _inventory(delta: Dictionary, product: bool) -> void:
	var keys := delta.keys()
	keys.sort()
	for key in keys:
		var amount: int = delta[key]
		if amount != 0:
			rows.append({"kind": "成品" if product else "原料", "name": _label(key, product),
				"delta": _signed(amount), "positive": amount > 0})


func _origin(size: Vector2) -> Vector2:
	return ((size - SIZE) * 0.5).floor()


func cancel_rect(size: Vector2) -> Rect2:
	return Rect2(_origin(size) + Vector2(87, 130), Vector2(130, 33))


func accept_rect(size: Vector2) -> Rect2:
	return Rect2(_origin(size) + Vector2(174, 132), Vector2(119, 32))


func prev_rect(size: Vector2) -> Rect2:
	return Rect2(_origin(size) + Vector2(11, 132), Vector2(39, 32))


func next_rect(size: Vector2) -> Rect2:
	return Rect2(_origin(size) + Vector2(53, 132), Vector2(116, 32))


func _dedicated() -> bool:
	return report.get("refined", 0) > 0 or report.get("refinery_deliveries", 0) > 0


func _inventory_pages() -> int:
	return ceili(float(rows.size()) / PAGE_SIZE)


func _has_fuel() -> bool:
	var used: Dictionary = report.get("fuel_used", {})
	for id in Fuel.FUELS:
		if used.get(id) is int and used[id] > 0:
			return true
	return false


func _skimmer_count(id: String) -> int:
	var n = report.get(id)
	return n if n is int and n > 0 else 0


func _skimmer() -> bool:
	return _skimmer_count("skimmer_collected") > 0 or _skimmer_count("skimmer_unloaded") > 0


func _issue_pages() -> int:
	return ceili(float(issues.size()) / ISSUES_PER_PAGE)


func _deep() -> bool:
	return is_same(report.get("deep_skimmer"), true)


func _has_sale() -> bool:
	return report.get("kelp_sold", 0) > 0


func _detail_pages() -> int:
	return _inventory_pages() + int(_has_fuel()) + int(_dedicated()) + int(_skimmer()) + int(_has_sale())


func _pages() -> int:
	return _detail_pages() + _issue_pages()


func issues_rect(size: Vector2) -> Rect2:
	return Rect2(_origin(size) + Vector2(139, 0), Vector2(91, 29))


func open_issues(size: Vector2, point: Vector2) -> bool:
	if phase != &"done" or not drawn or page != 0 or issues.is_empty() or not issues_rect(size).has_point(point):
		return false
	turn(_detail_pages() + 1)
	return true


func _next_label() -> String:
	if page == _pages():
		return "回概览"
	if page >= _detail_pages():
		return "返回时待处理 >" if page == _detail_pages() else "下一页待处理 >"
	if page == _inventory_pages() and _has_fuel():
		return "点火耗材 >"
	if _has_sale() and page == _detail_pages() - 1:
		return "海藻收支 >"
	if _skimmer() and page == _detail_pages() - 1 - int(_has_sale()):
		return "水域清扫 >" if _deep() else "水面清扫 >"
	if _dedicated() and page == _inventory_pages() + int(_has_fuel()):
		return "精炼专线 >"
	return "库存明细 >" if page == 0 else "下一页 >"


func turn(delta: int) -> void:
	if _pages() > 0:
		page = posmod(page + delta, _pages() + 1)
		drawn = false


func _duration() -> String:
	var seconds := credited_seconds
	return "%02d:%02d:%02d" % [floori(seconds / 3600.0), floori(seconds / 60.0) % 60, seconds % 60]


func paint(menu) -> void:
	var origin := _origin(menu.size)
	menu.draw_rect(Rect2(Vector2.ZERO, menu.size), Color("06121de6"))
	menu._plate(Rect2(origin, SIZE), menu.INK, Color("668897"))
	menu.draw_texture(CLOCK, origin + Vector2(12, 8))
	var title := "离线结算中" if phase == &"running" else "离线报告"
	var shortcut := phase == &"done" and page == 0 and not issues.is_empty()
	var heading := "%s  %02d档" % [title, slot] if shortcut else "%s  ·  存档 %02d" % [title, slot]
	menu._text(heading, origin + Vector2(34, 20), menu.SAND)
	menu.draw_rect(Rect2(origin + Vector2(11, 29), Vector2(282, 1)), Color("375565"))
	if phase == &"running":
		_progress(menu, origin)
	else:
		if shortcut:
			menu._button(issues_rect(menu.size).grow(-2), "待处理 %d >" % issues.size(), Color("583d32"), menu.DANGER)
		menu.draw_texture(VERIFIED, origin + Vector2(233, 8))
		menu._text("已保存", origin + Vector2(254, 20), menu.MINT)
		_summary(menu, origin)
	drawn = true


func _progress(menu, origin: Vector2) -> void:
	menu.draw_texture(OUTPOST, origin + Vector2(16, 33))
	var ratio := clampf(float(completed_ticks) / maxi(total_ticks, 1), 0.0, 1.0)
	menu._text("计入 " + _duration(), origin + Vector2(122, 50), menu.CLOUD)
	menu.draw_texture(CAP, origin + Vector2(121, 59))
	menu._text(_limit_text(true), origin + Vector2(142, 72), menu.SAND if capped else menu.SILVER)
	menu._plate(Rect2(origin + Vector2(15, 88), Vector2(225, 11)), menu.NIGHT, Color("375565"))
	menu.draw_rect(Rect2(origin + Vector2(17, 90), Vector2(floorf(221 * ratio), 7)), menu.MINT)
	menu._center("%d%%" % floori(100 * ratio), origin + Vector2(269, 98), menu.MINT)
	menu._center("只推进自动化，取消不会改写原档", origin + Vector2(152, 120), menu.SILVER)
	menu._button(cancel_rect(menu.size), "取消并返回选档", Color("2b4758"), menu.CLOUD)


static func _stat(menu, pos: Vector2, icon: Texture2D, caption: String) -> void:
	menu.draw_texture_rect(icon, Rect2(pos, Vector2(18, 18)), false)
	menu._text(caption, pos + Vector2(23, 14), menu.CLOUD)


func _deliveries() -> int:
	var sorted = report.get("sorted_deliveries")
	return sorted if sorted is int and sorted > 0 else 0


func _yard_arrivals() -> int:
	var arrived = report.get("remote_deliveries")
	return arrived if arrived is int and arrived > 0 else 0


func _shipment() -> String:
	if _deliveries() > 0 or _yard_arrivals() > 0:
		# 只有已记入全局材料库的仓包和精炼直送，不含抵达普通场的废品或分拣箱。
		var local = report.get("local_deliveries")
		var refinery = report.get("refinery_deliveries")
		if local is int and refinery is int:
			return "总库入账 %d 趟" % (local + refinery)
		if report.shipped == 0:
			return "总库入账 0 趟"
		# 没有逐项给出的旧/精简报告，只能如实展示一般到货，不能推成总库零件。
	return "到货 %d 趟" % report.shipped


func _caption() -> String:
	var sorted := _deliveries()
	var yard := _yard_arrivals()
	if yard > 0:
		var span := ("封顶" if capped else "计入") + _duration()
		return "%s 到普通场%d 到箱%d待领" % [span, yard, sorted] if sorted > 0 else "%s  到普通场%d趟" % [span, yard]
	if sorted > 0:
		return "%s%s  分拣送到仓箱%d趟，需现场领取" % ["封顶" if capped else "计入", _duration(), sorted]
	return "计入 %s  ·  %s" % [_duration(), _limit_text()]


## 进行中使用新版政策；完成的历史报告按当时实际入账的封顶时长显示。
func _limit_text(running := false) -> String:
	if not running and not capped and credited_seconds > Policy.CREDIT_SECONDS:
		return "历史结算"
	var seconds := credited_seconds if capped and not running and credited_seconds > 0 else Policy.CREDIT_SECONDS
	var amount := "%d 小时" % floori(seconds / 3600.0) if seconds % 3600 == 0 else _duration()
	if capped:
		return "已达 %s上限" % amount
	return ("最多计入 " if running else "上限 ") + amount


## 只描述结算结束时的状态，不能据此推算堵塞时长。
func _issue_list(menu, origin: Vector2) -> void:
	var current := page - _detail_pages()
	menu._text("返回时待处理", origin + Vector2(18, 45), menu.DANGER)
	menu._center("%d / %d" % [current, _issue_pages()], origin + Vector2(264, 45), menu.SILVER)
	menu._text("位置", origin + Vector2(19, 61), menu.SILVER)
	menu._text("原因", origin + Vector2(108, 61), menu.SILVER)
	menu._text("建议操作", origin + Vector2(196, 61), menu.SILVER)
	for i in ISSUES_PER_PAGE:
		var index := (current - 1) * ISSUES_PER_PAGE + i
		if index >= issues.size():
			break
		var row: Dictionary = issues[index]
		var pos := origin + Vector2(12, 66 + 20 * i)
		menu.draw_rect(Rect2(pos, Vector2(280, 19)), menu.NIGHT if i % 2 == 0 else Color("112536"))
		menu._text(row.place, pos + Vector2(7, 14), menu.CLOUD)
		menu._text(row.reason, pos + Vector2(96, 14), menu.SAND)
		menu._text(row.action, pos + Vector2(184, 14), menu.MINT)


func _summary(menu, origin: Vector2) -> void:
	if page == 0:
		menu._center(_caption(), origin + Vector2(152, 46), menu.SAND if capped else menu.SILVER)
		_stat(menu, origin + Vector2(13, 53), RECYCLE, "回收 %d 批" % report.processed)
		_stat(menu, origin + Vector2(153, 53), FACTORY, "自动制造 %d 件" % report.produced)
		_stat(menu, origin + Vector2(13, 77), CRATE, _shipment())
		_stat(menu, origin + Vector2(153, 77), MARKET, "自动售出 %d 件" % report.sold)
		menu.draw_rect(Rect2(origin + Vector2(12, 101), Vector2(280, 24)), menu.NIGHT)
		menu.draw_texture_rect(COIN, Rect2(origin + Vector2(20, 105), Vector2(16, 16)), false)
		if report.get("kelp_harvested", 0) > 0:
			menu._text(_signed(report.coin_delta), origin + Vector2(41, 118), menu.SAND)
			var crops := "采藻 %d" % report.kelp_harvested
			if report.get("harvested", 0) > 0:
				crops = "采纤 %d · " % report.harvested + crops
			menu._center(crops, origin + Vector2(202, 118), menu.MINT)
		elif report.get("harvested", 0) > 0:
			menu._text("净额 " + _signed(report.coin_delta), origin + Vector2(41, 118), menu.SAND)
			menu._center("自动采纤 %d 份" % report.harvested, origin + Vector2(221, 118), menu.MINT)
		else:
			menu._text("星际币净变化", origin + Vector2(41, 118), menu.SILVER)
			menu._center(_signed(report.coin_delta), origin + Vector2(223, 118), menu.SAND)
	elif page > _detail_pages():
		_issue_list(menu, origin)
	elif _has_fuel() and page == _inventory_pages() + 1:
		menu._center("点火耗材  ·  生物质机组", origin + Vector2(152, 46), menu.MINT)
		var y := 70
		for id in Fuel.FUELS:
			var n = report.fuel_used.get(id)
			if n is int and n > 0:
				menu._text(_label(id, false), origin + Vector2(34, y), menu.CLOUD)
				menu._center("消耗 %d 份" % n, origin + Vector2(210, y), menu.SAND)
				y += 21
		menu._center("已计入库存净变化，不会重复扣料", origin + Vector2(152, 116), menu.SILVER)
	elif _has_sale() and page == _detail_pages():
		menu._center("海藻收支  ·  园艺商会", origin + Vector2(152, 46), menu.MINT)
		menu._center("采收 %d 份  ·  发电 %d 份" % [report.get("kelp_harvested", 0),
			report.get("fuel_used", {}).get("kelp_biomass", 0)], origin + Vector2(152, 70), menu.CLOUD)
		menu._center("自动卖出 %d 份  ·  收入 %d 币" % [report.kelp_sold, report.kelp_revenue],
			origin + Vector2(152, 93), menu.SAND)
		menu._center("海藻库存净变化  %s" % _signed(report.material_delta.get("kelp_biomass", 0)),
			origin + Vector2(152, 116), menu.SILVER)
	elif _skimmer() and page == _detail_pages() - int(_has_sale()):
		var found := _skimmer_count("skimmer_collected")
		var unloaded := _skimmer_count("skimmer_unloaded")
		menu._center("潜航清扫机  ·  西岸" if _deep() else "水面清扫机  ·  西岸", origin + Vector2(152, 46), menu.MINT)
		menu.draw_texture_rect(WRECK if _deep() else FLOATING_DRUM, Rect2(origin + Vector2(34, 57), Vector2(32, 32)), false)
		if found > 0:
			menu._text("打捞 %d 件" % found, origin + Vector2(92, 67 if unloaded > 0 else 78), menu.CLOUD)
		if unloaded > 0:
			menu._text("送入水域站 %d 件" % unloaded, origin + Vector2(92, 88 if found > 0 else 78), menu.CLOUD)
		var hint := "送站不代表加工完成或材料入库" if unloaded > 0 else "废品仍在机舱，尚未送站"
		menu._center(hint, origin + Vector2(152, 116), menu.SILVER)
	elif page > _inventory_pages():
		menu._center("精炼与树脂专线", origin + Vector2(152, 46), menu.MINT)
		menu.draw_texture_rect(REFINERY, Rect2(origin + Vector2(22, 53), Vector2(61, 43)), false)
		menu._text("精炼完成 %d 批 · 每批 3 份" % report.get("refined", 0), origin + Vector2(92, 67), menu.CLOUD)
		menu._text("专线到仓 %d 趟" % report.get("refinery_deliveries", 0), origin + Vector2(92, 88), menu.SAND)
		menu._center("到仓已计入总趟数 · 箱内和在途不计库存", origin + Vector2(152, 116), menu.SILVER)
	else:
		menu._center("库存净变化  ·  %d / %d" % [page, _inventory_pages()], origin + Vector2(152, 46), menu.SILVER)
		for i in PAGE_SIZE:
			var index := (page - 1) * PAGE_SIZE + i
			if index >= rows.size():
				break
			var row: Dictionary = rows[index]
			var p := origin + Vector2(13, 51 + i * 15)
			if i % 2 == 0:
				menu.draw_rect(Rect2(p, Vector2(278, 15)), Color("112536"))
			menu._text(row.kind, p + Vector2(7, 13), menu.SILVER)
			menu._text(row.name, p + Vector2(46, 13), menu.CLOUD)
			menu._center(row.delta, p + Vector2(230, 13), menu.MINT if row.positive else menu.DANGER)
	if _pages() == 0:
		menu._center("库存无净变化", origin + Vector2(89, 152), menu.SILVER)
	else:
		menu._button(prev_rect(menu.size), "<", Color("2b4758"), menu.CLOUD)
		if page >= _detail_pages() and page < _pages():
			menu._button(next_rect(menu.size), _next_label(), Color("583d32"), menu.DANGER)
		else:
			menu._button(next_rect(menu.size), _next_label(), Color("24544f"), menu.MINT)
	menu._button(accept_rect(menu.size), "进入游戏", menu.SAND, menu.NIGHT)
