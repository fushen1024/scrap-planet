extends SceneTree

## 路径规划只产生摇杆输入，不改坐标、不造设备、不使用跳关。
var sim := Simulation.new()
var grid := AStarGrid2D.new()
var gates := 0
var clears := 0
var final_gate := false
var items := 0
var loads := 0
var units := 0
var last_dir := Vector2.ZERO
var velocity := Vector2.ZERO


func _init() -> void:
	SaveManager.use_test_directory()
	var levels := ConfigLoader.load_level_list()
	sim.setup(ConfigLoader.load_level_config(0))
	var total := 0
	for i in range(levels.size()):
		if i > 0:
			if sim.unlocked_level < i + 1 or not sim.load_level(ConfigLoader.load_level_config(i)).ok:
				quit(1)
				return
		var passed := _run_region(i + 1 == levels.size())
		print("REGION %02d items=%d units=%d loads=%d remaining=%d cargo=%d input=%d clear=%d gate=%d final=%s %s" % [
			i + 1, items, units, loads, sim.state.wastes.size(), sim.state.used_capacity(),
			sim.state.facility_input_used(sim.state.facilities.values()[0]), clears, gates, final_gate,
			"PASS" if passed else "FAIL"])
		if not passed:
			print("停在 ", sim.state.robot.pos, " 目标 ", sim.state.wastes.values().slice(0, 1))
			quit(1)
			return
		if i == 0:
			# 这里验证首区供给，水域实跑由 test_waterways 单独验证。
			print("一区实际收取 ", sim.state.materials)
			if not sim.state.can_afford(WorldState.Water.FLOAT):
				quit(1)
				return
		total += items
	var restored := Simulation.new()
	var t0 := Time.get_ticks_msec()
	var saved := SaveManager.save(sim)
	var t1 := Time.get_ticks_msec()
	saved = saved and SaveManager.save(sim)
	var t2 := Time.get_ticks_msec()
	saved = saved and SaveManager.load_into(restored)
	print("20 区存档耗时(ms) 首次 %d 重写 %d 恢复 %d" % [t1 - t0, t2 - t1, Time.get_ticks_msec() - t2])
	var ok := levels.size() == 20 and total == 1312 and saved and restored.state.level_id == 20
	if ok:
		ok = restored.load_level(ConfigLoader.load_level_config(0)).ok and restored.state.wastes.is_empty()
		ok = ok and restored.state.materials == sim.state.materials and restored.is_gate_active()
	print("20 区连续移动与重启回访 ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _step(direction: Vector2) -> void:
	if direction != last_dir:
		sim.submit({"type": &"set_move_input", "payload": {"direction": direction}})
		last_dir = direction
	var previous: Vector2 = sim.state.robot.pos
	for e in sim.advance_to(sim.state.tick + 1):
		match e.type:
			&"waste_collected":
				items += 1
				units += sim.state.unit_of(e.payload.item_id)
			&"level_cleared":
				clears += 1
			&"level_gate_reached":
				gates += 1
				final_gate = e.payload.final
	velocity = sim.state.robot.pos - previous


func _walk(goal: Vector2, radius: float) -> bool:
	var path := grid.get_id_path(Vector2i(sim.state.robot.pos), Vector2i(goal))
	if path.is_empty():
		print("寻路失败 ", goal)
		return false
	for cell in path:
		var point := Vector2(cell) + Vector2(0.5, 0.5)
		var timeout := 100
		while timeout > 0:
			var pos: Vector2 = sim.state.robot.pos
			if pos.distance_to(goal) < radius:
				return true
			var diff := point - pos
			if diff.length() < 0.075:
				break
			var steer := diff * 4.0
			if sim._slippery:
				steer -= velocity * 6.0
			_step(steer.limit_length())
			timeout -= 1
		if timeout == 0:
			print("无法到达 ", point, " 从 ", sim.state.robot.pos)
			return false
	return sim.state.robot.pos.distance_to(goal) < radius


func _run_region(last: bool, stop_before_gate := false) -> bool:
	gates = 0
	clears = 0
	items = 0
	loads = 0
	units = 0
	last_dir = Vector2.ZERO
	velocity = Vector2.ZERO
	grid.region = Rect2i(0, 0, sim.map.width, sim.map.height)
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	grid.update()
	for y in range(sim.map.height):
		for x in range(sim.map.width):
			var cell := Vector2i(x, y)
			grid.set_point_solid(cell, sim.map.is_cell_blocked(cell))
	var facility: Dictionary = sim.state.facilities.values()[0]
	var start := sim.state.initial_waste_count
	var attempts := start * 5
	while attempts > 0 and (not sim.state.wastes.is_empty() or not sim.state.cargo.is_empty()):
		attempts -= 1
		var nearest := INF
		var goal := Vector2.ZERO
		for w in sim.state.wastes.values():
			if sim.state.unit_of(w.item_id) > sim.state.remaining_capacity():
				continue
			var distance: float = sim.state.robot.pos.distance_to(w.pos)
			if distance < nearest:
				goal = w.pos
				nearest = distance
		if nearest < INF:
			if not _walk(goal, 0.95):
				return false
			_step(Vector2.ZERO)
			if sim.state.active_buffs.has("jam"):
				for i in range(280):
					_step(Vector2.ZERO)
		else:
			if not _walk(facility.pos, 1.55):
				return false
			var result := sim.submit({"type": &"unload_cargo", "payload": {"facility_id": facility.id}})
			if not result.ok or result.events.size() != 1 or result.data.moved != result.events[0].payload.moved:
				return false
			loads += 1
			# 仅以正常模拟步等待、领取，不能跳过出料堵塞。
			var timeout := 3600
			while not facility.input.is_empty() or not facility.output.is_empty():
				if timeout == 0:
					return false
				timeout -= 1
				_step(Vector2.ZERO)
				if not facility.output.is_empty():
					if not sim.submit({"type": &"collect_output", "payload": {"facility_id": facility.id}}).ok:
						return false
	if stop_before_gate:
		return sim.is_gate_active() and sim.state.cargo.is_empty() and sim.state.wastes.is_empty()
	if not sim.is_gate_active() or not _walk(sim.gate_position(), 1.4):
		return false
	for i in range(20):
		_step(Vector2.ZERO)
	return gates == 1 and clears == 1 and final_gate == last and items == start and sim.state.devices.is_empty() \
		and sim.state.cargo.is_empty() and sim.state.wastes.is_empty() and facility.input.is_empty()
