extends "res://tests/test_industry_journey.gd"

## 正式选档与工坊入口，不注入物资。只在独立测试目录调模拟时钟和制造写盘故障。
const START := 1700000000


func _picture(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	var filename := "res://dist/offline-ui-" + key + "-" + str(DisplayServer.window_get_size().x) + ".png"
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _finish(menu) -> void:
	for i in 2000:
		if menu.offline.phase != &"running":
			return
		game._process(1.0 / 60.0)
		if i % 20 == 19:
			await _draw_frame()
	_check("有限窗口应在预算内完成", false)


## 纯排版边界，不进入主场景、写入测试存档或充当真实结算。
func _layout(menu) -> void:
	var model = menu.offline.get_script().new()
	var summary := {"credited_seconds": 1, "capped": false,
		"material_delta": {"metal": -4, "organic": -9, "plastic": -2},
		"product_delta": {"bearing/1": 1, "bearing/2": 1}}
	model.show_report(summary)
	_check("三种材料与两档成品整页可查，品质不合并", model._pages() == 1 and model.rows.size() == 5
		and model.rows[3].name == "优秀 · 精密轴承" and model.rows[4].name == "稀有 · 精密轴承")
	summary.product_delta["casing/4"] = -1
	model.show_report(summary)
	model.turn(1)
	model.turn(1)
	_check("更多货号可翻页，负成品如实列示", model.page == 2 and model.rows.size() == 6 and model.rows.back().delta == "-1")
	model.turn(1)
	_check("最后一页回概览，不累计或修改交易", model.page == 0 and model.report == summary)
	var fits := true
	for size in [Vector2(320, 180), Vector2(320, 192), Vector2(424, 192), Vector2(532, 240)]:
		var bounds := Rect2(Vector2.ZERO, size)
		fits = fits and bounds.encloses(model.cancel_rect(size)) and bounds.encloses(model.accept_rect(size)) \
			and bounds.encloses(model.next_rect(size)) and bounds.encloses(model.prev_rect(size)) \
			and not model.next_rect(size).intersects(model.accept_rect(size)) \
			and not model.next_rect(size).intersects(model.prev_rect(size))
	_check("窄屏与长屏报告、翻页及取消触区均可达", fits)


func _story(menu) -> void:
	if not _check("选档页接入可取消的离线结算", menu.has_method("offline_cancel_rect") and menu.get("offline") != null):
		return
	_layout(menu)
	_tap(menu.slot_rect(1))
	if not _check("新建档直接开始，正常采集并收取材料", not menu.visible and await _gather()):
		return
	await _panel(62, 16)
	await _panel(148, 48)
	await _panel(148, 48)
	await _panel(148, 76)
	await _panel(240, 134)
	await _panel(192, 16)
	await _panel(218, 46)
	await _panel(225, 131)
	await _panel(284, 15)
	var state := game.sim.state
	if not _check("制造轴承并存图开工", state.industry.production.running and _only_product("bearing")):
		return
	var initial := state.tick
	var path := SaveManager.path(SaveManager.SAVE)
	game._open_slots()
	var disk := FileAccess.get_file_as_string(path)
	_tap(menu.slot_rect(2))
	game._open_slots()
	var original := game.sim
	var before := game.sim.snapshot()
	var second := SaveManager.path(SaveManager.SAVE)
	var other := FileAccess.get_file_as_string(second)
	var overlay = menu.offline
	if not _check("第二槽保持可用，独立时钟前进六秒", SaveManager.active_slot == 2 and SaveManager.set_test_time(START + 6)):
		return
	_tap(menu.slot_rect(1))
	_tap(menu.slot_rect(3))
	_tap(menu.offline_cancel_rect())
	game._process(1.0)
	if not _check("绘制前禁止二指取消、切档及抢先完成", overlay.phase == &"running" and overlay.total_ticks == 180
			and overlay.completed_ticks == 0 and overlay.report.is_empty() and menu.visible and menu._busy
			and SaveManager.active_slot == 2 and game.sim == original and SaveManager.slots()[2].status == "empty"):
		return
	await _draw_frame()
	await _picture("running")
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game._process(1.0)
	_check("后台冻结候选，不写任何槽位", overlay.completed_ticks == 0 and FileAccess.get_file_as_string(path) == disk
		and FileAccess.get_file_as_string(second) == other)
	game.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	game._process(1.0 / 60.0)
	await _draw_frame()
	_check("首个活动帧可观测到部分进度，未入账前仍可撤销", overlay.completed_ticks > 0
		and overlay.completed_ticks < overlay.total_ticks and overlay.phase == &"running"
		and overlay.report.is_empty() and FileAccess.get_file_as_string(path) == disk and game.sim == original)
	await _picture("active")
	_tap(menu.offline_cancel_rect())
	_tap(menu.slot_rect(1))
	await _draw_frame()
	_check("点取消保留原会话、原盘和选择页，不透传同帧轻触", overlay.phase == &"" and not menu._busy
		and game.sim == original and before == game.sim.snapshot() and FileAccess.get_file_as_string(path) == disk)
	_tap(menu.slot_rect(1))
	await _draw_frame()
	game.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await _draw_frame()
	_check("系统返回也可取消，不关闭选档页", menu.visible and not menu._busy and overlay.report.is_empty()
		and SaveManager.active_slot == 2 and FileAccess.get_file_as_string(path) == disk)
	var dir := DirAccess.open(SaveManager.directory)
	if not _check("用独立临时路径模拟磁盘不可写", SaveManager.is_test_directory() and dir.make_dir(SaveManager.TEMP) == OK):
		return
	_tap(menu.slot_rect(1))
	await _draw_frame()
	await _finish(menu)
	await _draw_frame()
	_check("提交失败只提示错误，不提前发报告、不换会话、不改目标档",
		menu.visible and not menu._notice.is_empty() and overlay.report.is_empty() and not menu._busy
		and SaveManager.active_slot == 2 and game.sim == original and game.sim.snapshot() == before
		and FileAccess.get_file_as_string(path) == disk and FileAccess.get_file_as_string(second) == other)
	await _picture("failed")
	if not _check("临时故障解除", dir.rename(SaveManager.TEMP, "write-test-closed") == OK):
		return
	_tap(menu.return_rect())
	_tap(menu.return_rect())
	_check("返回原会话可用，未出现残留输入", game.sim == original and game._hud.is_region_open()
		and not menu.visible and not game._joystick._active)
	game._open_slots()
	_tap(menu.slot_rect(1))
	await _draw_frame()
	await _finish(menu)
	_tap(menu.offline_accept_rect())
	if not _check("写盘后切至一槽且只推进 180 步，报告绘制前不能关闭",
			overlay.phase == &"done" and menu.visible and SaveManager.active_slot == 1 and game.sim != original
			and game.sim.state.tick == initial + 180 and FileAccess.get_file_as_string(path) != disk):
		return
	await _draw_frame()
	var loaded := Simulation.new()
	var report: Dictionary = overlay.report
	_check("已入账报告与重开一致，自动制造两件同时消耗原料", SaveManager.load_into(loaded)
		and loaded.snapshot() == game.sim.snapshot() and report.credited_seconds == 6 and not report.capped
		and report.produced == 2 and report.material_delta == {"metal": -4, "plastic": -2}
		and report.coin_delta == 0 and report.sold == 0)
	await _picture("summary")
	_tap(menu.offline_next_rect())
	_tap(menu.offline_accept_rect())
	await _draw_frame()
	var labels: String = str(overlay.rows)
	_check("库存明细显示负材料、正成品及其品质，二指不跳过报告",
		menu.visible and overlay.page == 1 and labels.contains("-4") and labels.contains("-2")
		and labels.contains("精密轴承") and labels.contains("+"))
	await _picture("detail")
	game._process(1.0)
	_check("查看时不推进世界", game.sim.state.tick == initial + 180)
	_tap(menu.offline_accept_rect())
	_touch(game._hud.workshop_rect().get_center(), 2)
	_check("关闭后同帧触点不穿透到工坊", not menu.visible and not game._workshop.visible
		and overlay.report.is_empty() and overlay.phase == &"")
	await _draw_frame()
	_touch(game._hud.workshop_rect().get_center())
	_check("下一帧正常操作工坊", game._workshop.visible)
	await _draw_frame()
	await _panel(284, 15)
	game._open_slots()
	_tap(menu.slot_rect(1))
	_check("同一时间再次继续，没有重复入账或报告", not menu.visible and game.sim.state.tick == initial + 180 and overlay.report.is_empty())
	game._open_slots()
	SaveManager.set_test_time(START)
	_tap(menu.slot_rect(1))
	_check("时钟回拨不增加进度", not menu.visible and game.sim.state.tick == initial + 180 and overlay.report.is_empty())
	game._open_slots()
	SaveManager.set_test_time(START + 13 * 3600)
	_tap(menu.slot_rect(2))
	await _draw_frame()
	if not _check("二槽空闲十三小时最多按十二小时结算", overlay.phase == &"running"
			and overlay.total_ticks == 43200 * 30 and overlay.capped):
		return
	await _picture("capped-progress")
	await _finish(menu)
	await _draw_frame()
	_check("无产出的长时窗口仍如实显示零收益", overlay.phase == &"done" and overlay.report.capped
		and overlay.report.credited_seconds == 43200 and overlay.report.coin_delta == 0
		and overlay.report.produced == 0 and overlay.rows.is_empty() and game.sim.state.tick == 43200 * 30)
	await _picture("capped")
	game.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	_check("系统返回关闭已入账报告，不回退结算", not menu.visible and game.sim.state.tick == 43200 * 30)


func _run() -> void:
	_boot()
	await _story(game._slots)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
