extends RefCounted

## v3 / v4 世界的纯地理层。二十个 64² 经营中心只是地标，不是物理边界。
## 视野页和只读目录可丢弃，不持有 WorldState、玩家、驻机、在途或采集状态。
const Coordinates := preload("res://systems/world/world_coordinates.gd")
const West := preload("res://systems/world/west_pages.gd")
const Transition := preload("res://systems/world/terrain_transition.gd")
const FieldCatalog := preload("res://systems/world/field_catalog.gd")
const VERSION := 3
const CONTINUITY := 4
const CANDIDATE := Vector2i(2048, 1024)
const COMPACT := Vector2i(512, 256)
const CENTER := 64
const PAGE := 8
const INVALID := Coordinates.INVALID
const SHIFT := 5
const GRID := 1 << SHIFT
const GRID_MASK := GRID - 1
const LAND := West.LAND
const SWEEPER_DEPTH_UNAVAILABLE := -1
const SWEEPER_DEPTH_COLD := -2
const SHOAL := West.SHOAL
const MAX_PAGES := 80
const MAX_CENTERS := 6
const MAX_MATERIAL_PAGES := 128
const MAX_SURFACE_PAGES := 80
const MAX_ATLAS_PAGES := 192
const MAX_PENDING_ATLAS := 32
const FIELD_ITEMS := ["crushed_can", "glass_bottle", "rubber_hose", "scrap_metal"]
const FIELD_LIMIT := 2
const MAX_FIELD_ITEMS := 20 * FIELD_LIMIT
const MAX_FIELD_ID_LENGTH := FieldCatalog.MAX_ID_LENGTH
const STEPS := [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]
const INDEX_BITS := 21  # 上限 2048×1024
const H_BITS := 12
const INDEX_MASK := (1 << INDEX_BITS) - 1
const ROUTE_LIMIT := 4
const CACHED_LENGTH := 4096
const ISLAND_LIMIT := 2
var world_seed: int:
	get:
		return _seed
var world_size: Vector2i:
	get:
		return _size
var version: int:
	get:
		return _version
var _version := VERSION
var _stride := 0
var _elevation := PackedFloat32Array()
var _humidity := PackedFloat32Array()
var _rivers: Array[Dictionary] = []
var _west: West
var _shelf_span := 0.0
var _shelf_phase := 0.0
var _inlet_y := 0.0
var _centers := {}
# 每个实际展开过的中心保留 64 行占地位；0 为旧西水，不因展示缓存淘汰而变。
var _native_masks: Dictionary[int, PackedInt64Array] = {}
var _pages := {}
var _material_pages := {}
var _surfaces := {}
var _overview := {}
var _atlas := {}
var _atlas_pending := {}
var _routes := {}
var _islands := []
var _field := {}
var _field_pages := {}
var _field_ready := false
var _sites: FieldCatalog

var _size := Vector2i.ZERO
var _seed := -1
var _source: Callable
var _origins: Dictionary[int, Vector2i] = {}
var _biomes: Dictionary[int, String] = {}
var _districts: Dictionary[int, Rect2i] = {}
var _owners := PackedByteArray()
var _columns := PackedByteArray()
var _rows := PackedByteArray()


## 反序列化后的 3.0/4.0 同样是有效身份，不接受字符串、布尔或截断的小数。
static func is_globe(value: Variant) -> bool:
	return (value is int or value is float) and (value == VERSION or value == CONTINUITY)


## 按世界尺寸预建两条归属轴，不给每个技术页分配模拟。经线 0 穿过两岸连接处，
## 1→2 和 1→6 紧邻；西岸内海 (-47..0,1..62) 仍完整位于第一地名区。
func configure(seed_value: int, size: Vector2i, levels: Array, source: Callable,
		generator_version := VERSION) -> bool:
	if not is_globe(generator_version) or _seed >= 0 or seed_value < 0 or seed_value > 2147483647 or size not in [CANDIDATE, COMPACT] \
			or levels.size() != 20 or not source.is_valid():
		return false
	var west_padding := 2 * West.WIDTH
	var gap := (size.x - 5 * CENTER - west_padding) >> 2
	var step := CENTER + gap
	var latitude := floori(float(size.y - 4 * CENTER) / 3.0)
	var xs := [0, step, 2 * step, 3 * step, size.x - CENTER]
	var ys := [latitude, latitude + CENTER, size.y - latitude - 2 * CENTER, size.y - latitude - CENTER]
	var xcuts := _cuts(xs, size.x)
	var ycuts := _cuts(ys, size.y)
	var origins: Dictionary[int, Vector2i] = {}
	var districts: Dictionary[int, Rect2i] = {}
	var owners := PackedByteArray()
	owners.resize(20)
	for entry in levels:
		if not entry is Dictionary or not entry.get("id") is int or entry.id < 1 or entry.id > 20 \
				or not entry.get("grid_x") is int or entry.grid_x < 0 or entry.grid_x >= 5 \
				or not entry.get("grid_y") is int or entry.grid_y < 0 or entry.grid_y >= 4:
			return false
		var column := posmod(entry.grid_x - 3, 5)
		var row: int = entry.grid_y
		var index := row * 5 + column
		if owners[index] != 0 or origins.has(entry.id):
			return false
		owners[index] = entry.id
		origins[entry.id] = Vector2i(xs[column], ys[row])
		var a := Vector2i(xcuts[column], ycuts[row])
		var b := Vector2i(xcuts[column + 1], ycuts[row + 1])
		districts[entry.id] = Rect2i(a, b - a)
	if owners[9] != 1 or owners[5] != 2 or owners[4] != 6:
		return false
	_size = size
	_seed = seed_value
	_version = generator_version
	_source = source
	for entry in levels:
		_biomes[entry.id] = str(entry.get("biome", ""))
	_origins = origins
	_districts = districts
	_owners = owners
	_columns = _axis(xcuts)
	_rows = _axis(ycuts)
	_build_relief()
	if _version == CONTINUITY:
		_sites = FieldCatalog.new()
		# 不允许新档失去原生账后回落为旧清单。配置失败的对象由加载器直接丢弃。
		if not _sites.setup(self):
			return false
	return true


static func _cuts(origins: Array, extent: int) -> Array[int]:
	var cuts: Array[int] = [0]
	for i in range(1, origins.size()):
		cuts.append((origins[i - 1] + CENTER + origins[i]) >> 1)
	cuts.append(extent)
	return cuts


static func _axis(cuts: Array[int]) -> PackedByteArray:
	var indices := PackedByteArray()
	indices.resize(cuts.back())
	for i in range(cuts.size() - 1):
		for at in range(cuts[i], cuts[i + 1]):
			indices[at] = i
	return indices


func anchor(id: int) -> Vector2i:
	return _origins.get(id, INVALID)


## 按半开矩形归属，每格只有一个经济住址。第一地名含西水；独立计西水面积时先扣除。
func area(id: int) -> int:
	return _districts[id].get_area() if _districts.has(id) else 0


func district(id: int) -> Rect2i:
	return _districts.get(id, Rect2i())


func owner(cell: Vector2i) -> int:
	if not Coordinates.contains_y(cell.y, _size.y):
		return 0
	return _owners[_rows[cell.y] * 5 + _columns[posmod(cell.x, _size.x)]]


## 从任意本地格（可跨越经营区或技术页）取得唯一世界格。绝不折回南北极。
func absolute(id: int, local: Vector2i) -> Vector2i:
	if not _origins.has(id):
		return INVALID
	var origin := _origins[id]
	var y := origin.y + local.y
	if not Coordinates.contains_y(y, _size.y):
		return INVALID
	return Vector2i(posmod(origin.x + local.x, _size.x), y)


func relative(id: int, cell: Vector2i) -> Vector2i:
	if not _origins.has(id) or not Coordinates.contains_y(cell.y, _size.y):
		return INVALID
	var origin := _origins[id]
	return Vector2i(Coordinates.delta_x(origin.x, cell.x, _size.x), cell.y - origin.y)


## 在整数格上定位再平移浮点数，避免每帧把小位移先加到 2048 再减回来。
## 合法落点需由通行层另验机身。恢复时可用 owns_position 拒绝同点的非规范副本。
func locate(id: int, pos: Vector2) -> Dictionary:
	if not pos.is_finite() or not _origins.has(id) or absf(pos.x) > _size.x or absf(pos.y) > _size.y:
		return {}
	var floor_pos := Vector2i(pos.floor())
	var cell := absolute(id, floor_pos)
	var target := owner(cell)
	if target == 0:
		return {}
	var local := relative(target, cell)
	return {"id": target, "position": _translate(pos, floor_pos, local),
		"cell": cell, "world_position": _translate(pos, floor_pos, cell)}


static func _translate(pos: Vector2, old_cell: Vector2i, cell: Vector2i) -> Vector2:
	var point := pos + Vector2(cell - old_cell)
	# 负向过缝可能上舍入至下一格，向本格退回对应量级的单精度 ULP。
	if point.x >= cell.x + 1:
		point.x = cell.x + 1.0 - maxf(1.0, absf(point.x)) * 0.00000011920928955078125
	if point.y >= cell.y + 1:
		point.y = cell.y + 1.0 - maxf(1.0, absf(point.y)) * 0.00000011920928955078125
	return point


func owns_position(id: int, pos: Vector2) -> bool:
	var home := locate(id, pos)
	return not home.is_empty() and home.id == id and home.position == pos


## 读取顺序、显示副本、缓存和当前驻留区域均不参与身份。局部货账仍用原生小 ID。
func entity_id(cell: Vector2i, kind: String) -> String:
	if kind.is_empty() or not Coordinates.contains_y(cell.y, _size.y):
		return ""
	var canonical := Coordinates.canonical(cell, _size)
	return "g%d_%d_%dx%d_%d_%d_%s" % [_version, _seed, _size.x, _size.y, canonical.x, canonical.y, kind]


func _visible(id: int, bounds: Rect2) -> bool:
	return _origins.has(id) and bounds.is_finite() and bounds.has_area() \
		and bounds.size.x <= _size.x and bounds.size.y <= _size.y \
		and absf(bounds.position.x) <= _size.x * 2 and absf(bounds.position.y) <= _size.y * 2


## 返回本地格偏移；跨经线只增绘制副本，不复制实体。西岸件与第一中心共用一个原点。
func visible_centers(id: int, local_bounds: Rect2) -> Array:
	if not _visible(id, local_bounds):
		return []
	var result := []
	var origin := _origins[id]
	for target in _origins:
		var offset := _origins[target] - origin
		var west := West.WIDTH if target == 1 else 0
		var cycle := floori((local_bounds.position.x - offset.x + west) / _size.x)
		for n in range(cycle, cycle + 2):
			var copy := offset + Vector2i(n * _size.x, 0)
			var extent := Rect2(copy.x - west, copy.y, CENTER + west, CENTER)
			if local_bounds.intersects(extent):
				result.append({"id": target, "offset": copy})
	return result


func in_center(id: int, pos: Vector2) -> bool:
	return owns_position(id, pos) and pos.x >= (-West.WIDTH if id == 1 else 0) \
		and pos.x < CENTER and pos.y >= 0 and pos.y < CENTER


## 先决定世界尺度的海陆、湿度与水系。格点的东西邻接始终正模，
## 经纬气候不取决于地块访问顺序或地块生成器为原生件选择的重试盐。
func _build_relief() -> void:
	_west = West.new(_seed)
	var finds := {}
	for row in _west.finds.values():
		var local := Vector2i(row.position.floor())
		finds[Vector2i(-local.x, local.y)] = true
	_native_masks[0] = _clearance(finds)
	_shelf_span = minf(132.0, anchor(1).x - anchor(10).x - CENTER - West.WIDTH - 14)
	_shelf_phase = _noise(2, 17, 47) * TAU
	_inlet_y = anchor(1).y + 49.0 + _noise(1, 2, 31) * 6.0
	_stride = _size.x >> SHIFT
	var count := (_size.y >> SHIFT) + 1
	_elevation.resize(_stride * count)
	_humidity.resize(_stride * count)
	var phase := _noise(19, 3, 7) * TAU
	var offset := _noise(15, 5, 31) * TAU
	for y in count:
		var latitude := float(y) / (count - 1)
		for x in _stride:
			var longitude := TAU * x / _stride
			var rolling := sin(longitude * 3.0 + phase + 1.7 * sin(latitude * 8.0))
			var islands := cos(longitude * 5.0 - offset - latitude * 11.0)
			var rise := rolling * 0.54 + islands * 0.32 + _noise(x, y, 13) - 0.56
			_elevation[y * _stride + x] = rise
			_humidity[y * _stride + x] = _noise(x, y, 59)
	# 三处相邻经济中心之间的流域，每条河都经过源头湖、两岸浅滩和逐渐拓宽的河口。
	# 河心用绝对纬度连续求值；在页边不重置相位。河流的河口接入海盆。
	for source: int in [2, 3, 9]:
		var left := anchor(source).x + CENTER
		var right := anchor(3 if source == 2 else (9 if source == 3 else 10)).x
		var width := right - left
		var bend := minf(20.0, width * 0.18)
		var amplitude := 0.45 * bend
		var angle := TAU * _noise(source, 1, 11)
		var from_y := roundi(_size.y * (0.14 + _noise(source, 2, 29) * 0.21))
		var mouth_y := roundi(_size.y * (0.68 + _noise(source, 3, 37) * 0.14))
		var river := PackedInt32Array()
		river.resize(_size.y)
		for y in _size.y:
			var drift := sin(y * 0.043 + angle) + 0.55 * cos(y * 0.067 - angle)
			river[y] = roundi(left + width * 0.5 + amplitude * drift)
		_rivers.append({"left": left, "right": right, "from_y": from_y, "mouth_y": mouth_y,
			"channel": river, "lake": mini(17, (width >> 2))})


func _noise(x: int, y: int, salt: int) -> float:
	var n := ((x * 73856093) ^ (y * 19349663) ^ (_seed * 83492791) ^ salt) & 0x7fffffff
	n = ((n ^ (n >> 13)) * 1274126177) & 0x7fffffff
	return float((n ^ (n >> 16)) & 65535) / 65535.0


func _sample_grid(grid: PackedFloat32Array, p: Vector2i) -> float:
	var left := p.x >> SHIFT
	var right := (left + 1) % _stride
	var row := (p.y >> SHIFT) * _stride
	var dx := float(p.x & GRID_MASK) / GRID
	var dy := float(p.y & GRID_MASK) / GRID
	dx = dx * dx * (3.0 - 2.0 * dx)
	dy = dy * dy * (3.0 - 2.0 * dy)
	return lerpf(lerpf(grid[row + left], grid[row + right], dx),
		lerpf(grid[row + _stride + left], grid[row + _stride + right], dx), dy)


func _temperature(p: Vector2i, elevation: float) -> float:
	var latitude := absf((p.y + 0.5) * 2.0 / _size.y - 1.0)
	return clampf(1.05 - latitude - maxf(elevation, 0.0) * 0.2, 0.0, 1.0)


## 返回水面以上的有向距离；岸和滩分开，河口接续海面而非固定地块矩形。
func _river_distance(p: Vector2i) -> float:
	for river in _rivers:
		if p.x < river.left or p.x >= river.right or p.y < river.from_y - river.lake:
			continue
		var stream: PackedInt32Array = river.channel
		var dx := absi(p.x - stream[p.y])
		var distance := Vector2(p.x - stream[river.from_y], p.y - river.from_y).length() - float(river.lake)
		if p.y < river.from_y:
			return distance
		var growth := clampf(float(p.y - river.from_y) / (river.mouth_y - river.from_y), 0.0, 1.0)
		var delta := maxf(p.y - river.mouth_y, 0.0) * 0.35
		return minf(distance, dx - minf((river.right - river.left) * 0.4, 1.5 + growth * 2.0 + delta))
	return 9999.0


## 局部水深与显示字形由同一格产生；高位为已有地表字符，低三位为 B 的水深枚举。
static func _tile(glyph: String, code: int) -> int:
	return (glyph.unicode_at(0) << 3) | code


## 从西岸原外海向外展开一片弯曲陆架，左右都止于旧经营中心之外。
## 旧航图中的每一个水深、礁石、原生件仍优先由 West 决定。
func _shelf(p: Vector2i) -> int:
	var origin := _origins[1]
	var distance := origin.x - West.WIDTH - p.x
	if distance < -20 or distance > _shelf_span:
		return -1
	var x := distance / _shelf_span if distance >= 0 else -distance / 20.0
	var bend := _shelf_bend(x)
	var width := _shelf_width(x)
	var y := (p.y - origin.y - 31.5 - bend) / width
	var radius := x * x + y * y
	if radius > 1.0:
		return -1
	if radius > 0.94:
		return _tile("w", SHOAL)
	return _tile("w", West.SURFACE if radius > 0.72 else West.DEEP)


func _shelf_bend(x: float) -> float:
	return (sin(x * 5.0 + _shelf_phase) - sin(_shelf_phase)) * 4.0


func _shelf_width(x: float) -> float:
	return 40.0 + 2.0 * sin(x * 8.0 + _shelf_phase)


## 沿外陆架北岸向西、再沿南岸折回的布点参考，不代表可放置，须逐格回查 field_site。
func field_shelf() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if _shelf_span <= 0.0:
		return result
	var segments := ceili(_shelf_span / 30.0)
	var origin := _origins[1]
	for i in range(2 * segments + 1):
		var distance := roundi(_shelf_span * (segments - absi(segments - i)) / segments)
		var x := distance / _shelf_span
		var dy := _shelf_width(x) * sqrt(maxf(0.0, 1.0 - x * x))
		var y := roundi(origin.y + 31.5 + _shelf_bend(x) + (-dy if i < segments else dy))
		result.append(Vector2i(origin.x - West.WIDTH - distance, y))
	return result


## 同一条小湾跨世界经线，弧形缓坡只取两岸各四列内的无占用普通地面。
func _inlet(p: Vector2i) -> int:
	if p.x >= 4 and p.x < _size.x - 4:
		return -1
	var y := p.y + 0.5 - _inlet_y
	var x := Coordinates.delta_x(0, p.x, _size.x) + 0.5 - sin(y * 0.52) * 0.4
	var radius := x * x / 13.0 + y * y / 26.0
	if radius > 1.0:
		return -1
	return _tile("w", SHOAL if radius > 0.56 else West.SURFACE)


func _natural(p: Vector2i, id: int, local: Vector2i) -> int:
	if id == 1 and local.x > -West.WIDTH and local.x <= 0 and local.y > 0 and local.y < CENTER - 1:
		var depth_code := _west.depth(local)
		return _tile("," if depth_code in [LAND, West.ROCK] else "w", depth_code)
	var shelf := _shelf(p)
	if shelf >= 0:
		return shelf
	var inlet := _inlet(p)
	if inlet >= 0:
		return inlet
	var height := _sample_grid(_elevation, p)
	var wet := _sample_grid(_humidity, p)
	var temp := _temperature(p, height)
	var channel := _river_distance(p)
	var shore := _noise(p.x, p.y, 83)
	# 旧城外围逐步过渡，不让海面横切旧基地。主要水道优先，不被保护带截断。
	var outside := maxi(maxi(-local.x, local.x - CENTER + 1), maxi(-local.y, local.y - CENTER + 1))
	height = maxf(height, 0.44 - maxf(outside, 0) * 0.031)
	if channel <= 0.0:
		return _tile("w", West.SURFACE if channel >= -5.0 else West.DEEP)
	if channel <= 1.2:
		return _tile("w", SHOAL)
	if height < -0.055:
		var code := West.DEEP if height < -0.35 else West.SURFACE
		if shore < 0.013 and height > -0.23 and p.x % 3 == 0 and p.y % 3 == 0:
			code = West.REEF
		return _tile("w", code)
	if height < 0.0:
		return _tile("w", SHOAL)
	if channel < 3.0 or height < 0.06:
		return _tile(".", LAND)
	if temp < 0.13:
		return _tile("," if shore < 0.28 else ".", LAND)
	if height > 0.87 and shore < 0.09 and p.x % 3 == 0 and p.y % 3 == 0:
		return _tile(",", West.ROCK)
	return _tile("g" if wet + shore * 0.2 > 0.56 else ("," if height > 0.64 else "."), LAND)


## 只有原生布局决定防淹格，永远不读取可选景物。旧外圈原本封闭；
## 若将来的布局把出生点、处理场或废品放到那里，拒绝该布局而不是冲掉实体。
static func _native_cells(cfg: Dictionary) -> Dictionary:
	var inside := Rect2(1, 1, CENTER - 2, CENTER - 2)
	var spawn = cfg.get("robot_pos")
	if not spawn is Vector2 or not spawn.is_finite() or not inside.has_point(spawn):
		return {}
	var cells := {}
	cells[Vector2i(spawn.floor())] = true
	for row in cfg.facilities + cfg.wastes:
		if not row is Dictionary or not row.get("pos") is Vector2 or not row.pos.is_finite() \
				or not inside.has_point(row.pos):
			return {}
		cells[Vector2i(row.pos.floor())] = true
	return cells


## 仅滤去新水面淹没的陆地装饰。原生水景与参与选址的地标、建筑均不挪动。
static func _project_shore(cfg: Dictionary, rows: Array) -> void:
	if not cfg.get("decorations") is Array:
		return
	var props: Array = cfg.decorations.duplicate()
	for i in range(props.size() - 1, -1, -1):
		var cell := Vector2i(floori(props[i].x), floori(props[i].y))
		if Rect2i(0, 0, CENTER, CENTER).has_point(cell) and rows[cell.y][cell.x] == "w" \
				and cfg.terrain_rows[cell.y][cell.x] != "w":
			props.remove_at(i)
	cfg.decorations = props


static func _clearance(cells: Dictionary) -> PackedInt64Array:
	var mask := PackedInt64Array()
	mask.resize(CENTER)
	for cell: Vector2i in cells:
		var bits := 0
		for x in range(maxi(0, cell.x - 1), mini(CENTER, cell.x + 2)):
			bits |= 1 << x
		for y in range(maxi(0, cell.y - 1), mini(CENTER, cell.y + 2)):
			mask[y] |= bits
	return mask


## 只把仍与原河面四连通的湾口变为缓滩。原生件、硬地或岩石切断候选带时，
## 对岸的孤立候选保留原样。队列至多包含 13×6 格，已写的 SHOAL 不会再次入队。
func _join_station_banks(rows: Array, codes: PackedByteArray, reserved: PackedInt64Array) -> void:
	var queue: Array[Vector2i] = []
	for y in range(West.DOCK.y - 6, West.DOCK.y + 7):
		if codes[y * CENTER] in [West.SURFACE, SHOAL]:
			queue.append(Vector2i(0, y))
	var head := 0
	while head < queue.size():
		var from_cell := queue[head]
		head += 1
		for delta in STEPS:
			var cell: Vector2i = from_cell + delta
			if not _west.station_shoal(cell):
				continue
			var index := cell.y * CENTER + cell.x
			var line: String = rows[cell.y]
			if codes[index] != LAND or line[cell.x] not in [".", ",", "g"] \
					or (reserved[cell.y] & (1 << cell.x)) != 0:
				continue
			codes[index] = SHOAL
			line[cell.x] = "w"
			rows[cell.y] = line
			queue.append(cell)


## 保留原来的种子/重试盐、设施、废品和内部阻挡。替换旧封边及两岸缓坡；
## 全球页、设备的阻挡表和场景拿到的是同一组实际边缘，而非另一份接边贴图。
func _bind_center(id: int, cfg: Dictionary) -> Dictionary:
	if not _origins.has(id) or cfg.get("level_id") != id or cfg.get("world_seed") != _seed \
			or cfg.get("map_width") != CENTER or cfg.get("map_height") != CENTER \
			or not cfg.get("terrain_rows") is Array or cfg.terrain_rows.size() != CENTER \
			or not cfg.get("blocked_cells") is Array or not cfg.get("seed") is int \
			or not cfg.get("facilities") is Array or cfg.facilities.is_empty() \
			or not cfg.get("wastes") is Array or cfg.wastes.is_empty():
		return {}
	var occupied := _native_cells(cfg)
	if occupied.is_empty():
		return {}
	if _centers.has(id):
		var known: Dictionary = _centers[id]
		return known if known.seed == cfg.seed and known.map_id == cfg.map_id else {}
	var rows: Array = cfg.terrain_rows.duplicate()
	var codes := PackedByteArray()
	codes.resize(CENTER * CENTER)
	for entry in cfg.blocked_cells:
		if not entry is Array or entry.size() != 2:
			return {}
		var x := int(entry[0])
		var y := int(entry[1])
		if x < 0 or x >= CENTER or y < 0 or y >= CENTER:
			return {}
		codes[y * CENTER + x] = West.ROCK
	var origin := _origins[id]
	for y in CENTER:
		if not rows[y] is String or rows[y].length() != CENTER:
			return {}
		var line: String = rows[y]
		for x in CENTER:
			var index := y * CENTER + x
			if x == 0 or y == 0 or x == CENTER - 1 or y == CENTER - 1:
				var local := Vector2i(x, y)
				var edge := _natural(origin + local, id, local)
				codes[index] = edge & 7
				line[x] = String.chr(edge >> 3)
			elif line[x] == "w":
				codes[index] = West.SURFACE
			elif ((id == 1 and x >= CENTER - 4) or (id == 2 and x < 4)) \
					and codes[index] == LAND and line[x] in [".", ",", "g", "u"]:
				var local := Vector2i(x, y)
				var inlet := _inlet(origin + local)
				if inlet >= 0 and not occupied.has(local):
					codes[index] = inlet & 7
					line[x] = "w"
		rows[y] = line
	var reserved := _clearance(occupied)
	if id == 1 and _version == CONTINUITY:
		_join_station_banks(rows, codes, reserved)
	var gate := Vector2i(cfg.facilities[0].pos.floor())
	if not Rect2i(0, 0, CENTER, CENTER).has_point(gate) or codes[gate.y * CENTER + gate.x] != LAND:
		return {}
	_native_masks[id] = reserved
	var record := {"rows": rows, "depth": codes, "seed": cfg.seed, "map_id": cfg.map_id, "gate": origin + gate}
	# 有界原生中心缓存与视野页相互独立；都可释放，不保存设备或游戏进度。
	if _centers.size() >= MAX_CENTERS:
		_centers.erase(_centers.keys()[0])
	_centers[id] = record
	return record


func _center(id: int) -> Dictionary:
	if _centers.has(id):
		return _centers[id]
	if not _origins.has(id):
		return {}
	var cfg: Dictionary = _source.call(id - 1, _seed, false)
	return _bind_center(id, cfg)


func _has_center_config(id: int, scenery := true) -> bool:
	var known: Dictionary = _centers.get(id, {})
	return known.has("config") and (not scenery or known.decorated)


## 供加载器在主线程接收已核对会话与生成版本的原生结果。拒绝重叠世界边缘，
## 不借用预取队列的数组；晚到的无景物配置不能使已就绪的中心降级。
func _prepare_center(id: int, raw_config: Dictionary, scenery := true) -> bool:
	if not _origins.has(id) or raw_config.get("level_id") != id \
			or raw_config.get("world_seed") != _seed or raw_config.has("world_origin") \
			or raw_config.has("world_size") or is_globe(raw_config.get("generator_version")):
		return false
	if _has_center_config(id, scenery):
		return true
	return _install_center(id, raw_config.duplicate(true), scenery)


## 返回独立的配置，不从外部可变的场景投影向原生缓存反写。
func center_config(id: int, scenery := true) -> Dictionary:
	if not _origins.has(id):
		return {}
	if not _has_center_config(id, scenery):
		var cfg: Dictionary = _source.call(id - 1, _seed, scenery)
		if not _install_center(id, cfg, scenery):
			return {}
	return _centers[id].config.duplicate(true)


func _install_center(id: int, cfg: Dictionary, scenery: bool) -> bool:
	var center := _bind_center(id, cfg)
	if center.is_empty():
		return false
	cfg.generator_version = _version
	cfg.world_size = _size
	cfg.world_origin = _origins[id]
	if id == 1 or id == 2:
		_project_shore(cfg, center.rows)
	cfg.terrain_rows = center.rows.duplicate()
	var codes: PackedByteArray = center.depth
	var obstacles := []
	for i in codes.size():
		if codes[i] != LAND:
			obstacles.append([i % CENTER, i >> 6])
	cfg.blocked_cells = obstacles
	for item in cfg.wastes:
		var cell := absolute(id, Vector2i(item.pos.floor()))
		item.entity_id = entity_id(cell, item.id)
	center.config = cfg
	center.decorated = scenery
	return true


func _sample(p: Vector2i) -> int:
	var id := owner(p)
	if id == 0:
		return -1
	var local := p - _origins[id]
	if not Rect2i(0, 0, CENTER, CENTER).has_point(local):
		return _natural(p, id, local)
	var center := _center(id)
	if center.is_empty():
		return -1
	return (center.rows[local.y].unicode_at(local.x) << 3) | int(center.depth[local.y * CENTER + local.x])


## 页键是规范世界页号，不是地名区号。只保留有界的地表和深度，不持有任何实体变化。
func _page(key: Vector2i) -> Dictionary:
	if _pages.has(key):
		return _pages[key]
	var first := key * PAGE
	var lines: Array[String] = []
	var codes := PackedByteArray()
	codes.resize(PAGE * PAGE)
	for y in PAGE:
		var line := ""
		for x in PAGE:
			var value := _sample(first + Vector2i(x, y))
			if value < 0:
				return {}
			line += String.chr(value >> 3)
			codes[y * PAGE + x] = value & 7
		lines.append(line)
	if _pages.size() >= MAX_PAGES:
		_pages.erase(_pages.keys()[0])
	var data := {"key": key, "rows": lines, "depth": codes}
	_pages[key] = data
	return data


## 材质层只在有实际消费者时展开。原始 _page 为权威地表；显示层决不写回碰撞缓存。
## 保留相邻原料页，避免为相邻相机重算 24² 经纬气候。原始页淘汰不影响派生数据。
func _materials(key: Vector2i) -> Dictionary:
	if _material_pages.has(key):
		return _material_pages[key]
	var grid := _page(key)
	if grid.is_empty():
		return {}
	var kinds := PackedByteArray()
	var widths := PackedByteArray()
	var reserved := PackedByteArray()
	var first := key * PAGE
	for y in PAGE:
		var row: String = grid.rows[y]
		for x in PAGE:
			var p := first + Vector2i(x, y)
			var id := owner(p)
			var local := p - _origins[id]
			var height := _sample_grid(_elevation, p)
			var humidity := _sample_grid(_humidity, p)
			var fleck := _noise(p.x, p.y, 967)
			var width := Transition.band(height, humidity, fleck)
			widths.append(width)
			var kind := Transition.material(grid.depth[y * PAGE + x], row[x], _biomes[id], local,
				width, height, humidity, _temperature(p, height), fleck, id == 1)
			kinds.append(kind)
			reserved.append(int(_protected_site(id, local)))
	var data := {"rows": grid.rows, "depth": grid.depth, "kinds": kinds, "band": widths, "reserved": reserved}
	if _material_pages.size() >= MAX_MATERIAL_PAGES:
		_material_pages.erase(_material_pages.keys()[0])
	_material_pages[key] = data
	return data


## 只供可选预热，不创建页或中心。24² 含外圈的采样窗小于任一 64² 中心，
## 两个轴上若相交必有窗的一个端点在中心内，故只需四角。跨经线逐角环绕。
## 中间页可能在构造外圈时互相淘汰，不能因为碰巧缓存了部分原料就放行冷中心。
func can_warm_surface(key: Vector2i) -> bool:
	if key.y < 0 or key.y >= (_size.y >> 3):
		return false
	key.x = posmod(key.x, _size.x >> 3)
	if _surfaces.has(key):
		return true
	var first := (key - Vector2i.ONE) * PAGE
	var last := first + Vector2i.ONE * (Transition.SIDE - 1)
	var rect := Rect2i(0, 0, CENTER, CENTER)
	for y: int in [maxi(0, first.y), mini(_size.y - 1, last.y)]:
		for x: int in [posmod(first.x, _size.x), posmod(last.x, _size.x)]:
			var cell := Vector2i(x, y)
			var id := owner(cell)
			if not _centers.has(id) and rect.has_point(cell - _origins[id]):
				return false
	return true


## 同一规范页的 64 个只读格，按 y*8+x 排序；越极不取对岸，遇未就绪地表不缓存残页。
func surface_page(key: Vector2i) -> Array:
	if key.y < 0 or key.y >= (_size.y >> 3):
		return []
	var count := _size.x >> 3
	key.x = posmod(key.x, count)
	if _surfaces.has(key):
		return _surfaces[key]
	var ring := PackedByteArray()
	ring.resize(Transition.SIDE * Transition.SIDE)
	ring.fill(Transition.ABSENT)
	var center := {}
	for dy in range(-1, 2):
		var py := key.y + dy
		if py < 0 or py >= (_size.y >> 3):
			continue
		for dx in range(-1, 2):
			var source := _materials(Vector2i(posmod(key.x + dx, count), py))
			if source.is_empty():
				return []
			if dx == 0 and dy == 0:
				center = source
			var kinds: PackedByteArray = source.kinds
			var offset := (dy + 1) * PAGE * Transition.SIDE + (dx + 1) * PAGE
			for y in PAGE:
				for x in PAGE:
					ring[offset + x] = kinds[y * PAGE + x]
				offset += Transition.SIDE
	var cells := Transition.compose(key * PAGE, center, ring)
	if _surfaces.size() >= MAX_SURFACE_PAGES:
		_surfaces.erase(_surfaces.keys()[0])
	_surfaces[key] = cells
	return cells


## 可传未经环绕的绝对格。返回 cell 总是唯一规范副本，不携带本次绘制偏移。
func surface(cell: Vector2i) -> Dictionary:
	if not Coordinates.contains_y(cell.y, _size.y):
		return {}
	var p := Coordinates.canonical(cell, _size)
	var cells := surface_page(Vector2i(p.x >> 3, p.y >> 3))
	return {} if cells.is_empty() else cells[(p.y & 7) * PAGE + (p.x & 7)]


func depth(id: int, cell: Vector2i) -> int:
	return world_depth(absolute(id, cell))


## 只供清扫机的分片干路询价。冷中心只报告缺页，绝不同步生成/绑定。
## 与 _allowed 同源：原生中心使用实地深度；归属荒野使用 _natural。
func sweeper_route_depth(cell: Vector2i) -> int:
	if cell.x < 0 or cell.x >= _size.x or not Coordinates.contains_y(cell.y, _size.y):
		return SWEEPER_DEPTH_UNAVAILABLE
	var id := owner(cell)
	if id == 0:
		return SWEEPER_DEPTH_UNAVAILABLE
	var local := cell - _origins[id]
	if not Rect2i(0, 0, CENTER, CENTER).has_point(local):
		return _natural(cell, id, local) & 7
	if not _centers.has(id):
		return SWEEPER_DEPTH_COLD
	return int(_centers[id].depth[local.y * CENTER + local.x])


func world_depth(cell: Vector2i) -> int:
	if not Coordinates.contains_y(cell.y, _size.y):
		return -1
	var p := Coordinates.canonical(cell, _size)
	var page := _page(Vector2i(p.x >> 3, p.y >> 3))
	if page.is_empty():
		return -1
	return page.depth[(p.y % PAGE) * PAGE + p.x % PAGE]


func visible_pages(id: int, local_bounds: Rect2) -> Array:
	if not _visible(id, local_bounds) or local_bounds.size.x > 256 or local_bounds.size.y > 256:
		return []
	var origin := _origins[id]
	var first := origin + Vector2i(local_bounds.position.floor())
	var last := origin + Vector2i(local_bounds.end.ceil()) - Vector2i.ONE
	var result := []
	for y in range(maxi(0, first.y) >> 3, (mini(last.y, _size.y - 1) >> 3) + 1):
		for x in range(first.x >> 3, (last.x >> 3) + 1):
			var page := _page(Vector2i(posmod(x, _size.x >> 3), y))
			if page.is_empty():
				return []
			var view := page.duplicate(true)
			view.offset = Vector2i(x, y) * PAGE - origin
			result.append(view)
	return result


## 地图概览不为远方地名展开经济中心。只画海陆骨架、中心的大致位置和极地气候；
## 碰撞、放置与计费禁止读概览。
func overview() -> Dictionary:
	if _size == Vector2i.ZERO:
		return {}
	if not _overview.is_empty():
		return _overview.duplicate(true)
	var dims := Vector2i(64, 32)
	var stride := _size.x >> 6
	var lines: Array[String] = []
	var codes := PackedByteArray()
	var temperature := PackedByteArray()
	for y in dims.y:
		var line := ""
		for x in dims.x:
			var p := Vector2i(x, y) * stride + Vector2i.ONE * (stride >> 1)
			var id := owner(p)
			var local := p - _origins[id]
			var value := _natural(p, id, local)
			line += String.chr(value >> 3)
			codes.append(value & 7)
			temperature.append(roundi(255.0 * _temperature(p, _sample_grid(_elevation, p))))
		lines.append(line)
	_overview = {"size": dims, "rows": lines, "depth": codes, "temperature": temperature}
	return _overview.duplicate(true)


## 地图每次只补一张 8² 色块，步幅为 1/2/4/8/16/32 世界格。地图和场景共享同一
## _sample；概览单独命名、单独缓存，不得用它判定通行、到访、取物或建造。
func atlas_overview_page(first: Vector2i, stride: int) -> Dictionary:
	return _atlas_view(_atlas_block(first, stride, true, 0))


## 普通绘制只读已就绪的中心；冷区只能由 prepare_atlas_page 逐一准备。
func atlas_page(first: Vector2i, stride: int) -> Dictionary:
	return _atlas_view(_atlas_block(first, stride, false, 0))


## 地图调度器调用，不得在绘制回调调用。一次最多准备一个冷中心；已取到的样点
## 单独保留，即使跨过中心缓存上限也不反复重建同一条带。
func prepare_atlas_page(first: Vector2i, stride: int) -> bool:
	return not _atlas_block(first, stride, false, 1).is_empty()


static func _atlas_view(data: Dictionary) -> Dictionary:
	if data.is_empty():
		return {}
	return {"size": Vector2i(PAGE, PAGE), "rows": data.rows.duplicate(),
		"depth": data.depth.duplicate(), "temperature": data.temperature.duplicate(),
		"colors": data.colors.duplicate()}


func _atlas_block(first: Vector2i, stride: int, coarse: bool, budget: int) -> Dictionary:
	if _size.x == 0 or stride not in [1, 2, 4, 8, 16, 32] \
			or first.y >= _size.y or first.y <= -PAGE * stride:
		return {}
	first.x = posmod(first.x, _size.x)
	var key := Vector3i(first.x, first.y, -stride if coarse else stride)
	if _atlas.has(key):
		return _atlas[key]
	var values: PackedInt32Array = _atlas_pending.get(key, PackedInt32Array())
	if values.is_empty():
		values.resize(PAGE * PAGE)
		values.fill(-2)
	var missing := false
	var origin := first + Vector2i.ONE * (stride >> 1)
	for i in values.size():
		if values[i] != -2:
			continue
		var p := Coordinates.canonical(origin + Vector2i(i & 7, i >> 3) * stride, _size)
		var id := owner(p)
		if id == 0:
			values[i] = -1
			continue
		var local := p - _origins[id]
		if coarse:
			values[i] = _natural(p, id, local)
			continue
		if Rect2i(0, 0, CENTER, CENTER).has_point(local) and not _centers.has(id):
			if budget == 0:
				missing = true
				continue
			budget -= 1
		var value := _sample(p)
		if value < 0:
			_atlas_pending.erase(key)
			return {}
		values[i] = value
	if missing:
		if not _atlas_pending.has(key) and _atlas_pending.size() >= MAX_PENDING_ATLAS:
			_atlas_pending.erase(_atlas_pending.keys()[0])
		_atlas_pending[key] = values
		return {}
	_atlas_pending.erase(key)
	var result := _atlas_colors(origin, stride, values)
	if _atlas.size() >= MAX_ATLAS_PAGES:
		_atlas.erase(_atlas.keys()[0])
	_atlas[key] = result
	return result


func _atlas_colors(origin: Vector2i, stride: int, samples: PackedInt32Array) -> Dictionary:
	var lines: Array[String] = []
	var codes := PackedByteArray()
	var temperatures := PackedByteArray()
	var colors := PackedColorArray()
	for y in PAGE:
		var line := ""
		for x in PAGE:
			var value := samples[y * PAGE + x]
			if value < 0:
				line += " "
				codes.append(255)
				temperatures.append(0)
				colors.append(Color.TRANSPARENT)
				continue
			var p := Coordinates.canonical(origin + Vector2i(x, y) * stride, _size)
			var id := owner(p)
			var height := _sample_grid(_elevation, p)
			var humidity := _sample_grid(_humidity, p)
			var temperature := _temperature(p, height)
			var fleck := _noise(p.x, p.y, 967)
			var glyph := String.chr(value >> 3)
			var kind := Transition.material(value & 7, glyph, _biomes[id], p - _origins[id],
				Transition.band(height, humidity, fleck), height, humidity, temperature, fleck, id == 1)
			line += glyph
			codes.append(value & 7)
			temperatures.append(roundi(255.0 * temperature))
			colors.append(Transition.COLORS[kind])
		lines.append(line)
	return {"rows": lines, "depth": codes, "temperature": temperatures, "colors": colors}


## 布点只需野外与接岸的外圈，不展开经营中心，不读可见页或采集账。
## 与 _sample 共用 _natural；仅中心内部由 _bind_center 装配，这里明确拒绝。
func field_depth(cell: Vector2i) -> int:
	var id := owner(cell)
	if id == 0:
		return -1
	var p := Coordinates.canonical(cell, _size)
	var local := p - _origins[id]
	if Rect2i(1, 1, CENTER - 2, CENTER - 2).has_point(local):
		return -1
	return _natural(p, id, local) & 7


func field_rivers() -> Array:
	var result := []
	for stream in _rivers:
		result.append({"channel": stream.channel.duplicate(), "from_y": stream.from_y,
			"mouth_y": stream.mouth_y})
	return result


func _protected_site(id: int, local: Vector2i) -> bool:
	# 贴图避开真实占地和站口，不按中心矩形截断草丛。野外布点另由 field_site 排除全部中心。
	if id == 1 and local.x > -West.WIDTH and local.x <= West.DOCK.x + 1 \
			and absi(local.y - West.DOCK.y) <= 2:
		return true
	if Rect2i(0, 0, CENTER, CENTER).has_point(local):
		return not _native_masks.has(id) or (_native_masks[id][local.y] & (1 << local.x)) != 0
	if id != 1 or local.x <= -West.WIDTH or local.x >= 0 or local.y <= 0 or local.y >= CENTER - 1:
		return false
	return (_native_masks[0][local.y] & (1 << -local.x)) != 0


func field_site(cell: Vector2i) -> Dictionary:
	var id := owner(cell)
	if id == 0:
		return {}
	var p := Coordinates.canonical(cell, _size)
	var local := p - _origins[id]
	if Rect2i(0, 0, CENTER, CENTER).has_point(local):
		return {}
	var value := _natural(p, id, local)
	var code := value & 7
	var glyph := String.chr(value >> 3)
	var height := _sample_grid(_elevation, p)
	return {"cell": p, "owner": id, "glyph": glyph, "depth": code, "dry": code == LAND,
		"road": glyph in ["#", "u", "="], "protected": _protected_site(id, local),
		"biome": _biomes[id], "humidity": _sample_grid(_humidity, p),
		"height": height, "temperature": _temperature(p, height)}


## 每个统计带只尝试少量靠近旧城的干岸点，最多两件。生成不访问模拟或完整中心，
## 也不调整任何旧中心配方、物种或污染基线；清理差异由 WorldState.field_taken 独占。
func _prepare_field() -> void:
	if _field_ready or _size == Vector2i.ZERO:
		return
	for id in range(1, 21):
		var chosen: Array[Vector2i] = []
		var first := int(_noise(id, 2, 503) * 4.0)
		for attempt in 32:
			var side := (first + attempt) % 4
			var tangent := 6 + int(_noise(id, attempt, 71) * 51.0)
			var away := 3 + int(_noise(id, attempt, 101) * 6.0)
			var norm: Vector2i = [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP][side]
			var rim := Vector2i(CENTER - 1 if norm.x > 0 else 0, tangent) if norm.x != 0 \
				else Vector2i(tangent, CENTER - 1 if norm.y > 0 else 0)
			if id == 1 and norm.x < 0:
				continue
			# 大图优先尝试一个经线候选，仍须逐格验干地；成功时两侧视野只有一笔账。
			if id == 2 and attempt == 0 and _size == CANDIDATE:
				rim = Vector2i(0, CENTER - 1)
				norm = Vector2i.DOWN
			var local := rim + norm * away
			var p := absolute(id, local)
			if owner(p) != id or p.y < 3 or p.y >= _size.y - 3:
				continue
			if not chosen.is_empty() and local.distance_squared_to(chosen[0]) < 64:
				continue
			# 到中心外缘的每个格必须都是干地；不把外海、峭壁或经营中心计为野外件。
			var dry := true
			for step in range(away + 1):
				var check := rim + norm * step
				var cell := absolute(id, check)
				if owner(cell) != id or (_natural(cell, id, check) & 7) != LAND:
					dry = false
					break
			if not dry:
				continue
			var key := entity_id(p, "field")
			var page := Vector2i(p.x >> 3, p.y >> 3)
			var selection := int(_noise(p.x, p.y, 211) * FIELD_ITEMS.size()) % FIELD_ITEMS.size()
			_field[key] = {"id": key, "item_id": FIELD_ITEMS[selection], "owner": id, "cell": p,
				"position": Vector2(local) + Vector2.ONE * 0.5, "remaining": 1}
			if not _field_pages.has(page):
				_field_pages[page] = []
			_field_pages[page].append(key)
			chosen.append(local)
			if chosen.size() >= FIELD_LIMIT:
				break
	_field_ready = true


## 仅 v4：惰性枚举本地名的普通野外件。空引用表示不支持，绝非区域已清。
func field_cursor(id: int) -> FieldCatalog.DistrictCursor:
	if _version != CONTINUITY or _sites == null or not _districts.has(id):
		return null
	return FieldCatalog.DistrictCursor.new(self, id)


func field_limit() -> int:
	return FieldCatalog.MAX_ITEMS if _version == CONTINUITY else MAX_FIELD_ITEMS


func field_count() -> int:
	if _version == CONTINUITY:
		return _sites.count()
	_prepare_field()
	return _field.size()


## 正式恢复前的快速否决：再发现一件未清原生物即可停止取页。
func field_exceeds(claimed: int) -> bool:
	return _sites.exceeds(claimed) if _version == CONTINUITY else field_count() > claimed


## 只供全星生态分母查询；常规查页和存档核对各走小范围索引。
func field_owners() -> Dictionary:
	return _sites.owners() if _version == CONTINUITY else {}


func field_owner(item_id: String) -> int:
	if _version == CONTINUITY:
		return _sites.owner_of(item_id)
	_prepare_field()
	return int(_field.get(item_id, {}).get("owner", 0))


func field_catalog() -> Array:
	if _version == CONTINUITY:
		return _sites.all_items()
	_prepare_field()
	return _field.values().duplicate(true)


func field_item(item_id: String) -> Dictionary:
	if _version == CONTINUITY:
		return _sites.lookup(item_id)
	_prepare_field()
	return _field.get(item_id, {}).duplicate(true)


## position 是当前观察者的局部副本，owner、cell、id 永远是原生地点的规范身份。
## 不看清理账，不产生任何采集事件。调用方在返回视图或吸附前过滤已领取 ID。
func field_items(id: int, local_bounds: Rect2) -> Array:
	return _project_field(id, local_bounds, false)


func field_landmarks(id: int, local_bounds: Rect2) -> Array:
	return _project_field(id, local_bounds, true) if _version == CONTINUITY else []


func discovered_landmarks(taken: Dictionary) -> Array:
	return _sites.discovered_landmarks(taken) if _version == CONTINUITY else []


func _project_field(id: int, local_bounds: Rect2, landmarks: bool) -> Array:
	if not _visible(id, local_bounds):
		return []
	if _version == VERSION:
		_prepare_field()
	var result := []
	var origin := _origins[id]
	var first := origin + Vector2i(local_bounds.position.floor())
	var last := origin + Vector2i(local_bounds.end.ceil()) - Vector2i.ONE
	for y in range(maxi(0, first.y) >> 3, (mini(last.y, _size.y - 1) >> 3) + 1):
		for x in range(first.x >> 3, (last.x >> 3) + 1):
			var page := Vector2i(posmod(x, _size.x >> 3), y)
			var rows: Array
			if _version == CONTINUITY:
				rows = _sites.page(page, landmarks)
			elif _field_pages.has(page):
				rows = _field_pages[page]
			else:
				continue
			var shift := Vector2i((x - page.x) * PAGE, 0) - origin
			for entry in rows:
				var item: Dictionary = entry if _version == CONTINUITY else _field[entry]
				var position := Vector2(item.cell + shift) + Vector2.ONE * 0.5
				if local_bounds.has_point(position):
					# v4 页面条目是本次临时投影，旧清单保留原生位置。
					var copy := item if _version == CONTINUITY else item.duplicate()
					copy.position = position
					result.append(copy)
	return result


## 只为到达过的 32² 格建立临时搜索表。正数为待扩展 g+入边，负数为已关闭，
## 0 为未知，1 为已知障碍；在地表页淘汰时也不丢父节点。结束即释放。
class RouteStrip extends RefCounted:
	var cost := PackedInt32Array()

	func _init() -> void:
		cost.resize(1024)


## 最小堆按 (f, h, 规范格序号) 排序。等价路径与字典遍历顺序、查询先后无关。
class Frontier extends RefCounted:
	var heap := PackedInt64Array()
	var count := 0

	func push(priority: int) -> void:
		var i := count
		if count == heap.size():
			heap.resize(maxi(32, count * 2))
		count += 1
		while i > 0:
			var parent := (i - 1) >> 1
			if heap[parent] <= priority:
				break
			heap[i] = heap[parent]
			i = parent
		heap[i] = priority

	func pop() -> int:
		var first := heap[0]
		count -= 1
		var tail := heap[count]
		if count == 0:
			return first
		var i := 0
		while i * 2 + 1 < count:
			var child := i * 2 + 1
			if child + 1 < count and heap[child + 1] < heap[child]:
				child += 1
			if heap[child] >= tail:
				break
			heap[i] = heap[child]
			i = child
		heap[i] = tail
		return first


func _distance(a: Vector2i, b: Vector2i) -> int:
	return absi(Coordinates.delta_x(a.x, b.x, _size.x)) + absi(a.y - b.y)


## 本次搜索只暂借途经中心的深度数组，中心换出不导致再次展开 64² 或丢失搜索节点。
func _allowed(cell: Vector2i, afloat: bool, land_only: bool, borrowed: Dictionary) -> bool:
	var id := owner(cell)
	if id == 0:
		return false
	var local := cell - _origins[id]
	var code: int
	if Rect2i(0, 0, CENTER, CENTER).has_point(local):
		if not borrowed.has(id):
			var center := _center(id)
			if center.is_empty():
				# 静态输入不可用不算已证明断路，不能把暂时失败写进路径缓存。
				borrowed[0] = true
				return false
			borrowed[id] = center.depth
		code = borrowed[id][local.y * CENTER + local.x]
	else:
		code = _natural(cell, id, local) & 7
	return code == LAND if land_only else West.can_cross(code, afloat)


static func _rank(index: int, distance: int, remaining: int) -> int:
	return ((distance + remaining) << (INDEX_BITS + H_BITS)) | (remaining << INDEX_BITS) | index


func _strip(cell: Vector2i) -> int:
	return (cell.y >> SHIFT) * _stride + (cell.x >> SHIFT)


static func _slot(cell: Vector2i) -> int:
	return ((cell.y & GRID_MASK) << SHIFT) | (cell.x & GRID_MASK)


func _trace(start: Vector2i, at: Vector2i, strips: Dictionary) -> Array[Vector2i]:
	var route: Array[Vector2i] = []
	while at != start:
		var strip: RouteStrip = strips[_strip(at)]
		var direction := absi(strip.cost[_slot(at)]) & 7
		route.append(at)
		at = Coordinates.canonical(at - STEPS[direction], _size)
	route.reverse()
	return route


## 仅在堆完全用尽时记录已证实的封闭连通分量。同一分量内的起终点仍需寻路；
## 一内一外才可早退。位图最多两份，每份上限为总格数/8 字节，不缓存模拟对象。
func _separate(mode: int, a: Vector2i, b: Vector2i) -> bool:
	for island in _islands:
		if island.mode != mode:
			continue
		var bits: PackedByteArray = island.bits
		var here := _strip(a) * 1024 + _slot(a)
		var there := _strip(b) * 1024 + _slot(b)
		var on_a := (bits[here >> 3] & (1 << (here & 7))) != 0
		var on_b := (bits[there >> 3] & (1 << (there & 7))) != 0
		if on_a != on_b:
			return true
	return false


func _remember_island(mode: int, strips: Dictionary) -> void:
	var bits := PackedByteArray()
	bits.resize((_size.x * _size.y) >> 3)
	for index: int in strips:
		var strip: RouteStrip = strips[index]
		for i in strip.cost.size():
			if strip.cost[i] < 0:
				bits[(index << 7) + (i >> 3)] |= 1 << (i & 7)
	if _islands.size() >= ISLAND_LIMIT:
		_islands.pop_front()
	_islands.append({"mode": mode, "bits": bits})


## 世界格四邻域 A*。障碍由同一地表给出；仅玩家可根据装备涉水或浮航。
## 运输、选址和离线恢复设置 land_only，不把玩家装备或浅滩权限给设备。
## 结果不含起点、含终点；同格、缺页、越极或不通均为空。禁止用空表直接报零费用。
func path(origin: Vector2i, goal: Vector2i, afloat := false, land_only := false) -> Array[Vector2i]:
	if not Coordinates.contains_y(origin.y, _size.y) or not Coordinates.contains_y(goal.y, _size.y):
		return []
	origin = Coordinates.canonical(origin, _size)
	goal = Coordinates.canonical(goal, _size)
	var mode := 2 if land_only else int(afloat)
	if origin == goal or _separate(mode, origin, goal):
		return []
	var start := origin.y * _size.x + origin.x
	var key := Vector3i(start, goal.y * _size.x + goal.x, mode)
	if _routes.has(key):
		var saved: Array[Vector2i] = _routes[key]
		return saved.duplicate()
	var borrowed := {}
	if not _allowed(origin, afloat, land_only, borrowed) or not _allowed(goal, afloat, land_only, borrowed):
		return []
	var initial := RouteStrip.new()
	initial.cost[_slot(origin)] = 8
	var strips := {}
	strips[_strip(origin)] = initial
	var frontier := Frontier.new()
	frontier.push(_rank(start, 0, _distance(origin, goal)))
	while frontier.count > 0:
		var rank := frontier.pop()
		var index := rank & INDEX_MASK
		var p := Vector2i(index % _size.x, floori(float(index) / _size.x))
		var strip: RouteStrip = strips[_strip(p)]
		var slot := _slot(p)
		var record := strip.cost[slot]
		if record < 0:
			continue
		if p == goal:
			var route := _trace(origin, goal, strips)
			if not borrowed.has(0) and route.size() <= CACHED_LENGTH:
				if _routes.size() >= ROUTE_LIMIT:
					_routes.erase(_routes.keys()[0])
				_routes[key] = route.duplicate()
			return route
		strip.cost[slot] = -record
		var next_distance := record >> 3
		for direction in STEPS.size():
			var next: Vector2i = p + STEPS[direction]
			if not Coordinates.contains_y(next.y, _size.y):
				continue
			next.x = posmod(next.x, _size.x)
			var target := next.y * _size.x + next.x
			var page := _strip(next)
			if not strips.has(page):
				strips[page] = RouteStrip.new()
			var bucket: RouteStrip = strips[page]
			var offset := _slot(next)
			var previous := bucket.cost[offset]
			if previous < 0 or previous == 1 or (previous > 1 and (previous >> 3) <= next_distance + 1):
				continue
			if previous == 0 and not _allowed(next, afloat, land_only, borrowed):
				bucket.cost[offset] = 1
				continue
			bucket.cost[offset] = ((next_distance + 1) << 3) | direction
			frontier.push(_rank(target, next_distance, _distance(next, goal)))
	if not borrowed.has(0):
		_remember_island(mode, strips)
	return []


## 沿实际路线统计切换次数，保留绕障导致的离开和再进入，不以编号差或直线代替。
func hops(start_id: int, cells: Array) -> Array:
	if not _origins.has(start_id):
		return []
	var result := []
	var previous := INVALID
	for cell in cells:
		if not cell is Vector2i or cell.x < 0 or cell.x >= _size.x:
			return []
		var id := owner(cell)
		if id == 0 or (previous != INVALID and _distance(previous, cell) != 1):
			return []
		if id != start_id:
			result.append(id)
			start_id = id
		previous = cell
	return result


## 默认起点仅适用于原生设施。迁址后的实际端点由经营层传给 path 和 hops。
func center_hops(start: int, goal: int, afloat: bool) -> Array:
	if start == goal or not _origins.has(start) or not _origins.has(goal):
		return []
	var source := _center(start)
	var target := _center(goal)
	if source.is_empty() or target.is_empty():
		return []
	return hops(start, path(source.gate, target.gate, afloat, not afloat))
