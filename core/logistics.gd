extends RefCounted

## 每条单向线从本区普通场向物流仓输送。物流仓接入工坊库存，每线最多一包在途。
const A := preload("res://data/automation_rules.gd")
const R := preload("res://data/industry_rules.gd")
var depots := []


func snapshot() -> Array:
	var rows := []
	for d in depots:
		rows.append({"x": int(d.pos.x), "y": int(d.pos.y), "connected": d.connected,
			"remaining": d.remaining, "packet": d.packet.duplicate()})
	return rows


func _new(pos: Vector2) -> Dictionary:
	return {"pos": pos, "connected": false, "remaining": 0, "packet": {}, "path": [], "blocked": false}


func _path(world, map, position: Vector2) -> Array:
	var start: Vector2 = world.facilities.values()[0].pos
	var route: Array = map.find_path(Vector2i(start), Vector2i(position), false)
	if route.is_empty():
		return []
	var points := [start]
	for cell in route:
		points.append(Vector2(cell) + Vector2.ONE * 0.5)
	return points


func preview(world, map, pos: Vector2, placing := true) -> Dictionary:
	if not pos.is_finite() or not map.can_stand(pos, 0.4) or pos.floor() + Vector2.ONE * 0.5 != pos:
		return {}
	var base: Vector2 = world.facilities.values()[0].pos
	if pos.distance_to(base) < 2.0 or pos.distance_to(base + Vector2(3, 0)) < 1.5:
		return {}
	for d in depots:
		if pos.distance_to(d.pos) < 2.0:
			return {}
	if placing:
		if world.water.active and pos.distance_to(world.water.SHORE) < 2.0:
			return {}
		if depots.size() >= A.MAX_DEPOTS or pos.distance_to(world.robot.pos) < 0.9:
			return {}
		for device in world.devices.values():
			if pos.distance_to(device.pos) < 0.9:
				return {}
		if not world.query_wastes_near(pos, 0.9).is_empty():
			return {}
	var path := _path(world, map, pos)
	if path.is_empty():
		return {}
	return {"path": path, "price": (path.size() - 1) * A.PRICE_PER_CELL, "position": pos}


func quote(world, map, index: int) -> Dictionary:
	if index < 0 or index >= depots.size() or depots[index].connected:
		return {}
	var path := _path(world, map, depots[index].pos)
	if path.is_empty():
		return {}
	return {"path": path, "price": (path.size() - 1) * A.PRICE_PER_CELL, "index": index}


func build(world, map, pos: Vector2) -> StringName:
	if preview(world, map, pos).is_empty():
		return &"invalid_placement"
	if not world.spend_materials(A.DEPOT_COST):
		return &"insufficient_materials"
	depots.append(_new(pos))
	return &""


func connect_depot(world, map, p: Dictionary) -> StringName:
	if not p.get("index") is int or not p.get("price") is int:
		return &"invalid_payload"
	var offer := quote(world, map, p.index)
	if offer.is_empty() or p.price != offer.price or p.get("path") != offer.path:
		return &"quote_changed"
	if world.industry.coins < offer.price:
		return &"insufficient_coins"
	world.industry.coins -= offer.price
	var d: Dictionary = depots[p.index]
	d.path = offer.path
	d.connected = true
	return &""


func step(world, events: Array) -> void:
	if depots.is_empty():
		return
	var f: Dictionary = world.facilities.values()[0]
	for i in depots.size():
		var d: Dictionary = depots[i]
		if not d.connected:
			continue
		if d.remaining > 0:
			d.remaining -= 1
		if d.remaining > 0:
			continue
		if not d.packet.is_empty():
			d.blocked = false
			for key in d.packet:
				if world.material_count(key) + int(d.packet[key]) > A.AUTO_STOCK:
					d.blocked = true
			if d.blocked:
				continue
			world.add_materials(d.packet)
			events.append({"type": &"freight_arrived", "tick": world.tick,
				"payload": {"index": i, "materials": d.packet.duplicate()}})
			d.packet.clear()
		var left := A.PACKET
		for key in R.MATERIALS:
			var n := mini(int(f.output.get(key, 0)), left)
			if n <= 0 or world.material_count(key) >= A.AUTO_STOCK:
				continue
			d.packet[key] = n
			left -= n
			f.output[key] -= n
			if f.output[key] == 0:
				f.output.erase(key)
		if not d.packet.is_empty():
			d.remaining = (d.path.size() - 1) * A.TICKS_PER_CELL
			f.blocked = false


static func _integer(x: Variant, low: int, high: int) -> bool:
	return (x is int or x is float) and x >= low and x <= high and int(x) == x


func restore(rows: Variant, world, map) -> bool:
	if not rows is Array or rows.size() > A.MAX_DEPOTS:
		return false
	for row in rows:
		if not row is Dictionary or not row.get("connected") is bool or not row.get("packet") is Dictionary:
			return false
		if not _integer(row.get("x"), 0, map.width - 1) or not _integer(row.get("y"), 0, map.height - 1):
			return false
		var pos := Vector2(row.x + 0.5, row.y + 0.5)
		var offer := preview(world, map, pos, false)
		if offer.is_empty():
			return false
		var d := _new(pos)
		if row.connected:
			d.connected = true
			d.path = offer.path
		var max_ticks: int = (offer.path.size() - 1) * A.TICKS_PER_CELL
		if not _integer(row.get("remaining"), 0, max_ticks):
			return false
		var count := 0
		for key in row.packet:
			if not R.MATERIALS.has(key) or not _integer(row.packet[key], 1, A.PACKET):
				return false
			d.packet[key] = int(row.packet[key])
			count += d.packet[key]
		if count > A.PACKET or (count > 0 and not row.connected) or (count == 0 and row.remaining > 0):
			return false
		d.remaining = int(row.remaining)
		d.blocked = count > 0 and d.remaining == 0
		depots.append(d)
	return true
