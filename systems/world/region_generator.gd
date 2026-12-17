class_name RegionGenerator
extends RefCounted

## 按 G01 / TDD 的要求生成一块区域：
##   - 同 seed 必得同地图（确定性）
##   - 噪声生成后用连通性与资源预算校验，失败则换盐重试
##   - 保底模板兜底，保证任何种子都能开局
## 输出结构与 level_N.json 一致，可以直接喂给 Simulation.setup()。

const TILE_SAND := "."
const TILE_GRAVEL := ","
const TILE_RUTS := "u"
const TILE_ASPHALT := "#"
const TILE_GRASS := "g"
const TILE_WATER := "w"
const TILE_CHANNEL := "~"

const MAX_ATTEMPTS := 12
const WATER_SCALE := 0.07
const GATE_OFFSET_X := 3
const BLOCKED_FACILITY := "处理场落在阻挡格"
const BLOCKED_ENTRY := "出生点或闸口不可达"

## 每种地形主题的比例与配色倾向，让不同区域一眼能区分开
const BIOMES := {
	"desert": {"water_ratio": 0.05, "asphalt_ratio": 0.10, "grass_ratio": 0.03, "gravel_bias": 0.30},
	"industrial": {"water_ratio": 0.08, "asphalt_ratio": 0.34, "grass_ratio": 0.05, "gravel_bias": 0.18},
	"wetland": {"water_ratio": 0.22, "asphalt_ratio": 0.10, "grass_ratio": 0.26, "gravel_bias": 0.14},
	"forest": {"water_ratio": 0.10, "asphalt_ratio": 0.06, "grass_ratio": 0.36, "gravel_bias": 0.12},
	"factory": {"water_ratio": 0.04, "asphalt_ratio": 0.46, "grass_ratio": 0.02, "gravel_bias": 0.20},
	"coast": {"water_ratio": 0.18, "asphalt_ratio": 0.12, "grass_ratio": 0.16, "gravel_bias": 0.22},
}


## 冷预览复用 _value_noise 的散列和第一维插值。两轴都是 64 个位置、同一尺度；
## 零阶格点最多 7×7，横向结果至多 7×64。与原算法相同的 lerpf 次序和 Float64。
class NoiseLattice extends RefCounted:
	const SIZE := 64
	var _start := PackedInt32Array()
	var _blend := PackedFloat64Array()
	var _across := PackedFloat64Array()

	func _init(seed_value: int, scale: float) -> void:
		for i in SIZE:
			var coord := float(i) * scale
			var left := floori(coord)
			var weight := coord - float(left)
			_start.append(left)
			_blend.append(weight * weight * (3.0 - 2.0 * weight))
		var points := _start[SIZE - 1] + 2
		for y in points:
			var knots := PackedFloat64Array()
			for x in points:
				knots.append(RegionGenerator._hash01(x, y, seed_value))
			for x in SIZE:
				var at := _start[x]
				_across.append(lerpf(knots[at], knots[at + 1], _blend[x]))

	func value(x: int, y: int) -> float:
		var at := _start[y] * SIZE + x
		return lerpf(_across[at], _across[at + SIZE], _blend[y])


## 保留选中的盐、全局布局、每格两位的约束及四个双精度分位点。
## 不缓存页、排序样本或地表行；窗口之外的旱地尚未确定字形。
class RegionPlan extends RefCounted:
	const PAGE_SIZE := 8
	const WATER := 1
	const PAVED := 2
	var _cfg: Dictionary
	# 只在配对配置时绑定来源；不进地形、元数据或存档。
	var _level_key := Vector3i(-1, -1, -1)
	var _mask := PackedByteArray()
	var _width: int
	var _height: int
	var _seed: int
	var _flat := false
	var _q_asp: float
	var _q_grass: float
	var _q_gravel: float
	var _q_ruts: float
	var _lattice: NoiseLattice

	func metadata() -> Dictionary:
		var result := _cfg.duplicate(true)
		result.erase("terrain_rows")
		return result

	## 面向独立投影的副本；不能让视图持有正式提升时要读的可变对象。
	func copy() -> RegionPlan:
		var other := sampler_copy()
		other._cfg = _cfg.duplicate(true)
		other._level_key = _level_key
		if _lattice != null:
			other._lattice = NoiseLattice.new(_seed + 37, 0.09)
		return other

	## 仅供真实远区单格和窗口取样。不是可提升的配置，不带资源、来源或预览格点。
	func sampler_copy() -> RegionPlan:
		var other := RegionPlan.new()
		other._mask = _mask.duplicate()
		other._width = _width
		other._height = _height
		other._seed = _seed
		other._flat = _flat
		other._q_asp = _q_asp
		other._q_grass = _q_grass
		other._q_gravel = _q_gravel
		other._q_ruts = _q_ruts
		return other

	func is_water(x: int, y: int) -> bool:
		if x < 0 or y < 0 or x >= _width or y >= _height:
			return false
		var at := y * _width + x
		return ((_mask[at >> 2] >> ((at & 3) * 2)) & 3) == WATER

	## 杂物散布只问此格原地表是否为 #，不应因此铺开所有远处的地表页。
	func is_asphalt(x: int, y: int) -> bool:
		if x < 0 or y < 0 or x >= _width or y >= _height:
			return false
		var at := y * _width + x
		var mask := _mask[at >> 2] >> ((at & 3) * 2)
		if mask & PAVED:
			return true
		if mask & WATER or _flat:
			return false
		var n := _lattice.value(x, y) if _lattice != null else RegionGenerator._value_noise(x, y, _seed + 37, 0.09)
		return n <= _q_asp

	func matches_layout(cfg: Dictionary) -> bool:
		if _level_key.z < 0 or _cfg.get("generator_fallback", false) or not _cfg.has("generator_attempt"):
			return false
		return cfg.get("world_seed") == _level_key.x \
			and cfg.get("generator_version") == _level_key.y and cfg.get("level_index") == _level_key.z \
			and cfg.get("level_id") == _level_key.z + 1 and cfg.get("generator_attempt") == _cfg.generator_attempt \
			and cfg.seed == _seed and cfg.map_id == _cfg.map_id and cfg.map_width == _width \
			and cfg.map_height == _height and cfg.blocked_cells == _cfg.blocked_cells

	## 生态只区分水、硬化地、草地与干地。沙、砾、车辙归为一类，不改正式地表字形。
	func substrate(x: int, y: int) -> String:
		if x < 0 or y < 0 or x >= _width or y >= _height:
			return ""
		var at := y * _width + x
		var mask := _mask[at >> 2] >> ((at & 3) * 2)
		if mask & PAVED:
			return "#"
		if mask & WATER:
			return "w"
		if _flat:
			return "."
		var n := _lattice.value(x, y) if _lattice != null else RegionGenerator._value_noise(x, y, _seed + 37, 0.09)
		if n <= _q_asp:
			return "#"
		return "g" if n <= _q_grass else "."

	func page(key: Vector2i) -> Array:
		# 先校验页坐标，再换算到格，避免 Vector2i 乘法溢出后指向别的页。
		if key.x < 0 or key.y < 0 or key.x * PAGE_SIZE >= _width or key.y * PAGE_SIZE >= _height:
			return []
		var x := key.x * PAGE_SIZE
		var y := key.y * PAGE_SIZE
		return _window(x, y, mini(x + PAGE_SIZE, _width), mini(y + PAGE_SIZE, _height))

	func materialize() -> Dictionary:
		var result := _cfg.duplicate(true)
		result.terrain_rows = _window(0, 0, _width, _height)
		return result

	func _setup(width: int, height: int, seed_value: int) -> void:
		_width = width
		_height = height
		_seed = seed_value
		_mask.resize((maxi(width, 0) * maxi(height, 0) + 3) >> 2)

	func _mark(x: int, y: int, kind: int) -> void:
		var at := y * _width + x
		_mask[at >> 2] |= kind << ((at & 3) * 2)

	func _window(x0: int, y0: int, x1: int, y1: int) -> Array:
		var rows := []
		for y in range(y0, y1):
			var line := ""
			for x in range(x0, x1):
				var at := y * _width + x
				var mask := _mask[at >> 2] >> ((at & 3) * 2)
				# 巨石可以盖住水面；铺装只能盖在未阻挡的地面上。
				if mask & PAVED:
					line += TILE_ASPHALT
				elif mask & WATER:
					line += TILE_WATER
				elif _flat:
					line += TILE_SAND
				else:
					var n := _lattice.value(x, y) if _lattice != null else RegionGenerator._value_noise(x, y, _seed + 37, 0.09)
					if n <= _q_asp:
						line += TILE_ASPHALT
					elif n <= _q_grass:
						line += TILE_GRASS
					elif n <= _q_gravel:
						line += TILE_GRAVEL
					elif n <= _q_ruts:
						line += TILE_RUTS
					else:
						line += TILE_SAND
			rows.append(line)
		return rows


## params:
##   seed, width, height, waste_count,
##   water_ratio (0~1), asphalt_ratio, grass_ratio, boulder_count
static func generate(params: Dictionary) -> Dictionary:
	return plan(params).materialize()


## 全局有效性与资源次序只在这里裁定；分页不会改变重试或推进随机流。
static func plan(params: Dictionary, reuse_noise := false) -> RegionPlan:
	var base_seed := int(params.get("seed", 1))
	var last_error := ""
	var shore := _shoreline(params) if params.has("world_seed") else {}

	for attempt in range(MAX_ATTEMPTS):
		var candidate := RegionPlan.new()
		var cfg := _attempt(base_seed + attempt * 7919, params, shore, candidate, true, reuse_noise)
		if cfg.has("rejected"):
			last_error = cfg.rejected
			continue
		if not shore.is_empty():
			cfg.waste_target = int(params.get("waste_count", 36))
		var problem := _validate_layout(cfg, not shore.is_empty())
		if problem.is_empty():
			cfg["generator_attempt"] = attempt
			candidate._cfg = cfg
			if reuse_noise and candidate._width == NoiseLattice.SIZE and candidate._height == NoiseLattice.SIZE:
				candidate._lattice = NoiseLattice.new(candidate._seed + 37, 0.09)
			_rank(candidate, params)
			return candidate
		last_error = problem

	# 全部失败：回退到保底模板（GDD「失败则有限重试或回退保底模板」）
	var fallback: RegionPlan
	if shore.is_empty():
		fallback = _fallback_plan(params)
	else:
		# 仍保留与邻区共用的水湾。去除可能切断陆地的内陆水潭和巨石。
		var safe := params.duplicate(true)
		safe.merge({"water_ratio": 0.0, "boulder_count": 0, "cluster_mode": "scatter"}, true)
		fallback = RegionPlan.new()
		fallback._cfg = _attempt(base_seed, safe, shore, fallback, false)
		_rank(fallback, safe)
	fallback._cfg["generator_fallback"] = true
	fallback._cfg["generator_error"] = last_error
	return fallback


## 相邻两区从各自一侧算出的边界中点相同，且与内陆随机流和访问顺序无关。
## 向量的 x、y 分别是水湾沿边切向中心及半宽。
static func inlet(grid: Vector2i, dir: Vector2i, world_seed: int) -> Vector2i:
	var edge := grid * 2 + dir
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed * 65537 + edge.x * 7919 + edge.y * 193
	return Vector2i(rng.randi_range(13, 50), rng.randi_range(2, 4))


## 自选世界先确定交界处的岸线，再在内部独立生成地形。
## 接壤第一排和外边缘保持相同水陆轮廓；越往里越由本区噪声主导。
static func _shoreline(params: Dictionary) -> Dictionary:
	var shore := {}
	var width := int(params.get("width", 64))
	var height := int(params.get("height", 64))
	for dir: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var bay := inlet(params.grid, dir, params.world_seed)
		var size := height if dir.x else width
		for k in range(1, size - 1):
			var cell := Vector2i(width - 1 if dir.x > 0 else 0, k) if dir.x else Vector2i(k, height - 1 if dir.y > 0 else 0)
			var offset := k - bay.x
			var depth := bay.y * bay.y - offset * offset
			shore[cell - dir] = depth >= 0
			if depth > 0:
				for step in range(2, 2 + floori(sqrt(depth))):
					shore[cell - dir * step] = true
	return shore


## 标准区域的三个启动格均在内陆。与完整铺图相同，岸线覆盖优先于噪声。
static func _starter_water(pos: Vector2, seed_value: int, waterline: float, shore: Dictionary) -> bool:
	var cell := Vector2i(pos)
	return shore.get(cell, _value_noise(cell.x, cell.y, seed_value, WATER_SCALE) > waterline)


## 只对必被 validate 拒绝的盐返回 {rejected: 原因}。保底模板仍走完整生成。
static func _try_generate(seed_value: int, params: Dictionary, shore: Dictionary, precheck := true) -> Dictionary:
	var candidate := RegionPlan.new()
	var cfg := _attempt(seed_value, params, shore, candidate, precheck)
	if cfg.has("rejected"):
		return cfg
	candidate._cfg = cfg
	_rank(candidate, params)
	return candidate.materialize()


## 只在接受盐后排序。样本仍覆盖全部水、陆及覆盖格，保持原 Float64 比较顺序。
static func _rank(candidate: RegionPlan, params: Dictionary) -> void:
	var biome_name := str(params.get("biome", ""))
	var biome: Dictionary = BIOMES.get(biome_name, {})
	var asphalt_ratio := float(params.get("asphalt_ratio", biome.get("asphalt_ratio", 0.16)))
	var grass_ratio := float(params.get("grass_ratio", biome.get("grass_ratio", 0.14)))
	var gravel_bias := float(params.get("gravel_bias", biome.get("gravel_bias", 0.22)))
	var noise_samples: Array = []
	for y in range(candidate._height):
		for x in range(candidate._width):
			var n := candidate._lattice.value(x, y) if candidate._lattice != null \
				else _value_noise(x, y, candidate._seed + 37, 0.09)
			noise_samples.append(n)
	noise_samples.sort()

	candidate._q_asp = _quantile(noise_samples, asphalt_ratio)
	candidate._q_grass = _quantile(noise_samples, asphalt_ratio + grass_ratio)
	candidate._q_gravel = _quantile(noise_samples, asphalt_ratio + grass_ratio + gravel_bias)
	candidate._q_ruts = _quantile(noise_samples, asphalt_ratio + grass_ratio + gravel_bias + 0.18)


static func _attempt(seed_value: int, params: Dictionary, shore: Dictionary, candidate: RegionPlan,
		precheck := true, reuse_noise := false) -> Dictionary:
	var width := int(params.get("width", 64))
	var height := int(params.get("height", 64))
	var waste_target := int(params.get("waste_count", 36))

	# 主题决定地形配比，显式传入的参数优先
	var biome_name := str(params.get("biome", ""))
	var biome: Dictionary = BIOMES.get(biome_name, {})
	var waterline := 1.0 - float(params.get("water_ratio", biome.get("water_ratio", 0.10)))
	var boulder_count := int(params.get("boulder_count", 6))

	var facility_pos := Vector2(float(int(width * 0.14)) + 0.5, float(int(height * 0.42)) + 0.5)
	var spawn_pos := facility_pos + Vector2(0.0, 2.0)
	if precheck and width == 64 and height == 64:
		# 铺装跳过阻挡，巨石和废品也不能移除水格。旧世界不校验出生点与闸口。
		if _starter_water(facility_pos, seed_value, waterline, shore):
			return {"rejected": BLOCKED_FACILITY}
		if not shore.is_empty():
			var gate := facility_pos + Vector2(GATE_OFFSET_X, 0)
			if _starter_water(spawn_pos, seed_value, waterline, shore) or _starter_water(gate, seed_value, waterline, shore):
				return {"rejected": BLOCKED_ENTRY}

	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value

	candidate._setup(width, height, seed_value)
	var water_noise: NoiseLattice
	if reuse_noise and width == NoiseLattice.SIZE and height == NoiseLattice.SIZE:
		water_noise = NoiseLattice.new(seed_value, WATER_SCALE)
	var blocked: Array = []
	var blocked_set: Dictionary = {}

	for y in range(height):
		for x in range(width):
			# 边缘一圈是水，形成天然边界
			var edge := x < 1 or y < 1 or x >= width - 1 or y >= height - 1
			var is_water := edge || (water_noise.value(x, y) if water_noise != null \
				else _value_noise(x, y, seed_value, WATER_SCALE)) > waterline
			if not shore.is_empty():
				is_water = shore.get(Vector2i(x, y), is_water)
			if is_water:
				candidate._mark(x, y, RegionPlan.WATER)
				blocked.append([x, y])
				blocked_set["%d:%d" % [x, y]] = true

	# 基地周围 9×7 的硬化地不替换积水。
	for y in range(maxi(1, int(facility_pos.y) - 3), mini(height - 1, int(facility_pos.y) + 4)):
		for x in range(maxi(1, int(facility_pos.x) - 4), mini(width - 1, int(facility_pos.x) + 5)):
			if not blocked_set.has("%d:%d" % [x, y]):
				candidate._mark(x, y, RegionPlan.PAVED)

	# 零散巨石
	for i in range(boulder_count):
		var bx := rng.randi_range(3, width - 4)
		var by := rng.randi_range(3, height - 4)
		if Vector2(float(bx), float(by)).distance_to(facility_pos) < 8.0:
			continue
		candidate._mark(bx, by, RegionPlan.PAVED)
		blocked.append([bx, by])
		blocked_set["%d:%d" % [bx, by]] = true

	# 撒垃圾：避开出生点、基地和阻挡格，互相不重叠
	var wastes: Array = []
	var item_ids: Array = params.get("item_ids", [])
	if item_ids.is_empty():
		item_ids = ["crushed_can", "glass_bottle", "scrap_metal", "rubber_hose", "circuit_board"]

	# 分布模式决定"这一关怎么扫"：
	#   scatter   均匀铺开 → 考验路线规划，跑图多
	#   clustered 几处成堆 → 一次吸一片，爽快感强
	# 关键：每堆有上限，堆与堆之间要分开，否则会糊成一整块
	var cluster_mode := str(params.get("cluster_mode", "scatter"))
	var per_cluster := 6
	var clusters: Array = []
	if cluster_mode == "clustered":
		var cluster_count := 5 + rng.randi_range(0, 3)
		var guard_c := 0
		while clusters.size() < cluster_count && guard_c < 600:
			guard_c += 1
			var cx := rng.randf_range(8.0, float(width - 9))
			var cy := rng.randf_range(8.0, float(height - 9))
			var centre := Vector2(cx, cy)
			if centre.distance_to(facility_pos) < 7.0:
				continue
			if blocked_set.has("%d:%d" % [int(cx), int(cy)]):
				continue
			# 堆与堆至少隔 10 格，不然会连成一片
			var too_near := false
			for other in clusters:
				if centre.distance_to(other) < 10.0:
					too_near = true
					break
			if too_near:
				continue
			clusters.append(centre)

	var guard := 0
	while wastes.size() < waste_target && guard < waste_target * 200:
		guard += 1
		var x := 0
		var y := 0
		var cluster_index: int = wastes.size() / per_cluster
		if cluster_index < clusters.size():
			var centre2: Vector2 = clusters[cluster_index]
			x = int(round(centre2.x + rng.randf_range(-4.5, 4.5)))
			y = int(round(centre2.y + rng.randf_range(-4.5, 4.5)))
			x = clampi(x, 2, width - 3)
			y = clampi(y, 2, height - 3)
		else:
			x = rng.randi_range(2, width - 3)
			y = rng.randi_range(2, height - 3)
		if blocked_set.has("%d:%d" % [x, y]):
			continue
		var fx := float(x) + rng.randf_range(0.2, 0.8)
		var fy := float(y) + rng.randf_range(0.2, 0.8)
		if Vector2(fx, fy).distance_to(spawn_pos) < 4.0:
			continue
		if Vector2(fx, fy).distance_to(facility_pos) < 3.0:
			continue
		if _too_close(wastes, fx, fy):
			continue
		wastes.append({
			"id": "w%03d" % wastes.size(),
			"item_id": str(item_ids[wastes.size() % item_ids.size()]),
			"pos": [snappedf(fx, 0.01), snappedf(fy, 0.01)],
			"remaining": 1,
		})

	return {
		"map_id": "gen_%d" % seed_value,
		"facility_sprite": str(params.get("facility_sprite", "")),
		"seed": seed_value,
		"map_width": width,
		"map_height": height,
		"cargo_capacity": int(params.get("capacity", 12)),
		"robot_pos": [spawn_pos.x, spawn_pos.y],
		"robot_radius": 0.4,
		"facilities": [{
			"id": "facility_starter",
			"pos": [facility_pos.x, facility_pos.y],
			"input_limit": int(params.get("facility_limit", 120)),
			"accepted_items": {},
		}],
		"blocked_cells": blocked,
		"terrain_rows": [],  # 保留原键序，实际行只在 materialize 时生成。
		"terrain_legend": _legend(),
		"wastes": wastes,
	}


static func _too_close(wastes: Array, x: float, y: float) -> bool:
	for row in wastes:
		var w: Dictionary = row
		var p: Array = w["pos"]
		if absf(float(p[0]) - x) < 1.1 && absf(float(p[1]) - y) < 1.1:
			return true
	return false


static func _legend() -> Dictionary:
	return {
		TILE_SAND: "sand_plain",
		TILE_GRAVEL: "sand_gravel",
		TILE_RUTS: "sand_ruts",
		TILE_ASPHALT: "asphalt_plain",
		TILE_GRASS: "grassland_base",
		TILE_WATER: "channel_water",
		TILE_CHANNEL: "channel_dry",
	}


## 取排序后数组的某个分位数
static func _quantile(sorted_values: Array, p: float) -> float:
	if sorted_values.is_empty():
		return 0.0
	var idx: int = clampi(int(p * float(sorted_values.size() - 1)), 0, sorted_values.size() - 1)
	return float(sorted_values[idx])


## 简易值噪声：同 seed 确定性，不需要引入引擎噪声资源
static func _value_noise(x: int, y: int, seed_value: int, scale: float) -> float:
	var gx := float(x) * scale
	var gy := float(y) * scale
	var x0 := int(floor(gx))
	var y0 := int(floor(gy))
	var fx := gx - float(x0)
	var fy := gy - float(y0)
	var v00 := _hash01(x0, y0, seed_value)
	var v10 := _hash01(x0 + 1, y0, seed_value)
	var v01 := _hash01(x0, y0 + 1, seed_value)
	var v11 := _hash01(x0 + 1, y0 + 1, seed_value)
	var sx := fx * fx * (3.0 - 2.0 * fx)
	var sy := fy * fy * (3.0 - 2.0 * fy)
	var a: float = lerpf(v00, v10, sx)
	var b: float = lerpf(v01, v11, sx)
	return lerpf(a, b, sy)


static func _hash01(x: int, y: int, seed_value: int) -> float:
	var n: int = (x * 73856093) ^ (y * 19349663) ^ (seed_value * 83492791)
	n = (n ^ (n >> 13)) * 1274126177
	return float(abs(n) & 0xFFFF) / 65535.0


# ---------------------------------------------------------------- 校验

## 返回空字符串表示通过，否则返回问题描述（TDD：连通性与资源预算校验）
static func validate(cfg: Dictionary, check_shores := false) -> String:
	var width := int(cfg.get("map_width", 0))
	var height := int(cfg.get("map_height", 0))
	var rows: Array = cfg.get("terrain_rows", [])
	if width <= 0 || height <= 0 || rows.size() != height:
		return "地形尺寸不匹配"
	return _validate_layout(cfg, check_shores)


## 内部计划未写地形行，验收只读阻挡和清单。对外 validate 仍强制完整尺寸。
static func _validate_layout(cfg: Dictionary, check_shores: bool) -> String:
	var width := int(cfg.map_width)
	var height := int(cfg.map_height)
	if width <= 0 or height <= 0:
		return "地形尺寸不匹配"

	var blocked: Dictionary = {}
	for b in cfg.get("blocked_cells", []):
		# 公开 validate 也接收原始整数；越过 32 位不能回绕成图内障碍。
		var x := int(b[0])
		var y := int(b[1])
		var cell := Vector2i(x, y)
		if cell.x == x and cell.y == y:
			blocked[cell] = true

	var facilities: Array = cfg.get("facilities", [])
	if facilities.is_empty():
		return "没有处理场"
	var fpos: Array = facilities[0]["pos"]
	var start := Vector2i(int(floor(float(fpos[0]))), int(floor(float(fpos[1]))))
	if blocked.has(start):
		return BLOCKED_FACILITY

	# 从处理场做一次 BFS，所有垃圾必须可达
	var reachable := _reachable_from(start, blocked, width, height)
	if check_shores:
		var spawn: Array = cfg.robot_pos
		var sx := int(spawn[0])
		var sy := int(spawn[1])
		var entry := Vector2i(sx, sy)
		if entry.x != sx or entry.y != sy or not reachable.has(entry) \
				or not reachable.has(start + Vector2i(GATE_OFFSET_X, 0)):
			return BLOCKED_ENTRY
		for k in range(1, width - 1):
			for y in [1, height - 2]:
				var key := Vector2i(k, y)
				if not blocked.has(key) and not reachable.has(key):
					return "南北岸线存在孤岛"
		for k in range(1, height - 1):
			for x in [1, width - 2]:
				var key := Vector2i(x, k)
				if not blocked.has(key) and not reachable.has(key):
					return "东西岸线存在孤岛"
	var unreachable := 0
	for row in cfg.get("wastes", []):
		var w: Dictionary = row
		var p: Array = w["pos"]
		var cell := Vector2i(int(floor(float(p[0]))), int(floor(float(p[1]))))
		if not reachable.has(cell):
			unreachable += 1
	if unreachable > 0:
		return "有 %d 件垃圾不可达" % unreachable

	var target := int(cfg.get("waste_target", 0))
	if target > 0 && cfg.get("wastes", []).size() < target:
		return "垃圾数量不足（%d/%d）" % [cfg.get("wastes", []).size(), target]

	# 资源预算：可达格要足够多，否则整局太挤
	if reachable.size() < width * height / 3:
		return "可走区域过小（%d 格）" % reachable.size()

	return ""


static func _reachable_from(start: Vector2i, blocked: Dictionary, width: int, height: int) -> Dictionary:
	var seen := {}
	if blocked.has(start):
		return seen
	# 只换键与出队方式；保持右、左、下、上以及入队即标记的原顺序。
	var queue: Array[Vector2i] = [start]
	seen[start] = true
	var head := 0
	const DIRS := [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.DOWN, Vector2i.UP]
	while head < queue.size():
		var cur := queue[head]
		head += 1
		for d: Vector2i in DIRS:
			var nxt := cur + d
			if nxt.x < 0 || nxt.y < 0 || nxt.x >= width || nxt.y >= height:
				continue
			if seen.has(nxt) or blocked.has(nxt):
				continue
			seen[nxt] = true
			queue.append(nxt)
	return seen


## 保底模板：一块安全空地 + 稀疏垃圾，保证任何种子都能玩
static func _fallback(params: Dictionary) -> Dictionary:
	return _fallback_plan(params).materialize()


static func _fallback_plan(params: Dictionary) -> RegionPlan:
	var width := int(params.get("width", 64))
	var height := int(params.get("height", 64))
	var result := RegionPlan.new()
	result._setup(width, height, int(params.get("seed", 0)))
	result._flat = true
	var blocked: Array = []
	for x in range(width):
		blocked.append([x, 0])
		blocked.append([x, height - 1])
	for y in range(height):
		blocked.append([0, y])
		blocked.append([width - 1, y])
	if width > 0 and height > 0:
		for cell in blocked:
			result._mark(cell[0], cell[1], RegionPlan.WATER)

	var facility_pos := Vector2(8.5, 20.5)
	var wastes: Array = []
	var item_ids: Array = params.get("item_ids", ["crushed_can"])
	var count := int(params.get("waste_count", 20))
	for i in range(count):
		var x := 10 + (i % 20) * 2
		var y := 26 + (i / 20) * 2
		wastes.append({
			"id": "w%03d" % i,
			"item_id": str(item_ids[i % item_ids.size()]),
			"pos": [float(x) + 0.5, float(y) + 0.5],
			"remaining": 1,
		})

	result._cfg = {
		"map_id": "fallback",
		"facility_sprite": str(params.get("facility_sprite", "")),
		"seed": int(params.get("seed", 0)),
		"map_width": width,
		"map_height": height,
		"cargo_capacity": int(params.get("capacity", 12)),
		"robot_pos": [facility_pos.x, facility_pos.y + 2.0],
		"robot_radius": 0.4,
		"facilities": [{
			"id": "facility_starter",
			"pos": [facility_pos.x, facility_pos.y],
			"input_limit": int(params.get("facility_limit", 120)),
			"accepted_items": {},
		}],
		"blocked_cells": blocked,
		"terrain_rows": [],
		"terrain_legend": _legend(),
		"wastes": wastes,
	}
	return result
