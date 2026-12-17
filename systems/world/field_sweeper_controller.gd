extends RefCounted

## 当前只允许隔离测试的持有者派工。生产许可、事务、保存和远区挂接是另一个明确接口。
const Geo := preload("res://systems/world/world_geography.gd")
const Planner := preload("res://systems/world/field_sweep_plan.gd")
const Trip := preload("res://systems/world/field_sweeper_trip.gd")
const MAX_JOBS := 4
const MAX_QUOTE_FRAMES := 360
const STAMP := &"field_sweeper_controller"

var _sim: WeakRef
var _world: WorldState
var _geo: Geo
var _serial := 0
var _quotes := {}
var _reserved := {}
var _jobs := {}
var _assignments := {}
var _plans := {}
var _schedule_turn := 0
var _schedule_epoch := -1
var _queue: Array[String] = []
var frame := -1
var _authority: Callable


## 生产版只有新格式事务与持有者激活后才可开放；当前基类没有旁路。
func _allows(candidate: Simulation) -> bool:
	return _authority.is_valid() and is_same(_authority.call(candidate), true)


func _bind_authority(authority: Callable) -> void:
	if _sim == null:
		_authority = authority


func attach(sim: Simulation) -> bool:
	if _sim != null or sim == null or not _allows(sim) or sim.has_meta(STAMP) or sim._preview_level \
			or sim.state == null or sim.state.generator_version != Geo.CONTINUITY \
			or sim.state.water.geo == null or not sim.state.visited.has(sim.state.level_id):
		return false
	_sim = weakref(sim)
	_world = sim.state
	_geo = _world.water.geo
	sim.set_meta(STAMP, get_instance_id())
	return true


func _attached() -> Simulation:
	var sim: Simulation = _sim.get_ref() if _sim != null else null
	if sim == null or sim.get_meta(STAMP, 0) != get_instance_id() or not _allows(sim) \
			or sim.state != _world or _world.water.geo != _geo or sim._preview_level:
		return null
	return sim


func _ready_device(id: String, site: Dictionary, allow_dock := false) -> bool:
	var d := _world.get_device(id)
	if site.is_empty() or d.is_empty() or not d.stationed or d.paused \
			or d.cargo_used != 0 or not d.cargo.is_empty() or d.mode not in ["idle", "return"]:
		return false
	if d.pos == site.pos:
		return d.mode == "idle"
	var sim := _attached()
	return allow_dock and sim != null and sim.map.can_stand(d.pos, 0.4) \
		and sim.map.can_stand(site.pos, 0.4) and sim._accessible(d.pos) and sim._accessible(site.pos)


func _stamp(id: String) -> String:
	var d := _world.get_device(id)
	return JSON.stringify([d.get("pos"), d.get("mode"), d.get("grade"), d.get("capacity"),
		d.get("cargo_used"), d.get("stationed"), d.get("paused"), d.get("zones")], "", true, true)


func begin_quote(device: String, field: String, allow_dock := false) -> Dictionary:
	if _attached() == null:
		return {}
	if _jobs.has(device):
		return {"phase": &"busy"}
	if _world.field_taken.has(field):
		return {"phase": &"taken"}
	if _reserved.has(field) and _reserved[field] != device:
		return {"phase": &"reserved"}
	cancel(device)
	if _world.facilities.size() != 1 or _quotes.size() + _jobs.size() >= MAX_JOBS:
		return {"phase": &"unavailable"}
	var site: Dictionary = _world.facilities.values()[0]
	if not _ready_device(device, site, allow_dock):
		return {"phase": &"busy"}
	var plan := Planner.new()
	if plan.begin(_geo, _world.level_id, site.pos, field) != &"pending":
		return {"phase": &"invalid"}
	_serial += 1
	_quotes[device] = {"phase": &"pending", "field": field, "plan": plan, "due": frame + MAX_QUOTE_FRAMES,
		"serial": _serial, "station": site.id, "pos": site.pos,
		"docking": _world.devices[device].pos != site.pos, "stamp": _stamp(device)}
	_reserved[field] = device
	_queue.append(device)
	return inspect(device)


func inspect(device: String) -> Dictionary:
	var q: Dictionary = _quotes.get(device, {})
	if q.is_empty():
		return {}
	return {"phase": q.phase, "token": q.get("token", ""), "route_id": q.get("route_id", ""),
		"field": q.field, "docking": q.docking}


func _quote_current(device: String, quote: Dictionary) -> bool:
	var site: Dictionary = _world.facilities.get(quote.station, {})
	return _ready_device(device, site, quote.docking) and site.pos == quote.pos \
		and not _world.field_taken.has(quote.field) and _stamp(device) == quote.stamp


func pump_quote(epoch: int) -> void:
	if _attached() == null or epoch <= frame:
		return
	frame = epoch
	if _queue.is_empty():
		return
	var id: String = _queue.pop_front()
	var q: Dictionary = _quotes.get(id, {})
	if q.is_empty() or q.phase != &"pending":
		return
	if frame >= q.due:
		_fail_quote(id, &"budget")
		return
	if not _quote_current(id, q):
		_fail_quote(id, &"stale")
		return
	var phase: StringName = q.plan.pump(_geo)
	if phase in [&"pending", &"cold"]:
		_queue.append(id)
	elif phase == &"ready":
		q.proof = q.plan.take_result()
		q.route_id = Trip.route_key(q.proof.outbound)
		q.token = JSON.stringify([get_instance_id(), _world.get_instance_id(), q.serial, id, q.field,
			q.station, q.pos.x, q.pos.y, q.route_id, q.stamp]).sha256_text()
		q.phase = &"ready"
		q.erase("plan")
	else:
		_fail_quote(id, &"no_route" if phase == &"blocked" else phase)


func _fail_quote(id: String, phase: StringName) -> void:
	var q: Dictionary = _quotes[id]
	if _reserved.get(q.field) == id:
		_reserved.erase(q.field)
	q.phase = phase
	q.erase("plan")
	q.erase("proof")


func _trip_allowed(sim: Simulation) -> bool:
	return _attached() == sim and sim != null


## 一次授权可先保留正常近站机作为驻机，下一模拟步沿本区图真实接驳；
## 已到站的去程则可以跟首次授权一起持久化。两种形态均不能多占一个编号。
func confirm_assignment(device: String, token: String) -> bool:
	var sim := _attached()
	var q: Dictionary = _quotes.get(device, {})
	if sim == null or q.is_empty() or q.phase != &"ready" or q.token != token \
			or frame >= q.due or not _quote_current(device, q) or _reserved.get(q.field) != device \
			or not assignment_room(device):
		return false
	if q.docking:
		_assignments[device] = {"device": device, "home": _world.level_id, "station": q.station,
			"consent": token, "paused": false}
		_plans.erase(device)
		cancel(device)
		return true
	return confirm(device, token) and grant_assignment(device, token)


func confirm(device: String, token: String) -> bool:
	var sim := _attached()
	var q: Dictionary = _quotes.get(device, {})
	if sim == null or q.is_empty() or q.phase != &"ready" or q.docking or q.token != token \
			or frame >= q.due or not _quote_current(device, q) or _reserved.get(q.field) != device:
		return false
	var trip := Trip.new()
	if not trip._begin(sim, device, q.proof, _trip_allowed):
		return false
	_jobs[device] = {"trip": trip, "field": q.field, "token": token}
	_quotes.erase(device)
	return true


func cancel(device: String) -> bool:
	if _jobs.has(device):
		_jobs[device].trip.request_cancel()
		return true
	if not _quotes.has(device):
		return false
	var field: String = _quotes[device].field
	if _reserved.get(field) == device:
		_reserved.erase(field)
	_queue.erase(device)
	_quotes.erase(device)
	return true


func markers() -> Array:
	if _attached() == null:
		return []
	var ids := _jobs.keys()
	ids.sort()
	var result := []
	for id in ids:
		var marker: Dictionary = _jobs[id].trip.marker()
		if not marker.is_empty():
			result.append(marker)
	return result


## 在玩家本步动作之后调一次，以实际账而非 UI 事件提供私有事实。
func step_after_player() -> Array:
	if _attached() == null:
		return []
	var result := []
	var ids := _jobs.keys()
	ids.sort()
	for id in ids:
		var job: Dictionary = _jobs[id]
		result.append_array(job.trip.step())
		for observation: Dictionary in job.trip._take_facts():
			observation["job"] = job.token
			_record_observation(observation)
		if job.trip.marker().is_empty():
			_jobs.erase(id)
			if _reserved.get(job.field) == id:
				_reserved.erase(job.field)
	return result


var _observations := []


func _record_observation(row: Dictionary) -> void:
	_observations.append(row)


func drain_observations() -> Array:
	var rows := _observations
	_observations = []
	return rows


## 地名切换仅换真实接收站持有者，不能重置任务游标或复制清扫机。
func rebind_active(sim: Simulation) -> bool:
	if _sim == null or _sim.get_ref() != sim or sim.get_meta(STAMP, 0) != get_instance_id() \
			or not _allows(sim) or sim.state.water.geo != _geo:
		return false
	for id: String in _quotes.keys():
		cancel(id)
	_world = sim.state
	return true


func job_homes() -> Array:
	var homes := {}
	var sim := _attached()
	if sim != null:
		for assignment: Dictionary in _assignments.values():
			if sim._sweeper_transit.contains(assignment.device):
				homes[str(assignment.home)] = true
	for row: Dictionary in _jobs.values():
		var marker: Dictionary = row.trip.marker()
		if not marker.is_empty():
			homes[str(marker.region)] = true
	var keys := homes.keys()
	keys.sort()
	return keys


func needed() -> Array:
	var homes := job_homes()
	for assignment: Dictionary in _assignments.values():
		if not assignment.paused and str(assignment.home) not in homes:
			homes.append(str(assignment.home))
	homes.sort()
	return homes


func boundary_blocked() -> bool:
	return not _jobs.is_empty()


## 跨区、改档或退出的调用方必须先过边界；尚无持久化支持时不能默默丢在途。
func close_boundary() -> bool:
	if boundary_blocked():
		return false
	var sim: Simulation = _sim.get_ref() if _sim != null else null
	if sim != null and sim.get_meta(STAMP, 0) == get_instance_id():
		sim.remove_meta(STAMP)
	_sim = null
	_world = null
	_geo = null
	_quotes.clear()
	_queue.clear()
	_reserved.clear()
	_assignments.clear()
	_plans.clear()
	return true

## 拒绝未知字段、错误层/地名、同名设备及重复野外件；失败时不改变传入的 ID 账。
static func decode_rows(raw: Variant, world: WorldState, regions: Dictionary, used_device_ids: Dictionary) -> Variant:
	if not raw is Array or raw.size() > MAX_JOBS or world == null or world.generator_version != Geo.CONTINUITY:
		return null
	var ids := {}
	var fields := {}
	var tokens := {}
	var result := []
	for x in raw:
		var row := Trip.validate_row(x, world, regions)
		if row.is_empty() or world.devices.has(row.device) or used_device_ids.has(row.device) \
				or ids.has(row.device) or fields.has(row.field) or tokens.has(row.id):
			return null
		ids[row.device] = true
		fields[row.field] = true
		tokens[row.id] = true
		result.append(row)
	used_device_ids.merge(ids)
	result.sort_custom(func(a, b): return a.device < b.device)
	return result


func snapshot_rows() -> Array:
	var keys := _jobs.keys()
	keys.sort()
	var rows := []
	for id in keys:
		var job: Dictionary = _jobs[id]
		rows.append(job.trip.snapshot_row(job.token))
	return rows


func restore_rows(raw: Variant) -> bool:
	var sim := _attached()
	if sim == null or not _jobs.is_empty() or not _quotes.is_empty():
		return false
	var ids := sim._parked.duplicate()
	for marker in sim._sweeper_transit.markers(_world.world_size):
		ids[marker.id] = true
	var rows = decode_rows(raw, _world, sim._remote.snapshot(sim._regions), ids)
	if rows == null:
		return false
	for row: Dictionary in rows:
		if row.home != _world.level_id and not sim._remote.running.has(str(row.home)):
			return false
	for row: Dictionary in rows:
		var trip := Trip.new()
		trip._restore_checked(sim, _trip_allowed, row)
		_jobs[row.device] = {"trip": trip, "field": row.field, "token": row.id}
		_reserved[row.field] = row.device
	return true


## 整片地形授权独立于单趟。重复派工只继承已确认的本机、本地名、真实站。
func grant_assignment(device: String, token: String) -> bool:
	if _attached() == null or not _jobs.has(device) or _jobs[device].token != token \
			or (not _assignments.has(device) and _assignments.size() >= MAX_JOBS):
		return false
	var row: Dictionary = _jobs[device].trip.snapshot_row(token)
	_assignments[device] = {"device": device, "home": row.home, "station": row.station, "consent": token,
		"paused": false}
	_plans.erase(device)
	return true


func grant_cross_assignment(device: String, target: int, station: String, token: String) -> bool:
	var sim := _attached()
	if sim == null or not assignment_room(device) or station.is_empty() or not Trip._hex(token) \
			or _jobs.has(device) or _world.devices.has(device):
		return false
	var transit: Dictionary = sim._sweeper_transit.marker(device, _world.world_size)
	if transit.is_empty() or transit.target != target or not _world.visited.has(target):
		return false
	_assignments[device] = {"device": device, "home": target, "station": station, "consent": token,
		"paused": transit.paused}
	_plans.erase(device)
	return true


func assignment_room(device: String) -> bool:
	return _assignments.has(device) or _assignments.size() < MAX_JOBS


func pause_assignment(device: String, paused: bool) -> bool:
	var sim := _attached()
	if sim == null or sim._sweeper_transit.contains(device) or not _assignments.has(device):
		return false
	_assignments[device].paused = paused
	_plans.erase(device)
	if paused and _jobs.has(device):
		_jobs[device].trip.request_pause()
	return true


func revoke_assignment(device: String) -> void:
	if _assignments.erase(device):
		_plans.erase(device)


func snapshot_assignments() -> Array:
	var ids := _assignments.keys()
	ids.sort()
	var rows := []
	for id in ids:
		rows.append(_assignments[id].duplicate())
	return rows


func restore_assignments(rows: Array) -> bool:
	if _attached() == null or not _assignments.is_empty() or rows.size() > MAX_JOBS:
		return false
	var accepted := {}
	for row in rows:
		# SaveCodec already validates normalized row and station/owner before Simulator activates.
		if not row is Dictionary or row.size() != 5 or not row.get("device") is String \
				or not row.get("home") is int or not row.get("station") is String \
				or not Trip._hex(row.get("consent")) or not row.get("paused") is bool \
				or accepted.has(row.device):
			return false
		var home := _home(row.home)
		if home == null or not home.facilities.has(row.station):
			return false
		var pending_cross: Dictionary = _attached()._sweeper_transit.marker(row.device, _world.world_size)
		if not pending_cross.is_empty():
			if _jobs.has(row.device) or home.devices.has(row.device) or pending_cross.target != row.home \
					or pending_cross.paused != row.paused:
				return false
		elif _jobs.has(row.device):
			var trip: Dictionary = _jobs[row.device].trip.snapshot_row(_jobs[row.device].token)
			if trip.home != row.home or trip.station != row.station or home.devices.has(row.device):
				return false
		else:
			var resident := home.get_device(row.device)
			if resident.is_empty() or not resident.stationed or resident.paused != row.paused:
				return false
		accepted[row.device] = row.duplicate()
	if _jobs.keys().any(func(id): return not accepted.has(id)):
		return false
	_assignments = accepted
	return true


func _home(id: int) -> WorldState:
	var sim := _attached()
	if sim == null or not _world.visited.has(id):
		return null
	return _world if _world.level_id == id else sim._remote.running.get(str(id))


static func ordered_near(ids: Array, at: Vector2i) -> Array:
	var ordered := []
	for field: String in ids:
		var parts := field.rsplit("_", true, 3)
		var cell := Vector2i(int(parts[1]), int(parts[2]))
		ordered.append({"id": field, "dist": absi(cell.x - at.x) + absi(cell.y - at.y)})
	ordered.sort_custom(func(a, b): return a.id < b.id if a.dist == b.dist else a.dist < b.dist)
	return ordered.map(func(row): return row.id)


func has_assignment_home(home: int) -> bool:
	return _assignments.values().any(func(row): return row.home == home)


func assignment_status() -> Array:
	var out := snapshot_assignments()
	for row: Dictionary in out:
		var status: StringName = _plans.get(row.device, {}).get("phase", &"pending")
		if row.paused:
			status = &"paused"
		elif _jobs.has(row.device):
			status = &"working"
		elif _attached() != null and _attached()._sweeper_transit.contains(row.device):
			status = &"travelling"
		else:
			var home := _home(row.home)
			if home != null:
				var cleaner := home.get_device(row.device)
				var site: Dictionary = home.facilities.get(row.station, {})
				if status == &"pending" and not cleaner.is_empty() and not site.is_empty() \
						and cleaner.pos != site.pos and cleaner.cargo_used == 0:
					status = &"docking"
				elif status == &"exterior_empty" and home.wastes.is_empty() and not site.is_empty() \
						and str(row.home) not in job_homes():
					var all_returned := true
					var base: Vector2 = site.pos
					for d: Dictionary in home.devices.values():
						if d.mode != "idle" or d.cargo_used != 0 or not d.cargo.is_empty() \
								or d.pos.distance_to(base) > Trip.Rules.DEVICE_DEPOSIT_RANGE * 1.5:
							all_returned = false
							break
					if all_returned:
						status = &"complete"
		row["status"] = status
	return out


## 只有在线数据持有人推进未批准路线。一次共享步至多推进一个工作片，
## 对已证明无路的候选继续尝试其他目标。预算失败保留剩余，不伪造区域已清。
func pump_assignments(epoch: int) -> void:
	var sim := _attached()
	if sim == null or epoch <= _schedule_epoch or _assignments.is_empty() or _jobs.size() >= MAX_JOBS:
		return
	_schedule_epoch = epoch
	var ids := _assignments.keys()
	ids.sort()
	_schedule_turn = posmod(_schedule_turn, ids.size())
	var device: String = ids[_schedule_turn]
	_schedule_turn += 1
	var grant: Dictionary = _assignments[device]
	if grant.paused or _jobs.has(device) or _quotes.has(device):
		return
	var home := _home(grant.home)
	if home == null or home.facilities.size() != 1:
		return
	var site: Dictionary = home.facilities.get(grant.station, {})
	var resident := home.get_device(device)
	if site.is_empty() or resident.is_empty() or not resident.stationed or resident.paused \
			or resident.mode != "idle" or not resident.cargo.is_empty() or resident.cargo_used != 0 \
			or resident.pos != site.pos or home.facility_input_used(site) >= site.input_limit:
		return
	if _plans.has(device) and (_plans[device].pos != site.pos \
			or _plans[device].capacity != resident.capacity or _plans[device].count != _world.field_taken.size()):
		_plans.erase(device)
	if not _plans.has(device):
		var cursor := _geo.field_cursor(grant.home)
		if cursor == null:
			return
		_plans[device] = {"cursor": cursor, "pos": site.pos, "phase": &"pending", "skips": {},
			"count": _world.field_taken.size(), "capacity": resident.capacity, "plan": null}
	var work: Dictionary = _plans[device]
	if work.phase != &"pending":
		return
	if work.cursor != null:
		var entries: Dictionary = work.cursor.pump(_geo, _world.field_taken, 32)
		if entries.status == &"pending":
			return
		if entries.status != &"remaining":
			work.phase = &"exterior_empty" if entries.status == &"complete" else &"uncertain"
			return
		work.candidates = ordered_near(entries.ids, _geo.absolute(grant.home, Vector2i(site.pos.floor())))
		work.index = 0
		work.cursor = null
		return
	if work.plan == null:
		if work.index >= work.candidates.size():
			work.phase = &"uncertain"
			return
		var native: String = work.candidates[work.index]
		work.index += 1
		if _world.field_taken.has(native):
			return
		if _reserved.has(native):
			work.skips[native] = true
			# Other reservation release may create a fresh route even if it never collected.
			work.candidates.append(native)
			work.candidates.remove_at(work.index - 1)
			work.index -= 1
			return
		var lookup := _geo.field_item(native)
		var item: String = lookup.get("item_id", "")
		var unit := home.unit_of(item)
		if not home.item_units.has(item) or not home.item_materials.has(item) \
				or WorldState.Water.GOODS.has(item) or unit > resident.capacity or unit > site.input_limit \
				or (not site.accepted_items.is_empty() and not site.accepted_items.has(item)):
			return
		var plan := Planner.new()
		if plan.begin(_geo, grant.home, site.pos, native) == &"pending":
			work.plan = plan
			work.field = native
			work.slices = 0
		return
	var native: String = work.field
	if _world.field_taken.has(native) or _reserved.has(native):
		work.plan = null
		return
	work.slices += 1
	var phase: StringName = work.plan.pump(_geo, 48)
	if phase == &"ready":
		var proof: Dictionary = work.plan.take_result()
		work.plan = null
		_serial += 1
		var token := JSON.stringify([grant.consent, native, _world.tick, _serial]).sha256_text()
		var trip := Trip.new()
		if trip._begin(sim, device, proof, _trip_allowed, home):
			_jobs[device] = {"trip": trip, "field": native, "token": token}
			_reserved[native] = device
			_plans.erase(device)
	elif phase not in [&"pending", &"cold"] or work.slices >= MAX_QUOTE_FRAMES:
		work.plan = null


## 正在核对外圈时机体应驻站而不是普通机队拿走唯一的设备控制权。
func held_dock() -> Dictionary:
	var ids := {}
	for grant: Dictionary in _assignments.values():
		if not grant.paused and not _jobs.has(grant.device) \
				and _plans.get(grant.device, {}).get("phase", &"pending") == &"pending":
			var home := _home(grant.home)
			if home == null:
				continue
			var site: Dictionary = home.facilities.get(grant.station, {})
			var device := home.get_device(grant.device)
			if not device.is_empty() and not site.is_empty() and device.stationed and not device.paused \
					and (device.mode == "idle" or (device.mode == "return" and device.path_target == "@home")) \
					and device.cargo_used == 0:
				if home != _world and device.pos != site.pos \
						and not _attached()._remote.ready_field_sweeper_return(_world, str(grant.home)):
					continue
				ids[grant.device] = true
	return ids
