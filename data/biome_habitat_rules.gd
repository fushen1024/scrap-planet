extends RefCounted

## G09 / 06.1 v1。只从已生成地图取样，不更动种群、设备等级、地形或主随机流。
## 物种与种价沿用 field_art_data 的现有资源；动物沿用两岸同一引种价。工业区待独立治理。
const VERSION := 1
const Roads := preload("res://systems/world/region_roads.gd")
const TICKS := preload("res://data/collection_rules.gd").STEPS_PER_SECOND
const DIRS := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
const DRY := [".", ",", "u", "~", "="]
const PROFILES := {
	"meadow": ["fiber_grass", "starflower", "meadow_butterfly"],
	"dry": ["dune_grass", "oilpod_shrub", "dune_lizard"],
	"forest": ["copper_pine", "silver_birch", "forest_squirrel"],
	"marsh": ["river_reed", "floating_leaf", "river_frog"],
	"coast": ["coastal_kelp", "shore_crab"],
	"industrial": [],
	"west_water": ["coastal_kelp", "floating_leaf", "reef_fish"],
}
const TYPES := {
	"fiber_grass": {"name": "纤维草", "price": 8, "action": "plant", "quality": 5000,
		"limit": 12, "period": 30 * TICKS, "goal": 6},
	"starflower": {"name": "星点花", "price": 10, "action": "plant", "quality": 6500,
		"limit": 8, "period": 60 * TICKS, "goal": 4},
	"meadow_butterfly": {"name": "草地蝴蝶", "price": 12, "action": "release", "quality": 9000,
		"limit": 6, "period": 90 * TICKS, "goal": 4},
	"dune_grass": {"name": "沙生麦草", "price": 9, "action": "plant", "quality": 5000,
		"limit": 12, "period": 30 * TICKS, "goal": 6},
	"oilpod_shrub": {"name": "油荚灌木", "price": 14, "action": "plant", "quality": 6500,
		"limit": 8, "period": 60 * TICKS, "goal": 4},
	"dune_lizard": {"name": "荒漠蜥蜴", "price": 12, "action": "release", "quality": 9000,
		"limit": 6, "period": 90 * TICKS, "goal": 4},
	"copper_pine": {"name": "铜枝松", "price": 22, "action": "plant", "quality": 5000,
		"limit": 12, "period": 30 * TICKS, "goal": 6},
	"silver_birch": {"name": "银皮桦", "price": 20, "action": "plant", "quality": 6500,
		"limit": 8, "period": 60 * TICKS, "goal": 4},
	"forest_squirrel": {"name": "林地松鼠", "price": 12, "action": "release", "quality": 9000,
		"limit": 6, "period": 90 * TICKS, "goal": 4},
	"river_reed": {"name": "河岸芦苇", "price": 12, "action": "plant", "quality": 5000,
		"limit": 12, "period": 30 * TICKS, "goal": 6},
	"floating_leaf": {"name": "浮叶草", "price": 16, "action": "plant", "quality": 6500,
		"limit": 8, "period": 60 * TICKS, "goal": 4},
	"river_frog": {"name": "河岸蛙", "price": 12, "action": "release", "quality": 9000,
		"limit": 6, "period": 90 * TICKS, "goal": 4},
	"coastal_kelp": {"name": "近海海藻", "price": 24, "action": "plant", "quality": 5000,
		"limit": 12, "period": 30 * TICKS, "goal": 6},
	"shore_crab": {"name": "岸蟹", "price": 12, "action": "release", "quality": 9000,
		"limit": 6, "period": 90 * TICKS, "goal": 4},
	"reef_fish": {"name": "礁区小鱼", "price": 12, "action": "release", "quality": 9000,
		"limit": 6, "period": 90 * TICKS, "goal": 4},
}

const PREFERRED := {
	"river": "meadow", "greenhouse": "meadow",
	"drybed": "dry", "desert": "dry", "hills": "dry", "saltflat": "dry",
	"snowforest": "forest", "snowridge": "forest", "forest": "forest",
	"wetland": "marsh", "reedmarsh": "marsh", "coast": "coast", "tidal": "coast",
	"industrial": "industrial", "factory": "industrial", "dock": "industrial", "urban": "industrial",
}
const SUBSTRATES := {
	"meadow": ["grass", "grass", "grass"], "forest": ["grass", "grass", "grass"],
	"dry": ["dry", "dry", "dry"], "marsh": ["bank", "water", "bank"],
	"coast": ["water", "bank"], "industrial": [], "west_water": ["sea", "lake", "deep"],
}


## 每个物种按种群上限保留不同格，不够时整组拒绝。种群数量变化不改变既有落点。
static func _build(name: String, pools: Dictionary, salt: int) -> Dictionary:
	var species: Array = PROFILES[name]
	var demand := {}
	var traits := {}
	for key in pools:
		traits[key] = pools[key].size()
	for i in species.size():
		var bed: String = SUBSTRATES[name][i]
		demand[bed] = demand.get(bed, 0) + TYPES[species[i]].limit
		if demand[bed] > traits.get(bed, 0):
			return {}
	var anchors := {}
	var rng := RandomNumberGenerator.new()
	rng.seed = salt
	for i in species.size():
		var id: String = species[i]
		var pool: Array = pools[SUBSTRATES[name][i]]
		var points: Array[Vector2i] = []
		for j in TYPES[id].limit:
			# 地图按从出生点向外的顺序扫描，优先使用附近的一组可用格。
			var at := rng.randi_range(0, mini(pool.size(), 80) - 1)
			points.append(pool.pop_at(at))
		anchors[id] = points
	return {"version": VERSION, "profile": name, "species": species.duplicate(), "anchors": anchors,
		"traits": traits, "industrial_pending": name == "industrial"}


static func _covered(cfg: Dictionary) -> Dictionary:
	var result := {}
	for item in cfg.wastes:
		result[Vector2i(item.pos)] = true
	for group in ["landmarks", "buildings", "decorations"]:
		for item in cfg.get(group, []):
			result[Vector2i(int(item.x), int(item.y))] = true
	for f in cfg.facilities:
		var base := Vector2i(f.pos)
		for y in range(-4, 2):
			for x in range(-2, 6):
				result[base + Vector2i(x, y)] = true
	return result


static func _blocked(cfg: Dictionary) -> Dictionary:
	var blocked := {}
	for item in cfg.blocked_cells:
		blocked[Vector2i(int(item[0]), int(item[1]))] = true
	return blocked


## 只在真实内陆扫描。外圈 w 是老地图碰撞框，不是水源；边界过渡也不能凭空造出可种草地。
## 从机器人出生格四连通洪泛，巨石、孤岛及原生水面不作旱地。水草仅使用可达岸边的浅水。
static func _survey(cfg: Dictionary, plan: RegionGenerator.RegionPlan = null) -> Dictionary:
	var raw: Array = cfg.get("terrain_rows", [])
	var rows := raw.duplicate()
	var patches := {}
	# 全球版的中心行已经由地理层按真实接边重建，不再应用旧路网叠边。
	if not ConfigLoader.is_global(cfg.generator_version):
		var edges := Roads.exits_for(cfg.level_id, cfg.world_seed)
		Roads.Border.apply(cfg, rows, edges, {}, {}, {}, patches if plan != null else null)
	var blocked := _blocked(cfg)
	# 只查内圈。过渡带不替换内陆水格；巨石即使盖在水上也不是水草床。
	var wet := {}
	if plan != null:
		for p: Vector2i in blocked:
			if plan.is_water(p.x, p.y):
				wet[p] = true
	var used := _covered(cfg)
	var inside := Rect2i(1, 1, cfg.map_width - 2, cfg.map_height - 2)
	var start := Vector2i(cfg.robot_pos)
	if not inside.has_point(start) or blocked.has(start) or (plan == null and rows[start.y][start.x] == "w"):
		return {}
	var queue: Array[Vector2i] = [start]
	var visited := {start: true}
	var water := {}
	var pools := {"grass": [], "dry": [], "bank": [], "water": []}
	var next := 0
	while next < queue.size():
		var cell := queue[next]
		next += 1
		var bank := false
		for dir: Vector2i in DIRS:
			var p := cell + dir
			if not inside.has_point(p):
				continue
			if (wet.has(p) if plan != null else rows[p.y][p.x] == "w"):
				bank = true
				if not used.has(p):
					water[p] = true
			elif not blocked.has(p) and not visited.has(p):
				visited[p] = true
				queue.append(p)
		if used.has(cell):
			continue
		var source: String = plan.substrate(cell.x, cell.y) if plan != null else raw[cell.y][cell.x]
		var glyph := source
		if plan == null:
			glyph = rows[cell.y][cell.x]
		elif source in ["g", "."]:
			glyph = patches.get(cell, source)
		if glyph == "g" and source == "g":
			pools.grass.append(cell)
		elif glyph in DRY and source in DRY:
			pools.dry.append(cell)
		if bank and (glyph == "g" or glyph in DRY):
			pools.bank.append(cell)
	pools.water = water.keys()
	return pools


## 传入完整配置；仅星球清单可使用带匹配生成计划的冷区配置。适配按地图原生环境，不按玩家访问顺序或解锁状态。
static func profile(cfg: Dictionary, plan: RegionGenerator.RegionPlan = null) -> Dictionary:
	var list := ConfigLoader.load_level_list()
	var level = cfg.get("level_id")
	var seed_value = cfg.get("world_seed")
	if not level is int or level < 1 or level > list.size() or not seed_value is int \
			or seed_value < 0 or seed_value > ConfigLoader.MAX_WORLD_SEED:
		return {}
	if ConfigLoader.is_global(cfg.get("generator_version")):
		if plan != null or not cfg.get("world_size") is Vector2i:
			return {}
		var geo := ConfigLoader.geography(seed_value, cfg.generator_version, cfg.world_size)
		if geo == null or cfg.get("world_origin") != geo.anchor(level):
			return {}
	elif cfg.get("generator_version") != ConfigLoader.generator_version(seed_value):
		return {}
	return _profile_for_entry(cfg, list[level - 1], plan)


## 纯数据段。预取只使用加载器交付的官方地理配置副本和匹配目录项；
## 不从工作线程查询世界或静态缓存。旧地形仍由 profile 在主线程调用。
static func _profile_for_entry(cfg: Dictionary, entry: Dictionary,
		plan: RegionGenerator.RegionPlan = null) -> Dictionary:
	var level = cfg.get("level_id")
	var native: String = PREFERRED.get(entry.biome, "")
	if native.is_empty() or entry.id != level or not cfg.get("seed") is int or not cfg.get("map_id") is String:
		return {}
	if entry.generated.is_empty():
		if cfg.map_id != entry.map.get_file().get_basename():
			return {}
	elif cfg.map_id not in ["gen_%d" % cfg.seed, "fallback"]:
		return {}
	if cfg.get("map_width") != Roads.SIZE or cfg.get("map_height") != Roads.SIZE \
			or not cfg.get("blocked_cells") is Array or not cfg.get("robot_pos") is Vector2 \
			or not cfg.get("facilities") is Array or not cfg.get("wastes") is Array:
		return {}
	if plan == null:
		if not cfg.get("terrain_rows") is Array or cfg.terrain_rows.size() != Roads.SIZE:
			return {}
		for line in cfg.terrain_rows:
			if not line is String or line.length() != Roads.SIZE:
				return {}
	elif cfg.has("terrain_rows") or entry.generated.is_empty() or cfg.get("level_index") != level - 1 \
			or not cfg.get("landmarks") is Array or not cfg.get("decorations") is Array \
			or not cfg.get("buildings") is Array or not plan.matches_layout(cfg):
		return {}
	var pools := _survey(cfg, plan)
	if pools.is_empty():
		return {}
	var options := [native]
	# 保底图可能只有沙砾。按真实底物确定替代群落；没有合法群落时不伪造达标。
	if native != "industrial" and entry.biome != "river":
		for alternative in ["meadow", "dry"]:
			if alternative not in options:
				options.append(alternative)
	for option in options:
		var result := _build(option, pools, cfg.seed)
		if not result.is_empty():
			result.biome = entry.biome
			result.fallback = option != native
			return result
	return {}


static func traits(cfg: Dictionary) -> Dictionary:
	return profile(cfg).get("traits", {})


## 不修改实际装备。分别检查浮航和潜水能够从现有水站到达的格，不能把隔礁孤水算入。
static func _wet_walk(water, blocked: Dictionary, tier: int) -> Array[Vector2i]:
	var start := Vector2i(water.station.pos)
	var queue: Array[Vector2i] = [start]
	var seen := {start: true}
	var next := 0
	var cells: Array[Vector2i] = []
	while next < queue.size():
		var cell := queue[next]
		next += 1
		if cell.x < 0 and water.skimmer_depth(cell) == tier:
			cells.append(cell)
		for dir: Vector2i in DIRS:
			var p := cell + dir
			if seen.has(p) or p.x < -water.WIDTH or p.x > start.x or p.y < 0 or p.y >= water.rows.size():
				continue
			seen[p] = true
			# 西水按原生层取样，不让可行走的滩地或新世界外海连通两片孤水。
			var depth: int = water.skimmer_depth(p) if p.x <= 0 else water.terrain(p)
			if depth not in [water.LAND, water.SURFACE, water.DEEP] or depth > tier:
				continue
			if depth == water.LAND and blocked.has(p) and not water.open_land.has(p):
				continue
			queue.append(p)
	return cells


## 主线程的西水原生群落。只缓存已成功取样的锚点，不持有世界、存档或水站。
## 重进 01 时避免再按两种装备各洪泛一遍；品质、清理、引种和收获仍逐步计算。
const WEST_LIMIT := 3
static var _west_native := {}


static func _west_inputs(world, blocked: Dictionary, excluded: Dictionary) -> Dictionary:
	var water = world.water
	if not ConfigLoader.is_global(world.generator_version) or not water._global or water.level_id != 1 \
			or not water.open_land.is_empty() or water.station.get("pos") != water.SHORE:
		return {}
	var geo := ConfigLoader.geography(world.world_seed, world.generator_version, world.world_size)
	if geo == null or geo != water.geo:
		return {}
	# 官方地理只允许 configure 一次，terrain 和 area 的地表由同一对象确定。
	# skimmer_depth 则直接读西水原图；不以长度、哈希或清理数量代替逐项相等。
	return {"geo": geo.get_instance_id(), "seed": world.world_seed, "size": world.world_size,
		"version": world.generator_version, "station": water.station.pos, "tiles": water.tiles.duplicate(),
		"blocked": blocked, "excluded": excluded}


static func west_water(world) -> Dictionary:
	if world == null or world.level_id != 1 or world.map_id != "level_1":
		return {}
	var water = world.water
	if not water.active or water.world_seed != world.world_seed or water.rows.size() != Roads.SIZE \
			or water.tiles.size() != (water.WIDTH + 1) * water.rows.size():
		return {}
	var cfg := ConfigLoader.load_level_config(0, world.world_seed, world.generator_version, world.world_size)
	if cfg.is_empty():
		return {}
	var blocked := _blocked(cfg)
	var except := {}
	for find in water.finds.values():
		except[Vector2i(find.position.floor())] = true
	var inputs := _west_inputs(world, blocked, except)
	if not inputs.is_empty():
		var prior: Dictionary = _west_native.get(inputs.geo, {})
		if prior.get("inputs") == inputs:
			return prior.anchors.duplicate(true)
	var pools := {"sea": [], "lake": [], "deep": []}
	for cell in _wet_walk(water, blocked, water.SURFACE):
		if not except.has(cell):
			match water.area(Vector2(cell) + Vector2.ONE * 0.5):
				"近海": pools.sea.append(cell)
				"镜湖": pools.lake.append(cell)
	for cell in _wet_walk(water, blocked, water.DEEP):
		if not except.has(cell):
			pools.deep.append(cell)
	var result := _build("west_water", pools, world.world_seed)
	if not result.is_empty():
		result.biome = "west_water"
		result.fallback = false
		if not inputs.is_empty():
			_west_native.erase(inputs.geo)
			if _west_native.size() >= WEST_LIMIT:
				_west_native.erase(_west_native.keys()[0])
			_west_native[inputs.geo] = {"inputs": inputs, "anchors": result.duplicate(true)}
	return result
