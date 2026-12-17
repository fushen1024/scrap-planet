extends RefCounted

## 西水的唯一生成规则。目录只需原生件位置的水深；活动地图仍有独立的整张可变数组。
## 以 -x 索引，0…47 对应六列技术页。最西侧 -48 是恒定岩壁，不另开一列页面。
const WIDTH := 48
const DOCK := Vector2i(2, 26)
const HEIGHT := 64
const LAND := 0
const SURFACE := 1
const DEEP := 2
const ROCK := 3
const REEF := 4
const SHOAL := 5
const SHIFT := 3
const SIZE := 1 << SHIFT
const MASK := SIZE - 1

var lake_x: int
var finds := {}
var _bend: float
var _reefs := PackedInt32Array()
var _trenches := {-37: Vector2i(26, 26), -43: Vector2i(26, 26)}
var _pages: Dictionary[Vector2i, PackedByteArray] = {}


## 玩家地表规则，浮航只决定水面通行，不决定作业层或设备权限。
static func can_cross(code: int, afloat: bool) -> bool:
	return code == LAND or code == SHOAL or (afloat and (code == SURFACE or code == DEEP))


func _init(world_seed: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed
	lake_x = rng.randi_range(-14, -10)
	_bend = rng.randf_range(-1.5, 1.5)

	# 旧版只有外海且不在主航道的格子抽礁。严格保留 y、x 递增的抽取顺序，
	# 不按页抽，也不靠估计次数跳过随机流。每行候选 x 为 -47…-24 的子集。
	_reefs.resize(HEIGHT)
	for y in range(1, HEIGHT - 1):
		if absi(y - 26) < 4:
			continue
		var bits := 0
		for x in range(1 - WIDTH, _sea_edge(y) + 1):
			if rng.randi_range(0, 34) == 0:
				bits |= 1 << (x + WIDTH - 1)
		_reefs[y] = bits

	for x in [-3, -6, -9, -16, -21, -25, -30]:
		_add(Vector2i(x, 26), "wet_drum")
	for y in [21, 17, 13, 9]:
		_add(Vector2i(lake_x, y), "wet_net")
	for x in [-35, -38, -41, -45]:
		_add(Vector2i(x, 26), "wet_wreck")
	for side in [-1, 1]:
		for y in [10, 15]:
			_add(Vector2i(lake_x + side * rng.randi_range(4, 5), y), "wet_net")
		for x in [-37, -43]:
			var target_y: int = 26 + side * rng.randi_range(6, 11)
			var span: Vector2i = _trenches[x]
			_trenches[x] = Vector2i(mini(span.x, target_y), maxi(span.y, target_y))
			_add(Vector2i(x, target_y), "wet_wreck")


func _add(cell: Vector2i, item: String) -> void:
	var id := "water_%d_%d" % [cell.x, cell.y]
	finds[id] = {"id": id, "item_id": item, "position": Vector2(cell) + Vector2.ONE * 0.5}


static func _sea_edge(y: int) -> int:
	return -26 + roundi(sin(y * 0.46) * 2.0)


func _classify(x: int, y: int) -> int:
	if y == 0 or y == HEIGHT - 1 or (x == 0 and (y < 3 or y >= HEIGHT - 3)):
		return ROCK
	if x <= _sea_edge(y):
		# 侧湾深沟在抽礁后覆盖，确保原有两列沉船航道不断开。
		if _trenches.has(x):
			var span: Vector2i = _trenches[x]
			if y >= span.x and y <= span.y:
				return DEEP
		if _reefs[y] & (1 << (x + WIDTH - 1)):
			return REEF
		return SURFACE if x > -33 + roundi(sin(y * 0.55)) else DEEP
	var mid := 26.0 + _bend * sin(x * 0.32)
	var width := 3.4 + maxf(0, -x - 16) * 0.6
	# 只改原先默认为岩壁的内岸，不挪动旧水格、清扫航道或任何原生件。
	var river := absf(y - mid) - width
	var branch := absi(x - lake_x) <= 2 and y >= 12 and y < 27
	var lake := Vector2((x - lake_x) / 8.0, (y - 12) / 6.7).length()
	if river <= 0.0 or branch or lake < 1.0:
		return SURFACE
	# 约一格宽的潮湿缓坡；极浅水不能作为清扫艇捷径。
	if river <= 1.0 or lake < 1.14 or (absi(x - lake_x) == 3 and y >= 12 and y < 27) \
			or x == _sea_edge(y) + 1:
		return SHOAL
	return LAND


## v4 的站东缓岸。原航道 (x<=0) 的原生件、泊位、深沟和抽礁序列均不参与改写。
## 上湾朝干渠伸展，下湾切入沙坡；站前留三行连续干岸。水深仅为可涉的 SHOAL。
func station_shoal(cell: Vector2i) -> bool:
	var dy := cell.y - DOCK.y
	if cell.x < 1 or cell.x > 5 or absi(dy) < 2 or absi(dy) > 6:
		return false
	var reach := (5.15 if dy < 0 else 3.55) + _bend * 0.34
	var lane := 3.65 + sin(cell.x * 0.54 + _bend) * 0.55
	var delta := Vector2((cell.x - 0.5) / reach, (absi(dy) - lane) / 2.35)
	return delta.length_squared() <= 1.0


func depth(cell: Vector2i) -> int:
	if cell.x <= -WIDTH or cell.x > 0 or cell.y <= 0 or cell.y >= HEIGHT - 1:
		return ROCK
	var u := -cell.x
	var key := Vector2i(u >> SHIFT, cell.y >> SHIFT)
	if not _pages.has(key):
		var bytes := PackedByteArray()
		bytes.resize(SIZE * SIZE)
		for dy in SIZE:
			for dx in SIZE:
				bytes[dy * SIZE + dx] = _classify(-(key.x * SIZE + dx), key.y * SIZE + dy)
		_pages[key] = bytes
	return _pages[key][(cell.y & MASK) * SIZE + (u & MASK)]


func page_count() -> int:
	return _pages.size()


## 原活动数组供海图、碰撞与航路共享；直接写入，不为全图额外保留 48 个页面。
func write_full(tiles: PackedByteArray) -> void:
	tiles.resize((WIDTH + 1) * HEIGHT)
	tiles.fill(ROCK)
	for y in range(1, HEIGHT - 1):
		for x in range(1 - WIDTH, 1):
			tiles[y * (WIDTH + 1) - x] = _classify(x, y)
