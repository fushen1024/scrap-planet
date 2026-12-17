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
	var entry_items := 0
	var entry_units := 0
	var crossed := 0
	for i in levels.size():
		var id := i + 1
		var last := id == levels.size()
		var cleared := sim.state.level_id == id and sim.state.visited.has(id) and _run_region(false, true)
		var count := items + entry_items
		var volume := units + entry_units
		var remaining := sim.state.wastes.size()
		var cargo := sim.state.used_capacity()
		var facility := sim._first_facility()
		var input := sim.state.facility_input_used(facility)
		var passed: bool = cleared and count == sim.state.initial_waste_count and clears == 1 and gates == 0 \
				and not final_gate and loads > 0 and remaining == 0 and cargo == 0 and input == 0 \
				and facility.job.is_empty() and facility.output.is_empty() and sim.state.devices.is_empty()
		if id == 1:
			# 这里只核对首区供给，水域完整实跑由 test_waterways 单独验证。
			print("一区实际收取 ", sim.state.materials)
			passed = passed and sim.state.can_afford(WorldState.Water.FLOAT)
		var took_road := false
		if passed and not last:
			var before := sim.snapshot()
			var blocked := sim.submit({"type": &"fast_travel", "payload": {"id": id + 1}})
			# 清理不是地理通行证；只有实际驾驶越界才取得邻区到访权。
			passed = blocked.code == &"level_locked" and blocked.events.is_empty() and sim.snapshot() == before
			var old_items := items
			var old_units := units
			took_road = passed and _regions_drive_next(id + 1)
			passed = took_road
			# 包括抵达当步吸到的废品；父脚本 _run_region 会重置计数。
			entry_items = items - old_items
			entry_units = units - old_units
			crossed += int(took_road)
		print("REGION %02d items=%d units=%d loads=%d remaining=%d cargo=%d input=%d clear=%d gate=%d crossed=%d final=%s %s" % [
			id, count, volume, loads, remaining, cargo, input, clears, gates, int(took_road), last,
			"PASS" if passed else "FAIL"])
		if not passed:
			print("停在 ", sim.state.level_id, " ", sim.state.robot.pos, " 目标 ", sim.state.wastes.values().slice(0, 1))
			quit(1)
			return
		total += count
	var expected := sim.snapshot()
	# 仅按存档 JSON 精度核对浮点尾数；废品、背包、库存、步号与区域账严格全等。
	var encoded: Dictionary = JSON.parse_string(JSON.stringify(expected, "", true, true))
	expected.buff_timer = encoded.buff_timer
	var t0 := Time.get_ticks_msec()
	var saved := SaveManager.save(sim)
	var t1 := Time.get_ticks_msec()
	saved = saved and SaveManager.save(sim)
	var t2 := Time.get_ticks_msec()
	var resumed := SaveManager.start_slot(1, "continue") if saved else {}
	print("20 区存档耗时(ms) 首次 %d 重写 %d 恢复 %d" % [t1 - t0, t2 - t1, Time.get_ticks_msec() - t2])
	var restored: Simulation = resumed.get("simulation")
	var ok: bool = levels.size() == 20 and crossed == 19 and total == 1312 and sim.state.visited.size() == 20 \
			and restored != null and not SaveManager.recovered and SaveManager.owns_active_session(restored) \
			and restored.state.level_id == 20 and restored.snapshot() == expected
	if ok:
		# 回首区用真实已访快移；首次到达 19 个新区域全由上面的摇杆跨缝完成。
		var returned := restored.submit({"type": &"fast_travel", "payload": {"id": 1}})
		ok = returned.ok and restored.state.level_id == 1 and restored.state.wastes.is_empty() \
				and restored.state.cargo.is_empty() and restored.state.materials == sim.state.materials \
				and restored.state.tick == sim.state.tick and restored.is_gate_active()
	print("陆地实收=%d 实际跨缝=%d 账本重开回首区=%s" % [total, crossed, ok])
	print("20 区连续移动与重启回访 ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


## 只供本脚本的二十区主程。旧 _step、_walk 和 _run_region 供子类继续使用。
func _regions_drive_next(target: int) -> bool:
	var road := {}
	for candidate in sim.state.water.roads:
		if candidate.target == target:
			road = candidate
			break
	if road.is_empty():
		return false
	var fwd := Vector2(road.dir)
	var aim := Vector2(road.center) - fwd * 2.0
	if not sim.state.water.can_stand(sim.map, aim, sim.state.robot.radius) or not _walk(aim, 0.08):
		return false
	for attempt in 100:
		_step(fwd)
		if sim.state.level_id == target:
			return sim.state.visited.has(target) and _regions_reach_inner_bank()
	print("实际越界受阻 ", sim.state.level_id, " -> ", target, " ", sim.state.robot.pos, " ", sim.state.water.hint)
	return false


func _regions_reach_inner_bank() -> bool:
	var nav := sim.state.water.navigation_map(sim.map)
	var cell := Vector2i(sim.state.robot.pos.floor())
	var target := Vector2i(Vector2(sim._first_facility().pos).floor())
	var route := nav.find_path(cell, target, false)
	route.push_front(cell)
	for next in route:
		var point := Vector2(next) + Vector2.ONE * 0.5
		var arrived := false
		for attempt in 100:
			var delta: Vector2 = point - sim.state.robot.pos
			if delta.length() < 0.065:
				_step(Vector2.ZERO)
				arrived = true
				break
			_step((delta * 4.0).limit_length())
		if not arrived:
			return false
		if sim.map.can_stand(sim.state.robot.pos, sim.state.robot.radius):
			return true
	return false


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
