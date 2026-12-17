extends RefCounted

## 06.3。区域配置是共享的只读模板；进度、结局和历史只属于当前候选世界。
const Recovery := preload("res://systems/eco/planet_recovery.gd")
const Habitat := preload("res://systems/eco/meadow_habitat.gd")
const Rules := preload("res://data/biome_habitat_rules.gd")
const WEST := Recovery.WATER_ID
const VERSION := 1
const EQUIPMENT := [&"power_changed", &"workbench_upgraded", &"workbench_retired", &"filter_installed"]
static var _templates := {}
var _seed := -1
var _size := Vector2i.ZERO
var _generator := 0
var _needed := -1
var _regulated := []
var _score := Recovery.new()
var _zones := {}
var _history := {}
var _report := {}
var _revision := -1
var _surface := -1
var _wet_count := -1
var _level := -1
var _visited := -1
var _field_count := -1
var _claimed_centers := -1
var _pending := true
var completed_tick: int:
	get:
		return _score._completed_tick


## setup 也用于预览副本和档案验证。直到查看星球或真正可能通关前都不生成全图。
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


static func _goals(profile: String) -> Dictionary:
	var species := {}
	for id in Rules.PROFILES[profile]:
		species[id] = Rules.TYPES[id].goal
	return {"quality": Habitat.QUALITY_GOAL, "species": species}


## 只借用本次清单正在核验的一区。保留原生污染基准，不保留地表、模拟或生成计划。
func _read_zone(cfg: Dictionary, plan: RegionGenerator.RegionPlan, item: Dictionary, zones: Dictionary) -> bool:
	var descriptor := Rules.profile(cfg, plan)
	if descriptor.is_empty() or descriptor.industrial_pending != item.industrial:
		return false
	var field: PollutionField
	if item.id == 1:
		var base := WorldState.new()
		base.setup(cfg)
		if Rules.west_water(base).is_empty():
			return false
		field = base.pollution
	else:
		# 与 WorldState.setup 相同的原生件次序、印迹及逐次 Float32 舍入。
		field = PollutionField.new()
		field.setup(cfg.map_width, cfg.map_height)
		for row in cfg.wastes:
			field.stamp(row.pos, 0.55, 2.0)
		field.mark_baseline()
	var id := str(item.id)
	zones["region_" + id] = {"key": id, "profile": descriptor.profile, "goal": _goals(descriptor.profile),
			"baseline": field.copy_baseline(), "initial": field._dirty_total}
	return true


## 复用正式生成后的地形适配、污染基线和原生清单。模板不保存任何模拟对象、物种数量或锁。
func _prepare() -> bool:
	if not _zones.is_empty():
		return true
	var key := "%d:%d:%dx%d:%d" % [_seed, _generator, _size.x, _size.y, Rules.VERSION]
	if _templates.has(key):
		var data: Dictionary = _templates[key]
		_score._seed = _seed
		_score._generator = _generator
		_score._size = _size
		_score._area = data.area
		_score._field_owner = data.field_owner
		_score._field_counts = data.field_counts
		_score._catalog = data.catalog
		_score._water_ids = data.water_ids
		_zones = data.zones
		return true
	var score := Recovery.new()
	var zones := {}
	if not score.setup(_seed, _read_zone.bind(zones), _generator, _size):
		return false
	zones[WEST] = {"key": WEST, "profile": WEST, "goal": _goals(WEST)}
	if _templates.size() >= 2:
		_templates.erase(_templates.keys()[0])
	_templates[key] = {"area": score._area, "catalog": score._catalog, "water_ids": score._water_ids,
			"field_owner": score._field_owner, "field_counts": score._field_counts, "zones": zones}
	_score = score
	_zones = zones
	return true


## 冻结区只存非零污染格。与 PollutionField.restoration 一样仅在原先受污染的格上计剩余量。
static func _quality(zone: Dictionary, record: Dictionary) -> int:
	if record.is_empty() or zone.initial <= 0.0:
		return 0
	var dirty := 0.0
	for key in record.pollution:
		var cell := int(key)
		if cell < 0 or cell >= zone.baseline.size():
			return -1
		if zone.baseline[cell] > 0.02:
			dirty += record.pollution[key]
	var clean := floori(10000.0 * (record.initial_waste_count - record.waste.size()) / record.initial_waste_count)
	if record.waste.is_empty() and dirty / zone.initial <= 0.0000001:
		return 10000
	return mini(clean, floori(10000.0 * clampf(1.0 - dirty / zone.initial, 0.0, 1.0)))


## 所有输入来自同一步；正在运行的远区取代冻结行，未访问区不能空降种群或获得满清理。
func _measure(world: WorldState, regions: Dictionary, running: Dictionary, latch: bool) -> Array:
	if not _same_world(world) or not _prepare():
		return []
	var current := str(world.level_id)
	var sample := world.region_save(false)
	sample.tick = world.tick
	sample.regions = regions.duplicate()
	sample.water = world.water.snapshot()
	if ConfigLoader.is_global(_generator):
		sample.world_size = [_size.x, _size.y]
		sample.field_taken = world.field_taken.keys()
		for field_id in sample.field_taken:
			if not is_same(world.field_taken[field_id], true):
				return []
	for key in running:
		if not regions.has(key):
			return []
		sample.regions[key] = running[key].region_save()
	var goals := {}
	var facts := {}
	var visited := {}
	for id in _zones:
		var zone: Dictionary = _zones[id]
		var key: String = zone.key
		var wet: bool = id == WEST
		var record: Dictionary = sample if key == current else sample.regions.get(key, {})
		var seen := (world.level_id == 1 or regions.has("1")) if wet else not record.is_empty()
		if ConfigLoader.is_global(_generator):
			# 经过外围能采走野外件，但不表示已进入经营中心或获得生态采样权。
			seen = seen and is_same(world.visited.get(1 if wet else int(key)), true)
		var population: Dictionary = world.ecology.sample_counts(key, world.tick) if seen else {}
		var load := 0 if wet else int(world.remediation.load_for(world, int(key)))
		var quality := _quality(zone, record) if not wet else floori(10000.0 * sample.water.taken.size() / _score._water_ids.size())
		goals[id] = zone.goal
		facts[id] = {"quality": quality if seen else 0, "industrial_load": load, "populations": population}
		visited[id] = seen
	_report = _score.view(sample, goals, facts)
	if _report.is_empty():
		return []
	for id in _zones:
		var row: Dictionary = _report.regions[id]
		row.visited = visited[id]
		row.profile = _zones[id].profile
		row.display_basis_points = 10000 if row.complete else mini(9999, floori(row.ratio * 10000))
		row.goals = goals[id].species.duplicate()
		row.required_quality = goals[id].quality
		row.merge(facts[id])
	var events := []
	if latch and completed_tick < 0 and _report.complete:
		events = _score.advance(sample, goals, facts)
		if not events.is_empty():
			_history = {"tick": world.tick, "area": _report.area, "total": _report.total, "regions": {}}
			for id in _report.regions:
				var row: Dictionary = _report.regions[id]
				_history.regions[id] = {"profile": row.profile, "area": row.area, "total": row.total,
						"quality": row.quality, "populations": row.populations.duplicate(), "industrial_load": 0}
	_report.completed_tick = completed_tick
	_report.archive = _history
	return events


## 增长不足一周期、供电调度和商会结算均不令全图失效。查询只刷新视图，不消费待判定标志。
func _watch(world: WorldState, regions: Dictionary) -> void:
	if _revision != world.ecology.revision or _surface != world.pollution.version or _level != world.level_id \
			or _visited != regions.size() or _wet_count != world.water.taken.size() \
			or _field_count != world.field_taken.size() or _claimed_centers != world.visited.size():
		_field_count = world.field_taken.size()
		_claimed_centers = world.visited.size()
		_revision = world.ecology.revision
		_surface = world.pollution.version
		_level = world.level_id
		_visited = regions.size()
		_wet_count = world.water.taken.size()
		_report = {}
		_pending = true


func _same_world(world: WorldState) -> bool:
	return world.world_seed == _seed and world.generator_version == _generator and world.world_size == _size


func view(world: WorldState, regions: Dictionary, running: Dictionary) -> Dictionary:
	if not _same_world(world):
		return {}
	_watch(world, regions)
	if _report.is_empty():
		_measure(world, regions, running, false)
	return _report.duplicate(true)


## 由成功命令及在线、离线共用步边界调用。离线事件数组可能含先前片段，不能重复处理。
func advance(world: WorldState, regions: Dictionary, running: Dictionary, events: Array, first := 0) -> Array:
	if not _same_world(world):
		return []
	for i in range(first, events.size()):
		var topic = events[i].type
		if topic in EQUIPMENT:
			world.ecology.sync_load(world)
		elif topic != &"device_collected" and topic != &"waste_collected":
			continue
		_report = {}
		_pending = true
	_watch(world, regions)
	if completed_tick >= 0 or not _pending:
		return []
	_pending = false
	return _measure(world, regions, running, true) if _possible(world, regions) else []


## 快速排除：必须访遍全部陆区、投种所有自然栖地及西水、治理全部原生工业区。
## 条件满足也不是达成；此时才需要检查逐区污染、种群、设备和原生清单。
func _possible(world: WorldState, regions: Dictionary) -> bool:
	if _needed < 0:
		_needed = 1  # 独立西部水道
		for entry in ConfigLoader.load_level_list():
			if Rules.PREFERRED.get(entry.biome) == "industrial":
				_regulated.append(entry.id)
			else:
				_needed += 1
	if ConfigLoader.is_global(_generator) and world.visited.size() < _needed - 1 + _regulated.size():
		return false
	if regions.size() + 1 < _needed - 1 + _regulated.size() or world.ecology.plot_count() < _needed:
		return false
	for id in _regulated:
		if not world.remediation.installed_for(id):
			return false
	# 不能以已访中心代替清空野外。只做数量下界排除，真正达标仍须精确核对 ID。
	if _generator == ConfigLoader.CONTINUITY_GENERATOR_VERSION and world.water.geo != null \
			and world.water.geo.field_exceeds(world.field_taken.size()):
		return false
	return true


func snapshot() -> Dictionary:
	return {"version": VERSION, "world_seed": _seed, "generator_version": _generator,
			"completed_tick": completed_tick, "archive": _history.duplicate(true)}


## 首通证据不随之后新增的设备失效。原生件不会再生、可持续采收不能收破保护线。
func _archive(data: Dictionary, tick: int, version: int) -> Dictionary:
	if data.size() != 4 or data.get("tick") != tick or data.get("total") != _report.total \
			or data.get("area") != _report.area or not data.get("regions") is Dictionary \
			or data.regions.size() != _report.regions.size() or _report.remaining != 0:
		return {}
	var result := {"tick": tick, "area": _report.area, "total": _report.total, "regions": {}}
	for id in _report.regions:
		var live: Dictionary = _report.regions[id]
		var row = data.regions.get(id)
		if not live.visited or (live.industrial and live.industrial_load != 0) or not row is Dictionary \
				or row.size() != 6 or row.get("profile") != live.profile or row.get("area") != live.area \
				or row.get("total") != live.total or not Recovery._integer(row.get("quality"), live.required_quality, 10000) \
				or row.get("industrial_load") != 0 or not row.get("populations") is Dictionary \
				or row.populations.size() != live.goals.size():
			return {}
		var counts := {}
		for species in live.goals:
			var goal: int = live.goals[species]
			var count: int = live.populations.get(species, 0)
			# v26 开始，仅西水海藻和既有纤维草可能在首通后因合法收获回到保护线。
			var renewable: bool = species == "fiber_grass" or (version >= 26 and id == WEST and species == Habitat.KELP)
			var cap: int = Rules.TYPES[species].limit if renewable else count
			if count < goal or not Recovery._integer(row.populations.get(species), goal, cap):
				return {}
			counts[species] = int(row.populations[species])
		result.regions[id] = {"profile": live.profile, "area": live.area, "total": live.total,
				"quality": int(row.quality), "populations": counts, "industrial_load": 0}
	return result


func restore(world: WorldState, raw: Variant, version: int, regions: Dictionary) -> bool:
	if version < 3 or version > WorldState.SCHEMA_VERSION or not _same_world(world) or completed_tick >= 0:
		return false
	if raw == null:
		return version < 21
	if not raw is Dictionary or raw.size() != 5 or raw.get("version") != VERSION or raw.get("world_seed") != _seed \
			or raw.get("generator_version") != world.generator_version or not raw.get("archive") is Dictionary \
			or not Recovery._integer(raw.get("completed_tick"), -1, world.tick):
		return false
	var tick := int(raw.completed_tick)
	if tick < 0:
		if not raw.archive.is_empty():
			return false
		if version < 21 or not _possible(world, regions):
			return true
	elif version < 21:
		return false
	# v21 的首通与记录属于同一事务。已达成却缺少历史的异常档不能再发一次奖励。
	# 只对携带历史或有达成可能的档做全量复核。恢复不是达成事件，绝不调用 advance。
	_watch(world, regions)
	_measure(world, regions, {}, false)
	if _report.is_empty():
		return false
	if tick < 0:
		return not _report.complete
	var history := _archive(raw.archive, tick, version)
	if history.is_empty() or not _score.restore(raw, world.tick):
		return false
	_history = history
	_report.completed_tick = tick
	_report.archive = _history
	return true
