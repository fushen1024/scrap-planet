extends SceneTree

const Water := preload("res://systems/world/waterways.gd")
const Roads := preload("res://systems/world/region_roads.gd")
const RADIUS := 0.4
var _passed := 0
var _failed := 0
var _dry := 0
var _wet := 0
var _legacy := 0


func _check(label: String, ok: bool) -> void:
	if ok:
		_passed += 1
		print("  [PASS] ", label)
	else:
		_failed += 1
		print("  [FAIL] ", label)


func _ground_unchanged(cfg: Dictionary, sim: Simulation, original_hash: int) -> bool:
	var water := sim.state.water
	var other := Water.new()
	other.bind_map(cfg)
	if hash(cfg) != original_hash or other.rows != water.rows or other.roads != water.roads:
		return false
	var nav := water.navigation_map(sim.map)
	for y in range(1, 63):
		for x in range(1, 63):
			var cell := Vector2i(x, y)
			if sim.map.is_cell_blocked(cell) != nav.is_cell_blocked(cell):
				return false
			if sim.map.is_cell_blocked(cell) and water.rows[y][x] != cfg.terrain_rows[y][x]:
				return false
			if cfg.terrain_rows[y][x] == "w" and water.terrain(cell) != Water.SURFACE:
				return false
	for row in cfg.facilities + cfg.wastes:
		var p := Vector2i(row.pos)
		if water.rows[p.y][p.x] != cfg.terrain_rows[p.y][p.x]:
			return false
	for cell in water.open_land:
		if not sim.map.is_cell_blocked(cell) or nav.is_cell_blocked(cell):
			return false
	return true


func _valid_path(sim: Simulation, edge: Dictionary) -> bool:
	var base: Vector2 = sim.state.facilities.values()[0].pos
	var path: Array = sim.query({"kind": "directions", "id": edge.target}).path
	if path.is_empty():
		return false
	var previous := Vector2(Vector2i(sim.state.robot.pos)) + Vector2.ONE * 0.5
	for p in path:
		if previous.distance_to(p) > 1.01 or not sim.state.water.can_stand(sim.map, p, RADIUS):
			return false
		previous = p
	var dir := Vector2(edge.dir)
	var arrived := Roads.crossing(sim.state.water.roads, previous + dir * 0.6, RADIUS)
	if arrived.get("target") != edge.target:
		return false
	var reverse := sim.state.water.navigation_map(sim.map).find_path(Vector2i(previous), Vector2i(base), false)
	return not reverse.is_empty()


func _seam(sim: Simulation, edge: Dictionary, reachable: Dictionary) -> bool:
	var water := sim.state.water
	var dir := Vector2(edge.dir)
	var opposite := {}
	for candidate in Roads.exits_for(edge.target):
		if candidate.target == sim.state.level_id:
			opposite = candidate
	if opposite.get("kind") != edge.kind or opposite.get("ground") != edge.ground:
		return false
	if edge.spans.size() < 2 or edge.kind.count("L") < 20 or edge.spans.back().y - edge.spans.front().x < 40:
		return false
	if not _valid_path(sim, edge):
		return false
	for k in 64:
		var cell := Roads.Border.cell_at(edge.dir, k)
		var center := Vector2(cell) + Vector2.ONE * 0.5
		var before := center + dir * 0.47
		var after := center + dir * 0.53
		var dry: bool = edge.kind[k] == "L"
		var wet: bool = edge.kind[k] == "W"
		if dry and (not reachable.has(cell) or water.rows[cell.y][cell.x] != edge.ground[k]):
			return false
		if wet and water.rows[cell.y][cell.x] != "w":
			return false
		if (water.terrain(cell) == Water.ROCK) != (not dry and not wet):
			return false
		for gear in [0, 1]:
			water.equipment = gear
			var valid: bool = dry or (wet and gear == 1)
			if water.can_stand(sim.map, before, RADIUS) != valid:
				return false
			var arrived := Roads.crossing(water.roads, after, RADIUS, gear > 0)
			if (arrived.get("target") == edge.target) != valid:
				return false
		water.equipment = 0
		if dry:
			_dry += 1
			# 车身斜贴石堆时，一角压入障碍也不能穿过边界。
			if edge.kind[k + 1] != "L":
				var tangent := Vector2.DOWN if dir.x else Vector2.RIGHT
				if not Roads.crossing(water.roads, after + tangent * 0.25, RADIUS).is_empty():
					return false
				if water.can_stand(sim.map, before + tangent * 0.25, RADIUS):
					return false
		if wet:
			_wet += 1
	# V0.4.1 原接缝三个格子，含接近两边极限的位置。
	for offset in [-1.099, -1.0, 0.0, 1.0, 1.099]:
		var p: Vector2 = edge.edge - dir * 0.001 + dir.orthogonal() * offset
		if not water.can_stand(sim.map, p, RADIUS):
			return false
		_legacy += 1
	return true


## 只设置首次向前的岸内起步与装备；推进、接壤、冷恢复及反向回来全走真实入口。
func _drive(id: int, dir: Vector2i, k: int, gear: int) -> bool:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(id - 1))
	sim.state.water.equipment = gear
	var point := Vector2(Roads.Border.cell_at(dir, k)) + Vector2.ONE * 0.5
	sim.state.robot.pos = point - Vector2(dir)
	var initial_pos: Vector2 = sim.state.robot.pos
	var actual_target := 0
	for road in sim.state.water.roads:
		if road.dir == dir:
			actual_target = road.target
	if actual_target == 0 or sim.query({"kind": &"visited"}).has(actual_target) \
			or not sim.state.water.can_stand(sim.map, initial_pos, RADIUS):
		return false
	var contiguous := _steer(sim, Vector2(dir), 16, id, actual_target)
	var landing: Vector2 = sim.state.robot.pos
	var original := landing + Vector2(dir) * 64.0
	if not contiguous or sim.state.level_id != actual_target or original.distance_to(point) >= 1.1 \
			or not sim.state.water.can_stand(sim.map, landing, RADIUS):
		return false
	var clone := Simulation.new()
	if not clone.restore(sim.snapshot()).ok or clone.state.robot.pos != landing or clone.state.water.equipment != gear:
		return false
	# 直接在读回的落点掉头；不再摆放车身，也不走快移。用前后对置同一条缝核对整机。
	return _steer(clone, -Vector2(dir), 16, actual_target, id) and clone.state.level_id == id \
			and clone.state.robot.pos.distance_to(initial_pos) < 0.02 \
			and clone.state.water.can_stand(clone.map, clone.state.robot.pos, RADIUS)


func _steer(sim: Simulation, heading: Vector2, steps: int, source: int, target: int) -> bool:
	if not sim.submit({"type": &"set_move_input", "payload": {"direction": heading}}).ok:
		return false
	var crossed := 0
	for step in steps:
		var prior: Vector2 = sim.state.robot.pos
		var shift := Vector2.ZERO
		for event in sim.advance_to(sim.state.tick + 1):
			if event.type != &"road_crossed":
				continue
			if event.payload.from != source or event.payload.level_id != target:
				return false
			shift = event.payload.local_shift
			if shift.distance_to(-heading * 64.0) > 0.001:
				return false
			crossed += 1
		var at: Vector2 = sim.state.robot.pos
		if not at.is_finite() or not sim.state.water.can_stand(sim.map, at, RADIUS):
			return false
		var actual := at - prior - shift
		if actual.dot(heading) <= 0.0 or actual.length() > Simulation.ROBOT_SPEED / Simulation.STEPS_PER_SECOND + 0.002:
			return false
	sim.submit({"type": &"set_move_input", "payload": {"direction": Vector2.ZERO}})
	return crossed == 1


func _legacy_save() -> bool:
	for id in [1, 11, 12]:
		var sim := Simulation.new()
		sim.setup(ConfigLoader.load_level_config(id - 1))
		for edge in sim.state.water.roads:
			var dir := Vector2(edge.dir)
			for sign in [-1, 1]:
				sim.state.robot.pos = edge.edge - dir * 0.001 + dir.orthogonal() * sign * 1.099
				var data := sim.snapshot()
				data.schema_version = 8
				# 证明真实历史许可与当前位置可迁移，不能用其推进新版路线。
				data.unlocked_level = id
				data.erase("visited")
				data.erase("waypoints")
				data.water.erase("diving")
				var clone := Simulation.new()
				if not clone.restore(data).ok or clone.state.robot.pos != sim.state.robot.pos \
						or clone.query({"kind": &"visited"}) != {id: true} \
						or clone.query({"kind": &"waypoints"}).size() != id:
					return false
	return true


func _init() -> void:
	SaveManager.use_test_directory()
	for id in range(1, 21):
		var sim := Simulation.new()
		var cfg := ConfigLoader.load_level_config(id - 1)
		var original := hash(cfg)
		sim.setup(cfg)
		_check("第 %d 区旧地形、设施、废品与设备碰撞不变" % id, _ground_unchanged(cfg, sim, original))
		var nav := sim.state.water.navigation_map(sim.map)
		var reachable := nav.reachable_from(Vector2i(cfg.facilities[0].pos))
		for edge in sim.state.water.roads:
			_check("岸线、绕行与旧位置 %02d → %02d" % [id, edge.target], _seam(sim, edge, reachable))
	_check("60 向旧接缝边缘全部有效", _legacy == 300)
	_check("v8 旧档接缝重载", _legacy_save())
	_check("从第一片陆地驶入东岸", _drive(1, Vector2i.RIGHT, 9, 0))
	_check("从相隔 43 格的另一片陆地驶入东岸", _drive(1, Vector2i.RIGHT, 52, 0))
	_check("浮航越过北侧水湾并重读", _drive(1, Vector2i.UP, 19, 1))
	_check("首区向西仍是水域", Roads.crossing(Roads.exits_for(1), Vector2(-0.05, 26.5), RADIUS, true).is_empty())
	print("双向陆地边缘格 %d，浅水格 %d，旧落点 %d" % [_dry, _wet, _legacy])
	print("通过 %d 项，失败 %d 项" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
