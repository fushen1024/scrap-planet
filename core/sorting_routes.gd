extends RefCounted

## G07 首区实体分拣。入口与线路仅取当前地形和已落位端点，不读写货量、资金或选中状态。
const A := preload("res://data/automation_rules.gd")
const Sites := preload("res://core/refinery_sites.gd")
# 与 TestMap.find_path 的同长择路方向一致，保留原本合法的线路和价款。
const DIRECTIONS := [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.DOWN, Vector2i.UP]
const Water := preload("res://systems/world/waterways.gd")
const RANGE := 1.8
# Godot 的 Vector2 为单精度；在 64 格边界内，格心加 1.8 后相减可能略大于 1.8。
const POSITION_EPSILON := 0.000004
const HALF := Vector2(0.5, 0.5)
const NORMAL := "facility_starter"


static func _land_cell(home, map: TestMap, cell: Vector2i) -> bool:
	# 禁止利用机器人浮航、干渠或仅为过界放开的最外层；不向负横坐标水面伸线。
	return cell.x > 0 and cell.x < map.width - 1 and cell.y > 0 and cell.y < map.height - 1 \
		and not map.is_cell_blocked(cell) and home.water.terrain(cell) == Water.LAND \
		and home.water.rows[cell.y][cell.x] not in ["~", "="]


static func _land(home, map: TestMap, pos: Vector2) -> bool:
	return pos.is_finite() and Rect2(0, 0, map.width, map.height).has_point(pos) \
		and _land_cell(home, map, Vector2i(pos.floor()))


## 原图障碍和当前地图的限制同时生效。在搜索时排除禁走格，不因一条穿水捷径而错过绕行。
static func _path(home, map: TestMap, start: Vector2i, end: Vector2i) -> Array:
	var original := Sites.terrain(home)
	if start == end or original.is_cell_blocked(start) or original.is_cell_blocked(end):
		return []
	var queue: Array[Vector2i] = [start]
	var parent := {start: start}
	var head := 0
	while head < queue.size() and not parent.has(end):
		var cell := queue[head]
		head += 1
		for dir in DIRECTIONS:
			var next: Vector2i = cell + dir
			if parent.has(next) or not _land_cell(home, map, next) or original.is_cell_blocked(next):
				continue
			parent[next] = cell
			queue.append(next)
	if not parent.has(end):
		return []
	var path := []
	var cursor := end
	while cursor != start:
		path.append(Vector2(cursor) + HALF)
		cursor = parent[cursor]
	path.append(Vector2(start) + HALF)
	path.reverse()
	return path


static func _depot(home, map: TestMap, index: Variant) -> Vector2:
	if home == null or map == null or home.level_id != 1 or home.map_id != "level_1" or not home.water.active \
			or map.width != Water.Roads.SIZE or map.height != Water.Roads.SIZE or home.water.rows.size() != map.height \
			or not index is int or index < 0 or index >= A.MAX_DEPOTS or index >= home.logistics.depots.size():
		return Vector2.INF
	var depot: Dictionary = home.logistics.depots[index]
	if is_same(depot.get("draining"), true):
		return Vector2.INF
	var pos: Vector2 = depot.pos
	return pos if _land(home, map, pos) and pos == pos.floor() + HALF else Vector2.INF


static func route(home, map: TestMap, source: Variant, index: Variant) -> Dictionary:
	var dest := _depot(home, map, index)
	if not dest.is_finite() or not source is String or source not in ["normal", "wet"]:
		return {}
	var id := NORMAL if source == "normal" else Water.WET
	var site: Dictionary = home.get_facility(id)
	if site.get("id") != id or not site.get("pos") is Vector2:
		return {}
	var origin: Vector2 = site.pos
	if (source == "wet" and origin != Water.SHORE) or not _land(home, map, origin) or origin.floor() + HALF != origin:
		return {}
	var path := _path(home, map, Vector2i(origin), Vector2i(dest))
	if path.size() < 2:
		return {}
	var n := path.size() - 1
	return {"from": origin, "to": dest, "path": path, "length": n,
		"price": n * A.PRICE_PER_CELL, "ticks": n * A.TICKS_PER_CELL}


static func can_collect(home, map: TestMap, index: Variant) -> bool:
	var dest := _depot(home, map, index)
	if not dest.is_finite():
		return false
	var pos: Vector2 = home.robot.pos
	if not _land(home, map, pos) or pos.distance_to(dest) > RANGE + POSITION_EPSILON \
			or not map.can_stand(pos, home.robot.radius) \
			or not map.clear_segment(pos, dest):
		return false
	# 只对近场短线复核陆地。机器人即使装了潜水模块也不能隔水或穿墙取货。
	var steps := maxi(1, ceili(pos.distance_to(dest) * 8))
	for i in range(1, steps):
		var next := pos.lerp(dest, float(i) / steps)
		if not _land(home, map, next) or not map.can_stand(next, home.robot.radius):
			return false
	return true
