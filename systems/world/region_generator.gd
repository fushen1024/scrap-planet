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

## 每种地形主题的比例与配色倾向，让不同区域一眼能区分开
const BIOMES := {
	"desert": {"water_ratio": 0.05, "asphalt_ratio": 0.10, "grass_ratio": 0.03, "gravel_bias": 0.30},
	"industrial": {"water_ratio": 0.08, "asphalt_ratio": 0.34, "grass_ratio": 0.05, "gravel_bias": 0.18},
	"wetland": {"water_ratio": 0.22, "asphalt_ratio": 0.10, "grass_ratio": 0.26, "gravel_bias": 0.14},
	"forest": {"water_ratio": 0.10, "asphalt_ratio": 0.06, "grass_ratio": 0.36, "gravel_bias": 0.12},
	"factory": {"water_ratio": 0.04, "asphalt_ratio": 0.46, "grass_ratio": 0.02, "gravel_bias": 0.20},
	"coast": {"water_ratio": 0.18, "asphalt_ratio": 0.12, "grass_ratio": 0.16, "gravel_bias": 0.22},
}


## params:
##   seed, width, height, waste_count,
##   water_ratio (0~1), asphalt_ratio, grass_ratio, boulder_count
static func generate(params: Dictionary) -> Dictionary:
	var base_seed := int(params.get("seed", 1))
	var last_error := ""
	var shore := _shoreline(params) if params.has("world_seed") else {}

	for attempt in range(MAX_ATTEMPTS):
		var cfg := _try_generate(base_seed + attempt * 7919, params, shore)
		if not shore.is_empty():
			cfg.waste_target = int(params.get("waste_count", 36))
		var problem := validate(cfg, not shore.is_empty())
		if problem.is_empty():
			cfg["generator_attempt"] = attempt
			return cfg
		last_error = problem

	# 全部失败：回退到保底模板（GDD「失败则有限重试或回退保底模板」）
	var fallback: Dictionary
	if shore.is_empty():
		fallback = _fallback(params)
	else:
		# 仍保留与邻区共用的水湾。去除可能切断陆地的内陆水潭和巨石。
		var safe := params.duplicate(true)
		safe.merge({"water_ratio": 0.0, "boulder_count": 0, "cluster_mode": "scatter"}, true)
		fallback = _try_generate(base_seed, safe, shore)
	fallback["generator_fallback"] = true
	fallback["generator_error"] = last_error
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


static func _try_generate(seed_value: int, params: Dictionary, shore: Dictionary) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value

	var width := int(params.get("width", 64))
	var height := int(params.get("height", 64))
	var waste_target := int(params.get("waste_count", 36))

	# 主题决定地形配比，显式传入的参数优先
	var biome_name := str(params.get("biome", ""))
	var biome: Dictionary = BIOMES.get(biome_name, {})
	var water_ratio := float(params.get("water_ratio", biome.get("water_ratio", 0.10)))
	var asphalt_ratio := float(params.get("asphalt_ratio", biome.get("asphalt_ratio", 0.16)))
	var grass_ratio := float(params.get("grass_ratio", biome.get("grass_ratio", 0.14)))
	var gravel_bias := float(params.get("gravel_bias", biome.get("gravel_bias", 0.22)))
	var boulder_count := int(params.get("boulder_count", 6))

	# 先采样整张图的噪声分布，再按分位数定阈值，
	# 这样"草地占 36%"就是真的 36%，不会像拍脑袋阈值那样全变成沥青。
	var noise_samples: Array = []
	for y in range(height):
		for x in range(width):
			noise_samples.append(_value_noise(x, y, seed_value + 37, 0.09))
	noise_samples.sort()

	var q_asp := _quantile(noise_samples, asphalt_ratio)
	var q_grass := _quantile(noise_samples, asphalt_ratio + grass_ratio)
	var q_gravel := _quantile(noise_samples, asphalt_ratio + grass_ratio + gravel_bias)
	var q_ruts := _quantile(noise_samples, asphalt_ratio + grass_ratio + gravel_bias + 0.18)

	var blocked: Array = []
	var blocked_set: Dictionary = {}

	var rows: Array = []
	for y in range(height):
		var line := ""
		for x in range(width):
			# 边缘一圈是水，形成天然边界
			var edge := x < 1 or y < 1 or x >= width - 1 or y >= height - 1
			var is_water := edge || _value_noise(x, y, seed_value, 0.07) > 1.0 - water_ratio
			if not shore.is_empty():
				is_water = shore.get(Vector2i(x, y), is_water)
			if is_water:
				line += TILE_WATER
				blocked.append([x, y])
				blocked_set["%d:%d" % [x, y]] = true
				continue
			var n := _value_noise(x, y, seed_value + 37, 0.09)
			if n <= q_asp:
				line += TILE_ASPHALT
			elif n <= q_grass:
				line += TILE_GRASS
			elif n <= q_gravel:
				line += TILE_GRAVEL
			elif n <= q_ruts:
				line += TILE_RUTS
			else:
				line += TILE_SAND
		rows.append(line)

	# 基地放在左中，周围铺一块沥青空地
	var facility_pos := Vector2(float(int(width * 0.14)) + 0.5, float(int(height * 0.42)) + 0.5)
	_paint_rect(rows, blocked, blocked_set, int(facility_pos.x) - 4, int(facility_pos.y) - 3,
		9, 7, TILE_ASPHALT, width, height)
	var spawn_pos := facility_pos + Vector2(0.0, 2.0)

	# 零散巨石
	for i in range(boulder_count):
		var bx := rng.randi_range(3, width - 4)
		var by := rng.randi_range(3, height - 4)
		if Vector2(float(bx), float(by)).distance_to(facility_pos) < 8.0:
			continue
		rows[by] = rows[by].substr(0, bx) + TILE_ASPHALT + rows[by].substr(bx + 1)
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
		"terrain_rows": rows,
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


static func _paint_rect(rows: Array, blocked: Array, blocked_set: Dictionary,
		x0: int, y0: int, w: int, h: int, ch: String, width: int, height: int) -> void:
	for y in range(maxi(1, y0), mini(height - 1, y0 + h)):
		var line: String = rows[y]
		for x in range(maxi(1, x0), mini(width - 1, x0 + w)):
			var key := "%d:%d" % [x, y]
			if blocked_set.has(key):
				continue
			line = line.substr(0, x) + ch + line.substr(x + 1)
		rows[y] = line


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

	var blocked: Dictionary = {}
	for b in cfg.get("blocked_cells", []):
		blocked["%d:%d" % [int(b[0]), int(b[1])]] = true

	var facilities: Array = cfg.get("facilities", [])
	if facilities.is_empty():
		return "没有处理场"
	var fpos: Array = facilities[0]["pos"]
	var start := Vector2i(int(floor(float(fpos[0]))), int(floor(float(fpos[1]))))
	if blocked.has("%d:%d" % [start.x, start.y]):
		return "处理场落在阻挡格"

	# 从处理场做一次 BFS，所有垃圾必须可达
	var reachable := _reachable_from(start, blocked, width, height)
	if check_shores:
		var spawn: Array = cfg.robot_pos
		if not reachable.has("%d:%d" % [int(spawn[0]), int(spawn[1])]) or not reachable.has("%d:%d" % [start.x + 3, start.y]):
			return "出生点或闸口不可达"
		for k in range(1, width - 1):
			for y in [1, height - 2]:
				var key := "%d:%d" % [k, y]
				if not blocked.has(key) and not reachable.has(key):
					return "南北岸线存在孤岛"
		for k in range(1, height - 1):
			for x in [1, width - 2]:
				var key := "%d:%d" % [x, k]
				if not blocked.has(key) and not reachable.has(key):
					return "东西岸线存在孤岛"
	var unreachable := 0
	for row in cfg.get("wastes", []):
		var w: Dictionary = row
		var p: Array = w["pos"]
		var cell := Vector2i(int(floor(float(p[0]))), int(floor(float(p[1]))))
		if not reachable.has("%d:%d" % [cell.x, cell.y]):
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
	var seen: Dictionary = {}
	if blocked.has("%d:%d" % [start.x, start.y]):
		return seen
	var queue: Array = [start]
	seen["%d:%d" % [start.x, start.y]] = true
	var dirs := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	while not queue.is_empty():
		var cur: Vector2i = queue.pop_front()
		for d in dirs:
			var nxt: Vector2i = cur + d
			if nxt.x < 0 || nxt.y < 0 || nxt.x >= width || nxt.y >= height:
				continue
			var key := "%d:%d" % [nxt.x, nxt.y]
			if seen.has(key) or blocked.has(key):
				continue
			seen[key] = true
			queue.append(nxt)
	return seen


## 保底模板：一块安全空地 + 稀疏垃圾，保证任何种子都能玩
static func _fallback(params: Dictionary) -> Dictionary:
	var width := int(params.get("width", 64))
	var height := int(params.get("height", 64))
	var rows: Array = []
	for y in range(height):
		var line := ""
		for x in range(width):
			if x == 0 or y == 0 or x == width - 1 or y == height - 1:
				line += TILE_WATER
			else:
				line += TILE_SAND
		rows.append(line)

	var blocked: Array = []
	for x in range(width):
		blocked.append([x, 0])
		blocked.append([x, height - 1])
	for y in range(height):
		blocked.append([0, y])
		blocked.append([width - 1, y])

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

	return {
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
		"terrain_rows": rows,
		"terrain_legend": _legend(),
		"wastes": wastes,
	}
