extends RefCounted

## G07 / G09。取货口与下中格心分离，落位、预览与重开共用整块投影。
## 与现有普通厂房一样只占建设格，不修改机队或玩家的通行图。
const RemoteLand := preload("res://systems/world/remote_land.gd")
const A := preload("res://data/automation_rules.gd")
const C := preload("res://data/collection_rules.gd")
const H := preload("res://data/biome_habitat_rules.gd")
const PLANT := Rect2(-2, -3, 4, 3)
const BENCH := Rect2(34.0 / 16, -60.0 / 16, 3, 36.0 / 16)
const STORE := Rect2(-1, -25.0 / 16, 2, 28.0 / 16)
const GATE := Vector2(3, 0)
const RETURN_POINT := Vector2(0, 1.2)
const SPAWN := Vector2(0.8, 0.8)
const HALF := Vector2(0.5, 0.5)
const DIRS := [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
static var _protected := {}


static func terrain(world) -> TestMap:
	# 设备与物流一律使用原图；不采用浮航或临时开放的跨界通路。
	var map := TestMap.new()
	map.setup(H.Roads.SIZE, H.Roads.SIZE, world.water._blocked)
	return map


static func port(pos: Vector2) -> Vector2:
	return pos + Vector2.DOWN


static func footprint(pos: Vector2) -> Rect2:
	return Rect2(pos - Vector2(1.5, 2.5), Vector2(3, 3))


static func _touches(site: Vector2, box: Rect2) -> bool:
	return footprint(site).intersects(box) or Rect2(port(site) - HALF, Vector2.ONE).intersects(box)


static func _near(site: Vector2, point: Vector2, margin: float) -> bool:
	return _touches(site, Rect2(point - Vector2.ONE * margin, Vector2.ONE * margin * 2.0))


static func clear_base(site: Vector2, base: Vector2) -> bool:
	return not _touches(site, Rect2(base + PLANT.position, PLANT.size)) \
		and not _touches(site, Rect2(base + BENCH.position, BENCH.size)) \
		and not _near(site, base + GATE, C.GATE_RANGE) and not _near(site, base + SPAWN, 0.4) \
		and not _near(site, base + RETURN_POINT, 0.4)


## 经营中心的两端仓口可以隔经线相邻。仅横向内收仓身，计费、收发均定位原口。
static func depot_footprint(pos: Vector2, global_world := false) -> Rect2:
	var box := Rect2(pos + STORE.position, STORE.size)
	if global_world:
		box.position.x = clampf(box.position.x, 0.0, H.Roads.SIZE - STORE.size.x)
	return box


static func clear_depot(site: Vector2, depot: Vector2, global_world := false) -> bool:
	return not _touches(site, depot_footprint(depot, global_world))


static func _land(world, map: TestMap, point: Vector2) -> bool:
	if not point.is_finite() or not map.can_stand(point, 0.4):
		return false
	var cell := Vector2i(point.floor())
	if cell.x < 1 or cell.x >= map.width - 1 or cell.y < 1 or cell.y >= map.height - 1 \
			or world.water.terrain(cell) != world.water.LAND or world.water.glyph_at(cell.x, cell.y) in ["~", "="]:
		return false
	for dir in DIRS:
		if world.water.open_land.has(cell + dir):
			return false
	return true


## 保护尚未引种的实际地形锚点；包括未来采收机和现场勘测。仅缓存可重建的静态几何，
## 不依赖远区是否有活动的生态对象，也不在每次拖动或询价时生成整张地图。
static func _habitat(world) -> Dictionary:
	var id := "%d:%d:%dx%d:%d" % [world.world_seed, world.generator_version, world.world_size.x,
			world.world_size.y, world.level_id]
	if not _protected.has(id):
		var cfg: Dictionary
		var features: Dictionary
		if world.water._remote_key.z >= 0:
			features = RemoteLand.habitat(world)
			cfg = {"map_id": world.map_id, "generator_version": world.generator_version, "seed": world.seed_value}
		else:
			cfg = ConfigLoader.load_level_config(world.level_id - 1, world.world_seed, world.generator_version, world.world_size)
			if cfg.get("level_id") != world.level_id:
				return {}
			features = H.profile(cfg)
		if features.is_empty():
			return {}
		var boxes := []
		for species in features.anchors:
			for cell in features.anchors[species]:
				boxes.append(Rect2(Vector2(cell), Vector2.ONE))
			if species == "fiber_grass":
				var origin := Vector2(features.anchors[species][0]) + HALF
				boxes.append(Rect2(origin - Vector2(23, 28) / 16, Vector2(46, 32) / 16))
		if _protected.size() >= 40:
			_protected.erase(_protected.keys()[0])
		_protected[id] = {"map_id": cfg.map_id, "generator": cfg.generator_version, "seed": cfg.seed, "boxes": boxes}
	var geo: Dictionary = _protected[id]
	if geo.map_id != world.map_id or geo.generator != world.generator_version or geo.seed != world.seed_value:
		return {}
	return geo


## 原景物用底部中心作锚点。按现有素材组的保守外包络排除，不读取纹理或显示分辨率。
static func _feature(item: Dictionary) -> Rect2:
	var file := str(item.get("sprite", "")).trim_prefix("assets/")
	var size := Vector2(1.5, 1.5)
	if file.begins_with("landmarks/"):
		size = Vector2(7, 5)
	elif file.begins_with("industry/"):
		size = Vector2(5.5, 4)
	elif file in ["props/riverside_footbridge.png", "props/coastal_shipwreck.png"]:
		size = Vector2(5.25, 2.5)
	elif file in ["props/riverside_tree.png", "props/frontier_conifer.png"]:
		size = Vector2(2.25, 2.5)
	elif file.begins_with("equipment/") or file in ["props/ruin_broken_wall.png",
			"props/fence_panel.png", "props/fence_broken.png", "props/desert_boulder.png"]:
		size = Vector2(3, 2)
	return Rect2(Vector2(item.x, item.y) - Vector2(size.x * 0.5, size.y), size)


static func _vacant(world, pos: Vector2, live: bool) -> bool:
	for item in world.site_features:
		if _touches(pos, _feature(item)):
			return false
	for waste in world.query_wastes_near(pos, 5.0):
		if _near(pos, waste.pos, 0.5):
			return false
	if not live:
		return true
	if _near(pos, world.robot.pos, world.robot.radius):
		return false
	for d in world.devices.values():
		if _near(pos, d.pos, 0.4):
			return false
	for pickup in world.pickups.values():
		if _near(pos, pickup.pos, 0.625):
			return false
	return true


## 生成图使用生成种子编号或兜底地名。不能根据 level_N 文件名判断能否施工。
static func supported(world, map: TestMap) -> bool:
	return world != null and map != null and map.width == H.Roads.SIZE and map.height == H.Roads.SIZE \
		and world.water.row_count() == map.height and world.facilities.size() == 1 and not _habitat(world).is_empty()


static func _validate_footprint(world, map: TestMap, pos: Vector2, live: bool) -> bool:
	if not pos.is_finite() or pos.floor() + HALF != pos or not supported(world, map) or not _land(world, map, port(pos)):
		return false
	var base: Vector2 = world.facilities.values()[0].pos
	if not clear_base(pos, base) or (world.water.active and _near(pos, world.water.SHORE, 2.0)):
		return false
	for d in world.logistics.depots:
		if not clear_depot(pos, d.pos, ConfigLoader.is_global(world.generator_version)):
			return false
	for y in range(-2, 1):
		for x in range(-1, 2):
			if not _land(world, map, pos + Vector2(x, y)):
				return false
	if not _vacant(world, pos, live):
		return false
	for box in _habitat(world).boxes:
		if _touches(pos, box):
			return false
	return not map.find_path(Vector2i(base), Vector2i(port(pos)), false).is_empty()


static func _clear_peer(site: Vector2, other: Vector2) -> bool:
	return not other.is_finite() or (not _touches(site, footprint(other)) \
		and not _touches(site, Rect2(port(other) - HALF, Vector2.ONE)))


## 太阳能板下留一格维护位。与现有三种独立场站共用占地校验，不引入货运口。
static func validate_solar(world, map: TestMap, pos: Vector2, live := true) -> bool:
	return _validate_footprint(world, map, pos, live) \
		and _clear_peer(pos, world.refineries.position_for(world.level_id)) \
		and _clear_peer(pos, world.auxiliary.position_for(world.level_id)) \
		and _clear_peer(pos, world.field_station.position_for(world.level_id))


static func validate(world, map: TestMap, pos: Vector2, live := true) -> bool:
	return _validate_footprint(world, map, pos, live) \
		and _clear_peer(pos, world.auxiliary.position_for(world.level_id)) \
		and _clear_peer(pos, world.field_station.position_for(world.level_id)) \
		and _clear_peer(pos, world.power.position_for(world.level_id))


static func validate_auxiliary(world, map: TestMap, pos: Vector2, live := true,
		refinery_pos := Vector2.INF) -> bool:
	if not _validate_footprint(world, map, pos, live):
		return false
	var other: Vector2 = refinery_pos if refinery_pos.is_finite() else world.refineries.position_for(world.level_id)
	return _clear_peer(pos, other) and _clear_peer(pos, world.field_station.position_for(world.level_id)) \
		and _clear_peer(pos, world.power.position_for(world.level_id))


static func validate_field(world, map: TestMap, pos: Vector2, live := true) -> bool:
	return _validate_footprint(world, map, pos, live) \
		and _clear_peer(pos, world.refineries.position_for(world.level_id)) \
		and _clear_peer(pos, world.auxiliary.position_for(world.level_id)) \
		and _clear_peer(pos, world.power.position_for(world.level_id))


## 只在同一片可站立陆地、无隔墙且够近时允许与实体辅台交互。
static func auxiliary_access(world, map: TestMap, site_pos: Vector2) -> bool:
	if world == null or map == null or world.robot.is_empty() or not site_pos.is_finite():
		return false
	var p: Vector2 = world.robot.pos
	var target := port(site_pos)
	if not p.is_finite() or p.distance_to(target) > 1.800004 or not _land(world, map, p) \
			or not _land(world, map, target) or not map.clear_segment(p, target):
		return false
	var samples := maxi(1, ceili(p.distance_to(target) * 8))
	for i in range(1, samples):
		var mid := p.lerp(target, float(i) / samples)
		if not _land(world, map, mid) or not map.can_stand(mid, world.robot.radius):
			return false
	return true


## 接入的是独立入仓口，既不借用也不重计普通场的连接。四邻格 BFS 保留起终点。
static func route(world, map: TestMap, pos: Vector2, index: int) -> Dictionary:
	if world == null or map == null or index < 0 or index >= world.logistics.depots.size() \
			or not validate(world, map, pos, false):
		return {}
	var depot: Dictionary = world.logistics.depots[index]
	if is_same(depot.get("draining"), true):
		return {}
	var origin := port(pos)
	var dest: Vector2 = depot.pos
	if not _land(world, map, dest) or dest.floor() + HALF != dest:
		return {}
	var path: Array = world.logistics.route_from(map, origin, dest)
	if path.size() < 2:
		return {}
	for p in path:
		if world.water.terrain(Vector2i(p)) != world.water.LAND:
			return {}
	var n := path.size() - 1
	return {"index": index, "from": origin, "to": dest, "path": path, "length": n,
		"price": n * A.PRICE_PER_CELL, "ticks": n * A.TICKS_PER_CELL}
