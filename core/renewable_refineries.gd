extends RefCounted

## 06.2 / G07 独立于普通处理场、原料配送包和跨区废品货车。
## 每个已访问区域一台；所有区域按固定顺序从同一库存扣料并接收同一电网的工作量。
const A := preload("res://data/automation_rules.gd")
const R := preload("res://data/industry_rules.gd")
const Work := preload("res://core/powered_work.gd")
const Sites := preload("res://core/refinery_sites.gd")
const VERSION := 1
const PERIOD := 90
const INPUT := R.REFINING_BATCH.plant_fiber
const OUTPUT := R.REFINING_BATCH.bio_resin
const CAPACITY := OUTPUT * 2
const FIBER := "plant_fiber"
const RESIN := "bio_resin"
const LIMIT := 2147483647
var _seed := -1
var _active_id := 0
var _sites := {}
var _order := []
var _routes := {}
var _revision := {}
var _ready := false
var _pending := []
var _last_tick := 0
var _restored := false


func setup(world_seed: int) -> void:
	if _seed < 0:
		_seed = world_seed


## 精炼账本由多区共享，只有当前活动区可改站址。离区后旧 WorldState 仍可能持有本对象。
func bind_active(world: WorldState) -> void:
	if _owns(world) and not _ready:
		_active_id = world.get_instance_id()


func snapshot() -> Dictionary:
	return {"version": VERSION, "world_seed": _seed, "sites": _sites.duplicate(true)}


func position_for(level: int) -> Vector2:
	var s: Dictionary = _sites.get(str(level), {})
	return Vector2.INF if s.is_empty() else Vector2(s.x + 0.5, s.y + 0.5)


func bound_depot(level: int) -> int:
	return _sites.get(str(level), {}).get("link", {}).get("index", -1)


func can_idle_skip() -> bool:
	return _sites.is_empty() and not _ready


func prepared_count(world: WorldState) -> int:
	return _pending.size() if _ready and world.refineries == self and _last_tick == world.tick else 0


static func _fail(code: StringName) -> Dictionary:
	return {"ok": false, "code": code, "data": {}, "events": []}


static func _event(tick: int, level: int, kind: StringName, data: Dictionary) -> Dictionary:
	data["level_id"] = level
	data["facility_id"] = "refiner_%02d_01" % level
	return {"type": kind, "tick": tick, "payload": data}


static func _ok(world: WorldState, kind: StringName, data: Dictionary) -> Dictionary:
	var event := _event(world.tick, world.level_id, kind, data)
	return {"ok": true, "code": OK, "data": data.duplicate(true), "events": [event]}


func _owns(world: WorldState) -> bool:
	return world != null and world.refineries == self and _seed >= 0 and world.world_seed == _seed


func _reindex() -> void:
	_order = _sites.keys()
	_order.sort_custom(func(a, b): return int(a) < int(b))


static func _kit(value: Variant) -> bool:
	if value is String:
		for grade in R.GRADES.size():
			if value == "factory_kit/%d" % grade:
				return true
	return false


static func _available(world: WorldState, key: String) -> int:
	if not world.industry.discovered.has("factory_kit") or world.industry.products.is_read_only():
		return 0
	return maxi(0, int(world.industry.products.get(key, 0)) - world.industry.production.reserved(key))


## 任一实物转移或重接线都会更换本区凭据，杜绝重复提交（即使状态随后看似相同）。
func _touch(key: String) -> void:
	_revision[key] = int(_revision.get(key, 0)) + 1


func _seal(world: WorldState, action: String, data: Dictionary) -> Dictionary:
	data["world_seed"] = _seed
	data["level_id"] = world.level_id
	data["action"] = action
	var key := str(world.level_id)
	var scope := "%d:%d:%d:" % [world.get_instance_id(), get_instance_id(), _revision.get(key, 0)]
	data["quote_id"] = (scope + JSON.stringify(data, "", true, true)).sha256_text()
	return data


static func _matches(expected: Dictionary, payload: Dictionary) -> bool:
	if expected.is_empty() or expected.size() != payload.size():
		return false
	for key in payload:
		if not key is String or not expected.has(key) or typeof(expected[key]) != typeof(payload[key]):
			return false
		if expected[key] is Array:
			if expected[key].size() != payload[key].size():
				return false
			for i in expected[key].size():
				if not payload[key][i] is Vector2 or payload[key][i] != expected[key][i]:
					return false
		elif payload[key] != expected[key]:
			return false
	return true


func build_quote(world: WorldState, map: TestMap, position: Variant, kit: Variant) -> Dictionary:
	if not _owns(world) or _ready or _sites.has(str(world.level_id)) or not _kit(kit) or not position is Vector2:
		return {}
	var n := _available(world, kit)
	if n == 0 or not Sites.validate(world, map, position):
		return {}
	return _seal(world, "build", {"position": position, "port": Sites.port(position), "kit": kit,
		"available": n, "price": 0, "period_ticks": PERIOD})


func build(world: WorldState, map: TestMap, payload: Dictionary) -> Dictionary:
	var q := build_quote(world, map, payload.get("position"), payload.get("kit"))
	if not _matches(q, payload):
		return _fail(&"quote_changed")
	var products := world.industry.products
	products[q.kit] -= 1
	if products[q.kit] == 0:
		products.erase(q.kit)
	var key := str(world.level_id)
	_sites[key] = {"x": floori(q.position.x), "y": floori(q.position.y), "kit": q.kit, "built_tick": world.tick,
		"enabled": false, "keep": 0, "job": {}, "output": 0, "link": {}}
	_last_tick = world.tick
	_reindex()
	_touch(key)
	return _ok(world, &"refinery_built", {"kit": q.kit, "position": q.position, "quantity": 1})


func configure(world: WorldState, payload: Dictionary) -> Dictionary:
	if payload.size() != 4 or not payload.get("world_seed") is int or not payload.get("level_id") is int \
			or not payload.get("keep") is int or payload.keep < 0 or payload.keep > A.AUTO_STOCK \
			or not payload.get("enabled") is bool:
		return _fail(&"invalid_payload")
	if not _owns(world) or _ready or payload.world_seed != _seed or payload.level_id != world.level_id:
		return _fail(&"quote_changed")
	var s: Dictionary = _sites.get(str(world.level_id), {})
	if s.is_empty():
		return _fail(&"unknown_entity")
	if s.enabled == payload.enabled and s.keep == payload.keep:
		return _fail(&"unchanged")
	s.enabled = payload.enabled
	s.keep = payload.keep
	_touch(str(world.level_id))
	return _ok(world, &"refinery_changed", {"enabled": s.enabled, "keep": s.keep})


## 已扣的输入只在 job 中，空线也须明确解绑；不把暂停或到站受阻当作已清空。
func _move_reason(world: WorldState, s: Dictionary) -> StringName:
	if s.is_empty() or world.get_instance_id() != _active_id:
		return &"unknown_entity"
	var key := str(world.level_id)
	if _ready or key in _pending or _last_tick != world.tick:
		return &"busy"
	if not s.link.is_empty() or _routes.has(key):
		return &"connected"
	if not s.job.is_empty():
		return &"processing"
	if s.output != 0:
		return &"output"
	return &"ok"


func move_quote(world: WorldState, map: TestMap, position: Variant) -> Dictionary:
	if not _owns(world) or map == null or not position is Vector2:
		return {}
	var s: Dictionary = _sites.get(str(world.level_id), {})
	if _move_reason(world, s) != &"ok":
		return {}
	var origin := position_for(world.level_id)
	var land := Sites.terrain(world)
	if not Sites._clear_peer(position, origin) or not Sites.validate(world, land, origin, false) \
			or not Sites.validate(world, land, position):
		return {}
	return _seal(world, "move", {"facility_id": "refiner_%02d_01" % world.level_id, "from": origin,
		"position": position, "port": Sites.port(position), "price": 0, "kit": s.kit,
		"built_tick": s.built_tick, "keep": s.keep, "enabled": s.enabled})


func move_site(world: WorldState, map: TestMap, payload: Dictionary) -> Dictionary:
	var q := move_quote(world, map, payload.get("position"))
	if not _matches(q, payload):
		return _fail(&"quote_changed")
	var key := str(world.level_id)
	var s: Dictionary = _sites[key]
	s.x = floori(q.position.x)
	s.y = floori(q.position.y)
	_touch(key)
	return _ok(world, &"refinery_moved", {"from": q["from"], "position": q.position, "price": q.price})


func route_quote(world: WorldState, map: TestMap, index: Variant) -> Dictionary:
	if not _owns(world) or _ready or not index is int or not _sites.has(str(world.level_id)) \
			or bound_depot(world.level_id) >= 0:
		return {}
	var route := Sites.route(world, map, position_for(world.level_id), index)
	return {} if route.is_empty() else _seal(world, "connect", route)


func connect_line(world: WorldState, map: TestMap, payload: Dictionary) -> Dictionary:
	var q := route_quote(world, map, payload.get("index"))
	if not _matches(q, payload):
		return _fail(&"quote_changed")
	if world.industry.coins < q.price:
		return _fail(&"insufficient_coins")
	var key := str(world.level_id)
	world.industry.coins -= q.price
	# 保存目标仓格以阻止旧线路绕过迁仓重算。路径只留运行时，读档按地图复算。
	_sites[key].link = {"index": q.index, "x": floori(q.to.x), "y": floori(q.to.y),
		"linked_tick": world.tick, "sent_tick": -1}
	for field in ["quote_id", "action", "level_id", "world_seed"]:
		q.erase(field)
	_routes[key] = q
	_touch(key)
	return _ok(world, &"refinery_connected", {"index": q.index, "price": q.price, "ticks": q.ticks})


func _disconnect_quote(world: WorldState, s: Dictionary) -> Dictionary:
	if _ready or s.link.is_empty() or s.link.sent_tick >= 0:
		return {}
	return _seal(world, "disconnect", {"index": s.link.index, "position": position_for(world.level_id),
		"to": _routes[str(world.level_id)].to, "refund": 0})


func disconnect_line(world: WorldState, payload: Dictionary) -> Dictionary:
	if not _owns(world):
		return _fail(&"quote_changed")
	var key := str(world.level_id)
	var s: Dictionary = _sites.get(key, {})
	if s.is_empty() or s.link.is_empty():
		return _fail(&"quote_changed")
	if s.link.sent_tick >= 0:
		return _fail(&"depot_busy")
	if not _matches(_disconnect_quote(world, s), payload):
		return _fail(&"quote_changed")
	s.link = {}
	_routes.erase(key)
	_touch(key)
	return _ok(world, &"refinery_disconnected", {"index": payload.index, "refund": 0})


## 仅活动玩家可撤回已到站却无法自动入库的原包；不会改变正常收发。
func _return_active(world: WorldState, actor: Simulation) -> bool:
	return _owns(world) and actor != null and actor.state == world and actor._manual_world() \
		and SaveManager.owns_active_session(actor) and not actor._outside_unvisited_center() \
		and world.get_instance_id() == _active_id


func _return_quote(world: WorldState, s: Dictionary, actor: Simulation) -> Dictionary:
	if not _return_active(world, actor) or s.is_empty():
		return {}
	var key := str(world.level_id)
	if _ready or key in _pending or _last_tick != world.tick or s.enabled or not s.job.is_empty() \
			or s.output > CAPACITY - OUTPUT or world.materials.is_read_only():
		return {}
	var link: Dictionary = s.link
	var stock := world.material_count(RESIN)
	if link.get("sent_tick", -1) < 0 or not _routes.has(key) or _remaining(key, world.tick) != 0 \
			or stock <= A.AUTO_STOCK - OUTPUT:
		return {}
	return _seal(world, "return_delivery", {"index": link.index, "position": position_for(world.level_id),
		"to": _routes[key].to, "sent_tick": link.sent_tick, "linked_tick": link.linked_tick,
		"id": RESIN, "quantity": OUTPUT, "refund": 0, "output": s.output, "stock": stock})


func return_delivery(world: WorldState, payload: Dictionary, actor: Simulation) -> Dictionary:
	if not _return_active(world, actor):
		return _fail(&"invalid_command")
	var key := str(world.level_id)
	var s: Dictionary = _sites.get(key, {})
	var q := _return_quote(world, s, actor)
	if not _matches(q, payload):
		return _fail(&"quote_changed")
	# 原线路占用代表整包。只转回本站出料箱，不入总库，也没有旧线费用退款。
	s.output += OUTPUT
	s.link = {}
	_routes.erase(key)
	_touch(key)
	return _ok(world, &"refinery_delivery_returned", {"index": q.index, "sent_tick": q.sent_tick,
		"materials": {RESIN: OUTPUT}, "refund": 0})


func _collect_quote(world: WorldState, s: Dictionary) -> Dictionary:
	if _ready or s.output == 0 or world.materials.is_read_only() or world.material_count(RESIN) > LIMIT - s.output:
		return {}
	return _seal(world, "collect", {"position": position_for(world.level_id), "quantity": s.output, "id": RESIN})


func collect(world: WorldState, payload: Dictionary) -> Dictionary:
	if not _owns(world):
		return _fail(&"quote_changed")
	var key := str(world.level_id)
	var s: Dictionary = _sites.get(key, {})
	if s.is_empty() or not _matches(_collect_quote(world, s), payload):
		return _fail(&"quote_changed")
	var stock := {RESIN: s.output}
	s.output = 0
	world.add_materials(stock)
	_touch(key)
	return _ok(world, &"refinery_collected", {"materials": stock})


func _remaining(key: String, tick: int) -> int:
	var sent: int = _sites[key].link.get("sent_tick", -1)
	return 0 if sent < 0 else maxi(0, _routes[key].ticks - (tick - sent))


func marker(world: WorldState, level: int) -> Dictionary:
	var key := str(level)
	if not _owns(world) or not _sites.has(key):
		return {}
	var position := position_for(level)
	var remaining := _remaining(key, world.tick)
	var in_transit: bool = _sites[key].link.get("sent_tick", -1) >= 0
	return {"position": position, "port": Sites.port(position), "route": _routes.get(key, {}).duplicate(true),
		"packet": OUTPUT if in_transit else 0, "remaining": remaining, "blocked": in_transit and remaining == 0,
		"enabled": _sites[key].enabled}


static func _reason(world: WorldState, s: Dictionary) -> StringName:
	if not s.enabled:
		return &"disabled"
	if not s.job.is_empty():
		return &"working"
	if s.output > CAPACITY - OUTPUT:
		return &"output_full"
	if world.materials.is_read_only() or world.material_count(FIBER) - world.industry.production.reserved(FIBER) < INPUT + s.keep:
		return &"insufficient_materials"
	return &"ready"


## 包已到达但总库装不下时，先报告专线堵塞，避免同时提示取料和补料。
func pending_sites(world: WorldState) -> Array:
	var rows := []
	for key in _order:
		var site: Dictionary = _sites[key]
		var reason := _reason(world, site)
		if site.link.get("sent_tick", -1) >= 0 and _remaining(key, world.tick) == 0:
			reason = &"delivery_wait"
		if reason in [&"delivery_wait", &"output_full", &"insufficient_materials"]:
			rows.append({"level": int(key), "reason": reason})
	return rows


func view(world: WorldState, map: TestMap, actor: Simulation = null) -> Dictionary:
	if not _owns(world):
		return {}
	var s: Dictionary = _sites.get(str(world.level_id), {})
	var supported := Sites.supported(world, map)
	var board := {"world_seed": _seed, "level_id": world.level_id, "supported": supported, "installed": not s.is_empty(),
		"position": Vector2.INF, "port": Vector2.INF, "kit": "", "kits": {}, "enabled": false, "keep": 0,
		"period_ticks": PERIOD, "input": 0, "job": {}, "output": 0, "limit": CAPACITY, "route": {}, "packet": 0,
		"remaining": 0, "blocked": false, "reason": &"not_installed", "collect_quote": {}, "disconnect_quote": {}, "return_quote": {}}
	if s.is_empty():
		for grade in R.GRADES.size():
			var kit := "factory_kit/%d" % grade
			var n := _available(world, kit)
			if n > 0:
				board.kits[kit] = n
		return board
	board.merge(marker(world, world.level_id), true)
	board.kit = s.kit
	board.keep = s.keep
	board.input = 0 if s.job.is_empty() else INPUT
	board.job = s.job.duplicate()
	board.output = s.output
	board.reason = _reason(world, s)
	board["move_reason"] = _move_reason(world, s)
	board.collect_quote = _collect_quote(world, s)
	board.disconnect_quote = _disconnect_quote(world, s)
	board["return_quote"] = _return_quote(world, s, actor)
	return board


static func _integer(v: Variant, low: int, high: int) -> bool:
	return (v is int or v is float) and v >= low and v <= high and int(v) == v


## 绝对派发步号就是唯一在途事实：-1 无货，否则恒为已从站内转移的一整包。
## 满仓等待允许超出旅行时间；存档不能指定额外件数、缩短里程或替换接收仓。
static func _decode_link(world: WorldState, map: TestMap, pos: Vector2, raw: Dictionary,
		built: int, tick: int) -> Dictionary:
	if raw.size() != 5 or not _integer(raw.get("index"), 0, world.logistics.depots.size() - 1) \
			or not _integer(raw.get("linked_tick"), built, tick) or not _integer(raw.get("sent_tick"), -1, tick) \
			or not _integer(raw.get("x"), 0, map.width - 1) or not _integer(raw.get("y"), 0, map.height - 1):
		return {}
	var linked := int(raw.linked_tick)
	var sent := int(raw.sent_tick)
	if sent != -1 and (sent <= linked or sent < built + PERIOD):
		return {}
	var route := Sites.route(world, map, pos, int(raw.index))
	if route.is_empty() or route.to != Vector2(raw.x + 0.5, raw.y + 0.5):
		return {}
	return {"route": route, "link": {"index": int(raw.index), "x": int(raw.x), "y": int(raw.y),
		"linked_tick": linked, "sent_tick": sent}}


static func _decode_site(world: WorldState, raw: Variant, tick: int) -> Dictionary:
	if not raw is Dictionary or raw.size() != 9 or not _kit(raw.get("kit")) or not raw.get("enabled") is bool \
			or not _integer(raw.get("built_tick"), 0, tick) or not _integer(raw.get("keep"), 0, A.AUTO_STOCK) \
			or not raw.get("link") is Dictionary or not raw.get("job") is Dictionary \
			or not _integer(raw.get("output"), 0, CAPACITY) or int(raw.output) % OUTPUT != 0:
		return {}
	var map := Sites.terrain(world)
	if not _integer(raw.get("x"), 0, map.width - 1) or not _integer(raw.get("y"), 0, map.height - 1):
		return {}
	var pos := Vector2(raw.x + 0.5, raw.y + 0.5)
	if not Sites.validate(world, map, pos, false):
		return {}
	var built := int(raw.built_tick)
	var step_budget := (tick - built) * Work.SCALE
	var job := {}
	if not raw.job.is_empty():
		job = Work.decode(raw.job, PERIOD, true)
		if job.is_empty() or job.size() != raw.job.size() or raw.output > CAPACITY - OUTPUT or tick == built:
			return {}
		step_budget -= (PERIOD - int(job.remaining)) * Work.SCALE + int(job.get("work_credit", 0))
	var lane := {"link": {}, "route": {}}
	if not raw.link.is_empty():
		lane = _decode_link(world, map, pos, raw.link, built, tick)
		if lane.is_empty():
			return {}
		if lane.link.sent_tick >= 0:
			step_budget -= PERIOD * Work.SCALE
		elif lane.link.linked_tick < tick and raw.output > 0:
			# 接线当步可以带旧库存；其后每步都会调度空车，即使断电或满仓。
			return {}
	# 允许已经提货或运走的历史批次，但现有成品、在途和在制不能超过满供电理论产能。
	if step_budget < 0 or int(raw.output) * PERIOD * Work.SCALE > step_budget * OUTPUT:
		return {}
	return {"route": lane.route, "site": {"x": int(raw.x), "y": int(raw.y), "kit": raw.kit,
		"built_tick": built, "enabled": raw.enabled, "keep": int(raw.keep),
		"job": job, "output": int(raw.output), "link": lane.link}}


## 仅接收已经还原普通场和物流仓的真实区域；不从当前区复制站址到异区。
func restore(world: WorldState, raw: Variant, version: int, others: Dictionary) -> bool:
	if not _owns(world) or _restored or _ready or not _sites.is_empty() or world.tick < 0 or world.tick > LIMIT \
			or version < 3 or version > WorldState.SCHEMA_VERSION:
		return false
	if raw == null and version < 25:
		raw = snapshot()
	if not raw is Dictionary or raw.size() != 3 or not _integer(raw.get("version"), VERSION, VERSION) \
			or not _integer(raw.get("world_seed"), _seed, _seed) or not raw.get("sites") is Dictionary \
			or raw.sites.size() > others.size() + 1:
		return false
	if not raw.sites.is_empty() and (version < 25 or not world.industry.discovered.has("factory_kit")):
		return false
	var decoded := {}
	var routes := {}
	for key in raw.sites:
		if not key is String:
			return false
		var owner = world if key == str(world.level_id) else others.get(key)
		if not owner is WorldState or owner.world_seed != _seed or str(owner.level_id) != key:
			return false
		var info := _decode_site(owner, raw.sites[key], world.tick)
		if info.is_empty():
			return false
		decoded[key] = info.site
		if not info.route.is_empty():
			routes[key] = info.route
	_sites = decoded
	_routes = routes
	_reindex()
	_last_tick = world.tick
	_restored = true
	return true


## 在第一步即把已付三份原纤维装入独立进料腔。job 非空就是腔内有货的凭据；
## 预留出料空间后才取料，停机停电均不返还或第二次扣料。新采收须等下轮。
func prepare(world: WorldState) -> int:
	if _sites.is_empty():
		return 0
	if _ready or not _owns(world) or world.tick != _last_tick + 1:
		return -1
	_last_tick = world.tick
	_ready = true
	for key in _order:
		var s: Dictionary = _sites[key]
		var status := _reason(world, s)
		if status == &"ready":
			if not world.spend_materials({FIBER: INPUT}):
				return -1
			s.job = {"remaining": PERIOD}
		elif status != &"working":
			continue
		_pending.append(key)
	return _pending.size()


## 现有货车只运废品，现有 d.packet 只运普通三原料。新线从本站出料仓取货，
## 独占第二收货口，抵达时才按原有物流仓自动入库上限整包交付，不借用普通接线权限。
func _ship(world: WorldState, key: String, events: Array) -> void:
	var s: Dictionary = _sites[key]
	var link: Dictionary = s.link
	if link.is_empty():
		return
	if link.sent_tick >= 0:
		if _remaining(key, world.tick) > 0 or world.materials.is_read_only() \
				or world.material_count(RESIN) > A.AUTO_STOCK - OUTPUT:
			return
		world.add_materials({RESIN: OUTPUT})
		link.sent_tick = -1
		_touch(key)
		events.append(_event(world.tick, int(key), &"refinery_arrived", {"index": link.index,
			"materials": {RESIN: OUTPUT}, "automatic": true}))
	if s.output >= OUTPUT:
		s.output -= OUTPUT
		link.sent_tick = world.tick
		_touch(key)
		events.append(_event(world.tick, int(key), &"refinery_sent", {"index": link.index,
			"materials": {RESIN: OUTPUT}, "automatic": true}))


func consume(world: WorldState, work_units: Variant, events: Array) -> bool:
	if _sites.is_empty():
		return true
	if not _owns(world) or not _ready or _last_tick != world.tick or events.is_read_only() \
			or not world.power.refinery_grant(world.tick, _pending.size(), work_units):
		return false
	_ready = false
	for key in _pending:
		var s: Dictionary = _sites[key]
		var remaining := Work.advance(s.job, work_units)
		if remaining < 0:
			return false
		if remaining > 0:
			continue
		s.job = {}
		s.output += OUTPUT
		_touch(key)
		events.append(_event(world.tick, int(key), &"refinery_finished", {"cost": {FIBER: INPUT},
			"materials": {RESIN: OUTPUT}, "automatic": true}))
	_pending.clear()
	# 无需电力也要推进运输。多站同一步抵达按编号顺序占用余量。
	for key in _order:
		_ship(world, key, events)
	return true
