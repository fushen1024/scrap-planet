extends RefCounted

## 每条单向线从本区普通场向物流仓输送。物流仓接入工坊库存，每线最多一包在途。
const A := preload("res://data/automation_rules.gd")
const R := preload("res://data/industry_rules.gd")
const Construction := preload("res://core/base_construction.gd")
const NativeMap := preload("res://systems/world/test_map.gd")
const DRAIN_SCHEMA := 43
var depots := []


## 一次还原中的同源无平滑最短路。地图、起点和候选终点来自此次已验证的
## 地区；落位/路线次序不来自存档。本局部索引不生存到下一次 restore。
class RestoreRoutes extends RefCounted:
	const SIDE := 64
	const AREA := SIDE * SIDE
	var origin: Vector2
	var map_id: int
	var goals := {}
	var parents := PackedInt32Array()

	func applies(map: TestMap, start: Vector2, to: Vector2) -> bool:
		var cell := Vector2i(to)
		return map.get_instance_id() == map_id and start == origin \
				and Rect2i(0, 0, SIDE, SIDE).has_point(cell) and goals.has(_index(cell))

	func route(map: TestMap, to: Vector2) -> Array:
		if parents.is_empty():
			_search(map)
		var cell := _index(Vector2i(to))
		if parents[cell] < 0:
			return []
		var points := []
		var start := _index(Vector2i(origin))
		while cell != start:
			points.append(Vector2(cell & (SIDE - 1), cell >> 6) + Vector2.ONE * 0.5)
			cell = parents[cell]
		points.append(origin)
		points.reverse()
		return points

	static func _index(cell: Vector2i) -> int:
		return cell.y * SIDE + cell.x

	func _search(map: TestMap) -> void:
		parents.resize(AREA)
		parents.fill(-1)
		var queue := PackedInt32Array()
		queue.resize(AREA)
		var start := _index(Vector2i(origin))
		parents[start] = start
		queue[0] = start
		var front := 0
		var tail := 1
		var remaining := goals.duplicate()
		while front < tail and not remaining.is_empty():
			var at := queue[front]
			front += 1
			var x := at & (SIDE - 1)
			# 必须与 TestMap.find_path 的首遇父节点顺序相同：右、左、下、上。
			var adjacent := [at + 1 if x < SIDE - 1 else -1, at - 1 if x > 0 else -1,
				at + SIDE if at < AREA - SIDE else -1, at - SIDE if at >= SIDE else -1]
			for next: int in adjacent:
				if next < 0 or parents[next] != -1:
					continue
				if map.is_cell_blocked(Vector2i(next & (SIDE - 1), next >> 6)):
					parents[next] = -2
					continue
				parents[next] = at
				queue[tail] = next
				tail += 1
				remaining.erase(next)

# Freight 在当步先取得真实仓位；不跨步保存调度标记，未发包仍由原仓独占。
var _layout_revision := 0
var _dispatch_tick := -1
var _sending := {}
var _receiving := {}


func snapshot() -> Array:
	var rows := []
	for d in depots:
		var row := {"x": int(d.pos.x), "y": int(d.pos.y), "connected": d.connected,
			"remaining": d.remaining, "packet": d.packet.duplicate()}
		if is_same(d.get("draining"), true):
			row["draining"] = true
		rows.append(row)
	return rows


func _new(pos: Vector2) -> Dictionary:
	return {"pos": pos, "connected": false, "remaining": 0, "packet": {}, "path": [], "blocked": false, "revision": 0}


## 预览处理场搬迁时，按候选起点寻路，不改动现有设施或已接通的线路。
func route_from(map, start: Vector2, position: Vector2) -> Array:
	var route: Array = map.find_path(Vector2i(start), Vector2i(position), false)
	if route.is_empty():
		return []
	var points := [start]
	for cell in route:
		points.append(Vector2(cell) + Vector2.ONE * 0.5)
	return points


func preview(world, map, pos: Vector2, placing := true, moving := -1) -> Dictionary:
	return _preview(world, map, pos, placing, moving, null)


func _preview(world, map, pos: Vector2, placing: bool, moving: int, routes: RestoreRoutes) -> Dictionary:
	if not pos.is_finite() or not map.can_stand(pos, 0.4) or pos.floor() + Vector2.ONE * 0.5 != pos:
		return {}
	var base: Vector2 = world.facilities.values()[0].pos
	if pos.distance_to(base) < 2.0 or pos.distance_to(base + Vector2(3, 0)) < 1.5:
		return {}
	var global_world: bool = ConfigLoader.is_global(world.generator_version)
	var box := Construction.depot_footprint(pos, global_world)
	for i in depots.size():
		if i == moving:
			continue
		if pos.distance_to(depots[i].pos) < 2.0 \
				or (global_world and box.intersects(Construction.depot_footprint(depots[i].pos, true))):
			return {}
	# 建造、迁址、v3 恢复共用静态占地；读档时机器人或机队可能已走回原位。
	if (placing or global_world) and not Construction.valid_depot_site(world, map, pos):
		return {}
	if placing:
		if (moving < 0 and depots.size() >= A.MAX_DEPOTS) or pos.distance_to(world.robot.pos) < 0.9 \
				or (global_world and box.grow(world.robot.radius).has_point(world.robot.pos)):
			return {}
		for device in world.devices.values():
			if pos.distance_to(device.pos) < 0.9 or (global_world and box.grow(0.4).has_point(device.pos)):
				return {}
		if not world.query_wastes_near(pos, 0.9).is_empty():
			return {}
	var path := routes.route(map, pos) if routes != null and routes.applies(map, base, pos) \
			else route_from(map, base, pos)
	if path.is_empty():
		return {}
	return {"path": path, "price": (path.size() - 1) * A.PRICE_PER_CELL, "position": pos}


## v3 报价只属于当前世界中这一份布局。现场变化后再迁回旧址，也不能复用旧票。
## 不把修订号存盘；读档或切区后的实例天然需要重新报价。生产计时不使报价失效。
func seal_layout(world, offer: Dictionary) -> Dictionary:
	if not ConfigLoader.is_global(world.generator_version):
		return offer
	offer.level_id = world.level_id
	offer.world_seed = world.world_seed
	offer.generator_version = world.generator_version
	offer.world_size = world.world_size
	var scope := [get_instance_id(), world.get_instance_id(), _layout_revision,
			world.facilities.keys()[0], world.facilities.values()[0].pos, offer]
	offer.quote_id = JSON.stringify(scope, "", true, true).sha256_text()
	return offer


func rebase(routes: Array) -> void:
	for route in routes:
		var depot: Dictionary = depots[route.index]
		depot.path = route.path
		depot.revision = int(depot.get("revision", 0)) + 1
	_layout_revision += 1


func quote(world, map, index: int) -> Dictionary:
	if index < 0 or index >= depots.size() or depots[index].connected:
		return {}
	if ConfigLoader.is_global(world.generator_version) \
			and not Construction.valid_depot_site(world, map, depots[index].pos):
		return {}
	var path := route_from(map, world.facilities.values()[0].pos, depots[index].pos)
	if path.is_empty():
		return {}
	return seal_layout(world, {"path": path, "price": (path.size() - 1) * A.PRICE_PER_CELL, "index": index})


func build(world, map, pos: Vector2) -> StringName:
	if preview(world, map, pos).is_empty():
		return &"invalid_placement"
	if not world.spend_materials(A.DEPOT_COST):
		return &"insufficient_materials"
	depots.append(_new(pos))
	_layout_revision += 1
	return &""


func connect_depot(world, map, p: Dictionary) -> StringName:
	if not p.get("index") is int or not p.get("price") is int:
		return &"invalid_payload"
	var offer := quote(world, map, p.index)
	if offer.is_empty() or p.price != offer.price or p.get("path") != offer.path \
			or (ConfigLoader.is_global(world.generator_version) and p != offer):
		return &"quote_changed"
	if world.industry.coins < offer.price:
		return &"insufficient_coins"
	world.industry.coins -= offer.price
	var d: Dictionary = depots[p.index]
	d.path = offer.path
	d.connected = true
	d.revision = int(d.get("revision", 0)) + 1
	_layout_revision += 1
	return &""


func _busy(d: Dictionary) -> bool:
	return d.remaining > 0 or d.blocked or not d.packet.is_empty()


## 空仓仍保留仓号。只有普通线路可停发，不与两个独立账本争同一仓。
func line_reason(world, index: int, action: String) -> StringName:
	if index < 0 or index >= depots.size() or action not in ["start", "cancel", "disconnect"]:
		return &"invalid_payload"
	var d: Dictionary = depots[index]
	if not d.connected:
		return &"quote_changed"
	if world.ports.bound_depot(world.level_id, index) or world.refineries.bound_depot(world.level_id) == index:
		return &"depot_bound"
	var draining := is_same(d.get("draining"), true)
	if draining == (action == "start"):
		return &"quote_changed"
	if action == "disconnect" and _busy(d):
		return &"depot_busy"
	return &"ok"


func line_quote(world, index: int, action: String, upgrade: bool) -> Dictionary:
	if line_reason(world, index, action) != &"ok":
		return {}
	return seal_layout(world, {"index": index, "action": action, "position": depots[index].pos,
		"upgrade": action == "start" and upgrade})


func change_line(world, payload: Dictionary, upgrade: bool) -> StringName:
	if not payload.get("index") is int or not payload.get("action") is String:
		return &"invalid_payload"
	var reason := line_reason(world, payload.index, payload.action)
	if reason != &"ok":
		return reason
	if line_quote(world, payload.index, payload.action, upgrade) != payload:
		return &"quote_changed"
	var d: Dictionary = depots[payload.index]
	match payload.action:
		"start":
			d["draining"] = true
		"cancel":
			d.erase("draining")
		"disconnect":
			d.erase("draining")
			d.connected = false
			d.path = []
	d.revision = int(d.get("revision", 0)) + 1
	_layout_revision += 1
	return &"ok"


func relocation(world, map, index: int, pos: Vector2) -> Dictionary:
	if index < 0 or index >= depots.size():
		return {}
	var d: Dictionary = depots[index]
	# 独立的再生站线路绑定原仓位。即便两条线均为空闲，也要先断开该专线。
	if world.ports.bound_depot(world.level_id, index) or world.refineries.bound_depot(world.level_id) == index \
			or pos == d.pos or _busy(d) or is_same(d.get("draining"), true):
		return {}
	var site := preview(world, map, pos, true, index)
	if site.is_empty():
		return {}
	return seal_layout(world, {"level_id": world.level_id, "world_seed": world.world_seed, "target": "depot",
		"index": index, "from": d.pos, "position": pos, "connected": d.connected,
		"path": site.path, "route_price": site.price, "price": site.price if d.connected else 0})


func move_depot(world, map, p: Dictionary) -> StringName:
	if not p.get("index") is int or not p.get("position") is Vector2 or not p.get("price") is int \
			or not p.get("path") is Array or not p.get("route_price") is int \
			or not p.get("level_id") is int or not p.get("world_seed") is int:
		return &"invalid_payload"
	if p.index < 0 or p.index >= depots.size():
		return &"quote_changed"
	var d: Dictionary = depots[p.index]
	if world.ports.bound_depot(world.level_id, p.index) or world.refineries.bound_depot(world.level_id) == p.index \
			or _busy(d) or is_same(d.get("draining"), true):
		return &"depot_busy"
	var offer := relocation(world, map, p.index, p.position)
	if offer.is_empty():
		return &"invalid_placement"
	if offer != p:
		return &"quote_changed"
	if world.industry.coins < offer.price:
		return &"insufficient_coins"
	# 最后一次性换址换线。只使用重新计算的路径，避免 UI 修改报价时连带改写运输状态。
	world.industry.coins -= offer.price
	d.pos = offer.position
	d.revision = int(d.get("revision", 0)) + 1
	_layout_revision += 1
	if d.connected:
		d.path = offer.path
	return &""


## 当前仓最多容纳一包。发端只转接已落仓的材料；目标先清本地旧包、给来车留位。
## 线路改动只影响下一次调度，恢复时由同一个固定步重建，不另存一份货物或预约。
func reserve_link(index: int, tick: int, sending: bool) -> bool:
	if index < 0 or index >= depots.size() or not depots[index].connected \
			or is_same(depots[index].get("draining"), true):
		return false
	if tick != _dispatch_tick:
		_dispatch_tick = tick
		_sending.clear()
		_receiving.clear()
	if sending:
		if _receiving.has(index):
			return false
		_sending[index] = true
	else:
		if _sending.has(index):
			return false
		_receiving[index] = true
	return true


static func fits_stock(world, packet: Dictionary) -> bool:
	for key in packet:
		if world.material_count(key) + int(packet[key]) > A.AUTO_STOCK:
			return false
	return true


func step(world, events: Array, managed: Dictionary = {}) -> void:
	if depots.is_empty():
		return
	var f: Dictionary = world.facilities.values()[0]
	for i in depots.size():
		var d: Dictionary = depots[i]
		if not d.connected:
			continue
		if d.remaining > 0:
			d.remaining -= 1
		if d.remaining > 0:
			continue
		if not d.packet.is_empty():
			# 当步刚抵达的包不会既本地入库又跨区发车，下一次 Freight.step 才能取走。
			d.blocked = (_dispatch_tick == world.tick and _sending.has(i)) or not fits_stock(world, d.packet)
			if d.blocked:
				continue
			world.add_materials(d.packet)
			events.append({"type": &"freight_arrived", "tick": world.tick,
				"payload": {"level_id": world.level_id, "index": i, "materials": d.packet.duplicate()}})
			d.packet.clear()
		# 即使末包刚在本步入库，也不再从处理场装新货。
		if is_same(d.get("draining"), true) or (_dispatch_tick == world.tick and _receiving.has(i)):
			continue
		var left := A.PACKET
		for key in R.MATERIALS:
			if managed.has(key):
				continue
			var n := mini(int(f.output.get(key, 0)), left)
			if n <= 0 or world.material_count(key) >= A.AUTO_STOCK:
				continue
			d.packet[key] = n
			left -= n
			f.output[key] -= n
			if f.output[key] == 0:
				f.output.erase(key)
		if not d.packet.is_empty():
			d.remaining = (d.path.size() - 1) * A.TICKS_PER_CELL
			f.blocked = false


static func _integer(x: Variant, low: int, high: int) -> bool:
	return (x is int or x is float) and x >= low and x <= high and int(x) == x


## 仅接正式的 64² 地图（不接覆盖 find_path 的其他实现）。若端点不满足
## 原方法的非平凡普通路径前提，整个还原仍走原查询，验证与错误顺序不变。
func _restore_routes(rows: Array, world, map) -> RestoreRoutes:
	if rows.is_empty() or not map is TestMap or map.get_script() != NativeMap \
			or map.width != RestoreRoutes.SIDE or map.height != RestoreRoutes.SIDE \
			or not ConfigLoader.is_global(world.generator_version) or world.facilities.is_empty():
		return null
	var base: Vector2 = world.facilities.values()[0].pos
	if not base.is_finite() or not map.is_point_walkable(base):
		return null
	var routes := RestoreRoutes.new()
	routes.origin = base
	routes.map_id = map.get_instance_id()
	for row in rows:
		if not row is Dictionary or not _integer(row.get("x"), 0, map.width - 1) \
				or not _integer(row.get("y"), 0, map.height - 1):
			return null
		var cell := Vector2i(int(row.x), int(row.y))
		if cell == Vector2i(base) or map.is_cell_blocked(cell):
			return null
		routes.goals[RestoreRoutes._index(cell)] = true
	return routes


func restore(rows: Variant, world, map, schema_version := 42) -> bool:
	if not rows is Array or rows.size() > A.MAX_DEPOTS:
		return false
	var routes := _restore_routes(rows, world, map)
	for row in rows:
		if not row is Dictionary or not row.get("connected") is bool or not row.get("packet") is Dictionary:
			return false
		if not _integer(row.get("x"), 0, map.width - 1) or not _integer(row.get("y"), 0, map.height - 1):
			return false
		var pos := Vector2(row.x + 0.5, row.y + 0.5)
		var offer := _preview(world, map, pos, false, -1, routes)
		if offer.is_empty():
			return false
		var d := _new(pos)
		if row.has("draining"):
			if schema_version not in [DRAIN_SCHEMA, DRAIN_SCHEMA + 1] or not ConfigLoader.is_global(world.generator_version) \
					or not is_same(row.draining, true) or not row.connected:
				return false
			d["draining"] = true
		if row.connected:
			d.connected = true
			d.path = offer.path
		var max_ticks: int = (offer.path.size() - 1) * A.TICKS_PER_CELL
		if not _integer(row.get("remaining"), 0, max_ticks):
			return false
		var count := 0
		for key in row.packet:
			if not R.MATERIALS.has(key) or not _integer(row.packet[key], 1, A.PACKET):
				return false
			d.packet[key] = int(row.packet[key])
			count += d.packet[key]
		if count > A.PACKET or (count > 0 and not row.connected) or (count == 0 and row.remaining > 0):
			return false
		d.remaining = int(row.remaining)
		d.blocked = count > 0 and d.remaining == 0
		depots.append(d)
	return true
