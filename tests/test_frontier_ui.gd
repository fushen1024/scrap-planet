extends SceneTree

var game: GameRoot
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _shot(key: String) -> void:
	await process_frame
	await process_frame
	if DisplayServer.get_name() != "headless" and OS.get_cmdline_user_args().has("--capture"):
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://dist/android/v042-" + key + ".png")


func _tap(control: Control, rect: Rect2) -> void:
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	var event := InputEventScreenTouch.new()
	event.position = control.get_transform() * rect.get_center()
	event.pressed = true
	game._input(event)
	event.pressed = false
	game._input(event)


func _select(id: int) -> void:
	_tap(game._slots, game._slots.slot_rect(id))
	game._audio_enabled = false
	game._vibration_enabled = false


func _menu() -> void:
	game._open_region_select()
	_tap(game._hud, game._hud._menu_rect(3))


func _look(pos: Vector2) -> void:
	game.sim.state.robot.pos = pos
	game._hud._banner_t = -1
	game._hud.refresh(game.sim.query())
	game._update_camera(true)
	game._camera.force_update_scroll()


func _move(dir: Vector2, ticks: int) -> void:
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	var joy := game._joystick
	var origin := joy.idle_center()
	joy.press(origin, 3)
	joy.drag(origin + dir * 29, 3)
	for i in ticks:
		game._process(1.0 / 30.0)
	joy.release(3)


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	var slots := game._slots
	_check("正式入口优先选档", slots.visible and game._hud == null)
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	game._process(1.0)
	_check("启动挂起不写空档", not SaveManager.has_save())
	await _shot("boot")
	_select(1)
	_check("新档从第一区开始", not slots.visible and SaveManager.has_save() and game.sim.state.level_id == 1)
	var first := game.sim
	first.unlocked_level = 12
	first.state.add_cargo("crushed_can", 2)
	_look(Vector2(60.5, 19.5))
	_check("在旧路口之外预览邻区", game._neighbor_id == 2 and game._neighbor != null)
	await _shot("ridge")
	game._open_region_select()
	await _shot("map")
	_tap(game._hud, game._hud._menu_rect(3))
	var tick := first.state.tick
	game._process(2.0)
	_check("进入存档页暂停游戏并落盘", slots.visible and first.state.tick == tick and not game._save_game())
	game.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	_check("系统返回回到原区域菜单", not slots.visible and game._hud.is_region_open() and game.sim == first)
	_menu()
	_select(2)
	_check("切到空档独立开局", game.sim != first and game.sim.unlocked_level == 1 and game.sim.state.used_capacity() == 0)
	_check("无旧邻区和路线残影", game._neighbor == null and game._world_view.navigation.is_empty())
	_check("废弃模拟不能覆盖新档", not SaveManager.save(first))
	game.sim.state.add_cargo("crushed_can", 1)
	_menu()
	await _shot("slots")
	_select(1)
	_check("旧档还原位置、货物和解锁", game.sim.state.robot.pos == Vector2(60.5, 19.5) and game.sim.state.used_capacity() == 2 and game.sim.unlocked_level == 12)
	_check("切回原档重建预览", game._neighbor_id == 2 and game._neighbor.sim.state.level_id == 2)
	_look(Vector2(62.5, 22.5))
	_move(Vector2.RIGHT, 16)
	_check("不能直接穿过岩堆", game.sim.state.level_id == 1 and game.sim.state.robot.pos.x < 63)
	_move(Vector2.UP, 36)
	_move(Vector2.RIGHT, 31)
	_check("实际用摇杆绕开岩堆后跨区携货", game.sim.state.level_id == 2 and game.sim.state.robot.pos.y < 21 and game.sim.state.used_capacity() >= 2)
	_move(Vector2.LEFT, 33)
	_check("反向跨区仍可继续驾驶", game.sim.state.level_id == 1 and game._neighbor_id == 2)
	_look(Vector2(16.5, 3.5))
	_check("北岸水湾预览", game._neighbor_id == 6 and game._camera.limit_top < 0)
	await _shot("bay")
	_move(Vector2.UP, 43)
	_check("绕过水湾从北侧登陆", game.sim.state.level_id == 6 and game._neighbor_id == 1 and game._camera.limit_bottom > 1024)
	_menu()
	_select(2)
	_check("第二档重读无串档", game.sim.state.level_id == 1 and game.sim.state.used_capacity() == 1 and SaveManager.active_slot == 2)
	_menu()
	_select(1)
	_check("跨区存档重读保留新区域", game.sim.state.level_id == 6 and game._neighbor_id == 1)
	if OS.get_cmdline_user_args().has("--capture"):
		game.sim.state.cargo.clear()
		game._jump_to_level(10)
		_look(Vector2(60.5, 20.5))
		await _shot("wetland")
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
