extends RefCounted

## 只读地表材质。输入是规范世界格、实际水深和原地貌；输出只影响显示。
## 每页带八格邻域，故中心 8² 的有界距离不会因截到页外或另一副本而不同。
const West := preload("res://systems/world/west_pages.gd")
const PAGE := 8
const SIDE := PAGE * 3
const OFFSETS := [1, SIDE, -1, -SIDE]  # 右、下、左、上，与世界路径顺序一致。
const ABSENT := 255
const FAR := PAGE + 1
enum Soil { SAND, GRASS, MARSH, GRAVEL, ROCK, SNOW, INDUSTRIAL, ROAD, WET_SAND, SHOAL, RIVER, DEEP, REEF }
const NAMES := ["sand", "grass", "marsh", "gravel", "rock", "snow", "industrial",
	"road", "wet_sand", "shoal", "river", "deep", "reef"]
const COLORS := [Color("dab97d"), Color("91b263"), Color("7da58a"), Color("b2a080"),
	Color("776f69"), Color("d7e5e0"), Color("8e877d"), Color("b09670"),
	Color("b3ae85"), Color("80c7bd"), Color("458eb4"), Color("315c8a"), Color("52596b")]


## 过渡带 3–8 格。湿润低地更宽，高坡偏窄；按规范格散点扰动，不按页重置。
static func band(height: float, humidity: float, fleck: float) -> int:
	var damp := humidity * 0.48 + (1.0 - clampf(height, 0.0, 1.0)) * 0.30 + fleck * 0.22
	return 3 + roundi(damp * 5.0)


## 水和阻挡优先于字形，不能把真岩礁显示成可走滩地。
static func material(code: int, glyph: String, biome: String, local: Vector2i, width: int,
		height: float, humidity: float, temperature: float, fleck: float, west: bool) -> int:
	match code:
		West.SHOAL:
			return Soil.SHOAL
		West.SURFACE:
			return Soil.RIVER
		West.DEEP:
			return Soil.DEEP
		West.REEF:
			return Soil.REEF
		West.ROCK:
			return Soil.ROCK
	if glyph == "#":
		return Soil.INDUSTRIAL
	if west and local.x >= 1 and local.x <= 3 and local.y == West.DOCK.y:
		return Soil.ROAD
	if glyph == "~" or glyph == "=":
		return Soil.GRAVEL
	# 河站两端共用弯曲的草沙分界，横向延续到原干渠；旧档也可着色，不会更改旧岸。
	if west:
		# 岸草在河口最密，向两端与外侧按气候带宽散开，不沿旧西水的第 1/62 行齐切。
		var inset := mini(mini(local.x + 27, 10 - local.x), mini(local.y, 63 - local.y))
		if inset > 0 and (inset >= width or inset > width * fleck):
			var ridge := 2.0 + 2.8 * sin(local.y * 0.31) + 1.9 * cos(local.y * 0.57) + (fleck - 0.5) * 2.0
			if local.x < ridge:
				return Soil.MARSH if fleck + humidity > 1.42 else Soil.GRASS
			return Soil.SAND if glyph != "," else Soil.GRAVEL
	# 四边与四角逐渐接回同一片经纬气候。地名只影响内陆，不让归属线切开野外。
	var inside := mini(mini(local.x, local.y), mini(63 - local.x, 63 - local.y))
	if inside < width and (inside <= 0 or float(inside) / width < fleck):
		if temperature < 0.11 + 0.04 * fleck:
			return Soil.SNOW
		if height > 0.73 and humidity < 0.58:
			return Soil.GRAVEL
		if humidity + fleck * 0.16 > 0.64:
			return Soil.MARSH if humidity > 0.80 and height < 0.25 else Soil.GRASS
		return Soil.GRAVEL if height > 0.55 else Soil.SAND
	if biome in ["snowforest", "snowridge"]:
		return Soil.GRAVEL if glyph == "," and fleck > 0.46 else Soil.SNOW
	if biome in ["reedmarsh", "wetland", "tidal"] and (glyph == "g" or humidity + fleck > 0.85):
		return Soil.MARSH
	if glyph == "g" or (biome in ["forest", "greenhouse"] and fleck < 0.62):
		return Soil.GRASS
	if glyph == "," or biome in ["hills", "factory", "industrial", "urban", "dock"]:
		return Soil.GRAVEL
	return Soil.SAND


static func _wet(kind: int) -> bool:
	return kind >= Soil.SHOAL and kind != ABSENT


static func _paved(kind: int) -> bool:
	return kind == Soil.INDUSTRIAL or kind == Soil.ROAD


## 24×24 曼哈顿距离变换。极地外是空缺而不是海水。
static func _shore(band_cells: PackedByteArray) -> PackedByteArray:
	var result := PackedByteArray()
	result.resize(SIDE * SIDE)
	for i in result.size():
		if _wet(band_cells[i]):
			continue
		var near := FAR
		if i >= SIDE:
			near = mini(near, result[i - SIDE] + 1)
		if i % SIDE > 0:
			near = mini(near, result[i - 1] + 1)
		result[i] = near
	for i in range(result.size() - 1, -1, -1):
		var near := result[i]
		if near <= 1:
			continue
		if i + SIDE < result.size():
			near = mini(near, result[i + SIDE] + 1)
		if i % SIDE < SIDE - 1:
			near = mini(near, result[i + 1] + 1)
		result[i] = near
	return result


static func _mix(ring: PackedByteArray, index: int, shore: int, width: int) -> Dictionary:
	var base := ring[index]
	var edge_mask := 0
	var wet_mask := 0
	var shoal_mask := 0
	var river_mask := 0
	var deep_mask := 0
	var paved_mask := 0
	var nearest := FAR
	var other := base
	for d in 4:
		var step: int = OFFSETS[d]
		var adjacent := ring[index + step]
		if adjacent == ABSENT:
			continue
		edge_mask |= 1 << d
		if _wet(adjacent):
			var bit := 1 << d
			wet_mask |= bit
			# 只标记真实水深的邻格。礁石仍在 wet_mask 内，不参与水色过渡。
			match adjacent:
				Soil.SHOAL:
					shoal_mask |= bit
				Soil.RIVER:
					river_mask |= bit
				Soil.DEEP:
					deep_mask |= bit
		if _paved(adjacent):
			paved_mask |= 1 << d
		# 每个方向只拿第一种不同地表，不跨水道或岩石混色。
		if base == Soil.ROCK or _wet(base):
			continue
		for n in range(1, mini(width + 1, nearest)):
			var sample := ring[index + n * step]
			if sample == base:
				continue
			if sample != ABSENT and not _wet(sample) and sample != Soil.ROCK:
				nearest = n
				other = sample
			break
	var weight := 0.0
	if other != base:
		weight = 0.48 * (1.0 - float(nearest - 1) / width)
		if _paved(base):
			weight *= 0.56
	if shore > 0 and shore <= width and base != Soil.ROCK and not _paved(base):
		var wet_weight := 0.78 * (1.0 - float(shore - 1) / width)
		if wet_weight > weight:
			other = Soil.MARSH if base == Soil.GRASS else Soil.WET_SAND
			weight = wet_weight
	var ink: Color = COLORS[base]
	return {"material": NAMES[base], "blend": NAMES[other], "weight": weight,
		"color": ink.lerp(COLORS[other], weight), "shore": shore, "width": width,
		"edge_mask": edge_mask, "wet_mask": wet_mask, "paved_mask": paved_mask,
		"shoal_mask": shoal_mask, "river_mask": river_mask, "deep_mask": deep_mask}


## 中心页与相邻 8 页只传纯材料数组。邻格缺失且非极地由调用方直接拒绝整页。
static func compose(origin: Vector2i, center: Dictionary, ring: PackedByteArray) -> Array:
	var distances := _shore(ring)
	var result := []
	for y in PAGE:
		var line: String = center.rows[y]
		for x in PAGE:
			var flat := y * PAGE + x
			var index := (y + PAGE) * SIDE + x + PAGE
			var tile := _mix(ring, index, distances[index], center.band[flat])
			tile.cell = origin + Vector2i(x, y)
			tile.glyph = line[x]
			tile.depth = center.depth[flat]
			tile.protected = center.reserved[flat] != 0
			tile.make_read_only()
			result.append(tile)
	result.make_read_only()
	return result
