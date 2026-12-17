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


static func _known_world(world_seed: int, version: int) -> bool:
	return world_seed >= 0 and world_seed <= ConfigLoader.MAX_WORLD_SEED \
		and (version == 0 or version == ConfigLoader.generator_version(world_seed))


static func exits_for(id: int, world_seed := ConfigLoader.DEFAULT_WORLD_SEED, version := 0) -> Array:
	if not _known_world(world_seed, version):
		return []
	return _for_seed(world_seed).get(id, []).duplicate(true)


## 地理拓扑只决定候选方向，不授予到访、快移或货运资格。
## 旧地貌的接边由双方共享，要求两端真实存在且至少有一处合法的格心通路；
## 当前机身至边缘以及目标落点仍由当下装备、双方实际地图裁定。
static func geographic_route(start: int, goal: int, world_seed: int, afloat := false, version := 0,
		world_size := Vector2i.ZERO) -> Array:
	if ConfigLoader.is_global(version):
		var geo := ConfigLoader.geography(world_seed, version, world_size)
		return geo.center_hops(start, goal, afloat) if geo != null else []
	if world_size != Vector2i.ZERO or not _known_world(world_seed, version) or start == goal:
		return []
	var network := _for_seed(world_seed)
	if not network.has(start) or not network.has(goal):
		return []
	var queue := [start]
	var previous := {start: 0}
	var index := 0
	while index < queue.size():
		var source: int = queue[index]
		index += 1
		for road in network[source]:
			if not _valid_edge(road) or previous.has(road.target):
				continue
			if not _connected(source, road, network.get(road.target, []), afloat):
				continue
			var dest: int = road.target
			previous[dest] = source
			if dest == goal:
				return _hops(start, goal, previous)
			queue.append(dest)
	return []


static func _connected(source: int, road: Dictionary, exits: Array, afloat: bool) -> bool:
	for back in exits:
		if not _valid_edge(back) or back.target != source or back.dir != -road.dir:
			continue
		for k in SIZE:
			if _passable(road.kind[k], afloat) and _passable(back.kind[k], afloat):
				return true
	return false


static func _hops(start: int, goal: int, previous: Dictionary) -> Array:
	var result := []
	while goal != start:
		result.push_front(goal)
		goal = previous[goal]
	return result


## 从已开放的相邻区中选择最少换区次数的路线。
static func route(start: int, goal: int, unlocked: int, minimum_base := 0) -> Array:
	if start == goal or goal < 1 or goal > unlocked:
		return []
	# 路径仅依赖解锁拓扑和基础容量；旧世界均保留相同的 30 对邻区。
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
				return _hops(start, goal, previous)
			queue.append(dest)
	return []


static func _valid_edge(road: Variant) -> bool:
	if not road is Dictionary or not road.get("dir") is Vector2i \
			or not road.get("target") is int or road.target <= 0 \
			or not road.get("edge") is Vector2 or not road.edge.is_finite() \
			or not road.get("kind") is String or road.kind.length() != SIZE:
		return false
	var dir: Vector2i = road.dir
	if dir not in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		return false
	var edge: Vector2 = road.edge
	var normal := edge.x if dir.x != 0 else edge.y
	return normal == (float(SIZE) if dir.x + dir.y > 0 else 0.0)


static func _passable(kind: String, afloat: bool) -> bool:
	return kind == "L" or (afloat and kind == "W")


## v1/v2 每方向只有一条完整轮廓；v3 按世界格直接采样，不走旧出口表。
## 沿边界检查整个机身的横向投影，允许在任意连续可通行处越界。
static func at_edge(roads: Array, point: Vector2, margin := 0.0, afloat := false) -> Dictionary:
	if not point.is_finite() or not is_finite(margin) or margin < 0.0 or margin >= SIZE:
		return {}
	for road in roads:
		if not _valid_edge(road):
			continue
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
			if not _passable(road.kind[k], afloat):
				return {}
		return road
	return {}


static func crossing(roads: Array, pos: Vector2, radius: float, afloat := false) -> Dictionary:
	if pos.x >= 0 and pos.x < SIZE and pos.y >= 0 and pos.y < SIZE:
		return {}
	return at_edge(roads, pos, radius, afloat)


## 保留亚格偏移，不把缺图、越极、跨角或远处坐标钳进相邻地图。
## 仅负向越线量小于单精度分辨率时，恢复为边内最后一个可表示的坐标。
static func landing(road: Dictionary, pos: Vector2, radius: float, afloat := false) -> Vector2:
	if radius <= 0.0 or crossing([road], pos, radius, afloat).is_empty():
		return Vector2.INF
	var dir: Vector2i = road.dir
	var target := pos - Vector2(dir) * SIZE
	if dir.x < 0 and pos.x < 0.0 and target.x == SIZE:
		target.x = SIZE - 0.000003814697265625
	if dir.y < 0 and pos.y < 0.0 and target.y == SIZE:
		target.y = SIZE - 0.000003814697265625
	return target if Rect2(0, 0, SIZE, SIZE).has_point(target) else Vector2.INF
