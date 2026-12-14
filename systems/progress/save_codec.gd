extends RefCounted

const Policy := preload("res://systems/progress/offline_policy.gd")
const Habitats := preload("res://data/biome_habitat_rules.gd")
const Freight := preload("res://systems/world/freight.gd")
const Construction := preload("res://core/base_construction.gd")
const Recycling := preload("res://core/recycling.gd")
const Rules := preload("res://data/collection_rules.gd")
const KELP := "kelp_biomass"
## 最多缓存每个区域最后一次通过校验的只读副本。调用方永远拿不到缓存引用。
static var _verified_regions := {}


static func _number(v: Variant) -> bool:
	return (v is int or v is float) and is_finite(float(v))


static func _integer(v: Variant, low: int = 0, high: int = 2147483647) -> bool:
	return _number(v) and v >= low and v <= high and v == int(v)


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


static func unknown_version(data: Dictionary) -> bool:
	var version = data.get("schema_version")
	if data.has("schema_version") and not _integer(version, 3, WorldState.SCHEMA_VERSION):
		return true
	# 未知生成器不能作为损坏档回退，否则下一次自动保存会覆盖较新的世界。
	var latest := 2 if _integer(version, 11) else 1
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


## 等级和自动制造批次只存在于全局账，不允许用分区行覆盖。
static func _local_bench(row: Dictionary) -> bool:
	return row.has("bench_level") or (row.get("industry") is Dictionary and row.industry.has("bench_level")) \
		or _has_prior_batch(row.get("production"))


## 切区和唤醒时读取的是已迁移的区域；直接读档时必须沿用顶层版本，不能从区域行猜测。
static func apply_region(world: WorldState, data: Dictionary, legacy: bool, old_input := false,
		config: Dictionary = {}, version := WorldState.SCHEMA_VERSION) -> bool:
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
		if site != f.pos:
			if version < 12 or world.facilities.size() != 1 or config.is_empty():
				return false
			terrain = _terrain(config)
			if not Construction.validate_site(world, terrain, site, false):
				return false
			f.pos = site
			moved_to = site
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
			if not world.logistics.restore(data.depots, world, terrain):
				return false
			# 原址老仓沿用旧间距；只有迁场时才额外校验新的附属建筑占位。
			if moved_to.is_finite():
				for depot in world.logistics.depots:
					if not Construction.depot_clear_of_base(depot.pos, moved_to):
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
		return data.get("pollution") is Dictionary and world.pollution.restore_sparse(data.pollution)
	if not data.get("pollution") is Array or data.pollution.size() != world.pollution.width * world.pollution.height:
		return false
	for value in data.pollution:
		if not _number(value) or value < 0 or value > 1:
			return false
	return world.pollution.from_array(data.pollution)


static func _player(world: WorldState, data: Dictionary, map: TestMap, legacy: bool) -> bool:
	var robot = data.get("robot")
	if not _id(robot) or robot.id != world.robot.id or robot.get("radius") != world.robot.radius:
		return false
	var pos := _position(robot)
	if not pos.is_finite() or not world.water.can_stand(map, pos, world.robot.radius):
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
	if data.schema_version < 26:
		allowed.erase(KELP)
	if _inventory(data.get("materials"), world.materials, allowed, true) < 0:
		return false
	return _devices(world, data.get("devices"), map, int(data.schema_version), false)


## 海图只扣一次。水站在制是 input 中的预留，不再加一次；异区可保留船货但玩家不能带水件过界。
static func _wet_cargo(world: WorldState) -> bool:
	var boat := world.skimmer.cargo()
	var removed := {}
	for key in world.water.taken:
		var item: String = world.water.finds[key].item_id
		removed[item] = int(removed.get(item, 0)) + 1
	for id in WorldState.Water.GOODS:
		if world.cargo.has(id) and not world.water.active:
			return false
		var amount: int = world.cargo.get(id, 0) + world.water.station.input.get(id, 0) + boat.get(id, 0)
		if amount > int(removed.get(id, 0)):
			return false
	return true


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
			if not _task(world, map, device, d.get("task", {}), claimed):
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
static func _task(world: WorldState, map: TestMap, device: Dictionary, task: Variant, claimed: Dictionary) -> bool:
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
	if target == "@home":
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
	if not steps.is_empty() and previous != Vector2i(goal.floor()):
		return false
	device.path_target = target
	return true


## v19 磁盘记录必须有独立的秒级水位，不能从展示用 saved_at 推断。
## 纯模拟快照不含磁盘元数据；SaveManager 读取磁盘时始终执行此校验。
static func valid_checkpoint(data: Dictionary) -> bool:
	if not _integer(data.get("schema_version"), 3, WorldState.SCHEMA_VERSION):
		return false
	if data.schema_version < 19:
		return not data.has("last_wall_time")
	return _integer(data.get("last_wall_time"), 1, Policy.MAX_WALL_TIME)


static func decode(data: Dictionary) -> Dictionary:
	if (data.has("last_wall_time") or data.has("saved_at")) and not valid_checkpoint(data):
		return {}
	if not _integer(data.get("schema_version")) or unknown_version(data):
		return {}
	var legacy: bool = data.schema_version == 3
	var count := ConfigLoader.load_level_list().size()
	if not _integer(data.get("level_id"), 1, count):
		return {}
	var level := int(data.level_id)
	var version := int(data.schema_version)
	var world_seed := _world_seed(data, version)
	if world_seed < 0:
		return {}
	var generator := ConfigLoader.generator_version(world_seed)
	if not legacy and data.get("generator_version") != generator:
		return {}
	var cfg := ConfigLoader.load_level_config(level - 1, world_seed)
	if level == 1 and data.get("map_id") == "test_map_64":
		if world_seed != ConfigLoader.DEFAULT_WORLD_SEED:
			return {}
		cfg = ConfigLoader.load_test_map()
	var world := WorldState.new()
	world.setup(cfg)
	var old_input: bool = data.schema_version < 5
	# 全局等级必须先于在制图纸恢复。v3/4 不读工业账，也不能借此夹带升级。
	if data.has("bench_level"):
		return {}
	var industry = data.get("industry")
	if old_input:
		if industry is Dictionary and not _integer(industry.get("bench_level", 1), 1, 1):
			return {}
	elif not world.industry.restore(industry, version):
		return {}
	var v6: bool = data.schema_version >= 6
	if not apply_region(world, data, legacy, old_input, cfg, version):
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
	if not _player(world, data, map, legacy):
		return {}
	if not v6 and (_has_credit(data.get("production")) or _has_prior_batch(data.get("production"))):
		return {}
	if v6 and not world.industry.production.restore(data.get("production"), world, version >= 15):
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
					or row.has("recovery") or row.has("harvester_license") or row.has("harvesters") \
					or row.has("refineries") or row.has("materials") or row.has("ports") \
					or row.has("auxiliaries") or row.has("field_stations") or row.has("kelp_farm") or row.has("skimmer") or row.has("deep") or _local_bench(row)):
				return {}
	if not legacy:
		if not data.get("regions") is Dictionary or not _integer(data.get("unlocked_level"), level, count):
			return {}
		if not data.get("gate_inside") is bool or not _number(data.get("buff_timer")) or data.buff_timer < 0 or data.buff_timer > 60:
			return {}
		unlocked = int(data.unlocked_level)
		for key in data.regions:
			var row = data.regions[key]
			if not row is Dictionary or row.has("water") or row.has("power") or row.has("ecology") or row.has("trade") \
					or row.has("last_wall_time") or row.has("remediation") or row.has("planet") or row.has("journal") \
					or row.has("recovery") or row.has("harvester_license") or row.has("harvesters") \
					or row.has("refineries") or row.has("materials") or row.has("ports") \
					or row.has("auxiliaries") or row.has("field_stations") or row.has("kelp_farm") or row.has("skimmer") or row.has("deep") or _local_bench(row) \
					or not _integer(row.get("level_id"), 1, unlocked):
				return {}
			var id := int(row.level_id)
			if key != str(id) or id == level:
				return {}
			# 先核对归属再查缓存。不同世界即使共享手绘区，也不能混用清理进度。
			if _world_seed(row, version) != world_seed or row.get("generator_version") != generator:
				return {}
			# 缓存命中也必须检查跨区重复 ID，避免同一台机器和载货被恢复两次。
			if row.has("residents"):
				if data.schema_version < 10 or not row.residents is Array:
					return {}
				for resident in row.residents:
					if not _id(resident) or ids.has(resident.id):
						return {}
					ids[resident.id] = true
			# 同一行在 v12 允许迁场，在 v11 却必须是原址。禁止跨版本复用。
			var cached: Dictionary = _verified_regions.get(key, {})
			# 缓存只保留区域行，不含真实污染场。所有已投种的远区都要重建并重新采样。
			var needs_habitat: bool = plots is Dictionary and (plots.has(key) or (id == 1 and plots.has("west_water")))
			# 只缓存过区域本身。精炼厂位于全局账，必须重新核验远区场址、仓位与真实路线。
			var needs_refinery: bool = sites is Dictionary and sites.has(key)
			# 首区分拣依赖真实岸点、普通场与物流仓，分区缓存不能替代本次全局网络校验。
			var needs_home := id == 1 and ports is Dictionary
			# 同一份分区缓存可以配不同的全局站址。辅助台必须重建真实主场、仓库及地形。
			var needs_auxiliary := auxiliary_sites.has(key)
			var needs_station := station_sites.has(key)
			if not needs_habitat and not needs_refinery and not needs_home and not needs_auxiliary and not needs_station and v6 \
					and cached.get("version") == version and cached.get("row") == row:
				regions[key] = row.duplicate(true)
				continue
			var other := WorldState.new()
			var other_cfg := ConfigLoader.load_level_config(id - 1, world_seed)
			other.setup(other_cfg)
			if not apply_region(other, row, false, old_input, other_cfg, version):
				return {}
			if needs_habitat or needs_refinery or needs_home or needs_auxiliary or needs_station:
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
			_verified_regions[key] = {"version": version, "row": regions[key].duplicate(true)}
	# 异区只以已核验的首区行证明访问；航路和湿料必须来自当前全局水域，而非异区临时地图。
	if skimmer != null and not (world.water.active if level == 1 else regions.has("1")):
		return {}
	if not world.skimmer.restore(world, skimmer, version) or not _wet_cargo(world):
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
	if data.schema_version < 10 and data.get("freight", []) != []:
		return {}
	var saved = data.get("freight") if data.schema_version >= 10 else []
	if not freight.restore(saved, world, regions, unlocked):
		return {}
	if not world.planet.restore(world, data.get("planet"), version, regions):
		return {}
	if not world.journal.restore(world, data.get("journal"), version, regions):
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
	if not world.ports.restore(world, ports, version, home):
		return {}
	return {"world": world, "config": cfg, "regions": regions, "unlocked": unlocked, "freight": freight}
