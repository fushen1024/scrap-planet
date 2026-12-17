extends "res://systems/world/sweeper_route.gd"
## Optional, one-shot geometric relay for explicit v45 field consent.
## Pauses, never restarts, direct A*. An intermediate native gate is only terrain,
## not an arrival, a visit, a depot choice, or a second persisted job.
const Kernel := preload("res://systems/world/sweeper_route.gd")
const DIRECT_FIRST_PUMPS := 48
const RELAY_PUMPS := 80
const MIN_DISTANCE := 256
const MAX_TAIL_DISTANCE := 112
const MAX_DETOUR_ESTIMATE := 192

enum Stage {DIRECT, CENTER, FIRST, SECOND, VERIFY, DONE}

var _terrain: Geo
var _relay_stage := Stage.DIRECT
var _relay_tried := false
var _direct_pumps := 0
var _relay_pumps := 0
var _requested_center := 0
var _origin_id := 0
var _target_id := 0
var _origin_pos := Vector2.ZERO
var _target_pos := Vector2.ZERO
var _real_start := Vector2i.ZERO
var _real_end := Vector2i.ZERO
var _pivot_id := 0
var _pivot_pos := Vector2.ZERO
var _leg: Kernel
var _head := PackedVector2Array()
var _tail := PackedVector2Array()
var _raw_index := 0
var _previous := Vector2i.ZERO
var _trim_to := -1
var _joined: Array[Vector2] = []
var _seen := {}
var _output := {}


func begin(geo: Geo, from_id: int, from_local: Vector2, to_id: int, to_local: Vector2) -> StringName:
	cancel()
	var phase := super.begin(geo, from_id, from_local, to_id, to_local)
	if phase != PENDING:
		return phase
	_terrain = geo
	_relay_stage = Stage.DIRECT
	_relay_tried = false
	_direct_pumps = 0
	_relay_pumps = 0
	_origin_id = from_id
	_target_id = to_id
	_origin_pos = from_local
	_target_pos = to_local
	_real_start = geo.absolute(from_id, Vector2i(from_local.floor()))
	_real_end = geo.absolute(to_id, Vector2i(to_local.floor()))
	return phase


func status() -> StringName:
	return READY if _relay_stage == Stage.DONE else super.status()


func required_center() -> int:
	return _requested_center


func take_result() -> Dictionary:
	if _relay_stage != Stage.DONE:
		return super.take_result()
	var result := _output
	_output = {}
	return result


func cancel() -> void:
	super.cancel()
	_reset_relay()
	_terrain = null
	_output = {}
	_relay_stage = Stage.DIRECT


func abandon_relay() -> bool:
	if _relay_stage in [Stage.DIRECT, Stage.DONE]:
		return false
	_reset_relay()
	_relay_stage = Stage.DIRECT
	return true


func _reset_relay() -> void:
	if _leg != null:
		_leg.cancel()
	_leg = null
	_requested_center = 0
	_head = PackedVector2Array()
	_tail = PackedVector2Array()
	_raw_index = 0
	_trim_to = -1
	_joined.clear()
	_seen.clear()


func pump(work_limit := DEFAULT_WORK_LIMIT, time_usec := SLICE_USEC) -> StringName:
	_requested_center = 0
	if _relay_stage == Stage.DONE:
		return READY
	if _relay_stage == Stage.DIRECT:
		var phase := super.pump(work_limit, time_usec)
		_requested_center = super.required_center()
		if phase == PENDING and _requested_center == 0 and not _relay_tried:
			_direct_pumps += 1
			if _direct_pumps >= DIRECT_FIRST_PUMPS:
				_relay_tried = true
				_pivot_id = _choose_pivot()
				if _pivot_id != 0:
					_relay_stage = Stage.CENTER
		return phase
	if Time.get_ticks_usec() >= _expires:
		abandon_relay()
		return super.pump(work_limit, time_usec)
	_relay_pumps += 1
	if _relay_pumps > RELAY_PUMPS:
		abandon_relay()
		return PENDING
	match _relay_stage:
		Stage.CENTER:
			# Read a native gate only when the existing asynchronous center mechanism bound it.
			var home: Dictionary = _terrain._centers.get(_pivot_id, {})
			if home.is_empty():
				_requested_center = _pivot_id
				return PENDING
			var gate: Vector2i = home.gate
			_pivot_pos = Vector2(_terrain.relative(_pivot_id, gate)) + Vector2.ONE * 0.5
			_start_leg(true)
		Stage.FIRST, Stage.SECOND:
			var phase := _leg.pump(work_limit, time_usec)
			_requested_center = _leg.required_center()
			if phase == READY:
				var chain: PackedVector2Array = _leg.take_result().cells
				if _relay_stage == Stage.FIRST:
					_head = chain
					_start_leg(false)
				else:
					_tail = chain
					if _head.size() < 2 or _tail.size() < 2 or _head[-1] != _tail[0]:
						abandon_relay()
					else:
						_leg = null
						_relay_stage = Stage.VERIFY
			elif phase != PENDING:
				abandon_relay()  # Leg failure is never a proof about the original endpoints.
		Stage.VERIFY:
			return _verify(work_limit, time_usec)
	return PENDING


func _span(a: Vector2i, b: Vector2i, size: Vector2i) -> int:
	var dx := absi(a.x - b.x)
	return mini(dx, size.x - dx) + absi(a.y - b.y)


func _choose_pivot() -> int:
	var size := _terrain.world_size
	var direct := _span(_real_start, _real_end, size)
	if direct < MIN_DISTANCE:
		return 0
	var end_origin := _terrain.anchor(_target_id)
	var best := 0
	var best_score := 1 << 30
	for id in range(1, 21):
		if id == _origin_id or id == _target_id or _terrain.area(id) <= 0:
			continue
		var point := _terrain.absolute(id, Vector2i(32, 32))
		var tail := _span(point, _real_end, size)
		var cost := _span(_real_start, point, size) + tail
		if tail > MAX_TAIL_DISTANCE or cost > direct + MAX_DETOUR_ESTIMATE:
			continue
		# A nearby lateral center is just a stable first guess; geometry, not this rank, authorizes the route.
		var latitude_penalty := int(_terrain.anchor(id).y != end_origin.y) * 4096
		var score := (latitude_penalty + cost) * 256 + tail
		if score < best_score:
			best = id
			best_score = score
	return best


func _start_leg(first: bool) -> void:
	_leg = Kernel.new()
	var phase := _leg.begin(_terrain, _origin_id, _origin_pos, _pivot_id, _pivot_pos) if first \
		else _leg.begin(_terrain, _pivot_id, _pivot_pos, _target_id, _target_pos)
	if phase != PENDING:
		abandon_relay()
	else:
		_relay_stage = Stage.FIRST if first else Stage.SECOND


func _verify(work_limit: int, time_usec: int) -> StringName:
	var size := _terrain.world_size
	var deadline := Time.get_ticks_usec() + clampi(time_usec, 1, SLICE_USEC)
	for i in clampi(work_limit, 1, DEFAULT_WORK_LIMIT):
		if Time.get_ticks_usec() >= deadline:
			break
		if _trim_to >= 0:
			if _joined.size() - 1 > _trim_to:
				_seen.erase(Vector2i(_joined.pop_back()))
				continue
			_trim_to = -1
		if _raw_index == _head.size() + _tail.size() - 1:
			if _joined.size() < 2 or _joined.size() > MAX_ROUTE_CELLS \
					or Vector2i(_joined[0]) != _real_start or Vector2i(_joined[-1]) != _real_end:
				abandon_relay()
				return PENDING
			_output = {"from_id": _origin_id, "from_local": _origin_pos,
				"to_id": _target_id, "to_local": _target_pos, "start": _real_start,
				"goal": _real_end, "cells": PackedVector2Array(_joined)}
			super.cancel() # Release the suspended direct search only after success.
			_reset_relay()
			_relay_stage = Stage.DONE
			return READY
		var raw := _head[_raw_index] if _raw_index < _head.size() else _tail[_raw_index - _head.size() + 1]
		var p := Vector2i(raw)
		if raw != Vector2(p) or p.x < 0 or p.x >= size.x or p.y < 0 or p.y >= size.y \
				or (_raw_index > 0 and _span(_previous, p, size) != 1):
			abandon_relay()
			return PENDING
		var depth := _terrain.sweeper_route_depth(p)
		if depth == Geo.SWEEPER_DEPTH_COLD:
			_requested_center = _terrain.owner(p)
			return PENDING
		if depth != Geo.LAND:
			abandon_relay()
			return PENDING
		if _seen.has(p):
			_trim_to = _seen[p]
		else:
			_seen[p] = _joined.size()
			_joined.append(raw)
		_previous = p
		_raw_index += 1
	return PENDING
