extends RefCounted

const RemoteLand := preload("res://systems/world/remote_land.gd")
const Migration := preload("res://systems/progress/world_migration.gd")
const Policy := preload("res://systems/progress/offline_policy.gd")
const Habitats := preload("res://data/biome_habitat_rules.gd")
const Freight := preload("res://systems/world/freight.gd")
const Construction := preload("res://core/base_construction.gd")
const Recycling := preload("res://core/recycling.gd")
const Rules := preload("res://data/collection_rules.gd")
const KELP := "kelp_biomass"
const FIELD_SWEEP_SCRIPT := "res://systems/world/field_sweeper_controller.gd"
const MAX_FIELD_SWEEPS := 64
## 最多缓存每个区域最后一次通过校验的只读副本。调用方永远拿不到缓存引用。
static var _verified_regions := {}


static func _number(v: Variant) -> bool:
	return (v is int or v is float) and is_finite(float(v))


static func _integer(v: Variant, low: int = 0, high: int = 2147483647) -> bool:
	return _number(v) and v >= low and v <= high and v == int(v)


static func new_field_envelope(protocol := Migration.FIELD_SWEEPER_PROTOCOL) -> Dictionary:
	return {"version": protocol, "jobs": [], "assignments": []}


## 只接受已定义的内协议；旧数组和未知实验不当成可回退的坏档。
static func field_envelope_version(raw: Variant) -> int:
	if not raw is Dictionary or raw.size() != 3 \
			or not _integer(raw.get("version"), Migration.FIELD_SWEEPER_PRIOR_PROTOCOL, Migration.FIELD_SWEEPER_PROTOCOL) \
			or not raw.get("jobs") is Array or raw.jobs.size() > MAX_FIELD_SWEEPS \
			or not raw.get("assignments") is Array or raw.assignments.size() > MAX_FIELD_SWEEPS:
		return 0
	return int(raw.version)


static func valid_field_envelope(raw: Variant) -> bool:
	return field_envelope_version(raw) != 0


static func _unknown_skimmer(container: Variant) -> bool:
	var ship = container.get("skimmer") if container is Dictionary else null
	if not ship is Dictionary:
		return false
	if ship.has("version") and not _integer(ship.version, 1, 1):
		return true
	# v31 的改造没有独立版本。若未来协议在同一容器自报更高整数版本，不以坏档回退覆盖。
	var upgrade = ship.get("deep")
	var version = upgrade.get("version") if upgrade is Dictionary else null
	return _number(version) and version >= 2 and floorf(version) == version


## AS：trade_point 是专用键。逐层检查包括扩展字段在内的所有容器，不信任错位容器的名称。
## 有界遍历：过深、循环或总项数超限时无法证明无未来版本，必须阻止回退和覆盖。
enum CounterCheck { VALID, INVALID, PROTECT }
enum CounterPath { OTHER, ROOT, PORTS, BINS, BIN, POWER, SITES, SITE, REGIONS, REGION, DEPOTS, DEPOT }
const COUNTER_MAX_DEPTH := 32
const COUNTER_MAX_ENTRIES := 524288
const MAX_DEPOTS := preload("res://data/automation_rules.gd").MAX_DEPOTS


static func _counter_child(path: int, key: Variant) -> int:
	if not key is String:
		return CounterPath.OTHER
	if path == CounterPath.ROOT and key == "regions":
		return CounterPath.REGIONS
	if path == CounterPath.REGIONS and key.length() <= 2 and key.is_valid_int():
		var id := int(key)
		if id >= 1 and id <= Migration.CENTER_COUNT and key == str(id):
			return CounterPath.REGION
	if path == CounterPath.ROOT and key == "power":
		return CounterPath.POWER
	if path == CounterPath.POWER and key == "sites":
		return CounterPath.SITES
	if path == CounterPath.SITES:
		return CounterPath.SITE
	if path == CounterPath.ROOT and key == "ports":
		return CounterPath.PORTS
	if path == CounterPath.PORTS and key == "bins":
		return CounterPath.BINS
	if path == CounterPath.BINS and key.length() == 1 and key.is_valid_int() and int(key) < MAX_DEPOTS:
		return CounterPath.BIN
	return CounterPath.OTHER


static func _counter_walk(node: Variant, path: int, depth: int, budget: Array, allow_drain: bool, allow_transit: bool, allow_field: bool) -> int:
	if depth > COUNTER_MAX_DEPTH or node.size() > budget[0]:
		return CounterCheck.PROTECT
	budget[0] -= node.size()
	var result: int = CounterCheck.VALID
	var mapping := node is Dictionary
	# 恢复失败不能被当作旧档。野外机账只允许在新版本根出现。
	if mapping and node.has("field_sweeps") and (not allow_field or path != CounterPath.ROOT \
			or not valid_field_envelope(node.field_sweeps)):
		return CounterCheck.PROTECT
	# 在途机器只有一个外层账；旧版或嵌套记录不得静默丢掉派工。
	if mapping and node.has("sweeper_transit") and (not allow_transit or path != CounterPath.ROOT \
			or not node.sweeper_transit is Array or node.sweeper_transit.is_empty()):
		result = CounterCheck.INVALID
	# 新标志只能位于 43 的当前区或规范远区仓行。拒绝旧档字段、错位及假值，不能默默恢复发运。
	if mapping and node.has("draining") and (not allow_drain or path != CounterPath.DEPOT \
			or not is_same(node.draining, true) or not is_same(node.get("connected"), true)):
		result = CounterCheck.INVALID
	# 复用全档有界遍历。错位字段不能被静默清掉；未知坐标协议也不能回退覆盖。
	if mapping and node.has("solar_anchor"):
		var a = node.solar_anchor
		if a is Dictionary and a.has("version") and not _integer(a.version, 1, 1):
			return CounterCheck.PROTECT
		if path != CounterPath.SITE or not a is Dictionary or not a.has("version"):
			result = CounterCheck.INVALID
	if mapping and node.has("trade_point"):
		var point = node.trade_point
		if point is Dictionary and point.has("version") and not _integer(point.version, 1, 1):
			return CounterCheck.PROTECT
		# 已知错位或缺版本是坏档，但还得检查其他分支是否夹带未来协议。
		if path != CounterPath.BIN or not point is Dictionary or not point.has("version"):
			result = CounterCheck.INVALID
	for key in node:
		var child = node[key] if mapping else key
		if not child is Dictionary and not child is Array:
			continue
		var step: int = CounterPath.OTHER
		if mapping and child is Dictionary and path != CounterPath.OTHER:
			step = _counter_child(path, key)
		elif mapping and child is Array and key == "depots" and path in [CounterPath.ROOT, CounterPath.REGION]:
			step = CounterPath.DEPOTS
		elif path == CounterPath.DEPOTS and child is Dictionary:
			step = CounterPath.DEPOT
		var status := _counter_walk(child, step, depth + 1, budget, allow_drain, allow_transit, allow_field)
		if status == CounterCheck.PROTECT:
			return status
		if status == CounterCheck.INVALID:
			result = status
	return result


static func _counter_status(data: Dictionary) -> int:
	# 实箱的仓号、已付线路、套件和时钟由 SortingNetwork.restore 最终核验。
	var storage_schema = data.get("schema_version")
	var root := CounterPath.ROOT if _integer(storage_schema, 38, Migration.FIELD_SWEEPER_SCHEMA) else CounterPath.OTHER
	var field := _integer(storage_schema, Migration.FIELD_SWEEPER_SCHEMA, Migration.FIELD_SWEEPER_SCHEMA)
	if field and not data.has("field_sweeps"):
		return CounterCheck.PROTECT
	return _counter_walk(data, root, 0, [COUNTER_MAX_ENTRIES],
		_integer(storage_schema, Migration.DRAIN_SCHEMA, Migration.FIELD_SWEEPER_SCHEMA),
		_integer(storage_schema, Migration.SWEEPER_SCHEMA, Migration.FIELD_SWEEPER_SCHEMA), field)


static func unknown_version(data: Dictionary) -> bool:
	return _counter_status(data) == CounterCheck.PROTECT or _unknown_ledger_version(data)


static func _unknown_ledger_version(data: Dictionary) -> bool:
	var version = data.get("schema_version")
	if data.has("schema_version") and not _integer(version, 3, Migration.FIELD_SWEEPER_SCHEMA):
		return true
	# 未知生成器不能作为损坏档回退，否则下一次自动保存会覆盖较新的世界。
	var latest := 2 if _integer(version, 11) else 1
	var raw = data.get("generator_version")
	if Migration.is_open_schema(version) and _integer(raw, 1, ConfigLoader.CONTINUITY_GENERATOR_VERSION) \
			and ConfigLoader.is_global(int(raw)):
		# v3 档中的 v4 远区或星球仍属未来账；只放开当前根世界自己的生成版本。
		latest = int(raw)
		# 正常的尺寸对却不在本版目录中，不能当作坏档用较早备份覆盖。
		var size := Migration.dimensions(data)
		if size != Vector2i.ZERO and size not in [ConfigLoader.DEFAULT_WORLD_SIZE, ConfigLoader.COMPACT_WORLD_SIZE]:
			return true
	if data.has("generator_version") and not _integer(data.generator_version, 1, latest):
		return true
	var regions = data.get("regions")
	if regions is Dictionary:
		for row in regions.values():
			if row is Dictionary and row.has("generator_version") and not _integer(row.generator_version, 1, latest):
				return true
			# 即使新式数据被放入分区，也不可用旧备份覆盖未知版本的收据。
			for field in ["auxiliaries", "field_stations"]:
				var local = row.get(field) if row is Dictionary else null
				if local is Dictionary and local.has("version") and not _integer(local.version, 1, 1):
					return true
			if row is Dictionary and (_unknown_skimmer(row) or _unknown_skimmer(row.get("water"))):
				return true
	var trade = data.get("trade")
	if trade is Dictionary and trade.has("version") and not _integer(trade.version, 1, 1):
		return true
	for field in ["remediation", "planet", "journal", "recovery", "harvester_license", "harvesters", "refineries", "ports", "auxiliaries", "field_stations", "kelp_farm"]:
		var ledger = data.get(field)
		if ledger is Dictionary and ledger.has("version") and not _integer(ledger.version, 1, 1):
			return true
	var planet = data.get("planet")
	if planet is Dictionary and planet.has("generator_version") and not _integer(planet.generator_version, 1, latest):
		return true
	var eco = data.get("ecology")
	if eco is Dictionary:
		if eco.has("version") and not _integer(eco.version, 1, 2):
			return true
		if eco.get("plots") is Dictionary:
			for plot in eco.plots.values():
				if plot is Dictionary and plot.has("version") and not _integer(plot.version, 1, 1):
					return true
	var water = data.get("water")
	return _unknown_skimmer(data) or _unknown_skimmer(water) \
		or (water is Dictionary and water.has("version") and not _integer(water.version, 1, 1))


## v3–10 的 seed 是区域重试后的有效种子，迁移时不能拿它反推世界种子。
static func _world_seed(data: Dictionary, version: int) -> int:
	var value = data.get("world_seed", ConfigLoader.DEFAULT_WORLD_SEED if version < 11 else null)
	if not _integer(value, 0, ConfigLoader.MAX_WORLD_SEED):
		return -1
	if version < 11 and value != ConfigLoader.DEFAULT_WORLD_SEED:
		return -1
	return int(value)


static func _position(row: Dictionary) -> Vector2:
	if not _number(row.get("x")) or not _number(row.get("y")):
		return Vector2.INF
	return Vector2(row.x, row.y)


static func _id(row: Variant) -> bool:
	return row is Dictionary and row.get("id") is String and not row.id.is_empty()


static func _inventory(rows: Variant, stock: Dictionary, units: Dictionary, material := false) -> int:
	if not rows is Array:
		return -1
	var used := 0
	for row in rows:
		if not row is Dictionary:
			return -1
		var id = row.get("id" if material else "item_id")
		if not id is String or not units.has(id) or stock.has(id):
			return -1
		# 藻料售罄即删键。不接收伪造的价格、来源或售出回执，旧材料仍可保留零件数。
		if material and id == KELP and row.size() != 2:
			return -1
		if not _integer(row.get("quantity"), 0 if material and id != KELP else 1):
			return -1
		stock[id] = int(row.quantity)
		used += int(row.quantity) * (1 if material else int(units[id]))
	return used


static func _terrain(config: Dictionary) -> TestMap:
	var map := TestMap.new()
	map.setup(config.map_width, config.map_height, config.blocked_cells)
	return map


## 即使旧版尚未启用该系统、恢复时跳过任务，也不能夹带新版分数工作量。
static func _has_credit(row: Variant) -> bool:
	return row is Dictionary and row.get("job") is Dictionary and row.job.has("work_credit")


static func _has_prior_batch(row: Variant) -> bool:
	return row is Dictionary and row.get("job") is Dictionary and row.job.has("pre_upgrade")


## 只有顶层 production.plans 可承载付费原图，不能在旧档占位或分区藏另一份。
## 避开货运、分拣等其他系统的同名 source。
static func _misplaced_source(row: Dictionary, allow_plans := false) -> bool:
	if row.has("source"):
		return true
	for field in ["industry", "water", "ecology"]:
		var child = row.get(field)
		if child is Dictionary and (child.has("source") or child.has("production")):
			return true
	var books = row.get("production")
	if allow_plans or not books is Dictionary:
		return false
	if books.has("source"):
		return true
	for field in ["selected", "last", "job"]:
		if books.get(field) is Dictionary and books[field].has("source"):
			return true
	if books.get("plans") is Dictionary:
		for sheet in books.plans.values():
			if sheet is Dictionary and sheet.has("source"):
				return true
			if sheet is Dictionary and sheet.get("versions") is Array:
				for rev in sheet.versions:
					if rev is Dictionary and rev.has("source"):
						return true
	return false


## 等级和自动制造批次只存在于全局账，不允许用分区行覆盖。
static func _local_bench(row: Dictionary) -> bool:
	return _misplaced_source(row) or row.has("bench_level") or (row.get("industry") is Dictionary and row.industry.has("bench_level")) \
		or _has_prior_batch(row.get("production"))


## 切区和唤醒时读取的是已迁移的区域；直接读档时必须沿用顶层版本，不能从区域行猜测。
static func apply_region(world: WorldState, data: Dictionary, legacy: bool, old_input := false,
		config: Dictionary = {}, storage_schema := WorldState.SCHEMA_VERSION, unvisited := false,
		problem: Variant = null) -> bool:
	if not _integer(storage_schema, 3, Migration.FIELD_SWEEPER_SCHEMA):
		return false
	var version := mini(storage_schema, WorldState.SCHEMA_VERSION)
	if data.get("map_id") != world.map_id or data.get("seed") != world.seed_value:
		return false
	if data.get("level_id") != world.level_id or data.get("initial_waste_count") != world.initial_waste_count:
		return false
	if data.get("world_seed", ConfigLoader.DEFAULT_WORLD_SEED) != world.world_seed:
		return false
	if not legacy and data.get("generator_version") != world.generator_version:
		return false
	for field in ["waste", "facilities", "pickups"]:
		if not data.get(field) is Array:
			return false
	# v3 经过归属荒野会留下一行原生经济区。不得借此清场、迁场、铺仓或驻机。
	if unvisited and (data.has("residents") or not data.pickups.is_empty() or data.get("depots") != []):
		return false
	var remaining := {}
	for w in data.waste:
		if not _id(w) or remaining.has(w.id) or not world.has_waste(w.id):
			return false
		var original := world.get_waste(w.id)
		if w.get("item_id") != original.item_id or _position(w) != original.pos:
			return false
		if not _integer(w.get("remaining"), 1, original.remaining):
			return false
		remaining[w.id] = int(w.remaining)
	for id in world.wastes.keys():
		var count := int(world.wastes[id].remaining) - int(remaining.get(id, 0))
		if unvisited and count != 0:
			return false
		for i in range(count):
			world.take_one_waste(id)
	# 先恢复处理场，后续仓路、倒计时上限和驻留机返航终点都依赖其坐标。
	var terrain: TestMap
	var moved_to := Vector2.INF
	var seen := {}
	for row in data.facilities:
		if not _id(row) or seen.has(row.id) or not world.facilities.has(row.id):
			return false
		seen[row.id] = true
		var f := world.get_facility(row.id)
		var site := _position(row)
		if not site.is_finite() or row.x != site.x or row.y != site.y or row.get("input_limit") != f.input_limit:
			return false
		var used := _inventory(row.get("stacks"), f.input, world.item_units)
		if f.input.keys().any(func(key): return WorldState.Water.GOODS.has(key)):
			return false
		if used < 0 or used > f.input_limit:
			return false
		# v3 的输入明细已在交料时产出过材料，仅释放格子。
		if legacy or old_input:
			if _has_credit(row):
				return false
			f.input.clear()
		elif not Recycling.restore(world, f, row, version >= 15):
			return false
		if unvisited and (used != 0 or not f.output.is_empty() or not f.job.is_empty() or row.get("waiting_space") != false):
			return false
		if site != f.pos:
			if unvisited or version < 12 or world.facilities.size() != 1 or data.facilities.size() != 1 or config.is_empty():
				return false
			terrain = _terrain(config)
			if not Construction.validate_site(world, terrain, site, false):
				# 原地图身份、唯一设施、输入、产出与批次均已核实。非规范坐标只算普通坏档。
				if problem is Dictionary and version <= Migration.LAST_LEGACY_SCHEMA \
						and row.get("waiting_space", false) is bool and site == site.floor() + Vector2.ONE * 0.5 \
						and Rect2(0, 0, terrain.width, terrain.height).has_point(site):
					problem.error = "旧档%d区普通场(%d,%d)原址无法恢复，已保护" % [world.level_id, floori(site.x), floori(site.y)]
				return false
			f.pos = site
			moved_to = site
		# 堵仓属于可推导状态。只接受经产出核验的标志，不能借改档冻结生产。
		if row.get("waiting_space", false) == true and not f.input.is_empty() and f.job.is_empty():
			f.blocked = Recycling.plan(world, f).is_empty()
	if seen.size() != world.facilities.size():
		return false
	if version >= 6:
		if not data.get("depots") is Array:
			return false
		if not data.depots.is_empty():
			if terrain == null:
				terrain = _terrain(config)
			if not world.logistics.restore(data.depots, world, terrain, storage_schema):
				return false
			# 原址老仓沿用旧间距；只有迁场时才额外校验新的附属建筑占位。
			if moved_to.is_finite():
				var global_world := ConfigLoader.is_global(world.generator_version)
				for depot in world.logistics.depots:
					if not Construction.depot_clear_of_base(depot.pos, moved_to, global_world):
						return false
	for p in data.pickups:
		if not _id(p) or world.pickups.has(p.id) or not world.buff_defs.has(p.get("kind")):
			return false
		var pos := _position(p)
		if not Rect2(0, 0, world.pollution.width, world.pollution.height).has_point(pos):
			return false
		if not _integer(p.get("remaining_ticks"), 1):
			return false
		world.add_pickup(p.id, p.kind, pos, int(p.remaining_ticks))
	if data.has("residents"):
		if data.has("schema_version") or version < 10 or config.is_empty():
			return false
		if terrain == null:
			terrain = _terrain(config)
		if not _devices(world, data.residents, terrain, version, true):
			return false
	if not legacy:
		if not data.get("pollution") is Dictionary or not world.pollution.restore_sparse(data.pollution):
			return false
		return not unvisited or world.pollution.copy_values() == world.pollution.copy_baseline()
	if not data.get("pollution") is Array or data.pollution.size() != world.pollution.width * world.pollution.height:
		return false
	for value in data.pollution:
		if not _number(value) or value < 0 or value > 1:
			return false
	return world.pollution.from_array(data.pollution)


## v42 迁移后的旧地图允许随身携带原合法基础容量。只能取自真实到访过的旧地，
## 不把历史通行权、当前最大编号或未抵达地区的配置当作容量凭证。
static func _carried_base(world: WorldState, value: Variant, visited: Dictionary) -> bool:
	if not _integer(value, 1):
		return false
	if not ConfigLoader.is_global(world.generator_version) and visited.has(world.level_id) and value == world.base_capacity:
		return true
	var levels := ConfigLoader.load_level_list()
	if ConfigLoader.is_global(world.generator_version):
		# 新世界只从一号中心出生，随身基础容量不随属地改变。
		return not levels.is_empty() and levels[0].id == 1 and visited.has(1) and ConfigLoader.road_capacity(levels[0]) == value
	for id in visited:
		if id <= levels.size() and levels[id - 1].id == id and ConfigLoader.road_capacity(levels[id - 1]) == value:
			return true
	return false


static func _player(world: WorldState, data: Dictionary, map: TestMap, legacy: bool,
		profile: Dictionary, version: int) -> bool:
	var robot = data.get("robot")
	if not _id(robot) or robot.id != world.robot.id or robot.get("radius") != world.robot.radius:
		return false
	var pos := _position(robot)
	if not pos.is_finite() or not world.water.can_stand(map, pos, world.robot.radius):
		return false
	if not profile.is_empty():
		if not _carried_base(world, data.get("base_capacity"), profile.visited):
			return false
		world.base_capacity = int(data.base_capacity)
		if data.water.diving and world.water.set_diving(map, pos, world.robot.radius, true) != &"":
			return false
	world.robot.pos = pos
	if not _integer(data.get("tick"), 0, WorldState.MAX_TICK) or data.get("hp_max") != world.hp_max \
			or not _integer(data.get("hp"), 0, world.hp_max):
		return false
	world.tick = int(data.tick)
	world.hp = int(data.hp)
	if not data.get("upgrades") is Dictionary or not data.get("active_buffs") is Dictionary:
		return false
	for key in data.upgrades:
		if key not in Rules.UPGRADE_KINDS or not _integer(data.upgrades[key], 0, Rules.UPGRADE_MAX_LEVEL):
			return false
		world.upgrades[key] = int(data.upgrades[key])
	for kind in data.active_buffs:
		if not world.buff_defs.has(kind) or not _integer(data.active_buffs[kind], 1):
			return false
		world.active_buffs[kind] = int(data.active_buffs[kind])
	world.cargo_capacity = world.base_capacity + Rules.CAPACITY_PER_LEVEL * int(world.upgrades.get("capacity", 0))
	if not _integer(data.get("cargo_capacity"), 1) or not _integer(data.get("temp_capacity")):
		return false
	if not legacy and (data.get("base_capacity") != world.base_capacity or data.cargo_capacity != world.cargo_capacity):
		return false
	world.temp_capacity = int(data.temp_capacity)
	var bonus := int(world.buff_defs.get("capacity", {}).get("bonus_capacity", 0))
	if world.temp_capacity > 0 and (bonus <= 0 or world.temp_capacity % bonus != 0 or not world.active_buffs.has("capacity")):
		return false
	var used := _inventory(data.get("cargo"), world.cargo, world.item_units)
	# v3 可能已叠加错误容量。超出校正值的真实在舱物品仅保留到本次卸空。
	if legacy and used > world.capacity_effective() and used <= int(data.cargo_capacity) + world.temp_capacity:
		if bonus <= 0:
			return false
		world.temp_capacity += ceili(float(used - world.capacity_effective()) / bonus) * bonus
		world.apply_buff("capacity")
	if used < 0 or used > world.capacity_effective():
		return false
	var allowed := ConfigLoader.load_material_names()
	if version < 26:
		allowed.erase(KELP)
	if _inventory(data.get("materials"), world.materials, allowed, true) < 0:
		return false
	return _devices(world, data.get("devices"), map, version, false)


static func _devices(world: WorldState, rows: Variant, map: TestMap, version: int, remote: bool) -> bool:
	if not rows is Array:
		return false
	var claimed := {}
	for d in rows:
		if not _id(d) or world.devices.has(d.id) or not d.id.begins_with("dev_") or d.id.length() <= 4:
			return false
		var at := _position(d)
		var grade := 0
		if version >= 6:
			if not _integer(d.get("grade"), 0, 4) or not d.get("zones") is Dictionary or not d.get("paused") is bool:
				return false
			grade = int(d.grade)
		if not at.is_finite() or not map.can_stand(at, 0.4) or d.get("capacity") != Rules.RECIPES[Rules.RECIPE_SWEEPER].capacity + grade:
			return false
		if d.get("mode") not in ["idle", "return", "collect"]:
			return false
		world.add_device(d.id, at, int(d.capacity))
		var device := world.get_device(d.id)
		var load_size := _inventory(d.get("cargo"), device.cargo, world.item_units)
		if device.cargo.keys().any(func(key): return WorldState.Water.GOODS.has(key)):
			return false
		if load_size < 0 or load_size > device.capacity or load_size != d.get("cargo_used"):
			return false
		device.cargo_used = load_size
		device.mode = d.mode
		device.grade = grade
		if version >= 10:
			if not d.get("stationed") is bool or (remote and not d.stationed):
				return false
			device.stationed = d.stationed
			if not _task(world, map, device, d.get("task", {}), claimed, version):
				return false
		elif d.get("stationed", false) != false:
			return false
		if version >= 6:
			device.paused = d.paused
			for region in d.zones:
				if not region is String or not region.is_valid_int() or str(int(region)) != region or int(region) < 1 or int(region) > ConfigLoader.load_level_list().size():
					return false
				var z = d.zones[region]
				if not z is Dictionary or not _position(z).is_finite() or not Rect2(0, 0, 64, 64).has_point(_position(z)):
					return false
				if int(region) == world.level_id and not map.can_stand(_position(z), 0.4):
					return false
				device.zones[region] = {"x": float(z.x), "y": float(z.y)}
	return true


## 还原行进中的格心路线，避免每次读档都绕回最近的格心或重选目标。
static func _task(world: WorldState, map: TestMap, device: Dictionary, task: Variant, claimed: Dictionary, version: int) -> bool:
	if not task is Dictionary:
		return false
	if task.is_empty():
		return true
	var target = task.get("target")
	var steps = task.get("steps")
	if not target is String or not steps is Array or steps.size() > map.width * map.height:
		return false
	if not _integer(task.get("work"), 0, 14):
		return false
	var goal: Vector2
	if target == "@field":
		# 此处只恢复连续路径。全局站点与远区解析完毕后再核对站口。
		if version < 35 or device.mode != "return" or task.work != 0 or device.cargo_used <= 0 or steps.is_empty():
			return false
	elif target == "@home":
		if device.mode != "return" or task.work != 0 or world.facilities.is_empty():
			return false
		goal = world.facilities.values()[0].pos
	else:
		if device.mode != "collect" or claimed.has(target) or not world.wastes.has(target):
			return false
		goal = world.wastes[target].pos
		claimed[target] = true
		device.target_id = target
		device.work = int(task.work)
	var previous := Vector2i(device.pos.floor())
	for index in steps:
		if not _integer(index, 0, map.width * map.height - 1):
			return false
		var cell := Vector2i(int(index) % map.width, floori(float(index) / map.width))
		var delta := (cell - previous).abs()
		if delta.x > 1 or delta.y > 1 or map.is_cell_blocked(cell):
			return false
		if delta.x and delta.y and (map.is_cell_blocked(Vector2i(previous.x, cell.y)) or map.is_cell_blocked(Vector2i(cell.x, previous.y))):
			return false
		device.path.append(cell)
		previous = cell
	if target != "@field" and not steps.is_empty() and previous != Vector2i(goal.floor()):
		return false
	device.path_target = target
	return true


## 缓存只验证区域本身。即使命中缓存，也要重新比对这份存档里的真实全局站址。
static func _field_routes(world: WorldState, level: int, rows: Array) -> bool:
	for row in rows:
		var task: Dictionary = row.get("task", {})
		if task.get("target") != "@field":
			continue
		var point := world.field_station.operating_port(level)
		if not point.is_finite():
			return false
		var port := Vector2i(point.floor())
		if task.steps.back() != port.x + port.y * world.pollution.width:
			return false
	return true


## v19 磁盘记录必须有独立的秒级水位，不能从展示用 saved_at 推断。
## 纯模拟快照不含磁盘元数据；SaveManager 读取磁盘时始终执行此校验。
static func valid_checkpoint(data: Dictionary) -> bool:
	if not _integer(data.get("schema_version"), 3, Migration.FIELD_SWEEPER_SCHEMA):
		return false
	if data.schema_version < 19:
		return not data.has("last_wall_time")
	if data.schema_version == Migration.FIELD_SWEEPER_SCHEMA \
			and not valid_field_envelope(data.get("field_sweeps")):
		return false
	return _integer(data.get("last_wall_time"), 1, Policy.MAX_WALL_TIME)


static func _survey_alias(data: Variant) -> bool:
	return data is Dictionary and (data.has("first_gear") or data.has("claimed_gear"))


static func decode(data: Dictionary) -> Dictionary:
	return _decode(data, false)


## 选档和写盘只读摘要。与正式会话复用解析器，不授予会话身份。
static func inspect_storage(data: Dictionary, problem: Variant = null) -> Dictionary:
	var checked := _decode(data, true, problem)
	if checked.is_empty():
		return {}
	return {"world": checked.world, "regions": checked.regions, "unlocked": checked.unlocked,
		"visited": checked.visited, "waypoints": checked.waypoints, "storage_schema": checked.storage_schema,
		"field_sweeps": checked.field_sweeps, "field_assignments": checked.field_assignments,
		"field_envelope_version": checked.field_envelope_version}


## 仅供选档后的正式候选。公开 decode 仍返回完整地图。
static func decode_session(data: Dictionary) -> Dictionary:
	return _decode(data, true)


## 会话恢复失败后才重查可迁场的旧版本。只复用恢复器的真实错误，不猜测损坏原因。
static func migration_error(data: Dictionary) -> String:
	if not _integer(data.get("schema_version"), 12, Migration.LAST_LEGACY_SCHEMA):
		return ""
	var problem := {}
	_decode(data, true, problem)
	return problem.get("error", "")


static func _field_consent(value: Variant) -> bool:
	if not value is String or value.length() != 64:
		return false
	for ch in value:
		if not ch in "0123456789abcdef":
			return false
	return true


static func _field_assignment_home(world: WorldState, regions: Dictionary, level: int,
		device: String, station: String, in_flight: bool) -> bool:
	if level == world.level_id:
		var resident := world.get_device(device)
		return world.facilities.has(station) and (in_flight or is_same(resident.get("stationed"), true))
	var remote: Dictionary = regions.get(str(level), {})
	if remote.is_empty():
		return false
	var found := false
	for site in remote.get("facilities", []):
		if site.get("id") == station:
			found = true
			break
	if not found:
		return false
	if in_flight:
		return true
	for resident in remote.get("residents", []):
		if resident.get("id") == device and is_same(resident.get("stationed"), true):
			return true
	return false


## 跨区原生旅行账先经严格路线及唯一性验证。这里只核对整区授权真实到站点。
static func _field_transit_station(world: WorldState, regions: Dictionary, home: int, station: String, trip: Dictionary) -> bool:
	if trip.get("target") != home or not is_same(trip.get("whole_region"), true):
		return false
	var pos := Vector2.INF
	if home == world.level_id:
		var facility: Dictionary = world.facilities.get(station, {})
		if not facility.is_empty():
			pos = facility.pos
	else:
		for facility in regions.get(str(home), {}).get("facilities", []):
			if facility.get("id") == station:
				pos = Vector2(facility.x, facility.y)
				break
	return pos.is_finite() and Vector2(trip.target_x, trip.target_y) == pos.floor() + Vector2.ONE * 0.5


## 只用已解码的实体和真实区域账，不能从 UI 标签/坐标推断拥有者。
## 每个在途任务必须绑定唯一持久派工；结束后凭真实同区驻机继续保留派工。
static func decode_field_assignments(raw: Array, jobs: Array, world: WorldState, regions: Dictionary,
		transit: Array = []) -> Variant:
	if raw.size() > MAX_FIELD_SWEEPS or raw.size() < jobs.size():
		return null
	var en_route := {}
	for job in jobs:
		en_route[job.device] = job
	var carriers := {}
	for trip in transit:
		carriers[trip.id] = trip
	var assignments := {}
	var consent := {}
	var canon := []
	for row in raw:
		if not row is Dictionary or row.size() != 5 or not row.get("device") is String \
				or row.device.is_empty() or row.device.length() > 64 \
				or not _integer(row.get("home"), 1, Migration.CENTER_COUNT) \
				or not row.get("station") is String or row.station.is_empty() or row.station.length() > 64 \
				or not row.get("paused") is bool or not _field_consent(row.get("consent")):
			return null
		var home := int(row.home)
		var device: String = row.device
		if assignments.has(device) or consent.has(row.consent) or not world.visited.has(home):
			return null
		if carriers.has(device):
			if en_route.has(device) or not _field_transit_station(world, regions, home, row.station, carriers[device]):
				return null
		elif not _field_assignment_home(world, regions, home, device, row.station, en_route.has(device)):
			return null
		var job: Dictionary = en_route.get(device, {})
		if not job.is_empty() and (job.home != home or job.station != row.station):
			return null
		assignments[device] = true
		consent[row.consent] = true
		canon.append({"device": device, "home": home, "station": row.station, "consent": row.consent, "paused": row.paused})
	for device in en_route:
		if not assignments.has(device):
			return null
	canon.sort_custom(func(a, b): return a.device < b.device)
	return canon


static func _decode(data: Dictionary, session: bool, problem: Variant = null) -> Dictionary:
	if _counter_status(data) != CounterCheck.VALID:
		return {}
	if _survey_alias(data) or _survey_alias(data.get("water")) or _survey_alias(data.get("ecology")):
		return {}
	if data.get("water") is Dictionary and data.water.has("recovery"):
		return {}
	if (data.has("last_wall_time") or data.has("saved_at")) and not valid_checkpoint(data):
		return {}
	if not _integer(data.get("schema_version")) or _unknown_ledger_version(data):
		return {}
	var legacy: bool = data.schema_version == 3
	var count := ConfigLoader.load_level_list().size()
	if not _integer(data.get("level_id"), 1, count):
		return {}
	var level := int(data.level_id)
	# v43 只新增物流仓标志；不把实际外层版本传给既有账本来改变含义。
	var storage_schema := int(data.schema_version)
	var version := mini(storage_schema, WorldState.SCHEMA_VERSION)
	var world_seed := _world_seed(data, version)
	if world_seed < 0:
		return {}
	var open_world := Migration.is_open_schema(storage_schema)
	# _unknown_ledger_version 已拦截错型、非整数及当前协议不能解释的生成器。
	var raw_generator := int(data.get("generator_version", 0))
	var globe := open_world and ConfigLoader.is_global(raw_generator)
	var generator := raw_generator if globe else ConfigLoader.generator_version(world_seed)
	var size := Migration.dimensions(data) if globe else Vector2i.ZERO
	if (globe and size == Vector2i.ZERO) or (not legacy and data.get("generator_version") != generator):
		return {}
	var world := WorldState.new()
	var cfg: Dictionary
	if session and level >= 4 and level <= 20:
		cfg = RemoteLand.prepare(world, level, world_seed, true, generator, size)
		if cfg.is_empty():
			return {}
	else:
		cfg = ConfigLoader.load_level_config(level - 1, world_seed, generator, size)
		if level == 1 and data.get("map_id") == "test_map_64":
			if globe or world_seed != ConfigLoader.DEFAULT_WORLD_SEED:
				return {}
			cfg = ConfigLoader.load_test_map()
		if cfg.is_empty():
			return {}
		world.setup(cfg)
	if world.generator_version != generator or world.world_size != size:
		return {}
	var profile := {}
	if open_world:
		if not data.get("robot") is Dictionary:
			return {}
		profile = Migration.profile(data, _position(data.robot), world.water.geo if globe else null)
		if profile.is_empty():
			return {}
		# 先还原本星球的真实足迹和野外账，再核对驻机、货车、生态与纪念册。
		world.visited = profile.visited
		world.field_taken = profile.field_taken
	var transit := globe and not world.visited.has(level)
	var old_input := version < 5
	# 全局等级必须先于在制图纸恢复。v3/4 不读工业账，也不能借此夹带升级。
	if data.has("bench_level"):
		return {}
	var industry = data.get("industry")
	if old_input:
		if industry is Dictionary and not _integer(industry.get("bench_level", 1), 1, 1):
			return {}
	elif not world.industry.restore(industry, version):
		return {}
	var v6 := version >= 6
	if _misplaced_source(data, v6):
		return {}
	if not apply_region(world, data, legacy, old_input, cfg, storage_schema, transit, problem):
		return {}
	var map := TestMap.new()
	map.setup(cfg.map_width, cfg.map_height, cfg.blocked_cells)
	# v30 清扫艇归属于整个西水域，不能在水站或区域行再存一份。未装艇时只有省略字段合法。
	var skimmer = data.get("skimmer")
	if data.has("skimmer") and (version < 30 or not skimmer is Dictionary or skimmer.is_empty()):
		return {}
	# 深水改造只属于这一艘艇，不是并列资产；旧艇不允许用空字段开启新能力。
	if data.has("deep") or (data.get("water") is Dictionary and (data.water.has("skimmer") or data.water.has("deep"))):
		return {}
	if skimmer is Dictionary and skimmer.has("deep") and (version < 31 or not skimmer.deep is Dictionary):
		return {}
	if version < 7 and _has_credit(data.get("water")):
		return {}
	if version >= 7 and not world.water.restore(data.get("water"), world, version >= 15):
		return {}
	if not _player(world, data, map, legacy, profile, version):
		return {}
	if transit:
		# 允许随行机在原生处理场旁待命并保留实载，不准提前派驻或接本区作业。
		for device in world.devices.values():
			if device.stationed or device.mode != "idle" or world.facilities.is_empty() \
					or device.pos != world.facilities.values()[0].pos or device.zones.has(str(level)):
				return {}
	if not v6 and (_has_credit(data.get("production")) or _has_prior_batch(data.get("production"))):
		return {}
	if v6 and not world.industry.production.restore(data.get("production"), world, version >= 15, version):
		return {}
	# 时钟由 _player 还原。旧档没有商会，不得借版本降级重置非空采购记录。
	if version >= 14 or data.has("merchants"):
		if not world.merchants.restore(data.get("merchants"), world.tick):
			return {}
		if version < 14 and not data.merchants.stock.is_empty():
			return {}
	# v17 采购、订单和规则与原收购账共用同一个全局时钟，不能从分区恢复。
	var trade = data.get("trade")
	if (version >= 17 or data.has("trade")) and not trade is Dictionary:
		return {}
	if not world.merchants.restore_trade(trade, world.tick, version):
		return {}
	# 图纸已付费与否由本局商会记录，不能借一台已安装的设备反推解锁。
	for field in ["harvester_license", "harvesters"]:
		if (version >= 24 or data.has(field)) and not data.get(field) is Dictionary:
			return {}
	if not world.merchants.restore_license(data.get("harvester_license"), world.tick, version):
		return {}
	var eco = data.get("ecology")
	if (version >= 16 or data.has("ecology")) and not eco is Dictionary:
		return {}
	# 两份账属于整局而非单区。旧版本只有省略或明确的初始空账才可迁移。
	for field in ["remediation", "planet"]:
		if (version >= 21 or data.has(field)) and not data.get(field) is Dictionary:
			return {}
	if (version >= 22 or data.has("journal")) and not data.get("journal") is Dictionary:
		return {}
	if (version >= 23 or data.has("recovery")) and not data.get("recovery") is Dictionary:
		return {}
	var plots = eco.get("plots") if eco is Dictionary else null
	var refineries = data.get("refineries")
	if (version >= 25 or data.has("refineries")) and not refineries is Dictionary:
		return {}
	var sites = refineries.get("sites") if refineries is Dictionary else null
	# v27 只有实际接过的分拣网络才落盘。旧档即使携带空值也不能被当成已授权网络。
	var ports = data.get("ports")
	if data.has("ports") and (version < 27 or not ports is Dictionary):
		return {}
	# v29 辅助台只保存一次。没有实体时省略；旧档连空字段也不能携带。
	var auxiliaries = data.get("auxiliaries")
	var auxiliary_sites := {}
	if data.has("auxiliaries"):
		if version < 29 or not auxiliaries is Dictionary or not auxiliaries.get("sites") is Dictionary \
				or auxiliaries.sites.is_empty():
			return {}
		auxiliary_sites = auxiliaries.sites
	var other_auxiliaries := {}
	var stations = data.get("field_stations")
	var station_sites := {}
	if data.has("field_stations"):
		if version < 34 or not stations is Dictionary or not stations.get("sites") is Dictionary \
				or stations.sites.is_empty():
			return {}
		station_sites = stations.sites
	var power = data.get("power")
	var power_sites = power.get("sites") if power is Dictionary else null
	var other_solar := {}
	var other_stations := {}
	var home: WorldState = world if level == 1 else null
	var other_refineries := {}
	var other_habitats := {}
	var regions := {}
	var ids := {}
	for id in world.devices:
		ids[id] = true
	var unlocked := level
	if legacy and data.get("regions") is Dictionary:
		for row in data.regions.values():
			if row is Dictionary and (row.has("trade") or row.has("last_wall_time") or row.has("ecology") \
					or row.has("water") or row.has("remediation") or row.has("planet") or row.has("journal") \
					or row.has("recovery") or _survey_alias(row) or row.has("harvester_license") or row.has("harvesters") \
					or row.has("refineries") or row.has("materials") or row.has("ports") \
					or row.has("auxiliaries") or row.has("field_stations") or row.has("kelp_farm") or row.has("skimmer") or row.has("deep") or _local_bench(row)):
				return {}
	if not legacy:
		if not data.get("regions") is Dictionary or not _integer(data.get("unlocked_level"), 0 if open_world else level, count):
			return {}
		if not data.get("gate_inside") is bool or not _number(data.get("buff_timer")) or data.buff_timer < 0 or data.buff_timer > 60:
			return {}
		unlocked = int(data.unlocked_level)
		# 历史通行上限只约束旧档。新档的当前地区和远区都可以超出旧编号。
		var region_limit := count if open_world else unlocked
		for key in data.regions:
			var row = data.regions[key]
			if not row is Dictionary or row.has("water") or row.has("power") or row.has("ecology") or row.has("trade") \
					or row.has("last_wall_time") or row.has("remediation") or row.has("planet") or row.has("journal") \
					or row.has("recovery") or _survey_alias(row) or row.has("harvester_license") or row.has("harvesters") \
					or row.has("refineries") or row.has("materials") or row.has("ports") \
					or row.has("auxiliaries") or row.has("field_stations") or row.has("kelp_farm") or row.has("skimmer") or row.has("deep") or _local_bench(row) \
					or not _integer(row.get("level_id"), 1, region_limit):
				return {}
			var id := int(row.level_id)
			if key != str(id) or id == level:
				return {}
			# 先核对归属再查缓存。不同世界即使共享手绘区，也不能混用清理进度。
			if _world_seed(row, version) != world_seed or row.get("generator_version") != generator:
				return {}
			# 缓存命中也必须检查跨区重复 ID，避免同一台机器和载货被恢复两次。
			if row.has("residents"):
				if version < 10 or not row.residents is Array:
					return {}
				for resident in row.residents:
					if not _id(resident) or ids.has(resident.id):
						return {}
					ids[resident.id] = true
			# v11/12 的迁场与 v42/43 的停发语义都不同；不能用有效账本版本代替真实外层版本。
			var cached: Dictionary = _verified_regions.get(key, {})
			var unvisited := globe and not world.visited.has(id)
			# 缓存只保留区域行，不含真实污染场。所有已投种的远区都要重建并重新采样。
			var needs_habitat: bool = plots is Dictionary and (plots.has(key) or (id == 1 and plots.has("west_water")))
			# 只缓存过区域本身。精炼厂位于全局账，必须重新核验远区场址、仓位与真实路线。
			var needs_refinery: bool = sites is Dictionary and sites.has(key)
			# 首区分拣依赖真实岸点、普通场与物流仓，分区缓存不能替代本次全局网络校验。
			var needs_home := id == 1 and ports is Dictionary
			# 同一份分区缓存可以配不同的全局站址。辅助台必须重建真实主场、仓库及地形。
			var needs_auxiliary := auxiliary_sites.has(key)
			var needs_station := station_sites.has(key)
			# 机位与区域行分别存储。锚点变化时即使区域行相同也必须重新构造地形。
			var source = power_sites.get(key) if power_sites is Dictionary else null
			var needs_solar: bool = source is Dictionary and source.has("solar_anchor")
			if not needs_habitat and not needs_refinery and not needs_home and not needs_auxiliary and not needs_station and not needs_solar and v6 \
					and cached.get("version") == storage_schema and cached.get("size") == size \
					and cached.get("unvisited") == unvisited and cached.get("row") == row:
				regions[key] = row.duplicate(true)
				continue
			var other := WorldState.new()
			var other_cfg := RemoteLand.prepare(other, id, world_seed, false, generator, size)
			if other_cfg.is_empty() or other.world_size != size \
					or not apply_region(other, row, false, old_input, other_cfg, storage_schema, unvisited, problem):
				return {}
			if needs_solar:
				other_solar[key] = other
			if needs_habitat or needs_refinery or needs_home or needs_auxiliary or needs_station or needs_solar:
				other.tick = world.tick
			if needs_station:
				other_stations[key] = other
			if needs_auxiliary:
				other_auxiliaries[key] = other
			if needs_home:
				home = other
			if needs_habitat:
				other_habitats[key] = other
			if needs_refinery:
				other_refineries[key] = other
			regions[key] = other.region_save()
			_verified_regions[key] = {"version": storage_schema, "size": size, "unvisited": unvisited,
				"row": regions[key].duplicate(true)}
	# 异区只以已核验的首区行证明访问；航路和湿料必须来自当前全局水域，而非异区临时地图。
	if skimmer != null and not (world.water.active if level == 1 else regions.has("1")):
		return {}
	if not world.skimmer.restore(world, skimmer, version):
		return {}
	# 老档保留原版货舱限制，在所有旧账本正常恢复后由 legacy 合账。
	if open_world and not Migration.wet_cargo(world, regions, true):
		return {}
	# 二级产线全区共用，但只能由真实首区的工作台升级。异地读档时核对归属区。
	if world.industry.bench_level == 2:
		if not world.industry.bench_here(world) and not regions.has("1"):
			return {}
	# 发电站可以设在已访问远区，整套全局电网只在所有区域通过验证后还原一次。
	if data.has("power") and data.power == null:
		return {}
	if not world.power.restore(data.get("power"), world.tick, level, regions, version):
		return {}
	# 先恢复已发现的滤芯、实际场站与机组，再恢复栖地及首通历史。
	if not world.remediation.restore(world, data.get("remediation"), version, regions):
		return {}
	# 西水不是另一个通用海岸。全局水域记录只能属于真实西岸，包括玩家已离区的情况。
	if plots is Dictionary and plots.has("west_water"):
		if level == 1:
			if not world.water.active:
				return {}
		elif not other_habitats.has("1") or Habitats.west_water(other_habitats["1"]).is_empty():
			return {}
	if not world.ecology.restore(world, eco, version, other_habitats):
		return {}
	# 西水清场、潜水装备及三种种群保护线均不可逆。允许离岸携货，不以当前位置替代采收凭证。
	# 最后一份点火后库存键已删除，但已付的海藻炉时仍有来源要求。仅预选下炉不等于持有。
	if (world.materials.has(KELP) or world.power.has_paid_kelp()) and not world.ecology.kelp_evidence(world):
		return {}
	var freight := Freight.new()
	if version < 10 and data.get("freight", []) != []:
		return {}
	var saved = data.get("freight") if version >= 10 else []
	if open_world:
		if not freight.restore_world(saved, world, regions, unlocked, profile.visited):
			return {}
	elif not freight.restore(saved, world, regions, unlocked):
		return {}
	if not world.planet.restore(world, data.get("planet"), version, regions):
		return {}
	# 只把经核实的活动/冷区全部设备 ID 交给唯一的在途账。空账必须省略。
	var sweeper_transit: RefCounted
	if data.has("sweeper_transit"):
		# 与派工入口一律只接受连续世界；没有在途账的历史/重开内容不受此限。
		if storage_schema < Migration.SWEEPER_SCHEMA or not globe \
				or generator != ConfigLoader.CONTINUITY_GENERATOR_VERSION:
			return {}
		const TRANSIT_SCRIPT := "res://systems/world/sweeper_dispatch.gd"
		if not ResourceLoader.exists(TRANSIT_SCRIPT):
			return {}
		var script := load(TRANSIT_SCRIPT) as GDScript
		if script == null:
			return {}
		sweeper_transit = script.new()
		if not sweeper_transit.restore(data.sweeper_transit, world, regions, ids):
			return {}
	var exterior: Array = []
	var field_assignments: Array = []
	var protocol := 0
	if storage_schema == Migration.FIELD_SWEEPER_SCHEMA:
		protocol = field_envelope_version(data.get("field_sweeps"))
		if not globe or generator != ConfigLoader.CONTINUITY_GENERATOR_VERSION \
				or not ResourceLoader.exists(FIELD_SWEEP_SCRIPT):
			return {}
		var field_script := load(FIELD_SWEEP_SCRIPT) as GDScript
		if field_script == null or not field_script.has_method(&"decode_rows"):
			return {}
		var carriers: Array = sweeper_transit.snapshot() if sweeper_transit != null else []
		for row in carriers:
			ids[row.id] = true
		var jobs: Variant = field_script.call(&"decode_rows", data.field_sweeps.jobs, world, regions, ids)
		if not jobs is Array or jobs.size() != data.field_sweeps.jobs.size():
			return {}
		var restored_assignments: Variant = decode_field_assignments(data.field_sweeps.assignments, jobs, world, regions,
			carriers if protocol == Migration.FIELD_SWEEPER_PROTOCOL else [])
		if not restored_assignments is Array:
			return {}
		exterior = jobs
		field_assignments = restored_assignments
	# 正式造机收据也认已通过地形和身份校验的在途设备。
	var has_sweeper_in_transit: bool = not exterior.is_empty() or (sweeper_transit != null and sweeper_transit.count() > 0)
	if not world.journal.restore(world, data.get("journal"), version, regions, has_sweeper_in_transit):
		return {}
	if not world.recovery.restore(world, data.get("recovery"), version, regions):
		return {}
	if data.has("kelp_farm") and not world.kelp_farm.restore(world, data.kelp_farm, version):
		return {}
	if not world.harvesters.restore(world, data.get("harvesters"), version):
		return {}
	if not world.refineries.restore(world, refineries, version, other_refineries):
		return {}
	# 先还原全局精炼站，再校验同一区的辅助台与站址互斥。
	if not world.auxiliary.restore(world, auxiliaries, version, other_auxiliaries):
		return {}
	# 远区的临时世界只持有区域数据。站址校验也要看本次读档刚恢复的全局建筑。
	for other in other_stations.values():
		other.refineries = world.refineries
		other.auxiliary = world.auxiliary
	if not world.field_station.restore(world, stations, version, other_stations):
		return {}
	if not world.power.validate_solar_sites(world, other_solar):
		return {}
	if version >= 35:
		if not _field_routes(world, level, data.devices):
			return {}
		for key in regions:
			if not _field_routes(world, int(key), regions[key].get("residents", [])):
				return {}
	if not world.ports.restore(world, ports, version, home):
		return {}
	if not open_world:
		profile = Migration.legacy(data, world, regions)
		if profile.is_empty():
			return {}
	return {"world": world, "config": cfg, "regions": regions, "unlocked": profile.unlocked, "freight": freight,
		"visited": profile.visited, "waypoints": profile.waypoints, "sweeper_transit": sweeper_transit,
		"field_sweeps": exterior, "field_assignments": field_assignments, "field_envelope_version": protocol,
		"storage_schema": maxi(storage_schema, WorldState.SCHEMA_VERSION)}
