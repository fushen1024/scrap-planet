extends RefCounted

## 一条相邻边只计算一次，两侧按同一切向坐标采样。
## 只替换旧地图最外层的封闭格。往内的过渡只改变普通地表贴图。
const Geography := preload("res://systems/world/world_geography.gd")
const SIZE := 64
const REACH := 4
const GREEN := ["forest", "snowforest", "river", "wetland", "reedmarsh", "greenhouse"]


static func cell_at(dir: Vector2i, tangent: int) -> Vector2i:
	if dir.x != 0:
		return Vector2i(SIZE - 1 if dir.x > 0 else 0, tangent)
	return Vector2i(tangent, SIZE - 1 if dir.y > 0 else 0)


## 用现有生成器的岸线噪声延续内陆水面，不为探测边缘而提前生成 20 张地图。
## 三张固定地图的内侧第一排均是旱地。
static func _shore(kind: String, entry: Dictionary, dir: Vector2i) -> String:
	var params: Dictionary = entry.generated
	if params.is_empty():
		return kind
	var biome: Dictionary = RegionGenerator.BIOMES.get(params.get("biome", ""), {})
	var ratio := float(params.get("water_ratio", biome.get("water_ratio", 0.10)))
	for k in range(1, SIZE - 1):
		var p := cell_at(dir, k) - dir
		if RegionGenerator._value_noise(p.x, p.y, int(params.seed), 0.07) > 1.0 - ratio:
			kind[k] = "W"
	return kind


static func _runs(kind: String) -> Array[Vector2i]:
	var ranges: Array[Vector2i] = []
	var first := -1
	for k in SIZE:
		if kind[k] == "L":
			if first == -1:
				first = k
		elif first >= 0:
			ranges.append(Vector2i(first, k - 1))
			first = -1
	return ranges


## L 为陆地，W 为浅水，R 为岩石。陆地两边各自延伸成草坡、沙丘和砾石滩。
static func profile(a: Dictionary, b: Dictionary, dir: Vector2i, legacy: int,
		world_seed := ConfigLoader.DEFAULT_WORLD_SEED) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	var seed_value := mini(a.id, b.id) * 7919 + maxi(a.id, b.id) * 193 + world_seed
	rng.seed = seed_value
	var kind := "L".repeat(SIZE)
	if world_seed == ConfigLoader.DEFAULT_WORLD_SEED:
		kind = _shore(_shore(kind, a, dir), b, -dir)
	else:
		# 从同一世界坐标采样两侧水湾，内陆重试不会让边界偏移。
		var bay := RegionGenerator.inlet(Vector2i(a.grid_x, a.grid_y), dir, world_seed)
		for k in range(bay.x - bay.y, bay.x + bay.y + 1):
			kind[k] = "W"
	# 相邻的四区交点用山石收束，防止斜向跨进尚未解锁的区域。
	var first := rng.randi_range(3, 5)
	var last := SIZE - rng.randi_range(3, 5)
	for k in SIZE:
		if k < first or k >= last:
			kind[k] = "R"
	# 优先保留天然水湾，在大片平地补少量可从任一侧绕开的石丛或小水潭。
	for span in _runs(kind):
		var length := span.y - span.x + 1
		if length < 21:
			continue
		var groups := 2 if length >= 40 else 1
		for i in groups:
			var center := span.x + roundi(float(length) * (i + 1) / (groups + 1)) + rng.randi_range(-3, 3)
			var shape := "W" if rng.randf() < 0.38 else "R"
			for k in range(center - rng.randi_range(1, 3), center + rng.randi_range(2, 4)):
				kind[k] = shape
	# 保留地形生成时两边都接壤旱地的范围，导航不将玩家引到湿地的小死角。
	var approaches := kind
	# V0.4.1 可停在原路面任一格。老档恢复后保留原位和相邻旱地。
	if world_seed == ConfigLoader.DEFAULT_WORLD_SEED:
		for k in range(legacy - 1, legacy + 2):
			kind[k] = "L"
	var green: bool = a.biome in GREEN or b.biome in GREEN
	var ground := ""
	for k in SIZE:
		var patch := RegionGenerator._value_noise(k, 0, seed_value, 0.16)
		ground += "g" if green and patch > 0.51 else ("," if patch < 0.32 else ".")
	return {"kind": kind, "spans": _runs(kind), "approaches": _runs(approaches), "ground": ground, "seed": seed_value}


static func _protected_cells(cfg: Dictionary) -> Dictionary:
	var protected := {Vector2i(cfg.get("robot_pos", Vector2.ZERO)): true}
	for row in cfg.get("facilities", []):
		protected[Vector2i(row.pos)] = true
	for row in cfg.get("wastes", []):
		protected[Vector2i(row.pos)] = true
	return protected


## 不改原配置、污染、已付费的运输路线或设备可达格。
static func apply(cfg: Dictionary, terrain_rows: Array, edges: Array, land: Dictionary, rocks: Dictionary,
		water: Dictionary, deferred: Variant = null) -> void:
	# 新世界中心行和阻挡已由地理层按规范格配对，不再叠一次旧公路边。
	if Geography.is_globe(cfg.get("generator_version")):
		return
	var protected := _protected_cells(cfg)
	for edge in edges:
		var dir: Vector2i = edge.dir
		for k in SIZE:
			var cell := cell_at(dir, k)
			if cell.x == 0 and cfg.level_id == 1:
				continue
			var glyph := ""
			match edge.kind[k]:
				"R":
					rocks[cell] = true
					glyph = ","
				"W":
					water[cell] = true
					glyph = "w"
				"L":
					land[cell] = true
					glyph = edge.ground[k]
			if deferred != null:
				deferred[cell] = glyph
			elif not glyph.is_empty():
				terrain_rows[cell.y][cell.x] = glyph
			# 岸边的过渡带按斑块起伏，原内陆水、硬化地和建筑保持原样。
			var extent := roundi(REACH * RegionGenerator._value_noise(k, 0, edge.seed + 91, 0.25))
			for i in range(1, extent + 1):
				var p := cell - dir * i
				if p.x < 1 or p.y < 1 or p.x >= SIZE - 1 or p.y >= SIZE - 1 or protected.has(p):
					continue
				var patch: String = edge.ground[k] if edge.kind[k] == "L" else ","
				if deferred != null:
					# 过渡结果仍为可覆盖的普通地表，交错处保留最后一笔即可。等原始页出现再判定。
					deferred[p] = patch
				elif terrain_rows[p.y][p.x] in [".", ",", "g", "u"]:
					terrain_rows[p.y][p.x] = patch
