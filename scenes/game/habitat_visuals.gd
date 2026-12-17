extends RefCounted

## 只做展示：固定位置属于当前视图，生物数量只读本帧的 collection。
const Water := preload("res://systems/world/waterways.gd")
const Rules := preload("res://data/biome_habitat_rules.gd")
const Meadow := preload("res://systems/eco/meadow_habitat.gd")
const GRASS := preload("res://assets/flora/fiber_grass_growth.png")
const FLOWER := preload("res://assets/flora/starflower_growth.png")
const BUTTERFLY := preload("res://assets/wildlife/meadow_butterfly.png")
const BLOOM := Rect2(48, 0, 24, 24)
const FLAP := [0, 1, 2, 1]
const TILE := 16
const PLANTS := {
	"fiber_grass": GRASS, "starflower": FLOWER,
	"dune_grass": preload("res://assets/flora/dune_grass_growth.png"),
	"oilpod_shrub": preload("res://assets/flora/oilpod_shrub_growth.png"),
	"copper_pine": preload("res://assets/flora/copper_pine_growth.png"),
	"silver_birch": preload("res://assets/flora/silver_birch_growth.png"),
	"river_reed": preload("res://assets/flora/river_reed_growth.png"),
	"floating_leaf": preload("res://assets/flora/floating_leaf_growth.png"),
	"coastal_kelp": preload("res://assets/flora/coastal_kelp_growth.png"),
}
const ANIMALS := {
	"meadow_butterfly": BUTTERFLY,
	"dune_lizard": preload("res://assets/wildlife/dune_lizard.png"),
	"forest_squirrel": preload("res://assets/wildlife/forest_squirrel.png"),
	"river_frog": preload("res://assets/wildlife/river_frog.png"),
	"shore_crab": preload("res://assets/wildlife/shore_crab.png"),
	"reef_fish": preload("res://assets/wildlife/reef_fish.png"),
}

var active := false
var profile := ""
var sites := {}
var _boxes := {}
var grass: Array[Vector2i] = []
var flowers: Array[Vector2i] = []


## 面板和地图共用一套白名单：植物只读成熟帧，动物只取一只。
static func sprite_path(species: String) -> String:
	var texture: Texture2D = PLANTS.get(species, ANIMALS.get(species))
	return texture.resource_path if texture != null else ""


static func sprite_region(species: String) -> Rect2:
	if PLANTS.has(species):
		return BLOOM
	if not ANIMALS.has(species):
		return Rect2()
	var size := 16 if species == "meadow_butterfly" else 24
	return Rect2(0, 0, size, size)


func _reset() -> void:
	active = false
	profile = ""
	grass.clear()
	flowers.clear()
	sites.clear()
	_boxes.clear()


## 每次切区只接收一次静态定位副本，不保存世界引用、不在每帧重扫地图或缓存种群。
func bind_profile(data: Dictionary, water: Water, wet: bool) -> void:
	_reset()
	profile = data.get("profile", "")
	if profile.is_empty() or (profile == "west_water") != wet:
		return
	var anchors: Dictionary = data.get("anchors", {})
	for id: String in data.get("species", []):
		if not PLANTS.has(id) and not ANIMALS.has(id):
			continue
		var points: Array[Vector2i] = []
		var rects: Array[Rect2] = []
		var limit: int = Rules.TYPES[id].limit
		for cell: Vector2i in anchors.get(id, []):
			if points.size() == limit:
				break
			if (cell.x < 0) != wet:
				continue
			var depth := water.terrain(cell)
			if wet and depth != (Water.DEEP if id == "reef_fish" else Water.SURFACE):
				continue
			# 水生和沿岸图块完整收在所在方格；开阔旱地可舒展树冠，不跨越水岸。
			var box := Rect2(Vector2(cell * TILE), Vector2(TILE, TILE))
			if depth == Water.LAND and id != "meadow_butterfly" and _inland(water, cell):
				box = box.grow(4)
			points.append(cell)
			rects.append(box)
		if not points.is_empty():
			sites[id] = points
			_boxes[id] = rects
	active = not sites.is_empty()


static func _inland(water: Water, cell: Vector2i) -> bool:
	for y in range(cell.y - 1, cell.y + 2):
		for x in range(cell.x - 1, cell.x + 2):
			if water.terrain(Vector2i(x, y)) != Water.LAND:
				return false
	return true


func count_for(id: String, populations: Dictionary) -> int:
	var quantity = populations.get(id)
	if not active or not sites.has(id) or not quantity is int:
		return 0
	return clampi(quantity, 0, sites[id].size())


func draw_sites(canvas: Node2D, populations: Dictionary, visible: Rect2) -> void:
	if not active or populations.is_empty():
		return
	for id: String in sites:
		var texture: Texture2D = PLANTS.get(id, ANIMALS.get(id))
		var frame := sprite_region(id)
		for index in count_for(id, populations):
			var box: Rect2 = _boxes[id][index]
			if visible.intersects(box):
				canvas.draw_texture_rect_region(texture, box, frame)


## 两岸草地保留原来避让布景、围绕宿主开花的落点，不因新域解锁而改变。
func setup(cfg: Dictionary, rows: Array, blocked: Dictionary, scenery: Array) -> void:
	_reset()
	active = cfg.get("map_id") in ["level_1", "level_2"]
	if not active:
		return
	profile = "meadow"
	var covered := {}
	for prop in scenery:
		var size: Vector2 = prop.tex.get_size() / TILE
		var corner: Vector2 = prop.pos - Vector2(size.x * 0.5, size.y)
		for y in range(floori(corner.y), ceili(prop.pos.y)):
			for x in range(floori(corner.x), ceili(corner.x + size.x)):
				covered[Vector2i(x, y)] = true
	for item in cfg.wastes:
		covered[Vector2i(item.pos)] = true
	var candidates: Array[Vector2i] = []
	var center := Vector2.ZERO
	for y in range(2, rows.size() - 2):
		var row: String = cfg.terrain_rows[y]
		var x := row.find("g", 2)
		while x >= 0 and x < row.length() - 2:
			var cell := Vector2i(x, y)
			if rows[y][x] == "g" and not blocked.has(cell) and not covered.has(cell):
				candidates.append(cell)
				center += Vector2(cell)
			x = row.find("g", x + 1)
	if candidates.is_empty():
		return
	center /= candidates.size()
	# 优先隔格，沿横轴舒展成小片草丛。距离相同按坐标排序，萌发或收获不挪动其余植株。
	var weight := Vector2(1, 1.45)
	candidates.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := ((Vector2(a) - center) * weight).length_squared()
		var db := ((Vector2(b) - center) * weight).length_squared()
		return a < b if da == db else da < db)
	for parity in 2:
		for cell in candidates:
			if (cell.x + cell.y) % 2 != parity:
				continue
			if grass.size() * Meadow.TYPES.starflower.limit <= flowers.size() * Meadow.TYPES.fiber_grass.limit:
				grass.append(cell)
			else:
				flowers.append(cell)
			if grass.size() + flowers.size() == Meadow.TYPES.fiber_grass.limit + Meadow.TYPES.starflower.limit:
				return


func counts(populations: Dictionary) -> Vector3i:
	if not active or populations.is_empty():
		return Vector3i.ZERO
	var plants := clampi(populations.get("fiber_grass", 0), 0, grass.size())
	var blooming := clampi(populations.get("starflower", 0), 0, flowers.size())
	var butterflies := 0
	if blooming >= Meadow.HOST_FLOWERS:
		butterflies = clampi(populations.get("meadow_butterfly", 0), 0, Meadow.TYPES.meadow_butterfly.limit)
	return Vector3i(plants, blooming, butterflies)


func draw_on(canvas: Node2D, populations: Dictionary, visible: Rect2, clock: float) -> void:
	var n := counts(populations)
	if n == Vector3i.ZERO:
		return
	for i in n.x + n.y:
		var cell := grass[i] if i < n.x else flowers[i - n.x]
		var shift := Vector2((3 * cell.x + cell.y) % 5 - 2, (cell.x + 2 * cell.y) % 3 - 1)
		var box := Rect2(Vector2(cell * TILE) + shift - Vector2(4, 7), BLOOM.size)
		if visible.intersects(box):
			canvas.draw_texture_rect_region(GRASS if i < n.x else FLOWER, box, BLOOM)
	for i in n.z:
		# 蝶绕宿主盘旋，帧相位错开；图集的三帧只代表一个个体。
		var host := flowers[i % n.y]
		var phase := clock * 2.0 + i * 2.4
		var side := 7 if i >= n.y else (-7 if i + n.y < n.z else 0)
		var offset := Vector2(side, -17) + Vector2(cos(phase) * 2, sin(phase) * 2).round()
		var box := Rect2(Vector2(host * TILE) + offset, Vector2(16, 16))
		if visible.intersects(box):
			var frame: int = FLAP[(int(clock * 8) + i) % FLAP.size()]
			canvas.draw_texture_rect_region(BUTTERFLY, box, Rect2(frame * 16, 0, 16, 16))
