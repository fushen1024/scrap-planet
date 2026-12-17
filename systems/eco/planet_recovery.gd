extends RefCounted

## G09 / 06.1、06.3。独立的星球评估器，每个世界创建一份，不替换局部地表污染视图。
## 输入仅用同一模拟边界的 Simulation.snapshot()，包含在线远区的最新版本。
## 按生态事件评估，不逐帧重建世界。存档完整性仍由 SaveCodec 在加载时校验。
const Water := preload("res://systems/world/waterways.gd")
const MAX_COUNT := 2147483647
const WATER_ID := "west_water"

var _seed := -1
var _generator := 0
var _size := Vector2i.ZERO
var _catalog := {}
var _field_owner := {}
var _field_counts := {}
var _water_ids := {}
var _west_page_count := 0  # 仅统计本次冷建工作量，不保留水深页，不写入档案。
var _area := 0
var _completed_tick := -1


static func _integer(value: Variant, low := 0, high := MAX_COUNT) -> bool:
	return (value is int or value is float) and value >= low and value <= high and int(value) == value


## 一次性重建种子的原生废品清单。实际生成配置可能经过重试，不用预期数量代替。
func setup(world_seed: int, inspect: Callable = Callable(), generator := 0, world_size := Vector2i.ZERO) -> bool:
	var with_zones := not inspect.is_null()
	if with_zones and not inspect.is_valid():
		return false
	if _seed != -1 or world_seed < 0 or world_seed > ConfigLoader.MAX_WORLD_SEED:
		return false
	var generation := ConfigLoader.generator_version(world_seed) if generator == 0 else generator
	var geo := ConfigLoader.geography(world_seed, generation, world_size)
	if ConfigLoader.is_global(generation):
		if geo == null:
			return false
	elif generation != ConfigLoader.generator_version(world_seed) or world_size != Vector2i.ZERO:
		return false
	var water_area := Water.WIDTH * Water.WestPages.HEIGHT
	var levels := ConfigLoader.load_level_list()
	if levels.is_empty():
		return false
	var catalog := {}
	var area := 0
	for i in levels.size():
		var entry: Dictionary = levels[i]
		var land := ConfigLoader.catalog_land(i, world_seed, with_zones, generation, world_size)
		if land.is_empty():
			return false
		var cfg: Dictionary = land.config
		var key := str(entry.id)
		if catalog.has(key) or cfg.get("level_id") != entry.id or not _integer(entry.id, 1):
			return false
		if not _integer(cfg.get("map_width"), 1) or not _integer(cfg.get("map_height"), 1):
			return false
		var tiles := int(cfg.map_width) * int(cfg.map_height)
		# 地名归属带覆盖全部海陆，64² 中心已包含在内。西水作为独立生态区只算一次。
		if geo != null:
			tiles = geo.area(entry.id) - (water_area if entry.id == 1 else 0)
		if tiles <= 0 or tiles > MAX_COUNT - area:
			return false
		area += tiles
		var ids := {}
		var total := 0
		for row in cfg.wastes:
			var quantity = row.get("remaining", 1)
			if ids.has(row.id) or not _integer(quantity, 1, MAX_COUNT - total):
				return false
			ids[row.id] = int(quantity)
			total += int(quantity)
		if total == 0:
			return false
		catalog[key] = {"id": entry.id, "map_id": cfg.map_id, "seed": cfg.seed, "area": tiles,
			"biome": entry.biome, "industrial": entry.biome in ["industrial", "factory", "dock", "urban"],
			"ids": ids, "total": total}
		if with_zones and not is_same(inspect.call(cfg, land.plan, catalog[key].duplicate(true)), true):
			return false

	var owners := {}
	var counts := {}
	if geo != null:
		if area + water_area != world_size.x * world_size.y:
			return false
		# 只读全局原生清单，绝不从重复投影的视野页推断件数。
		if generation == ConfigLoader.CONTINUITY_GENERATOR_VERSION:
			# v4 不实例化全星球的废品与场景。紧凑原生清单只返回唯一货物 ID → 归属。
			var native: Dictionary = geo.field_owners()
			if native.is_empty() or native.size() > geo.field_limit() or native.size() != geo.field_count():
				return false
			for id in native:
				if not id is String or id.length() > geo.MAX_FIELD_ID_LENGTH or not native[id] is int:
					return false
				var region := str(native[id])
				if not catalog.has(region):
					return false
				owners[id] = region
				counts[region] = int(counts.get(region, 0)) + 1
		else:
			for item in geo.field_catalog():
				if not item is Dictionary or not item.get("id") is String or owners.has(item.id) \
						or not item.get("owner") is int or not catalog.has(str(item.owner)) \
						or not item.get("cell") is Vector2i or geo.owner(item.cell) != item.owner \
						or item.id != geo.entity_id(item.cell, "field") or not is_same(item.get("remaining"), 1):
					return false
				var region := str(item.owner)
				owners[item.id] = region
				counts[region] = int(counts.get(region, 0)) + 1
	var water := Water.WestPages.new(world_seed)
	if water.finds.is_empty() or water_area < 1 or water_area > MAX_COUNT - area:
		return false
	for id in water.finds:
		var cell := Vector2i(water.finds[id].position.floor())
		_water_ids[id] = water.depth(cell)
	_west_page_count = water.page_count()
	_catalog = catalog
	_field_owner = owners
	_field_counts = counts
	_area = area + water_area
	_seed = world_seed
	_generator = generation
	_size = world_size
	return true


func _land_remaining(zone: Dictionary, record: Variant) -> int:
	if not record is Dictionary or record.get("world_seed") != _seed \
			or record.get("generator_version") != _generator \
			or record.get("map_id") != zone.map_id or record.get("seed") != zone.seed \
			or record.get("level_id") != zone.id or record.get("initial_waste_count") != zone.ids.size() \
			or not record.get("waste") is Array:
		return -1
	var remaining := 0
	var seen := {}
	for row in record.waste:
		if not row is Dictionary or not zone.ids.has(row.get("id")) or seen.has(row.id):
			return -1
		if not _integer(row.get("remaining"), 1, zone.ids[row.id]):
			return -1
		seen[row.id] = true
		remaining += int(row.remaining)
	return remaining


func _water_remaining(water: Variant) -> int:
	if not water is Dictionary or water.get("version") != 1 or water.get("seed") != _seed \
			or not water.get("taken") is Array or not _integer(water.get("equipment"), 0, Water.DEEP):
		return -1
	var seen := {}
	for id in water.taken:
		if not _water_ids.has(id) or seen.has(id) or _water_ids[id] > water.equipment:
			return -1
		seen[id] = true
	return _water_ids.size() - seen.size()


## 未访问的地块也占面积，按原生数量尚未清理。空字典表示输入无效，不是清理完成。
func survey(world: Dictionary) -> Dictionary:
	if _seed < 0 or not _integer(world.get("level_id"), 1) or not world.get("regions") is Dictionary:
		return {}
	var current := str(int(world.level_id))
	if not _catalog.has(current):
		return {}
	for key in world.regions:
		if key == current or not _catalog.has(key):
			return {}
	if ConfigLoader.is_global(_generator):
		var size = world.get("world_size")
		if not size is Array or size.size() != 2 or not _integer(size[0], _size.x, _size.x) \
				or not _integer(size[1], _size.y, _size.y) or not world.has("field_taken"):
			return {}
	var taken = world.get("field_taken", [])
	if not taken is Array or taken.size() > _field_owner.size():
		return {}
	var seen := {}
	var harvested := {}
	for id in taken:
		if not id is String or seen.has(id) or not _field_owner.has(id):
			return {}
		seen[id] = true
		var owner: String = _field_owner[id]
		harvested[owner] = int(harvested.get(owner, 0)) + 1
	var wet := _water_remaining(world.get("water"))
	if wet < 0:
		return {}
	var regions := {}
	var total := _water_ids.size()
	var remaining := wet
	var area := 0
	for key in _catalog:
		var zone: Dictionary = _catalog[key]
		var left: int = zone.total
		if key == current:
			left = _land_remaining(zone, world)
		elif world.regions.has(key):
			left = _land_remaining(zone, world.regions[key])
		if left < 0:
			return {}
		var field_count: int = _field_counts.get(key, 0)
		var field_left := field_count - int(harvested.get(key, 0))
		left += field_left
		var native_count := int(zone.total) + field_count
		total += native_count
		remaining += left
		area += int(zone.area)
		var row := {"area": zone.area, "biome": zone.biome, "industrial": zone.industrial,
			"total": native_count, "remaining": left}
		if ConfigLoader.is_global(_generator):
			row.field_total = field_count
			row.field_remaining = field_left
		regions["region_" + key] = row
	regions[WATER_ID] = {"area": _area - area, "biome": "water", "industrial": false,
		"total": _water_ids.size(), "remaining": wet}
	return {"area": _area, "total": total, "remaining": remaining, "regions": regions}


## 调用方（非 UI）从物种配置提供目标，从模拟中提供事实。quality 为万分单位；
## populations 是各物种实际种群，industrial_load 为本区所有设施未消除负荷之和。
## 在接入种植和工业系统前不存在默认合格数据，不能从美术、污染百分比或空表推算。
static func _evaluate(zone: Dictionary, goal: Variant, state: Variant) -> bool:
	if not goal is Dictionary or not state is Dictionary:
		return false
	if not _integer(goal.get("quality"), 1, 10000) or not _integer(state.get("quality"), 0, 10000) \
			or not _integer(state.get("industrial_load")):
		return false
	if not goal.get("species") is Dictionary or not state.get("populations") is Dictionary \
			or (goal.species.is_empty() and not zone.industrial):
		return false
	for id in state.populations:
		if not (id is String or id is StringName) or str(id).is_empty() or not _integer(state.populations[id]):
			return false

	# 地区进度暂取最弱一项，不用其他物种的超额繁殖掩盖短板。是否达标只做整数比较。
	var clean: float = 1.0 - float(zone.remaining) / zone.total
	var ratio := minf(clean, float(state.quality) / goal.quality)
	var complete: bool = zone.remaining == 0 and state.quality >= goal.quality
	for id in goal.species:
		if not (id is String or id is StringName) or str(id).is_empty() or not _integer(goal.species[id], 1):
			return false
		var count := int(state.populations.get(id, 0))
		ratio = minf(ratio, float(count) / goal.species[id])
		complete = complete and count >= goal.species[id]
	zone.ratio = ratio if state.industrial_load == 0 else 0.0
	zone.complete = complete and state.industrial_load == 0
	return true


## 目标与事实按 region_<level_id> 和 west_water 键控；必须恰好覆盖地图。
## goals[id] = {quality, species: {species_id: minimum}}
## facts[id] = {quality, populations: {species_id: count}, industrial_load}
func view(world: Dictionary, goals: Dictionary, facts: Dictionary) -> Dictionary:
	if not _integer(world.get("tick")) or world.tick < _completed_tick:
		return {}
	var report := survey(world)
	if report.is_empty() or goals.size() != report.regions.size() or facts.size() != report.regions.size():
		return {}
	var weighted := 0.0
	var complete := true
	for id in report.regions:
		var zone: Dictionary = report.regions[id]
		if not _evaluate(zone, goals.get(id), facts.get(id)):
			return {}
		weighted += zone.area * zone.ratio
		complete = complete and zone.complete
	report.complete = complete
	report.ratio = weighted / _area
	report.display_basis_points = 10000 if complete else mini(9999, floori(report.ratio * 10000))
	report.display_percent = floori(report.display_basis_points * 0.01)
	report.completed_tick = _completed_tick
	return report


## 仅在权威模拟提交完成后调用。历史事件不随继续经营后的生态变化而撤销。
func advance(world: Dictionary, goals: Dictionary, facts: Dictionary) -> Array:
	if _completed_tick >= 0:
		return []
	var health := view(world, goals, facts)
	if not health.get("complete", false):
		return []
	_completed_tick = int(world.tick)
	return [{"type": &"planet_restored", "tick": _completed_tick, "payload": {"world_seed": _seed}}]


## 仅存持久化事件标记，清理率和权重不入档。完整读档须在新建且已 setup 的实例上进行。
func snapshot() -> Dictionary:
	if _seed < 0:
		return {}
	return {"version": 1, "world_seed": _seed, "generator_version": _generator,
		"completed_tick": _completed_tick}


func restore(data: Dictionary, world_tick: int) -> bool:
	if _seed < 0 or data.get("version") != 1 or data.get("world_seed") != _seed \
			or data.get("generator_version") != _generator \
			or not _integer(world_tick) or not _integer(data.get("completed_tick"), -1, world_tick):
		return false
	if _completed_tick >= 0 and data.completed_tick != _completed_tick:
		return false
	_completed_tick = int(data.completed_tick)
	return true
