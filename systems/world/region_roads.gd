extends RefCounted

## 相邻区域的拓扑与自然地形。设备寻路和已付费管线长度保持不变。
const Border := preload("res://systems/world/terrain_border.gd")
const SIZE := Border.SIZE
static var _networks := {}
static var _capacity := {}


static func _build(world_seed: int) -> Dictionary:
	var network := {}
	var levels := ConfigLoader.load_level_list()
	for entry in levels:
		_capacity[entry.id] = ConfigLoader.road_capacity(entry)
	var borders := {}
	for a in levels:
		var exits := []
		for b in levels:
			var dir := Vector2i(b.grid_x - a.grid_x, b.grid_y - a.grid_y)
			if dir.length_squared() != 1:
				continue
			# 首区西侧完整保留河道和外海。
			var pair := Vector2i(mini(a.id, b.id), maxi(a.id, b.id))
			if pair == Vector2i(1, 10):
				continue
			var legacy := 20 if pair == Vector2i(11, 12) else 32
			if not borders.has(pair):
				borders[pair] = Border.profile(a, b, dir, legacy, world_seed)
			var tangent := legacy
			if world_seed != ConfigLoader.DEFAULT_WORLD_SEED:
				# 只在现成地貌上选参考点，绝不为导航开凿固定入口。
				var widest := Vector2i.ZERO
				for span in borders[pair].approaches:
					if span.y - span.x > widest.y - widest.x:
						widest = span
				tangent = (widest.x + widest.y) >> 1
			var center := Vector2(Border.cell_at(dir, tangent)) + Vector2.ONE * 0.5
			var edge := {"target": int(b.id), "name": str(b.name), "base": _capacity[b.id], "dir": dir,
				"center": center, "edge": center + Vector2(dir) * 0.5}
			edge.merge(borders[pair])
			exits.append(edge)
		network[int(a.id)] = exits
	return network


static func _for_seed(world_seed: int) -> Dictionary:
	if not _networks.has(world_seed):
		if _networks.size() >= 4:
			_networks.erase(_networks.keys()[0])
		_networks[world_seed] = _build(world_seed)
	return _networks[world_seed]


static func exits_for(id: int, world_seed := ConfigLoader.DEFAULT_WORLD_SEED) -> Array:
	return _for_seed(world_seed).get(id, []).duplicate(true)


## 从已开放的相邻区中选择最少换区次数的路线。
static func route(start: int, goal: int, unlocked: int, minimum_base := 0) -> Array:
	if start == goal or goal < 1 or goal > unlocked:
		return []
	# 路径仅依赖解锁拓扑和基础容量；所有世界均保留相同的 30 对邻区。
	var network := _for_seed(ConfigLoader.DEFAULT_WORLD_SEED)
	var queue := [start]
	var previous := {start: 0}
	while not queue.is_empty():
		var id: int = queue.pop_front()
		for road in network.get(id, []):
			var dest: int = road.target
			if dest > unlocked or previous.has(dest) or road.base < minimum_base:
				continue
			previous[dest] = id
			if dest == goal:
				var result := []
				while dest != start:
					result.push_front(dest)
					dest = previous[dest]
				return result
			queue.append(dest)
	return []


## 沿边界检查整个机身的横向投影，允许在任意连续可通行处越界。
static func at_edge(roads: Array, point: Vector2, margin := 0.0, afloat := false) -> Dictionary:
	for road in roads:
		var normal := Vector2(road.dir)
		var depth := (point - Vector2(road.edge)).dot(normal)
		if depth < -1.0 or depth > 1.0:
			continue
		var tangent := point.y if normal.x != 0.0 else point.x
		var first := floori(tangent - margin)
		var last := floori(tangent + margin)
		if first < 0 or last >= SIZE:
			continue
		for k in range(first, last + 1):
			var tile: String = road.kind[k]
			if tile == "R" or (tile == "W" and not afloat):
				return {}
		return road
	return {}


static func crossing(roads: Array, pos: Vector2, radius: float, afloat := false) -> Dictionary:
	if pos.x >= 0 and pos.x < SIZE and pos.y >= 0 and pos.y < SIZE:
		return {}
	return at_edge(roads, pos, radius, afloat)
