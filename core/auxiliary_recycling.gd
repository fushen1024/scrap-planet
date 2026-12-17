extends RefCounted

## W / G07 辅助台可付费接入本区普通场，未接线时仍保留现场交料、收取。
## 跨区保留同一账本。按地区编号派工，新批只用基础拆解率，不继承玩家增益。
const Recycling := preload("res://core/recycling.gd")
const Sites := preload("res://core/refinery_sites.gd")
const R := preload("res://data/industry_rules.gd")
const A := preload("res://data/automation_rules.gd")
const Transfer := preload("res://core/auxiliary_transfer.gd")
const LINE_ACTIONS := ["connect", "pause", "resume", "remove"]
const RETIRE_POLICY := "no_refund"
const VERSION := 1
const INPUT_LIMIT := 24
const LIMIT := 2147483647
var _seed := -1
var _active_id := 0
var _owner: WeakRef
var _player_action := false
var _terrain: TestMap
var _sites := {}
var _order := []
var _revision := {}
var _preview_path := []
var _preview_origin := Vector2.INF
var _ready := false
var _pending := []
var _last_tick := 0
var _restored := false


func setup(seed: int) -> void:
	if _seed < 0:
		_seed = seed


func bind_active(world: WorldState, sim: Simulation) -> bool:
	if world == null or world.auxiliary != self or world.world_seed != _seed or _ready \
			or sim == null or sim.state != world or sim._preview_level \
			or (_owner != null and _owner.get_ref() != sim):
		return false
	_owner = weakref(sim)
	_active_id = world.get_instance_id()
	_terrain = Sites.terrain(world)
	_preview_origin = Vector2.INF
	_preview_path = []
	return true


func _owns(world: WorldState) -> bool:
	return world != null and world.auxiliary == self and _seed >= 0 and world.world_seed == _seed \
			and world.get_instance_id() == _active_id


## 只有手工签发/提交需要前台身份。自动用电、加工及运输仍由当前世界调度。
func _manual(world: WorldState) -> bool:
	if not _owns(world) or _owner == null:
		return false
	var sim := _owner.get_ref() as Simulation
	return sim != null and sim.state == world and sim._auxiliary_manual()


## 不入档。仅记录此账本真正接受的手工命令。
func has_player_action() -> bool:
	return _player_action


func position_for(level: int) -> Vector2:
	return _sites.get(str(level), {}).get("pos", Vector2.INF)


func bound(level: int) -> bool:
	return _sites.get(str(level), {}).has("link")


func connected_levels() -> Array:
	var levels := []
	for key in _order:
		if _sites[key].has("link"):
			levels.append(key)
	return levels


static func _route(world: WorldState, map: TestMap, s: Dictionary) -> Array:
	if world.facilities.size() != 1:
		return []
	var origin: Vector2 = world.facilities.values()[0].pos
	return world.logistics.route_from(map, origin, Sites.port(s.pos))


static func _new_link(level: int, path: Array, tick: int) -> Dictionary:
	return {"level": level, "path": path, "enabled": true, "ticks": (path.size() - 1) * A.TICKS_PER_CELL,
		"built_tick": tick, "feed": {"packet": {}, "remaining": 0}, "back": {"packet": {}, "remaining": 0}}


static func _busy(link: Dictionary) -> bool:
	return not link.feed.packet.is_empty() or not link.back.packet.is_empty()


static func _map_link(link: Dictionary) -> Dictionary:
	return {"enabled": link.enabled, "path": link.path.duplicate(), "ticks": link.ticks,
		"feed": Transfer.lane_view(link.feed), "back": Transfer.lane_view(link.back)}


## 不在工坊每次刷新时重新寻路。换区、主场迁址时重算，真正扣款前按原图复核。
func _preview(world: WorldState, s: Dictionary) -> Array:
	var origin: Vector2 = world.facilities.values()[0].pos
	if origin != _preview_origin:
		_preview_origin = origin
		_preview_path = _route(world, _terrain, s)
	return _preview_path


func _link_view(world: WorldState, s: Dictionary) -> Dictionary:
	var connected := s.has("link")
	var link: Dictionary = s.link if connected else _new_link(world.level_id, _preview(world, s), world.tick)
	var row := _map_link(link)
	var cells := maxi(0, link.path.size() - 1)
	var action := "connect"
	if connected:
		action = "pause" if link.enabled else "resume"
	row.merge({"connected": connected, "cells": cells, "price": cells * A.PRICE_PER_CELL,
		"coins": world.industry.coins, "quote": quote(world, _terrain, {"action": action}),
		"remove_quote": quote(world, _terrain, {"action": "remove"})})
	if not connected:
		row.enabled = false
		row.ticks = cells * A.TICKS_PER_CELL
	return row


func _link_offer(world: WorldState, s: Dictionary, action: String) -> Dictionary:
	if s.is_empty():
		return {}
	var link: Dictionary = s.get("link", {})
	if action == "connect":
		if not link.is_empty():
			return {}
	elif link.is_empty() or (action == "remove" and _busy(link)) \
			or (action == "pause" and not link.enabled) or (action == "resume" and link.enabled):
		return {}
	var path: Array = _preview(world, s) if link.is_empty() else link.path
	if path.size() < 2:
		return {}
	var cells := path.size() - 1
	var price := cells * A.PRICE_PER_CELL if action == "connect" else 0
	if price > world.industry.coins:
		return {}
	return {"facility_id": s.id, "origin": path.front(), "port": path.back(), "price": price,
		"cells": cells, "ticks": cells * A.TICKS_PER_CELL}


## 全局记录只持有一次货物。每个分区的普通场仍由该区自己的调度器推进。
func transport(world: WorldState, running: Dictionary, events: Array) -> bool:
	if _ready or not _owns(world):
		return false
	for key in _order:
		var s: Dictionary = _sites[key]
		if not s.has("link"):
			continue
		var owner: WorldState = world if s.link.level == world.level_id else running.get(key)
		if owner == null or owner.facilities.size() != 1:
			return false
		if Transfer.step(owner, owner.facilities.values()[0], s, s.link, events):
			_touch(key)
	return true


static func _save_link(link: Dictionary) -> Dictionary:
	var origin: Vector2 = link.path[0]
	return {"x": floori(origin.x), "y": floori(origin.y), "cells": link.path.size() - 1,
		"built_tick": link.built_tick, "enabled": link.enabled,
		"feed": link.feed.duplicate(true), "back": link.back.duplicate(true)}


static func _restore_link(owner: WorldState, map: TestMap, s: Dictionary, raw: Variant, tick: int) -> bool:
	if not raw is Dictionary or raw.size() != 7 or not raw.get("enabled") is bool \
			or not _integer(raw.get("built_tick"), s.built_tick, tick):
		return false
	var path := _route(owner, map, s)
	if path.size() < 2 or not _integer(raw.get("cells"), path.size() - 1, path.size() - 1) \
			or not _integer(raw.get("x"), floori(path[0].x), floori(path[0].x)) \
			or not _integer(raw.get("y"), floori(path[0].y), floori(path[0].y)):
		return false
	var link := _new_link(owner.level_id, path, int(raw.built_tick))
	link.enabled = raw.enabled
	for name in ["feed", "back"]:
		var lane = raw.get(name)
		if not lane is Dictionary or lane.size() != 2 or not lane.get("packet") is Dictionary \
				or not _integer(lane.get("remaining"), 0, link.ticks):
			return false
		var n := 0
		for id in lane.packet:
			if not id is String or not _integer(lane.packet[id], 1, A.PACKET):
				return false
			var amount := int(lane.packet[id])
			if name == "feed":
				if not owner.item_units.has(id) or WorldState.Water.GOODS.has(id):
					return false
				n += owner.unit_of(id) * amount
			else:
				if id not in R.MATERIALS:
					return false
				n += amount
			link[name].packet[id] = amount
		if n > A.PACKET or (n == 0 and lane.remaining != 0):
			return false
		link[name].remaining = int(lane.remaining)
		if n > 0:
			var sent := tick - int(link.ticks) + int(lane.remaining)
			if sent <= int(link.built_tick) or (name == "back" and sent < int(s.built_tick) + Recycling.DURATION):
				return false
	s.link = link
	return true


func has_buffered() -> bool:
	for key in _order:
		var s: Dictionary = _sites[key]
		if (s.has("link") and _busy(s.link)) or not s.input.is_empty() or not s.job.is_empty() or not s.output.is_empty():
			return true
	return false


func can_idle_skip(world: WorldState = null) -> bool:
	if _ready or (world != null and not _owns(world)):
		return false
	for key in _order:
		var s: Dictionary = _sites[key]
		if s.has("link") and (_busy(s.link) or (s.link.enabled and not s.output.is_empty())):
			return false
		if not s.job.is_empty() or (not s.input.is_empty() and not s.blocked):
			return false
	return true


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


static func _station(level: int, pos: Vector2, kit: String, built: int) -> Dictionary:
	return {"id": "auxiliary_%02d_01" % level, "pos": pos, "kit": kit, "built_tick": built,
		"input_limit": INPUT_LIMIT, "accepted_items": {}, "input": {}, "output": {}, "job": {}, "blocked": false}


func marker(world: WorldState, level: int) -> Dictionary:
	var s: Dictionary = _sites.get(str(level), {})
	if not _owns(world) or s.is_empty():
		return {}
	var row := Recycling.view(world, s)
	if s.has("link"):
		row["link"] = _map_link(s.link)
	row.merge({"position": s.pos, "port": Sites.port(s.pos), "kit": s.kit, "level_id": level,
		"within_range": level == world.level_id and Sites.auxiliary_access(world, _terrain, s.pos)})
	return row


## 输入按整件、字典序尽量装满，水废始终留在原舱。这里只读，实际交接复用同步预留。
static func _reason(world: WorldState, map: TestMap, s: Dictionary, action: String) -> StringName:
	if s.is_empty():
		return &"unknown_entity"
	if not Sites.auxiliary_access(world, map, s.pos):
		return &"out_of_range"
	if action == "collect":
		if s.output.is_empty():
			return &"empty_output"
		for id in s.output:
			if world.materials.is_read_only() or world.material_count(id) > LIMIT - int(s.output[id]):
				return &"output_full"
		return &"ok"
	if world.cargo.is_empty() or world.cargo.is_read_only():
		return &"empty_cargo"
	var space := INPUT_LIMIT - world.facility_input_used(s)
	var accepted := false
	for id in world.cargo:
		if WorldState.Water.GOODS.has(id) or not world.item_materials.has(id):
			continue
		accepted = true
		if world.unit_of(id) <= space:
			return &"ok"
	return &"output_full" if accepted else &"wet_only"


## 迁址不替玩家拆线或收货。暂停的专线仍然占用两端；在制品也占真实输入。
func _move_reason(world: WorldState, s: Dictionary, all_pending := false) -> StringName:
	if s.is_empty():
		return &"unknown_entity"
	if s.has("link"):
		return &"connected"
	if s.blocked or not s.output.is_empty():
		return &"output"
	if _ready or (all_pending and not _pending.is_empty()) or str(world.level_id) in _pending \
			or not s.job.is_empty() or not s.input.is_empty():
		return &"processing"
	for held in world._reservations.values():
		if is_same(held.facility, s):
			return &"reserved"
	return &"ok"


## 退役不得清除正在结算的记录，也不能借此隐式拆专线。
func _retire_reason(world: WorldState, s: Dictionary) -> StringName:
	if s.is_empty():
		return &"unknown_entity"
	if RETIRE_POLICY != "no_refund" or not _manual(world):
		return &"manual_locked"
	return _move_reason(world, s, true)


func view(world: WorldState) -> Dictionary:
	if not _owns(world):
		return {}
	var s: Dictionary = _sites.get(str(world.level_id), {})
	var row := {"world_seed": _seed, "level_id": world.level_id, "supported": Sites.supported(world, _terrain),
		"installed": not s.is_empty(), "position": Vector2.INF, "port": Vector2.INF, "kit": "", "kits": {},
		"within_range": false, "input": 0, "limit": INPUT_LIMIT, "capacity": Recycling.OUTPUT_LIMIT,
		"batch": Recycling.BATCH_UNITS, "duration": Recycling.DURATION, "remaining": 0, "blocked": false,
		"output": {}, "used": 0, "stacks": {}, "job": {}, "unload_quote": {}, "collect_quote": {},
		"unload_reason": &"unknown_entity", "collect_reason": &"unknown_entity",
		"retire_reason": _retire_reason(world, s), "retire_quote": {}}
	if s.is_empty():
		for grade in R.GRADES.size():
			var key := "factory_kit/%d" % grade
			var count := _available(world, key)
			if count > 0:
				row.kits[key] = count
		return row
	row.merge(marker(world, world.level_id), true)
	row["link"] = _link_view(world, s)
	row["move_reason"] = _move_reason(world, s)
	if row.retire_reason == &"ok":
		row.retire_quote = quote(world, _terrain, {"action": "retire"})
	row.job = s.job.duplicate(true)
	row.stacks = s.input.duplicate()
	for action in ["unload", "collect"]:
		row[action + "_reason"] = _reason(world, _terrain, s, action)
		row[action + "_quote"] = quote(world, _terrain, {"action": action})
	return row


func _touch(key: String) -> void:
	_revision[key] = int(_revision.get(key, 0)) + 1


func quote(world: WorldState, map: TestMap, request: Variant) -> Dictionary:
	if not _manual(world) or map == null or _ready or not request is Dictionary or not request.get("action") is String:
		return {}
	for field in request:
		if not field is String:
			return {}
	var key := str(world.level_id)
	var s: Dictionary = _sites.get(key, {})
	var action: String = request.action
	var q := {"world_seed": _seed, "level_id": world.level_id, "action": action}
	var inventory := {}
	if action == "build":
		if request.size() != 3 or not s.is_empty() or not _kit(request.get("kit")) \
				or not request.get("position") is Vector2:
			return {}
		var n := _available(world, request.kit)
		if n <= 0 or not Sites.validate_auxiliary(world, map, request.position):
			return {}
		q.merge({"kit": request.kit, "position": request.position, "port": Sites.port(request.position),
			"available": n, "quantity": 1, "price": 0})
	elif action == "move":
		if request.size() != 2 or not request.get("position") is Vector2 or _move_reason(world, s) != &"ok":
			return {}
		# 原台口允许玩家刚领完货；新址必须按当前占用、新旧台口、原始陆路重新校验。
		var point: Vector2 = request.position
		if not Sites.validate_auxiliary(world, _terrain, s.pos, false) \
				or not Sites.validate_auxiliary(world, _terrain, point) or not Sites._clear_peer(point, s.pos):
			return {}
		q.merge({"facility_id": s.id, "kit": s.kit, "built_tick": s.built_tick,
			"from": s.pos, "position": point, "port": Sites.port(point), "price": 0})
	elif action == "retire":
		if request.size() != 1 or _retire_reason(world, s) != &"ok":
			return {}
		q.merge({"facility_id": s.id, "position": s.pos, "port": Sites.port(s.pos), "kit": s.kit,
			"built_tick": s.built_tick, "policy": RETIRE_POLICY, "refund_coins": 0, "refund_kits": 0})
	elif action in LINE_ACTIONS:
		if request.size() != 1:
			return {}
		var offer := _link_offer(world, s, action)
		if offer.is_empty():
			return {}
		q.merge(offer)
	elif action in ["unload", "collect"]:
		if request.size() != 1 or _reason(world, map, s, action) != &"ok":
			return {}
		q.merge({"facility_id": s.id, "position": s.pos, "port": Sites.port(s.pos)})
		if action == "unload":
			inventory = world.cargo
			q["input"] = world.facility_input_used(s)
		else:
			inventory = s.output
			q["quantity"] = Recycling.total(s.output)
	else:
		return {}
	# 签名绑定激活会话、实库存、位置和转移序号；不因单纯走时失效。
	var identity := [_active_id, get_instance_id(), _revision.get(key, 0), q, inventory]
	q["quote_id"] = JSON.stringify(identity, "", true, true).sha256_text()
	return q


static func _matches(q: Dictionary, payload: Dictionary) -> bool:
	if q.is_empty() or q.size() != payload.size():
		return false
	for field in payload:
		if not field is String or not q.has(field) or not is_same(q[field], payload[field]):
			return false
	return true


static func _fail(code: StringName) -> Dictionary:
	return {"ok": false, "code": code, "events": [], "data": {}}


static func _event(tick: int, id: String, level: int, kind: StringName, data: Dictionary) -> Dictionary:
	data.merge({"facility_id": id, "level_id": level})
	return {"type": kind, "tick": tick, "payload": data}


func command(world: WorldState, map: TestMap, payload: Variant) -> Dictionary:
	if not payload is Dictionary or not payload.get("action") is String:
		return _fail(&"invalid_payload")
	if not _manual(world):
		return _fail(&"invalid_command")
	var request := {"action": payload.action}
	if payload.action in ["build", "move"]:
		request["position"] = payload.get("position")
	if payload.action == "build":
		request["kit"] = payload.get("kit")
	var q := quote(world, map, request)
	if not _matches(q, payload):
		return _fail(&"quote_changed")
	if _last_tick != world.tick and not can_idle_skip(world):
		return _fail(&"quote_changed")
	var key := str(world.level_id)
	var s: Dictionary = _sites.get(key, {})
	var kind: StringName
	var data := {}
	match q.action:
		"build":
			var products := world.industry.products
			products[q.kit] -= 1
			if products[q.kit] == 0:
				products.erase(q.kit)
			s = _station(world.level_id, q.position, q.kit, world.tick)
			_sites[key] = s
			_reindex()
			kind = &"auxiliary_built"
			data = {"kit": q.kit, "quantity": 1, "position": q.position}
		"move":
			s.pos = q.position
			# 主场没动但终点变了。重新接入必须另按全程报价。
			_preview_origin = Vector2.INF
			_preview_path = []
			kind = &"auxiliary_moved"
			data = {"from": q["from"], "position": s.pos, "price": q.price}
		"retire":
			# 已断线、空台、无预留。保留本区修订序列；同址同一步重建仍是新确认。
			_sites.erase(key)
			_reindex()
			_preview_origin = Vector2.INF
			_preview_path = []
			kind = &"auxiliary_retired"
			data = {"position": s.pos, "kit": s.kit, "refund_coins": q.refund_coins, "refund_kits": q.refund_kits}
		"connect", "pause", "resume", "remove":
			if q.action == "connect":
				var path := _route(world, _terrain, s)
				if path.size() != q.cells + 1 or path != _preview(world, s):
					return _fail(&"quote_changed")
				s["link"] = _new_link(world.level_id, path, world.tick)
				world.industry.coins -= q.price
			elif q.action == "remove":
				s.erase("link")
			else:
				s.link.enabled = q.action == "resume"
			kind = &"auxiliary_route"
			data = {"action": q.action, "price": q.price, "cells": q.cells}
		"unload":
			var batch := world.transfer_batch(world.cargo, s)
			if batch.moved.is_empty():
				return _fail(&"output_full")
			if world.cargo.is_empty():
				world.temp_capacity = 0
				world.active_buffs.erase("capacity")
			s.blocked = false
			kind = &"cargo_unloaded"
			data = {"moved": batch.moved, "materials": {}}
		"collect":
			var gains: Dictionary = s.output.duplicate()
			world.add_materials(gains)
			s.output.clear()
			s.blocked = false
			kind = &"output_collected"
			data = {"materials": gains}
	_last_tick = world.tick
	_touch(key)
	_player_action = true
	var event := _event(world.tick, s.id, world.level_id, kind, data)
	return {"ok": true, "code": OK, "events": [event], "data": data.duplicate(true)}


func prepared_count(world: WorldState) -> int:
	return _pending.size() if _ready and _owns(world) and world.tick == _last_tick else 0


func prepare(world: WorldState) -> int:
	if _sites.is_empty():
		return 0
	if _ready or not _owns(world) or world.tick <= _last_tick \
			or (world.tick > _last_tick + 1 and not can_idle_skip(world)):
		return -1
	_ready = true
	_last_tick = world.tick
	for key in _order:
		if Recycling.prepare(world, _sites[key], false):
			_pending.append(key)
	return _pending.size()


func consume(world: WorldState, work_units: Variant, events: Array) -> bool:
	if _sites.is_empty():
		return true
	if not _ready or not _owns(world) or world.tick != _last_tick or events.is_read_only() \
			or not world.power.auxiliary_grant(world.tick, _pending.size(), work_units):
		return false
	for key in _pending:
		var s: Dictionary = _sites[key]
		var gains := Recycling.consume(world, s, work_units)
		if not gains.is_empty():
			_touch(key)
			events.append(_event(world.tick, s.id, int(key), &"batch_completed", {"materials": gains}))
	_pending.clear()
	_ready = false
	return true


func snapshot() -> Dictionary:
	var sites := {}
	for key in _order:
		var s: Dictionary = _sites[key]
		sites[key] = {"x": floori(s.pos.x), "y": floori(s.pos.y), "kit": s.kit, "built_tick": s.built_tick,
			"input": s.input.duplicate(), "output": s.output.duplicate(), "job": s.job.duplicate(true), "blocked": s.blocked}
		if s.has("link"):
			sites[key]["link"] = _save_link(s.link)
	return {"version": VERSION, "world_seed": _seed, "sites": sites}


static func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and value >= low and value <= high and int(value) == value


static func _decode(owner: WorldState, raw: Variant, tick: int, refinery_pos: Vector2) -> Dictionary:
	if not raw is Dictionary or raw.size() != 8 + int(raw.has("link")) or not _kit(raw.get("kit")) \
			or not _integer(raw.get("built_tick"), 0, tick) or not raw.get("blocked") is bool \
			or not raw.get("input") is Dictionary or not raw.get("output") is Dictionary or not raw.get("job") is Dictionary:
		return {}
	var map := Sites.terrain(owner)
	if not _integer(raw.get("x"), 0, map.width - 1) or not _integer(raw.get("y"), 0, map.height - 1):
		return {}
	var pos := Vector2(raw.x + 0.5, raw.y + 0.5)
	if not Sites.validate_auxiliary(owner, map, pos, false, refinery_pos):
		return {}
	var s := _station(owner.level_id, pos, raw.kit, int(raw.built_tick))
	for id in raw.input:
		if not id is String or not owner.item_units.has(id) or WorldState.Water.GOODS.has(id) \
				or not _integer(raw.input[id], 1, INPUT_LIMIT):
			return {}
		s.input[id] = int(raw.input[id])
	if owner.facility_input_used(s) > INPUT_LIMIT or not Recycling.restore(owner, s, raw, true):
		return {}
	if s.job.size() != raw.job.size() or s.job.get("mult", 1) != 1:
		return {}
	if raw.blocked:
		if s.input.is_empty() or not s.job.is_empty() or not Recycling.plan(owner, s, false).is_empty():
			return {}
		s.blocked = true
	# 基础拆解每个输入格至多出一份金属/塑料，或两份有机；部分在制也占用真实时间。
	if raw.has("link") and not _restore_link(owner, map, s, raw.link, tick):
		return {}
	var out: Dictionary = s.output.duplicate()
	if s.has("link"):
		for id in s.link.back.packet:
			out[id] = int(out.get(id, 0)) + int(s.link.back.packet[id])
	var units := int(out.get("metal", 0)) + int(out.get("plastic", 0)) + ceili(out.get("organic", 0) * 0.5)
	var elapsed := ceili(float(units) / Recycling.BATCH_UNITS) * Recycling.DURATION
	if not s.job.is_empty():
		elapsed += maxi(1, Recycling.DURATION - int(s.job.remaining) + int(s.job.has("work_credit")))
	return s if elapsed <= tick - s.built_tick else {}


func restore(world: WorldState, raw: Variant, version: int, others: Dictionary) -> bool:
	if world == null or world.auxiliary != self or world.world_seed != _seed or _restored or _ready \
			or not _sites.is_empty() or version < 3 or version > WorldState.SCHEMA_VERSION:
		return false
	if raw == null:
		_last_tick = world.tick
		_restored = true
		return true
	if version < 29 or not raw is Dictionary or raw.size() != 3 or not _integer(raw.get("version"), VERSION, VERSION) \
			or not _integer(raw.get("world_seed"), _seed, _seed) or not raw.get("sites") is Dictionary \
			or raw.sites.is_empty() or raw.sites.size() > others.size() + 1 or not world.industry.discovered.has("factory_kit"):
		return false
	var decoded := {}
	for key in raw.sites:
		if not key is String:
			return false
		var owner = world if key == str(world.level_id) else others.get(key)
		if not owner is WorldState or owner.world_seed != _seed or str(owner.level_id) != key:
			return false
		var s := _decode(owner, raw.sites[key], world.tick, world.refineries.position_for(owner.level_id))
		if s.is_empty() or (version < 32 and s.has("link")):
			return false
		decoded[key] = s
	_sites = decoded
	_reindex()
	_last_tick = world.tick
	_restored = true
	return true
