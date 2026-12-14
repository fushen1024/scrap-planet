extends RefCounted

## 首区向西的连续水道。负横坐标保留原地图每个陆地格、废品 ID 和闸口。
const Recycling := preload("res://core/recycling.gd")
const Work := preload("res://core/powered_work.gd")
const WIDTH := 48
const SHORE := Vector2(2.5, 26.5)
const WET := "facility_wet"
const FLOAT := {"metal": 6, "plastic": 4, "organic": 2}
const DIVE := {"metal": 5, "plastic": 3, "organic": 2}
const GOODS := {
	"wet_drum": {"display_name": "漂流桶", "texture": "res://assets/waste/floating_drum.png",
		"units": 2, "materials": {"metal": 1, "plastic": 2}},
	"wet_net": {"display_name": "湖底渔网", "texture": "res://assets/waste/tangled_net.png",
		"units": 2, "materials": {"plastic": 1, "organic": 2}},
	"wet_wreck": {"display_name": "沉船残骸", "texture": "res://assets/waste/wreck_fragment.png",
		"units": 3, "materials": {"metal": 4, "plastic": 1}},
}
const LAND := 0
const SURFACE := 1
const DEEP := 2
const ROCK := 3
const REEF := 4
const TERRAIN_SEED := ConfigLoader.DEFAULT_WORLD_SEED
var world_seed := TERRAIN_SEED

var equipment := 0
var active := false
var rows: Array = []
var tiles := PackedByteArray()
var finds := {}
var taken := {}
var station := {"id": WET, "pos": SHORE, "input_limit": 6, "input": {}, "output": {},
	"job": {}, "blocked": false, "accepted_items": GOODS}
var hint := ""
var lake_x := -11
const Roads := preload("res://systems/world/region_roads.gd")
var roads := []
var open_land := {}
var edge_rocks := {}
var _edge_water := {}
var _navigation: TestMap
var _dock_grid: AStarGrid2D
var _dock_gear := 0
var _blocked: Array = []
var _paths := {}
const _STRIDE := Roads.SIZE + 2
const _OFFSETS := [1, _STRIDE, -1, -_STRIDE]
var _grid := PackedInt32Array()
var _skimmer_bank_seed := -1


func bind_map(cfg: Dictionary) -> void:
	# 载入非首区存档时同样要知道水域所用种子，不能用本区重试后的 seed。
	var chosen := int(cfg.get("world_seed", TERRAIN_SEED))
	if chosen != world_seed:
		world_seed = chosen
		tiles.clear()
		finds.clear()
		taken.clear()
	active = cfg.get("map_id") == "level_1"
	if active:
		_skimmer_bank_seed = -1
	rows = cfg.get("terrain_rows", []).duplicate()
	roads = Roads.exits_for(cfg.level_id, world_seed) if cfg.has("level_index") and rows.size() == Roads.SIZE else []
	open_land.clear()
	edge_rocks.clear()
	_edge_water.clear()
	_navigation = null
	_dock_grid = null
	_paths.clear()
	_grid.clear()
	_blocked = cfg.get("blocked_cells", [])
	if not roads.is_empty():
		Roads.Border.apply(cfg, rows, roads, open_land, edge_rocks, _edge_water)
	hint = ""
	if active and tiles.is_empty():
		generate(world_seed)


## 仅玩家的旱路导航使用这个副本。设备和物流继续访问原始 TestMap。
func navigation_map(map: TestMap) -> TestMap:
	if open_land.is_empty():
		return map
	if _navigation == null:
		var barriers := []
		# 外圈哨兵令邻格搜索不会绕到上一行或下一行。
		_grid.resize(_STRIDE * _STRIDE)
		_grid.fill(-1)
		for k in _STRIDE:
			_grid[k] = -2
			_grid[_STRIDE * (_STRIDE - 1) + k] = -2
			_grid[k * _STRIDE] = -2
			_grid[k * _STRIDE + _STRIDE - 1] = -2
		for entry in _blocked:
			var cell := Vector2i(int(entry[0]), int(entry[1])) if entry is Array else Vector2i(int(entry.x), int(entry.y))
			if not open_land.has(cell):
				barriers.append(entry)
				_grid[_cell_index(cell)] = -2
		_navigation = TestMap.new()
		_navigation.setup(map.width, map.height, barriers)
	return _navigation


func _cell_index(cell: Vector2i) -> int:
	return (cell.y + 1) * _STRIDE + cell.x + 1


## 多源反向 BFS。一次生成到整片岸线的最短旱路，玩家偏离路线后不必重扫全图。
func _border_paths(road: Dictionary) -> PackedInt32Array:
	var parent := _grid.duplicate()
	var queue := PackedInt32Array()
	for span in road.approaches:
		for k in range(span.x, span.y + 1):
			var cell := _cell_index(Roads.Border.cell_at(road.dir, k))
			if parent[cell] == -1:
				queue.append(cell)
				parent[cell] = cell
	var index := 0
	while index < queue.size():
		var cell := queue[index]
		index += 1
		for step in _OFFSETS:
			var next: int = cell + step
			if parent[next] == -1:
				parent[next] = cell
				queue.append(next)
	return parent


func path_to_edge(map: TestMap, pos: Vector2, road: Dictionary) -> Array:
	if road.is_empty() or open_land.is_empty() or not pos.is_finite() or not Rect2(0, 0, Roads.SIZE, Roads.SIZE).has_point(pos):
		return []
	if not _paths.has(road.target):
		navigation_map(map)
		_paths[road.target] = _border_paths(road)
	var parent: PackedInt32Array = _paths[road.target]
	var cell := _cell_index(Vector2i(pos.floor()))
	if parent[cell] < 0:
		return []
	var points := []
	while true:
		cell = parent[cell]
		points.append(Vector2(cell % _STRIDE, floori(float(cell) / _STRIDE)) - Vector2.ONE * 0.5)
		if parent[cell] == cell:
			break
	return points


## 返航不使用陆地导航副本：有负坐标、装备门槛、礁石和真实登陆点。
## 只在第一次请求时建立当前装备的格网。机器人半径不足半格，四邻格中心间
## 可沿直线移动，不从两个礁石间斜穿；终点始终位于岸上，不停在隔岸交互范围。
func route_to_station(map: TestMap, pos: Vector2, radius: float) -> Dictionary:
	if not active or equipment < SURFACE or not can_stand(map, pos, radius):
		return {}
	if _dock_grid == null or _dock_gear != equipment:
		_dock_gear = equipment
		_dock_grid = AStarGrid2D.new()
		_dock_grid.region = Rect2i(-WIDTH, 0, WIDTH + map.width, map.height)
		_dock_grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
		_dock_grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
		_dock_grid.default_estimate_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
		_dock_grid.update()
		for y in map.height:
			for x in range(-WIDTH, map.width):
				var cell := Vector2i(x, y)
				var code := terrain(cell)
				if code > equipment or (code == LAND and not open_land.has(cell) and map.is_cell_blocked(cell)):
					_dock_grid.set_point_solid(cell)
	var cells := _dock_grid.get_id_path(Vector2i(pos.floor()), Vector2i(SHORE))
	if cells.is_empty():
		return {}
	var path := []
	for i in range(1, cells.size()):
		path.append(Vector2(cells[i]) + Vector2.ONE * 0.5)
	return {"goal": 1, "hops": [], "path": path}


func generate(seed_value: int) -> void:
	_dock_grid = null
	world_seed = seed_value
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed
	lake_x = rng.randi_range(-14, -10)
	var bend := rng.randf_range(-1.5, 1.5)
	tiles.resize((WIDTH + 1) * 64)
	tiles.fill(ROCK)
	for y in range(1, 63):
		for x in range(-WIDTH + 1, 1):
			var depth := ROCK
			var mid := 26.0 + bend * sin(x * 0.32)
			var width := 3.4 + maxf(0, -x - 16) * 0.6
			if absf(y - mid) <= width:
				depth = SURFACE
			if abs(x - lake_x) <= 2 and y >= 12 and y < 27:
				depth = SURFACE
			if Vector2((x - lake_x) / 8.0, (y - 12) / 6.7).length() < 1.0:
				depth = SURFACE
			if x <= -26 + roundi(sin(y * 0.46) * 2.0):
				depth = SURFACE if x > -33 + roundi(sin(y * 0.55)) else DEEP
				if abs(y - 26) >= 4 and rng.randi_range(0, 34) == 0:
					depth = REEF
			tiles[y * (WIDTH + 1) - x] = depth
	finds.clear()
	for x in [-3, -6, -9, -16, -21, -25, -30]:
		_add(Vector2i(x, 26), "wet_drum")
	for y in [21, 17, 13, 9]:
		_add(Vector2i(lake_x, y), "wet_net")
	for x in [-35, -38, -41, -45]:
		_add(Vector2i(x, 26), "wet_wreck")
	# 侧湾鼓励探索，保留从主航线到残骸的无礁通道。
	for side in [-1, 1]:
		for y in [10, 15]:
			_add(Vector2i(lake_x + side * rng.randi_range(4, 5), y), "wet_net")
		for x in [-37, -43]:
			var target_y: int = 26 + side * rng.randi_range(6, 11)
			for y in range(26, target_y + side, side):
				tiles[y * (WIDTH + 1) - x] = DEEP
			_add(Vector2i(x, target_y), "wet_wreck")


func _add(cell: Vector2i, item: String) -> void:
	var id := "water_%d_%d" % [cell.x, cell.y]
	finds[id] = {"id": id, "item_id": item, "position": Vector2(cell) + Vector2.ONE * 0.5}


## 只读西水原图。玩家换区后 terrain() 改为当地地貌，不能拿它替远处的水机寻路。
## 只返回实际浅水、深水或不可航；地形本身不授予设备深潜能力。
func skimmer_depth(cell: Vector2i) -> int:
	if cell.x <= -WIDTH or cell.x > 0 or cell.y <= 0 or cell.y >= Roads.SIZE - 1 \
			or tiles.size() != (WIDTH + 1) * Roads.SIZE:
		return ROCK
	var depth := tiles[cell.y * (WIDTH + 1) - cell.x]
	return depth if depth == SURFACE or depth == DEEP else ROCK


## 原水面机仍然只通行浅水，不因玩家获得潜水模块而自动升级。
func skimmer_cell(cell: Vector2i) -> bool:
	return skimmer_depth(cell) == SURFACE


static func _shore_clear(terrain_rows: Array, blocked: Array) -> bool:
	var y := int(SHORE.y)
	if terrain_rows.size() != Roads.SIZE or not terrain_rows[y] is String or terrain_rows[y].length() != Roads.SIZE:
		return false
	var original := TestMap.new()
	original.setup(Roads.SIZE, Roads.SIZE, blocked)
	for point in [SHORE + Vector2.LEFT, SHORE]:
		if not original.can_stand(point, 0.4) or terrain_rows[y][int(point.x)] not in [".", ",", "u", "g"]:
			return false
	return true


## 专用浮泊位距岸站两格；只校验首区原有干岸，不修改玩家站点、交货半径或导航网。
func skimmer_dock() -> Vector2:
	var berth := SHORE + Vector2.LEFT * 2.0
	if not is_same(station.get("id"), WET) or not is_same(station.get("pos"), SHORE) \
			or world_seed < 0 or not skimmer_cell(Vector2i(berth)):
		return Vector2.INF
	if _skimmer_bank_seed != world_seed:
		# 首区绑定后同时核对现场和原图。远区直接读档只核对首区原图。
		var cfg := ConfigLoader.load_level_config(0, world_seed)
		if cfg.get("map_id") != "level_1" or cfg.get("world_seed") != world_seed \
				or cfg.map_width != Roads.SIZE or cfg.map_height != Roads.SIZE \
				or not _shore_clear(cfg.terrain_rows, cfg.blocked_cells) or (active and not _shore_clear(rows, _blocked)):
			return Vector2.INF
		_skimmer_bank_seed = world_seed
	return berth


func terrain(cell: Vector2i) -> int:
	if active and cell.x <= 0:
		if cell.x < -WIDTH or cell.y < 0 or cell.y >= 64:
			return ROCK
		return tiles[cell.y * (WIDTH + 1) - cell.x]
	if cell.x > 0 and cell.y > 0 and cell.y < rows.size() - 1 and cell.x < rows[cell.y].length() - 1:
		return SURFACE if rows[cell.y][cell.x] == "w" else LAND
	if _edge_water.has(cell):
		return SURFACE
	if edge_rocks.has(cell):
		return ROCK
	return LAND


func form(pos: Vector2) -> int:
	return terrain(Vector2i(pos.floor()))


func can_stand(map, pos: Vector2, radius: float, explain := false) -> bool:
	if not pos.is_finite() or pos.x < (-WIDTH if active else 0) or pos.x >= map.width or pos.y < 0 or pos.y >= map.height:
		return false
	for offset in [Vector2(-1,-1), Vector2(-1,1), Vector2(1,-1), Vector2(1,1)]:
		var p: Vector2 = pos + offset * radius
		if p.x < 1 or p.x >= 63 or p.y < 1 or p.y >= 63:
			if open_land.has(Vector2i(p.floor())):
				continue
			# 中心尚未过界时，机身四角可伸到邻区同一段陆地或水面。
			if p.x < 0 or p.y < 0 or p.x >= map.width or p.y >= map.height:
				if not Roads.at_edge(roads, p, 0.0, equipment > 0).is_empty():
					continue
		var depth := form(p)
		if depth == LAND:
			if not map.is_point_walkable(p):
				return false
		elif depth > equipment:
			if explain and depth <= DEEP:
				hint = "工坊 > 回收 > 水域 · 制作" + ("浮航模块" if equipment == 0 else "潜水模块")
			return false
	return true


func install(world, kind: Variant) -> StringName:
	if kind not in ["float", "dive"]:
		return &"invalid_payload"
	if (kind == "float" and equipment != 0) or (kind == "dive" and equipment != 1):
		return &"module_order"
	if not world.spend_materials(FLOAT if kind == "float" else DIVE):
		return &"insufficient_materials"
	equipment += 1
	hint = ""
	return &""


func collect(world, radius: float, events: Array) -> void:
	var p: Vector2 = world.robot.pos
	var depth := form(p)
	if not active or depth not in [SURFACE, DEEP] or depth > equipment:
		return
	for id in finds:
		if taken.has(id):
			continue
		var row: Dictionary = finds[id]
		var target: Vector2 = row.position
		if p.distance_to(target) > radius or form(target) != depth or world.remaining_capacity() < GOODS[row.item_id].units:
			continue
		var clear := true
		var steps := ceili(p.distance_to(target) * 4)
		for i in range(1, steps):
			if form(p.lerp(target, float(i) / steps)) != depth:
				clear = false
				break
		if clear:
			taken[id] = true
			world.add_cargo(row.item_id, 1)
			events.append({"type": &"waste_collected", "tick": world.tick, "payload": {
				"waste_id": id, "item_id": row.item_id, "quantity": 1, "position": target}})


## 只证明真实水站此刻因出料空间不足卡住。断电中的在制任务、过期的堵仓标记
## 和尚未尝试开工的输入都不能当成稳定状态。外层仍须证明期间没有收货或增益到期。
func skimmer_station_stalled(world: WorldState) -> bool:
	return _blocked_input(world) and Recycling.plan(world, station).is_empty()


func _blocked_input(world: WorldState) -> bool:
	if not is_same(station.get("blocked"), true) or world == null or world.water != self \
			or world.world_seed != world_seed or not skimmer_dock().is_finite() \
			or not station.job.is_empty() or station.input.is_empty():
		return false
	for id in station.input:
		if not GOODS.has(id) or not station.input[id] is int or station.input[id] < 1:
			return false
	return world.facility_input_used(station) <= station.input_limit


## active 只表示玩家是否在首区；离开后共享水站仍按同一份供电进度运行。
func prepare(world) -> bool:
	# 上一步的产量加成到期后，同一批次可能已能装下。只清除失效的等待标记，
	# 实际预留、倍率和进度仍由原来的水站开工流程统一决定。
	if _blocked_input(world) and not Recycling.plan(world, station).is_empty():
		station.blocked = false
	return Recycling.prepare(world, station)


func consume(world, events: Array, work_units: int) -> void:
	var produced := Recycling.consume(world, station, work_units)
	if not produced.is_empty():
		events.append({"type": &"batch_completed", "tick": world.tick,
			"payload": {"facility_id": WET, "materials": produced}})


func step(world, events: Array) -> void:
	prepare(world)
	consume(world, events, Work.SCALE)


func area(pos: Vector2) -> String:
	if not active or pos.x > 1:
		return "水面"
	if pos.x <= -23 or pos.y < 2:
		return "外海" if form(pos) == DEEP else "近海"
	if pos.y < 21 and pos.x >= -22:
		return "镜湖"
	return "河口" if pos.x < -16 else "西河"


func view(world) -> Dictionary:
	var p: Vector2 = world.robot.pos
	var items := []
	if active:
		for id in finds:
			if not taken.has(id):
				items.append(finds[id].duplicate())
	var count := 0
	for id in GOODS:
		count += world.cargo.get(id, 0)
	var info := {"home": active, "gear": equipment, "form": form(p), "area": area(p), "finds": items,
		"wet_count": count, "hint": hint, "lake_x": lake_x, "remaining": finds.size() - taken.size(),
		"near": active and p.distance_to(SHORE) <= 1.8, "station": Recycling.view(world, station)}
	if active and p.x < 1:
		info.seed = world_seed
		info.tiles = tiles.duplicate()
	return info


func snapshot() -> Dictionary:
	var ids := taken.keys()
	ids.sort()
	return {"version": 1, "seed": world_seed, "equipment": equipment, "taken": ids,
		"input": station.input.duplicate(), "job": station.job.duplicate(true), "output": station.output.duplicate()}


func restore(data: Variant, world, allow_partial := false) -> bool:
	if not data is Dictionary or data.get("version") != 1 or data.get("seed") != world_seed:
		return false
	var gear = data.get("equipment")
	if not (gear is float or gear is int) or not (gear >= 0 and gear <= 2 and int(gear) == gear):
		return false
	if not data.get("taken") is Array or not data.get("input") is Dictionary:
		return false
	equipment = int(data.equipment)
	if tiles.is_empty():
		generate(world_seed)
	for id in data.taken:
		if not finds.has(id) or taken.has(id):
			return false
		var cell := Vector2i(finds[id].position.floor())
		if tiles[cell.y * (WIDTH + 1) - cell.x] > equipment:
			return false
		taken[id] = true
	for key in data.input:
		var n = data.input[key]
		if not GOODS.has(key) or not (n is float or n is int) or not (n >= 1 and n <= 6 and int(n) == n):
			return false
		station.input[key] = int(n)
	return world.facility_input_used(station) <= station.input_limit and Recycling.restore(world, station, data, allow_partial)
