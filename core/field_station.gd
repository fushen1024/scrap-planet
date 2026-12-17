extends RefCounted

## G07 / 04.3。每区独立进料，地面专线把整包交给同区普通场。世界仅持有一份站内与在途库存。
const Rules := preload("res://data/collection_rules.gd")
const A := preload("res://data/automation_rules.gd")
const Sites := preload("res://core/refinery_sites.gd")
const Transfer := preload("res://core/auxiliary_transfer.gd")
const BASE_PRICE := 20
const INPUT_LIMIT := 24
const VERSION := 1
var _seed := -1
var _active_id := 0
var _terrain: TestMap
var _sites := {}
var _order := []
var _revision := {}
var _last_tick := 0
var _restored := false


func setup(seed: int) -> void:
	if _seed < 0:
		_seed = seed


func bind_active(world: WorldState) -> bool:
	if world == null or world.field_station != self or world.world_seed != _seed:
		return false
	_active_id = world.get_instance_id()
	_terrain = Sites.terrain(world)
	return true


func _owns(world: WorldState) -> bool:
	return world != null and world.field_station == self and _seed >= 0 and world.world_seed == _seed \
			and world.get_instance_id() == _active_id


func position_for(level: int) -> Vector2:
	return _sites.get(str(level), {}).get("pos", Vector2.INF)


func bound(level: int) -> bool:
	return _sites.has(str(level))


func connected_levels() -> Array:
	return _order.duplicate()


func _reindex() -> void:
	_order = _sites.keys()
	_order.sort_custom(func(a, b): return int(a) < int(b))


func _touch(key: String) -> void:
	_revision[key] = int(_revision.get(key, 0)) + 1


static func _busy(site: Dictionary) -> bool:
	return not site.input.is_empty() or not site.packet.is_empty()


func has_buffered() -> bool:
	for key in _order:
		if _busy(_sites[key]):
			return true
	return false


func can_idle_skip(world: WorldState = null) -> bool:
	if world != null and not _owns(world):
		return false
	for key in _order:
		var site: Dictionary = _sites[key]
		if not site.packet.is_empty() or (site.enabled and not site.input.is_empty()):
			return false
	return true


static func _route(world: WorldState, map: TestMap, pos: Vector2) -> Array:
	var base: Vector2 = world.facilities.values()[0].pos
	return world.logistics.route_from(map, Sites.port(pos), base)


static func _station(world: WorldState, pos: Vector2, path: Array, built: int) -> Dictionary:
	var main: Dictionary = world.facilities.values()[0]
	var accepted := {}
	for id in world.item_units:
		if world.item_materials.has(id) and not WorldState.Water.GOODS.has(id) \
				and world.unit_of(id) > 0 and world.unit_of(id) <= A.PACKET \
				and (main.accepted_items.is_empty() or main.accepted_items.has(id)):
			accepted[id] = true
	return {"id": "field_station_%02d_01" % world.level_id, "pos": pos, "built_tick": built,
		"input_limit": INPUT_LIMIT, "accepted_items": accepted, "input": {}, "packet": {},
		"path": path, "ticks": (path.size() - 1) * A.TICKS_PER_CELL, "remaining": 0, "enabled": true}


static func _reason(world: WorldState, map: TestMap, site: Dictionary) -> StringName:
	if not Sites.auxiliary_access(world, map, site.pos):
		return &"out_of_range"
	if world.cargo.is_empty() or world.cargo.is_read_only():
		return &"empty_cargo"
	var free := INPUT_LIMIT - world.facility_input_used(site)
	var accepted := false
	for id in world.cargo:
		if site.accepted_items.has(id):
			accepted = true
			if world.unit_of(id) <= free:
				return &"ok"
	return &"output_full" if accepted else &"wet_only"


## 远区工作器只提供本区机舱；站内库存始终由当前世界的同一张表管理。
func operating_port(level: int) -> Vector2:
	var site: Dictionary = _sites.get(str(level), {})
	return Sites.port(site.pos) if site.get("enabled", false) else Vector2.INF


func fleet_port(active: WorldState, owner: WorldState, device: Dictionary) -> Vector2:
	if not _owns(active) or owner.world_seed != _seed or owner.tick != active.tick \
			or not is_same(owner.devices.get(device.id), device):
		return Vector2.INF
	var site: Dictionary = _sites.get(str(owner.level_id), {})
	if site.is_empty() or not site.enabled or (not site.packet.is_empty() and site.remaining == 0):
		return Vector2.INF
	var free := INPUT_LIMIT - owner.facility_input_used(site)
	for id in device.cargo:
		if site.accepted_items.has(id) and owner.unit_of(id) <= free:
			return Sites.port(site.pos)
	return Vector2.INF


func receive_device(active: WorldState, owner: WorldState, device: Dictionary, map: TestMap) -> Dictionary:
	var port := fleet_port(active, owner, device)
	if not port.is_finite() or port.distance_to(device.pos) > Rules.DEVICE_DEPOSIT_RANGE \
			or not map.clear_segment(device.pos, port):
		return {}
	var key := str(owner.level_id)
	var site: Dictionary = _sites[key]
	var batch := owner.transfer_batch(device.cargo, site)
	if batch.moved.is_empty():
		return {}
	_touch(key)
	return {"id": site.id, "moved": batch.moved}


func marker(world: WorldState, level: int) -> Dictionary:
	var s: Dictionary = _sites.get(str(level), {})
	if not _owns(world) or s.is_empty():
		return {}
	return {"level_id": level, "position": s.pos, "port": Sites.port(s.pos), "enabled": s.enabled,
		"within_range": level == world.level_id and Sites.auxiliary_access(world, _terrain, s.pos),
		"path": s.path.duplicate(), "cells": s.path.size() - 1, "ticks": s.ticks,
		"capacity": INPUT_LIMIT, "used": world.facility_input_used(s), "count": world.facility_input_used({"input": s.packet}),
		"remaining": s.remaining, "blocked": not s.packet.is_empty() and s.remaining == 0}


## 远程控制仅切换发车。票据同时绑定操作者所在区、目标站和本次存档实例。
func _dispatch_quote(world: WorldState, key: String) -> Dictionary:
	var site: Dictionary = _sites.get(key, {})
	if not _owns(world) or site.is_empty():
		return {}
	var q := {"world_seed": _seed, "source": world.level_id, "level_id": int(key),
		"facility_id": site.id, "action": "pause" if site.enabled else "resume"}
	q["quote_id"] = JSON.stringify([_active_id, get_instance_id(), _revision.get(key, 0), q], "", true, true).sha256_text()
	return q


## 总览不复制每条路线或站内明细。只在玩家打开时构造。
func network(world: WorldState, running: Dictionary, bases: Array) -> Array:
	var rows := []
	if not _owns(world):
		return rows
	for base in bases:
		var key := str(base.id)
		var site: Dictionary = _sites.get(key, {})
		if site.is_empty():
			continue
		var owner: WorldState = world if base.id == world.level_id else running.get(key)
		if owner == null or owner.level_id != base.id or owner.facilities.size() != 1:
			continue
		var main: Dictionary = owner.facilities.values()[0]
		var used := owner.facility_input_used(site)
		var blocked: bool = not site.packet.is_empty() and site.remaining == 0
		var inbound := 0
		for device in owner.devices.values():
			if device.mode == "return" and device.path_target == "@field" and not device.path.is_empty():
				inbound += 1
		rows.append({"id": base.id, "name": base.name, "stationed": base.stationed, "inbound": inbound,
			"enabled": site.enabled, "used": used, "capacity": INPUT_LIMIT, "blocked": blocked,
			"packet": owner.facility_input_used({"input": site.packet}), "remaining": site.remaining,
			"duration": site.ticks, "main_used": owner.facility_input_used(main), "main_limit": main.input_limit,
			"output_blocked": main.blocked, "toggle": _dispatch_quote(world, key)})
	return rows


func dispatch(world: WorldState, running: Dictionary, payload: Dictionary) -> Dictionary:
	if not payload.get("level_id") is int:
		return _fail(&"invalid_payload")
	var key := str(payload.level_id)
	var quote := _dispatch_quote(world, key)
	if not _matches(quote, payload) or (_last_tick != world.tick and not can_idle_skip(world)):
		return _fail(&"quote_changed")
	var owner: WorldState = world if quote.level_id == world.level_id else running.get(key)
	if owner == null or owner.level_id != quote.level_id or owner.world_seed != _seed:
		return _fail(&"quote_changed")
	return _toggle(owner, world.tick, key, quote.action == "resume")


static func _recall(owner: WorldState) -> void:
	for device in owner.devices.values():
		if device.path_target == "@field":
			device.path = []
			device.path_target = ""


func _toggle(owner: WorldState, tick: int, key: String, enabled: bool) -> Dictionary:
	var site: Dictionary = _sites[key]
	site.enabled = enabled
	if not enabled:
		_recall(owner)
	_last_tick = tick
	_touch(key)
	var event := _event(tick, owner.level_id, site, &"field_station_toggled", {"enabled": enabled})
	return {"ok": true, "code": OK, "events": [event], "data": event.payload.duplicate(true)}


func view(world: WorldState) -> Dictionary:
	if not _owns(world):
		return {}
	var s: Dictionary = _sites.get(str(world.level_id), {})
	var row := {"world_seed": _seed, "level_id": world.level_id, "coins": world.industry.coins,
		"installed": not s.is_empty(), "supported": Sites.supported(world, _terrain)}
	if not s.is_empty():
		row.merge(marker(world, world.level_id))
		row["unload_reason"] = _reason(world, _terrain, s)
		row["unload_quote"] = quote(world, _terrain, {"action": "unload"})
		row["toggle_quote"] = quote(world, _terrain, {"action": "pause" if s.enabled else "resume"})
		row["remove_quote"] = quote(world, _terrain, {"action": "remove"})
		row["can_move"] = not _busy(s)
	return row


func quote(world: WorldState, map: TestMap, request: Variant) -> Dictionary:
	if not _owns(world) or map == null or not request is Dictionary or not request.get("action") is String:
		return {}
	for key in request:
		if not key is String:
			return {}
	var key := str(world.level_id)
	var site: Dictionary = _sites.get(key, {})
	var q := {"world_seed": _seed, "level_id": world.level_id, "action": request.action}
	var cargo := {}
	if request.action in ["build", "move"]:
		var moving: bool = request.action == "move"
		if request.size() != 2 or not request.get("position") is Vector2:
			return {}
		if moving:
			# 站内、途中及终点待卸的整包都必须清空。机舱不属于站内库存。
			if site.is_empty() or _busy(site) or not Sites._clear_peer(request.position, site.pos):
				return {}
			q.merge({"from": site.pos, "facility_id": site.id, "enabled": site.enabled})
		elif not site.is_empty():
			return {}
		if not Sites.validate_field(world, map, request.position):
			return {}
		var path := _route(world, _terrain, request.position)
		var cells := path.size() - 1
		if cells < 1:
			return {}
		q.merge({"position": request.position, "port": Sites.port(request.position), "path": path,
			"cells": cells, "ticks": cells * A.TICKS_PER_CELL, "price": (0 if moving else BASE_PRICE) + cells * A.PRICE_PER_CELL})
	else:
		if request.size() != 1 or site.is_empty():
			return {}
		match request.action:
			"unload":
				if _reason(world, map, site) != &"ok":
					return {}
				cargo = world.cargo
			"pause", "resume":
				if site.enabled != (request.action == "pause"):
					return {}
			"remove":
				if _busy(site):
					return {}
			_:
				return {}
		q.merge({"position": site.pos, "facility_id": site.id})
	var identity := [_active_id, get_instance_id(), _revision.get(key, 0), q, cargo]
	q["quote_id"] = JSON.stringify(identity, "", true, true).sha256_text()
	return q


static func _matches(q: Dictionary, payload: Dictionary) -> bool:
	if q.is_empty() or q.size() != payload.size():
		return false
	for field in payload:
		if not field is String or not q.has(field):
			return false
		if field == "path":
			if not payload.path is Array or payload.path.size() != q.path.size():
				return false
			for i in q.path.size():
				if not is_same(q.path[i], payload.path[i]):
					return false
		elif not is_same(q[field], payload[field]):
			return false
	return true


static func _fail(code: StringName) -> Dictionary:
	return {"ok": false, "code": code, "events": [], "data": {}}


static func _event(tick: int, level: int, site: Dictionary, kind: StringName, data: Dictionary) -> Dictionary:
	data.merge({"facility_id": site.id, "level_id": level, "position": site.pos})
	return {"type": kind, "tick": tick, "payload": data}


func command(world: WorldState, map: TestMap, payload: Variant) -> Dictionary:
	if not payload is Dictionary or not payload.get("action") is String:
		return _fail(&"invalid_payload")
	var request := {"action": payload.action}
	if payload.action in ["build", "move"]:
		request["position"] = payload.get("position")
	var q := quote(world, map, request)
	if not _matches(q, payload) or (_last_tick != world.tick and not can_idle_skip(world)):
		return _fail(&"quote_changed")
	var key := str(world.level_id)
	var site: Dictionary = _sites.get(key, {})
	var kind: StringName
	var data := {}
	match q.action:
		"build":
			if world.industry.coins < q.price:
				return _fail(&"insufficient_coins")
			site = _station(world, q.position, q.path, world.tick)
			world.industry.coins -= q.price
			_sites[key] = site
			_reindex()
			kind = &"field_station_built"
			data = {"price": q.price, "cells": q.cells}
		"move":
			if world.industry.coins < q.price:
				return _fail(&"insufficient_coins")
			# 仅替换站址和重算的专线。清除旧站口目标，不动货舱、启停、建成步和其他区域。
			world.industry.coins -= q.price
			_recall(world)
			site.pos = q.position
			site.path = q.path
			site.ticks = q.ticks
			kind = &"field_station_moved"
			data = {"from": q.from, "price": q.price, "cells": q.cells, "enabled": site.enabled}
		"remove":
			_recall(world)
			_sites.erase(key)
			_reindex()
			kind = &"field_station_removed"
		"pause", "resume":
			return _toggle(world, world.tick, key, q.action == "resume")
		"unload":
			var batch := world.transfer_batch(world.cargo, site)
			if batch.moved.is_empty():
				return _fail(&"output_full")
			if world.cargo.is_empty():
				world.temp_capacity = 0
				world.active_buffs.erase("capacity")
			kind = &"field_station_unloaded"
			data = {"moved": batch.moved}
	_last_tick = world.tick
	_touch(key)
	var event := _event(world.tick, world.level_id, site, kind, data)
	return {"ok": true, "code": OK, "events": [event], "data": data.duplicate(true)}


## 停运只阻止新车。复用辅助台的整包入料预留，主场不足时不扣走任何一件。
func transport(world: WorldState, running: Dictionary, events: Array) -> bool:
	if _order.is_empty():
		return true
	if not _owns(world) or events.is_read_only() or world.tick <= _last_tick \
			or (world.tick > _last_tick + 1 and not can_idle_skip(world)):
		return false
	for key in _order:
		var owner: WorldState = world if int(key) == world.level_id else running.get(key)
		if owner == null or owner.level_id != int(key) or owner.world_seed != _seed or owner.facilities.size() != 1:
			return false
	_last_tick = world.tick
	for key in _order:
		var site: Dictionary = _sites[key]
		if not _busy(site):
			continue
		var owner: WorldState = world if int(key) == world.level_id else running[key]
		if not site.packet.is_empty():
			if site.remaining > 0:
				site.remaining -= 1
			if site.remaining > 0:
				continue
			var goods: Dictionary = site.packet.duplicate()
			if not Transfer._unload_input(owner, site.packet, owner.facilities.values()[0]):
				continue
			events.append(_event(world.tick, int(key), site, &"field_station_delivery",
				{"items": goods, "automatic": true}))
			_touch(key)
		if site.enabled and not site.input.is_empty():
			Transfer._load(owner, site.input, site.packet, {}, true)
			site.remaining = site.ticks
			_touch(key)
	return true


func snapshot() -> Dictionary:
	if _order.is_empty():
		return {}
	var sites := {}
	for key in _order:
		var s: Dictionary = _sites[key]
		var base: Vector2 = s.path.back()
		sites[key] = {"x": floori(s.pos.x), "y": floori(s.pos.y), "base_x": floori(base.x),
			"base_y": floori(base.y), "cells": s.path.size() - 1, "built_tick": s.built_tick,
			"enabled": s.enabled, "remaining": s.remaining, "input": s.input.duplicate(), "packet": s.packet.duplicate()}
	return {"version": VERSION, "world_seed": _seed, "sites": sites}


static func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and value >= low and value <= high and int(value) == value


## 存档只记录端点和长度，按该区原图重算线路。发车不得早于建成后的第一个模拟步。
static func _decode(owner: WorldState, raw: Variant, tick: int) -> Dictionary:
	if not raw is Dictionary or raw.size() != 10 or not _integer(raw.get("built_tick"), 0, tick) \
			or not raw.get("enabled") is bool or not raw.get("input") is Dictionary \
			or not raw.get("packet") is Dictionary:
		return {}
	var map := Sites.terrain(owner)
	if not _integer(raw.get("x"), 0, map.width - 1) or not _integer(raw.get("y"), 0, map.height - 1):
		return {}
	var pos := Vector2(raw.x + 0.5, raw.y + 0.5)
	if not Sites.validate_field(owner, map, pos, false):
		return {}
	var path := _route(owner, map, pos)
	if path.size() < 2 or not _integer(raw.get("cells"), path.size() - 1, path.size() - 1):
		return {}
	var base: Vector2 = path.back()
	if not _integer(raw.get("base_x"), floori(base.x), floori(base.x)) \
			or not _integer(raw.get("base_y"), floori(base.y), floori(base.y)):
		return {}
	var s := _station(owner, pos, path, int(raw.built_tick))
	if not _integer(raw.get("remaining"), 0, s.ticks):
		return {}
	s.enabled = raw.enabled
	s.remaining = int(raw.remaining)
	for slot in ["input", "packet"]:
		var limit := INPUT_LIMIT if slot == "input" else A.PACKET
		var used := 0
		for id in raw[slot]:
			if not id is String or not s.accepted_items.has(id) or not _integer(raw[slot][id], 1, limit):
				return {}
			var amount := int(raw[slot][id])
			used += amount * owner.unit_of(id)
			if used > limit:
				return {}
			s[slot][id] = amount
	if s.packet.is_empty():
		if s.remaining != 0:
			return {}
	elif tick - s.built_tick <= s.ticks - s.remaining:
		return {}
	return s


func restore(world: WorldState, raw: Variant, version: int, others: Dictionary) -> bool:
	if world == null or world.field_station != self or world.world_seed != _seed or _restored \
			or not _sites.is_empty() or version < 3 or version > WorldState.SCHEMA_VERSION:
		return false
	if raw == null:
		_last_tick = world.tick
		_restored = true
		return true
	if version < 34 or not raw is Dictionary or raw.size() != 3 or not _integer(raw.get("version"), VERSION, VERSION) \
			or not _integer(raw.get("world_seed"), _seed, _seed) or not raw.get("sites") is Dictionary \
			or raw.sites.is_empty() or raw.sites.size() > others.size() + 1:
		return false
	var decoded := {}
	for key in raw.sites:
		if not key is String:
			return false
		var owner = world if key == str(world.level_id) else others.get(key)
		if not owner is WorldState or owner.world_seed != _seed or str(owner.level_id) != key:
			return false
		var site := _decode(owner, raw.sites[key], world.tick)
		if site.is_empty():
			return false
		decoded[key] = site
	_sites = decoded
	_reindex()
	_last_tick = world.tick
	_restored = true
	return true
