extends SceneTree

const Water := preload("res://systems/world/waterways.gd")
const Roads := preload("res://systems/world/region_roads.gd")
# 4.7.2 交付版实测值；覆盖 20 区地形、碰撞、废品 ID / 坐标、道路和首区水域。
const LEGACY := [3041384181, 1489301922, 1426986119, 3878137599, 1073699762,
	3208440680, 560471247, 3084610731, 1437119751, 2106520836, 1484186610,
	3042565271, 3772561991, 2461537142, 498036680, 3319652885, 563943204,
	1962694913, 1324960978, 3482172600]
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _layout(cfg: Dictionary, water: RefCounted, historical := false) -> int:
	var tiles: PackedByteArray = water.tiles
	if historical:
		# 历史水图把可走干岸和浅滩都编码成 ROCK；只在原冻结摘要中折回。
		# 水面、深水、真礁、外墙和原生 ID 原样比较，实际寻路仍用新版地表。
		tiles = tiles.duplicate()
		for i in tiles.size():
			if tiles[i] in [Water.LAND, Water.SHOAL]:
				tiles[i] = Water.ROCK
	return hash([cfg.map_id, cfg.seed, cfg.terrain_rows, cfg.blocked_cells, cfg.wastes,
		cfg.robot_pos, cfg.facilities, water.rows, water.roads, tiles, water.finds])


func _legacy() -> bool:
	for index in 20:
		var cfg := ConfigLoader.load_level_config(index)
		var water := Water.new()
		water.bind_map(cfg)
		if _layout(cfg, water, true) != LEGACY[index] or cfg != ConfigLoader.load_level_config(index, 2024):
			return false
	return true


func _water_routes(world_seed: int) -> bool:
	var water := Water.new()
	water.bind_map(ConfigLoader.load_level_config(0, world_seed))
	if water.snapshot().seed != world_seed or water.finds.size() != 23:
		return false
	for gear in [1, 2]:
		# 只从原首区西岸出发；不能经陆地绕过礁石。
		var queue := [Vector2i(0, 26)]
		var seen := {queue[0]: true}
		var cursor := 0
		while cursor < queue.size():
			var cell: Vector2i = queue[cursor]
			cursor += 1
			for dir in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				var neighbor: Vector2i = cell + dir
				if neighbor.x <= 0 and not seen.has(neighbor) and water.terrain(neighbor) <= gear:
					seen[neighbor] = true
					queue.append(neighbor)
		for row in water.finds.values():
			if seen.has(Vector2i(row.position.floor())) != (row.item_id != "wet_wreck" or gear == 2):
				return false
	water.bind_map(ConfigLoader.load_level_config(7, world_seed))
	return not water.active and water.snapshot().seed == world_seed


func _land(cfg: Dictionary, reachable: Dictionary, expected: int) -> bool:
	if not reachable.has(Vector2i(cfg.robot_pos)) or cfg.wastes.size() != expected:
		return false
	if not reachable.has(Vector2i(cfg.facilities[0].pos) + Vector2i(3, 0)):
		return false
	for row in cfg.wastes:
		if not reachable.has(Vector2i(row.pos)):
			return false
	return true


func _edge(water: RefCounted, edge: Dictionary, map: TestMap, reachable: Dictionary) -> bool:
	if edge.kind.count("L") < 20 or edge.spans.size() < 2 or edge.spans.back().y - edge.spans.front().x < 40:
		return false
	if not reachable.has(Vector2i(edge.center - Vector2(edge.dir))):
		return false
	for k in 64:
		var cell := Roads.Border.cell_at(edge.dir, k)
		var p := Vector2(cell) + Vector2.ONE * 0.5 + Vector2(edge.dir) * 0.47
		if edge.kind[k] == "L":
			# 每个可过界格的内侧必须能直达基地，不能在水中强行画出一条过道。
			if not reachable.has(cell - edge.dir) or water.rows[cell.y][cell.x] != edge.ground[k]:
				return false
		for gear in [0, 1]:
			water.equipment = gear
			var ok: bool = edge.kind[k] == "L" or (edge.kind[k] == "W" and gear == 1)
			if water.can_stand(map, p, 0.4) != ok:
				return false
			var cross := Roads.crossing(water.roads, p + Vector2(edge.dir) * 0.06, 0.4, gear > 0)
			if (cross.get("target") == edge.target) != ok:
				return false
	return true


func _world(world_seed: int, reverse: bool) -> Dictionary:
	var layouts := {}
	var pairs := {}
	var levels := ConfigLoader.load_level_list()
	var result := {"layouts": layouts, "land": true, "edges": true}
	var indices := range(20)
	if reverse:
		indices.reverse()
	for index in indices:
		var cfg := ConfigLoader.load_level_config(index, world_seed)
		if cfg.world_seed != world_seed or cfg.generator_version != 2:
			return {}
		var water := Water.new()
		water.bind_map(cfg)
		layouts[index] = _layout(cfg, water)
		if index == 0:
			result.water = hash([water.tiles, water.finds])
			result.shore = hash(water.rows)
		if index == 3:
			result.generated = hash([cfg.terrain_rows, cfg.wastes])
		var map := TestMap.new()
		map.setup(64, 64, cfg.blocked_cells)
		var reachable := map.reachable_from(Vector2i(cfg.facilities[0].pos))
		if index < 3:
			var fixed := ConfigLoader.load_level_config(index)
			if cfg.terrain_rows != fixed.terrain_rows or cfg.wastes != fixed.wastes or cfg.facilities != fixed.facilities:
				result.land = false
		elif not _land(cfg, reachable, int(levels[index].generated.waste_count)):
			print("内陆不通: ", world_seed, " 区 ", index + 1)
			result.land = false
		for edge in water.roads:
			var key := Vector2i(cfg.level_id, edge.target)
			if key in [Vector2i(1, 10), Vector2i(10, 1)] or not _edge(water, edge, map, reachable):
				print("边缘不通: ", world_seed, " ", key)
				result.edges = false
			pairs[key] = [edge.kind, edge.ground]
	for key in pairs:
		if pairs[key] != pairs.get(Vector2i(key.y, key.x)):
			result.edges = false
	result.edges = result.edges and pairs.size() == 60
	return result


func _init() -> void:
	var home := ConfigLoader.load_level_config(0)
	_check("原始配置同时标识世界种子与生成版本", home.get("world_seed") == 2024 and home.get("generator_version") == 1)
	_check("旧版 20 区地形与废品不变，水域保留冻结历史投影", _legacy())
	_check("超范围种子不进入地图缓存", ConfigLoader.load_level_config(0, -1).is_empty()
		and ConfigLoader.load_level_config(0, 2147483648).is_empty())
	var a := _world(0, false)
	var b := _world(2147483647, true)
	var c := _world(1024, false)
	_check("自选世界各区可从出生点到达所有废品、回收站和闸口", a.land and b.land and c.land)
	_check("三种子 180 向边缘可自然绕行且两侧地貌一致", a.edges and b.edges and c.edges)
	_check("不同种子生成不同内陆和相邻地貌", a.generated != b.generated and a.shore != b.shore)
	_check("不同种子生成不同水域", a.water != b.water)
	_check("河湖海连通、装备分层、离区仍保留水域种子", _water_routes(0) and _water_routes(2147483647) and _water_routes(1024))
	var changed := ConfigLoader.load_level_config(3, 0)
	changed.wastes.clear()
	_check("返回的配置不污染缓存", not ConfigLoader.load_level_config(3, 0).wastes.is_empty())
	_check("切档后反向访问不改变世界", _world(0, true) == a)
	_check("自选世界不影响旧地图重建", _legacy())
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
