class_name PollutionField
extends RefCounted

## 每格地面的污染值（0 = 干净，1 = 最脏）。
## 垃圾会向周围渗染；垃圾被清走时污染下降，地面随之下沉到"恢复中"和"已恢复"的瓦片。
## 这是玩家劳动的唯一可见证据，所以必须是权威状态的一部分，不能由画面自行推算。

const FULL_DIRTY := 0.62      # 高于此值用脏瓦片
const RECOVERING := 0.18      # 低于此值开始显露出恢复
const CLEAN := 0.04           # 低于此值算干净

var width: int = 64
var height: int = 64
var version: int = 0

## 非标准图、以及定标前的装配缓冲。正式 64² 地图在 mark_baseline 时将它转交基线。
var _values := PackedFloat32Array()

## 开局时的污染快照：只有原本脏过的格子才谈得上"恢复"，
## 否则整张地图会一开局就显示成绿地。
var _baseline := PackedFloat32Array()
var _dirty_total := 0.0

## 恢复度的缓存，只在污染变化时重算
var _cached_restoration := 0.0
var _cached_version := -1


## 技术页不属于生态区或存档。视图失效记录独立于权威现值。
const PAGE_SHIFT := 3
const PAGE_SIZE := 1 << PAGE_SHIFT
const SAMPLE_STRIDE := PAGE_SIZE + 2
var _page_versions: Dictionary[Vector2i, int] = {}
var _reset_version := 0

## 64² 地图的线性下标由四个 3 位分段组成：[页行][页内行][页列][页内列]。
## 页号取第 1/3 段，页内下标取第 2/4 段。空表表示仍在装配或使用非标准图。
## 空页沿用基线，或由 _zero 标记全零；混合页保存绝对值，不能随视图淘汰。
const SIDE := 64
const BLOCK_CELLS := PAGE_SIZE * PAGE_SIZE
const SUB_MASK := PAGE_SIZE - 1
const ROW_MASK := SUB_MASK << PAGE_SHIFT
var _changes: Array[PackedFloat32Array] = []
var _zero := PackedByteArray()
var _different := PackedByteArray()
var _rounded := PackedFloat32Array([0.0])
## 每行一字节：哪些 8 格片段含脏格。行首精确前缀允许跳过未改的整行。
## 不作浮点值的差量加减或分块求和，改变行序会使恢复阈值发生偏差。
var _dirty_spans := PackedByteArray()
var _full_rows := PackedByteArray()
var _prefix := PackedFloat64Array()
var _first_changed := 0


func _open_page(key: int) -> void:
	var page := PackedFloat32Array()
	page.resize(BLOCK_CELLS)
	var origin := (key >> PAGE_SHIFT) * PAGE_SIZE * SIDE + (key % PAGE_SIZE) * PAGE_SIZE
	var zero := _zero[key] != 0
	var diff := 0
	for row in PAGE_SIZE:
		for x in PAGE_SIZE:
			var base := _baseline[origin + x]
			if not zero:
				page[row * PAGE_SIZE + x] = base
			elif base != 0.0:
				diff += 1
		origin += SIDE
	_changes[key] = page
	_different[key] = diff
	_zero[key] = 0


## 仅在真实 Float32 写入发生时分配页。变回基线或全零后直接折回标记。
func _write(index: int, value: float) -> bool:
	var key := ((index >> 6) & ROW_MASK) | ((index >> PAGE_SHIFT) & SUB_MASK)
	var offset := ((index >> PAGE_SHIFT) & ROW_MASK) | (index & SUB_MASK)
	var base := _baseline[index]
	var old := base if not _zero[key] else 0.0
	if not _changes[key].is_empty():
		old = _changes[key][offset]
	_rounded[0] = clampf(old + value, 0.0, 1.0)
	var next := _rounded[0]
	if next == old:
		return false
	if _changes[key].is_empty():
		_open_page(key)
	_changes[key][offset] = next
	if next == base:
		_different[key] -= 1
	elif old == base:
		_different[key] += 1
	if _different[key] == 0:
		_changes[key] = PackedFloat32Array()
	elif next == 0.0 and _changes[key].count(0.0) == BLOCK_CELLS:
		_changes[key] = PackedFloat32Array()
		_zero[key] = 1
	return true


func _read(index: int) -> float:
	if _changes.is_empty():
		return _values[index]
	var key := ((index >> 6) & ROW_MASK) | ((index >> PAGE_SHIFT) & SUB_MASK)
	if _changes[key].is_empty():
		return _baseline[index] if not _zero[key] else 0.0
	return _changes[key][((index >> PAGE_SHIFT) & ROW_MASK) | (index & SUB_MASK)]


func _clear_changes() -> void:
	_changes.clear()
	_zero.clear()
	_different.clear()
	_dirty_spans.clear()
	_full_rows.clear()
	_prefix.clear()


func _begin_pages() -> void:
	_values = PackedFloat32Array()
	_clear_changes()
	_changes.resize(BLOCK_CELLS)
	_zero.resize(BLOCK_CELLS)
	_zero.fill(0)
	_different.resize(BLOCK_CELLS)
	_different.fill(0)


## 显式导入允许一次性缓冲；校验完毕后才将绝对值分类，不将缺键误解为基线。
func _install(values: PackedFloat32Array) -> void:
	if _changes.is_empty():
		_values = values
		return
	for key in SIDE:
		var origin := (key >> PAGE_SHIFT) * PAGE_SIZE * SIDE + (key % PAGE_SIZE) * PAGE_SIZE
		var diff := 0
		var empty := true
		for row in PAGE_SIZE:
			for x in PAGE_SIZE:
				var index := origin + row * SIDE + x
				if values[index] != _baseline[index]:
					diff += 1
				if values[index] != 0.0:
					empty = false
		var page := PackedFloat32Array()
		if diff != 0 and not empty:
			for row in PAGE_SIZE:
				var start := origin + row * SIDE
				page.append_array(values.slice(start, start + PAGE_SIZE))
		_changes[key] = page
		_different[key] = diff
		_zero[key] = int(empty and diff != 0)


func _measure_baseline() -> void:
	_dirty_total = 0.0
	if not _changes.is_empty():
		_dirty_spans.resize(SIDE)
		_dirty_spans.fill(0)
		_full_rows.resize(SIDE)
		_full_rows.fill(1)
		_prefix.resize(SIDE + 1)
		_prefix[0] = 0.0
	for i in _baseline.size():
		if _baseline[i] > 0.02:
			_dirty_total += _baseline[i]
			if not _changes.is_empty():
				_dirty_spans[i >> 6] |= 1 << ((i >> PAGE_SHIFT) & SUB_MASK)
		elif not _changes.is_empty():
			_full_rows[i >> 6] = 0
	_cached_version = -1
	version += 1
	_reset_pages()


func _reset_pages() -> void:
	_first_changed = 0
	_reset_version = version
	_page_versions.clear()


func _dirty_rect(x0: int, y0: int, x1: int, y1: int) -> void:
	for py in range(maxi(0, y0) >> PAGE_SHIFT, (mini(height - 1, y1) >> PAGE_SHIFT) + 1):
		for px in range(maxi(0, x0) >> PAGE_SHIFT, (mini(width - 1, x1) >> PAGE_SHIFT) + 1):
			_page_versions[Vector2i(px, py)] = version


## 最后一次失效版本按页记录，读取不清除。主视图与预览视图可以独立补读。
func page_updates(source: int, since: int) -> Dictionary:
	var current := get_instance_id()
	if source == current and since == version:
		return {}
	var full := source != current or since < _reset_version or since > version
	var dirty: Array[Vector2i] = []
	if not full:
		for key in _page_versions:
			if _page_versions[key] > since:
				dirty.append(key)
	return {"source": current, "version": version, "full": full, "dirty": dirty}


## 每页复制内部基线及带 1 格晕圈的原始样本。平滑和贴图选择仍由视图负责。
func copy_page(key: Vector2i) -> Dictionary:
	if key.x < 0 or key.y < 0 or key.x > ((width - 1) >> PAGE_SHIFT) or key.y > ((height - 1) >> PAGE_SHIFT) \
			or _baseline.size() != width * height or (_changes.is_empty() and _values.size() != _baseline.size()):
		return {}
	var samples := PackedFloat32Array()
	var base := PackedFloat32Array()
	samples.resize(SAMPLE_STRIDE * SAMPLE_STRIDE)
	base.resize(PAGE_SIZE * PAGE_SIZE)
	var origin := key * PAGE_SIZE
	if not _changes.is_empty():
		var id := key.y * PAGE_SIZE + key.x
		var page := _changes[id]
		var start := origin.y * SIDE + origin.x
		for y in PAGE_SIZE:
			var dest := (y + 1) * SAMPLE_STRIDE + 1
			for x in PAGE_SIZE:
				base[y * PAGE_SIZE + x] = _baseline[start + x]
			if not page.is_empty():
				for x in PAGE_SIZE:
					samples[dest + x] = page[y * PAGE_SIZE + x]
			elif not _zero[id]:
				for x in PAGE_SIZE:
					samples[dest + x] = _baseline[start + x]
			if start > 0:
				samples[dest - 1] = _read(start - 1)
			if start + PAGE_SIZE < _baseline.size():
				samples[dest + PAGE_SIZE] = _read(start + PAGE_SIZE)
			start += SIDE
		for dy in [-1, PAGE_SIZE]:
			start = (origin.y + dy) * SIDE + origin.x - 1
			for x in SAMPLE_STRIDE:
				if start + x >= 0 and start + x < _baseline.size():
					samples[(dy + 1) * SAMPLE_STRIDE + x] = _read(start + x)
		return {"samples": samples, "baseline": base}
	for dy in range(-1, PAGE_SIZE + 1):
		var y := origin.y + dy
		for dx in range(-1, PAGE_SIZE + 1):
			var x := origin.x + dx
			var index := y * width + x
			# 沿用旧渲染器对线性下标的裁剪；左右端的晕圈可能取相邻行。
			if x <= width and index >= 0 and index < _values.size():
				samples[(dy + 1) * SAMPLE_STRIDE + dx + 1] = _values[index]
			if dx >= 0 and dy >= 0 and dx < PAGE_SIZE and dy < PAGE_SIZE and x < width and y < height:
				base[dy * PAGE_SIZE + dx] = _baseline[index]
	return {"samples": samples, "baseline": base}


func setup(w: int, h: int) -> void:
	width = w
	height = h
	_clear_changes()
	_values.resize(w * h)
	_values.fill(0.0)
	_baseline.resize(w * h)
	_baseline.fill(0.0)
	_dirty_total = 0.0
	_cached_version = -1
	version += 1
	_reset_pages()


## 垃圾投放完毕后调用一次，记录哪些格子是需要被恢复的
func mark_baseline() -> void:
	if width == SIDE and height == SIDE:
		_baseline = _values if _changes.is_empty() else _flatten()
		_begin_pages()
	else:
		_baseline = _values.duplicate()
	_measure_baseline()


func baseline_at(x: int, y: int) -> float:
	if not in_bounds(x, y):
		return 0.0
	return _baseline[_index(x, y)]


func _index(x: int, y: int) -> int:
	return y * width + x


func in_bounds(x: int, y: int) -> bool:
	return x >= 0 && y >= 0 && x < width && y < height


func value_at(x: int, y: int) -> float:
	if not in_bounds(x, y):
		return 0.0
	return _read(_index(x, y))


func value_at_world(pos: Vector2) -> float:
	return value_at(int(floor(pos.x)), int(floor(pos.y)))


## 以某点为中心做一次圆形加减，edge 为半径
func stamp(center: Vector2, amount: float, radius: float) -> void:
	var r := int(ceil(radius))
	var cx := int(floor(center.x))
	var cy := int(floor(center.y))
	var x0 := width
	var y0 := height
	var x1 := -1
	var y1 := -1
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var x := cx + dx
			var y := cy + dy
			if not in_bounds(x, y):
				continue
			var d := Vector2(float(dx), float(dy)).length()
			if d > radius:
				continue
			# 中心最强，边缘衰减
			var falloff := 1.0 - (d / maxf(radius, 0.001)) * 0.7
			var idx := _index(x, y)
			var changed := false
			if _changes.is_empty():
				var before := _values[idx]
				_values[idx] = clampf(before + amount * falloff, 0.0, 1.0)
				changed = _values[idx] != before
			else:
				changed = _write(idx, amount * falloff)
			if changed:
				x0 = mini(x0, x)
				y0 = mini(y0, y)
				x1 = maxi(x1, x)
				y1 = maxi(y1, y)
	version += 1
	if x0 > x1:
		return
	_first_changed = mini(_first_changed, y0)
	# 受 3×3 核影响的输出页。左端数据也曾被上一行右端采样，反之亦然。
	_dirty_rect(x0 - 1, y0 - 1, x1 + 1, y1 + 1)
	if x0 == 0:
		_dirty_rect(width - 1, y0 - 2, width - 1, y1)
	if x1 == width - 1:
		_dirty_rect(0, y0, 0, y1 + 2)


func reduce(center: Vector2, amount: float, radius: float) -> void:
	stamp(center, -absf(amount), radius)


## 全图平均污染
func average() -> float:
	var total := 0.0
	if _changes.is_empty():
		if _values.is_empty():
			return 0.0
		for v in _values:
			total += v
		return total / float(_values.size())
	for start in range(0, _baseline.size(), PAGE_SIZE):
		var key := ((start >> 6) & ROW_MASK) | ((start >> PAGE_SHIFT) & SUB_MASK)
		if _zero[key]:
			continue
		var row := _changes[key]
		var offset := (start >> PAGE_SHIFT) & ROW_MASK
		if row.is_empty():
			row = _baseline
			offset = start
		for x in PAGE_SIZE:
			total += row[offset + x]
	return total / float(_baseline.size())


## 恢复度：只在"开局脏过"的格子上计算，
## 且用 剩余污染 / 初始污染 的比值，避免未脏过的格子稀释进度。
func restoration() -> float:
	if _cached_version == version:
		return _cached_restoration
	_cached_version = version
	if _dirty_total <= 0.0:
		_cached_restoration = 0.0
		return 0.0
	var remaining := 0.0
	if _changes.is_empty():
		for i in range(_values.size()):
			if _baseline[i] > 0.02:
				remaining += _values[i]
	else:
		remaining = _prefix[_first_changed]
		for y in range(_first_changed, SIDE):
			var mask := _dirty_spans[y]
			for px in PAGE_SIZE:
				var key := (y & ROW_MASK) + px
				if not (mask & (1 << px)) or _zero[key]:
					continue
				var start := y * SIDE + px * PAGE_SIZE
				var row := _changes[key]
				var offset := (y & SUB_MASK) * PAGE_SIZE
				if row.is_empty():
					row = _baseline
					offset = start
				if _full_rows[y]:
					for x in PAGE_SIZE:
						remaining += row[offset + x]
				else:
					for x in PAGE_SIZE:
						if _baseline[start + x] > 0.02:
							remaining += row[offset + x]
			_prefix[y + 1] = remaining
		_first_changed = SIDE
	_cached_restoration = clampf(1.0 - remaining / _dirty_total, 0.0, 1.0)
	return _cached_restoration


## v4 仅记录非零格，保留浮点值，避免反复换区引入舍入误差。
func sparse_values() -> Dictionary:
	var result := {}
	if _changes.is_empty():
		for i in range(_values.size()):
			if _values[i] > 0.0:
				result[str(i)] = _values[i]
		return result
	for start in range(0, _baseline.size(), PAGE_SIZE):
		var key := ((start >> 6) & ROW_MASK) | ((start >> PAGE_SHIFT) & SUB_MASK)
		if _zero[key]:
			continue
		var row := _changes[key]
		var offset := (start >> PAGE_SHIFT) & ROW_MASK
		if row.is_empty():
			row = _baseline
			offset = start
		for x in PAGE_SIZE:
			if row[offset + x] > 0.0:
				result[str(start + x)] = row[offset + x]
	return result


func restore_sparse(values: Dictionary) -> bool:
	var restored := PackedFloat32Array()
	restored.resize(width * height)
	for key in values:
		if not key is String or not key.is_valid_int():
			return false
		var index := int(key)
		var value = values[key]
		if index < 0 or index >= restored.size() or str(index) != key:
			return false
		if not (value is int or value is float) or not is_finite(value) or value <= 0 or value > 1:
			return false
		restored[index] = value
	_install(restored)
	version += 1
	_reset_pages()
	return true


func to_array() -> Array:
	var out: Array = []
	out.resize(_values.size() if _changes.is_empty() else _baseline.size())
	for i in out.size():
		out[i] = snappedf(_read(i), 0.001)
	return out


## 基线也要进存档，否则恢复后"该恢复多少"的分母就没了
func to_baseline_array() -> Array:
	var out: Array = []
	out.resize(_baseline.size())
	for i in range(_baseline.size()):
		out[i] = snappedf(_baseline[i], 0.001)
	return out


func set_baseline_from_array(data: Array) -> bool:
	if data.size() != width * height:
		return false
	var current := _flatten() if not _changes.is_empty() else _values
	_baseline.resize(data.size())
	for i in range(data.size()):
		_baseline[i] = clampf(float(data[i]), 0.0, 1.0)
	if width == SIDE and height == SIDE and current.size() == data.size():
		if _changes.is_empty():
			_begin_pages()
		_install(current)
	_measure_baseline()
	return true


func from_array(data: Array) -> bool:
	if data.size() != width * height:
		return false
	var restored := PackedFloat32Array()
	restored.resize(data.size())
	for i in range(data.size()):
		restored[i] = clampf(float(data[i]), 0.0, 1.0)
	_install(restored)
	version += 1
	_reset_pages()
	return true


## 存档恢复后，按当前垃圾重新标定基线（存档里没有历史基线时用）
func mark_baseline_from_current_wastes(wastes: Dictionary, stamp_value: float, radius: float) -> void:
	for waste_id in wastes.keys():
		var w: Dictionary = wastes[waste_id]
		stamp(w["pos"], stamp_value, radius)
	mark_baseline()


## 仅供显式整图查询或重标基线。视图、采集、生态和稀疏出档不拼回整图。
func _flatten() -> PackedFloat32Array:
	var out := _baseline.duplicate()
	for key in SIDE:
		var page := _changes[key]
		if page.is_empty() and not _zero[key]:
			continue
		var start := (key >> PAGE_SHIFT) * PAGE_SIZE * SIDE + (key % PAGE_SIZE) * PAGE_SIZE
		for row in PAGE_SIZE:
			for x in PAGE_SIZE:
				out[start + x] = 0.0 if page.is_empty() else page[row * PAGE_SIZE + x]
			start += SIDE
	return out


## 供渲染层拿一份副本，避免画面直接引用权威数据
func copy_values() -> PackedFloat32Array:
	return _values.duplicate() if _changes.is_empty() else _flatten()


## 基线副本：渲染层据此判断哪些格子"原本是脏的"
func copy_baseline() -> PackedFloat32Array:
	return _baseline.duplicate()
