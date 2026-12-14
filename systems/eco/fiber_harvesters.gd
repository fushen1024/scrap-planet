extends RefCounted

## G09 / 06.2：栖地按地图身份登记，草株和纤维始终以生态账与根库存为唯一事实。
const Work := preload("res://core/powered_work.gd")
const Habitat := preload("res://systems/eco/meadow_habitat.gd")
const PERIODS := [1800, 1500, 1200, 1050, 900]
const GRASS := "fiber_grass"
const MATERIAL := "plant_fiber"
const VERSION := 1
var _seed := -1
var _sites := {}
var _order := []
var _pending := []
var _last_tick := 0
var _ready := false


func setup(world_seed: int) -> void:
	if _seed < 0:
		_seed = world_seed


func snapshot() -> Dictionary:
	return {"version": VERSION, "world_seed": _seed, "sites": _sites.duplicate(true)}


func restore(world: WorldState, raw: Variant, version: int) -> bool:
	if _ready or not _sites.is_empty() or version < 3 or version > WorldState.SCHEMA_VERSION \
			or world == null or world.world_seed != _seed:
		return false
	if version < 24 and raw == null:
		raw = {"version": VERSION, "world_seed": _seed, "sites": {}}
	if not raw is Dictionary or raw.size() != 3 or not Habitat._integer(raw.get("version"), VERSION, VERSION) \
			or not Habitat._integer(raw.get("world_seed"), _seed, _seed) or not raw.get("sites") is Dictionary:
		return false
	if raw.sites.size() > world.ecology.plot_count() or (version < 24 and not raw.sites.is_empty()):
		return false
	var decoded := {}
	for key in raw.sites:
		if not key is String or not world.ecology._plots.has(key) or not world.merchants.has_harvester_license() \
				or not world.industry.discovered.has("precision_rotor"):
			return false
		var plot: Habitat = world.ecology._plots[key]
		# 投放后植物与动物不消失。后续可能新建未治理设备，保留其作业机但不能推进。
		if plot.profile != "meadow" or plot._clean != 10000 or plot._tick != world.tick or str(plot._level) != key:
			return false
		for id in plot.goals:
			if plot._populations.get(id, 0) < plot.goals[id]:
				return false
		var site := _decode(raw.sites[key], world.tick, world.merchants.purchase_tick())
		if site.is_empty():
			return false
		decoded[key] = site
	_sites = decoded
	_reindex()
	_last_tick = world.tick
	_pending.clear()
	return true


static func _grade(rotor: Variant) -> int:
	if rotor is String:
		for grade in PERIODS.size():
			if rotor == "precision_rotor/%d" % grade:
				return grade
	return -1


static func _decode(site: Variant, tick: int, paid: int) -> Dictionary:
	if not site is Dictionary or site.size() != 6 or not site.get("enabled") is bool \
			or not Habitat._integer(site.get("installed_tick"), paid, tick) \
			or not Habitat._integer(site.get("keep"), 6, 11) or not Habitat._integer(site.get("quota"), -1, 12) \
			or (site.enabled and site.quota == 0) or not site.get("job") is Dictionary:
		return {}
	var grade := _grade(site.get("rotor"))
	if grade < 0:
		return {}
	var job := Work.decode(site.job, PERIODS[grade], true)
	if job.is_empty() or job.size() != site.job.size():
		return {}
	var elapsed: int = (PERIODS[grade] - job.remaining) * Work.SCALE + job.get("work_credit", 0)
	# 可设置的有限批次仅3/6/12。其他剩余额度必须有实际跑完相应周期的时间。
	var quota := int(site.quota)
	if quota >= 0:
		var minimum := 3 if quota <= 3 else (6 if quota <= 6 else 12)
		if quota == 0 and elapsed > 0:
			return {}
		elapsed += (minimum - quota) * PERIODS[grade] * Work.SCALE
	if elapsed > (tick - int(site.installed_tick)) * Work.SCALE:
		return {}
	return {"rotor": site.rotor, "installed_tick": int(site.installed_tick), "enabled": site.enabled,
		"keep": int(site.keep), "quota": int(site.quota), "job": job}


func _reindex() -> void:
	_order = _sites.keys()
	_order.sort_custom(func(a, b): return int(a) < int(b))


static func _location(plot: Habitat) -> Vector2:
	# 附着在首个真实的草地采集点，不增设碰撞物，不采信存档坐标。
	return Vector2(plot._descriptor.anchors.fiber_grass[0]) + Vector2(0.5, 0.5)


func marker(world: WorldState, level_id: int) -> Dictionary:
	if _sites.is_empty():
		return {}
	var key := str(level_id)
	if not _sites.has(key) or world.world_seed != _seed or not world.ecology._plots.has(key):
		return {}
	return {"site": _location(world.ecology._plots[key]), "grade": _grade(_sites[key].rotor)}


func _eligible(world: WorldState) -> StringName:
	var plot: Habitat = world.ecology._active
	if world.harvesters != self or world.world_seed != _seed or plot == null or not plot._matches(world):
		return &"habitat_mismatch"
	var why := plot.sampled_readiness(world)
	if why != &"ok":
		return why
	if not world.merchants.has_harvester_license():
		return &"blueprint_required"
	if not world.industry.discovered.has("precision_rotor"):
		return &"insufficient_materials"
	return &"ok"


func _quote(world: WorldState, grade: int) -> Dictionary:
	var rotor := "precision_rotor/%d" % grade
	var available := int(world.industry.products.get(rotor, 0)) - world.industry.production.reserved(rotor)
	if available < 1:
		return {}
	var q := {"world_seed": _seed, "level_id": world.level_id, "available": available,
		"grade": grade, "rotor": rotor, "period_ticks": PERIODS[grade], "site": _location(world.ecology._active)}
	var scope := "%d:%d:" % [world.get_instance_id(), get_instance_id()]
	q["quote_id"] = (scope + JSON.stringify(q)).sha256_text()
	return q


static func _reason(world: WorldState, plot: Habitat, unit: Dictionary) -> StringName:
	if not unit.enabled:
		return &"quota_done" if unit.quota == 0 else &"disabled"
	return plot.sampled_harvest_reason(world, 1, unit.keep)


func view(world: WorldState) -> Dictionary:
	var active: Habitat = world.ecology._active
	var supported := active != null and active.profile == "meadow" and active._matches(world)
	var board := {"world_seed": world.world_seed, "level_id": world.level_id,
		"supported": supported, "blueprint": world.merchants.has_harvester_license(),
		"site": _location(active) if supported else Vector2.ZERO, "installed": {}, "quotes": {}, "sites": [],
		"reason": &"habitat_mismatch"}
	var capacity := Habitat.MAX_COUNT - world.material_count(MATERIAL)
	for key in _order:
		var plot: Habitat = world.ecology._plots[key]
		var unit: Dictionary = _sites[key]
		var grade := _grade(unit.rotor)
		var status := _reason(world, plot, unit)
		if status == &"ok":
			if capacity < 1:
				status = &"output_full"
			else:
				capacity -= 1
		var row := {"level_id": int(key), "site": _location(plot), "grade": grade,
			"rotor": unit.rotor, "enabled": unit.enabled, "keep": unit.keep, "quota": unit.quota,
			"period_ticks": PERIODS[grade], "remaining": unit.job.remaining, "reason": status}
		board.sites.append(row)
		if int(key) == world.level_id:
			board.installed = row.duplicate()
			board.reason = status
	if not board.installed.is_empty() or not supported:
		return board
	board.reason = _eligible(world)
	if board.reason == &"ok":
		for grade in PERIODS.size():
			var q := _quote(world, grade)
			if not q.is_empty():
				board.quotes[q.rotor] = q
		if board.quotes.is_empty():
			board.reason = &"insufficient_materials"
	return board


func install(world: WorldState, payload: Dictionary) -> Dictionary:
	var grade := _grade(payload.get("rotor"))
	var key := str(world.level_id)
	if grade < 0:
		return _fail(&"invalid_payload")
	if _sites.has(key) or _eligible(world) != &"ok":
		return _fail(&"quote_changed")
	var q := _quote(world, grade)
	if q.is_empty() or q.size() != payload.size():
		return _fail(&"quote_changed")
	for field in payload:
		if not field is String or not q.has(field) or typeof(q[field]) != typeof(payload[field]):
			return _fail(&"invalid_payload")
		if q[field] != payload[field]:
			return _fail(&"quote_changed")
	var products := world.industry.products
	if products.is_read_only():
		return _fail(&"insufficient_materials")
	products[q.rotor] -= 1
	if products[q.rotor] == 0:
		products.erase(q.rotor)
	_sites[key] = {"rotor": q.rotor, "installed_tick": world.tick, "enabled": false, "keep": 6,
		"quota": -1, "job": {"remaining": PERIODS[grade]}}
	_reindex()
	_last_tick = world.tick
	return _ok(world, &"harvester_installed", {"level_id": world.level_id, "rotor": q.rotor, "grade": grade})


func configure(world: WorldState, payload: Dictionary) -> Dictionary:
	if payload.size() != 5 or not payload.get("world_seed") is int or not payload.get("level_id") is int \
			or not payload.get("enabled") is bool or not payload.get("keep") is int \
			or payload.keep < 6 or payload.keep > 11 or not payload.get("quota") is int:
		return _fail(&"invalid_payload")
	if world.harvesters != self or world.world_seed != _seed or payload.world_seed != _seed or payload.level_id != world.level_id:
		return _fail(&"habitat_mismatch")
	var key := str(world.level_id)
	if not _sites.has(key):
		return _fail(&"unknown_entity")
	var unit: Dictionary = _sites[key]
	if (payload.quota not in [-1, 3, 6, 12] and payload.quota != unit.quota) or (payload.enabled and payload.quota == 0):
		return _fail(&"invalid_payload")
	if payload.enabled == unit.enabled and payload.keep == unit.keep and payload.quota == unit.quota:
		return _fail(&"unchanged")
	unit.enabled = payload.enabled
	unit.keep = payload.keep
	unit.quota = payload.quota
	return _ok(world, &"harvester_changed", payload.duplicate())


static func _fail(code: StringName) -> Dictionary:
	return {"ok": false, "code": code, "data": {}, "events": []}


static func _ok(world: WorldState, kind: StringName, data: Dictionary) -> Dictionary:
	return {"ok": true, "code": &"ok", "data": data,
		"events": [{"type": kind, "tick": world.tick, "payload": data.duplicate()}]}


## 全部区号共用一次调度。按真实地块顺序为每台有盈余的机器保留一个根仓位。
## 只在本步调度中持有预约；跨区和离线不得再开启第二份时钟或库存。
func prepare(world: WorldState) -> int:
	if _sites.is_empty():
		return 0
	if _ready or world.harvesters != self or world.world_seed != _seed or world.tick != _last_tick + 1:
		return -1
	_last_tick = world.tick
	_ready = true
	var capacity := Habitat.MAX_COUNT - world.material_count(MATERIAL)
	for key in _order:
		if capacity <= 0:
			break
		var plot: Habitat = world.ecology._plots[key]
		if _reason(world, plot, _sites[key]) == &"ok":
			_pending.append(key)
			capacity -= 1
	return _pending.size()


func prepared_count(world: WorldState) -> int:
	return _pending.size() if _ready and world.harvesters == self and _last_tick == world.tick else 0


func consume(world: WorldState, work_units: Variant, events: Array) -> bool:
	if _sites.is_empty():
		return true
	if not _ready or world.harvesters != self or world.tick != _last_tick or events.is_read_only() \
			or not world.power.harvester_grant(world.tick, _pending.size(), work_units):
		return false
	_ready = false
	for key in _pending:
		var unit: Dictionary = _sites[key]
		var plot: Habitat = world.ecology._plots[key]
		if work_units == 0 or _reason(world, plot, unit) != &"ok":
			continue
		var remaining := Work.advance(unit.job, work_units)
		if remaining < 0:
			return false
		if remaining > 0:
			continue
		if plot.harvest_one(world, unit.keep) != &"ok":
			return false
		world.ecology.revision += 1
		unit.job = {"remaining": PERIODS[_grade(unit.rotor)]}
		if unit.quota > 0:
			unit.quota -= 1
			if unit.quota == 0:
				unit.enabled = false
		events.append({"type": &"fiber_harvested", "tick": world.tick, "payload": {"level_id": int(key),
			"species": GRASS, "quantity": 1, "materials": {MATERIAL: 1}, "automatic": true}})
	_pending.clear()
	return true
