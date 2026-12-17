extends RefCounted

## 每个发货区最多一辆车。target 是后续计划，trip 独立保留发车时的收货区和路网。
const Roads := preload("res://systems/world/region_roads.gd")
const Rules := preload("res://data/automation_rules.gd")
const TICKS_PER_HOP := 60
const Industry := preload("res://data/industry_rules.gd")
var _lines := {}
var _revision := 0


## 旧路网调用仍按历史上限锁定线路，不用于推断可达、到访或快移权。
func configure(active: WorldState, running: Dictionary, target: int, unlocked := 0) -> StringName:
	if ConfigLoader.is_global(active.generator_version):
		return &"freight_target"
	var network := unlocked if unlocked > 0 else maxi(active.level_id, target)
	return _configure(active, running, target, network)


## 已由模拟确认到访并唤醒的实体才可作为端点，不向运输车传递玩家的浮航能力。
## 正目的地搭配 network=0 表示本世界的地理路网；目的地 0 仍只表示停运。
func configure_world(active: WorldState, running: Dictionary, target: int, visited: Dictionary = {}) -> StringName:
	if ConfigLoader.is_global(active.generator_version) and target != 0:
		if not is_same(visited.get(active.level_id), true) or not is_same(visited.get(target), true):
			return &"freight_target"
	return _configure(active, running, target, 0)


## v3 保持旧车免费。付费线只接两座已接通的真实仓，仓号按建造顺序永久保留。
## 仓号和规范格同时落盘；安装、读档均以当前真实仓位复算整条旱路。
func _depot_point(active: WorldState, places: Dictionary, id: int, index: int) -> Vector2:
	var base = active if id == active.level_id else places.get(str(id))
	if base is WorldState:
		if not _same_world(active, base, id) or index < 0 or index >= base.logistics.depots.size():
			return Vector2.INF
		var depot: Dictionary = base.logistics.depots[index]
		return depot.pos if depot.connected and not is_same(depot.get("draining"), true) else Vector2.INF
	if not base is Dictionary or base.get("level_id") != id or base.get("world_seed") != active.world_seed \
			or base.get("generator_version") != active.generator_version or not base.get("depots") is Array \
			or index < 0 or index >= base.depots.size():
		return Vector2.INF
	var row = base.depots[index]
	if not row is Dictionary or not is_same(row.get("connected"), true) or is_same(row.get("draining"), true) \
			or not _integer(row.get("x"), 0, Roads.SIZE - 1) or not _integer(row.get("y"), 0, Roads.SIZE - 1):
		return Vector2.INF
	return Vector2(row.x + 0.5, row.y + 0.5)


func _link_geometry(active: WorldState, places: Dictionary, source: int, target: int, a: int, b: int) -> Dictionary:
	if source == target or not ConfigLoader.is_global(active.generator_version):
		return {}
	var geo := ConfigLoader.geography(active.world_seed, active.generator_version, active.world_size)
	if geo == null:
		return {}
	var start := geo.locate(source, _depot_point(active, places, source, a))
	var end := geo.locate(target, _depot_point(active, places, target, b))
	if start.get("id") != source or end.get("id") != target:
		return {}
	var path := geo.path(start.cell, end.cell, false, true)
	if path.is_empty() or path.back() != end.cell:
		return {}
	var cells := path.size()
	path.push_front(start.cell)
	return {"source": source, "target": target, "from_depot": a, "to_depot": b,
			"from_cell": start.cell, "to_cell": end.cell, "path": path, "cells": cells,
			"price": cells * Rules.PRICE_PER_CELL, "ticks": cells * Rules.TICKS_PER_CELL}


func _wire(offer: Dictionary) -> Dictionary:
	return {"from_depot": offer.from_depot, "to_depot": offer.to_depot,
			"from_x": offer.from_cell.x, "from_y": offer.from_cell.y,
			"to_x": offer.to_cell.x, "to_y": offer.to_cell.y}


func _claimed(lines: Dictionary, source: int, target: int, index: int) -> bool:
	for other in lines.values():
		if other.source == source:
			continue
		for part in [other, other.trip]:
			if part.get("target") == target and part.get("network") is Dictionary and part.network.to_depot == index:
				return true
	return false


func _offer(active: WorldState, places: Dictionary, visited: Dictionary, request: Dictionary) -> Dictionary:
	var source := active.level_id
	var target = request.get("target")
	var a = request.get("from_depot")
	var b = request.get("to_depot")
	if not target is int or not a is int or not b is int or target <= 0 or target == source \
			or not is_same(visited.get(source), true) or not is_same(visited.get(target), true) \
			or _lines.has(target) or _receives(_lines, source) or _claimed(_lines, source, target, b):
		return {}
	var current: Dictionary = _lines.get(source, {})
	if current.get("target") == target and current.network is Dictionary \
			and current.network.from_depot == a and current.network.to_depot == b:
		return {}
	var offer := _link_geometry(active, places, source, target, a, b)
	if offer.is_empty():
		return {}
	# 使用与确认负载相同的 String 键；点赋值会产生 StringName 键。
	offer["world_seed"] = active.world_seed
	offer["generator_version"] = active.generator_version
	offer["world_size"] = active.world_size
	var depot: Dictionary = active.logistics.depots[a]
	# 远端可在报价和确认之间休眠/唤醒，只用能在冷、热两种表示中复核的接线锚点。
	var scope := [get_instance_id(), active.get_instance_id(), _revision, depot.get("revision", 0),
		depot.path, _facility(active, places, target), offer]
	offer["quote_id"] = JSON.stringify(scope, "", true, true).sha256_text()
	return offer


## 预览直接读活动实例或已校验的冷快照，不为报价唤醒远区。
func quote_world(active: WorldState, running: Dictionary, regions: Dictionary, visited: Dictionary,
		request: Dictionary) -> Dictionary:
	var places := regions.duplicate()
	places.merge(running, true)
	return _offer(active, places, visited, request)


func connect_world(active: WorldState, running: Dictionary, visited: Dictionary, payload: Dictionary) -> StringName:
	if not payload.get("target") is int or not payload.get("from_depot") is int or not payload.get("to_depot") is int \
			or not payload.get("path") is Array or not payload.get("quote_id") is String:
		return &"invalid_payload"
	if not _same_world(active, running.get(str(payload.target)), payload.target):
		return &"freight_target"
	var offer := _offer(active, running, visited, payload)
	if offer.is_empty() or offer.size() != payload.size():
		return &"quote_changed"
	for key in payload:
		if not key is String or not offer.has(key) or typeof(payload[key]) != typeof(offer[key]):
			return &"invalid_payload"
		if payload[key] != offer[key]:
			return &"quote_changed"
	for cell in payload.path:
		if not cell is Vector2i:
			return &"invalid_payload"
	if active.industry.coins < offer.price:
		return &"insufficient_coins"
	# 旧车只看自身独立的仓号和货物。任何失败都不扣款、不改旧计划。
	var line: Dictionary = _lines.get(offer.source, {"source": offer.source, "trip": {}})
	active.industry.coins -= offer.price
	line.target = offer.target
	line.network = _wire(offer)
	line.duration = offer.ticks
	_lines[offer.source] = line
	_revision += 1
	return &""


func blocks_depot(id: int, index: int) -> bool:
	for line in _lines.values():
		for part in [line, line.trip]:
			if not part.get("network") is Dictionary:
				continue
			if (id == line.source and index == part.network.from_depot) \
					or (id == part.target and index == part.network.to_depot):
				return true
	return false


## 仅供新世界普通处理场迁址使用。停发或改线即释放废弃端点，已发车的等卸完再释放。
func blocks_move(id: int) -> bool:
	for line in _lines.values():
		for part in [line, line.trip]:
			if part.get("target", 0) > 0 and part.network is int and (id == line.source or id == part.target):
				return true
	return false


## 免费线只要求发货区有已接仓。其收货方是处理场，不绑定目的地的普通仓。
## 付费线则按计划与在途车次的真实仓号占用。
func blocks_local_drain(id: int, index: int) -> bool:
	if blocks_depot(id, index):
		return true
	var line: Dictionary = _lines.get(id, {})
	for part: Dictionary in [line, line.get("trip", {})]:
		if part.get("target", 0) > 0 and part.get("network") is int:
			return true
	return false


func _draining_at(active: WorldState, places: Dictionary, id: int) -> bool:
	var base = active if id == active.level_id else places.get(str(id))
	var depots: Array = base.logistics.depots if base is WorldState else (
		base.get("depots", []) if base is Dictionary else [])
	for depot in depots:
		if depot is Dictionary and is_same(depot.get("draining"), true):
			return true
	return false


func _configure(active: WorldState, running: Dictionary, target: int, network: int) -> StringName:
	var source := active.level_id
	var line: Dictionary = _lines.get(source, {"source": source, "trip": {}})
	if target == 0:
		if line.get("target", 0) != 0:
			_revision += 1
		if line.trip.is_empty():
			_lines.erase(source)
		else:
			line.target = 0
			line.network = 0
			line.duration = 0
		return &""
	if not _same_world(active, running.get(str(target)), target):
		return &"freight_target"
	if _draining_at(active, running, source):
		return &"depot_bound"
	if network > ConfigLoader.load_level_list().size():
		return &"freight_target"
	var duration := _duration(active, running, source, target, network)
	if duration <= 0:
		return &"freight_target"
	if not _connected(active.logistics.depots):
		return &"freight_depot"
	if _lines.has(target) or _receives(_lines, source):
		return &"freight_conflict"
	line.target = target
	line.network = network
	line.duration = duration
	_lines[source] = line
	_revision += 1
	return &""


func _connected(depots: Array) -> bool:
	for d in depots:
		if d is Dictionary and is_same(d.get("connected"), true) and not is_same(d.get("draining"), true):
			return true
	return false


func _receives(lines: Dictionary, id: int) -> bool:
	for line in lines.values():
		if line.target == id or line.trip.get("target") == id:
			return true
	return false


## 运行时使用已唤醒的基地，恢复时使用通过 SaveCodec 校验的区域副本。
## 取实际普通场而不是原生出生坐标。跨区迁址、未知地点和缺地表都不能缩短路程。
func _facility(active: WorldState, places: Dictionary, id: int) -> Vector2:
	var base = active if active.level_id == id else places.get(str(id))
	if base is WorldState:
		if not _same_world(active, base, id) or base.facilities.size() != 1:
			return Vector2.INF
		return base.facilities.values()[0].pos
	if not base is Dictionary or not base.get("facilities") is Array or base.facilities.size() != 1:
		return Vector2.INF
	var row = base.facilities[0]
	if not row is Dictionary or not (row.get("x") is float or row.get("x") is int) \
			or not (row.get("y") is float or row.get("y") is int):
		return Vector2.INF
	return Vector2(row.x, row.y)


func _truck_duration(active: WorldState, places: Dictionary, source: int, target: int) -> int:
	var geo := ConfigLoader.geography(active.world_seed, active.generator_version, active.world_size)
	if geo == null:
		return 0
	var start := geo.locate(source, _facility(active, places, source))
	var end := geo.locate(target, _facility(active, places, target))
	if start.get("id") != source or end.get("id") != target:
		return 0
	var path := geo.path(start.cell, end.cell, false, true)
	if path.is_empty() or path.back() != end.cell:
		return 0
	var hops := geo.hops(source, path)
	if hops.is_empty() or hops.back() != target:
		return 0
	return hops.size() * TICKS_PER_HOP


## 配置与恢复共用同一条规则。时长只在选线及校验时推导，发车后不受改线影响。
func _duration(active: WorldState, places: Dictionary, source: int, target: int, network: int) -> int:
	if source < 1 or target < 1 or source == target:
		return 0
	if ConfigLoader.is_global(active.generator_version):
		return _truck_duration(active, places, source, target) if network == 0 else 0
	if network == 0:
		return Roads.geographic_route(source, target, active.world_seed, false, active.generator_version).size() * TICKS_PER_HOP
	if source > network or target > network:
		return 0
	return Roads.route(source, target, network).size() * TICKS_PER_HOP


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


func _same_world(active: WorldState, base: Variant, id: int) -> bool:
	return base is WorldState and base.level_id == id and not base.facilities.is_empty() \
		and base.world_seed == active.world_seed and base.generator_version == active.generator_version \
		and base.world_size == active.world_size


func _base(active: WorldState, running: Dictionary, id: int) -> WorldState:
	if id == active.level_id:
		return active
	var base = running.get(str(id))
	return base if _same_world(active, base, id) else null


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
	var payload := {"source": line.source, "target": line.trip.target, "level_id": level, "units": units}
	if kind == &"dispatch_arrived" and line.trip.network is Dictionary:
		# 旧车即使已改线，交接仍归它实际抵达的原仓。这不是总库入账凭证。
		payload.to_depot = line.trip.network.to_depot
	return {"type": kind, "tick": tick, "payload": payload}


func _units(world: WorldState, cargo: Dictionary, paid := false) -> int:
	var total := 0
	for item in cargo:
		total += (1 if paid else world.unit_of(item)) * int(cargo[item])
	return total


## 入库前的唯一转交点。源端仅认已经到仓、且目标能留出整包仓位的材料。
## 临时留位由本步的 Logistics.step 使用，不直接改全局库存，不把未发包移出原仓。
func _ready_packet(active: WorldState, source: WorldState, receiver: WorldState, wire: Dictionary) -> Dictionary:
	var store: Dictionary = source.logistics.depots[wire.from_depot]
	if store.remaining > 0 or store.packet.is_empty() or not WorldState.Logistics.fits_stock(active, store.packet):
		return {}
	if not receiver.logistics.reserve_link(wire.to_depot, active.tick, false):
		return {}
	var target: Dictionary = receiver.logistics.depots[wire.to_depot]
	if not target.packet.is_empty():
		return {}
	var cargo: Dictionary = store.packet
	store.packet = {}
	store.blocked = false
	return cargo


## 界面和实际卸车共查同一仓、同一包。腾出余量至下个固定步之间不再误报库存满。
func _delivery_reason(active: WorldState, dest: WorldState, trip: Dictionary) -> StringName:
	if dest == null:
		return &"target_unavailable"
	var index: int = trip.network.to_depot
	if index < 0 or index >= dest.logistics.depots.size() or not dest.logistics.depots[index].connected:
		return &"target_unavailable"
	if not dest.logistics.depots[index].packet.is_empty():
		return &"depot_busy"
	return &"" if WorldState.Logistics.fits_stock(active, trip.cargo) else &"stock_full"


func _arrive(active: WorldState, dest: WorldState, trip: Dictionary, units: int) -> bool:
	if trip.network is Dictionary:
		if _delivery_reason(active, dest, trip) != &"":
			return false
		var depot: Dictionary = dest.logistics.depots[trip.network.to_depot]
		# 所有权交给目标仓。即使同一步本区先入库耗尽余量，整包仍留在目标仓。
		depot.packet = trip.cargo
		depot.remaining = 0
		depot.blocked = false
		trip.cargo = {}
		return true
	var output: Dictionary = dest.facilities.values()[0]
	if output.input_limit - dest.facility_input_used(output) < units:
		return false
	dest.transfer_batch(trip.cargo, output, true)
	return trip.cargo.is_empty()


## 在机队交料之后、加工预留之前调用。多辆车同时到达时按区号分配收货空间。
func step(active: WorldState, running: Dictionary, events: Array) -> void:
	if _lines.is_empty():
		return
	for id in _sorted_sources():
		var line: Dictionary = _lines[id]
		var trip: Dictionary = line.trip
		var source := _base(active, running, id)
		# 新计划的源仓本步不得本地卸货。旧车可独立到站，停运后未发包恢复本地结算。
		var ready := source != null
		if ready and line.network is Dictionary:
			ready = source.logistics.reserve_link(line.network.from_depot, active.tick, true)
		if not trip.is_empty():
			var dest := _base(active, running, trip.target)
			# 车次独占目标仓的整包空间，改线期间也不能被本地装料或其他来源抢走。
			if trip.network is Dictionary and (dest == null \
					or not dest.logistics.reserve_link(trip.network.to_depot, active.tick, false)):
				continue
			if trip.remaining > 0:
				trip.remaining -= 1
			if trip.remaining > 0 or dest == null:
				continue
			var units := _units(dest, trip.cargo, trip.network is Dictionary)
			if not _arrive(active, dest, trip, units):
				continue
			events.append(_event(&"dispatch_arrived", active.tick, trip.target, line, units))
			line.trip = {}
			if line.target == 0:
				_lines.erase(id)
				continue
		var receiver := _base(active, running, line.target)
		if not ready or receiver == null or not _connected(source.logistics.depots):
			continue
		var paid := line.network is Dictionary
		var cargo := _ready_packet(active, source, receiver, line.network) if paid else _load(source, receiver)
		if cargo.is_empty():
			continue
		line.trip = {"target": line.target, "network": line.network.duplicate() if paid else line.network,
			"cargo": cargo, "remaining": line.duration, "duration": line.duration}
		events.append(_event(&"dispatch_sent", active.tick, id, line, _units(source, cargo, paid)))


func view(active: WorldState, running: Dictionary) -> Dictionary:
	var rows := []
	for id in _sorted_sources():
		var line: Dictionary = _lines[id]
		var trip: Dictionary = line.trip
		var target := int(trip.get("target", line.target))
		var remaining := int(trip.get("remaining", 0))
		var wire = trip.get("network", line.network)
		var paid := wire is Dictionary
		var changed: bool = target != line.target or typeof(wire) != typeof(line.network) or wire != line.network
		var row := {"source": id, "target": target, "planned": line.target, "remaining": remaining,
			"duration": trip.get("duration", line.duration),
			"units": _units(active, trip.get("cargo", {}), paid), "stopping": changed,
			"blocked": not trip.is_empty() and remaining == 0}
		if paid:
			row.paid = true
			if row.blocked:
				var reason := _delivery_reason(active, _base(active, running, target), trip)
				if reason.is_empty():
					row.blocked = false
				else:
					row.blocked_reason = reason
			row.from_depot = wire.from_depot
			row.to_depot = wire.to_depot
			row.cells = floori(float(row.duration) / Rules.TICKS_PER_CELL)
		if line.network is Dictionary:
			row.planned_paid = true
			row.planned_from_depot = line.network.from_depot
			row.planned_to_depot = line.network.to_depot
			row.planned_cells = floori(float(line.duration) / Rules.TICKS_PER_CELL)
		rows.append(row)
	var result := {"target": _lines.get(active.level_id, {}).get("target", 0),
		"connected": _connected(active.logistics.depots), "lines": rows}
	if ConfigLoader.is_global(active.generator_version):
		result.paid_supported = true
		result.bound_facility = blocks_move(active.level_id)
		result.bound_depots = []
		for index in active.logistics.depots.size():
			if blocks_depot(active.level_id, index):
				result.bound_depots.append(index)
	return result


func snapshot() -> Array:
	var rows := []
	for id in _sorted_sources():
		# 时长不是第二份在途账。存档只写发车时的目标、路网和实际余步。
		var row: Dictionary = _lines[id].duplicate(true)
		row.erase("duration")
		row.trip.erase("duration")
		rows.append(row)
	return rows


func _integer(x: Variant, low: int, high: int) -> bool:
	return (x is int or x is float) and x >= low and x <= high and int(x) == x


## regions 由 SaveCodec 提供，只有已经解码的远区；实际到访由模拟和存档各自提供。
func _valid_endpoint(id: int, active: WorldState, regions: Dictionary, limits: Dictionary) -> bool:
	# 新版外围可能已驻有实体，却没有实际到访过基地。
	if ConfigLoader.is_global(active.generator_version) and not is_same(limits.visited.get(id), true):
		return false
	if id == active.level_id:
		return not active.facilities.is_empty()
	var row = regions.get(str(id))
	if not limits.geographic:
		return row is Dictionary
	return row is Dictionary and row.get("level_id") == id and row.get("world_seed") == active.world_seed \
		and row.get("generator_version") == active.generator_version \
		and row.get("facilities") is Array and not row.facilities.is_empty()


func _decode_route(row: Dictionary, source: int, active: WorldState, regions: Dictionary,
		limits: Dictionary) -> Dictionary:
	if not _integer(row.get("target"), 1, limits.count):
		return {}
	var target := int(row.target)
	if not _valid_endpoint(target, active, regions, limits):
		return {}
	var wire = row.get("network")
	if wire is Dictionary:
		if not ConfigLoader.is_global(active.generator_version) or wire.size() != 6 \
				or not _integer(wire.get("from_depot"), 0, Rules.MAX_DEPOTS - 1) \
				or not _integer(wire.get("to_depot"), 0, Rules.MAX_DEPOTS - 1):
			return {}
		var key := Vector4i(source, target, int(wire.from_depot), int(wire.to_depot))
		if not limits.durations.has(key):
			var offer := _link_geometry(active, regions, source, target, key.z, key.w)
			if offer.is_empty():
				return {}
			limits.durations[key] = {"network": _wire(offer), "duration": offer.ticks}
		var result: Dictionary = limits.durations[key]
		for field in result.network:
			var value: int = result.network[field]
			if not _integer(wire.get(field), value, value):
				return {}
		return {"network": result.network.duplicate(), "duration": result.duration}
	if not _integer(wire, 0, limits.legacy) or _draining_at(active, regions, source):
		return {}
	var network := int(wire)
	if network == 0 and not limits.geographic:
		return {}
	# 只在本次解码内复用计划与在途同线的路径长度；下一次改线或迁移须重新计算。
	var route := Vector3i(source, target, network)
	if not limits.durations.has(route):
		var ticks := _duration(active, regions, source, target, network)
		if ticks <= 0:
			return {}
		limits.durations[route] = {"network": network, "duration": ticks}
	return limits.durations[route]


func _decode_trip(trip: Dictionary, source: int, active: WorldState, regions: Dictionary, limits: Dictionary) -> Dictionary:
	if trip.size() != 4:
		return {}
	var route := _decode_route(trip, source, active, regions, limits)
	if route.is_empty() or not _integer(trip.get("remaining"), 0, route.duration):
		return {}
	if not trip.get("cargo") is Dictionary or trip.cargo.is_empty() or trip.cargo.size() > Rules.PACKET:
		return {}
	var cargo := {}
	var paid := route.network is Dictionary
	if paid:
		# 车次发出前已整仓留位，目标直至交接都不可能另有本地包。
		var id := int(trip.target)
		var depots: Array = active.logistics.depots if id == active.level_id else regions[str(id)].depots
		var store: Dictionary = depots[route.network.to_depot]
		if not store.get("packet") is Dictionary or not store.packet.is_empty() or not _integer(store.get("remaining"), 0, 0):
			return {}
	for item in trip.cargo:
		if not item is String or not _integer(trip.cargo[item], 1, Rules.PACKET):
			return {}
		if paid:
			if item not in Industry.MATERIALS:
				return {}
		elif not active.item_units.has(item) or not active.item_materials.has(item) or WorldState.Water.GOODS.has(item):
			return {}
		cargo[item] = int(trip.cargo[item])
	if _units(active, cargo, paid) > Rules.PACKET:
		return {}
	return {"target": int(trip.target), "network": route.network, "remaining": int(trip.remaining),
		"cargo": cargo, "duration": route.duration}


## v41 及以前的非空计划、车次都必须有正的历史路网上限。
func restore(data: Variant, active: WorldState, regions: Dictionary, unlocked: int) -> bool:
	if ConfigLoader.is_global(active.generator_version) or unlocked < 1 \
			or unlocked > ConfigLoader.load_level_list().size():
		return false
	return _restore(data, active, regions, {"count": unlocked, "legacy": unlocked, "geographic": false})


## 新格式只把历史通行权用于核对迁入的旧线路，不限制新计划的目的地。
func restore_world(data: Variant, active: WorldState, regions: Dictionary, legacy_unlocked: int,
		visited: Dictionary = {}) -> bool:
	var count := ConfigLoader.load_level_list().size()
	if legacy_unlocked < 0 or legacy_unlocked > count:
		return false
	if legacy_unlocked > 0 and active.generator_version != ConfigLoader.generator_version(active.world_seed):
		return false
	return _restore(data, active, regions, {"count": count, "legacy": legacy_unlocked,
			"geographic": true, "visited": visited})


## 一个端点不能同时收发，因此即便所有已访地点都在调度，也至少有一个非发货区。
## 先完整检查候选路网。任何一处失败都不修改当前车辆和货物。
func _restore(data: Variant, active: WorldState, regions: Dictionary, limits: Dictionary) -> bool:
	if not data is Array or data.size() >= limits.count or data.size() > regions.size():
		return false
	var lines := {}
	limits.durations = {}
	for row in data:
		if not row is Dictionary or row.size() != 4 or not _integer(row.get("source"), 1, limits.count):
			return false
		var source := int(row.source)
		if lines.has(source) or not _valid_endpoint(source, active, regions, limits) or not row.get("trip") is Dictionary:
			return false
		var depots = active.logistics.depots if source == active.level_id else regions[str(source)].get("depots")
		if not depots is Array or not _connected(depots):
			return false
		var route := {"duration": 0, "network": 0}
		if _integer(row.get("target"), 0, 0):
			if row.trip.is_empty() or not _integer(row.get("network"), 0, 0):
				return false
		else:
			route = _decode_route(row, source, active, regions, limits)
			if route.is_empty():
				return false
		var trip := {}
		if not row.trip.is_empty():
			trip = _decode_trip(row.trip, source, active, regions, limits)
			if trip.is_empty():
				return false
		lines[source] = {"source": source, "target": int(row.target), "network": route.network,
			"trip": trip, "duration": route.duration}
	for id in lines:
		if _receives(lines, id):
			return false
		for part in [lines[id], lines[id].trip]:
			if part.get("network") is Dictionary and _claimed(lines, id, part.target, part.network.to_depot):
				return false
	_lines = lines
	_revision += 1
	return true
