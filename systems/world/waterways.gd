extends RefCounted

## 首区向西的连续水道。负横坐标保留原地图每个陆地格、废品 ID 和闸口。
const Recycling := preload("res://core/recycling.gd")
const Work := preload("res://core/powered_work.gd")
const CollectionRules := preload("res://data/collection_rules.gd")
const Geography := preload("res://systems/world/world_geography.gd")
const WestPages := preload("res://systems/world/west_pages.gd")
const WIDTH := WestPages.WIDTH
const SHORE := Vector2(WestPages.DOCK) + Vector2.ONE * 0.5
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
const LAND := WestPages.LAND
const SURFACE := WestPages.SURFACE
const DEEP := WestPages.DEEP
const ROCK := WestPages.ROCK
const REEF := WestPages.REEF
const SHOAL := WestPages.SHOAL
const TERRAIN_SEED := ConfigLoader.DEFAULT_WORLD_SEED
var world_seed := TERRAIN_SEED
var geo: Geography
var level_id := 0
var world_size := Vector2i.ZERO
var _global := false

var equipment := 0
var diving := false
var active := false
const LandSurface := preload("res://systems/world/land_surface.gd")
var _surface: LandSurface
var _remote_key := Vector3i(-1, -1, -1)
var _rows: Array = []
var rows: Array:
	get:
		return _surface.expose_rows() if _surface != null else _rows
	set(value):
		_detach_legacy()
		_surface = null
		_rows = value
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
var _dock_map: TestMap
var _dock_tiles := PackedByteArray()
var _chart_tiles := PackedByteArray()
var _blocked: Array = []
var _paths := {}
var _skimmer_bank_seed := -1


## 脱离的旧视图仍能用自己的采样核读旧行，但不应再提升正式图或消费后来的待过界项。
func _detach_legacy() -> void:
	if _surface != null:
		_surface._legacy_source = Callable()


func bind_map(cfg: Dictionary, allow_surface := true) -> void:
	_detach_legacy()
	_remote_key = Vector3i(-1, -1, -1)
	# 载入非首区存档时同样要知道水域所用种子，不能用本区重试后的 seed。
	var chosen := int(cfg.get("world_seed", TERRAIN_SEED))
	if chosen != world_seed:
		world_seed = chosen
		tiles.clear()
		finds.clear()
		taken.clear()
	# 新世界的 64² 经营中心不再是碰撞边界。缺失地理必须拒绝移动，不能回落成旧图。
	level_id = int(cfg.get("level_id", 0))
	_global = Geography.is_globe(cfg.get("generator_version"))
	geo = null
	world_size = Vector2i.ZERO
	if _global and cfg.get("world_size") is Vector2i:
		world_size = cfg.world_size
		geo = ConfigLoader.geography(world_seed, int(cfg.generator_version), world_size)
	active = cfg.get("map_id") == "level_1" and (not _global or (level_id == 1 and geo != null))
	if active:
		_skimmer_bank_seed = -1
	var raw: Array = cfg.get("terrain_rows", [])
	roads = Roads.exits_for(level_id, world_seed) if not _global and cfg.has("level_index") and raw.size() == Roads.SIZE else []
	open_land.clear()
	edge_rocks.clear()
	_edge_water.clear()
	_reset_routes()
	_blocked = cfg.get("blocked_cells", [])
	if allow_surface and not roads.is_empty() and ConfigLoader.matches_cached_generated_layout(cfg):
		var patches := {}
		Roads.Border.apply(cfg, [], roads, open_land, edge_rocks, _edge_water, patches)
		_surface = LandSurface.new(raw, patches)
		_rows = []
	else:
		_surface = null
		_rows = raw.duplicate()
		if not roads.is_empty():
			Roads.Border.apply(cfg, _rows, roads, open_land, edge_rocks, _edge_water)
	if active and tiles.is_empty():
		generate(world_seed)


## 仅在新远区的无行 setup 后同步调用，此时 _blocked 已绑定到本次副本。
func _bind_remote_land(cfg: Dictionary, plan: RegionGenerator.RegionPlan) -> void:
	_remote_key = plan._level_key
	roads = Roads.exits_for(cfg.level_id, world_seed)
	var patches := {}
	Roads.Border.apply(cfg, [], roads, open_land, edge_rocks, _edge_water, patches)
	_surface = LandSurface.new([], patches, plan, _blocked)


func _reset_routes() -> void:
	_navigation = null
	_dock_grid = null
	_paths.clear()
	_dock_map = null
	_dock_tiles.clear()
	_chart_tiles.clear()
	hint = ""


## 仅成功切区后接管临时世界已验证的正式陆地区域，不替换西水、库存或装备。
func adopt_land(prepared) -> void:
	_detach_legacy()
	_remote_key = prepared._remote_key
	level_id = prepared.level_id
	geo = prepared.geo
	_global = prepared._global
	world_size = prepared.world_size
	active = false
	_surface = prepared._surface
	if _remote_key.z >= 0:
		_surface._legacy_source = ConfigLoader.load_level_config.bind(_remote_key.z, _remote_key.x)
	_rows = []
	roads = prepared.roads
	open_land = prepared.open_land
	edge_rocks = prepared.edge_rocks
	_edge_water = prepared._edge_water
	_blocked = prepared._blocked
	_reset_routes()


func row_count() -> int:
	if _surface != null and not _surface._exposed:
		return Roads.SIZE
	return _surface._legacy.size() if _surface != null else _rows.size()


func row_width() -> int:
	if _surface != null and not _surface._exposed:
		return Roads.SIZE
	return surface_line(0).length()


func surface_line(y: int) -> String:
	if _surface != null:
		return _surface.line(y)
	return str(_rows[y]) if y >= 0 and y < _rows.size() else ""


func glyph_at(x: int, y: int) -> String:
	if _surface != null:
		return _surface.glyph_at(x, y)
	var row := surface_line(y)
	return row[x] if x >= 0 and x < row.length() else ""


## 仅玩家的旱路导航使用这个副本。设备和物流继续访问原始 TestMap。
func navigation_map(map: TestMap) -> TestMap:
	if open_land.is_empty():
		return map
	if _navigation == null:
		var barriers := []
		for entry in _blocked:
			var cell := Vector2i(int(entry[0]), int(entry[1])) if entry is Array else Vector2i(int(entry.x), int(entry.y))
			if not open_land.has(cell):
				barriers.append(entry)
		_navigation = TestMap.new()
		_navigation.setup(map.width, map.height, barriers)
	return _navigation


## 玩家可走格的唯一来源。格心半径不足半格，整机只覆盖本格；任一四邻格
## 格心之间的直线也只经过这两格。旱地设备仍用未摊开西岸的原始 TestMap。
func _route_grid(map: TestMap) -> AStarGrid2D:
	if _dock_grid != null and _dock_gear == equipment and _dock_map == map and _dock_tiles == tiles:
		return _dock_grid
	_dock_gear = equipment
	_dock_map = map
	_dock_tiles = tiles.duplicate()
	_paths.clear()
	var west := WIDTH if active else 0
	_dock_grid = AStarGrid2D.new()
	_dock_grid.region = Rect2i(-west, 0, west + map.width, map.height)
	_dock_grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	_dock_grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	_dock_grid.default_estimate_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	_dock_grid.update()
	for y in map.height:
		for x in range(-west, map.width):
			var cell := Vector2i(x, y)
			if not _cell_allowed(map, cell, false):
				_dock_grid.set_point_solid(cell)
	return _dock_grid


## 多源反向 BFS。岸线允许从任意可通过的格心出界；无模块时保留旱路落点。
func _border_paths(grid: AStarGrid2D, road: Dictionary) -> Dictionary:
	var parent := {}
	var queue: Array[Vector2i] = []
	for k in Roads.SIZE:
		var cell := Roads.Border.cell_at(road.dir, k)
		if not grid.region.has_point(cell) or grid.is_point_solid(cell):
			continue
		if equipment == LAND and road.kind[k] == "L":
			var dry := false
			for span in road.approaches:
				if k >= span.x and k <= span.y:
					dry = true
					break
			if not dry:
				continue
		parent[cell] = cell
		queue.append(cell)
	var index := 0
	while index < queue.size():
		var cell := queue[index]
		index += 1
		for dir in [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]:
			var next: Vector2i = cell + dir
			if not parent.has(next) and grid.region.has_point(next) and not grid.is_point_solid(next):
				parent[next] = cell
				queue.append(next)
	return parent


func path_to_edge(map: TestMap, pos: Vector2, road: Dictionary, radius := 0.4) -> Array:
	if road.is_empty() or not roads.has(road) or not _route_start(map, pos, radius):
		return []
	var grid := _route_grid(map)
	if not _paths.has(road.target):
		_paths[road.target] = _border_paths(grid, road)
	var parent: Dictionary = _paths[road.target]
	var cell := Vector2i(pos.floor())
	if not parent.has(cell):
		return []
	var cells: Array[Vector2i] = [cell]
	while parent[cell] != cell:
		cell = parent[cell]
		cells.append(cell)
	# 已经在接边格时仍返回格心，空数组留给真正不可达的路线。
	if cells.size() == 1:
		var center := Vector2(cell) + Vector2.ONE * 0.5
		return [center] if can_stand(map, center, radius) else []
	return _centers(map, cells, radius)


func _route_start(map: TestMap, pos: Vector2, radius: float) -> bool:
	return radius > 0.0 and radius < 0.5 and can_stand(map, pos, radius)


func path_to_point(map: TestMap, pos: Vector2, target: Vector2, radius := 0.4) -> Array:
	if _global:
		return path_to_place(map, pos, level_id, target, radius)
	if not _route_start(map, pos, radius) or not can_stand(map, target, radius):
		return []
	var cells := _route_grid(map).get_id_path(Vector2i(pos.floor()), Vector2i(target.floor()))
	if cells.is_empty() or cells.back() != Vector2i(target.floor()):
		return []
	return _centers(map, cells, radius)


## 取相邻世界格的带符号差逐段展开，整条线在当前地名的坐标系中连续。
## 不将相邻格各自投影到锚点最近副本，以免绕开障碍后在半圈处突然折返。
func path_to_place(map: TestMap, pos: Vector2, target_id: int, target: Vector2, radius := 0.4) -> Array[Vector2]:
	if geo == null or not _route_start(map, pos, radius) or not geo.owns_position(target_id, target):
		return []
	var local := Vector2i(pos.floor())
	var origin := geo.absolute(level_id, local)
	var goal := geo.absolute(target_id, Vector2i(target.floor()))
	if origin == goal:
		return []
	var line: Array[Vector2i] = geo.path(origin, goal, equipment >= SURFACE)
	if line.is_empty() or line.back() != goal:
		return []
	var cells: Array[Vector2i] = [local]
	var last := origin
	for cell in line:
		var dx := Geography.Coordinates.delta_x(last.x, cell.x, world_size.x)
		var delta := Vector2i(dx, cell.y - last.y)
		if delta.length_squared() != 1:
			return []
		local += delta
		cells.append(local)
		last = cell
	return _centers(map, cells, radius)


func route_to_station(map: TestMap, pos: Vector2, radius: float) -> Dictionary:
	if (not active and not _global) or not _route_start(map, pos, radius):
		return {}
	var path: Array
	if _global:
		path = path_to_place(map, pos, 1, SHORE, radius)
	else:
		path = path_to_point(map, pos, SHORE, radius)
	if path.is_empty() and (not active or Vector2i(pos.floor()) != Vector2i(SHORE)):
		return {}
	var hops := []
	if _global:
		var previous := level_id
		for point in path:
			var owner := geo.owner(geo.absolute(level_id, Vector2i(point.floor())))
			if owner == 0:
				return {}
			if previous != owner:
				hops.append(owner)
				previous = owner
	return {"goal": 1, "hops": hops, "path": path}


func _centers(map: TestMap, cells: Array[Vector2i], radius: float) -> Array[Vector2]:
	# HUD 同格内侧移不重算路线，不能只看查询时的偏移量。下一格侧面贴着
	# 障碍时先沿本格收回格心；两侧都开阔时可直达下一格，保留原航程。
	var align := false
	if cells.size() > 1:
		var next := Vector2(cells[1]) + Vector2.ONE * 0.5
		var side := Vector2(cells[1] - cells[0]).orthogonal()
		align = not _center_clear(map, next + side, radius) or not _center_clear(map, next - side, radius)
	var path: Array[Vector2] = []
	for cell in cells:
		var point := Vector2(cell) + Vector2.ONE * 0.5
		if not _center_clear(map, point, radius):
			return []
		if align or cell != cells.front():
			path.append(point)
	return path


## 导航的中间格可在别的地名；公开 can_stand 仍要求机身中心处于本地唯一副本。
func _center_clear(map: TestMap, point: Vector2, radius: float) -> bool:
	if _global:
		return _cell_allowed(map, Vector2i(point.floor()), false)
	return can_stand(map, point, radius)


func generate(seed_value: int) -> void:
	_dock_grid = null
	_chart_tiles.clear()
	world_seed = seed_value
	var west := WestPages.new(world_seed)
	lake_x = west.lake_x
	west.write_full(tiles)
	finds.clear()
	finds.merge(west.finds)


## 只读西水原图。玩家换区后 terrain() 改为当地地貌，不能拿它替远处的水机寻路。
## 只返回实际浅水、深水或不可航；地形本身不授予设备深潜能力。
func skimmer_depth(cell: Vector2i) -> int:
	return _west_depth(tiles, cell)


static func _west_depth(surface: PackedByteArray, cell: Vector2i) -> int:
	if cell.x <= -WIDTH or cell.x > 0 or cell.y <= 0 or cell.y >= WestPages.HEIGHT - 1 \
			or surface.size() != (WIDTH + 1) * WestPages.HEIGHT:
		return ROCK
	var code := surface[cell.y * (WIDTH + 1) - cell.x]
	return code if code == SURFACE or code == DEEP else ROCK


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
		if _global:
			# 驻留艇永远使用首区泊位，不取玩家当前地名下的同名局部格。
			if geo == null or geo.depth(1, Vector2i(berth)) != SURFACE \
					or geo.depth(1, Vector2i(SHORE + Vector2.LEFT)) != LAND or geo.depth(1, Vector2i(SHORE)) != LAND \
					or (active and not _shore_clear(rows, _blocked)):
				return Vector2.INF
			_skimmer_bank_seed = world_seed
			return berth
		# 首区绑定后同时核对现场和原图。远区直接读档只核对首区原图。
		var cfg := ConfigLoader.load_level_config(0, world_seed)
		if cfg.get("map_id") != "level_1" or cfg.get("world_seed") != world_seed \
				or cfg.map_width != Roads.SIZE or cfg.map_height != Roads.SIZE \
				or not _shore_clear(cfg.terrain_rows, cfg.blocked_cells) or (active and not _shore_clear(rows, _blocked)):
			return Vector2.INF
		_skimmer_bank_seed = world_seed
	return berth


func terrain(cell: Vector2i) -> int:
	if _global:
		if geo == null:
			return ROCK
		var code: int = geo.depth(level_id, cell)
		return ROCK if code < LAND or code > SHOAL else code
	if active and cell.x <= 0:
		if cell.x < -WIDTH or cell.y < 0 or cell.y >= WestPages.HEIGHT \
				or tiles.size() != (WIDTH + 1) * WestPages.HEIGHT:
			return ROCK
		return tiles[cell.y * (WIDTH + 1) - cell.x]
	if _surface != null and not _surface._exposed:
		if cell.x > 0 and cell.y > 0 and cell.y < Roads.SIZE - 1 and cell.x < Roads.SIZE - 1:
			return SURFACE if _surface.wet_at(cell.x, cell.y) else LAND
	else:
		var image: Array = _surface._legacy if _surface != null else _rows
		if cell.x > 0 and cell.y > 0 and cell.y < image.size() - 1 and cell.x < image[cell.y].length() - 1:
			return SURFACE if image[cell.y][cell.x] == "w" else LAND
	if _edge_water.has(cell):
		return SURFACE
	if edge_rocks.has(cell):
		return ROCK
	return LAND


## 水深描述地表；形态描述机器人。深水的水面也只需要浮航。
func depth(cell: Vector2i) -> int:
	match terrain(cell):
		LAND, SHOAL:
			return LAND
		SURFACE:
			return SURFACE
		DEEP:
			return DEEP
	return -1


func form(pos: Vector2) -> int:
	if not pos.is_finite():
		return ROCK
	var code := terrain(Vector2i(pos.floor()))
	if code == SHOAL:
		return LAND
	if code == DEEP:
		return DEEP if diving and equipment == DEEP else SURFACE
	return code


func _cell_allowed(map: TestMap, cell: Vector2i, explain: bool) -> bool:
	if not _global and (cell.x < (-WIDTH if active else 0) or cell.y < 0 or cell.x >= map.width or cell.y >= map.height):
		# 仅机身角在中心越界前可伸到邻区；没有对应的接壤地表则拒绝。
		return not Roads.at_edge(roads, Vector2(cell) + Vector2.ONE * 0.5, 0.0, equipment >= SURFACE).is_empty()
	var code := terrain(cell)
	if not WestPages.can_cross(code, equipment >= SURFACE):
		if explain:
			if code == SURFACE or code == DEEP:
				hint = "工坊 > 回收 > 水域 · 制作浮航模块"
			elif code == ROCK or code == REEF:
				hint = "前方有岩石，请沿岸绕行"
		return false
	# 西水含第 0 列，替换了原首区 TestMap 的封闭边缘。不可豁免内陆障碍。
	return _global or code != LAND or (active and cell.x <= 0) or open_land.has(cell) or not map.is_cell_blocked(cell)


func can_stand(map, pos: Vector2, radius: float, explain := false) -> bool:
	return _fits(map, pos, radius, explain, false)


## 分轴试走时中心可能已跨入相邻地名。此处先验全球地表，提交时再由目标地图验归属。
func can_drive(map: TestMap, pos: Vector2, radius: float, explain := false) -> bool:
	return _fits(map, pos, radius, explain, true)


func _fits(map: TestMap, pos: Vector2, radius: float, explain: bool, probe: bool) -> bool:
	if map == null or not pos.is_finite() or not is_finite(radius) or radius < 0.0 \
			or radius > maxi(map.width, map.height):
		return false
	if _global:
		if geo == null:
			return false
		if probe:
			if geo.locate(level_id, pos).is_empty():
				return false
		elif not geo.owns_position(level_id, pos):
			return false
	elif pos.x < (-WIDTH if active else 0) or pos.x >= map.width or pos.y < 0 or pos.y >= map.height:
		return false
	# 沿用包围盒边界与负坐标向下取整。逐格检查完整投影，不只看中心或四角。
	var first := Vector2i((pos - Vector2.ONE * radius).floor())
	var last := Vector2i((pos + Vector2.ONE * radius).floor())
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			if not _cell_allowed(map, Vector2i(x, y), explain):
				return false
	return true


## 调用方只在成功的移动/换区后同步。试走和只读导航绝不能改变当前层。
func sync_layer(pos: Vector2) -> void:
	if diving and (equipment != DEEP or not pos.is_finite() or terrain(Vector2i(pos.floor())) != DEEP):
		diving = false


func set_diving(map: TestMap, pos: Vector2, radius: float, enabled: Variant) -> StringName:
	if not enabled is bool:
		return &"invalid_payload"
	if enabled == diving:
		return &"already_in_layer"
	if enabled and equipment != DEEP:
		return &"needs_dive"
	if not can_stand(map, pos, radius) or (enabled and terrain(Vector2i(pos.floor())) != DEEP):
		return &"not_divable"
	diving = enabled
	hint = ""
	return &""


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


## 原生件的作业层不随玩家形态或清扫艇改装而改变。
static func item_layer(item: String) -> int:
	match item:
		"wet_drum", "wet_net":
			return SURFACE
		"wet_wreck":
			return DEEP
	return -1


## 玩家、驻留艇、异区恢复都以同一份西水原图核对身份和层。与当前陆区无关。
func find_layer(id: String) -> int:
	return _native_layer(id, finds, tiles)


static func _native_layer(id: String, catalog: Dictionary, surface: PackedByteArray) -> int:
	if not catalog.get(id) is Dictionary:
		return -1
	var row: Dictionary = catalog[id]
	if row.get("id") != id or not row.get("item_id") is String \
			or not row.get("position") is Vector2 or not row.position.is_finite():
		return -1
	var cell := Vector2i(row.position.floor())
	var layer := item_layer(row.item_id)
	if id != "water_%d_%d" % [cell.x, cell.y] or row.position != Vector2(cell) + Vector2.ONE * 0.5 \
			or layer != _west_depth(surface, cell):
		return -1
	return layer


## 仅由已经校验到达、作业层与舱位的两条收取路径同步提交。失败时不得再发货。
func take_find(id: String, layer: int) -> bool:
	if taken.has(id) or layer not in [SURFACE, DEEP] or layer > equipment or find_layer(id) != layer:
		return false
	taken[id] = true
	return true


## 在水面可越过深浅分界，潜水不得穿过露出水面的岸、礁或浅底。
## 依次检查线段穿过的每个格。恰过格角时两侧都必须通，不能斜吸穿礁。
func _clear_water(a: Vector2, b: Vector2, layer: int) -> bool:
	var cell := Vector2i(a.floor())
	var last := Vector2i(b.floor())
	var delta := b - a
	var step_x := signi(last.x - cell.x)
	var step_y := signi(last.y - cell.y)
	while cell != last:
		var tx := INF if cell.x == last.x else (cell.x + int(step_x > 0) - a.x) / delta.x
		var ty := INF if cell.y == last.y else (cell.y + int(step_y > 0) - a.y) / delta.y
		if is_equal_approx(tx, ty):
			if not _in_layer(cell + Vector2i(step_x, 0), layer) or not _in_layer(cell + Vector2i(0, step_y), layer):
				return false
			cell += Vector2i(step_x, step_y)
		elif tx < ty:
			cell.x += step_x
		else:
			cell.y += step_y
		if not _in_layer(cell, layer):
			return false
	return true


func _in_layer(cell: Vector2i, layer: int) -> bool:
	var code := terrain(cell)
	return code == DEEP or (layer == SURFACE and code == SURFACE)


func _can_collect(world, pos: Vector2, layer: int, row: Dictionary, radius: float) -> bool:
	var target: Vector2 = row.position
	return layer >= SURFACE and layer <= equipment and layer == item_layer(row.item_id) \
		and pos.distance_to(target) <= radius and world.remaining_capacity() >= world.unit_of(row.item_id) \
		and find_layer(row.id) == layer and _clear_water(pos, target, layer)


func collect(world, radius: float, events: Array) -> void:
	var p: Vector2 = world.robot.pos
	var layer := form(p)
	if not active or layer not in [SURFACE, DEEP] or not is_finite(radius) or radius < 0:
		return
	for id in finds:
		if taken.has(id):
			continue
		var row: Dictionary = finds[id]
		if not _can_collect(world, p, layer, row, radius) or not take_find(id, layer):
			continue
		world.add_cargo(row.item_id, 1)
		events.append({"type": &"waste_collected", "tick": world.tick, "payload": {
			"waste_id": id, "item_id": row.item_id, "quantity": 1, "position": row.position}})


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


func _west_chart(pos: Vector2) -> bool:
	return active and pos.x < 1.0 and (not _global or (pos.x >= 1 - WIDTH and pos.y >= 1 and pos.y < WestPages.HEIGHT - 1))


## 老航图上的外沿是不可航哨兵；新地理借用这一圈显示真正的邻格。
## 只改只读海图的副本，不把全球采样交给清扫艇，也不扩展历史清单。
func _chart() -> PackedByteArray:
	if not _global:
		return tiles.duplicate()
	if _chart_tiles.is_empty():
		_chart_tiles = tiles.duplicate()
		for y in WestPages.HEIGHT:
			_chart_tiles[y * (WIDTH + 1) + WIDTH] = terrain(Vector2i(-WIDTH, y))
		for y in [0, WestPages.HEIGHT - 1]:
			for i in WIDTH:
				_chart_tiles[y * (WIDTH + 1) + i] = terrain(Vector2i(-i, y))
	return _chart_tiles.duplicate()


func area(pos: Vector2) -> String:
	var code := terrain(Vector2i(pos.floor()))
	if not _west_chart(pos):
		if code == DEEP:
			return "深海"
		if code == SHOAL:
			return "浅滩"
		return "陆地" if code == LAND else "水面"
	if code == SHOAL:
		return "浅滩"
	if code == LAND:
		return "湖岸" if pos.y < 21 else "河岸"
	if pos.x <= -23 or pos.y < 2:
		return "外海" if code == DEEP else "近海"
	if pos.y < 21 and pos.x >= -22:
		return "镜湖"
	return "河口" if pos.x < -16 else "西河"


## 返航、卸货和界面共用原交互距离，只从水域站一侧的干岸交接。
func station_access(pos: Vector2) -> bool:
	return active and pos.is_finite() and is_same(station.get("id"), WET) and is_same(station.get("pos"), SHORE) \
		and pos.distance_to(SHORE) <= CollectionRules.UNLOAD_RANGE and terrain(Vector2i(pos.floor())) == LAND


func view(world, pickup_radius := 0.0) -> Dictionary:
	var p: Vector2 = world.robot.pos
	var items := []
	var cell := Vector2i(p.floor())
	var layer := form(p)
	if active:
		for id in finds:
			if not taken.has(id):
				var row: Dictionary = finds[id].duplicate()
				if geo != null:
					row.entity_id = geo.entity_id(geo.absolute(1, Vector2i(row.position.floor())), id)
				row.layer = item_layer(row.item_id)
				row.interactive = _can_collect(world, p, layer, row, pickup_radius)
				items.append(row)
	var count := 0
	for id in GOODS:
		count += world.cargo.get(id, 0)
	var info := {"home": active, "gear": equipment, "form": layer, "area": area(p), "finds": items,
		"terrain": terrain(cell), "depth": depth(cell), "diving": diving, "can_surface": diving,
		"can_dive": not diving and equipment == DEEP and terrain(cell) == DEEP,
		"wet_count": count, "hint": hint, "lake_x": lake_x, "remaining": finds.size() - taken.size(),
		"near": station_access(p), "station": Recycling.view(world, station)}
	if _west_chart(p):
		info.seed = world_seed
		info.world_size = world_size
		info.tiles = _chart()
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
	if not taken.is_empty() or not station.input.is_empty() or not station.job.is_empty() or not station.output.is_empty():
		return false
	# 在异地打开时，西水可能是冷的。先在临时目录核对，拒绝坏档不触发原对象生成。
	var candidate_tiles := tiles
	var candidate_finds := finds
	var candidate_lake := lake_x
	if tiles.is_empty():
		var west := WestPages.new(world_seed)
		candidate_tiles = PackedByteArray()
		west.write_full(candidate_tiles)
		candidate_finds = west.finds
		candidate_lake = west.lake_x
	var counts := {}
	var removed := {}
	for id in data.taken:
		if not id is String or removed.has(id):
			return false
		var layer := _native_layer(id, candidate_finds, candidate_tiles)
		if layer < SURFACE or layer > int(gear):
			return false
		var item: String = candidate_finds[id].item_id
		counts[item] = int(counts.get(item, 0)) + 1
		removed[id] = true
	# 在制品仍是 input 的子集，不可再算一遍；玩家和船舱的合账由 SaveCodec 校验。
	var wet := station.duplicate(true)
	for key in data.input:
		var n = data.input[key]
		if not key is String or not GOODS.has(key) or not (n is float or n is int) \
				or not (n >= 1 and n <= int(counts.get(key, 0)) and int(n) == n):
			return false
		wet.input[key] = int(n)
	if world.facility_input_used(wet) > wet.input_limit or not Recycling.restore(world, wet, data, allow_partial):
		return false
	if tiles.is_empty():
		tiles = candidate_tiles
		finds = candidate_finds
		lake_x = candidate_lake
		_reset_routes()
	# 世界档解码器在验证机器人坐标后，才可请求进入新版本保存的潜水层。
	equipment = int(gear)
	diving = false
	taken = removed
	station.input = wet.input
	station.output = wet.output
	station.job = wet.job
	return true
