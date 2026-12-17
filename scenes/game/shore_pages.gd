extends RefCounted

## 只读岸线索引。64 行湿格是来源，色带、相机、污染及模拟均不进入共享页。
const SIZE := 64
const TILE := 16
const PAGE := 8
const SPAN := TILE * PAGE
const LIMIT := 24
const NORMALS := [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]

# 手工图及非标准尺寸继续使用原有的完整岸段。
var fixed := []
var _wet := []
var _pages := {}
var _count := -1
var _window := Rect2i()
var _ordered := []


func _init(mask: Array = []) -> void:
	if not mask.is_empty():
		_wet = mask.duplicate()
		_wet.make_read_only()


static func from_rows(rows: Array) -> Array:
	if rows.size() != SIZE:
		return []
	var mask := []
	for row: String in rows:
		if row.length() != SIZE:
			return []
		var bits := 0
		var x := row.find("w")
		while x >= 0:
			bits |= 1 << x
			x = row.find("w", x + 1)
		mask.append(bits)
	return mask


func paged() -> bool:
	return not _wet.is_empty()


func matches(mask: Array) -> bool:
	return _wet == mask


## 保留验收工具读取全图段数的含义。只按相邻水格的变化计数，不创建几何页。
func size() -> int:
	if not paged():
		return fixed.size()
	if _count < 0:
		_count = 0
		for y in SIZE:
			var row: int = _wet[y]
			var across := row ^ (row >> 1)
			var above: int = row ^ _wet[y - 1] if y > 0 else 0
			for x in SIZE:
				if x < SIZE - 1:
					_count += (across >> x) & 1
				_count += (above >> x) & 1
	return _count


func is_empty() -> bool:
	return size() == 0


## 相交边界外扩 8 像素，不能只查视角内水格；合并时按全图行序而非页序。
func visible(rect: Rect2) -> Array:
	if not paged():
		return fixed
	var result := []
	var bounds := rect.grow(8).intersection(Rect2(0, 0, SIZE * TILE, SIZE * TILE))
	if not bounds.has_area():
		_window = Rect2i()
		_ordered = []
		return result
	var first := Vector2i(floori(bounds.position.x / SPAN), floori(bounds.position.y / SPAN))
	var stop := Vector2i(ceili(bounds.end.x / SPAN), ceili(bounds.end.y / SPAN))
	for bank in _ordered_banks(Rect2i(first, stop - first)):
		if rect.intersects(bank[0]):
			result.append(bank)
	return result


## 只记住上一页窗的行序。相机即使只移半格，仍须用新的实际视口裁剪。
func _ordered_banks(window: Rect2i) -> Array:
	if window == _window:
		return _ordered
	# 换窗先断开对旧岸段的引用，防止整图查询时绕过页淘汰上限。
	_window = Rect2i()
	_ordered = []
	var ordered := []
	for y in range(window.position.y, window.end.y):
		var band := []
		for x in range(window.position.x, window.end.x):
			band.append(_page(Vector2i(x, y)))
		for line in PAGE:
			for page in band:
				ordered.append_array(page[line])
	if window.get_area() <= LIMIT:
		ordered.make_read_only()
		_ordered = ordered
		_window = window
	return ordered


func _page(key: Vector2i) -> Array:
	var rows: Array = _pages.get(key, [])
	if not rows.is_empty():
		_pages.erase(key)
	else:
		rows = _build(key * PAGE)
		if _pages.size() >= LIMIT:
			_pages.erase(_pages.keys()[0])
	_pages[key] = rows
	return rows


## 仅水格拥有岸段，跨页看一格。地图外不算旱地。整条记录不含可变引用。
func _build(origin: Vector2i) -> Array:
	var rows := []
	for y in range(origin.y, origin.y + PAGE):
		var line := []
		var bits: int = (_wet[y] >> origin.x) & 255
		if bits != 0:
			for dx in PAGE:
				if not (bits & (1 << dx)):
					continue
				var cell := Vector2i(origin.x + dx, y)
				for i in NORMALS.size():
					var n: Vector2i = NORMALS[i]
					var p := cell + n
					if p.x < 0 or p.x >= SIZE or p.y < 0 or p.y >= SIZE or (_wet[p.y] & (1 << p.x)):
						continue
					var along := Vector2i(absi(n.y), absi(n.x))
					var start := cell * TILE + n.max(Vector2i.ZERO) * TILE
					var id := (y * SIZE + cell.x) * NORMALS.size() + i
					var bank := [Rect2(start, along * TILE).grow(8), start, n, id]
					bank.make_read_only()
					line.append(bank)
		line.make_read_only()
		rows.append(line)
	rows.make_read_only()
	return rows
