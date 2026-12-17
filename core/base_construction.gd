extends RefCounted

## 只改变已有普通处理场的坐标。地形及机队、原生废品的可达集合始终不变。
const A := preload("res://data/automation_rules.gd")
const Rules := preload("res://data/collection_rules.gd")
# 新旧场仓双向复核同一套世界格锚点；不依赖纹理。
const Sites := preload("res://core/refinery_sites.gd")
const GATE := Sites.GATE
const RETURN_POINT := Sites.RETURN_POINT
const SPAWN := Sites.SPAWN
const PLANT := Sites.PLANT
const BENCH := Sites.BENCH
const STORE := Sites.STORE


static func _at(shape: Rect2, origin: Vector2) -> Rect2:
	return Rect2(origin + shape.position, shape.size)


static func _land(world, map: TestMap, pos: Vector2) -> bool:
	# 设备和物流只走原图；保护跨区落脚格，不因玩家有水上模块而放宽。
	if not pos.is_finite() or not map.can_stand(pos, 0.4):
		return false
	var cell := Vector2i(pos.floor())
	if world.water.terrain(cell) != world.water.LAND:
		return false
	for dir in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		if world.water.open_land.has(cell + dir):
			return false
	return true


static func depot_footprint(pos: Vector2, global_world := false) -> Rect2:
	return Sites.depot_footprint(pos, global_world)


static func depot_clear_of_base(pos: Vector2, base: Vector2, global_world := false) -> bool:
	var store := depot_footprint(pos, global_world)
	return pos.distance_to(base) >= 2.0 and pos.distance_to(base + GATE) >= 1.5 \
		and not store.intersects(_at(PLANT, base)) and not store.intersects(_at(BENCH, base))


static func valid_depot_site(world, map: TestMap, pos: Vector2) -> bool:
	if world.facilities.is_empty() or not _land(world, map, pos):
		return false
	var refinery: Vector2 = world.refineries.position_for(world.level_id)
	var auxiliary: Vector2 = world.auxiliary.position_for(world.level_id)
	var station: Vector2 = world.field_station.position_for(world.level_id)
	var solar: Vector2 = world.power.position_for(world.level_id)
	var global_world: bool = ConfigLoader.is_global(world.generator_version)
	if (solar.is_finite() and not Sites.clear_depot(solar, pos, global_world)) \
			or (refinery.is_finite() and not Sites.clear_depot(refinery, pos, global_world)) \
			or (auxiliary.is_finite() and not Sites.clear_depot(auxiliary, pos, global_world)) \
			or (station.is_finite() and not Sites.clear_depot(station, pos, global_world)):
		return false
	if not depot_clear_of_base(pos, world.facilities.values()[0].pos, global_world):
		return false
	if world.water.active and pos.distance_to(world.water.SHORE) < 2.0:
		return false
	var store := depot_footprint(pos, global_world)
	if global_world:
		# 横向内收后仍须整座落在经营中心的真实陆地，不借邻区水面或地表外的空间。
		for y in range(floori(store.position.y), ceili(store.end.y)):
			for x in range(floori(store.position.x), ceili(store.end.x)):
				if not _land(world, map, Vector2(x + 0.5, y + 0.5)):
					return false
		for waste in world.query_wastes_near(pos, 3.0):
			if store.grow(0.5).has_point(waste.pos):
				return false
	var footprint := store.grow(0.5)
	for item in world.site_features:
		if footprint.has_point(Vector2(item.x, item.y)):
			return false
	return true


static func _occupied(base: Vector2, point: Vector2) -> bool:
	var offset := point - base
	return offset.length() < 0.9 or offset.distance_to(GATE) <= Rules.GATE_RANGE \
		or PLANT.grow(0.4).has_point(offset) or BENCH.grow(0.4).has_point(offset)


static func _clear_now(world, pos: Vector2) -> bool:
	if _occupied(pos, world.robot.pos):
		return false
	for device in world.devices.values():
		if _occupied(pos, device.pos):
			return false
	# 半径覆盖最远的制造台外角及余量，随后按各自占位精查。
	for waste in world.query_wastes_near(pos, 7.0):
		if _occupied(pos, waste.pos):
			return false
	return true


## 读档时以初始场址为连通锚点。只校验静态布局，不因机器人或设备走回场边拒绝存档。
static func validate_site(world, map: TestMap, pos: Vector2, live := true) -> bool:
	if world.facilities.size() != 1 or not _land(world, map, pos) or pos.floor() + Vector2.ONE * 0.5 != pos:
		return false
	var refinery: Vector2 = world.refineries.position_for(world.level_id)
	var auxiliary: Vector2 = world.auxiliary.position_for(world.level_id)
	var station: Vector2 = world.field_station.position_for(world.level_id)
	var solar: Vector2 = world.power.position_for(world.level_id)
	if (solar.is_finite() and not Sites.clear_base(solar, pos)) \
			or (refinery.is_finite() and not Sites.clear_base(refinery, pos)) \
			or (auxiliary.is_finite() and not Sites.clear_base(auxiliary, pos)) \
			or (station.is_finite() and not Sites.clear_base(station, pos)):
		return false
	var old: Vector2 = world.facilities.values()[0].pos
	if live and (pos == old or pos.distance_to(old + GATE) < 1.5 or not _clear_now(world, pos)):
		return false
	for d in world.logistics.depots:
		if not depot_clear_of_base(d.pos, pos, ConfigLoader.is_global(world.generator_version)):
			return false
	if world.water.active and (_occupied(pos, world.water.SHORE) or pos.distance_to(world.water.SHORE) < 3.5):
		return false
	for item in world.site_features:
		if _occupied(pos, Vector2(item.x, item.y)):
			return false
	# 逐格检查完整投影，不可只检查四角而遗漏中间的巨石或窄河。
	for shape in [PLANT, BENCH]:
		var box := _at(shape, pos)
		for y in range(floori(box.position.y), ceili(box.end.y)):
			for x in range(floori(box.position.x), ceili(box.end.x)):
				if not _land(world, map, Vector2(x + 0.5, y + 0.5)):
					return false
	# 新闸口、强制返航和默认造机偏移均需保留陆地，不能只验证场址本身。
	for offset in [Vector2.RIGHT, Vector2(2, 0), GATE, RETURN_POINT, SPAWN]:
		if not _land(world, map, pos + offset):
			return false
	return pos == old or not map.find_path(Vector2i(old), Vector2i(pos), false).is_empty()


static func _busy(world) -> bool:
	if world.ports.bound_normal(world.level_id) or world.auxiliary.bound(world.level_id) \
			or world.field_station.bound(world.level_id):
		return true
	for d in world.logistics.depots:
		# 即使末包已结清，明确断线或取消停发前也不重铺这条普通线。
		if is_same(d.get("draining"), true) or d.remaining > 0 or d.blocked or not d.packet.is_empty():
			return true
	return false


static func quote(world, map: TestMap, position: Vector2) -> Dictionary:
	if _busy(world) or not validate_site(world, map, position):
		return {}
	var routes := []
	var total := 0
	for i in world.logistics.depots.size():
		var d: Dictionary = world.logistics.depots[i]
		if not d.connected:
			continue
		var path: Array = world.logistics.route_from(map, position, d.pos)
		if path.is_empty():
			return {}
		var price := (path.size() - 1) * A.PRICE_PER_CELL
		total += price
		routes.append({"index": i, "price": price, "path": path})
	return world.logistics.seal_layout(world, {"world_seed": world.world_seed, "level_id": world.level_id,
		"target": "facility", "index": 0, "from": world.facilities.values()[0].pos,
		"position": position, "price": total, "routes": routes})


static func move_facility(world, map: TestMap, payload: Dictionary) -> StringName:
	if not payload.get("position") is Vector2 or not payload.get("price") is int \
			or not payload.get("index") is int or not payload.get("routes") is Array \
			or not payload.get("level_id") is int or not payload.get("world_seed") is int:
		return &"invalid_payload"
	if _busy(world):
		return &"depot_busy"
	var offer := quote(world, map, payload.position)
	if offer.is_empty():
		return &"invalid_placement"
	if offer != payload:
		return &"quote_changed"
	if world.industry.coins < offer.price:
		return &"insufficient_coins"
	# 只提交新算出的路径，绝不保存调用方可改写的报价数组。
	world.industry.coins -= offer.price
	world.facilities.values()[0].pos = offer.position
	world.logistics.rebase(offer.routes)
	return &""
