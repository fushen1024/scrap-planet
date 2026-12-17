class_name ConfigLoader
extends RefCounted

## 把 data/ 下的 JSON 静态配置转成运行时结构。
## 配置里坐标是 [x, y] 数组，运行时统一成 Vector2，避免两份表示混用。

const MAP_PATH := "res://data/v0_1_test_map.json"
const WASTE_PATH := "res://data/waste_defs.json"
const BUFF_PATH := "res://data/buffs.json"
const LEVELS_PATH := "res://data/levels.json"
const DEFAULT_WORLD_SEED := 2024
const MAX_WORLD_SEED := 2147483647
const Geography := preload("res://systems/world/world_geography.gd")
const GLOBAL_GENERATOR_VERSION := Geography.VERSION
const CONTINUITY_GENERATOR_VERSION := Geography.CONTINUITY
const DEFAULT_WORLD_SIZE := Geography.CANDIDATE
const COMPACT_WORLD_SIZE := Geography.COMPACT
const GEO_LIMIT := 3
static var _geographies := {}
# 只给已激活会话保留三项中的一项；弱引用不持有会话，另无强引用地表。
static var _active_geography := {}
const MAX_CACHED_LEVELS := 60  # 三个完整世界；多次替换存档也不无限占用内存。
static var _levels := {}
# 候选不占用或淘汰完整地图。只留原生静态数据，不关联存档、访问记录或场景节点。
const MAX_PENDING_LAND := 2
static var _pending_land := {}
static var _catalog := []


static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		push_error("配置文件不存在: " + path)
		return {}
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		push_error("配置文件为空: " + path)
		return {}
	var parsed = JSON.parse_string(text)
	if not parsed is Dictionary:
		push_error("配置文件不是 JSON 对象: " + path)
		return {}
	return parsed


static func load_waste_defs() -> Dictionary:
	var data := _read_json(WASTE_PATH)
	var defs: Dictionary = {}
	for row in data.get("items", []):
		var item_id := str(row.get("item_id", ""))
		if item_id.is_empty():
			continue
		defs[item_id] = {
			"item_id": item_id,
			"display_name": str(row.get("display_name", item_id)),
			"texture": str(row.get("texture", "")),
			"capacity_unit": int(row.get("capacity_unit", 1)),
			"tier": int(row.get("tier", 1)),
			"materials": row.get("materials", {}).duplicate(true),
		}
	return defs


## item_id -> { material_id: quantity }，供拆解换算使用
static func load_item_materials() -> Dictionary:
	var defs := load_waste_defs()
	var out: Dictionary = {}
	for item_id in defs.keys():
		var d: Dictionary = defs[item_id]
		out[item_id] = d.get("materials", {})
	return out


## 材料显示名，HUD 用
static func load_material_names() -> Dictionary:
	var data := _read_json(WASTE_PATH)
	return data.get("material_names", {})


## 增益定义表：kind -> def
static func load_buff_defs() -> Dictionary:
	var data := _read_json(BUFF_PATH)
	var defs: Dictionary = {}
	for row in data.get("buffs", []):
		var kind := str(row.get("kind", ""))
		if kind.is_empty():
			continue
		defs[kind] = row.duplicate(true)
	return defs


## 增益的全局参数：刷新间隔、上限、存活时间、拾取半径
static func load_buff_config() -> Dictionary:
	var data := _read_json(BUFF_PATH)
	return {
		"spawn_interval": float(data.get("spawn_interval", 11.0)),
		"max_pickups": int(data.get("max_pickups", 5)),
		"pickup_lifetime": float(data.get("pickup_lifetime", 30.0)),
		"pickup_radius": float(data.get("pickup_radius", 0.9)),
	}


## 地块列表。这里刻意保留整份原始数据（duplicate），只补齐默认值，
## 不再手工挑选字段——之前手工列字段导致 weather / decor_preset / ground_tint
## 三次被丢掉，而丢字段时不会有任何报错，只能靠玩出来发现。
static func load_level_list() -> Array:
	if not _catalog.is_empty():
		return _catalog.duplicate(true)
	var data := _read_json(LEVELS_PATH)
	var rows: Array = []
	for row in data.get("levels", []):
		var entry: Dictionary = (row as Dictionary).duplicate(true)
		entry["id"] = int(entry.get("id", 1))
		entry["name"] = str(entry.get("name", ""))
		entry["map"] = str(entry.get("map", MAP_PATH))
		entry["generated"] = entry.get("generated", {})
		entry["grid_x"] = int(entry.get("grid_x", 0))
		entry["grid_y"] = int(entry.get("grid_y", 0))
		entry["biome"] = str(entry.get("biome", ""))
		entry["weather"] = str(entry.get("weather", "clear"))
		entry["recovery_theme"] = str(entry.get("recovery_theme", "grass"))
		entry["facility_tint"] = entry.get("facility_tint", [1.0, 1.0, 1.0])
		entry["facility_sprite"] = str(entry.get("facility_sprite", ""))
		entry["decor_preset"] = str(entry.get("decor_preset", ""))
		rows.append(entry)
	_catalog = rows.duplicate(true)
	return rows


## 仅取通行所需的容量，规划路线时不生成整张地图。
static func road_capacity(entry: Dictionary) -> int:
	if not entry.generated.is_empty():
		return int(entry.generated.get("capacity", 12))
	return int(_read_json(entry.map).get("cargo_capacity", 12))


static func generator_version(world_seed: int) -> int:
	return 1 if world_seed == DEFAULT_WORLD_SEED else 2


static func is_global(version: Variant) -> bool:
	return Geography.is_globe(version)


## 只接受已在本加载器缓存内核对过的那一个正式实例。历史摘要、
## 独立还原候选和刚构造/不匹配的对象不能成为新的原生来源。
static func _set_active_geography(owner: RefCounted = null, geo: Geography = null,
		world_seed := -1, version := 0, world_size := Vector2i.ZERO) -> void:
	_active_geography = {}
	if owner == null or geo == null or not is_global(version) or geo.world_seed != world_seed \
			or geo.version != version or geo.world_size != world_size:
		return
	var key := Vector4i(world_seed, world_size.x, world_size.y, version)
	if _geographies.get(key) == geo:
		_active_geography = {"owner": weakref(owner), "key": key, "instance": geo.get_instance_id()}


static func _keep_active_geography(key: Vector4i) -> bool:
	if _active_geography.get("key") != key:
		return false
	var geo: Geography = _geographies.get(key)
	if geo != null and geo.get_instance_id() == _active_geography.instance \
			and _active_geography.owner.get_ref() != null:
		return true
	_active_geography = {}
	return false


## 只有显式的新生成版本才进入全球地理；不按种子猜测新版本或覆盖老档。
## 只缓存原生地理，最多保留三个不同身份，不在不同档位间共享模拟或实体变化。
static func geography(world_seed: int, version: int, world_size: Vector2i) -> Geography:
	if not is_global(version) or world_seed < 0 or world_seed > MAX_WORLD_SEED \
			or world_size not in [DEFAULT_WORLD_SIZE, COMPACT_WORLD_SIZE]:
		return null
	var key := Vector4i(world_seed, world_size.x, world_size.y, version)
	if not _geographies.has(key):
		var geo := Geography.new()
		if not geo.configure(world_seed, world_size, load_level_list(), _center_source, version):
			return null
		if _geographies.size() >= GEO_LIMIT:
			for old: Vector4i in _geographies.keys():
				if not _keep_active_geography(old):
					_geographies.erase(old)
					break
		_geographies[key] = geo
	return _geographies[key]


## 新地表只借旧原生布局，不消费旧档的待过界投影，也不与旧正式图共享可变行。
static func _center_source(i: int, world_seed: int, scenery: bool) -> Dictionary:
	var record := catalog_land(i, world_seed, scenery)
	if record.is_empty():
		return {}
	var cfg: Dictionary = record.config
	if record.plan != null:
		cfg.terrain_rows = record.plan.materialize().terrain_rows
	return cfg


## 世界种子不随访问、预览、读档顺序改变。seed 单独记录本区域重试后的实际种子。
static func load_level_config(level_index: int, world_seed := DEFAULT_WORLD_SEED,
		version := 0, world_size := Vector2i.ZERO) -> Dictionary:
	if world_seed < 0 or world_seed > MAX_WORLD_SEED:
		return {}
	if is_global(version):
		var geo := geography(world_seed, version, world_size)
		if geo == null or level_index < 0 or level_index >= 20:
			return {}
		return geo.center_config(level_index + 1)
	if (version != 0 and version != generator_version(world_seed)) or world_size != Vector2i.ZERO:
		return {}
	var key := Vector3i(world_seed, generator_version(world_seed), level_index)
	if not _levels.has(key):
		if _levels.size() >= MAX_CACHED_LEVELS:
			_levels.erase(_levels.keys()[0])
		_levels[key] = _build_level_config(level_index, world_seed)
	return _levels[key].duplicate(true)


## 远区读取时只判断是否已有正式图，不发布、提升或清除任何条目。
static func has_loaded_land(i: int, world_seed: int) -> bool:
	return _levels.has(Vector3i(world_seed, generator_version(world_seed), i))


## 正式叠边仅复用已载入的原图。只核对身份和地形输入，不加载、提升或改变缓存。
static func matches_cached_generated_layout(cfg: Dictionary) -> bool:
	var seed_value = cfg.get("world_seed")
	var i = cfg.get("level_index")
	if not seed_value is int or seed_value < 0 or seed_value > MAX_WORLD_SEED \
			or not i is int or i < 3 or i >= 20 or not is_same(cfg.get("level_id"), i + 1):
		return false
	var version := generator_version(seed_value)
	if not is_same(cfg.get("generator_version"), version) or not cfg.get("seed") is int \
			or not is_same(cfg.get("map_id"), "gen_%d" % cfg.seed) or cfg.get("generator_fallback", false) \
			or not is_same(cfg.get("map_width"), 64) or not is_same(cfg.get("map_height"), 64) \
			or not cfg.get("generator_attempt") is int:
		return false
	var canonical: Dictionary = _levels.get(Vector3i(seed_value, version, i), {})
	if canonical.is_empty() or canonical.get("generator_fallback", false):
		return false
	for field in ["world_seed", "generator_version", "level_index", "level_id", "map_id", "seed",
			"generator_attempt", "map_width", "map_height", "terrain_rows", "blocked_cells", "robot_pos",
			"facilities", "wastes"]:
		if cfg.get(field) != canonical.get(field):
			return false
	return true


## 星球清单只借用当前区的生成事实。既不能预热整图，也不能挤掉等待过界的预览。
static func catalog_land(i: int, world_seed: int, scenery: bool,
		version := 0, world_size := Vector2i.ZERO) -> Dictionary:
	if is_global(version):
		var geo := geography(world_seed, version, world_size)
		if geo == null or i < 0 or i >= 20:
			return {}
		var center := geo.center_config(i + 1, scenery)
		return {"config": center, "plan": null} if not center.is_empty() else {}
	if (version != 0 and version != generator_version(world_seed)) or world_size != Vector2i.ZERO:
		return {}
	var list := load_level_list()
	if world_seed < 0 or world_seed > MAX_WORLD_SEED or i < 0 or i >= list.size():
		return {}
	var key := Vector3i(world_seed, generator_version(world_seed), i)
	if _levels.has(key):
		return {"config": _levels[key].duplicate(true), "plan": null}
	var entry: Dictionary = list[i]
	if entry.generated.is_empty():
		return {"config": _build_level_config(i, world_seed), "plan": null}
	var plan: RegionGenerator.RegionPlan
	var cfg: Dictionary
	if _pending_land.has(key):
		var pending: Dictionary = _pending_land[key]
		plan = pending.plan.copy()
		cfg = pending.config.duplicate(true)
	else:
		plan = RegionGenerator.plan(_generation_params(entry, world_seed), true)
		cfg = _build_level_config(i, world_seed, plan)
	if cfg.get("generator_fallback", false) or cfg.map_width != 64 or cfg.map_height != 64:
		# 未支持的布局保留整图校验；只展开已选结果，不能重掷盐。
		cfg.terrain_rows = plan.materialize().terrain_rows
		plan = null
	if scenery and not cfg.has("decorations"):
		_add_scenery(cfg, plan)
	return {"config": cfg, "plan": plan}


## 过界或选区提交后只消费已配对的私有候选；不从外部投影发布任何字段。
static func finish_land_entry(key: Vector3i, cfg: Dictionary) -> void:
	var pending: Dictionary = _pending_land.get(key, {})
	if not pending.is_empty() and pending.plan.matches_layout(cfg):
		_pending_land.erase(key)


## 仅供已确认可以静态预览的冷邻区。返回值不含完整地表和待绘制的景物。
static func preview_land(level_index: int, world_seed: int) -> Dictionary:
	if world_seed < 0 or world_seed > MAX_WORLD_SEED or level_index < 3 or level_index >= 20:
		return {}
	var key := Vector3i(world_seed, generator_version(world_seed), level_index)
	if _levels.has(key):
		return {}
	if not _pending_land.has(key):
		var list := load_level_list()
		if level_index >= list.size() or list[level_index].generated.is_empty():
			return {}
		var plan := RegionGenerator.plan(_generation_params(list[level_index], world_seed), true)
		var cfg := _build_level_config(level_index, world_seed, plan)
		if _pending_land.size() >= MAX_PENDING_LAND:
			_pending_land.erase(_pending_land.keys()[0])
		_pending_land[key] = {"plan": plan, "config": cfg}
	var pending: Dictionary = _pending_land[key]
	var projection: Dictionary = pending.config.duplicate()
	for name in ["landmarks", "decorations", "buildings"]:
		projection.erase(name)
	return {"plan": pending.plan.copy(), "config": projection.duplicate(true)}


## 首次绘制触发，仍用旧顺序和同一随机流。被淘汰的投影不能反写私有缓存。
static func preview_scenery(cfg: Dictionary, plan: RegionGenerator.RegionPlan) -> void:
	var key := Vector3i(cfg.world_seed, cfg.generator_version, cfg.level_index)
	var pending: Dictionary = _pending_land.get(key, {})
	if pending.is_empty():
		_add_scenery(cfg, plan)
		return
	if not pending.config.has("decorations"):
		_add_scenery(pending.config, pending.plan)
	_copy_scenery(cfg, pending.config)


static func _copy_scenery(target: Dictionary, source: Dictionary) -> void:
	for name in ["landmarks", "decorations", "buildings"]:
		target[name] = source[name].duplicate(true)


static func _generation_params(entry: Dictionary, world_seed: int, ids: Array = []) -> Dictionary:
	var gen: Dictionary = entry.generated
	var params: Dictionary = gen.duplicate(true)
	if world_seed != DEFAULT_WORLD_SEED:
		# 对每区独立混合原始配置的盐值，避免同一个随机流受访问次序影响。
		params.seed = ((world_seed ^ int(gen.seed)) * 1103515245 + 12345) & MAX_WORLD_SEED
		params.world_seed = world_seed
		params.grid = Vector2i(entry.grid_x, entry.grid_y)
	params["item_ids"] = params["waste_pool"] if params.has("waste_pool") else (ids if not ids.is_empty() else load_waste_defs().keys())
	return params


static func _generated_theme(cfg: Dictionary, entry: Dictionary, gen: Dictionary) -> void:
	cfg["biome"] = str(entry.get("biome", ""))
	cfg["decor_preset"] = str(entry.get("decor_preset", ""))
	cfg["slippery"] = bool(gen.get("slippery", false))
	cfg["ground_tint"] = entry.get("ground_tint", [1.0, 1.0, 1.0])
	cfg["ground_overlay"] = entry.get("ground_overlay", [1.0, 1.0, 1.0, 0.0])


static func _region_theme(cfg: Dictionary, entry: Dictionary) -> void:
	cfg["recovery_theme"] = str(entry.get("recovery_theme", "grass"))
	cfg["weather"] = str(entry.get("weather", "clear"))
	cfg["facility_tint"] = entry.get("facility_tint", [1.0, 1.0, 1.0])
	cfg["facility_sprite"] = str(entry.get("facility_sprite", ""))


## 驻机旧核没有留下显示差集时只补主题和布景，不重选盐或发布正式图。
static func land_visual(cfg: Dictionary, plan: RegionGenerator.RegionPlan) -> Dictionary:
	if not plan.matches_layout(cfg):
		return {}
	var list := load_level_list()
	var i := plan._level_key.z
	if i < 3 or i >= list.size() or list[i].generated.is_empty():
		return {}
	var entry: Dictionary = list[i]
	var copy := cfg.duplicate()
	_generated_theme(copy, entry, entry.generated)
	_region_theme(copy, entry)
	copy.terrain_legend = RegionGenerator._legend()
	copy.waste_defs = load_waste_defs()
	if not copy.has("decorations"):
		_add_scenery(copy, plan)
		if copy.landmarks != cfg.landmarks or copy.buildings != cfg.buildings:
			return {}
	return copy


static func _build_level_config(level_index: int, world_seed: int, preview: RegionGenerator.RegionPlan = null) -> Dictionary:
	var list := load_level_list()
	if list.is_empty():
		return load_test_map()
	var idx: int = clampi(level_index, 0, list.size() - 1)
	var entry: Dictionary = list[idx]

	var cfg: Dictionary
	var gen: Dictionary = entry.get("generated", {})
	if not gen.is_empty():
		var key := Vector3i(world_seed, generator_version(world_seed), level_index)
		var pending: Dictionary = _pending_land.get(key, {})
		if preview != null:
			preview._level_key = key
			cfg = _normalize_generated(preview.metadata())
		elif not pending.is_empty():
			_pending_land.erase(key)
			cfg = _normalize_generated(pending.plan.materialize())
		else:
			cfg = _normalize_generated(RegionGenerator.generate(_generation_params(entry, world_seed)))
		# 装饰方案按地形主题走，先把 biome 写进配置
		_generated_theme(cfg, entry, gen)
		if preview == null:
			if not pending.is_empty() and pending.config.has("decorations"):
				_copy_scenery(cfg, pending.config)
			else:
				_add_scenery(cfg)
	else:
		cfg = load_test_map(str(entry["map"]))
		_fixed_theme(cfg, entry)

	return _complete_level(cfg, entry, idx, world_seed, _level_tables())


static func _level_tables() -> Dictionary:
	return {"buff_defs": load_buff_defs(), "buff_config": load_buff_config(),
		"item_units": build_item_units(), "item_materials": load_item_materials(), "waste_defs": load_waste_defs()}


static func _complete_level(cfg: Dictionary, entry: Dictionary, idx: int, world_seed: int,
		tables: Dictionary) -> Dictionary:
	_region_theme(cfg, entry)
	cfg["buff_defs"] = tables.buff_defs
	cfg["buff_config"] = tables.buff_config
	cfg["world_seed"] = world_seed
	cfg["generator_version"] = generator_version(world_seed)
	cfg["level_id"] = int(entry["id"])
	cfg["level_name"] = str(entry["name"])
	cfg["level_index"] = idx
	cfg["item_units"] = tables.item_units
	cfg["item_materials"] = tables.item_materials
	cfg["waste_defs"] = tables.waste_defs
	return cfg


static func _fixed_theme(cfg: Dictionary, entry: Dictionary) -> void:
	cfg["ground_tint"] = entry.get("ground_tint", [1.0, 1.0, 1.0])
	cfg["ground_overlay"] = entry.get("ground_overlay", [1.0, 1.0, 1.0, 0.0])
	cfg["slippery"] = false


## 在会话建立时从官方目录捕获静态输入，切勿从可修改的预览、存档或 UI 反推。
## 三张手工图只存原始数据；程序区不预生成。方向变化时不读文件、不解析 JSON。
static func _arrival_inputs() -> Dictionary:
	var levels := load_level_list()
	var fixed := {}
	for entry in levels:
		if entry.generated.is_empty():
			fixed[entry.id] = _read_json(entry.map)
	return {"levels": levels, "fixed": fixed, "tables": _level_tables()}


static func _arrival_request(id: int, world_seed: int, inputs: Dictionary) -> Dictionary:
	if inputs.is_empty() or id < 1 or id > inputs.levels.size() or world_seed < 0 or world_seed > MAX_WORLD_SEED:
		return {}
	var entry: Dictionary = inputs.levels[id - 1].duplicate(true)
	if entry.id != id or inputs.tables.waste_defs.is_empty():
		return {}
	var tables: Dictionary = inputs.tables.duplicate(true)
	var request := {"entry": entry, "world_seed": world_seed, "tables": tables}
	if entry.generated.is_empty():
		if not inputs.fixed.has(id) or inputs.fixed[id].is_empty():
			return {}
		request.manual = inputs.fixed[id].duplicate(true)
	else:
		request.params = _generation_params(entry, world_seed, tables.waste_defs.keys())
	return request


## 和 catalog_land(..., true) 用同一个 plan、同一重试序列和装饰采样。
## 分页只决定读取顺序；面积、选中的盐、遮挡、原生物次序不由视口决定。
static func _arrival_layout(request: Dictionary) -> Dictionary:
	var entry: Dictionary = request.entry
	if request.has("manual"):
		var fixed := _fixed_map(request.manual, request.tables)
		_fixed_theme(fixed, entry)
		return _complete_level(fixed, entry, entry.id - 1, request.world_seed, request.tables)
	var plan := RegionGenerator.plan(request.params, true)
	var cfg := _normalize_generated(plan.metadata())
	if cfg.map_width != 64 or cfg.map_height != 64:
		return {}
	_generated_theme(cfg, entry, entry.generated)
	var rows := []
	for y in 8:
		var lines := ["", "", "", "", "", "", "", ""]
		for x in 8:
			var page := plan.page(Vector2i(x, y))
			if page.size() != 8:
				return {}
			for line in 8:
				lines[line] += page[line]
		rows.append_array(lines)
	cfg.terrain_rows = rows
	_add_scenery(cfg, null if cfg.get("generator_fallback", false) else plan)
	return _complete_level(cfg, entry, entry.id - 1, request.world_seed, request.tables)


## 货舱容量表：以 waste_defs 为唯一来源，地图文件里不再单独维护
static func build_item_units() -> Dictionary:
	var units: Dictionary = {}
	var defs := load_waste_defs()
	for item_id in defs:
		var d: Dictionary = defs[item_id]
		units[item_id] = int(d.get("capacity_unit", 1))
	return units


## 返回可直接传给 Simulation.setup() 的配置
static func load_test_map(path: String = MAP_PATH) -> Dictionary:
	return _fixed_map(_read_json(path), {"item_units": build_item_units(),
		"item_materials": load_item_materials(), "waste_defs": load_waste_defs()})


static func _fixed_map(data: Dictionary, tables: Dictionary) -> Dictionary:
	var wastes: Array = []
	for row in data.get("wastes", []):
		var p = row.get("pos", [0, 0])
		wastes.append({
			"id": str(row.get("id", "")),
			"item_id": str(row.get("item_id", "")),
			"pos": _to_vec2(p),
			"remaining": int(row.get("remaining", 1)),
		})

	var facilities: Array = []
	for row in data.get("facilities", []):
		var accepted: Dictionary = {}
		for item_id in row.get("accepted_items", {}).keys():
			accepted[item_id] = true
		facilities.append({
			"id": str(row.get("id", "")),
			"pos": _to_vec2(row.get("pos", [0, 0])),
			"input_limit": int(row.get("input_limit", 24)),
			"accepted_items": accepted,
		})

	return {
		"map_id": str(data.get("map_id", "test_map_64")),
		"seed": int(data.get("seed", 0)),
		"map_width": int(data.get("map_width", 64)),
		"map_height": int(data.get("map_height", 64)),
		"blocked_cells": data.get("blocked_cells", []),
		"cargo_capacity": int(data.get("cargo_capacity", 12)),
		"robot_pos": _to_vec2(data.get("robot_pos", [32, 32])),
		"robot_radius": float(data.get("robot_radius", 0.4)),
		"item_units": tables.item_units,
		"item_materials": tables.item_materials,
		"waste_defs": tables.waste_defs,
		"facilities": facilities,
		"wastes": wastes,
		"terrain_rows": data.get("terrain_rows", []),
		"terrain_legend": data.get("terrain_legend", {}),
		"landmarks": data.get("landmarks", []),
		"decorations": data.get("decorations", []),
	}


static func _to_vec2(v) -> Vector2:
	if v is Vector2:
		return v
	if v is Array and v.size() >= 2:
		return Vector2(float(v[0]), float(v[1]))
	return Vector2.ZERO


## 生成区域也要有地标与装饰，否则一眼空。
## 用种子做确定性摆放，同一块地每次进入看到的东西一致。
const SCENERY_LANDMARKS := [
	"landmarks/abandoned_pump_house.png",
	"landmarks/abandoned_hoist.png",
	"landmarks/wrecked_hauler.png",
	"landmarks/abandoned_watch_shelter.png",
	"landmarks/recovery_logging_shed.png",
	"landmarks/recovery_desert_awning.png",
]
const SCENERY_PROPS := [
	"props/basalt_rocks.png", "props/desert_boulder.png", "props/concrete_barrier.png",
	"props/fence_broken.png", "props/fence_panel.png", "props/drain_grate.png",
	"props/weathered_crates.png", "props/forest_stump.png", "props/dry_scrub.png",
	"props/yard_bollard.png", "props/ruin_broken_wall.png", "props/coast_buoy.png",
	"props/river_reeds.png", "props/meadow_reeds.png", "props/wetland_reedbed.png",
	"props/riverside_tree.png", "props/frontier_conifer.png", "props/cleared_sapling.png",
	"props/flower_strip.png", "props/meadow_flowers.png",
]

## 每个地形主题的装饰方案：树种、密度、摆法都不同，
## 这样"林间深处"是一片密林，"森林边缘"是北侧一排树、南侧开阔。
const DECOR_PRESETS := {
	# 每个主题：pool=小道具, count=数量, spacing=最小间距, mode=scatter/north_band
	# buildings/building_count/building_spacing/block_count=大型建筑与其街区
	"forest_deep": {
		"pool": ["props/frontier_conifer.png", "props/riverside_tree.png",
				 "props/forest_stump.png", "props/cleared_sapling.png",
				 "props/dry_scrub.png"],
		"count": 420, "mode": "scatter", "spacing": 1.15,
	},
	"forest_edge": {
		"pool": ["props/frontier_conifer.png", "props/riverside_tree.png",
				 "props/forest_stump.png", "props/meadow_flowers.png"],
		"count": 300, "mode": "north_band", "spacing": 1.25,
	},
	"reedmarsh": {
		"pool": ["props/river_reeds.png", "props/wetland_reedbed.png",
				 "props/meadow_reeds.png", "props/dry_scrub.png"],
		"count": 380, "mode": "scatter", "spacing": 1.15,
	},
	"wetland": {
		"pool": ["props/wetland_reedbed.png", "props/river_reeds.png",
				 "props/riverside_tree.png", "props/meadow_reeds.png"],
		"count": 220, "mode": "scatter", "spacing": 1.4,
	},
	"coast": {
		"pool": ["props/coast_buoy.png", "props/basalt_rocks.png",
				 "props/river_reeds.png", "props/desert_boulder.png"],
		"count": 65, "mode": "scatter", "spacing": 1.8,
	},
	"tidal": {
		"pool": ["props/basalt_rocks.png", "props/river_reeds.png",
				 "props/coast_buoy.png"],
		"count": 55, "mode": "scatter", "spacing": 1.8,
	},
	"desert": {
		"pool": ["props/desert_boulder.png", "props/basalt_rocks.png",
				 "props/dry_scrub.png", "props/forest_stump.png"],
		"count": 50, "mode": "scatter", "spacing": 2.0,
	},
	"drybed": {
		"pool": ["props/desert_boulder.png", "props/weathered_crates.png",
				 "props/basalt_rocks.png"],
		"count": 60, "mode": "scatter", "spacing": 1.8,
	},
	"saltflat": {
		"pool": ["props/basalt_rocks.png", "props/weathered_crates.png",
				 "props/concrete_barrier.png"],
		"count": 45, "mode": "scatter", "spacing": 2.0,
	},
	"river": {
		"pool": ["props/riverside_tree.png", "props/river_reeds.png",
				 "props/meadow_flowers.png", "props/frontier_conifer.png"],
		"count": 75, "mode": "scatter", "spacing": 1.6,
	},
	"hills": {
		"pool": ["props/basalt_rocks.png", "props/dry_scrub.png",
				 "props/forest_stump.png", "props/frontier_conifer.png"],
		"count": 70, "mode": "scatter", "spacing": 1.7,
	},
	"industrial": {
		"pool": ["props/concrete_barrier.png", "props/fence_panel.png",
				 "props/drain_grate.png", "props/weathered_crates.png",
				 "props/ruin_broken_wall.png", "props/yard_bollard.png"],
		"count": 85, "mode": "scatter", "spacing": 1.6,
		"buildings": ["industry/heavy_salvage_bay.png", "industry/alloy_foundry.png",
					   "industry/precision_parts_press.png", "industry/industrial_fabricator.png",
					   "industry/biomass_generator.png", "industry/renewable_refiner.png"],
		"building_count": 20, "building_spacing": 7.5, "block_count": 5,
	},
	"factory": {
		"pool": ["props/concrete_barrier.png", "props/fence_panel.png",
				 "props/drain_grate.png", "props/weathered_crates.png",
				 "props/ruin_broken_wall.png"],
		"count": 95, "mode": "scatter", "spacing": 1.5,
		"buildings": ["industry/assembly_press.png", "industry/fabrication_workbench.png",
					   "industry/material_sorter.png", "industry/module_assembly_lab.png",
					   "industry/industrial_fabricator.png"],
		"building_count": 22, "building_spacing": 7.0, "block_count": 5,
	},
	"dock": {
		"pool": ["props/weathered_crates.png", "props/yard_bollard.png",
				 "props/concrete_barrier.png", "props/fence_broken.png"],
		"count": 80, "mode": "scatter", "spacing": 1.6,
		"buildings": ["industry/logistics_storehouse.png", "industry/freight_transfer_hub.png",
					   "industry/heavy_salvage_bay.png"],
		"building_count": 14, "building_spacing": 8.5, "block_count": 4,
	},
	"snowforest": {
		"pool": ["flora/silver_birch_loose.png", "props/frontier_conifer.png",
				 "props/forest_stump.png", "flora/silver_birch_pack.png"],
		"count": 260, "mode": "scatter", "spacing": 1.35,
	},
	"snowridge": {
		"pool": ["props/basalt_rocks.png", "props/desert_boulder.png",
				 "props/forest_stump.png", "flora/silver_birch_loose.png"],
		"count": 150, "mode": "scatter", "spacing": 1.8,
	},
	"urban": {
		"pool": ["props/ruin_broken_wall.png", "props/concrete_barrier.png",
				 "props/fence_broken.png", "props/weathered_crates.png",
				 "props/drain_grate.png", "props/yard_bollard.png"],
		"count": 240, "mode": "scatter", "spacing": 1.3,
		"buildings": ["industry/logistics_storehouse.png", "industry/market_terminal.png",
					   "industry/habitat_nursery.png", "industry/freight_transfer_hub.png",
					   "industry/interstellar_trade_office.png", "industry/material_sorter.png",
					   "industry/industrial_fabricator.png", "industry/biomaterial_plant.png"],
		"building_count": 64, "building_spacing": 4.6, "block_count": 10, "blocks_around_base": true,
	},
	"greenhouse": {
		"pool": ["flora/silver_birch_loose.png", "props/meadow_flowers.png",
				 "props/flower_strip.png", "props/riverside_tree.png",
				 "props/cleared_sapling.png", "props/meadow_reeds.png"],
		"count": 180, "mode": "scatter", "spacing": 1.6,
		"buildings": ["industry/habitat_nursery.png", "industry/wildlife_release_station.png",
					   "industry/hydro_generator.png", "industry/solar_array.png"],
		"building_count": 10, "building_spacing": 10.0, "block_count": 3,
	},
}


static func _add_scenery(cfg: Dictionary, plan: RegionGenerator.RegionPlan = null) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(cfg.get("seed", 1)) * 31 + 7

	var blocked: Dictionary = {}
	for b in cfg.get("blocked_cells", []):
		blocked["%d:%d" % [int(b[0]), int(b[1])]] = true
	var width := int(cfg.get("map_width", 64))
	var height := int(cfg.get("map_height", 64))

	var facilities: Array = cfg.get("facilities", [])
	var base := Vector2(8.0, 27.0)
	if not facilities.is_empty():
		base = _to_vec2(facilities[0]["pos"])

	var biome := str(cfg.get("biome", ""))
	var preset_key := str(cfg.get("decor_preset", ""))
	if preset_key.is_empty():
		preset_key = biome
	var preset: Dictionary = DECOR_PRESETS.get(preset_key, DECOR_PRESETS["river"])
	var pool: Array = preset["pool"]
	var want: int = int(preset["count"])
	var mode := str(preset["mode"])
	var spacing: float = float(preset["spacing"])
	# 场景密度跟着主题走，生物群系不同、疏密也不同
	var landmark_count := 3 if biome in ["forest", "reedmarsh"] else 4

	var landmarks: Array = []
	var spots := [
		Vector2(width * 0.72, height * 0.22),
		Vector2(width * 0.24, height * 0.76),
		Vector2(width * 0.80, height * 0.70),
		Vector2(width * 0.55, height * 0.30),
	]
	for i in range(mini(landmark_count, spots.size())):
		var spot: Vector2 = spots[i]
		spot += Vector2(rng.randf_range(-2.0, 2.0), rng.randf_range(-2.0, 2.0))
		if blocked.has("%d:%d" % [int(spot.x), int(spot.y)]):
			continue
		landmarks.append({
			"sprite": SCENERY_LANDMARKS[(i + int(cfg.get("seed", 0))) % SCENERY_LANDMARKS.size()],
			"x": snappedf(spot.x, 0.01), "y": snappedf(spot.y, 0.01),
		})

	var decorations: Array = []
	var guard := 0
	while decorations.size() < want && guard < want * 60:
		guard += 1
		var x := 0.0
		var y := 0.0
		if mode == "north_band":
			# 森林边缘：树集中在地图北侧一条带，南侧留出空地
			x = rng.randf_range(2.0, float(width - 3))
			y = rng.randf_range(1.0, float(height) * 0.46)
		else:
			x = rng.randf_range(2.0, float(width - 3))
			y = rng.randf_range(2.0, float(height - 3))
		if blocked.has("%d:%d" % [int(x), int(y)]):
			continue
		if Vector2(x, y).distance_to(base) < 3.0:
			continue
		if _near_any(decorations, x, y, spacing):
			continue
		decorations.append({
			"sprite": pool[rng.randi_range(0, pool.size() - 1)],
			"x": snappedf(x, 0.01), "y": snappedf(y, 0.01),
		})

	# 硬地上摆工业杂物，让沥青区像"废弃厂区"而不是一块空地
	var clutter: int = 0
	var cguard := 0
	while clutter < 24 && cguard < 4000:
		cguard += 1
		var x2 := rng.randf_range(2.0, float(width - 3))
		var y2 := rng.randf_range(2.0, float(height - 3))
		var hard := plan.is_asphalt(int(x2), int(y2)) if plan != null else _tile_at(cfg, int(x2), int(y2)) == "#"
		if not hard:
			continue
		if Vector2(x2, y2).distance_to(base) < 2.5:
			continue
		if _near_any(decorations, x2, y2, 1.2):
			continue
		decorations.append({
			"sprite": ASPHALT_CLUTTER[rng.randi_range(0, ASPHALT_CLUTTER.size() - 1)],
			"x": snappedf(x2, 0.01), "y": snappedf(y2, 0.01),
		})
		clutter += 1

	# 建筑：城市与厂区靠它立住"这里有人造巨型结构"的印象。
	# 以 9 格间距落位，楼与楼之间自然形成街道。
	var buildings: Array = []
	var bpool: Array = preset.get("buildings", [])
	var bcount: int = int(preset.get("building_count", 0))
	if not bpool.is_empty() and bcount > 0:
		var bspace: float = float(preset.get("building_spacing", 9.0))
		var block_count: int = int(preset.get("block_count", 6))

		# 先选街区中心，再把楼堆在中心周围——均匀撒开的话，一屏只看得见一栋
		var blocks: Array = []
		var bguard0 := 0
		while blocks.size() < block_count && bguard0 < 600:
			bguard0 += 1
			var centre_v := Vector2.ZERO
			if bool(preset.get("blocks_around_base", false)):
				# 城市围绕出生点铺开：玩家一进图就站在街区里
				var ang: float = TAU * float(blocks.size()) / float(maxi(1, block_count))
				ang += rng.randf_range(-0.3, 0.3)
				centre_v = base + Vector2(cos(ang), sin(ang)) * rng.randf_range(6.0, 15.0)
			else:
				centre_v = Vector2(rng.randf_range(10.0, float(width - 11)),
					rng.randf_range(10.0, float(height - 11)))
			centre_v.x = clampf(centre_v.x, 6.0, float(width - 7))
			centre_v.y = clampf(centre_v.y, 8.0, float(height - 6))
			if centre_v.distance_to(base) < 6.0:
				continue
			if blocked.has("%d:%d" % [int(centre_v.x), int(centre_v.y)]):
				continue
			var too_near := false
			for other in blocks:
				if centre_v.distance_to(other) < 10.0:
					too_near = true
					break
			if too_near:
				continue
			blocks.append(centre_v)

		var bguard := 0
		while buildings.size() < bcount && bguard < bcount * 160:
			bguard += 1
			var pick_centre := Vector2(float(width) * 0.5, float(height) * 0.5)
			if not blocks.is_empty():
				pick_centre = blocks[buildings.size() % blocks.size()]
			var bx: float = clampf(pick_centre.x + rng.randf_range(-9.0, 9.0), 4.0, float(width - 6))
			var by: float = clampf(pick_centre.y + rng.randf_range(-8.0, 8.0), 6.0, float(height - 4))
			if blocked.has("%d:%d" % [int(bx), int(by)]):
				continue
			if Vector2(bx, by).distance_to(base) < 4.5:
				continue
			if _near_any(buildings, bx, by, bspace):
				continue
			buildings.append({
				"sprite": bpool[rng.randi_range(0, bpool.size() - 1)],
				"x": snappedf(bx, 0.01), "y": snappedf(by, 0.01),
			})

	cfg["landmarks"] = landmarks
	cfg["decorations"] = decorations
	cfg["buildings"] = buildings


const ASPHALT_CLUTTER := [
	"props/concrete_barrier.png",
	"props/drain_grate.png",
	"props/fence_broken.png",
	"props/fence_panel.png",
	"props/ruin_broken_wall.png",
	"props/weathered_crates.png",
	"props/yard_bollard.png",
	"equipment/assembly_manipulator.png",
	"equipment/pressure_valve.png",
	"equipment/industrial_power_unit.png",
	"equipment/scrap_lifter.png",
	"industry/purification_frame_horizontal.png",
]


static func _tile_at(cfg: Dictionary, x: int, y: int) -> String:
	var rows: Array = cfg.get("terrain_rows", [])
	if y < 0 || y >= rows.size():
		return ""
	var line := str(rows[y])
	if x < 0 || x >= line.length():
		return ""
	return line[x]


static func _near_any(rows: Array, x: float, y: float, dist: float) -> bool:
	for row in rows:
		var d: Dictionary = row
		if absf(float(d["x"]) - x) < dist && absf(float(d["y"]) - y) < dist:
			return true
	return false


## 生成器输出的是 JSON 形状（坐标是数组），转成运行时需要的 Vector2
static func _normalize_generated(cfg: Dictionary) -> Dictionary:
	var wastes: Array = []
	for row in cfg.get("wastes", []):
		var w: Dictionary = row
		wastes.append({
			"id": str(w.get("id", "")),
			"item_id": str(w.get("item_id", "")),
			"pos": _to_vec2(w.get("pos", [0, 0])),
			"remaining": int(w.get("remaining", 1)),
		})
	cfg["wastes"] = wastes

	var facilities: Array = []
	for row in cfg.get("facilities", []):
		var f: Dictionary = row
		facilities.append({
			"id": str(f.get("id", "")),
			"pos": _to_vec2(f.get("pos", [0, 0])),
			"input_limit": int(f.get("input_limit", 120)),
			"accepted_items": {},
		})
	cfg["facilities"] = facilities
	cfg["robot_pos"] = _to_vec2(cfg.get("robot_pos", [32, 32]))
	return cfg
