extends RefCounted

## 只接受官方区号和世界种子；不从存档取地形、原始资源或区域计划。
## 有界键集合只因确实需要装配远区而填充，不能用来跳过任何动态账校验。
const Habitat := preload("res://data/biome_habitat_rules.gd")
const LIMIT := 3 * 17  # 三个存档各有 17 个程序区；跨世界共用同一上限。
static var _records := {}
# 只有验档和完整会话借用的显示差集。最多三个主档（或备份）及各自的前代。
const VISUAL_LIMIT := 6
const APPEARANCE := ["waste_defs", "terrain_legend", "ground_tint", "ground_overlay", "facility_tint",
		"facility_sprite", "weather", "decor_preset", "recovery_theme"]
static var _visuals := {}


## 仅主线程持有地理层的纯静态群落锚点。键限定版本、尺寸、种子和地名；
## 不含清理、负荷、种群或会话对象，读写均复制，不能依据它跳过动态装配。
const PROFILE_LIMIT := 6
static var _native_profiles := {}


static func _profile_key(seed_value: int, version: int, size: Vector2i, id: int) -> String:
	return "%d:%d:%dx%d:%d" % [seed_value, version, size.x, size.y, id]


static func _remember_profile(cfg: Dictionary, descriptor: Dictionary) -> void:
	if descriptor.is_empty() or not ConfigLoader.is_global(cfg.get("generator_version")):
		return
	var key := _profile_key(cfg.world_seed, cfg.generator_version, cfg.world_size, cfg.level_id)
	_native_profiles.erase(key)
	if _native_profiles.size() >= PROFILE_LIMIT:
		_native_profiles.erase(_native_profiles.keys()[0])
	_native_profiles[key] = {"source_seed": cfg.seed, "map": cfg.map_id, "count": cfg.wastes.size(),
		"descriptor": descriptor.duplicate(true)}


static func _has_profile(cfg: Dictionary) -> bool:
	var key := _profile_key(cfg.world_seed, cfg.generator_version, cfg.world_size, cfg.level_id)
	var known: Dictionary = _native_profiles.get(key, {})
	return not known.is_empty() and known.source_seed == cfg.seed and known.map == cfg.map_id \
			and known.count == cfg.wastes.size()


## 不在预取结果中保存 WorldState。即便预取未完成、已取消或被淘汰，也可同步重建。
static func globe_habitat(world) -> Dictionary:
	var key := _profile_key(world.world_seed, world.generator_version, world.world_size, world.level_id)
	var known: Dictionary = _native_profiles.get(key, {})
	if not known.is_empty() and known.source_seed == world.seed_value and known.map == world.map_id \
			and known.count == world.initial_waste_count:
		return known.descriptor.duplicate(true)
	var cfg := ConfigLoader.load_level_config(world.level_id - 1, world.world_seed,
			world.generator_version, world.world_size)
	if cfg.get("level_id") != world.level_id or cfg.get("map_id") != world.map_id \
			or cfg.get("generator_version") != world.generator_version or cfg.get("seed") != world.seed_value \
			or cfg.get("world_size") != world.world_size or cfg.wastes.size() != world.initial_waste_count:
		return {}
	var descriptor := Habitat.profile(cfg)
	_remember_profile(cfg, descriptor)
	return descriptor


static func _remember(key: Vector3i, cfg: Dictionary) -> void:
	var visual := {"decorations": cfg.decorations}
	for field in APPEARANCE:
		visual[field] = cfg[field]
	if _visuals.size() >= VISUAL_LIMIT:
		_visuals.erase(_visuals.keys()[0])
	_visuals[key] = visual


static func _key(id: int, world_seed: int) -> Vector3i:
	return Vector3i(world_seed, ConfigLoader.generator_version(world_seed), id - 1)


static func _matches(key: Vector3i, cfg: Dictionary, plan: RegionGenerator.RegionPlan) -> bool:
	return plan._level_key == key and cfg.get("map_width") == 64 and cfg.get("map_height") == 64 \
			and not cfg.has("terrain_rows") and not cfg.get("generator_fallback", false) \
			and cfg.get("generator_attempt") is int and cfg.get("seed") is int \
			and cfg.get("map_id") == "gen_%d" % cfg.seed and plan.matches_layout(cfg)


## 私有原生事实。唯一来源是从 Loader 借到的独立副本；既不提升邻图，也不外传缓存引用。
static func _layout(key: Vector3i, current := false) -> Dictionary:
	if ConfigLoader.has_loaded_land(key.z, key.x):
		_visuals.erase(key)
		_records.erase(key)
		return {"config": ConfigLoader.load_level_config(key.z, key.x), "plan": null}
	if _records.has(key):
		var hit: Dictionary = _records[key]
		if not _matches(key, hit.config, hit.plan):
			return {}
		if current:
			if _visuals.has(key):
				var visual: Dictionary = _visuals[key]
				_visuals.erase(key)
				_visuals[key] = visual
			else:
				var appearance := ConfigLoader.land_visual(hit.config, hit.plan)
				if appearance.is_empty():
					return {}
				_remember(key, appearance)
		_records.erase(key)
		_records[key] = hit
		return hit
	var record := ConfigLoader.catalog_land(key.z, key.x, true)
	if record.is_empty() or record.plan == null:
		# 非标准布局或保底结果已经由原选择展开；不重掷。
		return record
	var cfg: Dictionary = record.config
	var plan: RegionGenerator.RegionPlan = record.plan
	if not _matches(key, cfg, plan) or not cfg.get("landmarks") is Array \
			or not cfg.get("buildings") is Array or not cfg.get("decorations") is Array:
		return {}
	# 保留初次配对过的来源，阻挡表只持有同一份。用于核验的计划不交给活动实例。
	plan._cfg = {"map_id": plan._cfg.map_id, "generator_attempt": plan._cfg.generator_attempt,
			"blocked_cells": cfg.blocked_cells}
	plan._lattice = null
	if current:
		_remember(key, cfg)
	for field in APPEARANCE:
		cfg.erase(field)
	if _records.size() >= LIMIT:
		var oldest: Vector3i = _records.keys()[0]
		_visuals.erase(oldest)
		_records.erase(oldest)
	_records[key] = record
	return record


## 只装配未发布的新世界。setup 时还没有原始行，在首次校验之前补齐一次水路。
static func prepare(world, id: int, world_seed: int, current := false,
		version := 0, world_size := Vector2i.ZERO) -> Dictionary:
	# 在构造 Vector3i 前拒绝溢出，避免绕回别的世界。
	if world_seed < 0 or world_seed > ConfigLoader.MAX_WORLD_SEED or id < 1 or id > 20:
		return {}
	# 全球版的经营中心由地理层重建，不能进入只按旧版本、种子、编号分组的冷区缓存。
	if id < 4 or ConfigLoader.is_global(version):
		var complete := ConfigLoader.load_level_config(id - 1, world_seed, version, world_size)
		if complete.is_empty() or complete.get("level_id") != id:
			return {}
		world.setup(complete)
		return complete
	var key := _key(id, world_seed)
	if (version != 0 and version != key.y) or world_size != Vector2i.ZERO:
		return {}
	var record := _layout(key, current)
	if record.is_empty():
		return {}
	if record.plan == null:
		world.setup(record.config)
		return record.config
	var cfg: Dictionary = record.config.duplicate()
	cfg.erase("decorations")
	if current:
		cfg.merge(_visuals[key])
	cfg = cfg.duplicate(true)
	world.setup(cfg)
	world.water._bind_remote_land(cfg, record.plan)
	return cfg


## 原生锚点只算一次，递交独立副本。清场、污染和工业负荷仍由本次世界实时取样。
static func habitat(world) -> Dictionary:
	if world.world_seed < 0 or world.world_seed > ConfigLoader.MAX_WORLD_SEED or world.level_id < 4 or world.level_id > 20:
		return {}
	var key := _key(world.level_id, world.world_seed)
	if key != world.water._remote_key:
		return {}
	var record := _layout(key)
	if record.is_empty():
		return {}
	var cfg: Dictionary = record.config
	if cfg.level_id != world.level_id or cfg.map_id != world.map_id or cfg.seed != world.seed_value \
			or cfg.generator_version != world.generator_version or cfg.wastes.size() != world.initial_waste_count:
		return {}
	if not record.has("profile"):
		var plan: RegionGenerator.RegionPlan = record.plan
		if plan != null:
			plan._lattice = RegionGenerator.NoiseLattice.new(plan._seed + 37, 0.09)
		record.profile = Habitat.profile(cfg, plan)
		if plan != null:
			plan._lattice = null
			cfg.erase("decorations")
	return record.profile.duplicate(true)


## 只有滤芯账的远区允许命中旧分区行。静态收据已淘汰时也要独立核验，不照抄存档。
static func identity(id: int, world_seed: int, version := 0, world_size := Vector2i.ZERO) -> Dictionary:
	if world_seed < 0 or world_seed > ConfigLoader.MAX_WORLD_SEED or id < 4 or id > 20:
		return {}
	var key := _key(id, world_seed)
	var record: Dictionary
	if (version == 0 or version == key.y) and world_size == Vector2i.ZERO and _records.has(key):
		record = _layout(key)
	else:
		record = ConfigLoader.catalog_land(key.z, key.x, false, version, world_size)
	if record.is_empty():
		return {}
	var cfg: Dictionary = record.config
	return {"level_id": cfg.level_id, "map_id": cfg.map_id, "seed": cfg.seed,
			"facilities": cfg.facilities.duplicate(true)}
