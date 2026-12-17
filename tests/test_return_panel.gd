extends SceneTree

## 报告排版与选档页真实触区。仅设置内存中的显示样例，不启动结算、不创建玩家存档。
const Slots := preload("res://scenes/game/save_slots.gd")
const BASE := {"material_delta": {}, "product_delta": {}, "credited_seconds": 43200,
	"capped": true, "processed": 32, "produced": 0, "sold": 4, "shipped": 2, "coin_delta": 17}
const EXAMPLES := [
	{"place": "全球电网", "reason": "供电不足", "action": "补充燃料"},
	{"place": "西岸水域站", "reason": "出料已满", "action": "领取加工材料"},
	{"place": "自动制造台", "reason": "缺少原料", "action": "查看图纸配比"},
	{"place": "第二区处理场", "reason": "出料空间不足", "action": "返回当地取材料"},
]
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _init() -> void:
	_run.call_deferred()


func _capture(menu: Slots, label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	menu.queue_redraw()
	await process_frame
	await RenderingServer.frame_post_draw
	var name := "res://dist/return-%s-%d.png" % [label, DisplayServer.window_get_size().x]
	if root.get_texture().get_image().save_png(name) != OK:
		push_error("截图失败 " + name)


func _run() -> void:
	var menu := Slots.new()
	root.add_child(menu)
	menu.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var ui := menu.offline
	ui.slot = 2
	ui.show_report(BASE)
	_check("旧报告不强加明细", ui._pages() == 0 and ui.issues.is_empty())
	var empty := true
	for bad in [null, 1, {}, [], [null, {}, {"place": "a", "reason": 1, "action": ""}]]:
		ui.show_report(BASE.merged({"blockers": bad}))
		empty = empty and ui._pages() == 0
	_check("忽略无效和空行", empty)
	ui.show_report(BASE.merged({"deep_skimmer": true}))
	_check("有改装无作业不显示清扫统计", ui._pages() == 0)
	ui.show_report(BASE.merged({"blockers": EXAMPLES.slice(0, 3)}))
	_check("恰好三条只开一页", ui._pages() == 1 and ui._next_label() == "返回时待处理 >")
	ui.turn(-1)
	_check("仅待处理时可从概览反向翻页", ui.page == 1 and ui._next_label() == "回概览")
	var data := BASE.merged({"blockers": EXAMPLES.duplicate(true), "material_delta": {"metal": 9},
		"fuel_used": {"organic": 1}, "refined": 3, "deep_skimmer": true,
		"skimmer_collected": 5, "skimmer_unloaded": 4}, true)
	ui.show_report(data)
	data.blockers.clear()
	_check("复制内容且保留传入顺序", ui.issues == EXAMPLES and ui.report.blockers == EXAMPLES)
	_check("待处理两页和其他明细四页", ui.page == 0 and ui._pages() == 6)
	var labels := []
	var fits := true
	for size in [Vector2(320, 180), Vector2(320, 192), Vector2(424, 192)]:
		var bounds := Rect2(Vector2.ZERO, size)
		fits = fits and bounds.encloses(Rect2(ui._origin(size), ui.SIZE)) and bounds.encloses(ui.accept_rect(size)) \
			and not ui.accept_rect(size).intersects(ui.next_rect(size)) and not ui.next_rect(size).intersects(ui.prev_rect(size))
	_check("三种画幅触区不重叠", fits)
	var widths := true
	for row in EXAMPLES:
		for key in ["place", "reason", "action"]:
			widths = widths and menu._face.get_string_size(row[key], HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x <= (90 if key == "action" else 80)
	_check("最宽地点原因和建议均可完整显示", widths)
	for label in ["overview", "inventory", "fuel", "route", "deep", "issues", "more"]:
		labels.append(ui._next_label())
		await _capture(menu, label)
		ui.drawn = true
		menu._offline_tap(menu.offline_next_rect().get_center())
		var after := ui.page
		menu._offline_tap(menu.offline_next_rect().get_center())
		_check("重绘前连点只翻一页 " + label, not ui.drawn and after == ui.page and after == labels.size() % 7)
	_check("返回时待处理排在所有旧明细之后", labels == ["库存明细 >", "点火耗材 >", "精炼专线 >",
		"水域清扫 >", "返回时待处理 >", "下一页待处理 >", "回概览"])
	var shortcut := ui.issues_rect(menu.size).get_center()
	_check("概览未绘制时不响应直达", not ui.open_issues(menu.size, shortcut))
	ui.drawn = true
	_check("直达热区不包含存档标题", not ui.open_issues(menu.size, ui._origin(menu.size) + Vector2(70, 16)))
	menu._offline_tap(shortcut)
	_check("概览点击待处理可跳至第一条", ui.page == 5 and not ui.drawn)
	_check("不能连续点按直达", not ui.open_issues(menu.size, shortcut))
	ui.turn(2)
	ui.drawn = true
	menu._offline_tap(menu.offline_prev_rect().get_center())
	_check("原上一页按钮仍能回到末页", ui.page == 6)
	ui.show_report(BASE.merged({"skimmer_collected": 1, "deep_skimmer": 1}))
	_check("下一槽不串报告且伪改装未显示潜航", ui.issues.is_empty() and ui._next_label() == "水面清扫 >")
	ui.reset()
	_check("重置后移除本次所有显示数据", ui._pages() == 0 and ui.report.is_empty() and ui.issues.is_empty())
	menu.free()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if passed == 24 and not failed else 1)
