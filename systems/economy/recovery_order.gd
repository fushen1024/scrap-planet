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
var _size := Vector2i.ZERO
var _generator := 0
var _bank := 0
var _stage := 0
var _first := -1
var _claimed := -1
var _grant := {}
var _first_gear := WorldState.Water.DEEP
var _claimed_gear := WorldState.Water.DEEP
var _sites := {}
var _restored := false


func setup(world_seed: int, generator := 0, world_size := Vector2i.ZERO) -> bool:
	if _seed >= 0 or world_seed < 0 or world_seed > ConfigLoader.MAX_WORLD_SEED:
		return false
	var generation := ConfigLoader.generator_version(world_seed) if generator == 0 else generator
	if ConfigLoader.is_global(generation):
		if world_size not in [ConfigLoader.DEFAULT_WORLD_SIZE, ConfigLoader.COMPACT_WORLD_SIZE]:
			return false
	elif generation != ConfigLoader.generator_version(world_seed) or world_size != Vector2i.ZERO:
		return false
	_seed = world_seed
	_generator = generation
	_size = world_size
	return true


func _owns(world: WorldState) -> bool:
	return world != null and world.recovery == self and world.world_seed == _seed and _seed >= 0 \
			and world.generator_version == _generator and world.world_size == _size


## 只在第一次确有需要时定位。生境锚点已经过出生格洪泛，另与实际碰撞图交叉核对。
## 起点采用固定的地图出生格，避免读档、移动或迁址使目标漂移。
func _points(bank: int) -> Array:
	if _sites.has(bank):
		return _sites[bank].duplicate()
	var cfg := ConfigLoader.load_level_config(bank - 1, _seed, _generator, _size)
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


## 全球图无浮航时，不能要求先登上隔海的陆地才允许复育；旧图和已有浮航者仍须全清陆地。
static func _on_foot(world: WorldState, gear: int) -> bool:
	return ConfigLoader.is_global(world.generator_version) and gear == 0


## 水货按每件所在的西水原图深度判定。异区也不能用当前地形代替，未取得的实物仍记在账上。
static func _locked_water(world: WorldState, regions: Dictionary, running: Dictionary, gear: int) -> int:
	var water := world.water
	if water.finds.is_empty() or gear < 0 or gear > water.equipment:
		return -1
	if not _on_foot(world, gear):
		if not world.wastes.is_empty() or regions.size() + 1 != ConfigLoader.load_level_list().size():
			return -1
		for key in regions:
			if running.has(key):
				if not running[key].wastes.is_empty():
					return -1
			elif not regions[key].waste.is_empty():
				return -1
	for id in water.finds:
		var depth := water.find_layer(id)
		if depth not in [WorldState.Water.SURFACE, WorldState.Water.DEEP] \
				or (depth <= gear and not is_same(water.taken.get(id), true)):
			return -1
	return water.finds.size() - water.taken.size()


## v4 的部分野外原生件需浮航。无浮航的复育兜底只检查已访经营中心；不改全球分母。
static func _survey_cleanup(row: Dictionary, center_only: bool) -> bool:
	var remaining = row.get("remaining")
	if not center_only:
		return remaining == 0
	var field = row.get("field_remaining")
	var total = row.get("field_total")
	return remaining is int and field is int and total is int and field >= 0 and field <= total and remaining == field


## 每次现场报价、提交都查已访中心。经过外围不等于已到访。
## 读档时只复核历史上必经的出生中心与勘测岸；新到访的区域不能作废前一次勘测。
static func _land_cleared(world: WorldState, report: Dictionary, gear: int, locked: int,
		bank: int, restoring := false) -> bool:
	if not _on_foot(world, gear):
		return report.get("remaining") == locked
	var center_only := world.generator_version == ConfigLoader.CONTINUITY_GENERATOR_VERSION
	var start: int = BANKS[0]
	if not is_same(world.visited.get(start), true) or not is_same(world.visited.get(bank), true) \
			or not report.get("regions") is Dictionary:
		return false
	for id in world.visited:
		if restoring and id != start and id != bank:
			continue
		var row: Dictionary = report.regions.get("region_%d" % id, {})
		if not is_same(row.get("visited"), true) or not _survey_cleanup(row, center_only):
			return false
	return true


## 资产已按常驻卖价计入。优先保留能直接装配的实料，余额只能用于回购缺件。
static func _can_equip(world: WorldState, assets: int) -> bool:
	var bill := WorldState.Water.FLOAT if world.water.equipment == 0 else WorldState.Water.DIVE
	var needed := 0
	for id in bill:
		var index := IndustryRules.MATERIALS.find(id)
		var stock := world.material_count(id) - world.industry.production.reserved(id)
		var used := clampi(stock, 0, bill[id])
		needed += used * int(IndustryRules.SELL[index]) + (int(bill[id]) - used) * int(IndustryRules.BUY[index])
	return assets >= needed


static func _suitable(row: Dictionary, center_only := false) -> bool:
	return row.get("visited", false) and row.profile == "meadow" and row.industrial_load == 0 \
			and row.quality >= Meadow.QUALITY_GOAL and _survey_cleanup(row, center_only)


func _check(world: WorldState, regions: Dictionary, running: Dictionary, grid: TestMap,
		freight: Array, result: Dictionary) -> StringName:
	if _stage == 2:
		return &"claimed"
	if world.level_id not in BANKS or (_bank > 0 and _bank != world.level_id):
		return &"wrong_bank"
	result.assets = _funds(world)
	if result.assets >= _price(START):
		return &"sufficient_assets"
	if not world.wastes.is_empty():
		return &"insufficient_cleanup"
	var locked := _locked_water(world, regions, running, world.water.equipment)
	if locked < 0:
		return &"insufficient_cleanup"
	if _pending(world, regions, running, freight):
		return &"pending_goods"
	var report := world.planet.view(world, regions, running)
	if not _land_cleared(world, report, world.water.equipment, locked, world.level_id):
		return &"insufficient_cleanup"
	if locked > 0:
		result.module = "float" if world.water.equipment == 0 else "dive"
		if _can_equip(world, result.assets):
			return &"module_affordable"
	var row: Dictionary = report.regions.get("region_%d" % world.level_id, {})
	var bank := world.ecology._active
	var center_only := world.generator_version == ConfigLoader.CONTINUITY_GENERATOR_VERSION and world.water.equipment == 0
	if not _suitable(row, center_only) or bank == null or not bank._matches(world) or bank._tick != world.tick \
			or bank._load != 0 or bank._quality < Meadow.QUALITY_GOAL:
		return &"unsuitable_habitat"
	var stock := world.ecology._stock
	result.grant = _shortfall(stock, row.populations)
	result.cost = _price(result.grant)
	result.minimum_cost = result.cost
	for meadow in report.regions.values():
		if _suitable(meadow, center_only):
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
	var identity := [get_instance_id(), world.get_instance_id(), quote, world.water.equipment, _first, result.grant, result.assets, result.minimum_cost]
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
		_first_gear = world.water.equipment
		_bank = world.level_id
	else:
		var inventory := world.ecology._stock
		_grant = current.grant.duplicate()
		for id in _grant:
			inventory[id] = inventory.get(id, 0) + _grant[id]
		_claimed = world.tick
		_claimed_gear = world.water.equipment
		event = &"survey_completed"
	_stage += 1
	var data := {"level_id": _bank, "stage": _stage, "grant": _grant.duplicate()}
	return {"ok": true, "code": &"ok", "data": data, "events": [
			{"type": event, "tick": world.tick, "payload": data.duplicate(true)}]}


func snapshot() -> Dictionary:
	var data := {"version": VERSION, "world_seed": _seed, "level_id": _bank, "stage": _stage, "first_tick": _first,
			"claimed_tick": _claimed, "grant": _grant.duplicate()}
	if _first_gear < WorldState.Water.DEEP:
		data.first_gear = _first_gear
		if _stage == 2:
			data.claimed_gear = _claimed_gear
	return data


static func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and value >= low and value <= high and int(value) == value


## 复核不可逆事实和发放去向。新的购入、收入、污染可以暂停勘测，不能抹掉已完成的工作。
func restore(world: WorldState, raw: Variant, version: int, regions: Dictionary) -> bool:
	if not _owns(world) or _restored or _stage != 0 or version < 3 or version > WorldState.SCHEMA_VERSION:
		return false
	if raw == null and version < 23:
		_restored = true
		return true
	if not raw is Dictionary or raw.get("version") != VERSION or raw.get("world_seed") != _seed \
			or not _integer(raw.get("stage"), 0, 2) or not _integer(raw.get("level_id"), 0, 2) \
			or not _integer(raw.get("first_tick"), -1, world.tick) or not _integer(raw.get("claimed_tick"), -1, world.tick) \
			or not raw.get("grant") is Dictionary or raw.grant.size() > START.size():
		return false
	var stage := int(raw.stage)
	var bank := int(raw.level_id)
	# v36 及更早的调查只能在全清后签发。无扩展仍沿用严格全清，禁止降版夹带。
	# 后续装备只增不减；校验签发时已能取得的实物，不要求升级后新开放的水货也已捡完。
	var first_gear := WorldState.Water.DEEP
	var claimed_gear := WorldState.Water.DEEP
	if raw.has("first_gear"):
		if version < 37 or stage == 0 or not _integer(raw.first_gear, 0, WorldState.Water.SURFACE):
			return false
		first_gear = int(raw.first_gear)
		if stage == 2:
			if not _integer(raw.get("claimed_gear"), first_gear, WorldState.Water.DEEP):
				return false
			claimed_gear = int(raw.claimed_gear)
	if raw.size() != 7 + (stage if raw.has("first_gear") else 0):
		return false
	if stage == 0:
		if bank != 0 or raw.first_tick != -1 or raw.claimed_tick != -1 or not raw.grant.is_empty():
			return false
	else:
		if version < 23 or bank not in BANKS or raw.first_tick < 0 or _points(bank).size() != 2:
			return false
		var gear := claimed_gear if stage == 2 else first_gear
		var locked := _locked_water(world, regions, {}, gear)
		if locked < 0 or not _land_cleared(world, world.planet.view(world, regions, {}), gear, locked, bank, true):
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
	_first_gear = first_gear
	_claimed_gear = claimed_gear
	_restored = true
	return true
