class_name TestMap
extends RefCounted

## V0.1 使用的 64×64 固定测试图。
## 只负责"哪一格能不能走"，不做渲染。权威碰撞规则只有这一份。

var width: int = 64
var height: int = 64

## 被阻挡的格：(x, y) 组成的字典，键为 "x:y"
var _blocked: Dictionary = {}


func setup(w: int, h: int, blocked_cells: Array) -> void:
	width = w
	height = h
	_blocked.clear()
	for cell in blocked_cells:
		if cell is Array and cell.size() >= 2:
			_blocked["%d:%d" % [int(cell[0]), int(cell[1])]] = true
		elif cell is Dictionary:
			_blocked["%d:%d" % [int(cell.get("x", 0)), int(cell.get("y", 0))]] = true


func is_cell_blocked(cell: Vector2i) -> bool:
	return _blocked.has("%d:%d" % [cell.x, cell.y])


func is_point_walkable(pos: Vector2) -> bool:
	if pos.x < 0.0 or pos.y < 0.0 or pos.x >= float(width) or pos.y >= float(height):
		return false
	return not is_cell_blocked(Vector2i(int(floor(pos.x)), int(floor(pos.y))))


## 圆形实体能否站在这个位置：检查包围盒四角
func can_stand(pos: Vector2, radius: float) -> bool:
	if pos.x - radius < 0.0 or pos.y - radius < 0.0:
		return false
	if pos.x + radius >= float(width) or pos.y + radius >= float(height):
		return false
	var corners := [
		pos + Vector2(-radius, -radius),
		pos + Vector2(radius, -radius),
		pos + Vector2(-radius, radius),
		pos + Vector2(radius, radius),
	]
	for c in corners:
		if not is_point_walkable(c):
			return false
	return true


func total_cells() -> int:
	return width * height


## 四邻域广度优先寻路，返回从起点到终点的格子序列（含终点，不含起点）。
## 地图只有 64x64，BFS 足够快，也不需要估值函数调参。
func find_path(from_cell: Vector2i, to_cell: Vector2i, smooth := true) -> Array:
	var result: Array = []
	if from_cell == to_cell:
		return result
	if is_cell_blocked(to_cell) or not _in_bounds(to_cell):
		return result

	var key := func(c: Vector2i) -> int: return c.y * width + c.x
	var came_from: Dictionary = {}
	var visited: Dictionary = {}
	var queue: Array = [from_cell]
	visited[key.call(from_cell)] = true

	var dirs := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	var found := false

	while not queue.is_empty() and not found:
		var cur: Vector2i = queue.pop_front()
		for d in dirs:
			var nxt: Vector2i = cur + d
			if not _in_bounds(nxt) or is_cell_blocked(nxt):
				continue
			var nk: int = key.call(nxt)
			if visited.has(nk):
				continue
			visited[nk] = true
			came_from[nk] = cur
			if nxt == to_cell:
				found = true
				break
			queue.append(nxt)

	if not found:
		return result

	# 回溯
	var node: Vector2i = to_cell
	while node != from_cell:
		result.push_front(node)
		var nk2: int = key.call(node)
		if not came_from.has(nk2):
			return []
		node = came_from[nk2]
	return _smooth_path(from_cell, result) if smooth else result


## 路径拉直：BFS 出来的是一条横一段竖一段的直角折线，看着很机械。
## 这里做"拉绳"处理——只要两点之间直线可走，就把中间那些拐点全删掉。
func _smooth_path(from_cell: Vector2i, path: Array) -> Array:
	if path.size() <= 2:
		return path
	var smoothed: Array = []
	var anchor := from_cell
	var i := 0
	while i < path.size():
		# 从最远处往回找第一个能直连的点
		var chosen := i
		for j in range(path.size() - 1, i - 1, -1):
			if _line_clear(anchor, path[j]):
				chosen = j
				break
		smoothed.append(path[chosen])
		anchor = path[chosen]
		i = chosen + 1
	return smoothed


## Bresenham 式的直线可走判定
func _line_clear(a: Vector2i, b: Vector2i) -> bool:
	var dx: int = absi(b.x - a.x)
	var dy: int = absi(b.y - a.y)
	var sx: int = 1 if a.x < b.x else -1
	var sy: int = 1 if a.y < b.y else -1
	var err: int = dx - dy
	var cur := a
	var guard := 0
	while guard < 256:
		guard += 1
		if is_cell_blocked(cur):
			return false
		if cur == b:
			return true
		var e2: int = err * 2
		if e2 > -dy:
			err -= dy
			cur.x += sx
		if e2 < dx:
			err += dx
			cur.y += sy
	return false


func _in_bounds(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < width and cell.y < height


## 按处理场所在的四邻域连通分量筛选目标，避免每帧对每件废品重复寻路。
func reachable_from(start: Vector2i) -> Dictionary:
	var seen := {}
	if is_cell_blocked(start) or not _in_bounds(start):
		return seen
	seen[start] = true
	var queue := [start]
	var index := 0
	while index < queue.size():
		var cell: Vector2i = queue[index]
		index += 1
		for offset in [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]:
			var neighbor: Vector2i = cell + offset
			if not seen.has(neighbor) and _in_bounds(neighbor) and not is_cell_blocked(neighbor):
				seen[neighbor] = true
				queue.append(neighbor)
	return seen


func clear_segment(a: Vector2, b: Vector2) -> bool:
	var samples := maxi(1, ceili(a.distance_to(b) * 8))
	for i in range(samples + 1):
		if not is_point_walkable(a.lerp(b, float(i) / samples)):
			return false
	return true
