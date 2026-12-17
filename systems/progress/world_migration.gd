extends RefCounted

## 只读转换。调用前必须由 SaveCodec 按原版本还原候选世界、远区与各全局账本。
## 不打开文件，不生成地图，不把候选或输入容器的引用交给活动会话。
const LAST_LEGACY_SCHEMA := 41
const OPEN_SCHEMA := LAST_LEGACY_SCHEMA + 1
# 普通物流停发只扩展外层存储版本；开放世界的原格式仍是 42。
const DRAIN_SCHEMA := OPEN_SCHEMA + 1
# 大地图上实际在途的唯一机体账只在显式 v44 保存。
const SWEEPER_SCHEMA := DRAIN_SCHEMA + 1
# v45 only for an explicitly admitted exterior sweeper job, never the default.
const FIELD_SWEEPER_SCHEMA := SWEEPER_SCHEMA + 1
const FIELD_SWEEPER_PRIOR_PROTOCOL := 2
const FIELD_SWEEPER_PROTOCOL := 3
const CENTER_COUNT := 20
const LEGACY_EDGE := 64


## 旧版只有离开当前区才创建 regions 行；驻机、预览、线路端点均不是到访凭证。
## 兼容通行资格单独展开，不能把它用作到访数量、有效站址或新货运的凭证。
static func legacy(data: Dictionary, world: WorldState, regions: Dictionary) -> Dictionary:
	if world == null or not _integer(data.get("schema_version"), 3, LAST_LEGACY_SCHEMA):
		return {}
	if _has_profile_fields(data) or (data.get("water") is Dictionary and data.water.has("diving")):
		return {}
	var current := world.level_id
	if not _integer(data.get("level_id"), 1, CENTER_COUNT) or data.level_id != current \
			or data.get("map_id") != world.map_id or data.get("seed") != world.seed_value \
			or data.get("world_seed", ConfigLoader.DEFAULT_WORLD_SEED) != world.world_seed \
			or data.get("generator_version", 1) != world.generator_version or world.generator_version not in [1, 2]:
		return {}
	var first: bool = data.schema_version == 3
	# v3 无历史编号，不能将当前区域编号反推为额外快移许可。
	var unlocked := 0
	if not first:
		if not _integer(data.get("unlocked_level"), current, CENTER_COUNT) \
				or data.get("base_capacity") != world.base_capacity or data.get("cargo_capacity") != world.cargo_capacity:
			return {}
		unlocked = int(data.unlocked_level)
	var recorded = data.get("regions", {} if first else null)
	if not recorded is Dictionary or recorded.size() != regions.size() or (first and not recorded.is_empty()):
		return {}
	var visited := {current: true}
	for key in regions:
		var row = regions[key]
		var original = recorded.get(key)
		if not key is String or not row is Dictionary or not original is Dictionary \
				or _has_profile_fields(original) or not _integer(row.get("level_id"), 1, unlocked):
			return {}
		var id := int(row.level_id)
		if str(id) != key or id == current or original.get("level_id") != id \
				or original.get("map_id") != row.get("map_id") or original.get("seed") != row.get("seed") \
				or row.get("world_seed") != world.world_seed or row.get("generator_version") != world.generator_version:
			return {}
		visited[id] = true
	if not _sites_match(data, world, visited) or not wet_cargo(world, regions, false):
		return {}
	var waypoints := visited.duplicate()
	if not first:
		for id in range(1, unlocked + 1):
			waypoints[id] = true
	return {"visited": visited, "waypoints": waypoints, "unlocked": unlocked}


## 新结构只解析权威快照，不推导“最大已到访”。实际启用由 C/E 同步切换。
## 仅在支持的环形生成版本调用；尺寸是否获准由 ConfigLoader.geography 最终判断。
static func dimensions(data: Dictionary) -> Vector2i:
	var pair = data.get("world_size")
	if not pair is Array or pair.size() != 2 or not _integer(pair[0], 1, 2147483647) \
			or not _integer(pair[1], 1, 2147483647):
		return Vector2i.ZERO
	return Vector2i(int(pair[0]), int(pair[1]))


static func is_open_schema(value: Variant) -> bool:
	return _integer(value, OPEN_SCHEMA, FIELD_SWEEPER_SCHEMA)


## v42–44 在恢复设施、货车和星球前调用。data 为原根；pos 是同一机器人刚解析的坐标。
## geo 必须是当前生成器返回的实例，不能以默认地图代替失败的世界。
static func profile(data: Dictionary, pos: Vector2, geo: Variant = null) -> Dictionary:
	if not is_open_schema(data.get("schema_version")) \
			or not _integer(data.get("generator_version"), 1, ConfigLoader.CONTINUITY_GENERATOR_VERSION) or not pos.is_finite() \
			or not _integer(data.get("world_seed"), 0, ConfigLoader.MAX_WORLD_SEED) \
			or not _integer(data.get("level_id"), 1, CENTER_COUNT) or not data.get("regions") is Dictionary \
			or not data.get("water") is Dictionary or not data.water.get("diving") is bool:
		return {}
	var current := int(data.level_id)
	var globe := ConfigLoader.is_global(int(data.generator_version))
	if not _integer(data.get("unlocked_level"), 0, 0 if globe else CENTER_COUNT):
		return {}
	var unlocked := int(data.unlocked_level)
	var visited := _read_ids(data.get("visited"))
	var waypoints := _read_ids(data.get("waypoints"))
	if visited.is_empty() or waypoints.is_empty() or data.regions.size() >= CENTER_COUNT:
		return {}
	# 仅允许已离开的归属地行。后续 apply_region 仍需逐行还原种子、实体、地形与货物。
	for key in data.regions:
		var row = data.regions[key]
		if not key is String or not row is Dictionary or not _integer(row.get("level_id"), 1, CENTER_COUNT) \
				or str(int(row.level_id)) != key or row.level_id == current \
				or row.has("schema_version") or _has_profile_fields(row):
			return {}
	for id in visited:
		if id != current and not data.regions.has(str(id)):
			return {}
	var eligible := visited.duplicate()
	for id in range(1, unlocked + 1):
		eligible[id] = true
	if waypoints != eligible:
		return {}
	var result := {"visited": visited, "waypoints": waypoints, "unlocked": unlocked, "field_taken": {}}
	if not globe:
		# 老生成器仍是一地对应一份到访证据，站点和原先的负横坐标不移动。
		if geo != null or data.has("world_size") or data.has("field_taken") \
				or visited.size() != data.regions.size() + 1:
			return {}
		return result
	var size := dimensions(data)
	if not visited.has(1) or size == Vector2i.ZERO or not geo is RefCounted or geo.version != data.generator_version \
			or geo.world_seed != data.world_seed or geo.world_size != size or not geo.owns_position(current, pos):
		return {}
	# 当前所在地和已记录的归属地都可能只是路过的荒野，不等于抵达经济中心。
	if geo.in_center(current, pos) and not visited.has(current):
		return {}
	if not data.water.get("taken") is Array or not _visited_sites(data, visited):
		return {}
	if not _field_items(data, geo, result.field_taken):
		return {}
	return result


## 经过荒野可以写入经济区的原生快照，但不能凭该快照提前建站、投种或安装滤芯。
## 编号以外的坐标、库存与整套凭据仍须交给对应恢复器逐一核验。
static func _visited_sites(data: Dictionary, visited: Dictionary) -> bool:
	for field in ["refineries", "auxiliaries", "field_stations", "power", "harvesters", "remediation", "ecology"]:
		if not data.has(field):
			continue
		var ledger = data[field]
		if not ledger is Dictionary:
			return false
		var sites = ledger.get("plots" if field == "ecology" else "sites")
		if not sites is Dictionary or sites.size() > CENTER_COUNT + 1:
			return false
		for key in sites:
			if field == "ecology" and key == "west_water":
				continue
			if not key is String or key.length() > 2 or not key.is_valid_int() \
					or str(int(key)) != key or not visited.has(int(key)):
				return false
	return true


## JSON 整数可能被读取为浮点。拒绝乱序、重复、字符串数字、布尔和非有限值。
static func _read_ids(raw: Variant) -> Dictionary:
	if not raw is Array or raw.size() > CENTER_COUNT:
		return {}
	var ids := {}
	var previous := 0
	for value in raw:
		if not _integer(value, previous + 1, CENTER_COUNT):
			return {}
		previous = int(value)
		ids[previous] = true
	return ids


## 只记录已拾取的单件稳定 ID。物种、位置、归属和初始数量全部取自本星球的原生清单。
static func _field_items(data: Dictionary, geo: Variant, taken: Dictionary) -> bool:
	var ids = data.get("field_taken")
	if not ids is Array or ids.size() > geo.field_limit():
		return false
	var previous := ""
	for id in ids:
		if not id is String or id.length() > geo.MAX_FIELD_ID_LENGTH or not (previous < id):
			return false
		previous = id
	for id in ids:
		var owner := 0
		if geo.version == ConfigLoader.CONTINUITY_GENERATOR_VERSION:
			# 精确 ID → 紧凑原生索引；不为已经清完的几千件货逐个组装绘制字典。
			owner = geo.field_owner(id)
		else:
			var item: Dictionary = geo.field_item(id)
			if item.get("id") != id or item.get("remaining") != 1 or not _integer(item.get("owner"), 1, CENTER_COUNT):
				return false
			owner = int(item.owner)
		if owner < 1 or owner > CENTER_COUNT or (owner != data.level_id and not data.regions.has(str(owner))):
			return false
		taken[id] = true
	return true


static func _has_profile_fields(data: Dictionary) -> bool:
	return data.has("visited") or data.has("waypoints") or data.has("world_size") or data.has("field_taken")


## 水域还原器已按种子、装备和唯一原生 ID 核验 taken，艇已按目标核验载货。
## 站内 job 是 input 的预留，不再加一次。已拆解的原件允许不再出现在三个库存中。
static func wet_cargo(world: WorldState, regions: Dictionary, allow_travel: bool) -> bool:
	if world == null or world.water.world_seed != world.world_seed:
		return false
	var water := world.water
	var at_origin: bool = world.level_id == 1 and water.active
	if not water.taken.is_empty() and not at_origin:
		# 只接受已经核验的西岸原区，不凭一张预览图、旧快移权或当前位置补造来源。
		var home = regions.get("1")
		if not home is Dictionary or home.get("level_id") != 1 or home.get("map_id") != "level_1" \
				or home.get("world_seed") != world.world_seed or home.get("generator_version") != world.generator_version:
			return false
	var removed := {}
	for key in water.taken:
		var find = water.finds.get(key)
		if not find is Dictionary or find.get("id") != key or not WorldState.Water.GOODS.has(find.get("item_id")):
			return false
		var item: String = find.item_id
		removed[item] = int(removed.get(item, 0)) + 1
	var boat: Dictionary = world.skimmer.cargo()
	for id in WorldState.Water.GOODS:
		if world.cargo.has(id) and not allow_travel and not at_origin:
			return false
		var amount: int = world.cargo.get(id, 0) + water.station.input.get(id, 0) + boat.get(id, 0)
		if amount > int(removed.get(id, 0)):
			return false
	return true


## 普通场、仓和驻机在 apply_region 内按原坐标解码。全局站点另存在 sites，
## 必须仍落在原区域的原格；不根据编号给它重选一个“可用”位置。
static func _sites_match(data: Dictionary, world: WorldState, visited: Dictionary) -> bool:
	for field in ["refineries", "auxiliaries", "field_stations", "power"]:
		if not data.has(field):
			continue
		var ledger = data[field]
		if not ledger is Dictionary or not ledger.get("sites") is Dictionary:
			return false
		for key in ledger.sites:
			if not key is String or key.length() > 2 or not key.is_valid_int() \
					or str(int(key)) != key or not visited.has(int(key)):
				return false
			var id := int(key)
			var site = ledger.sites[key]
			if not site is Dictionary:
				return false
			var position: Vector2
			match field:
				"refineries":
					position = world.refineries.position_for(id)
				"auxiliaries":
					position = world.auxiliary.position_for(id)
				"field_stations":
					position = world.field_station.position_for(id)
				"power":
					position = world.power.position_for(id)
					# 老式附场机组没有独立锚点，不能根据当下处理场推测机位。
					if not site.has("solar_anchor"):
						if position != Vector2.INF:
							return false
						continue
					site = site.solar_anchor
			if not site is Dictionary or not _integer(site.get("x"), 0, LEGACY_EDGE - 1) \
					or not _integer(site.get("y"), 0, LEGACY_EDGE - 1) \
					or position != Vector2(site.x + 0.5, site.y + 0.5):
				return false
	return true


static func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and is_finite(float(value)) \
		and value >= low and value <= high and int(value) == value
