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

var _values := PackedFloat32Array()

## 开局时的污染快照：只有原本脏过的格子才谈得上"恢复"，
## 否则整张地图会一开局就显示成绿地。
var _baseline := PackedFloat32Array()
var _dirty_total := 0.0

## 恢复度的缓存，只在污染变化时重算
var _cached_restoration := 0.0
var _cached_version := -1


func setup(w: int, h: int) -> void:
	width = w
	height = h
	_values.resize(w * h)
	_values.fill(0.0)
	_baseline.resize(w * h)
	_baseline.fill(0.0)
	_dirty_total = 0.0
	_cached_version = -1
	version += 1


## 垃圾投放完毕后调用一次，记录哪些格子是需要被恢复的
func mark_baseline() -> void:
	_baseline = _values.duplicate()
	_dirty_total = 0.0
	for v in _baseline:
		if v > 0.02:
			_dirty_total += v
	_cached_version = -1
	version += 1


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
	return _values[_index(x, y)]


func value_at_world(pos: Vector2) -> float:
	return value_at(int(floor(pos.x)), int(floor(pos.y)))


## 以某点为中心做一次圆形加减，edge 为半径
func stamp(center: Vector2, amount: float, radius: float) -> void:
	var r := int(ceil(radius))
	var cx := int(floor(center.x))
	var cy := int(floor(center.y))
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
			var v := _values[idx] + amount * falloff
			_values[idx] = clampf(v, 0.0, 1.0)
	version += 1


func reduce(center: Vector2, amount: float, radius: float) -> void:
	stamp(center, -absf(amount), radius)


## 全图平均污染
func average() -> float:
	if _values.is_empty():
		return 0.0
	var total := 0.0
	for v in _values:
		total += v
	return total / float(_values.size())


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
	for i in range(_values.size()):
		if _baseline[i] > 0.02:
			remaining += _values[i]
	_cached_restoration = clampf(1.0 - remaining / _dirty_total, 0.0, 1.0)
	return _cached_restoration


## v4 仅记录非零格，保留浮点值，避免反复换区引入舍入误差。
func sparse_values() -> Dictionary:
	var result := {}
	for i in range(_values.size()):
		if _values[i] > 0.0:
			result[str(i)] = _values[i]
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
	_values = restored
	version += 1
	return true


func to_array() -> Array:
	var out: Array = []
	out.resize(_values.size())
	for i in range(_values.size()):
		out[i] = snappedf(_values[i], 0.001)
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
	_baseline.resize(data.size())
	for i in range(data.size()):
		_baseline[i] = clampf(float(data[i]), 0.0, 1.0)
	_dirty_total = 0.0
	for v in _baseline:
		if v > 0.02:
			_dirty_total += v
	_cached_version = -1
	return true


func from_array(data: Array) -> bool:
	if data.size() != width * height:
		return false
	_values.resize(data.size())
	for i in range(data.size()):
		_values[i] = clampf(float(data[i]), 0.0, 1.0)
	version += 1
	return true


## 存档恢复后，按当前垃圾重新标定基线（存档里没有历史基线时用）
func mark_baseline_from_current_wastes(wastes: Dictionary, stamp_value: float, radius: float) -> void:
	for waste_id in wastes.keys():
		var w: Dictionary = wastes[waste_id]
		stamp(w["pos"], stamp_value, radius)
	mark_baseline()


## 供渲染层拿一份副本，避免画面直接引用权威数据
func copy_values() -> PackedFloat32Array:
	return _values.duplicate()


## 基线副本：渲染层据此判断哪些格子"原本是脏的"
func copy_baseline() -> PackedFloat32Array:
	return _baseline.duplicate()
