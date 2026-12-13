extends SceneTree

## 集成冒烟测试：实例化真正的 game.tscn，让主循环跑若干帧，
## 模拟摇杆输入，检查机器人位移、事件产生、HUD 视图不报错。
## 运行：godot --headless --path <项目> --script res://tests/test_scene.gd

var _game: Node
var _frames := 0
var _start_pos := Vector2.ZERO
var _moved_pos := Vector2.ZERO
var _tick_before := 0
var _passed := 0
var _failed := 0


func _init() -> void:
	print("==== 场景集成测试 ====")
	SaveManager.use_test_directory()
	var packed: Resource = load("res://scenes/game/game.tscn")
	if packed == null:
		print("  [FAIL] 场景加载失败")
		quit(1)
		return
	var node: Node = packed.instantiate()
	if node == null:
		print("  [FAIL] 场景实例化失败")
		quit(1)
		return
	_game = node
	root.add_child(_game)
	print("  场景已实例化，节点数 %d" % _count_nodes(_game))


func _process(_delta: float) -> bool:
	_frames += 1

	if _frames == 5:
		var sim = _game.get("sim")
		_check("Simulation 已装配", sim != null)
		if sim != null:
			_start_pos = sim.state.robot["pos"]
			_tick_before = sim.state.tick
			# 主循环已在推进，帧率波动会让这个值变化，只检查它有效且非负
			_check("tick 已开始推进", _tick_before >= 0)
			_check("地面垃圾已加载", sim.state.wastes.size() > 0)
		# 模拟把摇杆推到右边
		_game.call("_on_joystick_changed", Vector2.RIGHT)

	if _frames == 65:
		var sim = _game.get("sim")
		_moved_pos = sim.state.robot["pos"]
		_check("主循环在推进 tick", sim.state.tick > _tick_before)
		_check("机器人向右移动了", _moved_pos.x > _start_pos.x + 0.5)

	if _frames == 70:
		var sim = _game.get("sim")
		var view: Dictionary = sim.query({"kind": &"collection"})
		_check("视图可查询", view.has("robot") && view.has("waste"))
		_check("HUD 已建立", _find_child_by_name(_game, "Hud") != null)
		_check("摇杆已建立", _find_child_by_name(_game, "Joystick") != null)

		# 远离处理场时卸载应被拒绝：货舱和处理场库存都不能变
		var cargo_before := 0
		for item_id in sim.state.cargo.keys():
			cargo_before += int(sim.state.cargo[item_id])
		var facility: Dictionary = sim.state.get_facility("facility_starter")
		var input_before := 0
		for item_id in facility.get("input", {}).keys():
			input_before += int(facility["input"][item_id])

		_game.call("_on_unload_requested")

		var cargo_after := 0
		for item_id in sim.state.cargo.keys():
			cargo_after += int(sim.state.cargo[item_id])
		var facility2: Dictionary = sim.state.get_facility("facility_starter")
		var input_after := 0
		for item_id in facility2.get("input", {}).keys():
			input_after += int(facility2["input"][item_id])

		_check("远离处理场时卸载被拒绝", cargo_after == cargo_before && input_after == input_before)

		_check_gameplay(sim)
		_game.queue_free()

	if _frames == 85:
		print("")
		print("通过 %d 项，失败 %d 项" % [_passed, _failed])
		quit(0 if _failed == 0 else 1)
		return true

	return false


func _count_nodes(node: Node) -> int:
	var n := 1
	for c in node.get_children():
		n += _count_nodes(c)
	return n


func _find_child_by_name(node: Node, target: String) -> Node:
	if node.name == target:
		return node
	for c in node.get_children():
		var found := _find_child_by_name(c, target)
		if found != null:
			return found
	return null


func _check(label: String, ok: bool) -> void:
	if ok:
		_passed += 1
		print("  [PASS] ", label)
	else:
		_failed += 1
		print("  [FAIL] ", label)

func _check_gameplay(sim: Simulation) -> void:
	var camera: Camera2D = _game._camera
	_game._update_camera(true)
	_check("镜头跟随且限制在地图内", camera.position == sim.state.robot.pos * WorldView.TILE
		and camera.limit_left == -WorldState.Water.WIDTH * WorldView.TILE and camera.limit_top == 0 and camera.limit_right == 1024 and camera.limit_bottom == 1024)
	var joy: TouchJoystick = _game._joystick
	var hud: GameHud = _game._hud
	var origin := joy.idle_center()
	joy.press(origin, 2)
	joy.drag(origin + Vector2(6, 0), 2)
	_check("摇杆半推", sim._move_input.is_equal_approx(Vector2(0.5, 0)))
	joy.drag(origin + Vector2(18, 0), 2)
	joy.release(3)
	joy.release(-1)
	_check("全推且第二指不打断", sim._move_input == Vector2.RIGHT)
	joy.release(2)
	_check("主指松开", sim._move_input == Vector2.ZERO)
	joy.press(origin, 1)
	joy.drag(origin + Vector2(12, 0), 1)
	_game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_check("失焦清空意图", sim._move_input == Vector2.ZERO and not joy._active)
	_game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	_check("默认只解锁一区", sim.unlocked_level == 1 and not _game._unlock_all)
	_game._jump_to_level(1)
	_check("未解锁区域不能跳转", sim.state.level_id == 1)
	hud.try_tap(Vector2(hud.size.x - 20, 55))
	_check("点小地图打开选区", hud.is_region_open())
	hud.try_tap(hud._menu_rect(0).get_center())
	hud.try_tap(hud._menu_rect(1).get_center())
	var prefs := ConfigFile.new()
	_check("声音与震动设置落盘", prefs.load(SaveManager.path("settings.cfg")) == OK
		and not prefs.get_value("feedback", "audio") and not prefs.get_value("feedback", "vibration"))
	hud.try_tap(hud._menu_rect(2).get_center())
	_check("选区可返回", not hud.is_region_open())
	sim.state.robot.pos = sim.state.facilities.facility_starter.pos
	sim.state.add_cargo("crushed_can", 1)
	var count := int(_game._telemetry.counters.unloads)
	_game._on_unload_requested()
	_check("卸载一次只计一次", _game._telemetry.counters.unloads == count + 1 and hud._feedback == "已卸货")
	_game._on_unload_requested()
	_check("失败不计入成功", _game._telemetry.counters.unloads == count + 1)
	sim.state.add_materials({"metal": 20, "plastic": 20})
	hud.refresh(sim.query())
	var before := sim.state.materials.duplicate()
	hud.try_tap(hud.craft_rect().get_center())
	_game._place_at(Vector2(-10000, -10000))
	_check("非法放置不扣料", _game._placing and sim.state.materials == before and sim.state.devices.is_empty())
	_game._place_at(hud.cancel_rect().get_center())
	_check("取消放置不扣料", not _game._placing and sim.state.materials == before)
	hud.try_tap(hud.craft_rect().get_center())
	_game._place_at(_game.get_canvas_transform() * (Vector2(8.5, 27.5) * WorldView.TILE))
	_check("合法放置仅一台", not _game._placing and sim.state.devices.size() == 1
		and sim.state.materials.metal == before.metal - 6 and sim.state.materials.plastic == before.plastic - 4)
	for width in [320, 427]:
		hud.size = Vector2(width, 192)
		hud.open_region_select(ConfigLoader.load_level_list(), 0, 0)
		var fits := true
		for i in range(20):
			fits = fits and Rect2(Vector2.ZERO, hud.size).encloses(hud.region_rect(i))
			fits = fits and not hud.region_rect(i).intersects(hud._menu_rect(2))
			for label in hud.region_labels(i):
				var width_px := hud._font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, GameHud.REGION_FONT).x
				fits = fits and width_px <= hud.region_rect(i).size.x - 2
		_check("区域与返回键布局 %d" % width, fits)
		hud.close_region_select()
