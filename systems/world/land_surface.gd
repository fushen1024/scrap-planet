extends RefCounted

## 正式程序区的静态地表。原始字符串按值共享，岸带只记录有效覆盖。
## 远区仅持有独立采样核，不保留原配置、污染、景物或第二套视图页缓存。
const Border := preload("res://systems/world/terrain_border.gd")
const SIZE := Border.SIZE
const DEPTH := Border.REACH + 1
const PAGE := 8
const END := SIZE - DEPTH
const BAND_BYTES := 2 * DEPTH * (SIZE + SIZE - 2 * DEPTH)

var _raw: Array
var _sampler: RegionGenerator.RegionPlan
var _bands := PackedByteArray()
var _wet := PackedInt64Array()
var _legacy := []
var _exposed := false
# 只在正式越界或选区成功后绑定这一代的官方原图入口，不持有可变模拟。
var _legacy_source := Callable()


func _init(raw: Array, patches: Dictionary, plan: RegionGenerator.RegionPlan = null, blocked: Array = []) -> void:
	_raw = raw.duplicate()
	_bands.resize(BAND_BYTES)
	_wet.resize(SIZE)
	if plan == null:
		for y in SIZE:
			var row: String = _raw[y]
			var bits := 0
			var x := row.find("w")
			while x >= 0:
				bits |= 1 << x
				x = row.find("w", x + 1)
			_wet[y] = bits
	else:
		_sampler = plan.sampler_copy()
		# 所有原生水都在阻挡表中，但巨石压水为 #；重复坐标按位合并。
		for p in blocked:
			if plan.is_water(p[0], p[1]):
				_wet[p[1]] |= 1 << p[0]
	# Border.apply 已按原顺序保护出生点、设施及废品并折叠重叠部分。
	for p: Vector2i in patches:
		var rim := p.x == 0 or p.y == 0 or p.x == SIZE - 1 or p.y == SIZE - 1
		if not rim:
			if plan != null:
				if wet_at(p.x, p.y) or plan.is_asphalt(p.x, p.y):
					continue
			elif _raw[p.y][p.x] not in [".", ",", "g", "u"]:
				continue
		var glyph: String = patches[p]
		_bands[_offset(p.x, p.y)] = glyph.unicode_at(0)
		# 内层过渡不产生或覆盖水；外圈显示水不代表该处可航。
		if rim:
			if glyph == "w":
				_wet[p.y] |= 1 << p.x
			else:
				_wet[p.y] &= ~(1 << p.x)


## 上下各五整行；左右各五列，不重复存角。中央没有槽位。
static func _offset(x: int, y: int) -> int:
	if y < DEPTH:
		return y * SIZE + x
	if y >= END:
		return (y - END + DEPTH) * SIZE + x
	var sides := 2 * DEPTH * (SIZE + y - DEPTH)
	if x < DEPTH:
		return sides + x
	if x >= END:
		return sides + DEPTH + x - END
	return -1


func glyph_at(x: int, y: int) -> String:
	if _exposed:
		var row := line(y)
		return row[x] if x >= 0 and x < row.length() else ""
	if x < 0 or y < 0 or x >= SIZE or y >= SIZE:
		return ""
	var at := _offset(x, y)
	if at >= 0 and _bands[at]:
		return String.chr(_bands[at])
	return _sampler._window(x, y, x + 1, y + 1)[0] if _sampler != null else _raw[y][x]


func wet_at(x: int, y: int) -> bool:
	if _exposed:
		return glyph_at(x, y) == "w"
	return x >= 0 and y >= 0 and x < SIZE and y < SIZE and (_wet[y] & (1 << x)) != 0


## 仅供整行或对齐的八格页行。内陆直接截取；穿过岸带才落笔。
func _part(y: int, x: int, width: int) -> String:
	var row: String = _sampler._window(x, y, x + width, y + 1)[0] if _sampler != null else _raw[y].substr(x, width)
	if y < DEPTH or y >= END:
		var top := _offset(x, y)
		for i in width:
			var value := _bands[top + i]
			if value:
				row[i] = String.chr(value)
	else:
		var side := 2 * DEPTH * (SIZE + y - DEPTH)
		if x == 0:
			for i in DEPTH:
				var value := _bands[side + i]
				if value:
					row[i] = String.chr(value)
		if x + width == SIZE:
			for i in DEPTH:
				var value := _bands[side + DEPTH + i]
				if value:
					row[width - DEPTH + i] = String.chr(value)
	return row


func line(y: int) -> String:
	if _exposed:
		return str(_legacy[y]) if y >= 0 and y < _legacy.size() else ""
	return _part(y, 0, SIZE) if y >= 0 and y < SIZE else ""


func page(key: Vector2i) -> Array:
	if key.x < 0 or key.y < 0 or key.x >= SIZE / PAGE or key.y >= SIZE / PAGE:
		return []
	var result := []
	var origin := key * PAGE
	for y in range(origin.y, origin.y + PAGE):
		result.append(line(y).substr(origin.x, PAGE) if _exposed else _part(y, origin.x, PAGE))
	return result


## 仅限旧调用方。显式索取才转成这一代可变数组；即使被清空也不再重新生成。
func expose_rows() -> Array:
	if not _exposed:
		if _sampler != null and _legacy_source.is_valid():
			var cfg: Dictionary = _legacy_source.call()
			_legacy_source = Callable()
			if cfg.get("seed") == _sampler._seed and cfg.get("terrain_rows", []).size() == SIZE:
				_raw = cfg.terrain_rows
				_sampler = null
		for y in SIZE:
			_legacy.append(line(y))
		_exposed = true
		_raw = []
		_sampler = null
		_bands = PackedByteArray()
		_wet = PackedInt64Array()
	return _legacy
