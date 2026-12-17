extends RefCounted

## 西岸只有一台采藻机。种群和库存归生态及世界管理，设备只记工时、留量与配额。
const M := preload("res://data/merchant_rules.gd")
const Work := preload("res://core/powered_work.gd")
const Bed := preload("res://systems/eco/meadow_habitat.gd")
const PERIODS := [1800, 1350, 900, 750, 600]
const QUOTAS := [-1, 3, 6, 12]
var _unit := {}
var _grade := -1
var _last_tick := -1
var _prepared := false
var _working := false
var _powered := false


func snapshot() -> Dictionary:
	return _unit.duplicate(true)


func total() -> int:
	return _unit.get("harvested", 0)


static func _grade_of(key: Variant) -> int:
	if key is String:
		for grade in PERIODS.size():
			if key == "precision_rotor/%d" % grade:
				return grade
	return -1


func restore(world: WorldState, raw: Variant, version: int) -> bool:
	if version < 33 or version > WorldState.SCHEMA_VERSION or world.kelp_farm != self \
			or not _unit.is_empty() or not raw is Dictionary or raw.size() != 10 + int(raw.has("sale")) \
			or not Bed._integer(raw.get("version"), 1, 1) or not Bed._integer(raw.get("world_seed"), world.world_seed, world.world_seed) \
			or not Bed._integer(raw.get("level_id"), 1, 1) or not raw.get("enabled") is bool \
			or not Bed._integer(raw.get("keep"), 6, 11) or not Bed._integer(raw.get("quota"), -1, 12) \
			or not Bed._integer(raw.get("harvested"), 0, world.tick) or not raw.get("job") is Dictionary:
		return false
	var paid: int = world.merchants.kelp_purchase_tick()
	var grade := _grade_of(raw.get("rotor"))
	if paid < 0 or not Bed._integer(raw.get("installed_tick"), paid, world.tick) or grade < 0 \
			or not world.industry.discovered.has("precision_rotor") or not world.ecology.kelp_evidence(world):
		return false
	var duration: int = PERIODS[grade]
	var job := Work.decode(raw.job, duration, true)
	if job.is_empty() or job.size() != raw.job.size():
		return false
	var done := int(raw.harvested)
	var quota := int(raw.quota)
	var credit: int = (duration - int(job.remaining)) * Work.SCALE + int(job.get("work_credit", 0))
	if quota >= 0:
		var least := 3 if quota <= 3 else (6 if quota <= 6 else 12)
		if done < least - quota or (quota == 0 and (raw.enabled or credit > 0)):
			return false
	var elapsed := world.tick - int(raw.installed_tick)
	if done * duration * Work.SCALE + credit > elapsed * Work.SCALE:
		return false
	if raw.has("sale"):
		if version < 36 or not raw.sale is Dictionary or raw.sale.size() != 2 \
				or not Bed._integer(raw.sale.get("keep"), 0, 99) \
				or not Bed._integer(raw.sale.get("min_price"), M.KELP.remote, M.KELP.docked):
			return false
	_unit = {"version": 1, "world_seed": world.world_seed, "level_id": 1, "rotor": raw.rotor,
		"installed_tick": int(raw.installed_tick), "enabled": raw.enabled, "keep": int(raw.keep),
		"quota": quota, "job": job, "harvested": done}
	if raw.has("sale"):
		_unit.sale = {"keep": int(raw.sale.keep), "min_price": int(raw.sale.min_price)}
	_last_tick = world.tick
	_grade = grade
	return true


static func _fail(code: StringName) -> Dictionary:
	return {"ok": false, "code": code, "events": [], "data": {}}


static func _ok(world: WorldState, kind: StringName, data: Dictionary) -> Dictionary:
	return {"ok": true, "code": &"ok", "data": data,
		"events": [{"type": kind, "tick": world.tick, "payload": data.duplicate(true)}]}


static func _population(world: WorldState) -> int:
	var bed: Bed = world.ecology._plots.get(Bed.WEST)
	return 0 if bed == null else int(bed._populations.get(Bed.KELP, 0))


func _reason(world: WorldState) -> StringName:
	if not _unit.enabled:
		return &"paused"
	var bed: Bed = world.ecology._plots.get(Bed.WEST)
	if not bed:
		return &"habitat_mismatch"
	if int(bed._populations.get(Bed.KELP, 0)) <= _unit.keep:
		return &"no_surplus"
	return bed.kelp_harvest_reason(world)


func _quote(world: WorldState, grade: int) -> Dictionary:
	var rotor := "precision_rotor/%d" % grade
	var n := int(world.industry.products.get(rotor, 0)) - world.industry.production.reserved(rotor)
	if n < 1 or not world.industry.discovered.has("precision_rotor"):
		return {}
	var order := {"world_seed": world.world_seed, "level_id": 1, "grade": grade, "rotor": rotor,
		"available": n, "period_ticks": PERIODS[grade]}
	var scope := "%d:%d:" % [world.get_instance_id(), get_instance_id()]
	order["quote_id"] = (scope + JSON.stringify(order)).sha256_text()
	return order


func marker(world: WorldState) -> Dictionary:
	if _unit.is_empty() or world.level_id != 1 or not world.water.active:
		return {}
	var bed: Bed = world.ecology._west
	if bed == null:
		return {}
	var anchor: Vector2i = bed._descriptor.anchors[Bed.KELP][0]
	return {"site": Vector2(anchor) + Vector2.ONE * 0.5, "enabled": _unit.enabled,
		"running": _powered and _reason(world) == &"ok",
		"progress": 1.0 - float(_unit.job.remaining) / PERIODS[_grade]}


func view(world: WorldState) -> Dictionary:
	if world.kelp_farm != self:
		return {}
	var offer: Dictionary = world.merchants.kelp_blueprint_offer(world)
	var row := {"world_seed": world.world_seed, "level_id": 1, "blueprint": offer,
		"installed": not _unit.is_empty(), "reason": &"habitat_mismatch", "quotes": {},
		"enabled": false, "keep": 6, "quota": -1, "grade": _grade, "period_ticks": 0, "remaining": 0,
		"periods": PERIODS.duplicate(), "population": _population(world), "stored": world.material_count(Bed.BIOMASS),
		"harvested": total()}
	if not _unit.is_empty():
		row["sale"] = world.merchants.kelp_sale_view(world)
		row.enabled = _unit.enabled
		row.keep = _unit.keep
		row.quota = _unit.quota
		row.period_ticks = PERIODS[_grade]
		row.remaining = _unit.job.remaining
		row.reason = _reason(world)
	elif world.level_id == 1 and world.water.active and world.ecology._west != null:
		row.reason = world.ecology._west.kelp_readiness(world) if offer.owned else &"blueprint_required"
		if row.reason == &"ok":
			for grade in PERIODS.size():
				var q := _quote(world, grade)
				if not q.is_empty():
					row.quotes[q.rotor] = q
			if row.quotes.is_empty():
				row.reason = &"insufficient_materials"
	return row


func install(world: WorldState, payload: Dictionary) -> Dictionary:
	var grade := _grade_of(payload.get("rotor"))
	if grade < 0 or _prepared or not _unit.is_empty() or world.kelp_farm != self:
		return _fail(&"invalid_payload")
	var q: Dictionary = view(world).quotes.get(payload.rotor, {})
	if q.is_empty() or q.size() != payload.size() or world.industry.products.is_read_only():
		return _fail(&"quote_changed")
	for key in payload:
		if not key is String or not q.has(key) or not is_same(q[key], payload[key]):
			return _fail(&"quote_changed")
	var products := world.industry.products
	products[q.rotor] -= 1
	if products[q.rotor] == 0:
		products.erase(q.rotor)
	_grade = grade
	_last_tick = world.tick
	_unit = {"version": 1, "level_id": 1, "world_seed": world.world_seed, "installed_tick": world.tick,
		"rotor": q.rotor, "enabled": false, "keep": 6, "quota": -1, "harvested": 0,
		"job": {"remaining": PERIODS[grade]}}
	return _ok(world, &"kelp_farm_installed", q)


func configure(world: WorldState, p: Dictionary) -> Dictionary:
	if _unit.is_empty() or _prepared or world.kelp_farm != self or world.level_id != 1 \
			or p.size() != 5 or not is_same(p.get("world_seed"), world.world_seed) or not is_same(p.get("level_id"), 1) \
			or not p.get("enabled") is bool or not p.get("keep") is int or p.keep < 6 or p.keep > 11 \
			or not p.get("quota") is int or (p.quota not in QUOTAS and p.quota != _unit.quota) \
			or (p.enabled and p.quota == 0):
		return _fail(&"invalid_payload")
	if p.enabled == _unit.enabled and p.keep == _unit.keep and p.quota == _unit.quota:
		return _fail(&"unchanged")
	_unit.enabled = p.enabled
	_unit.keep = p.keep
	_unit.quota = p.quota
	return _ok(world, &"kelp_farm_changed", p.duplicate())


func sale_enabled() -> bool:
	return _unit.has("sale")


func sale_rule() -> Dictionary:
	return _unit.get("sale", {}).duplicate()


func configure_sale(world: WorldState, p: Dictionary) -> Dictionary:
	if _unit.is_empty() or _prepared or world.kelp_farm != self or world.level_id != 1 \
			or not world.water.active or world.water.world_seed != world.world_seed \
			or p.size() != 5 or not is_same(p.get("world_seed"), world.world_seed) or not is_same(p.get("level_id"), 1) \
			or not p.get("enabled") is bool or not p.get("keep") is int or p.keep < 0 or p.keep > 99 \
			or not p.get("min_price") is int or p.min_price not in [M.KELP.remote, M.KELP.docked]:
		return _fail(&"invalid_payload")
	var rule := {"keep": p.keep, "min_price": p.min_price} if p.enabled else {}
	if rule == sale_rule():
		return _fail(&"unchanged")
	if p.enabled:
		_unit.sale = rule
	else:
		_unit.erase("sale")
	return _ok(world, &"kelp_sale_changed", p.duplicate())


func prepare(world: WorldState) -> int:
	if _unit.is_empty():
		return 0
	if _prepared or world.kelp_farm != self or world.tick != _last_tick + 1:
		return -1
	_last_tick = world.tick
	_prepared = true
	_working = _reason(world) == &"ok"
	return int(_working)


func prepared_count(world: WorldState) -> int:
	return int(_working and _prepared and world.kelp_farm == self and _last_tick == world.tick)


func consume(world: WorldState, units: int, events: Array) -> bool:
	if _unit.is_empty():
		return true
	if not _prepared or world.kelp_farm != self or _last_tick != world.tick or events.is_read_only() \
			or not world.power.kelp_grant(world.tick, int(_working), units):
		return false
	_prepared = false
	_powered = _working and units > 0
	if not _powered:
		return true
	var left := Work.advance(_unit.job, units)
	if left != 0:
		return left > 0
	if not world.ecology.cut_for_machine(world, _unit.keep):
		return false
	_unit.job = {"remaining": PERIODS[_grade]}
	_unit.harvested += 1
	if _unit.quota > 0:
		_unit.quota -= 1
		if _unit.quota == 0:
			_unit.enabled = false
	events.append({"type": &"kelp_harvested", "tick": world.tick, "payload": {"level_id": 1,
		"automatic": true, "species": Bed.KELP, "zone": Bed.WEST, "quantity": 1, "materials": {Bed.BIOMASS: 1}}})
	return true
