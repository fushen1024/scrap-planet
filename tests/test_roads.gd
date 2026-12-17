extends SceneTree

const Roads := preload("res://systems/world/region_roads.gd")
var passed := 0
var failed := 0
var game: GameRoot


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


func _drive(sim: Simulation, dir: Vector2, steps: int) -> Array:
	sim.submit({"type": "set_move_input", "payload": {"direction": dir}})
	return sim.advance_to(sim.state.tick + steps)


func _all_exits() -> void:
	var count := 0
	for id in range(1, 21):
		var cfg := ConfigLoader.load_level_config(id - 1)
		var active := Simulation.new()
		active.setup(cfg)
		var reachable := active.map.reachable_from(Vector2i(cfg.facilities[0].pos))
		for road in active.state.water.roads:
			var sim := Simulation.new()
			sim.setup(cfg)
			sim.unlocked_level = 20
			var dir := Vector2(road.dir)
			var start: Vector2 = road.center - dir
			var ok := reachable.has(Vector2i(start)) and sim.map.can_stand(start, 0.4)
			sim.state.robot.pos = start
			sim.state.add_cargo("crushed_can", 1)
			var events := _drive(sim, dir, 25)
			var crossed := 0
			for e in events:
				if e.type == &"road_crossed" and e.payload.from == id and e.payload.level_id == road.target:
					crossed += 1
			var progress: Vector2 = sim.state.robot.pos + dir * Roads.SIZE - start
			var clone := Simulation.new()
			ok = ok and sim.state.base_capacity == road.base and crossed == 1 and sim.state.level_id == road.target and progress.dot(dir) > 1.6
			ok = ok and sim.state.cargo.get("crushed_can", 0) >= 1 and clone.restore(sim.snapshot()).ok
			ok = ok and clone.state.cargo == sim.state.cargo and clone.state.robot.pos == sim.state.robot.pos
			_check("通行、携货与恢复 %02d → %02d" % [id, road.target], ok)
			count += 1
	_check("双向 30 对相邻地形", count == 60)
	_check("首区西侧绕过水域", Roads.route(1, 10, 10) == [6, 7, 10])
	_check("不可穿越锁区", Roads.route(1, 10, 9).is_empty())
	_check("所有进度下的最远已开区均可达", _connected())


func _connected() -> bool:
	for n in range(2, 21):
		for id in range(1, n):
			if Roads.route(id, n, n).is_empty():
				return false
	return true


func _barriers() -> void:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	sim.state.robot.pos = Vector2(62.5, 32.5)
	_drive(sim, Vector2.RIGHT, 30)
	_check("不借跨界解锁", sim.state.level_id == 1 and sim.state.robot.pos.x < 64 and sim.state.water.hint.contains("未开放"))
	_check("锁区不可预览", sim.query({"kind": "neighbor", "id": 2}).is_empty())
	sim.unlocked_level = 2
	sim.state.robot.pos = Vector2(62.5, 22.5)
	_drive(sim, Vector2.RIGHT, 30)
	_check("岩堆阻挡跨区", sim.state.level_id == 1 and sim.state.robot.pos.x < 63)
	sim.state.robot.pos = Vector2(62.5, 32.5)
	sim.state.add_cargo("wet_net", 1)
	_drive(sim, Vector2.RIGHT, 30)
	_check("水域件不可带离", sim.state.level_id == 1 and sim.state.water.hint.contains("水域站"))
	sim.state.cargo.clear()
	sim.state.add_cargo("crushed_can", 1)
	var old := sim.snapshot()
	old.robot.x = 62.5
	old.schema_version = 7
	var clone := Simulation.new()
	_check("v7 载货档升级", clone.restore(old).ok and clone.snapshot().schema_version == WorldState.SCHEMA_VERSION and clone.state.cargo == sim.state.cargo)
	_check("路中落盘", SaveManager.save(sim) and SaveManager.load_into(clone) and clone.state.robot.pos == sim.state.robot.pos)
	var bad := sim.snapshot()
	bad.robot.x = 64
	_check("拒绝越界中心", not clone.restore(bad).ok)
	_drive(clone, Vector2.RIGHT, 2)
	_check("重启后过路不丢货", clone.state.level_id == 2 and clone.state.cargo.get("crushed_can", 0) == 1)
	_check("菜单快移仍要求空仓", not clone.load_level(ConfigLoader.load_level_config(0)).ok)
	clone.state.robot.pos = Vector2(Simulation.ROBOT_SPEED / Simulation.STEPS_PER_SECOND - 0.0000002, 32.5)
	_drive(clone, Vector2.LEFT, 1)
	_check("微小越界的落点可存档", clone.state.level_id == 1 and clone.state.robot.pos.x < 64 and Simulation.new().restore(clone.snapshot()).ok)
	_drive(clone, Vector2.RIGHT, 2)
	_check("非邻居不可预览", clone.query({"kind": "neighbor", "id": 10}).is_empty())
	var copy := clone.query({"kind": "neighbor", "id": 1})
	var snap := clone.snapshot()
	if not copy.is_empty():
		copy.simulation.state.wastes.clear()
	_check("预览不改动地区存档", not copy.is_empty() and clone.snapshot() == snap)


func _limits() -> void:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(1))
	sim.state.robot.pos = Vector2(1.5, 32.5)
	sim.state.add_cargo("crushed_can", 16)
	_check("满载避开低容量区", sim.query({"kind": "directions", "id": 1}).get("blocked", false))
	_drive(sim, Vector2.LEFT, 30)
	_check("超载停在本区并说明限额", sim.state.level_id == 2 and sim.state.water.hint.contains("限载 12") and sim.state.used_capacity() == 16)
	var clone := Simulation.new()
	_check("拒绝后可重启", clone.restore(sim.snapshot()).ok and clone.state.cargo == sim.state.cargo)
	clone.state.cargo.crushed_can = 12
	_drive(clone, Vector2.LEFT, 2)
	_check("恰好满载可过路并存档", clone.state.level_id == 1 and clone.state.used_capacity() == 12 and sim.restore(clone.snapshot()).ok)


func _follow(sim: Simulation, points: Array) -> bool:
	for point in points:
		for step in 100:
			var offset: Vector2 = point - sim.state.robot.pos
			if offset.length() < 0.06:
				break
			_drive(sim, (offset * 4.0).limit_length(), 1)
			if step == 99:
				return false
	return true


func _delivery() -> void:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	sim.unlocked_level = 2
	var outbound := sim.query({"kind": "directions", "id": 2})
	_check("从基地沿导航线实际采集到达东出口", _follow(sim, outbound.path) and sim.state.used_capacity() > 0 and sim.state.robot.pos.x > 63)
	var cargo := sim.state.cargo.duplicate()
	_drive(sim, Vector2.RIGHT, 6)
	_check("过界保留实采货物", sim.state.level_id == 2 and sim.state.cargo == cargo)
	var inbound := sim.query({"kind": "directions", "id": 2})
	_check("沿导航线到邻区处理场", _follow(sim, inbound.path) and sim.query().facilities[0].within_unload_range)
	var base: Dictionary = sim.state.facilities.values()[0]
	var result := sim.submit({"type": "unload_cargo", "payload": {"facility_id": base.id}})
	_check("邻区接收并在加工中恢复", result.ok and not base.input.is_empty() and Simulation.new().restore(sim.snapshot()).ok)


func _shot(key: String) -> void:
	await process_frame
	await process_frame
	if DisplayServer.get_name() != "headless" and OS.get_cmdline_user_args().has("--capture"):
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://dist/android/v042-" + key + ".png")


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	root.add_child(game)
	game.set_process(false)
	game._audio_enabled = false
	game._vibration_enabled = false
	game._hud._banner_t = -1
	_all_exits()
	_barriers()
	_limits()
	_delivery()
	var sim := game.sim
	sim.unlocked_level = 10
	sim.state.robot.pos = Vector2(58.5, 32.5)
	sim.state.add_cargo("crushed_can", 2)
	game._hud.refresh(sim.query())
	game._update_camera(true)
	game._camera.force_update_scroll()
	_check("只加载东邻预览", game._neighbor_id == 2 and game._neighbor.preview_only)
	game._open_region_select()
	await _shot("map")
	game._hud.try_tap(game._hud.region_rect(2).get_center())
	_check("载货选区只导航", game._destination == 3 and game._hud.hops == [2, 3] and sim.state.level_id == 1 and not game._world_view.navigation.is_empty())
	game._open_region_select()
	game._hud.try_tap(game._hud.region_rect(2).get_center())
	_check("再次点击取消", game._destination == 0 and game._world_view.navigation.is_empty())
	game._open_region_select()
	game._hud.try_tap(game._hud.region_rect(1).get_center())
	game._process(0.01)
	await _shot("road")
	# 隐藏窗口截图时系统可能已经发出失焦通知，先按真实恢复流程重获焦点。
	if not game._has_focus:
		print("模拟窗口恢复焦点")
		game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
		game._process(0.0)
	var joy := game._joystick
	var origin := joy.idle_center()
	joy.press(origin, 2)
	joy.drag(origin + Vector2(28, 0), 2)
	for i in 64:
		game._process(1.0 / 30.0)
	print("摇杆过界 ", sim.state.level_id, " ", sim.state.robot.pos, " tick=", sim.state.tick)
	_check("连续摇杆穿过接缝", game._level_index == 1 and sim.state.level_id == 2 and sim.state.robot.pos.x > 1 and joy._active)
	_check("反向预览与卸货引导", game._neighbor_id == 1 and game._hud.hops.is_empty() and not game._world_view.navigation.is_empty())
	joy.release(2)
	game._update_camera(true)
	game._camera.force_update_scroll()
	await _shot("arrival")
	joy.press(origin, 1)
	joy.drag(origin - Vector2(28, 0), 1)
	for i in 29:
		game._process(1.0 / 30.0)
	joy.release(1)
	_check("原路带货返回", sim.state.level_id == 1 and sim.state.cargo.get("crushed_can", 0) == 2 and game._hud.hops == [2])
	sim.state.robot.pos = Vector2(20, 30)
	game._update_camera(true)
	_check("离开接缝释放预览", game._neighbor == null and game._camera.limit_right == 1024 and game._camera.limit_left == -768)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
