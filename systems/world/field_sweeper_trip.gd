extends RefCounted

## 单程证书 + 原路返回的机械执行部分。调用方持有设备唯一账、审批和保存权。
## 目前接入隔离实验及默认关闭的控制器；普通游戏没有创建此行的入口。
const Plan := preload("res://systems/world/field_sweep_plan.gd")
const Geo := preload("res://systems/world/world_geography.gd")
const Rules := preload("res://data/collection_rules.gd")
const Auto := preload("res://data/automation_rules.gd")
const CENTRE := Vector2(0.5, 0.5)
const BODY := Vector2(0.4, 0.4)

var _sim: WeakRef
var _world: WorldState
var _geo: Geo
var _facility_id := ""
var _dock := Vector2.ZERO
var _field_id := ""
var _item := ""
var _unit := 0
var _device := {}
var _points := PackedVector2Array()
var _at := Vector2.ZERO
var _next := 0
var _work := 0
var _last := 0
var _paused := false
var _cancelled := false
var _route_id := ""
var _route_wire := []
var _context: Callable
var _facts := []
var _phase := &"done"




func _begin(sim: Simulation, id: String, certificate: Dictionary, authority: Callable,
		home: WorldState = null) -> bool:
	if not _device.is_empty() or not authority.is_valid() or not is_same(authority.call(sim), true):
		return false
	var active := sim.state
	var world := home if home != null else active
	var owner := world.level_id
	var geo := active.water.geo
	var remote := world != active
	if not active.visited.has(owner) or (remote and sim._remote.running.get(str(owner)) != world):
		return false
	if world.facilities.size() != 1 or not is_same(certificate.get("owner"), owner) \
			or (not remote and sim._parked.has(id)) or sim._sweeper_transit.contains(id):
		return false
	var facility: Dictionary = world.facilities.values()[0]
	var device := world.get_device(id)
	if device.is_empty() or not device.stationed or device.paused or device.mode != "idle" \
			or device.cargo_used != 0 or not device.cargo.is_empty() or device.pos != facility.pos \
			or device.grade < 0 or device.grade >= Auto.SPEED.size() \
			or (not remote and not sim.map.can_stand(facility.pos, 0.4)):
		return false
	var target = certificate.get("id")
	if not target is String or target.length() > Geo.MAX_FIELD_ID_LENGTH or active.field_taken.has(target):
		return false
	var row := geo.field_item(target)
	if row.get("id") != target or row.get("owner") != owner or row.get("kind") != "waste" \
			or not is_same(row.get("remaining"), 1) or Plan.NATIVE.has_point(row.position):
		return false
	var item: String = row.item_id
	if WorldState.Water.GOODS.has(item) or not world.item_units.has(item) or not world.item_materials.has(item) \
			or (not facility.accepted_items.is_empty() and not facility.accepted_items.has(item)):
		return false
	var unit := world.unit_of(item)
	if unit < 1 or unit > facility.input_limit or not world.device_has_room(device, unit):
		return false
	var station := geo.locate(owner, facility.pos)
	if station.is_empty() or station.id != owner or station.position != facility.pos \
			or certificate.get("station_world") != station.world_position \
			or certificate.get("field_world") != Vector2(row.cell) + CENTRE:
		return false
	var waypoints := _verify_chain(geo, owner, station, row.cell, certificate)
	if waypoints.is_empty():
		return false

	# 都校验完才移交；规划器或测试调用方不能通过保留原字典引用改写在途机器。
	_sim = weakref(sim)
	_world = world
	_geo = geo
	_facility_id = facility.id
	_dock = facility.pos
	_field_id = target
	_item = item
	_unit = unit
	_device = device.duplicate(true)
	_points = waypoints
	_at = station.world_position
	_next = 1
	_work = 0
	_last = active.tick
	_paused = false
	_cancelled = false
	_facts.clear()
	_context = authority
	_route_wire = []
	for cell: Vector2i in certificate.outbound:
		_route_wire.append([cell.x, cell.y])
	_route_id = route_key(certificate.outbound)
	_phase = &"outbound"
	if remote:
		var worker = sim._remote._workers.get(str(owner))
		if worker != null:
			worker._release_reservation(id)
		sim._parked.erase(id)
	else:
		sim._release_reservation(id)
	world.devices.erase(id)
	return true


static func _dry(geo: Geo, owner: int, cell: Vector2i) -> bool:
	return geo.owner(cell) == owner and geo.sweeper_route_depth(cell) == Geo.LAND


static func _verify_chain(geo: Geo, owner: int, station: Dictionary, goal: Vector2i, proof: Dictionary) -> PackedVector2Array:
	var outbound = proof.get("outbound")
	var back = proof.get("return")
	var size := geo.world_size
	if not outbound is Array or not back is Array or outbound.size() < 2 \
			or outbound.size() > Plan.MAX_ROUTE_CELLS or back.size() != outbound.size() \
			or outbound[0] != station.cell or outbound[-1] != goal:
		return PackedVector2Array()
	var box := Rect2i(Vector2i.ZERO, size)
	var seen := {}
	var prev: Vector2i = station.cell
	var exact: Vector2 = station.world_position
	var points := PackedVector2Array([exact])
	for i in outbound.size():
		var p = outbound[i]
		if not p is Vector2i or not box.has_point(p) or seen.has(p) or p != back[outbound.size() - 1 - i] \
				or not _dry(geo, owner, p):
			return PackedVector2Array()
		if i > 0:
			var dx: int = absi(p.x - prev.x)
			if mini(dx, size.x - dx) + absi(p.y - prev.y) != 1:
				return PackedVector2Array()
		points.append(Vector2(p) + CENTRE)
		seen[p] = true
		prev = p
	# 四邻格心之间半径 0.4 足印只占两格。站址非格心部分单独重验。
	var first := Vector2i((exact.min(points[1]) - BODY).floor())
	var last := Vector2i((exact.max(points[1]) + BODY).floor())
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			if not _dry(geo, owner, Vector2i(posmod(x, size.x), y)):
				return PackedVector2Array()
	return points


func marker() -> Dictionary:
	if _device.is_empty():
		return {}
	return {"id": _device.id, "region": _world.level_id, "position": _at, "phase": _phase,
		"used": _device.cargo_used}


## 试验暂停 = 沿已走的边回站，保留已取物，不在地图上冻结或传送。
func request_cancel() -> void:
	if not _device.is_empty():
		_cancelled = true


func request_pause() -> void:
	if not _device.is_empty():
		_paused = true


func _reverse() -> void:
	_next -= 1
	_phase = &"return"


func _move() -> void:
	var speed := float(Auto.SPEED[_device.grade]) / Rules.STEPS_PER_SECOND
	var width := float(_geo.world_size.x)
	# 步速小于 1 格，一步至多经过一个格心和终站的短接驳。
	for i in 3:
		var delta := _points[_next] - _at
		if delta.x > width * 0.5:
			delta.x -= width
		elif delta.x < -width * 0.5:
			delta.x += width
		var distance := delta.length()
		if distance > speed:
			_at += delta * (speed / distance)
			_at.x = fposmod(_at.x, width)
			break
		_at = _points[_next]
		speed -= distance
		if _phase == &"outbound" and _next == _points.size() - 1:
			_phase = &"pickup"
			return
		if _phase == &"return" and _next == 0:
			_phase = &"unload"
			return
		_next += 1 if _phase == &"outbound" else -1


func step() -> Array:
	if _device.is_empty() or _phase == &"stopped":
		return []
	var sim: Simulation = _sim.get_ref()
	if sim == null or not _context.is_valid() or not is_same(_context.call(sim), true) \
			or sim.state.water.geo != _geo or sim.state.devices.has(_device.id):
		_phase = &"stopped"
		return []
	var active := sim.state
	var local := active.level_id == _world.level_id
	var home: WorldState = active if local else sim._remote.running.get(str(_world.level_id))
	if home == null or home.world_seed != active.world_seed or home.world_size != active.world_size \
			or home.generator_version != active.generator_version or home.devices.has(_device.id):
		_phase = &"stopped"
		return []
	_world = home
	if active.tick == _last:
		return []
	if active.tick != _last + 1:
		# 试验不猜测遗漏的拾取顺序；保留所有权及舱货，拒绝批量补步。
		_phase = &"stopped"
		return []
	_last = active.tick
	var f: Dictionary = _world.facilities.get(_facility_id, {})
	if f.is_empty() or _dock != f.pos or (local and not sim.map.can_stand(_dock, 0.4)):
		return [] # 站址失效时原位持有，不卸货、不丢机。
	if _phase in [&"outbound", &"pickup"] and (_paused or _cancelled or active.field_taken.has(_field_id)):
		_reverse()
	match _phase:
		&"outbound", &"return":
			_move()
		&"pickup":
			_work += 1
			if _work >= Auto.PICK_TICKS[_device.grade]:
				# 本步玩家已先尝试真实拾取；最后一步仍按原生 ID 核验，并整件提交。
				var row := _geo.field_item(_field_id)
				if row.get("owner") != _world.level_id or row.get("item_id") != _item \
						or not is_same(row.get("remaining"), 1) or not _world.device_has_room(_device, _unit):
					_reverse()
					return []
				var claim := _fact("claim")
				active.field_taken[_field_id] = true
				_world.device_add_cargo(_device, _item, _unit)
				claim["pickup_committed"] = true
				_record_fact(claim)
				_reverse()
				return [_event(&"field_sweeper_collected", {"waste_id": _field_id, "item_id": _item,
					"position": _at, "quantity": 1})]
		&"unload":
			if not local and not sim._remote.ready_field_sweeper_return(active, str(_world.level_id)):
				return []
			var events := []
			if not _device.cargo.is_empty():
				var unload := _fact("unload")
				unload["station_before"] = int(f.input.get(_item, 0))
				var moved: Array = _world.transfer_batch(_device.cargo, f, true).moved
				if moved.is_empty():
					return [] # 真正待交货；不消失、不进全局库存。
				_device.cargo_used = 0
				unload["station_after"] = int(f.input.get(_item, 0))
				unload["transfer_committed"] = true
				_record_fact(unload)
				events.append(_event(&"field_sweeper_unloaded", {"facility_id": f.id, "moved": moved}))
			events.append(_event(&"field_sweeper_returned", {"position": _dock}))
			_device.merge({"pos": _dock, "mode": "idle", "paused": _paused, "target_id": "",
				"path": [], "path_target": "", "work": 0, "avoid": {}, "stuck_ticks": 0,
				"last_pos": _dock}, true)
			_world.devices[_device.id] = _device
			if not local:
				sim._parked[_device.id] = true
			_device = {}
			_points = PackedVector2Array()
			_phase = &"done"
			return events
	return []


func _event(kind: StringName, data: Dictionary) -> Dictionary:
	data.device_id = _device.id
	data.level_id = _world.level_id
	return {"type": kind, "tick": _last, "payload": data}

## 规范路径摘要与续步验证实验使用相同编码，不哈希向量调试字符串。
static func route_key(cells: Array) -> String:
	var rows := []
	for p: Vector2i in cells:
		rows.append([p.x, p.y])
	return JSON.stringify(rows).sha256_text()


func _fact(action: String) -> Dictionary:
	return {"type": action, "tick": _last, "device": _device.id, "home": _world.level_id,
		"station": _facility_id, "field": _field_id, "item": _item, "unit": _unit,
		"route_id": _route_id, "position": _at, "owners": ["field"], "phase": String(_phase),
		"before": _device.cargo.duplicate(), "used_before": _device.cargo_used}


func _record_fact(fact: Dictionary) -> void:
	fact["after"] = _device.cargo.duplicate()
	fact["used_after"] = _device.cargo_used
	_facts.append(fact)


func _take_facts() -> Array:
	var rows := _facts
	_facts = []
	return rows

const ROW_KEYS := ["id", "device", "home", "station", "station_world", "field", "cell", "item",
	"unit", "route", "route_id", "phase", "position", "next", "work", "paused", "cancelled",
	"grade", "capacity", "cargo", "used", "zones"]


static func _int(v: Variant, low: int, high: int) -> bool:
	return (v is int or v is float) and v >= low and v <= high and int(v) == v


static func _pair(v: Variant) -> bool:
	return v is Array and v.size() == 2 and v.all(func(p): return (p is int or p is float) and is_finite(float(p)))


static func _hex(v: Variant) -> bool:
	return v is String and v.length() == 64 and v.is_valid_hex_number(false) and v.to_lower() == v


static func _coords(p: Vector2) -> Array:
	return [p.x, p.y]


func snapshot_row(token: String) -> Dictionary:
	if marker().is_empty():
		return {}
	return {"id": token, "device": _device.id, "home": _world.level_id, "station": _facility_id,
		"station_world": _coords(_points[0]), "field": _field_id, "cell": _route_wire.back().duplicate(),
		"item": _item, "unit": _unit, "route": _route_wire.duplicate(true), "route_id": _route_id,
		"phase": String(_phase), "position": _coords(_at), "next": _next, "work": _work, "paused": _paused,
		"cancelled": _cancelled, "grade": _device.grade, "capacity": _device.capacity, "cargo": _device.cargo.duplicate(),
		"used": _device.cargo_used, "zones": _device.zones.duplicate(true)}


static func validate_row(raw: Variant, world: WorldState, regions: Dictionary) -> Dictionary:
	if not raw is Dictionary or world == null or raw.size() != ROW_KEYS.size():
		return {}
	for key in ROW_KEYS:
		if not raw.has(key):
			return {}
	var geo := world.water.geo
	if geo == null or world.generator_version != Geo.CONTINUITY or not _int(raw.home, 1, 20) \
			or not world.visited.has(int(raw.home)) or not raw.device is String or not raw.device.begins_with("dev_") \
			or raw.device.length() > 24 or not raw.device.substr(4).is_valid_int() or int(raw.device.substr(4)) < 0 \
			or str(int(raw.device.substr(4))) != raw.device.substr(4) or not _hex(raw.id) or not _hex(raw.route_id) \
			or not raw.station is String or not raw.field is String or raw.field.length() > Geo.MAX_FIELD_ID_LENGTH \
			or not raw.item is String or WorldState.Water.GOODS.has(raw.item) or not world.item_units.has(raw.item) \
			or not world.item_materials.has(raw.item) or not (raw.phase in ["outbound", "pickup", "return", "unload"]) \
			or not raw.paused is bool or not raw.cancelled is bool or not _int(raw.grade, 0, Auto.SPEED.size() - 1):
		return {}
	var grade := int(raw.grade)
	if not _int(raw.capacity, Rules.RECIPES[Rules.RECIPE_SWEEPER].capacity + grade,
			Rules.RECIPES[Rules.RECIPE_SWEEPER].capacity + grade) \
			or not _int(raw.unit, world.unit_of(raw.item), world.unit_of(raw.item)) \
			or not _int(raw.unit, 1, int(raw.capacity)) or not _int(raw.used, 0, int(raw.unit)) \
			or not _int(raw.work, 0, Auto.PICK_TICKS[grade]):
		return {}
	if not _pair(raw.station_world) or not _pair(raw.position) or not _pair(raw.cell) \
			or not raw.route is Array or raw.route.size() < 2 or raw.route.size() > Plan.MAX_ROUTE_CELLS \
			or not _int(raw.next, 0, raw.route.size()) or not raw.cargo is Dictionary \
			or not raw.zones is Dictionary or raw.zones.size() > 20:
		return {}
	var home := int(raw.home)
	var site := _validated_site(world, home, raw.station, regions)
	if site.is_empty() or raw.unit > site.input_limit \
			or (not site.accepted_items.is_empty() and not site.accepted_items.has(raw.item)):
		return {}
	var station := geo.locate(home, site.pos)
	if station.get("id") != home or station.get("position") != site.pos \
			or station.get("world_position") != Vector2(raw.station_world[0], raw.station_world[1]):
		return {}
	var target := geo.field_item(raw.field)
	if target.get("id") != raw.field or target.get("item_id") != raw.item \
			or target.get("owner") != home or target.get("kind") != "waste" \
			or not is_same(target.get("remaining"), 1) or Plan.NATIVE.has_point(target.position) \
			or not _int(raw.cell[0], target.cell.x, target.cell.x) \
			or not _int(raw.cell[1], target.cell.y, target.cell.y):
		return {}
	var cells: Array[Vector2i] = []
	var size := geo.world_size
	for p in raw.route:
		if not _pair(p) or not _int(p[0], 0, size.x - 1) or not _int(p[1], 0, size.y - 1):
			return {}
		cells.append(Vector2i(int(p[0]), int(p[1])))
	var back := cells.duplicate()
	back.reverse()
	var points := _verify_chain(geo, home, station, target.cell, {"outbound": cells, "return": back})
	if points.is_empty() or raw.route_id != route_key(cells):
		return {}
	var position := Vector2(raw.position[0], raw.position[1])
	var next := int(raw.next)
	var work := int(raw.work)
	var used := int(raw.used)
	var unit := int(raw.unit)
	var phases := String(raw.phase)
	if used > 0:
		if raw.cargo.size() != 1 or not _int(raw.cargo.get(raw.item), 1, 1) \
				or used != unit or work != Auto.PICK_TICKS[grade] \
				or phases not in ["return", "unload"] or not is_same(world.field_taken.get(raw.field), true):
			return {}
	elif not raw.cargo.is_empty() or work == Auto.PICK_TICKS[grade]:
		return {}
	match phases:
		"outbound":
			if next < 1 or work != 0 or not _on_segment(position, points[next - 1], points[next], size):
				return {}
		"pickup":
			if next != points.size() - 1 or position != points[-1]:
				return {}
		"return":
			if next >= points.size() - 1 or not _on_segment(position, points[next + 1], points[next], size):
				return {}
		"unload":
			if next != 0 or position != points[0]:
				return {}
	var zones := {}
	for key in raw.zones:
		if not key is String or not key.is_valid_int() or str(int(key)) != key \
				or int(key) < 1 or int(key) > 20:
			return {}
		var row = raw.zones[key]
		if not row is Dictionary or row.size() != 2 or not _pair([row.get("x"), row.get("y")]) \
				or not Plan.NATIVE.has_point(Vector2(row.x, row.y)):
			return {}
		zones[key] = {"x": float(row.x), "y": float(row.y)}
	var wire := []
	for cell: Vector2i in cells:
		wire.append([cell.x, cell.y])
	return {"id": raw.id, "device": raw.device, "home": home, "station": raw.station,
		"station_world": _coords(points[0]), "field": raw.field, "cell": wire.back().duplicate(),
		"item": raw.item, "unit": unit, "route": wire, "route_id": raw.route_id, "phase": phases,
		"position": _coords(position), "next": next, "work": work, "paused": raw.paused,
		"cancelled": raw.cancelled, "grade": grade, "capacity": int(raw.capacity),
		"cargo": {} if used == 0 else {raw.item: 1}, "used": used, "zones": zones}


## Remote site requires the validated real region row and canonical station definition.
static func _validated_site(world: WorldState, home: int, station: String, regions: Dictionary) -> Dictionary:
	if home == world.level_id:
		return world.facilities.get(station, {}) if world.facilities.size() == 1 else {}
	var region = regions.get(str(home))
	if not region is Dictionary or region.get("level_id") != home \
			or region.get("world_seed") != world.world_seed \
			or region.get("generator_version") != world.generator_version \
			or not region.get("facilities") is Array or region.facilities.size() != 1:
		return {}
	var saved = region.facilities[0]
	if not saved is Dictionary or saved.get("id") != station \
			or not _pair([saved.get("x"), saved.get("y")]) or not _int(saved.get("input_limit"), 1, 4096):
		return {}
	var cfg := world.water.geo.center_config(home, false)
	var authentic: Array = cfg.get("facilities", [])
	if authentic.size() != 1 or authentic[0].id != station:
		return {}
	return {"pos": Vector2(saved.x, saved.y), "input_limit": int(saved.input_limit),
		"accepted_items": authentic[0].get("accepted_items", {})}


static func _on_segment(p: Vector2, a: Vector2, b: Vector2, size: Vector2i) -> bool:
	if not Rect2(Vector2.ZERO, Vector2(size)).has_point(p):
		return false
	# 本地名的半开归属区域本身不跨经线，行走段不能把跨区绕回当合法。
	return p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)) <= 0.0001


func _restore_checked(sim: Simulation, authority: Callable, row: Dictionary) -> void:
	_sim = weakref(sim)
	_world = sim.state if sim.state.level_id == row.home else sim._remote.running[str(row.home)]
	_geo = sim.state.water.geo
	_facility_id = row.station
	_dock = _world.facilities[_facility_id].pos
	_field_id = row.field
	_item = row.item
	_unit = row.unit
	_device = {"id": row.device, "grade": row.grade, "capacity": row.capacity,
		"cargo": row.cargo.duplicate(), "cargo_used": row.used, "zones": row.zones.duplicate(true), "stationed": true}
	_route_wire = row.route.duplicate(true)
	_route_id = row.route_id
	_context = authority
	_points = PackedVector2Array([Vector2(row.station_world[0], row.station_world[1])])
	for coord: Array in row.route:
		_points.append(Vector2(coord[0], coord[1]) + CENTRE)
	_at = Vector2(row.position[0], row.position[1])
	_next = row.next
	_work = row.work
	_last = sim.state.tick
	_paused = row.paused
	_cancelled = row.cancelled
	_phase = StringName(row.phase)
