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


func _open_map() -> void:
	var hud := game._hud
	if hud.is_region_open():
		return
	var extent := GameHud.MINIMAP_SIZE
	_tap(hud, Rect2(hud.size.x - extent - GameHud.MINIMAP_MARGIN, 40, extent, extent))


## 地图热区由实际绘制发布。等待可点的那一帧，不能手写热区或直接调用菜单。
func _atlas_button(action: StringName) -> Rect2:
	for frame in range(8):
		var hud := game._hud
		var rect := hud._atlas.button(action)
		if hud.atlas_interactive() and rect.has_area():
			return rect
		await process_frame
	return Rect2()


func _menu() -> bool:
	_open_map()
	var options := await _atlas_button(&"menu")
	if not options.has_area():
		print("Atlas options did not appear")
		return false
	_tap(game._hud, options)
	var slots := await _atlas_button(&"slots")
	if not slots.has_area():
		print("Atlas slots button did not appear")
		return false
	_tap(game._hud, slots)
	return game._slots.visible


func _look(pos: Vector2) -> void:
	game.sim.state.robot.pos = pos
	game._hud._banner_t = -1
	game._hud.refresh(game.sim.query())
	game._update_camera(true)
	game._camera.force_update_scroll()


func _move(dir: Vector2, ticks: int) -> bool:
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	var joy := game._joystick
	var transform := joy.get_transform()
	var center := joy.idle_center()
	var touch := InputEventScreenTouch.new()
	touch.position = transform * center
	touch.index = 3
	touch.pressed = true
	game._input(touch)
	var drag := InputEventScreenDrag.new()
	drag.index = touch.index
	drag.position = transform * (center + dir * 29)
	game._input(drag)
	var held := joy._touch_index == 3 and game.sim._move_input.is_equal_approx(dir)
	for i in ticks:
		game._process(1.0 / 30.0)
	touch.pressed = false
	game._input(touch)
	return held and not joy._active and game.sim._move_input == Vector2.ZERO


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	var slots := game._slots
	_check("正式入口优先选档", slots.visible and game._hud == null)
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	game._process(1.0)
	_check("启动挂起不写空档", not SaveManager.has_save())
	await _shot("boot")
	# 第一槽是旧生成器原生地形的合成存档；第二槽通过实际菜单新建 v4 世界。
	var legacy := SaveManager.start_slot(1, "new", ConfigLoader.DEFAULT_WORLD_SEED)
	slots.open(false)
	_select(1)
	_check("点击继续旧档，从同一首区旧生成地形开始", legacy.ok and not slots.visible and SaveManager.has_save()
		and game.sim.state.level_id == 1 and game.sim.state.world_size == Vector2i.ZERO and game._geo == null)
	if failed:
		game.queue_free()
		await process_frame
		quit(1)
		return
	var first := game.sim
	var visits := first.query({"kind": &"visited"})
	var waypoints := first.query({"kind": &"waypoints"})
	first.state.add_cargo("crushed_can", 2)
	var first_cargo := first.state.cargo.duplicate()
	_look(Vector2(60.5, 19.5))
	_check("在旧路口之外可预览邻区，但不授予到访或快移", game._neighbor_id == 2
		and game._neighbor != null and not visits.has(2) and not waypoints.has(2)
		and first.query({"kind": &"visited"}) == visits and first.query({"kind": &"waypoints"}) == waypoints)
	await _shot("ridge")
	_open_map()
	await _shot("map")
	var entered := await _menu()
	var tick := first.state.tick
	game._process(2.0)
	_check("点已绘制的地图选项与存档，进入存档页暂停游戏并落盘",
		entered and slots.visible and first.state.tick == tick and not game._save_game())
	game.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	_check("系统返回回到原区域菜单", not slots.visible and game._hud.is_region_open() and game.sim == first)
	await _menu()
	_select(2)
	_check("点空档独立开局，真实 v4 世界只访问首区", game.sim != first and SaveManager.active_slot == 2
		and game.sim.state.level_id == 1 and game.sim.state.generator_version == ConfigLoader.CONTINUITY_GENERATOR_VERSION
		and game.sim.state.world_size == ConfigLoader.DEFAULT_WORLD_SIZE and game.sim.query({"kind": &"visited"}) == {1: true}
		and game.sim.query({"kind": &"waypoints"}) == {1: true} and game.sim.state.used_capacity() == 0)
	_check("无旧邻区和路线残影，新世界使用分页地表", game._neighbor == null and game._neighbor_id == 0
		and game._world_view.navigation.is_empty() and game._geo != null
		and game._geo.version == ConfigLoader.CONTINUITY_GENERATOR_VERSION and game._world_view.terrain_stats().pages > 0)
	_check("废弃模拟不能覆盖新档", not SaveManager.save(first))
	game.sim.state.add_cargo("crushed_can", 1)
	await _menu()
	await _shot("slots")
	_select(1)
	_check("旧档还原原坐标、确切货物及真实访问和快移点", game.sim.state.robot.pos == Vector2(60.5, 19.5)
		and game.sim.state.cargo == first_cargo and game.sim.state.used_capacity() == 2 and game._geo == null
		and game.sim.query({"kind": &"visited"}) == visits and game.sim.query({"kind": &"waypoints"}) == waypoints)
	_check("切回原档重建预览", game._neighbor_id == 2 and game._neighbor.sim.state.level_id == 2)
	_look(Vector2(62.5, 22.5))
	var touched := _move(Vector2.RIGHT, 16)
	_check("真触控入口不能直接穿过旧地形岩堆", touched and game.sim.state.level_id == 1 and game.sim.state.robot.pos.x < 63)
	touched = _move(Vector2.UP, 36)
	touched = _move(Vector2.RIGHT, 31) and touched
	_check("实际用摇杆绕开岩堆后跨区携货并登记到访", touched and game.sim.state.level_id == 2
		and game.sim.state.robot.pos.y < 21 and int(game.sim.state.cargo.get("crushed_can", 0)) >= 2
		and game.sim.query({"kind": &"visited"}).has(2))
	touched = _move(Vector2.LEFT, 33)
	_check("反向跨区仍可继续驾驶并保留二区快移点", touched and game.sim.state.level_id == 1 and game._neighbor_id == 2
		and game.sim.query({"kind": &"waypoints"}).has(2))
	_look(Vector2(16.5, 3.5))
	_check("北岸水湾预览", game._neighbor_id == 6 and game._camera.limit_top < 0)
	await _shot("bay")
	touched = _move(Vector2.UP, 43)
	_check("绕过水湾从北侧登陆", touched and game.sim.state.level_id == 6
		and game._neighbor_id == 1 and game._camera.limit_bottom > 1024)
	var north_pos: Vector2 = game.sim.state.robot.pos
	var north_cargo := game.sim.state.cargo.duplicate()
	await _menu()
	_select(2)
	_check("第二档重读仍是 v4，货物、地名及尺寸无串档", game.sim.state.level_id == 1
		and game.sim.state.generator_version == ConfigLoader.CONTINUITY_GENERATOR_VERSION
		and game.sim.state.cargo == {"crushed_can": 1} and game.sim.state.used_capacity() == 1
		and game.sim.state.world_size == ConfigLoader.DEFAULT_WORLD_SIZE and SaveManager.active_slot == 2)
	await _menu()
	_select(1)
	_check("跨区旧存档重读保留真实北岸、位置、载货和到访", game.sim.state.level_id == 6 and game._neighbor_id == 1
		and game.sim.state.robot.pos == north_pos and game.sim.state.cargo == north_cargo
		and int(north_cargo.get("crushed_can", 0)) >= 2 and game.sim.query({"kind": &"visited"}).has(6))
	if OS.get_cmdline_user_args().has("--capture"):
		# 单独的只取景合成会话，不再使用已移除的调试快移，也不改任何槽。
		var wetland := Simulation.new()
		wetland.setup(ConfigLoader.load_level_config(9, game.sim.state.world_seed))
		game._start_session(wetland)
		_look(Vector2(60.5, 20.5))
		await _shot("wetland")
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
