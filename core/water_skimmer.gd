extends RefCounted

## T/U：首区一台清扫艇，付费加装深潜转子后仍优先按原浅水路线运行。权威航图来自同一世界的西水，不从当前区域的旱地图寻路。
## progress 为与泊口之间的实际航行步数，位置沿四邻折线插值；往返、存取共用同一条路。
const Water := preload("res://systems/world/waterways.gd")
const Sites := preload("res://core/refinery_sites.gd")
const EDGE_TICKS := [12, 10, 9, 8, 7]
const PICK_TICKS := preload("res://data/automation_rules.gd").PICK_TICKS
const VERSION := 1
const DIRECTIONS := [Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN, Vector2i.RIGHT]
const HALF := Vector2(0.5, 0.5)
var _seed := -1
var _owner := 0
var _water_id := 0
var _terrain: TestMap
var _last_tick := 0
var _revision := 0
var _restored := false
var _routes := {}
var _order := []
var _boat := {}
var _grade := -1
var _deep_grade := -1
var _collected := 0
var _unloaded := 0


func setup(seed: int) -> void:
	if _seed < 0:
		_seed = seed


func bind_active(world: WorldState) -> bool:
	if world == null or world.skimmer != self or world.world_seed != _seed or world.water.world_seed != _seed \
			or (not _boat.is_empty() and _water_id != world.water.get_instance_id()):
		return false
	_owner = world.get_instance_id()
	_water_id = world.water.get_instance_id()
	_terrain = Sites.terrain(world) if world.water.active else null
	return true


func _owns(world: WorldState) -> bool:
	return world != null and world.skimmer == self and _seed >= 0 and world.world_seed == _seed \
		and world.get_instance_id() == _owner and world.water.get_instance_id() == _water_id and world.water.world_seed == _seed


func has_buffered() -> bool:
	return not _boat.is_empty() and not _boat.cargo.is_empty()


func cargo() -> Dictionary:
	return _boat.cargo.duplicate() if has_buffered() else {}


## 仅本次运行流水；载入旧艇时不伪造一次打捞。
func totals() -> Dictionary:
	return {"collected": _collected, "unloaded": _unloaded}


static func _surface(row: Dictionary, water) -> bool:
	return water.find_layer(row.id) == Water.SURFACE


## 每份固定原图只在安装和读档时重建。缺少任一目标的实际路径则拒绝，不把不可达当作已清理。
static func _paths(water, deep := false) -> Dictionary:
	var dock: Vector2 = water.skimmer_dock()
	if not dock.is_finite():
		return {}
	var origin := Vector2i(dock.floor())
	var queue: Array[Vector2i] = [origin]
	var parent := {origin: origin}
	var head := 0
	while head < queue.size():
		var cell := queue[head]
		head += 1
		for dir in DIRECTIONS:
			var next: Vector2i = cell + dir
			var code: int = water.skimmer_depth(next)
			if not parent.has(next) and (code == Water.SURFACE or (deep and code == Water.DEEP)):
				parent[next] = cell
				queue.append(next)
	var routes := {}
	for id in water.finds:
		var row: Dictionary = water.finds[id]
		if (Water.item_layer(row.item_id) == Water.DEEP) != deep:
			continue
		var cell := Vector2i(row.position.floor())
		if not _valid_cell(water, row, deep) or not parent.has(cell) or cell == origin or row.position != Vector2(cell) + HALF:
			return {}
		var path: Array[Vector2] = []
		while cell != origin:
			path.append(Vector2(cell) + HALF)
			cell = parent[cell]
		path.append(dock)
		path.reverse()
		routes[id] = path
	return routes


static func _valid_cell(water, row: Dictionary, deep: bool) -> bool:
	var layer: int = water.find_layer(row.id)
	# deep 是独立的转子改装资格；玩家下潜、上浮都不改变艇的作业范围。
	return layer == Water.SURFACE or (deep and layer == Water.DEEP and water.equipment == Water.DEEP)


static func _wreck(water, id: String) -> bool:
	return not id.is_empty() and Water.item_layer(water.finds[id].item_id) == Water.DEEP


static func _before(water, routes: Dictionary, a: String, b: String) -> bool:
	if _wreck(water, a) != _wreck(water, b):
		return _wreck(water, b)
	return a < b if routes[a].size() == routes[b].size() else routes[a].size() < routes[b].size()


func _install(water, boat: Dictionary, routes: Dictionary, grade: int, tick: int) -> void:
	_boat = boat
	_grade = grade
	_deep_grade = _grade_of(boat.deep.rotor, "precision_rotor") if boat.has("deep") else -1
	_water_id = water.get_instance_id()
	_last_tick = tick
	_routes = routes
	_order = routes.keys()
	_order.sort_custom(func(a, b): return _before(water, _routes, a, b))


func _next(water) -> String:
	for id in _order:
		if not water.taken.has(id):
			return id
	return ""


func can_idle_skip(world: WorldState) -> bool:
	if not _owns(world):
		return false
	if _boat.is_empty():
		return true
	var water := world.water
	if not water.skimmer_dock().is_finite() or water.equipment < (Water.DEEP if _deep_grade >= 0 else Water.SURFACE):
		return false
	if _boat.phase == "idle":
		return not _boat.working or _next(water).is_empty()
	# 满站等泊才允许静止。关电导致的在制、尚未正式试投产、暂借预留的空位都不满足。
	var id: String = _boat.target_id
	if _boat.phase != "blocked" or _boat.progress != 0 or _boat.cargo.size() != 1 or not _routes.has(id) \
			or not water.taken.has(id) or not water.finds.has(id) or world.ports.needs_home() \
			or not water.skimmer_station_stalled(world):
		return false
	var row: Dictionary = water.finds[id]
	var slot: int = Water.GOODS[row.item_id].units
	return _valid_cell(water, row, _deep_grade >= 0) and row.position == _routes[id].back() \
		and _routes[id].front() == water.skimmer_dock() and is_same(_boat.cargo.get(row.item_id), 1) \
		and water.station.input_limit - world.facility_input_used(water.station) < slot


## 仅在 Simulation 核对整个区间的外部消费者和交易边界后同步本艇时钟。
func advance_idle(world: WorldState, from_tick: Variant) -> bool:
	if not from_tick is int or from_tick < 0 or not _owns(world) or world.tick <= from_tick or world.tick > WorldState.MAX_TICK:
		return false
	if _boat.is_empty():
		return true
	if _last_tick != from_tick or not can_idle_skip(world):
		return false
	_last_tick = world.tick
	return true


static func _grade_of(value: Variant, kind := "casing") -> int:
	if value is String:
		for i in EDGE_TICKS.size():
			if value == "%s/%d" % [kind, i]:
				return i
	return -1


static func _stock(world: WorldState, key: String) -> int:
	if not world.industry.discovered.has(key.get_slice("/", 0)) or world.industry.products.is_read_only():
		return 0
	return maxi(0, int(world.industry.products.get(key, 0)) - world.industry.production.reserved(key))


static func _home(world: WorldState) -> bool:
	return world.level_id == 1 and world.map_id == "level_1" and world.water.active and world.water.skimmer_dock().is_finite()


static func _near(world: WorldState, map: TestMap) -> bool:
	var pos: Vector2 = world.robot.pos
	return map != null and pos.distance_to(Water.SHORE) <= 1.800004 \
		and world.water.can_stand(map, pos, world.robot.radius) and map.clear_segment(pos, Water.SHORE)


func _parked() -> bool:
	return not _boat.is_empty() and _boat.phase == "idle" and not _boat.working and _boat.cargo.is_empty() \
		and _boat.progress == 0 and _boat.picked == 0 and _boat.target_id == ""


func _position(dock: Vector2, grade: int) -> Vector2:
	if _boat.progress == 0:
		return dock
	var path: Array = _routes[_boat.target_id]
	var span: int = EDGE_TICKS[grade]
	var edge := floori(float(_boat.progress) / span)
	var part: int = _boat.progress % span
	return path[edge] if part == 0 else path[edge].lerp(path[edge + 1], float(part) / span)


func marker(world: WorldState) -> Dictionary:
	if not _owns(world) or _boat.is_empty():
		return {}
	var dock: Vector2 = world.water.skimmer_dock()
	var target: Vector2 = _routes[_boat.target_id].back() if _boat.target_id != "" else Vector2.INF
	var target_deep := _wreck(world.water, _boat.target_id)
	var position := _position(dock, _deep_grade if target_deep else _grade)
	var depth: int = world.water.skimmer_depth(Vector2i(position.floor()))
	var submerged := target_deep and _deep_grade >= 0 and depth == Water.DEEP
	var remaining := 0
	var deep_remaining := 0
	for id in world.water.finds:
		if world.water.taken.has(id):
			continue
		if _wreck(world.water, id):
			deep_remaining += 1
		else:
			remaining += 1
	return {"installed": true, "position": position, "dock": dock, "grade": _grade, "casing": _boat.casing,
		"upgraded": _deep_grade >= 0, "deep_grade": _deep_grade, "rotor": _boat.get("deep", {}).get("rotor", ""),
		"target_deep": target_deep, "submerged": submerged, "depth": depth,
		"max_depth": Water.DEEP if _deep_grade >= 0 else Water.SURFACE,
		"layer": Water.DEEP if submerged else Water.SURFACE,
		"deep_remaining": deep_remaining, "deep_edge_ticks": EDGE_TICKS[_deep_grade] if _deep_grade >= 0 else 0,
		"deep_pick_ticks": PICK_TICKS[_deep_grade] if _deep_grade >= 0 else 0,
		"working": _boat.working, "phase": _boat.phase, "target_id": _boat.target_id, "target": target,
		"cargo": cargo(), "remaining": remaining, "edge_ticks": EDGE_TICKS[_grade], "pick_ticks": PICK_TICKS[_grade]}


func view(world: WorldState) -> Dictionary:
	if not _owns(world):
		return {}
	var home := _home(world)
	var near := home and _near(world, _terrain)
	var row := {"world_seed": _seed, "level_id": world.level_id, "supported": home, "within_range": near,
		"gear": world.water.equipment, "installed": false, "casings": {}, "working": false, "phase": "idle",
		"position": Vector2.INF, "dock": world.water.skimmer_dock(), "target_id": "", "target": Vector2.INF,
		"cargo": {}, "remaining": 0, "grade": -1, "casing": "", "edge_ticks": 0, "pick_ticks": 0,
		"build_reason": &"wrong_region", "working_quote": {}, "upgraded": false, "rotor": "", "rotors": {},
		"deep_grade": -1, "deep_remaining": 0, "deep_edge_ticks": 0, "deep_pick_ticks": 0, "target_deep": false,
		"submerged": false, "depth": Water.LAND, "max_depth": Water.LAND, "layer": Water.LAND,
		"upgrade_reason": &"wrong_region"}
	if _boat.is_empty():
		for id in world.water.finds:
			if world.water.taken.has(id):
				continue
			if _wreck(world.water, id):
				row.deep_remaining += 1
			elif _surface(world.water.finds[id], world.water):
				row.remaining += 1
		for i in EDGE_TICKS.size():
			var key := "casing/%d" % i
			var count := _stock(world, key)
			if count > 0:
				row.casings[key] = count
	else:
		row.merge(marker(world), true)
		if not row.upgraded:
			for i in EDGE_TICKS.size():
				var key := "precision_rotor/%d" % i
				var count := _stock(world, key)
				if count > 0:
					row.rotors[key] = count
		row.working_quote = quote(world, _terrain, {"action": "set_working", "working": not _boat.working})
	if home:
		if not row.installed:
			row.upgrade_reason = &"not_built"
		elif row.upgraded:
			row.upgrade_reason = &"already_upgraded"
		elif row.gear != Water.DEEP:
			row.upgrade_reason = &"needs_dive"
		elif not near:
			row.upgrade_reason = &"out_of_range"
		elif not _parked():
			row.upgrade_reason = &"not_idle"
		elif row.rotors.is_empty():
			row.upgrade_reason = &"insufficient_products"
		else:
			row.upgrade_reason = &"ok"
		if row.installed:
			row.build_reason = &"already_built"
		elif row.gear < Water.SURFACE:
			row.build_reason = &"needs_float"
		elif not near:
			row.build_reason = &"out_of_range"
		elif row.casings.is_empty():
			row.build_reason = &"insufficient_products"
		else:
			row.build_reason = &"ok"
	return row


func quote(world: WorldState, map: TestMap, request: Variant) -> Dictionary:
	if not _owns(world) or map == null or not _home(world) or world.water.equipment < Water.SURFACE \
			or not request is Dictionary or request.size() != 2 or not request.get("action") is String:
		return {}
	for key in request:
		if not key is String:
			return {}
	var q := {"world_seed": _seed, "level_id": 1, "action": request.action, "dock": world.water.skimmer_dock()}
	match request.action:
		"build":
			var grade := _grade_of(request.get("casing"))
			if grade < 0 or not _boat.is_empty() or not _near(world, map) or not _near(world, _terrain):
				return {}
			var count := _stock(world, request.casing)
			if count < 1:
				return {}
			q.merge({"casing": request.casing, "grade": grade, "available": count, "quantity": 1, "price": 0,
				"edge_ticks": EDGE_TICKS[grade], "pick_ticks": PICK_TICKS[grade]})
		"upgrade":
			var grade := _grade_of(request.get("rotor"), "precision_rotor")
			if grade < 0 or _deep_grade >= 0 or world.water.equipment != Water.DEEP or not _parked() \
					or not _near(world, map) or not _near(world, _terrain):
				return {}
			var count := _stock(world, request.rotor)
			if count < 1:
				return {}
			q.merge({"casing": _boat.casing, "rotor": request.rotor, "grade": grade,
				"available": count, "quantity": 1, "price": 0, "edge_ticks": EDGE_TICKS[grade], "pick_ticks": PICK_TICKS[grade]})
		"set_working":
			if _boat.is_empty() or not request.get("working") is bool or request.working == _boat.working:
				return {}
			q.merge({"casing": _boat.casing, "working": request.working})
		_:
			return {}
	q["quote_id"] = JSON.stringify([_owner, get_instance_id(), _revision, q], "", true, true).sha256_text()
	return q


static func _fail(code: StringName) -> Dictionary:
	return {"ok": false, "code": code, "events": [], "data": {}}


static func _event(tick: int, kind: StringName, data: Dictionary) -> Dictionary:
	data.merge({"facility_id": Water.WET, "level_id": 1})
	return {"type": kind, "tick": tick, "payload": data}


func command(world: WorldState, map: TestMap, payload: Variant) -> Dictionary:
	if not payload is Dictionary or not payload.get("action") is String:
		return _fail(&"invalid_payload")
	var request := {"action": payload.action}
	var key := str({"build": "casing", "upgrade": "rotor"}.get(payload.action, "working"))
	request[key] = payload.get(key)
	var q := quote(world, map, request)
	if q.is_empty() or q.size() != payload.size() or (_last_tick != world.tick and not can_idle_skip(world)):
		return _fail(&"quote_changed")
	for field in payload:
		if not field is String or not q.has(field) or not is_same(q[field], payload[field]):
			return _fail(&"quote_changed")
	var event: Dictionary
	if q.action == "build":
		var routes := _paths(world.water)
		if routes.is_empty():
			return _fail(&"quote_changed")
		var products := world.industry.products
		products[q.casing] -= 1
		if products[q.casing] == 0:
			products.erase(q.casing)
		_install(world.water, {"version": VERSION, "world_seed": _seed, "casing": q.casing,
			"built_tick": world.tick, "working": false, "phase": "idle", "target_id": "",
			"progress": 0, "picked": 0, "cargo": {}}, routes, q.grade, world.tick)
		event = _event(world.tick, &"skimmer_built", {"casing": q.casing, "quantity": 1, "position": q.dock})
	elif q.action == "upgrade":
		# 只为沉船增加深水航线。浅水目标沿用旧航图与船壳时长，旧货物不重新生成。
		var added := _paths(world.water, true)
		if added.is_empty():
			return _fail(&"quote_changed")
		var products := world.industry.products
		products[q.rotor] -= 1
		if products[q.rotor] == 0:
			products.erase(q.rotor)
		_boat["deep"] = {"rotor": q.rotor, "upgraded_tick": world.tick}
		_routes.merge(added)
		_install(world.water, _boat, _routes, _grade, world.tick)
		event = _event(world.tick, &"skimmer_upgraded", {"rotor": q.rotor, "quantity": 1, "position": q.dock})
	else:
		_boat.working = q.working
		if not q.working and _boat.phase in ["outbound", "picking"]:
			_boat.phase = "returning"
			_boat.picked = 0
		event = _event(world.tick, &"skimmer_working", {"working": q.working})
	_last_tick = world.tick
	_revision += 1
	return {"ok": true, "code": OK, "events": [event], "data": event.payload.duplicate(true)}


func _receipt(world: WorldState, kind: StringName, item: String, pos: Vector2) -> Dictionary:
	return _event(world.tick, kind, {"waste_id": _boat.target_id, "item_id": item,
		"quantity": 1, "position": pos, "automatic": true})


func _dock(world: WorldState, events: Array) -> void:
	if has_buffered():
		var item: String = _boat.cargo.keys()[0]
		var moved := world.transfer_batch(_boat.cargo, world.water.station)
		if moved.moved.is_empty():
			_boat.phase = "blocked"
			return
		_unloaded += 1
		events.append(_receipt(world, &"skimmer_unloaded", item, world.water.skimmer_dock()))
	_boat.phase = "idle"
	_boat.target_id = ""
	_boat.picked = 0


func step(world: WorldState, events: Array) -> bool:
	if _boat.is_empty():
		return true
	if not _owns(world) or events.is_read_only() or world.tick <= _last_tick \
			or (world.tick != _last_tick + 1 and not can_idle_skip(world)):
		return false
	var water := world.water
	if not water.skimmer_dock().is_finite() or water.equipment < (Water.DEEP if _deep_grade >= 0 else Water.SURFACE):
		return false
	_last_tick = world.tick
	if _boat.phase == "idle":
		if not _boat.working:
			return true
		_boat.target_id = _next(water)
		if _boat.target_id == "":
			return true
		_boat.phase = "outbound"
	var id: String = _boat.target_id
	var grade := _deep_grade if _wreck(water, id) else _grade
	# 玩家同一步先取走目标，艇空舱原路回泊，不在新目标或岸口瞬移。
	if _boat.phase in ["outbound", "picking"] and water.taken.has(id):
		_boat.phase = "returning"
		_boat.picked = 0
	match _boat.phase:
		"outbound":
			_boat.progress += 1
			if _boat.progress == (_routes[id].size() - 1) * EDGE_TICKS[grade]:
				_boat.phase = "picking"
		"picking":
			_boat.picked += 1
			if _boat.picked == PICK_TICKS[grade]:
				var row: Dictionary = water.finds[id]
				if not _valid_cell(water, row, _deep_grade >= 0) or row.position != _routes[id].back() or not _boat.cargo.is_empty():
					return false
				if not water.take_find(id, Water.item_layer(row.item_id)):
					return false
				_boat.cargo[row.item_id] = 1
				_boat.phase = "returning"
				_collected += 1
				events.append(_receipt(world, &"skimmer_collected", row.item_id, row.position))
		"returning":
			_boat.progress -= 1
			if _boat.progress == 0:
				_dock(world, events)
		"blocked":
			_dock(world, events)
	return true


func snapshot() -> Dictionary:
	return _boat.duplicate(true)


static func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and value >= low and value <= high and int(value) == value


## 只存可验证的整数进度和一件原货。不可持久化任意位置、路线、桥段、速度、容量或虚假卸货流水。
static func _valid(world: WorldState, raw: Dictionary, routes: Dictionary, grade: int) -> bool:
	var age := world.tick - int(raw.deep.upgraded_tick if raw.has("deep") else raw.built_tick)
	var id: String = raw.target_id
	if raw.phase == "idle":
		return id.is_empty() and raw.cargo.is_empty() and raw.progress == 0 and raw.picked == 0
	if not routes.has(id):
		return false
	# 原生湿件只减不增。选定目标时，所有比它近的原生件必然已被收走。
	for other in routes:
		if not world.water.taken.has(other) and _before(world.water, routes, other, id):
			return false
	var distance: int = (routes[id].size() - 1) * EDGE_TICKS[grade]
	var effort: int = PICK_TICKS[grade]
	var taken := world.water.taken.has(id)
	if raw.phase == "outbound":
		return raw.working and not taken and raw.cargo.is_empty() and raw.picked == 0 \
			and raw.progress >= 1 and raw.progress < distance and raw.progress <= age
	if raw.phase == "picking":
		return raw.working and not taken and raw.cargo.is_empty() and raw.progress == distance \
			and raw.picked < effort and distance + raw.picked <= age
	if raw.phase not in ["returning", "blocked"] or (raw.phase == "blocked") != (raw.progress == 0):
		return false
	if raw.cargo.is_empty():
		# 主动召回可在目标中心空返，但目标尚在。玩家抢先拾取时，
		# 艇在同一步已返航一拍；仍在中心且目标已消失只能是带货返航。
		if taken and (raw.progress >= distance or raw.progress + 2 > age):
			return false
		return raw.phase == "returning" and raw.picked == 0 and raw.progress <= mini(distance, age)
	var item: String = world.water.finds[id].item_id
	return taken and raw.cargo.size() == 1 and raw.cargo.keys()[0] is String and _integer(raw.cargo.get(item), 1, 1) \
		and raw.picked == effort and raw.progress <= distance and 2 * distance + effort - raw.progress <= age


func restore(world: WorldState, raw: Variant, version: int) -> bool:
	if world == null or world.skimmer != self or world.world_seed != _seed or _restored or not _boat.is_empty() \
			or version < 3 or version > WorldState.SCHEMA_VERSION:
		return false
	if raw == null:
		_restored = true
		_last_tick = world.tick
		return true
	if version < 30 or not raw is Dictionary or raw.size() != 10 + int(raw.has("deep")) or not _integer(raw.get("version"), VERSION, VERSION) \
			or not _integer(raw.get("world_seed"), _seed, _seed) or not _integer(raw.get("built_tick"), 0, world.tick) \
			or not raw.get("working") is bool or not raw.get("phase") is String or not raw.get("target_id") is String \
			or not _integer(raw.get("progress"), 0, world.tick) or not _integer(raw.get("picked"), 0, world.tick) \
			or not raw.get("cargo") is Dictionary or not world.industry.discovered.has("casing") \
			or world.water.equipment < Water.SURFACE or world.water.world_seed != _seed:
		return false
	for key in raw:
		if not key is String:
			return false
	var grade := _grade_of(raw.get("casing"))
	var routes := _paths(world.water)
	if grade < 0 or routes.is_empty():
		return false
	if raw.has("deep"):
		var deep = raw.deep
		if version < 31 or not deep is Dictionary or deep.size() != 2 or world.water.equipment != Water.DEEP \
				or not world.industry.discovered.has("precision_rotor") or _grade_of(deep.get("rotor"), "precision_rotor") < 0 \
				or not _integer(deep.get("upgraded_tick"), int(raw.built_tick), world.tick):
			return false
		for field in deep:
			if not field is String:
				return false
		var added := _paths(world.water, true)
		if added.is_empty():
			return false
		routes.merge(added)
		if routes.has(raw.target_id) and _wreck(world.water, raw.target_id):
			grade = _grade_of(deep.rotor, "precision_rotor")
	if not _valid(world, raw, routes, grade):
		return false
	var boat: Dictionary = raw.duplicate(true)
	if raw.has("deep"):
		boat.deep.upgraded_tick = int(raw.deep.upgraded_tick)
	for key in ["version", "world_seed", "built_tick", "progress", "picked"]:
		boat[key] = int(boat[key])
	if not boat.cargo.is_empty():
		boat.cargo[boat.cargo.keys()[0]] = 1
	_install(world.water, boat, routes, _grade_of(raw.casing), world.tick)
	_restored = true
	return true
