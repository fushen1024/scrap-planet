extends SceneTree

# 位置和历史为独立夹具；跨界由实际摇杆输入触发，不把它当作从空档通关。
const CASES := [[2024, 4, 5], [38157, 3, 4], [790, 11, 12], [2147483647, 16, 17], [0, 7, 8]]
var passed := 0
var failed := 0
var wrapped := 0
var zeros := 0
var dirty := 0
var maximum := 0.0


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


func _pages(full: Simulation, candidate: Variant, view: WorldView) -> bool:
	var field := full.state.pollution
	if field.copy_values() != field.copy_baseline():
		return false
	for py in 8:
		for px in 8:
			var key := Vector2i(px, py)
			var page := full.pollution_page(key)
			if candidate != null and candidate.pollution_page(key) != page:
				return false
			for row in 8:
				for col in 8:
					var at := (row + 1) * 10 + col + 1
					var base: float = page.baseline[row * 8 + col]
					var sample := view._smoothed_pollution(page.samples, at)
					if base > 0.02:
						dirty += 1
						maximum = maxf(maximum, view._recovery_ratio(sample, base))
					elif base == 0.0 and sample > 0.0:
						zeros += 1
				if px == 0 and page.samples[(row + 1) * 10] > 0.0:
					wrapped += 1
				if px == 7 and page.samples[(row + 1) * 10 + 9] > 0.0:
					wrapped += 1
	return true


## 检查时主动遍历 64 页拼回整图。正式预览不主动做这一步。
func _projected(view: WorldView, raw: bool) -> Array:
	if not view.paged_terrain:
		return view._world_config.terrain_rows if raw else view._terrain_rows
	var rows := []
	rows.resize(64)
	rows.fill("")
	for py in 8:
		for px in 8:
			var key := Vector2i(px, py)
			var page := view._virgin.terrain_plan.page(key) if raw else view._virgin.terrain_page(key)
			for y in 8:
				rows[py * 8 + y] += page[y]
	return rows


func _check_scene(game: GameRoot, sample: Array) -> void:
	var source := Simulation.new()
	source.setup(ConfigLoader.load_level_config(sample[1] - 1, sample[0]))
	var id: int = sample[2]
	for side in source.state.water.roads:
		if side.target == id:
			source.state.robot.pos = side.center - Vector2(side.dir)
	var label := "%d 世界 %d 区：" % [sample[0], id]
	var before := source.snapshot()
	game._start_session(source)
	var view := game._neighbor
	if view != null:
		var cold := not game._neighbor_config.has("decorations")
		await process_frame
		await process_frame
		_check(label + "首个实际处理帧才发布邻景装饰",
			cold and game._neighbor == view and not game._neighbor_config.get("decorations", []).is_empty())
	var old := source.query({"kind": "neighbor", "id": id})
	var full: Simulation = old.get("simulation")
	_check(label + "普通邻区查询仍提供独立模拟", full != null and full != source
		and full.state.level_id == id and full.state.ecology.populations(full.state).is_empty())
	if view == null or full == null:
		_check(label + "真实边缘创建正确邻区", false)
		return
	var candidate = view.get("_virgin")
	print("PREVIEW ", label, "full=", view.sim != null, " reference_floats=",
		full.state.pollution.copy_values().size() + full.state.pollution.copy_baseline().size(),
		" blocked=", full.map._blocked.size(), " wastes=", full.state.wastes.size())
	_check(label + "真实边缘不另建可执行模拟", view.preview_only and view.sim == null and candidate != null)
	var inspected := game._neighbor_config.duplicate(true)
	inspected.terrain_rows = _projected(view, true)
	_check(label + "原地形、地标、岸线与选种保持一致", game._neighbor_id == id
		and inspected == old.config and _projected(view, false) == full.state.water.rows
		and not view._frontier.is_empty() and not view._banks.is_empty())
	_check(label + "64 页含晕圈与正式污染场逐值一致", _pages(full, candidate, view))
	var collection := full.query()
	_check(label + "道路、岩堆、陆地投影与废品顺序一致", candidate != null
			and candidate.water.roads == full.state.water.roads
			and candidate.water.edge_rocks == full.state.water.edge_rocks
			and candidate.water.open_land == full.state.water.open_land
			and candidate.collection.waste == collection.waste
			and candidate.collection.facilities[0].position == collection.facilities[0].position)
	_check(label + "预览未改变主档快照", before == source.snapshot())


## 固定接边附近的合成起点；实际过界只走方向和逐步模拟。
func _drive_to(source: Simulation, target: int) -> bool:
	for edge in source.state.water.roads:
		if edge.target != target:
			continue
		var direction := Vector2(edge.dir)
		source.state.robot.pos = edge.center - direction
		source.submit({"type": &"set_move_input", "payload": {"direction": direction}})
		for step in 24:
			source.advance_to(source.state.tick + 1)
			if source.state.level_id == target:
				source.reset_move_input()
				return true
		source.reset_move_input()
	return false


func _fallbacks() -> void:
	var source := Simulation.new()
	source.setup(ConfigLoader.load_level_config(0))
	var query := {"kind": "neighbor", "id": 2, "render_only": true}
	var before := source.snapshot()
	var preview: Simulation = source.query(query).get("simulation")
	var jump := source.submit({"type": &"fast_travel", "payload": {"id": 2}})
	_check("未访可只读预览而不能快移或改变主档", preview != null and jump.code == &"level_locked"
		and not source.query({"kind": &"visited"}).has(2) and source.snapshot() == before)
	_check("手工东岸使用完整预览", preview != null and preview.state.level_id == 2)
	query.id = 10
	_check("非邻区不得通过预览进入", source.query(query).is_empty())
	query.id = 6
	var cfg := ConfigLoader.load_level_config(5)
	var entered := _drive_to(source, 6)
	var item: String = cfg.wastes[0].id
	var removed := source.state.take_one_waste(item)
	var returned := _drive_to(source, 1)
	var back: Simulation = source.query(query).get("simulation")
	_check("留有清理进度的程序区回看真实剩余量", entered and removed and returned and back != null
			and not back.state.has_waste(item) and back.state.wastes.size() == cfg.wastes.size() - 1)
	var opened: bool = source._remote.ensure("6", source._regions)
	var running: WorldState = source._remote.running.get("6")
	var second: String = cfg.wastes[1].id
	removed = running != null and running.take_one_waste(second)
	back = source.query(query).get("simulation")
	_check("在线远区以运行态而非旧区域行为准", opened and removed and back != null
			and not back.state.has_waste(second) and back.state.wastes.size() == cfg.wastes.size() - 2)


func _cross(game: GameRoot) -> void:
	var source := Simulation.new()
	source.setup(ConfigLoader.load_level_config(2, 38157))
	for road in source.state.water.roads:
		if road.target == 4:
			source.state.robot.pos = road.center - Vector2(road.dir)
	game._start_session(source)
	game._audio_enabled = false
	game._vibration_enabled = false
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	if game._neighbor == null:
		_check("到达三、四区接缝", false)
		return
	var projected := _projected(game._neighbor, false).duplicate()
	var cfg := ConfigLoader.load_level_config(3, 38157)
	for i in 24:
		game._on_joystick_changed(Vector2.UP)
		game._process(1.0 / 30.0)
		if source.state.level_id == 4:
			break
	game._on_joystick_changed(Vector2.ZERO)
	_check("越界只激活正式世界并重建独立碰撞、物资和种子", source.state.level_id == 4
		and source.state.water.rows == projected and source.state.seed_value == cfg.seed
		and source.state.initial_waste_count == cfg.wastes.size() and game.world_config == cfg
		and source.map._blocked.size() > 0 and not source._regions.has("4"))
	_check("反向回望已访问区保留真实模拟", game._neighbor_id == 3 and game._neighbor != null
			and game._neighbor.sim is Simulation and game._neighbor.sim.state.level_id == 3)


func _run() -> void:
	var game: GameRoot = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	for sample in CASES:
		await _check_scene(game, sample)
	print("MARGINS dirty=", dirty, " empty_next_to_dirt=", zeros, " wrap=", wrapped, " maximum=", maximum)
	_check("原生开局存在非零线性跨行晕圈和邻污零基线", wrapped > 0 and zeros > 0 and dirty > 0)
	_check("原生开局恢复度不可能越过 0.82 植被阈值", maximum <= 2.0 / 3.0 + 0.0000001)
	_fallbacks()
	_cross(game)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
