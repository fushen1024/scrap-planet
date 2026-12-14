extends "res://tests/test_android.gd"

## 仅在 Godot 桌面注入触点和不对称安全区。此测试不能替代手机、系统合成器和实测帧耗。
var safe: Rect2


func _frame() -> void:
	await process_frame
	await process_frame


func _capture(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	var filename := "res://dist/preview-safe-" + label + "-" + str(DisplayServer.window_get_size().x) + ".png"
	var image := root.get_texture().get_image()
	print("CAPTURE ", image.get_size(), " ", filename, " ", image.save_png(filename))


func _point(element: Control, rect: Rect2) -> Vector2:
	return element.get_transform() * rect.get_center()


func _fits(element: Control, buttons: Array) -> bool:
	for i in buttons.size():
		var box: Rect2 = buttons[i]
		var at: Rect2 = element.get_transform() * box
		if not box.has_area() or not safe.grow(0.01).encloses(at):
			return false
		for j in i:
			if box.intersects(buttons[j]):
				return false
	return true


func _tap(control: Control, rect: Rect2, finger := 0) -> void:
	var p := _point(control, rect)
	_touch(p, finger)
	_touch(p, finger, false)


func _disk() -> String:
	return FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE))


func _boot() -> bool:
	var menu := game._slots
	game._layout_controls(safe)
	await _frame()
	_check("缩放后的三个档位都在可达范围", menu.visible and _fits(menu, [
		menu.slot_rect(1), menu.slot_rect(2), menu.slot_rect(3)]))
	await _capture("slots")
	_tap(menu, menu.seed_rect(1))
	await _frame()
	var keys := [menu.seed_confirm_rect(), menu.seed_cancel_rect(), menu.random_rect(), menu.erase_rect()]
	for i in 10:
		keys.append(menu.digit_rect(i))
	_check("四个操作及十个数字互不遮挡", _fits(menu, keys))
	for digit in [3, 8, 1, 5, 7]:
		_tap(menu, menu.digit_rect(digit))
	await _frame()
	_check("非零原点缩放后自选种子逐位命中", menu._seed_text == "38157")
	await _capture("slot-seed")
	_tap(menu, menu.seed_confirm_rect())
	await _frame()
	var ready := not menu.visible and SaveManager.active_slot == 1 and game.sim.state.world_seed == 38157
	_check("只确认新建自选种子槽", ready and SaveManager.slots()[1].status == "empty")
	return ready


func _management(restore: bool) -> bool:
	var menu := game._slots
	var action := "restore" if restore else "replace"
	var label := "恢复旧档" if restore else "重新开始"
	var expected := 38157 if restore else ConfigLoader.DEFAULT_WORLD_SEED
	game._open_slots()
	game._layout_controls(safe)
	await _frame()
	_tap(menu, menu.manage_rect(1))
	await _frame()
	_check(label + " · 管理页按钮可达", menu.visible and _fits(menu, [
		menu.cancel_rect(), menu.restore_rect(), menu.replace_rect()]))
	if not restore:
		await _capture("manage")
	var original := game.sim
	var before := _disk()
	var item: Rect2 = menu.restore_rect() if restore else menu.replace_rect()
	var first := _point(menu, item)
	var second := _point(menu, menu.confirm_rect())
	# 第二根手指按在新页面确认键处，但用户尚未看见那一页。
	_touch(first, 1)
	_touch(second, 2)
	_touch(second, 2, false)
	_touch(first, 1, false)
	var waiting := menu.visible and menu._action == action and game.sim == original and _disk() == before
	_check(label + " · 同帧二指不能透过未显示的确认页改档", waiting)
	if not waiting:
		return false
	await _frame()
	_check(label + " · 确认与取消可达且不相交", _fits(menu, [menu.confirm_rect(), menu.cancel_rect()]))
	await _capture(action)
	_tap(menu, menu.cancel_rect())
	await _frame()
	_check(label + " · 取消只退回管理页且原档未变", menu.visible and menu._action == ""
		and menu._target == 1 and game.sim == original and _disk() == before)
	_tap(menu, item)
	await _frame()
	_tap(menu, menu.confirm_rect(), 3)
	await _frame()
	var committed := not menu.visible and game.sim != original and game.sim.state.world_seed == expected
	_check(label + " · 看过确认后下一触只执行一次", committed and SaveManager.slots()[0].world_seed == expected
		and SaveManager.slots()[1].status == "empty" and SaveManager.slots()[2].status == "empty")
	return committed


func _controls() -> void:
	game._layout_controls(safe)
	await _frame()
	var hud := game._hud
	var joy := game._joystick
	var transform := hud.get_transform()
	var tick := game.sim.state.tick
	_check("选档、主画面与摇杆共享同一安全边界", transform == joy.get_transform() and transform == game._slots.get_transform()
		and (transform * hud.size).is_equal_approx(safe.end))
	_check("工坊、取消与确认区域均完整可达", _fits(hud, [hud.workshop_rect(), hud.cancel_rect(), hud.confirm_rect()]))
	var origin := transform * joy.idle_center()
	_touch(Vector2(safe.position.x - 1, origin.y), 1)
	_check("刘海侧区域不能夺取摇杆", not joy._active)
	_touch(origin, 2)
	_drag(transform * (joy.idle_center() + Vector2(6, 0)), 2)
	_check("缩放后移动六个逻辑像素恰好半推", joy._active and game.sim._move_input.is_equal_approx(Vector2(0.5, 0)))
	_touch(transform * Vector2(hud.size.x - 30, 60), 3)
	_touch(origin, 2, false)
	await _frame()
	var cards := [hud.planet_rect()]
	for i in 4:
		cards.append(hud._menu_rect(i))
	for i in 20:
		cards.append(hud.region_rect(i))
	_check("第二指点地图释放摇杆，地图无移动残留", hud.is_region_open() and not joy._active
		and game.sim._move_input == Vector2.ZERO)
	_check("地图 20 区和 5 个菜单完整可点", _fits(hud, cards))
	await _capture("region")
	_tap(hud, hud._menu_rect(2))
	_tap(hud, hud.workshop_rect())
	await _frame()
	var w = game._workshop
	_check("工坊响应缩放后的真实触点", w.visible and _fits(hud, [Rect2(w._origin(), w.SIZE)]))
	var top := w._origin()
	_tap(hud, Rect2(top + Vector2(89, 5), Vector2(40, 22)))
	_check("工坊交易页有效", w.tab == 2)
	await _frame()
	await _capture("workshop")
	_tap(hud, Rect2(top + Vector2(264, 5), Vector2(43, 22)))
	_check("右上返回不误触场景", not w.visible and not joy._active)
	_touch(origin, 4)
	_drag(origin + Vector2(20, 0), 4)
	game._layout_controls(Rect2(Vector2(6, 12), safe.size))
	_drag(origin, 4)
	_touch(origin, 4, false)
	_check("安全区改变后旧指针失效，菜单操作不推进模拟", not joy._active
		and game.sim._move_input == Vector2.ZERO and game.sim.state.tick == tick)
	game._layout_controls(safe)
	await _frame()
	await _capture("world")


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	game._audio_enabled = false
	game._vibration_enabled = false
	safe = Rect2(Vector2(24, 7), root.get_visible_rect().size - Vector2(36, 38))
	print("DESKTOP ", DisplayServer.window_get_size(), " logical ", root.get_visible_rect().size, " safe ", safe)
	if await _boot() and await _management(false) and await _management(true):
		await _controls()
	game.free()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
