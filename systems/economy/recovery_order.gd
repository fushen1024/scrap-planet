extends RefCounted

## 10.1 终局兜底。玩家亲自勘测两处真实可达生境，只补一次可繁育的最小缺额。
## 不自动推进，不发币、不投种、不写成就，没有生成坐标、价格或阈值存盘。
const Habitats := preload("res://data/biome_habitat_rules.gd")
const Meadow := preload("res://systems/eco/meadow_habitat.gd")
const IndustryRules := preload("res://data/industry_rules.gd")
const MerchantRules := preload("res://data/merchant_rules.gd")
const START := {"fiber_grass": 1, "starflower": 1, "meadow_butterfly": 2}
const VERSION := 1
const RADIUS := 1.0
const BANKS := [1, 2]
var _seed := -1
var _bank := 0
var _stage := 0
var _first := -1
var _claimed := -1
var _grant := {}
var _sites := {}
var _restored := false


func setup(world_seed: int) -> bool:
	if _seed >= 0 or world_seed < 0 or world_seed > ConfigLoader.MAX_WORLD_SEED:
		return false
	_seed = world_seed
	return true


func _owns(world: WorldState) -> bool:
	return world != null and world.recovery == self and world.world_seed == _seed and _seed >= 0


## 只在第一次确有需要时定位。生境锚点已经过出生格洪泛，另与实际碰撞图交叉核对。
## 起点采用固定的地图出生格，避免读档、移动或迁址使目标漂移。
func _points(bank: int) -> Array:
	if _sites.has(bank):
		return _sites[bank].duplicate()
	var cfg := ConfigLoader.load_level_config(bank - 1, _seed)
	var habitat := Habitats.profile(cfg)
	if habitat.get("profile") != "meadow" or habitat.get("biome") != "river":
		return []
	var grid := TestMap.new()
	grid.setup(cfg.map_width, cfg.map_height, cfg.blocked_cells)
	var reachable := grid.reachable_from(Vector2i(cfg.robot_pos))
	var pool := []
	for id in START:
		for cell in habitat.anchors[id]:
			var p := Vector2(cell) + Vector2.ONE * 0.5
			if reachable.has(cell) and p.distance_to(cfg.robot_pos) >= 3.0 and grid.can_stand(p, cfg.get("robot_radius", 0.4)):
				pool.append(p)
	var pair := []
	var best := 16.0
	for i in pool.size():
		var a: Vector2 = pool[i]
		for j in range(i + 1, pool.size()):
			var distance := a.distance_squared_to(pool[j])
			if distance > best:
				best = distance
				pair = [a, pool[j]]
	_sites[bank] = pair
	return pair.duplicate()


static func _shortfall(stock: Dictionary, counts: Dictionary) -> Dictionary:
	var deficit := {}
	for id in START:
		var n := int(START[id]) - int(stock.get(id, 0)) - int(counts.get(id, 0))
		if n > 0:
			deficit[id] = n
	return deficit


## 领苗后只保护勘测岸尚未落实的最小繁育量。共用库存其余部分可照常使用。
## 数量由真实种群单向解锁；现有采收只允许超过保护线的草，不会重新锁定。
func _reserved(world: WorldState) -> Dictionary:
	if _stage != 2 or not _owns(world):
		return {}
	return _shortfall({}, world.ecology.sample_counts(str(_bank), world.tick))


func reserved_founders(world: WorldState, id: String) -> int:
	if _stage != 2 or world.level_id == _bank or not START.has(id):
		return 0
	return _reserved(world).get(id, 0)


static func _price(deficit: Dictionary) -> int:
	var total := 0
	for id in deficit:
		total += int(Habitats.TYPES[id].price) * int(deficit[id])
	return total


## 以常驻、无需求上限的直接卖价作保守门槛，不将限时商会价、合成猜测当作现钱。
static func _funds(world: WorldState) -> int:
	var industry := world.industry
	var total := industry.coins
	for i in IndustryRules.MATERIALS.size():
		var id: String = IndustryRules.MATERIALS[i]
		total += maxi(0, world.material_count(id) - industry.production.reserved(id)) * int(IndustryRules.SELL[i])
	total += maxi(0, world.material_count("plant_fiber") - industry.production.reserved("plant_fiber")) * industry.FIBER_SELL
	# 只折算已入库且未预留的藻材，不预支生长收益或到港溢价。
	var kelp: Dictionary = MerchantRules.KELP
	total += maxi(0, world.material_count(kelp.id) - industry.production.reserved(kelp.id)) * int(kelp.remote)
	for key in industry.products:
		var price := IndustryRules.product_price(key.get_slice("/", 0), int(key.get_slice("/", 1)))
		total += maxi(0, int(industry.products[key]) - industry.production.reserved(key)) * price
	return mini(total, WorldState.MAX_TICK)


static func _buffered(stations: Array, devices: Array, depots: Array) -> bool:
	for f in stations:
		if not f.output.is_empty() or not f.job.is_empty() or not f.get("stacks", f.get("input", {})).is_empty():
			return true
	for device in devices:
		if not device.cargo.is_empty():
			return true
	for depot in depots:
		if not depot.packet.is_empty():
			return true
	return false


static func _pending(world: WorldState, regions: Dictionary, running: Dictionary, freight: Array) -> bool:
	# 首区分拣跨区共用一份账。仅实存和在途货须先取回；空线、保留规则和未来产量都不是资产。
	# 辅助台也只核实跨区在仓的原件、加工批次和待领产物，不预支空台的生产能力。
	# 西水已拾取但未靠岸的实物仍在艇舱，靠岸后由水站的既有检查接手。
	if world.field_station.has_buffered() or world.skimmer.has_buffered() or world.auxiliary.has_buffered() or world.ports.pending_goods() \
			or not world.cargo.is_empty() or not world.industry.production.job.is_empty() \
			or _buffered([world.water.station], [], []) \
			or _buffered(world.facilities.values(), world.devices.values(), world.logistics.depots):
		return true
	for line in freight:
		if not line.trip.is_empty():
			return true
	for key in regions:
		var remote: WorldState = running.get(key)
		if remote != null:
			if _buffered(remote.facilities.values(), remote.devices.values(), remote.logistics.depots):
				return true
		else:
			var row: Dictionary = regions[key]
			if _buffered(row.facilities, row.get("residents", []), row.depots):
				return true
	return false


## 先做廉价排除，只有原生清单确实耗尽时才复用 H2 已验证的实际世界视图。
static func _depleted(world: WorldState, regions: Dictionary, running: Dictionary) -> bool:
	if not world.wastes.is_empty() or world.water.equipment != WorldState.Water.DEEP or world.water.finds.is_empty() \
			or world.water.taken.size() != world.water.finds.size() or regions.size() + 1 != ConfigLoader.load_level_list().size():
		return false
	for key in regions:
		if running.has(key):
			if not running[key].wastes.is_empty():
				return false
		elif not regions[key].waste.is_empty():
			return false
	return true


static func _suitable(row: Dictionary) -> bool:
	return row.get("visited", false) and row.profile == "meadow" and row.industrial_load == 0 \
			and row.quality >= Meadow.QUALITY_GOAL and row.remaining == 0


func _check(world: WorldState, regions: Dictionary, running: Dictionary, grid: TestMap,
		freight: Array, result: Dictionary) -> StringName:
	if _stage == 2:
		return &"claimed"
	if world.level_id not in BANKS or (_bank > 0 and _bank != world.level_id):
		return &"wrong_bank"
	result.assets = _funds(world)
	if result.assets >= _price(START):
		return &"sufficient_assets"
	if not _depleted(world, regions, running):
		return &"insufficient_cleanup"
	if _pending(world, regions, running, freight):
		return &"pending_goods"
	var report := world.planet.view(world, regions, running)
	if report.get("remaining") != 0:
		return &"insufficient_cleanup"
	var row: Dictionary = report.regions.get("region_%d" % world.level_id, {})
	var bank := world.ecology._active
	if not _suitable(row) or bank == null or not bank._matches(world) or bank._tick != world.tick \
			or bank._load != 0 or bank._quality < Meadow.QUALITY_GOAL:
		return &"unsuitable_habitat"
	var stock := world.ecology._stock
	result.grant = _shortfall(stock, row.populations)
	result.cost = _price(result.grant)
	result.minimum_cost = result.cost
	for meadow in report.regions.values():
		if _suitable(meadow):
			result.minimum_cost = mini(result.minimum_cost, _price(_shortfall(stock, meadow.populations)))
	if result.minimum_cost == 0:
		return &"self_sufficient"
	if result.assets >= result.minimum_cost:
		return &"sufficient_assets"
	if stock.is_read_only():
		return &"stock_full"
	for id in result.grant:
		if result.grant[id] > 2 * Habitats.TYPES[id].limit - stock.get(id, 0):
			return &"stock_full"
	result.points = _points(world.level_id)
	if result.points.size() != 2:
		return &"unsuitable_habitat"
	result.available = true
	result.target = result.points[_stage]
	var pos: Vector2 = world.robot.pos
	if not pos.is_finite() or pos.distance_to(result.target) > RADIUS or world.tick <= _first \
			or world.water.form(pos) != WorldState.Water.LAND or not grid.can_stand(pos, world.robot.radius) \
			or not grid.can_stand(result.target, world.robot.radius) or not grid.clear_segment(pos, result.target):
		return &"out_of_range"
	result.ready = true
	var quote := {"world_seed": _seed, "level_id": world.level_id, "stage": _stage, "tick": world.tick, "target": result.target}
	var identity := [get_instance_id(), world.get_instance_id(), quote, _first, result.grant, result.assets, result.minimum_cost]
	quote["quote_id"] = JSON.stringify(identity).sha256_text()
	result.quote = quote
	return &"ok"


func view(world: WorldState, regions: Dictionary, running: Dictionary, grid: TestMap, freight: Array = []) -> Dictionary:
	if not _owns(world):
		return {}
	var out := {"world_seed": _seed, "level_id": world.level_id, "bank": _bank, "stage": _stage, "range": RADIUS,
			"available": false, "ready": false, "quote": {}, "target": Vector2.ZERO, "points": [],
			"assets": 0, "cost": _price(START), "minimum_cost": _price(START), "grant": _grant.duplicate(),
			"reserved": _reserved(world)}
	out.reason = _check(world, regions, running, grid, freight, out)
	return out


static func _fail(code: StringName) -> Dictionary:
	return {"ok": false, "code": code, "events": [], "data": {}}


func visit(world: WorldState, regions: Dictionary, running: Dictionary, grid: TestMap,
		payload: Dictionary, freight: Array = []) -> Dictionary:
	if not _owns(world) or payload.size() != 6 or not payload.get("world_seed") is int or not payload.get("tick") is int \
			or not payload.get("level_id") is int or not payload.get("stage") is int or not payload.get("target") is Vector2 \
			or not payload.target.is_finite() or not payload.get("quote_id") is String:
		return _fail(&"invalid_payload")
	if payload.world_seed != _seed or payload.level_id != world.level_id or payload.stage != _stage or payload.tick != world.tick:
		return _fail(&"quote_changed")
	var current := view(world, regions, running, grid, freight)
	if not current.ready:
		return _fail(current.reason)
	if current.quote != payload:
		return _fail(&"quote_changed")
	var event := &"survey_started"
	if _stage == 0:
		_first = world.tick
		_bank = world.level_id
	else:
		var inventory := world.ecology._stock
		_grant = current.grant.duplicate()
		for id in _grant:
			inventory[id] = inventory.get(id, 0) + _grant[id]
		_claimed = world.tick
		event = &"survey_completed"
	_stage += 1
	var data := {"level_id": _bank, "stage": _stage, "grant": _grant.duplicate()}
	return {"ok": true, "code": &"ok", "data": data, "events": [
			{"type": event, "tick": world.tick, "payload": data.duplicate(true)}]}


func snapshot() -> Dictionary:
	return {"version": VERSION, "world_seed": _seed, "level_id": _bank, "stage": _stage, "first_tick": _first,
			"claimed_tick": _claimed, "grant": _grant.duplicate()}


static func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and value >= low and value <= high and int(value) == value


## 复核不可逆事实和发放去向。新的购入、收入、污染可以暂停勘测，不能抹掉已完成的工作。
func restore(world: WorldState, raw: Variant, version: int, regions: Dictionary) -> bool:
	if not _owns(world) or _restored or _stage != 0 or version < 3 or version > WorldState.SCHEMA_VERSION:
		return false
	if raw == null and version < 23:
		_restored = true
		return true
	if not raw is Dictionary or raw.size() != 7 or raw.get("version") != VERSION or raw.get("world_seed") != _seed \
			or not _integer(raw.get("stage"), 0, 2) or not _integer(raw.get("level_id"), 0, 2) \
			or not _integer(raw.get("first_tick"), -1, world.tick) or not _integer(raw.get("claimed_tick"), -1, world.tick) \
			or not raw.get("grant") is Dictionary or raw.grant.size() > START.size():
		return false
	var stage := int(raw.stage)
	var bank := int(raw.level_id)
	if stage == 0:
		if bank != 0 or raw.first_tick != -1 or raw.claimed_tick != -1 or not raw.grant.is_empty():
			return false
	elif version < 23 or bank not in BANKS or raw.first_tick < 0 or not _depleted(world, regions, {}) \
			or _points(bank).size() != 2 or world.planet.view(world, regions, {}).get("remaining") != 0:
		return false
	var granted := {}
	if stage == 1 and (raw.claimed_tick != -1 or not raw.grant.is_empty()):
		return false
	if stage == 2:
		if raw.claimed_tick <= raw.first_tick or raw.grant.is_empty():
			return false
		var counts := world.ecology.sample_counts(str(bank), world.tick)
		if not _shortfall(world.ecology._stock, counts).is_empty():
			return false
		for id in raw.grant:
			if not id is String or not START.has(id) or not _integer(raw.grant[id], 1, START[id]):
				return false
			granted[id] = int(raw.grant[id])
	_stage = stage
	_bank = bank
	_first = int(raw.first_tick)
	_claimed = int(raw.claimed_tick)
	_grant = granted
	_restored = true
	return true
