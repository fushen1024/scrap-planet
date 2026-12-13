extends RefCounted

## 每个发货区最多一辆车。target 是后续计划，trip 独立保留发车时的收货区和路网。
const Roads := preload("res://systems/world/region_roads.gd")
const Rules := preload("res://data/automation_rules.gd")
const TICKS_PER_HOP := 60
var _lines := {}


func configure(active: WorldState, running: Dictionary, target: int, unlocked := 0) -> StringName:
	var source := active.level_id
	var line: Dictionary = _lines.get(source, {"source": source, "trip": {}})
	if target == 0:
		if line.trip.is_empty():
			_lines.erase(source)
		else:
			line.target = 0
			line.network = 0
		return &""
	var network := unlocked if unlocked > 0 else maxi(source, target)
	var receiver: WorldState = running.get(str(target))
	if receiver == null or receiver.level_id != target or receiver.facilities.is_empty():
		return &"freight_target"
	if network > ConfigLoader.load_level_list().size() or not _route_valid(source, target, network):
		return &"freight_target"
	if not _connected(active.logistics.depots):
		return &"freight_depot"
	if _lines.has(target) or _receives(_lines, source):
		return &"freight_conflict"
	line.target = target
	line.network = network
	_lines[source] = line
	return &""


func _connected(depots: Array) -> bool:
	for d in depots:
		if d.connected:
			return true
	return false


func _receives(lines: Dictionary, id: int) -> bool:
	for line in lines.values():
		if line.target == id or line.trip.get("target") == id:
			return true
	return false


func _duration(source: int, target: int, network: int) -> int:
	return Roads.route(source, target, network).size() * TICKS_PER_HOP


func _route_valid(source: int, target: int, network: int) -> bool:
	return source != target and source <= network and target <= network and _duration(source, target, network) > 0


func _sorted_sources() -> Array:
	var ids := _lines.keys()
	ids.sort()
	return ids


func needed() -> Array:
	var keys := {}
	for line in _lines.values():
		keys[str(line.source)] = true
		if line.target:
			keys[str(line.target)] = true
		if not line.trip.is_empty():
			keys[str(line.trip.target)] = true
	return keys.keys()


func _base(active: WorldState, running: Dictionary, id: int) -> WorldState:
	return active if id == active.level_id else running.get(str(id))


func _load(source: WorldState, receiver: WorldState) -> Dictionary:
	var f: Dictionary = source.facilities.values()[0]
	var allowed: Dictionary = receiver.facilities.values()[0].accepted_items
	var reserved: Dictionary = f.job.get("items", {})
	var space := Rules.PACKET
	var cargo := {}
	var items: Array = f.input.keys()
	items.sort()
	for item in items:
		if WorldState.Water.GOODS.has(item) or not receiver.item_materials.has(item):
			continue
		if not allowed.is_empty() and not allowed.has(item):
			continue
		var unit := source.unit_of(item)
		var free := int(f.input[item]) - int(reserved.get(item, 0))
		var count := mini(free, floori(float(space) / unit))
		if count <= 0:
			continue
		cargo[item] = count
		f.input[item] -= count
		if f.input[item] == 0:
			f.input.erase(item)
		f.blocked = false
		space -= count * unit
		if space == 0:
			break
	return cargo


func _event(kind: StringName, tick: int, level: int, line: Dictionary, units: int) -> Dictionary:
	return {"type": kind, "tick": tick, "payload": {"source": line.source, "target": line.trip.target,
		"level_id": level, "units": units}}


func _units(world: WorldState, cargo: Dictionary) -> int:
	var total := 0
	for item in cargo:
		total += world.unit_of(item) * int(cargo[item])
	return total


## 在机队交料之后、加工预留之前调用。多辆车同时到达时按区号分配收货空间。
func step(active: WorldState, running: Dictionary, events: Array) -> void:
	if _lines.is_empty():
		return
	for id in _sorted_sources():
		var line: Dictionary = _lines[id]
		var trip: Dictionary = line.trip
		if not trip.is_empty():
			if trip.remaining > 0:
				trip.remaining -= 1
			if trip.remaining > 0:
				continue
			var dest := _base(active, running, trip.target)
			if dest == null:
				continue
			var output: Dictionary = dest.facilities.values()[0]
			var units := _units(dest, trip.cargo)
			if output.input_limit - dest.facility_input_used(output) < units:
				continue
			dest.transfer_batch(trip.cargo, output)
			if not trip.cargo.is_empty():
				continue
			events.append(_event(&"dispatch_arrived", active.tick, trip.target, line, units))
			line.trip = {}
			if line.target == 0:
				_lines.erase(id)
				continue
		var source := _base(active, running, id)
		var receiver := _base(active, running, line.target)
		if source == null or receiver == null or not _connected(source.logistics.depots):
			continue
		var cargo := _load(source, receiver)
		if cargo.is_empty():
			continue
		line.trip = {"target": line.target, "network": line.network, "cargo": cargo,
			"remaining": _duration(id, line.target, line.network)}
		events.append(_event(&"dispatch_sent", active.tick, id, line, _units(source, cargo)))


func view(active: WorldState, _running: Dictionary) -> Dictionary:
	var rows := []
	for id in _sorted_sources():
		var line: Dictionary = _lines[id]
		var trip: Dictionary = line.trip
		var target := int(trip.get("target", line.target))
		var remaining := int(trip.get("remaining", 0))
		rows.append({"source": id, "target": target, "planned": line.target, "remaining": remaining,
			"duration": _duration(id, target, trip.get("network", line.network)),
			"units": _units(active, trip.get("cargo", {})), "stopping": target != line.target,
			"blocked": not trip.is_empty() and remaining == 0})
	return {"target": _lines.get(active.level_id, {}).get("target", 0),
		"connected": _connected(active.logistics.depots), "lines": rows}


func snapshot() -> Array:
	var rows := []
	for id in _sorted_sources():
		rows.append(_lines[id].duplicate(true))
	return rows


func _integer(x: Variant, low: int, high: int) -> bool:
	return (x is int or x is float) and x >= low and x <= high and int(x) == x


func _valid_endpoint(id: int, active: WorldState, regions: Dictionary) -> bool:
	return id == active.level_id or regions.has(str(id))


func _decode_trip(trip: Dictionary, source: int, active: WorldState, regions: Dictionary, unlocked: int) -> Dictionary:
	if trip.size() != 4 or not _integer(trip.get("target"), 1, unlocked) or not _integer(trip.get("network"), 1, unlocked):
		return {}
	var target := int(trip.target)
	var network := int(trip.network)
	if not _valid_endpoint(target, active, regions) or not _route_valid(source, target, network):
		return {}
	if not _integer(trip.get("remaining"), 0, _duration(source, target, network)):
		return {}
	if not trip.get("cargo") is Dictionary or trip.cargo.is_empty() or trip.cargo.size() > Rules.PACKET:
		return {}
	var cargo := {}
	for item in trip.cargo:
		if not item is String or not active.item_units.has(item) or not active.item_materials.has(item):
			return {}
		if WorldState.Water.GOODS.has(item) or not _integer(trip.cargo[item], 1, Rules.PACKET):
			return {}
		cargo[item] = int(trip.cargo[item])
	if _units(active, cargo) > Rules.PACKET:
		return {}
	return {"target": target, "network": network, "remaining": int(trip.remaining), "cargo": cargo}


## 先完整检查候选路网。任何一处失败都不修改当前车辆和货物。
func restore(data: Variant, active: WorldState, regions: Dictionary, unlocked: int) -> bool:
	if not data is Array or data.size() >= unlocked or unlocked > ConfigLoader.load_level_list().size():
		return false
	var lines := {}
	for row in data:
		if not row is Dictionary or row.size() != 4 or not _integer(row.get("source"), 1, unlocked):
			return false
		var source := int(row.source)
		if lines.has(source) or not _valid_endpoint(source, active, regions):
			return false
		var depots: Array = active.logistics.depots if source == active.level_id else regions[str(source)].depots
		if not _connected(depots) or not _integer(row.get("target"), 0, unlocked) or not _integer(row.get("network"), 0, unlocked):
			return false
		var target := int(row.target)
		var network := int(row.network)
		if not row.get("trip") is Dictionary:
			return false
		if target == 0:
			if row.trip.is_empty() or network != 0:
				return false
		elif not _valid_endpoint(target, active, regions) or not _route_valid(source, target, network):
			return false
		var trip := {}
		if not row.trip.is_empty():
			trip = _decode_trip(row.trip, source, active, regions, unlocked)
			if trip.is_empty():
				return false
		lines[source] = {"source": source, "target": target, "network": network, "trip": trip}
	for id in lines:
		if _receives(lines, id):
			return false
	_lines = lines
	return true
