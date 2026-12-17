extends SceneTree

## 单独核对选档层交接。系统通知与真实摇杆由独立场景旅程覆盖；此处主时钟、库存均为隔离夹具。
const START := 1700000000
const EXPECTED := 25
var game: GameRoot
var menu
var selected := 0
var cancelled := 0
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)
	return ok


func _frame() -> void:
	await process_frame
	await process_frame


func _shot(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _frame()
	await RenderingServer.frame_post_draw
	var filename := "res://dist/resume-slots-%s-%d.png" % [key, DisplayServer.window_get_size().x]
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _tap(rect: Rect2) -> void:
	menu.tap(rect.get_center())


func _digest() -> String:
	return FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))


func _start(seconds: int) -> Dictionary:
	var ticket := SaveManager.suspend(game.sim)
	if not ticket.ok or not SaveManager.set_test_time(START + seconds):
		return {}
	return menu.start_live_resume(game.sim, ticket.lease)


func _finish() -> void:
	for i in 200:
		if menu.offline.phase != &"running":
			return
		menu.pump_offline()


func _safe_picker() -> bool:
	return menu.visible and not menu._busy and menu._job == null and not menu._in_game \
		and menu.offline.phase == &"" and menu.offline.report.is_empty() \
		and menu._rows.size() == SaveManager.SLOT_COUNT and cancelled == 0


func _short_pause() -> void:
	var sim := game.sim
	var before := sim.snapshot()
	var stamp := SaveManager.current_generation()
	for offset in [0, -4]:
		var receipt := SaveManager.suspend(sim)
		if not receipt.ok:
			_check("成功建立暂停凭据", false)
			return
		var disk := _digest()
		SaveManager.set_test_time(START + offset)
		var result: Dictionary = menu.start_live_resume(sim, receipt.lease)
		_check("同秒或回拨不重开会话、不展示报告：%d" % offset, result.phase == &"skipped" and result.ok
			and result.code == (&"ok" if offset == 0 else &"rollback") and not menu.visible and game.sim == sim
			and menu._job == null and selected == 0 and cancelled == 0 and menu.offline.phase == &""
			and SaveManager.current_generation() == stamp and _digest() == disk and sim.snapshot() == before)
		SaveManager.set_test_time(START)


func _cancel_and_reselect() -> void:
	var sim := game.sim
	var ticket := SaveManager.suspend(sim)
	var disk := _digest()
	var before := sim.snapshot()
	SaveManager.set_test_time(START + 6)
	var result: Dictionary = menu.start_live_resume(sim, ticket.lease)
	if not _check("正秒只画结算层，不预读三档，不开启游戏内返回", result.get("phase") == &"running"
			and menu.visible and menu._busy and menu._rows.is_empty() and not menu._in_game
			and menu.offline.slot == 1 and menu.offline.total_ticks == 180 and menu.offline.report.is_empty()):
		return
	var current = menu._job
	_tap(menu.offline_cancel_rect())
	menu.pump_offline()
	_check("未绘出不吃取消或推进，同一任务不二次初始化",
		not menu.start_live_resume(sim, ticket.lease).ok and menu._job == current
		and menu.offline.completed_ticks == 0 and menu.offline.phase == &"running")
	await _frame()
	menu.pump_offline()
	_check("首个活动帧可观测到进度，未入账前旧档未动", menu.offline.completed_ticks > 0
		and menu.offline.completed_ticks < 180 and game.sim == sim and selected == 0
		and menu.offline.report.is_empty() and before == sim.snapshot() and disk == _digest())
	await _shot("running")
	_tap(menu.offline_cancel_rect())
	_tap(menu.slot_rect(2))
	_check("取消回强制选档，拒同帧另建及返回旧世界", _safe_picker() and menu._notice.is_empty()
		and menu.handoff_locked() and menu.back() and SaveManager.active_slot == 1 and game.sim == sim
		and selected == 0 and disk == _digest() and before == sim.snapshot())
	await _frame()
	_check("取消后只留安全选择页，无旧会话退路", not menu.back() and _safe_picker())
	await _shot("reselect")
	_tap(menu.slot_rect(1))
	await _frame()
	_finish()
	_tap(menu.offline_accept_rect())
	if not _check("手动继续只结算一次，报告未画出不能关闭", menu.visible and menu.offline.phase == &"done"
			and selected == 1 and game.sim != sim and game.sim.state.tick == before.tick + 180
			and menu.offline.report.produced == 2 and menu.offline.report.credited_seconds == 6):
		return
	await _frame()
	_tap(menu.offline_accept_rect())
	await _frame()
	_check("返回原继续路径可用，无重复结单", not menu.visible and cancelled == 0 and selected == 1)


func _live_report() -> void:
	var sim := game.sim
	var tick := sim.state.tick
	if not _check("第二轮真实返回时重新从刚保存的6秒起算", _start(12).get("phase") == &"running"
			and menu.offline.total_ticks == 180 and menu._rows.is_empty()):
		return
	await _frame()
	_finish()
	var check := Simulation.new()
	if not _check("成功落盘才交接候选、显示真实净变化", menu.visible and menu.offline.phase == &"done"
			and selected == 2 and game.sim != sim and game.sim.state.tick == tick + 180
			and SaveManager.load_into(check) and check.snapshot() == game.sim.snapshot()
			and menu.offline.report.material_delta == {"metal": -4, "plastic": -2} and menu.offline.report.produced == 2):
		return
	menu.pump_offline()
	menu.back()
	_check("再泵及未绘出返回不重发也不关闭", selected == 2 and menu.visible and menu.offline.phase == &"done")
	await _frame()
	_check("未确认报告不可被第二个后台结算替换", not menu.start_live_resume(sim, 0).ok
		and menu.visible and menu.offline.phase == &"done" and selected == 2)
	await _shot("done")
	_tap(menu.offline_next_rect())
	_tap(menu.offline_accept_rect())
	await _frame()
	_check("未装载档案卡的报告仍可翻页，连点不漏过确认", menu.offline.page == 1
		and menu.visible and menu.offline.drawn and menu._rows.is_empty())
	await _shot("detail")
	_tap(menu.offline_accept_rect())
	_check("按确认回到刚入账的会话，关闭同帧锁输入", not menu.visible and menu.handoff_locked()
		and menu.offline.phase == &"" and game.sim.state.tick == tick + 180 and selected == 2)
	await _frame()


func _broken_disk() -> void:
	var sim := game.sim
	var ticket := SaveManager.suspend(sim)
	var disk := _digest()
	var before := sim.snapshot()
	var temp := SaveManager.path(SaveManager.TEMP)
	if not _check("隔离暂停成功后阻塞临时文件", ticket.ok and SaveManager.is_test_directory()
			and DirAccess.make_dir_absolute(temp) == OK):
		return
	SaveManager.set_test_time(START + 18)
	menu.start_live_resume(sim, ticket.lease)
	await _frame()
	_finish()
	DirAccess.remove_absolute(temp)
	_check("结算落盘失败不发报告、不换会话、原盘不动", _safe_picker() and not menu._notice.is_empty()
		and game.sim == sim and selected == 2 and sim.snapshot() == before and disk == _digest())
	await _frame()
	await _shot("failed")
	_tap(menu.slot_rect(1))
	_check("故障提示先消除，不触发卡片", _safe_picker() and menu._notice.is_empty() and disk == _digest())
	_tap(menu.slot_rect(1))
	await _frame()
	_finish()
	await _frame()
	_tap(menu.offline_accept_rect())
	await _frame()
	_check("故障解除后只结原六秒", not menu.visible and game.sim.state.tick == before.tick + 180
		and game.sim != sim and selected == 3 and cancelled == 0)


func _conflict() -> void:
	var sim := game.sim
	var first := SaveManager.path(SaveManager.SAVE)
	if not _check("冲突夹具的候选已经启动", _start(24).get("phase") == &"running"):
		return
	var digest := _digest()
	var other := SaveManager.start_slot(2, "new", 71)
	await _frame()
	_finish()
	_check("另槽激活即拦截旧任务，两档均无越权覆盖", other.ok and _safe_picker() and selected == 3
		and not menu._notice.is_empty() and SaveManager.active_slot == 2 and game.sim == sim
		and FileAccess.get_sha256(first) == digest and SaveManager.slots()[1].tick == 0)
	await _frame()
	menu.open_resume_conflict("存档已变化，请重新选择")
	_tap(menu.slot_rect(3))
	_check("前台校验冲突复用安全页，旧触点不能自动选档", _safe_picker() and menu.handoff_locked()
		and menu._notice == "存档已变化，请重新选择" and selected == 3)
	await _frame()
	await _shot("conflict")
	_tap(menu.slot_rect(2))  # 关闭提示
	_tap(menu.slot_rect(2))  # 同秒手动继续
	await _frame()
	var current := game.sim
	var ticket := SaveManager.suspend(current)
	var previous := SaveManager.path(SaveManager.SAVE)
	var unchanged := _digest()
	var switched := SaveManager.start_slot(1, "continue")
	var refused: Dictionary = menu.start_live_resume(current, ticket.lease)
	_check("恢复前切槽：立即拒绝，不从其他进度补算或退回旧会话", ticket.ok and switched.ok
		and refused.phase == &"failed" and refused.code == &"stale_source" and _safe_picker()
		and not menu._notice.is_empty() and menu.handoff_locked() and selected == 4 and game.sim == current
		and _digest() == digest and FileAccess.get_sha256(previous) == unchanged)


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	menu = game._slots
	_tap(menu.slot_rect(1))
	await _frame()
	game._audio_enabled = false
	game._vibration_enabled = false
	menu.selected.connect(func(_value): selected += 1)
	menu.cancelled.connect(func(): cancelled += 1)
	_check("隐藏的选档界面提供后台恢复与来源冲突入口", not menu.visible
		and menu.has_method("start_live_resume") and menu.has_method("open_resume_conflict"))
	if not failed:
		game.sim.state.add_materials({"metal": 40, "plastic": 24})
		_check("隔离档开启实际自动制造", game.sim.submit({"type": "manufacture", "payload": {"amounts": [2, 1, 0]}}).ok
			and game.sim.submit({"type": "blueprint", "payload": {"action": "save"}}).ok
			and game.sim.submit({"type": "blueprint", "payload": {"action": "start", "id": "plan_1", "rev": 1}}).ok)
	if not failed:
		_short_pause()
	if not failed:
		await _cancel_and_reselect()
	if not failed:
		await _live_report()
	if not failed:
		await _broken_disk()
	if not failed:
		await _conflict()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))
