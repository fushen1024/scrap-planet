extends "res://tests/test_android.gd"

## Q 桌面事件注入，不代替 Android 真机。正式选槽，准备库存夹具后通过命令取得已付炉时。
const START := 1700000000
const OUT := Node.NOTIFICATION_APPLICATION_FOCUS_OUT
const PAUSE := Node.NOTIFICATION_APPLICATION_PAUSED
const IN := Node.NOTIFICATION_APPLICATION_FOCUS_IN
const RESUME := Node.NOTIFICATION_APPLICATION_RESUMED
const BACK := Node.NOTIFICATION_WM_GO_BACK_REQUEST


func _drawn() -> void:
	await process_frame
	await process_frame


func _tap(control: Control, rect: Rect2, finger := 3) -> void:
	var pixel := control.get_transform() * rect.get_center()
	_touch(pixel, finger)
	_touch(pixel, finger, false)


func _command(kind: String, data: Dictionary) -> bool:
	return game.sim.submit({"type": kind, "payload": data}).ok


func _writes() -> int:
	return SaveManager._writes.get(1, 0)


func _digest(name: String) -> String:
	var path := SaveManager.path(name)
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""


func _disk() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE)))


func _quiet() -> bool:
	return not game._joystick._active and game.sim._move_input == Vector2.ZERO


func _press_stick() -> void:
	var joy := game._joystick
	var at := joy.get_transform() * joy.idle_center()
	_touch(at, 2)
	_drag(at + Vector2(32, 0), 2)


func _boot() -> bool:
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	game._audio_enabled = false
	game._vibration_enabled = false
	await _drawn()
	_tap(game._slots, game._slots.slot_rect(1))
	await _drawn()
	if game._slots.visible or not SaveManager.is_test_directory() or SaveManager.active_slot != 1 or _writes() != 1:
		return false
	var w := game.sim.state
	w.add_materials({"metal": 7, "plastic": 4, "organic": 2})
	if not _command("power_install", {"world_seed": w.world_seed, "level_id": 1, "kind": "biomass"}) \
			or not _command("set_power", {"source_id": "starter", "enabled": false}) \
			or not _command("manufacture", {"amounts": [2, 1, 0]}) \
			or not _command("blueprint", {"action": "save"}) \
			or not _command("blueprint", {"action": "start", "id": "plan_1", "rev": 1}):
		return false
	game.sim.advance_to(90)
	return _command("blueprint", {"action": "stop"}) and w.power.snapshot().grid.fuel == {"region_01": 210} \
		and w.material_count("organic") == 1 and w.industry.production.job.is_empty()


func _depart(first: int, second: int) -> void:
	game._process(0.021)
	_press_stick()
	_check("暂停前真触点已半途推动摇杆", game._joystick._active and game.sim._move_input.x > 0.9)
	game._save_timer = 0.01
	game.notification(first)
	game.notification(first)
	if second:
		game.notification(second)
		game.notification(second)
	_press_stick()
	game._process(15.0)


func _old_pointer() -> void:
	var joy := game._joystick
	var at := joy.get_transform() * joy.idle_center()
	_drag(at + Vector2(32, 0), 2)
	_touch(at, 2, false, true)


func _no_credit(label: String, start: int, elapsed: int, down: Array, up: Array) -> void:
	SaveManager.set_test_time(start)
	var original := game.sim
	var before := original.snapshot()
	var writes := _writes()
	var main := _digest(SaveManager.SAVE)
	_depart(down[0], down[1])
	var kept := _digest(SaveManager.SAVE)
	_check(label + " · 首次离开保存一次，后续通知不再轮转备份", _quiet() and game._accumulator == 0.0
		and _writes() == writes + 1 and _digest(SaveManager.BACKUP) == main and _disk().last_wall_time == start
		and game.sim.snapshot() == before)
	SaveManager.set_test_time(start + elapsed)
	for what in up:
		game.notification(what)
		game.notification(what)
	_old_pointer()
	_press_stick()
	_tap(game._hud, game._hud.workshop_rect())
	_check(label + " · 完整通知到首个活动帧之间仍锁住触点", _quiet() and not game._workshop.visible)
	game._process(600.0)
	_check(label + " · 不开结算层、不换会话、不把首帧大 delta 追到模拟中", game.sim == original
		and not game._slots.visible and _quiet() and game.sim.snapshot() == before and game._accumulator == 0.0)
	_check(label + " · 不再写盘，水位和主备正文均未变化", _writes() == writes + 1
		and _digest(SaveManager.SAVE) == kept and _digest(SaveManager.BACKUP) == main and _disk().last_wall_time == start)
	await _drawn()
	game._process(0.035)
	_check(label + " · 下一正常帧仅一步，余燃和机器人位置不变", game.sim.state.tick == before.tick + 1
		and game.sim.state.robot.pos == Vector2(before.robot.x, before.robot.y)
		and game.sim.state.power.snapshot().grid.fuel == before.power.grid.fuel
		and game.sim.state.material_count("organic") == 1 and _writes() == writes + 1 and _quiet())


func _retry(original: Simulation, checkpoint: String, old_main: String, writes: int) -> bool:
	var menu := game._slots
	game.notification(BACK)
	_tap(menu, menu.slot_rect(2))
	var waiting := menu.visible and not menu._busy and not menu._in_game and menu.offline.phase == &""
	_check("系统返回取消未交割候选，留在独立选档页，二指不能同帧开第二槽", waiting
		and menu.handoff_locked() and SaveManager.slots()[1].status == "empty" and menu.offline.report.is_empty())
	_check("取消没有回到旧会话、补发回执或再存一次", game.sim == original and _quiet()
		and _writes() == writes + 1 and _digest(SaveManager.SAVE) == checkpoint and _digest(SaveManager.BACKUP) == old_main)
	if not waiting:
		return false
	await _drawn()
	_tap(menu, menu.slot_rect(1))
	var again := menu.visible and menu.offline.phase == &"running" and menu.offline.total_ticks == 90
	_check("同一存档重新选择只重试原来的三秒", again and _writes() == writes + 1)
	await _drawn()
	return again


func _positive(cancel: bool) -> void:
	var original := game.sim
	var before := original.snapshot()
	var main := _digest(SaveManager.SAVE)
	var writes := _writes()
	_depart(PAUSE if cancel else OUT, OUT if cancel else PAUSE)
	var checkpoint := _digest(SaveManager.SAVE)
	_check("重复失焦与暂停只写一次，清空摇杆、意图和帧债", _quiet() and game._accumulator == 0.0
		and _writes() == writes + 1 and _digest(SaveManager.BACKUP) == main and game.sim.snapshot() == before)
	SaveManager.set_test_time(START + 3)
	var first := IN if cancel else RESUME
	var last := RESUME if cancel else IN
	game.notification(first)
	game.notification(first)
	_press_stick()
	game._process(120.0)
	_check("只恢复一项仍冻结，不抢跑或轮换主备", _quiet() and not game._slots.visible
		and _writes() == writes + 1 and _digest(SaveManager.SAVE) == checkpoint and game.sim.snapshot() == before)
	game.notification(last)
	game.notification(last)
	_press_stick()
	_tap(game._hud, game._hud.workshop_rect())
	game.notification(BACK)
	_check("恢复帧处理前不抢按、不退出、不额外落盘", _quiet() and not game._workshop.visible
		and _writes() == writes + 1 and game.sim == original)
	game._process(120.0)
	var menu := game._slots
	var running := menu.visible and menu._busy and menu.offline.phase == &"running"
	_check("全恢复从暂停水位开一次九十步结算，不回落到普通游戏", running
		and menu.offline.total_ticks == 90 and game.sim == original)
	if not running:
		return
	game.notification(BACK)
	_tap(menu, menu.offline_cancel_rect())
	_tap(game._hud, game._hud.workshop_rect())
	_press_stick()
	game._process(120.0)
	_check("未绘出时原触点和大 delta 不能取消、移动或触发工坊", _quiet() and not game._workshop.visible
		and menu.visible and menu.offline.completed_ticks == 0 and _writes() == writes + 1)
	await _drawn()
	if cancel and not await _retry(original, checkpoint, main, writes):
		return
	for i in 200:
		if menu.offline.phase != &"running":
			break
		game._process(1.0 / 60.0)
	var done := menu.visible and menu._busy and menu.offline.phase == &"done"
	_check("只结算九十步，旧机器人不移动，余炉与有机材料不变", done and game.sim != original
		and game.sim.state.tick == before.tick + 90 and game.sim.state.power.snapshot().grid.fuel == {"region_01": 210}
		and game.sim.state.robot.pos == Vector2(before.robot.x, before.robot.y)
		and game.sim.state.material_count("organic") == 1 and _quiet())
	if not done:
		print("RESUME PHASE ", menu.offline.phase, " ", menu._notice)
		return
	var settled := _digest(SaveManager.SAVE)
	_check("只有暂停和交割两次写入，备份恰好为暂停档", _writes() == writes + 2 and settled != checkpoint
		and _digest(SaveManager.BACKUP) == checkpoint and _disk().last_wall_time == START + 3
		and _disk().tick == before.tick + 90 and menu.offline.report.credited_seconds == 3)
	_tap(menu, menu.offline_accept_rect())
	game._process(300)
	_check("报告未绘制禁止确认或大步透传", menu.visible and menu.offline.phase == &"done"
		and game.sim.state.tick == before.tick + 90 and _writes() == writes + 2)
	await _drawn()
	if cancel:
		_tap(menu, menu.offline_accept_rect())
	else:
		game.notification(BACK)
	_press_stick()
	_tap(game._hud, game._hud.workshop_rect())
	_check("报告返回当帧仍独占输入，不能误走或打开工坊", not menu.visible and menu.handoff_locked()
		and _quiet() and not game._workshop.visible and _writes() == writes + 2)
	await _drawn()
	game.notification(IN)
	game.notification(RESUME)
	_old_pointer()
	game._process(0.002)
	game._process(0.035)
	_check("重复已恢复通知与旧手指抬起不重启结算或再写档", _quiet() and not menu.visible
		and game.sim.state.tick == before.tick + 91 and _digest(SaveManager.SAVE) == settled
		and _digest(SaveManager.BACKUP) == checkpoint and _writes() == writes + 2)
	var returned: Vector2 = game.sim.state.robot.pos
	_press_stick()
	game._process(0.035)
	_touch(Vector2.ZERO, 2, false)
	_check("新触点恢复正常移动，松开即时停步", game.sim.state.robot.pos.x > returned.x and _quiet())


func _run() -> void:
	for case in 3:
		if case > 0:
			SaveManager.use_test_directory()
		var ready := await _boot()
		_check("正式新档经单次制造留下已付余炉与真实库存", ready)
		if ready:
			if case == 0:
				await _no_credit("只丢焦点", START, 9, [OUT, 0], [IN])
				await _no_credit("同秒切回", START + 9, 0, [PAUSE, 0], [RESUME])
				await _no_credit("暂停后回拨", START + 10, -60, [PAUSE, OUT], [IN, RESUME])
			else:
				await _positive(case == 2)
		game.free()
		await _drawn()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
