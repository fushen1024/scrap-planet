class_name WasteIndex
extends RefCounted

## 每个 WorldState 只保存自己的陆地废品索引。实体、数量和预约不属于索引。
## 保留原 4 格细桶的候选顺序；每个 8×8 技术页包含两行两列细桶。
const CELL_SIZE := 4.0
const PAGE_LIMIT := 12

## 冷目录按插入顺序保存本页的编号。反查只记录所属细桶，不缓存物品。
var _members: Dictionary[Vector2i, PackedStringArray] = {}
var _owner: Dictionary[String, Vector2i] = {}
## 热表的前四项是各桶的开尾下标，其后是冷目录中的序号；不跨世界复用。
var _pages: Dictionary[Vector2i, PackedInt32Array] = {}
var _recent: Array[Vector2i] = []


func insert(waste_id: String, pos: Vector2) -> void:
	# 有效配置的 ID 唯一。异常覆盖也须与 WorldState.add_waste 的单一行一致。
	if _owner.has(waste_id):
		remove(waste_id)
	var cell := Vector2i(floori(pos.x / CELL_SIZE), floori(pos.y / CELL_SIZE))
	var page := Vector2i(cell.x >> 1, cell.y >> 1)
	if not _members.has(page):
		_members[page] = PackedStringArray()
	elif _pages.erase(page):
		_recent.erase(page)
	_members[page].append(waste_id)
	_owner[waste_id] = cell


func remove(waste_id: String) -> void:
	if not _owner.has(waste_id):
		return
	var cell := _owner[waste_id]
	_owner.erase(waste_id)
	var page := Vector2i(cell.x >> 1, cell.y >> 1)
	if _pages.erase(page):
		_recent.erase(page)
	var ids := _members[page]
	ids.remove_at(ids.find(waste_id))
	if ids.is_empty():
		_members.erase(page)


func clear() -> void:
	_members.clear()
	_owner.clear()
	_pages.clear()
	_recent.clear()


## 只做粗筛。按原桶的行、列、插入序返回独立数组，本轮取走废品不影响遍历。
func query(center: Vector2, radius: float) -> Array:
	var result: Array = []
	if radius <= 0.0 or _members.is_empty():
		return result
	var min_cx := floori((center.x - radius) / CELL_SIZE)
	var max_cx := floori((center.x + radius) / CELL_SIZE)
	var min_cy := floori((center.y - radius) / CELL_SIZE)
	var max_cy := floori((center.y + radius) / CELL_SIZE)
	for cy in range(min_cy, max_cy + 1):
		for cx in range(min_cx, max_cx + 1):
			var page := Vector2i(cx >> 1, cy >> 1)
			if not _members.has(page):
				continue
			var ids := _members[page]
			if not _pages.has(page):
				_admit(page, ids)
			elif _recent.back() != page:
				_recent.erase(page)
				_recent.append(page)
			var table := _pages[page]
			var bucket := ((cy & 1) << 1) | (cx & 1)
			var start := 4 if bucket == 0 else table[bucket - 1]
			for i in range(start, table[bucket]):
				result.append(ids[table[i]])
	return result


func size() -> int:
	return _owner.size()


## 两遍稳定分桶，只读本页 n 个编号，分配 4+n 个整数。淘汰只释放细桶。
func _admit(page: Vector2i, ids: PackedStringArray) -> void:
	if _recent.size() == PAGE_LIMIT:
		_pages.erase(_recent.pop_front())
	var table := PackedInt32Array()
	table.resize(4 + ids.size())
	for id in ids:
		var cell := _owner[id]
		table[((cell.y & 1) << 1) | (cell.x & 1)] += 1
	table[0] += 4
	for i in range(1, 4):
		table[i] += table[i - 1]
	var cursor := Vector4i(4, table[0], table[1], table[2])
	for i in ids.size():
		var cell := _owner[ids[i]]
		var bucket := ((cell.y & 1) << 1) | (cell.x & 1)
		table[cursor[bucket]] = i
		cursor[bucket] += 1
	_pages[page] = table
	_recent.append(page)
