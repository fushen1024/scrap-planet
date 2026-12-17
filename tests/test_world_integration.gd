extends SceneTree

## 玩家种子只用于重建世界，不可被生成器的区域重试种子替代。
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


func _identity() -> void:
	var cfg := ConfigLoader.load_level_config(0, 0)
	var sim := Simulation.new()
	sim.setup(cfg)
	var start := sim.snapshot()
	_check("区分玩家种子 0 与首区预设种子", start.get("world_seed") == 0 and start.seed == cfg.seed
		and start.generator_version == 2 and start.water.seed == 0)
	_check("远区摘要保留世界标识", sim.state.region_save().get("world_seed") == 0
		and sim.state.region_save().generator_version == 2)
	sim.unlocked_level = 2
	var before := sim.snapshot()
	_check("拒绝混入旧世界的区域", not sim.load_level(ConfigLoader.load_level_config(1)).ok and sim.snapshot() == before)
	var wrong := ConfigLoader.load_level_config(1)
	wrong.world_seed = 0
	wrong.generator_version = 1
	_check("拒绝同种子不同生成版本", not sim.load_level(wrong).ok and sim.snapshot() == before)


func _crossing() -> void:
	const Border := preload("res://systems/world/terrain_border.gd")
	const WORLD := 2147483647
	var source := ConfigLoader.load_level_config(3, WORLD)
	var dest := ConfigLoader.load_level_config(4, WORLD)
	var sim := Simulation.new()
	sim.setup(source)
	sim.unlocked_level = 5
	var preview := sim.query({"kind": "neighbor", "id": 5})
	_check("邻区预览按玩家种子而非当前区域种子重建", not preview.is_empty() and preview.config == dest
		and preview.simulation.state.region_save().get("world_seed") == WORLD)
	var start := Vector2.INF
	for road in sim.state.water.roads:
		if road.target == 5 and not road.approaches.is_empty():
			var span: Vector2i = road.approaches[0]
			var edge := Border.cell_at(road.dir, floori((span.x + span.y) / 2.0))
			start = Vector2(edge - road.dir) + Vector2.ONE * 0.5
	_check("第 4 区西岸有可达旱地", start.is_finite() and sim.state.water.can_stand(sim.map, start, 0.4))
	if not start.is_finite():
		return
	sim.state.robot.pos = start
	sim.state.add_cargo("crushed_can", 1)
	sim.state.add_device("dev_0", source.facilities[0].pos, 4)
	sim.submit({"type": "device", "payload": {"id": "dev_0", "action": "station"}})
	sim.submit({"type": "set_move_input", "payload": {"direction": Vector2.LEFT}})
	var events := sim.advance_to(20)
	var crossed := events.filter(func(e): return e.type == &"road_crossed")
	_check("实际驾驶过界与预览一致，保留随车货物", crossed.size() == 1 and sim.state.level_id == 5
		and sim.state.seed_value == dest.seed and sim.state.cargo.get("crushed_can", 0) >= 1
		and sim.state.water.rows == preview.simulation.state.water.rows)
	var snap := sim.snapshot()
	_check("经过边界仍保留两区各自的地图种子", snap.get("world_seed") == WORLD and snap.water.seed == WORLD
		and snap.regions.has("4") and snap.regions["4"].get("world_seed") == WORLD and snap.regions["4"].seed == source.seed)
	var remote: WorldState = sim._remote.running.get("4")
	_check("驻留清扫机在同一个世界继续工作", remote != null and remote.region_save().get("world_seed") == WORLD
		and remote.seed_value == source.seed and remote.devices.has("dev_0") and remote.tick == sim.state.tick)
	var other := Simulation.new()
	var loaded := SaveManager.save(sim) and SaveManager.load_into(other)
	_check("跨区存读档重建远区而不串种", loaded and other.state.seed_value == dest.seed and other._remote.running.has("4")
		and other._remote.running["4"].region_save() == snap.regions["4"])
	if not loaded:
		return
	var back := other.query({"kind": "neighbor", "id": 4})
	_check("回看出发区复用真实驻留进度", not back.is_empty() and back.config == source
		and back.simulation.state.region_save() == snap.regions["4"])


func _sessions() -> void:
	SaveManager.use_test_directory()
	var game: GameRoot = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	var legacy := Simulation.new()
	legacy.setup(ConfigLoader.load_level_config(3))
	game._start_session(legacy)
	var original := game._hud._terrain_mini.duplicate(true)
	var custom := Simulation.new()
	custom.setup(ConfigLoader.load_level_config(3, 67))
	custom.unlocked_level = 5
	game._start_session(custom)
	_check("同一区号切档后主视图使用新世界", game.world_config == ConfigLoader.load_level_config(3, 67))
	_check("小地图不会复用另一存档的地形", not game._hud._terrain_mini.is_empty() and game._hud._terrain_mini != original)
	game._jump_to_level(4)
	_check("菜单切区也使用玩家种子", custom.state.level_id == 5 and game.world_config == ConfigLoader.load_level_config(4, 67)
		and custom.state.seed_value == game.world_config.seed)
	game._start_session(legacy)
	_check("切回旧世界还原原图且清理缓存", game._hud._terrain_mini == original and game._mini_cache.size() == 1)
	game.queue_free()
	await process_frame


func _run() -> void:
	_identity()
	_crossing()
	await _sessions()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
