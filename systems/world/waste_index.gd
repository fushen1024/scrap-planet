class_name WasteIndex
extends RefCounted

## 垃圾的空间哈希索引。按网格分桶，避免每次吸附都全表扫描。
## 只存 id 与位置，位置变动频率很低（垃圾是静态的），因此不需要重排。

const CELL_SIZE := 4.0

## cell_key(String) -> Array[String]
var _buckets: Dictionary = {}
## waste_id -> 所属 cell_key，删除时用
var _owner: Dictionary = {}


func _cell_key(pos: Vector2) -> String:
	var cx := int(floor(pos.x / CELL_SIZE))
	var cy := int(floor(pos.y / CELL_SIZE))
	return "%d:%d" % [cx, cy]


func insert(waste_id: String, pos: Vector2) -> void:
	var key := _cell_key(pos)
	if not _buckets.has(key):
		_buckets[key] = []
	_buckets[key].append(waste_id)
	_owner[waste_id] = key


func remove(waste_id: String) -> void:
	if not _owner.has(waste_id):
		return
	var key: String = _owner[waste_id]
	_owner.erase(waste_id)
	if not _buckets.has(key):
		return
	var bucket: Array = _buckets[key]
	var idx := bucket.find(waste_id)
	if idx >= 0:
		bucket.remove_at(idx)
	if bucket.is_empty():
		_buckets.erase(key)


func clear() -> void:
	_buckets.clear()
	_owner.clear()


## 返回圆形范围内所有 waste_id（未排序，排序由调用方负责）
func query(center: Vector2, radius: float) -> Array:
	var result: Array = []
	if radius <= 0.0:
		return result

	var min_cx := int(floor((center.x - radius) / CELL_SIZE))
	var max_cx := int(floor((center.x + radius) / CELL_SIZE))
	var min_cy := int(floor((center.y - radius) / CELL_SIZE))
	var max_cy := int(floor((center.y + radius) / CELL_SIZE))
	var r2 := radius * radius

	for cy in range(min_cy, max_cy + 1):
		for cx in range(min_cx, max_cx + 1):
			var key := "%d:%d" % [cx, cy]
			if not _buckets.has(key):
				continue
			for waste_id in _buckets[key]:
				result.append(waste_id)
	return result


func size() -> int:
	return _owner.size()
