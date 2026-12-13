extends RefCounted

const Freight := preload("res://systems/world/freight.gd")
const Recycling := preload("res://core/recycling.gd")
const Rules := preload("res://data/collection_rules.gd")
## 最多缓存每个区域最后一次通过校验的只读副本。调用方永远拿不到缓存引用。
static var _verified_regions := {}


static func _number(v: Variant) -> bool:
	return (v is int or v is float) and is_finite(float(v))


static func _integer(v: Variant, low: int = 0, high: int = 2147483647) -> bool:
	return _number(v) and v >= low and v <= high and v == int(v)


static func unknown_version(data: Dictionary) -> bool:
	var version = data.get("schema_version")
	return data.has("schema_version") and not _integer(version, 3, WorldState.SCHEMA_VERSION)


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
		if not _integer(row.get("quantity"), 0 if material else 1):
			return -1
		stock[id] = int(row.quantity)
		used += int(row.quantity) * (1 if material else int(units[id]))
	return used


static func apply_region(world: WorldState, data: Dictionary, legacy: bool, old_input := false, config: Dictionary = {}, v6 := true) -> bool:
	if data.get("map_id") != world.map_id or data.get("seed") != world.seed_value:
		return false
	if data.get("level_id") != world.level_id or data.get("initial_waste_count") != world.initial_waste_count:
		return false
	if not legacy and data.get("generator_version") != WorldState.GENERATOR_VERSION:
		return false
	for field in ["waste", "facilities", "pickups"]:
		if not data.get(field) is Array:
			return false
	if v6:
		if not data.get("depots") is Array:
			return false
		if not data.depots.is_empty():
			var terrain := TestMap.new()
			terrain.setup(config.map_width, config.map_height, config.blocked_cells)
			if not world.logistics.restore(data.depots, world, terrain):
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
	var seen := {}
	for row in data.facilities:
		if not _id(row) or seen.has(row.id) or not world.facilities.has(row.id):
			return false
		seen[row.id] = true
		var f := world.get_facility(row.id)
		if _position(row) != f.pos or row.get("input_limit") != f.input_limit:
			return false
		var used := _inventory(row.get("stacks"), f.input, world.item_units)
		if f.input.keys().any(func(key): return WorldState.Water.GOODS.has(key)):
			return false
		if used < 0 or used > f.input_limit:
			return false
		# v3 的输入明细已在交料时产出过材料，仅释放格子。
		if legacy or old_input:
			f.input.clear()
		elif not Recycling.restore(world, f, row):
			return false
		# 堵仓属于可推导状态。只接受经产出核验的标志，不能借改档冻结生产。
		if row.get("waiting_space", false) == true and not f.input.is_empty() and f.job.is_empty():
			f.blocked = Recycling.plan(world, f).is_empty()
	if seen.size() != world.facilities.size():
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
		if data.has("schema_version") or not v6 or config.is_empty():
			return false
		var nav := TestMap.new()
		nav.setup(config.map_width, config.map_height, config.blocked_cells)
		if not _devices(world, data.residents, nav, 10, true):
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
	if not _integer(data.get("tick")) or data.get("hp_max") != world.hp_max or not _integer(data.get("hp"), 0, world.hp_max):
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
	for id in WorldState.Water.GOODS:
		var amount: int = world.cargo.get(id, 0) + world.water.station.input.get(id, 0)
		if amount == 0:
			continue
		var removed := 0
		for key in world.water.taken:
			if world.water.finds[key].item_id == id:
				removed += 1
		if amount > removed or (world.cargo.has(id) and not world.water.active):
			return false
	if used < 0 or used > world.capacity_effective():
		return false
	if _inventory(data.get("materials"), world.materials, ConfigLoader.load_material_names(), true) < 0:
		return false
	return _devices(world, data.get("devices"), map, int(data.schema_version), false)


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


static func decode(data: Dictionary) -> Dictionary:
	if not _integer(data.get("schema_version")) or unknown_version(data):
		return {}
	var legacy: bool = data.schema_version == 3
	var count := ConfigLoader.load_level_list().size()
	if not _integer(data.get("level_id"), 1, count):
		return {}
	var level := int(data.level_id)
	var cfg := ConfigLoader.load_level_config(level - 1)
	if level == 1 and data.get("map_id") == "test_map_64":
		cfg = ConfigLoader.load_test_map()
	var world := WorldState.new()
	world.setup(cfg)
	var old_input: bool = data.schema_version < 5
	if not old_input and not world.industry.restore(data.get("industry")):
		return {}
	var v6: bool = data.schema_version >= 6
	if not apply_region(world, data, legacy, old_input, cfg, v6):
		return {}
	var map := TestMap.new()
	map.setup(cfg.map_width, cfg.map_height, cfg.blocked_cells)
	if data.schema_version >= 7 and not world.water.restore(data.get("water"), world):
		return {}
	if not _player(world, data, map, legacy):
		return {}
	if v6 and not world.industry.production.restore(data.get("production"), world):
		return {}
	var regions := {}
	var ids := {}
	for id in world.devices:
		ids[id] = true
	var unlocked := level
	if not legacy:
		if not data.get("regions") is Dictionary or not _integer(data.get("unlocked_level"), level, count):
			return {}
		if not data.get("gate_inside") is bool or not _number(data.get("buff_timer")) or data.buff_timer < 0 or data.buff_timer > 60:
			return {}
		unlocked = int(data.unlocked_level)
		for key in data.regions:
			var row = data.regions[key]
			if not row is Dictionary or not _integer(row.get("level_id"), 1, unlocked):
				return {}
			var id := int(row.level_id)
			if key != str(id) or id == level:
				return {}
			# 缓存命中也必须检查跨区重复 ID，避免同一台机器和载货被恢复两次。
			if row.has("residents"):
				if data.schema_version < 10 or not row.residents is Array:
					return {}
				for resident in row.residents:
					if not _id(resident) or ids.has(resident.id):
						return {}
					ids[resident.id] = true
			if v6 and _verified_regions.get(key) == row:
				regions[key] = row.duplicate(true)
				continue
			var other := WorldState.new()
			var other_cfg := ConfigLoader.load_level_config(id - 1)
			other.setup(other_cfg)
			if not apply_region(other, row, false, old_input, other_cfg, v6):
				return {}
			regions[key] = other.region_save()
			_verified_regions[key] = regions[key].duplicate(true)
	var freight := Freight.new()
	if data.schema_version < 10 and data.get("freight", []) != []:
		return {}
	var saved = data.get("freight") if data.schema_version >= 10 else []
	if not freight.restore(saved, world, regions, unlocked):
		return {}
	return {"world": world, "config": cfg, "regions": regions, "unlocked": unlocked, "freight": freight}
