extends RefCounted

## 派工期间只有此账持有机器。区域队列只在到站交接通过之后重新持有 ID。
const SCHEMA := 44
const MAX_TRIPS := 8
const MAX_ROUTE_CELLS := 2049
const NATIVE_SIZE := 64
const DISTRICTS := 20
const RADIUS := 0.4
const Coordinates := preload("res://systems/world/world_coordinates.gd")
const Rules := preload("res://data/collection_rules.gd")
const Auto := preload("res://data/automation_rules.gd")
const Land := preload("res://systems/world/west_pages.gd")
const KEYS := ["id", "source", "target", "grade", "capacity", "paused", "zones",
	"target_x", "target_y", "start_x", "start_y", "cells", "cursor", "offset", "blocked"]
var _trips := {}
var _last_tick := -1


func bind_tick(tick: int) -> void:
	_last_tick = tick


func contains(id: String) -> bool:
	return _trips.has(id)


func count() -> int:
	return _trips.size()


func _ids() -> Array:
	var ids := _trips.keys()
	ids.sort()
	return ids


func needed() -> Array:
	var keys := {}
	for row in _trips.values():
		keys[str(row.target)] = true
	var ids := keys.keys()
	ids.sort_custom(func(a, b): return int(a) < int(b))
	return ids


func snapshot() -> Array:
	var rows := []
	for id in _ids():
		rows.append(_trips[id].duplicate(true))
	return rows


static func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and value >= low and value <= high and int(value) == value


static func _number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))


static func _point(x: Variant, y: Variant) -> bool:
	return _number(x) and _number(y) and x >= RADIUS and y >= RADIUS \
		and x < NATIVE_SIZE - RADIUS and y < NATIVE_SIZE - RADIUS


static func _cell(index: int, size: Vector2i) -> Vector2i:
	return Vector2i(index % size.x, index / size.x)


static func _waypoint(row: Dictionary, idx: int, size: Vector2i) -> Vector2:
	var cells: Array = row.cells
	if idx == 0:
		return Vector2(_cell(cells.front(), size)) + Vector2(fposmod(row.start_x, 1.0), fposmod(row.start_y, 1.0))
	if idx > cells.size():
		return Vector2(_cell(cells.back(), size)) + Vector2(fposmod(row.target_x, 1.0), fposmod(row.target_y, 1.0))
	return Vector2(_cell(cells[idx - 1], size)) + Vector2.ONE * 0.5


static func _delta(from: Vector2, to: Vector2, size: Vector2i) -> Vector2:
	var diff := to - from
	if diff.x > size.x * 0.5:
		diff.x -= size.x
	elif diff.x < size.x * -0.5:
		diff.x += size.x
	return diff


static func _row(raw: Variant, size: Vector2i) -> Dictionary:
	if not raw is Dictionary or size.x < 3 or size.y < 1:
		return {}
	# 未发布的 v44 旧行恰有 15 键，不带标志时保留原半径；新整区行必须显式为 true。
	var whole := is_same(raw.get("whole_region"), true)
	if raw.size() != KEYS.size() + int(whole):
		return {}
	for key in raw:
		if not key is String or (key not in KEYS and not (whole and key == "whole_region")):
			return {}
	var id = raw.id
	if not id is String or not id.begins_with("dev_") or id.length() <= 4 or id.length() > 120 \
			or not _integer(raw.source, 1, DISTRICTS) or not _integer(raw.target, 1, DISTRICTS) \
			or raw.source == raw.target or not _integer(raw.grade, 0, Auto.SPEED.size() - 1) \
			or not _integer(raw.capacity, 1, 64) \
			or raw.capacity != Rules.RECIPES[Rules.RECIPE_SWEEPER].capacity + int(raw.grade) \
			or not raw.paused is bool or not raw.blocked is bool \
			or not _point(raw.start_x, raw.start_y) or not _point(raw.target_x, raw.target_y) \
			or not raw.zones is Dictionary or raw.zones.size() > DISTRICTS:
		return {}
	var row := {
		"id": id, "source": int(raw.source), "target": int(raw.target), "grade": int(raw.grade),
		"capacity": int(raw.capacity), "paused": raw.paused, "zones": {},
		"start_x": float(raw.start_x), "start_y": float(raw.start_y),
		"target_x": float(raw.target_x), "target_y": float(raw.target_y),
		"cells": [], "cursor": 0, "offset": 0.0, "blocked": raw.blocked,
	}
	if whole:
		row["whole_region"] = true
	for key in raw.zones:
		if not key is String or not key.is_valid_int() or str(int(key)) != key or not _integer(int(key), 1, DISTRICTS):
			return {}
		var z = raw.zones[key]
		if not z is Dictionary or z.size() != 2 or not _number(z.get("x")) or not _number(z.get("y")) \
				or z.x < 0.0 or z.x >= NATIVE_SIZE or z.y < 0.0 or z.y >= NATIVE_SIZE:
			return {}
		for k in z:
			if not k is String or k not in ["x", "y"]:
				return {}
		row.zones[key] = {"x": float(z.x), "y": float(z.y)}
	if not raw.cells is Array or raw.cells.size() < 2 or raw.cells.size() > MAX_ROUTE_CELLS:
		return {}
	var seen := {}
	var last := Vector2i.ZERO
	for index in raw.cells:
		if not _integer(index, 0, size.x * size.y - 1) or seen.has(int(index)):
			return {}
		var cell := _cell(int(index), size)
		if not seen.is_empty() and absi(cell.y - last.y) + absi(Coordinates.delta_x(last.x, cell.x, size.x)) != 1:
			return {}
		seen[int(index)] = true
		row.cells.append(int(index))
		last = cell
	var end: int = raw.cells.size() + 1
	if not _integer(raw.cursor, 0, end) or not _number(raw.offset) or raw.offset < 0.0:
		return {}
	row.cursor = int(raw.cursor)
	row.offset = float(raw.offset)
	if row.cursor == end:
		return row if row.blocked and row.offset == 0.0 else {}
	if row.blocked:
		return {}
	var gap := _delta(_waypoint(row, row.cursor, size), _waypoint(row, row.cursor + 1, size), size).length()
	if row.offset != 0.0 and row.offset >= gap:
		return {}
	return row


func _parse(raw: Variant, size: Vector2i) -> Variant:
	if not raw is Array or raw.size() > MAX_TRIPS:
		return null
	var candidate := {}
	for value in raw:
		var row := _row(value, size)
		if row.is_empty() or candidate.has(row.id):
			return null
		candidate[row.id] = row
	return candidate


## 结构层可单独验证；完整存档必须再走 restore 的世界及设备唯一性核对。
func restore_rows(raw: Variant, size: Vector2i, tick: int) -> bool:
	var candidate = _parse(raw, size)
	if candidate == null:
		return false
	_trips = candidate
	bind_tick(tick)
	return true


static func _dry_box(geo, p: Vector2) -> bool:
	var first := Vector2i((p - Vector2.ONE * RADIUS).floor())
	var last := Vector2i((p + Vector2.ONE * RADIUS).floor())
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			if geo.world_depth(Vector2i(x, y)) != Land.LAND:
				return false
	return true


static func _route_in_world(row: Dictionary, geo, size: Vector2i) -> bool:
	var start := Vector2(row.start_x, row.start_y)
	var target := Vector2(row.target_x, row.target_y)
	if not geo.owns_position(row.source, start) or not geo.owns_position(row.target, target) \
			or geo.absolute(row.source, Vector2i(start.floor())) != _cell(row.cells.front(), size) \
			or geo.absolute(row.target, Vector2i(target.floor())) != _cell(row.cells.back(), size) \
			or not _dry_box(geo, _waypoint(row, 0, size)) \
			or not _dry_box(geo, _waypoint(row, row.cells.size() + 1, size)):
		return false
	# 相邻四方向格心的 .4 半径扫过范围只触及这两个格；格内接驳由两端足印校验。
	for index in row.cells:
		if geo.world_depth(_cell(index, size)) != Land.LAND:
			return false
	return true


func restore(raw: Variant, world, regions: Dictionary, ids: Dictionary) -> bool:
	var size: Vector2i = world.world_size
	var candidate = _parse(raw, size)
	var geo = world.water.geo
	if candidate == null or geo == null or geo.world_size != size \
			or geo.world_seed != world.world_seed or geo.version != world.generator_version:
		return false
	for id in candidate:
		var row: Dictionary = candidate[id]
		if ids.has(id) or not world.visited.has(row.source) or not world.visited.has(row.target) \
				or (row.source != world.level_id and not regions.has(str(row.source))) \
				or (row.target != world.level_id and not regions.has(str(row.target))) \
				or not _route_in_world(row, geo, size):
			return false
	_trips = candidate
	bind_tick(world.tick)
	return true


static func _offer(device: Dictionary, route: Dictionary, size: Vector2i) -> Dictionary:
	if not device.get("cargo") is Dictionary or not device.cargo.is_empty() or not is_same(device.get("cargo_used"), 0) \
			or not route.get("from_local") is Vector2 or not route.get("to_local") is Vector2 \
			or not route.get("cells") is PackedVector2Array or route.cells.size() > MAX_ROUTE_CELLS:
		return {}
	var cells := []
	for p: Vector2 in route.cells:
		if not _integer(p.x, 0, size.x - 1) or not _integer(p.y, 0, size.y - 1):
			return {}
		cells.append(int(p.x) + int(p.y) * size.x)
	var offered := {
		"id": device.get("id"), "source": route.get("from_id"), "target": route.get("to_id"),
		"grade": device.get("grade"), "capacity": device.get("capacity"),
		"paused": device.get("paused"), "zones": device.get("zones"),
		"start_x": route.from_local.x, "start_y": route.from_local.y,
		"target_x": route.to_local.x, "target_y": route.to_local.y,
		"cells": cells, "cursor": 0, "offset": 0.0, "blocked": false,
	}
	if route.has("whole_region"):
		offered["whole_region"] = route.whole_region
	return _row(offered, size)


func add(device: Dictionary, route: Dictionary, size: Vector2i, geo = null) -> bool:
	if count() >= MAX_TRIPS:
		return false
	var row := _offer(device, route, size)
	if row.is_empty() or contains(row.id) or (geo != null and not _route_in_world(row, geo, size)):
		return false
	_trips[row.id] = row
	return true


func marker(id: String, size: Vector2i) -> Dictionary:
	var row: Dictionary = _trips.get(id, {})
	if row.is_empty():
		return {}
	var point := _waypoint(row, row.cursor, size)
	if row.offset > 0.0:
		var next := _waypoint(row, row.cursor + 1, size)
		point += _delta(point, next, size).normalized() * row.offset
	point.x = fposmod(point.x, float(size.x))
	return {"id": id, "source": row.source, "target": row.target, "grade": row.grade, "paused": row.paused,
		"blocked": row.blocked, "position": point, "world_position": point}


func markers(size: Vector2i) -> Array:
	var result := []
	for id in _ids():
		result.append(marker(id, size))
	return result


## 到达点不足以接收时不清账、不发回执；下一共同模拟步再试。
func step(tick: int, size: Vector2i, adopt: Callable) -> Array:
	var events := []
	if tick <= _last_tick or not adopt.is_valid():
		return events
	_last_tick = tick
	for id in _ids():
		var row: Dictionary = _trips[id]
		var end: int = row.cells.size() + 1
		var budget := float(Auto.SPEED[row.grade]) / Rules.STEPS_PER_SECOND
		while row.cursor < end:
			var at := _waypoint(row, row.cursor, size)
			var next := _waypoint(row, row.cursor + 1, size)
			var distance := _delta(at, next, size).length()
			var left := maxf(0.0, distance - row.offset)
			if left > budget:
				row.offset += budget
				break
			budget -= left
			row.cursor += 1
			row.offset = 0.0
		if row.cursor == end:
			# 交接函数不能看到未完成行，也不能保存对正在迭代的行的可变引用。
			row.blocked = true
			if is_same(adopt.call(row.duplicate(true)), true):
				_trips.erase(id)
				events.append({"type": &"sweeper_arrived", "tick": tick,
					"payload": {"device_id": id, "source": row.source, "level_id": row.target,
					"position": Vector2(row.target_x, row.target_y)}})
	return events
