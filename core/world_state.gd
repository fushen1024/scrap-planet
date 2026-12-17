class_name WorldState
extends RefCounted

## 权威世界状态。所有资源变化都经由 Simulation 提交，UI 只读取 query() 返回的副本。
## 字段与 docs/INTERFACES.md 的「V0.1 只读视图与存档」一节保持一致。

const SCHEMA_VERSION := 42
const SOLAR_ANCHOR_VERSION := 40
const MAX_TICK := 2147483647
const Water := preload("res://systems/world/waterways.gd")
var water := Water.new()
const WaterSkimmer := preload("res://core/water_skimmer.gd")
var skimmer := WaterSkimmer.new()
const Logistics := preload("res://core/logistics.gd")
var logistics := Logistics.new()
const SortingNetwork := preload("res://core/sorting_network.gd")
var ports := SortingNetwork.new()
const Industry := preload("res://core/industry.gd")
var industry := Industry.new()
const Merchants := preload("res://core/merchants.gd")
var merchants := Merchants.new()
const Power := preload("res://core/power_system.gd")
var power := Power.new()
const Remediation := preload("res://systems/eco/industrial_remediation.gd")
var remediation := Remediation.new()
const Planet := preload("res://systems/eco/planet_tracker.gd")
var planet := Planet.new()
const Journal := preload("res://systems/progress/milestone_journal.gd")
var journal := Journal.new()
const RecoveryOrder := preload("res://systems/economy/recovery_order.gd")
var recovery := RecoveryOrder.new()
const FiberHarvesters := preload("res://systems/eco/fiber_harvesters.gd")
var harvesters := FiberHarvesters.new()
const KelpFarm := preload("res://systems/eco/kelp_farm.gd")
var kelp_farm := KelpFarm.new()
const RenewableRefineries := preload("res://core/renewable_refineries.gd")
var refineries := RenewableRefineries.new()
const AuxiliaryRecycling := preload("res://core/auxiliary_recycling.gd")
var auxiliary := AuxiliaryRecycling.new()
const FieldStation := preload("res://core/field_station.gd")
var field_station := FieldStation.new()
const Ecology := preload("res://systems/eco/ecology.gd")
var ecology := Ecology.new()
const GENERATOR_VERSION := 1

var tick: int = 0
var map_id: String = "test_map_64"
## 整局身份从配置初始化。seed_value 是本区实际生成种子，可能经过重试。
var world_seed := ConfigLoader.DEFAULT_WORLD_SEED
var generator_version := GENERATOR_VERSION
## 环形世界的物理尺寸与野外原生件差异只归当前完整会话，不写入经济区快照。
var world_size := Vector2i.ZERO
var field_taken := {}
## 仅活动世界持有真实到访表。远区不能通过驻留或预览新增到访。
var visited := {}
var seed_value: int = 0

## 机器人：{ id: String, pos: Vector2, radius: float }
var robot: Dictionary = {}

## 地面垃圾：waste_id -> { id, item_id, pos: Vector2, remaining: int }
var wastes: Dictionary = {}

## 处理场：facility_id -> { id, pos: Vector2, input_limit: int, input: Dictionary }
## input 为 item_id -> quantity 的聚合库存
var facilities: Dictionary = {}
## 场址校验所需的固定建筑与地标，按世界种子从地图重建，不写入存档。
var site_features := []

## 仅在一次同步交料事务内有效，不跨步持有，也不写入快照。
var _reservations := {}
var _ticket_id := 0

## 货舱：item_id -> quantity
var cargo: Dictionary = {}

## 已处理出的材料：material_id -> quantity
var materials: Dictionary = {}

## 垃圾拆解产出：item_id -> { material_id: quantity }
var item_materials: Dictionary = {}

## 自动设备：device_id -> { id, pos, cargo, cargo_used, capacity, mode, target_id }
var devices: Dictionary = {}

## 地面污染场，清理垃圾会把它降下去
var pollution := PollutionField.new()

## 货舱单件容量表：item_id -> 单件占用容量
var item_units: Dictionary = {}

## 货舱总容量（整数单位）
var base_capacity := 12
var cargo_capacity: int = 12

## 空间索引，随 wastes 增删同步维护
var _waste_index := WasteIndex.new()

## 本局初始垃圾总数，用来算清理进度
var initial_waste_count: int = 0

## 地块编号与名字
var level_id: int = 1
var level_name: String = "河岸·西段"

## 场上的增益/减益拾取物：id -> { id, kind, pos, remaining_ticks, is_debuff }
var pickups: Dictionary = {}

## 生效中的增益：kind -> 剩余步数
var active_buffs: Dictionary = {}

## 增益定义：kind -> { name, icon, mult_speed, mult_radius, mult_yield, duration, debuff, weight }
var buff_defs: Dictionary = {}

## 升级等级：kind -> level（0 起）
var upgrades: Dictionary = {}

## 机体完整度：被减益打掉，耗尽会强制返航
var hp: int = 100
var hp_max: int = 100

## 临时扩容（增益给的额外格子，上交后清空）
var temp_capacity: int = 0

const TICKS_PER_SECOND := 30


func _init() -> void:
	pass


## 从配置初始化：地图瓦片、垃圾、处理场、容量表
func setup(config: Dictionary) -> void:
	map_id = str(config.get("map_id", "test_map_64"))
	world_seed = int(config.get("world_seed", ConfigLoader.DEFAULT_WORLD_SEED))
	generator_version = int(config.get("generator_version", ConfigLoader.generator_version(world_seed)))
	world_size = config.get("world_size", Vector2i.ZERO)
	field_taken = {}
	visited = {}
	seed_value = int(config.get("seed", 0))
	tick = 0
	base_capacity = int(config.get("cargo_capacity", 12))
	cargo_capacity = base_capacity
	item_units = config.get("item_units", {}).duplicate(true)
	item_materials = config.get("item_materials", {}).duplicate(true)
	buff_defs = config.get("buff_defs", {}).duplicate(true)
	level_id = int(config.get("level_id", 1))
	level_name = str(config.get("level_name", "河岸·西段"))
	pickups.clear()
	active_buffs.clear()
	upgrades.clear()
	hp = hp_max
	temp_capacity = 0

	robot = {
		"id": "robot_0",
		"pos": config.get("robot_pos", Vector2(32.0, 32.0)),
		"radius": float(config.get("robot_radius", 0.4)),
	}

	wastes.clear()
	facilities.clear()
	site_features = config.get("buildings", []).duplicate(true) + config.get("landmarks", []).duplicate(true)
	_reservations.clear()
	devices.clear()
	cargo = {}
	materials = {}
	industry = Industry.new()
	merchants = Merchants.new()
	power = Power.new()
	remediation = Remediation.new()
	planet = Planet.new()
	planet.setup(world_seed, generator_version, world_size)
	journal = Journal.new()
	journal.setup(world_seed)
	recovery = RecoveryOrder.new()
	recovery.setup(world_seed, generator_version, world_size)
	harvesters = FiberHarvesters.new()
	harvesters.setup(world_seed)
	kelp_farm = KelpFarm.new()
	refineries = RenewableRefineries.new()
	refineries.setup(world_seed)
	auxiliary = AuxiliaryRecycling.new()
	auxiliary.setup(world_seed)
	field_station = FieldStation.new()
	field_station.setup(world_seed)
	ecology = Ecology.new()
	water = Water.new()
	water.bind_map(config)
	skimmer = WaterSkimmer.new()
	skimmer.setup(world_seed)
	for key in Water.GOODS:
		item_units[key] = Water.GOODS[key].units
		item_materials[key] = Water.GOODS[key].materials.duplicate()
	logistics = Logistics.new()
	ports = SortingNetwork.new()
	ports.setup(world_seed)
	industry.rng = 1 + posmod(seed_value + 93719, 2147483646)
	_waste_index.clear()

	var width := int(config.get("map_width", 64))
	var height := int(config.get("map_height", 64))
	pollution.setup(width, height)

	for w in config.get("wastes", []):
		add_waste(str(w["id"]), str(w["item_id"]), w["pos"], int(w.get("remaining", 1)))

	initial_waste_count = wastes.size()

	# 每件垃圾向周围渗染，形成开局的一片脏地
	for waste_id in wastes.keys():
		var w: Dictionary = wastes[waste_id]
		pollution.stamp(w["pos"], 0.55, 2.0)
	pollution.mark_baseline()

	for f in config.get("facilities", []):
		facilities[str(f["id"])] = {
			"id": str(f["id"]),
			"pos": f["pos"],
			"input_limit": int(f.get("input_limit", 24)),
			"input": {}, "output": {}, "job": {}, "blocked": false,
			"accepted_items": f.get("accepted_items", {}).duplicate(),
		}


# ---------------------------------------------------------------- 垃圾

func add_waste(waste_id: String, item_id: String, pos: Vector2, remaining: int) -> void:
	wastes[waste_id] = {
		"id": waste_id,
		"item_id": item_id,
		"pos": pos,
		"remaining": remaining,
	}
	_waste_index.insert(waste_id, pos)


func get_waste(waste_id: String) -> Dictionary:
	return wastes.get(waste_id, {})


func has_waste(waste_id: String) -> bool:
	return wastes.has(waste_id)


## 扣除一件垃圾。返回 true 表示数量减少成功。
## 垃圾被拿走的同一事务里降低周围污染，保证"清理"一定伴随地面恢复。
func take_one_waste(waste_id: String) -> bool:
	if not wastes.has(waste_id):
		return false
	var w: Dictionary = wastes[waste_id]
	if int(w["remaining"]) <= 0:
		return false
	var pos: Vector2 = w["pos"]
	w["remaining"] = int(w["remaining"]) - 1
	# 清掉一件垃圾要能把它周围那圈脏地明显带走，否则清空全图也到不了满恢复
	pollution.reduce(pos, 0.55, 3.0)
	if int(w["remaining"]) <= 0:
		wastes.erase(waste_id)
		_waste_index.remove(waste_id)
	return true


## 按圆形范围查候选垃圾，先按距离、再按 id 稳定排序
func query_wastes_near(center: Vector2, radius: float) -> Array:
	var ids: Array = _waste_index.query(center, radius)
	var rows: Array = []
	for waste_id in ids:
		if not wastes.has(waste_id):
			continue
		var w: Dictionary = wastes[waste_id]
		var d: float = center.distance_to(w["pos"])
		# 空间索引按格子返回候选，这里必须再按真实距离过滤，
		# 否则实际吸附范围会变成格子大小的方块。
		if d > radius:
			continue
		rows.append({
			"id": waste_id,
			"distance": d,
			"pos": w["pos"],
		})
	rows.sort_custom(_nearer_waste)
	return rows


func _nearer_waste(a: Dictionary, b: Dictionary) -> bool:
	if not is_equal_approx(a["distance"], b["distance"]):
		return a["distance"] < b["distance"]
	return str(a["id"]) < str(b["id"])


## 画面允许跨经线的局部副本；拿走后所有视图都按同一规范 ID 消失。
func visible_field(bounds: Rect2) -> Array:
	var result := []
	if not ConfigLoader.is_global(generator_version) or water.geo == null:
		return result
	for row in water.geo.field_items(level_id, bounds):
		if not field_taken.has(row.id):
			result.append(row.duplicate(true))
	return result


## 只在吸附半径内检查。线段穿水或擦过岩石角不能把对岸的原生件拉过来。
func _dry_reach(a: Vector2, b: Vector2) -> bool:
	var cell := Vector2i(a.floor())
	var end_cell := Vector2i(b.floor())
	var delta := b - a
	var dx := signi(end_cell.x - cell.x)
	var dy := signi(end_cell.y - cell.y)
	while cell != end_cell:
		var tx := INF if cell.x == end_cell.x else (cell.x + int(dx > 0) - a.x) / delta.x
		var ty := INF if cell.y == end_cell.y else (cell.y + int(dy > 0) - a.y) / delta.y
		if is_equal_approx(tx, ty):
			if water.terrain(cell + Vector2i(dx, 0)) not in [Water.LAND, Water.SHOAL] \
					or water.terrain(cell + Vector2i(0, dy)) not in [Water.LAND, Water.SHOAL]:
				return false
			cell += Vector2i(dx, dy)
		elif tx < ty:
			cell.x += dx
		else:
			cell.y += dy
		if water.terrain(cell) not in [Water.LAND, Water.SHOAL]:
			return false
	return true


## 随行机和驻机按本地索引领任务，不读取野外或邻地的渲染副本。
func player_wastes_near(center: Vector2, radius: float) -> Array:
	var global_map := ConfigLoader.is_global(generator_version)
	var rows := query_wastes_near(center, radius) if not global_map or visited.has(level_id) else []
	if not global_map or water.geo == null:
		return rows
	var count := rows.size()
	# Rect2 的右下边不包含在内，先稍放宽候选框，再按精确距离筛选。
	for row in visible_field(Rect2(center, Vector2.ZERO).grow(radius + 0.001)):
		var distance := center.distance_to(row.position)
		if distance > radius or row.owner != level_id or not water.geo.owns_position(level_id, row.position):
			continue
		var native := water.geo.field_item(row.id)
		if native.is_empty() or native != row or water.geo.absolute(level_id, Vector2i(row.position.floor())) != row.cell:
			continue
		if Water.GOODS.has(row.item_id) or not item_units.has(row.item_id) or not _dry_reach(center, row.position):
			continue
		rows.append({"id": row.id, "distance": distance, "pos": row.position, "field_item": row.item_id})
	if rows.size() != count:
		rows.sort_custom(_nearer_waste)
	return rows


# ---------------------------------------------------------------- 货舱

func unit_of(item_id: String) -> int:
	return int(item_units.get(item_id, 1))


func used_capacity() -> int:
	var total := 0
	for item_id in cargo.keys():
		total += int(cargo[item_id]) * unit_of(item_id)
	return total


func capacity_effective() -> int:
	return cargo_capacity + temp_capacity


## 只装配未发布的候选。地名不能改变随身仓，更不能用目标地图的默认占格重算货物。
func carry_player_from(source: WorldState, position: Vector2, terrain: TestMap) -> bool:
	if source == self or not source._reservations.is_empty() or not position.is_finite() \
			or robot.id != source.robot.id or robot.radius != source.robot.radius \
			or world_seed != source.world_seed or generator_version != source.generator_version or world_size != source.world_size:
		return false
	water.equipment = source.water.equipment
	if not water.can_stand(terrain, position, source.robot.radius):
		return false
	if source.base_capacity < 1 or source.temp_capacity < 0 or source.used_capacity() > source.capacity_effective():
		return false
	for item in source.cargo:
		if not source.item_units.has(item) or not item_units.has(item) or source.unit_of(item) != unit_of(item) \
				or unit_of(item) < 1 or not source.cargo[item] is int or source.cargo[item] < 1:
			return false
	robot.pos = position
	base_capacity = source.base_capacity
	cargo_capacity = source.cargo_capacity
	temp_capacity = source.temp_capacity
	cargo = source.cargo.duplicate()
	upgrades = source.upgrades.duplicate()
	active_buffs = source.active_buffs.duplicate()
	hp = source.hp
	return true


## 驻留机只存在于本地记录；随行机重置本地路径和预约，保留设备身份、货物及分区作业范围。
func carry_fleet_from(source: WorldState, terrain: TestMap) -> bool:
	var base: Vector2 = facilities.values()[0].pos
	for device in source.devices.values():
		if devices.has(device.id):
			return false
		if device.stationed:
			continue
		if not terrain.can_stand(base, 0.4):
			return false
		var zone: Dictionary = device.zones.get(str(level_id), {})
		if not zone.is_empty() and not terrain.can_stand(Vector2(zone.x, zone.y), 0.4):
			return false
		var used := 0
		for item in device.cargo:
			if Water.GOODS.has(item) or not item_units.has(item) or source.unit_of(item) != unit_of(item) \
					or not device.cargo[item] is int or device.cargo[item] < 1:
				return false
			used += unit_of(item) * int(device.cargo[item])
		if used != device.cargo_used or used > device.capacity:
			return false
		add_device(device.id, base, device.capacity)
		var carried: Dictionary = devices[device.id]
		carried.cargo = device.cargo.duplicate()
		carried.cargo_used = used
		carried.grade = device.grade
		carried.paused = device.paused
		carried.zones = device.zones.duplicate(true)
	return true


func remaining_capacity() -> int:
	return capacity_effective() - used_capacity()


func add_cargo(item_id: String, quantity: int) -> void:
	cargo[item_id] = int(cargo.get(item_id, 0)) + quantity


func take_cargo(item_id: String, quantity: int) -> int:
	var have: int = int(cargo.get(item_id, 0))
	var moved: int = mini(have, quantity)
	if moved <= 0:
		return 0
	var left: int = have - moved
	if left <= 0:
		cargo.erase(item_id)
	else:
		cargo[item_id] = left
	return moved


func cargo_view() -> Dictionary:
	var stacks: Array = []
	for item_id in cargo.keys():
		stacks.append({"item_id": item_id, "quantity": int(cargo[item_id])})
	stacks.sort_custom(func(a, b): return str(a["item_id"]) < str(b["item_id"]))
	return {
		"used_capacity": used_capacity(),
		"capacity": capacity_effective(),
		"stacks": stacks,
	}


# ---------------------------------------------------------------- 处理场

func get_facility(facility_id: String) -> Dictionary:
	if water.active and facility_id == Water.WET:
		return water.station
	return facilities.get(facility_id, {})


func facility_input_used(facility: Dictionary) -> int:
	var total := 0
	var input: Dictionary = facility.get("input", {})
	for item_id in input.keys():
		total += int(input[item_id]) * unit_of(item_id)
	return total


## 同时预留来源件数和目标空间。只有提交才修改货舱，取消直接释放。
func reserve_batch(source: Dictionary, facility: Dictionary, require_full := false) -> Dictionary:
	var free := int(facility.input_limit) - facility_input_used(facility)
	var available := source.duplicate()
	for held in _reservations.values():
		if is_same(held.facility, facility):
			free -= int(held.space)
		if is_same(held.source, source):
			for row in held.moved:
				available[row.item_id] = int(available.get(row.item_id, 0)) - int(row.quantity)
	var initial_free := free
	var allowed: Dictionary = facility.accepted_items
	var ids := source.keys()
	ids.sort()
	var moved: Array = []
	var accepted := false
	for id in ids:
		if Water.GOODS.has(id) != (facility.id == Water.WET):
			continue
		if not item_materials.has(id) or (not allowed.is_empty() and not allowed.has(id)):
			continue
		accepted = true
		var unit := unit_of(id)
		var count := mini(int(available[id]), floori(float(free) / unit))
		if count > 0:
			moved.append({"item_id": id, "quantity": count})
			free -= count * unit
	# 整车到货必须一次容纳所有原件。预留不足时不发票、不占位，旧交料仍可分批。
	if moved.is_empty() or (require_full and moved.size() != source.size()):
		return {"ticket": 0, "accepted": accepted}
	if require_full:
		for row in moved:
			if row.quantity != source[row.item_id]:
				return {"ticket": 0, "accepted": accepted}
	_ticket_id += 1
	_reservations[_ticket_id] = {
		"source": source, "facility": facility, "space": initial_free - free, "moved": moved,
	}
	var quantity := 0
	for row in moved:
		quantity += row.quantity
	return {"ticket": _ticket_id, "accepted": true, "quantity": quantity}


func cancel_batch(ticket: int) -> void:
	_reservations.erase(ticket)


func commit_batch(ticket: int) -> Array:
	var held: Dictionary = _reservations.get(ticket, {})
	if held.is_empty():
		return []
	cancel_batch(ticket)
	var source: Dictionary = held.source
	var facility: Dictionary = held.facility
	if facility_input_used(facility) + int(held.space) > int(facility.input_limit):
		return []
	for row in held.moved:
		if int(source.get(row.item_id, 0)) < int(row.quantity):
			return []
	for row in held.moved:
		source[row.item_id] -= row.quantity
		if source[row.item_id] == 0:
			source.erase(row.item_id)
	return held.moved


## 交料仅入队。已预留的在制品仍占用输入空间。
func transfer_batch(source: Dictionary, facility: Dictionary, require_full := false) -> Dictionary:
	var held := reserve_batch(source, facility, require_full)
	var moved := commit_batch(held.ticket)
	for row in moved:
		facility.input[row.item_id] = int(facility.input.get(row.item_id, 0)) + row.quantity
	return {"moved": moved, "accepted": held.accepted}


# ---------------------------------------------------------------- 材料

func add_materials(gains: Dictionary) -> void:
	for mat_id in gains.keys():
		materials[mat_id] = int(materials.get(mat_id, 0)) + int(gains[mat_id])


func material_count(mat_id: String) -> int:
	return int(materials.get(mat_id, 0))


func can_afford(cost: Dictionary) -> bool:
	for mat_id in cost.keys():
		if material_count(mat_id) - industry.production.reserved(mat_id) < int(cost[mat_id]):
			return false
	return true


func spend_materials(cost: Dictionary) -> bool:
	if not can_afford(cost):
		return false
	for mat_id in cost.keys():
		materials[mat_id] = material_count(mat_id) - int(cost[mat_id])
	return true


# ---------------------------------------------------------------- 自动设备

func add_device(device_id: String, pos: Vector2, capacity: int) -> void:
	if devices.has(device_id):
		return
	devices[device_id] = {
		"id": device_id,
		"pos": pos,
		"cargo": {},
		"cargo_used": 0,
		"capacity": capacity,
		"mode": "idle",
		"target_id": "",
		"path": [],
		"path_target": "", "grade": 0, "zones": {}, "work": 0, "paused": false, "stationed": false,
	}


## 接收位置必须属于真实普通处理场相通的原生陆地，不许把世界地图上的荒野投到站旁。
func sweeper_target(terrain: TestMap, point: Vector2) -> bool:
	if terrain == null or facilities.size() != 1 or not point.is_finite() or not terrain.can_stand(point, 0.4):
		return false
	var base: Vector2 = facilities.values()[0].pos
	return terrain.reachable_from(Vector2i(base.floor())).has(Vector2i(point.floor()))


func adopt_sweeper(row: Dictionary, terrain: TestMap) -> bool:
	var point := Vector2(row.target_x, row.target_y)
	if row.target != level_id or devices.has(row.id) or not sweeper_target(terrain, point):
		return false
	add_device(row.id, point, row.capacity)
	var device: Dictionary = devices[row.id]
	device.grade = row.grade
	device.paused = row.paused
	device.stationed = true
	device.zones = row.zones.duplicate(true)
	if is_same(row.get("whole_region"), true):
		device.zones.erase(str(level_id))
	else:
		device.zones[str(level_id)] = {"x": point.x, "y": point.y}
	return true


func get_device(device_id: String) -> Dictionary:
	return devices.get(device_id, {})


func device_add_cargo(device: Dictionary, item_id: String, unit: int) -> void:
	var cargo_map: Dictionary = device["cargo"]
	cargo_map[item_id] = int(cargo_map.get(item_id, 0)) + 1
	device["cargo_used"] = int(device.get("cargo_used", 0)) + unit


func device_has_room(device: Dictionary, unit: int) -> bool:
	return int(device.get("cargo_used", 0)) + unit <= int(device.get("capacity", 0))


# ---------------------------------------------------------------- 增益

func add_pickup(pickup_id: String, kind: String, pos: Vector2, lifetime_ticks: int) -> void:
	var def: Dictionary = buff_defs.get(kind, {})
	pickups[pickup_id] = {
		"id": pickup_id,
		"kind": kind,
		"pos": pos,
		"remaining_ticks": lifetime_ticks,
		"is_debuff": bool(def.get("debuff", false)),
	}


func remove_pickup(pickup_id: String) -> void:
	pickups.erase(pickup_id)


## 每步递减拾取物存活时间，返回过期的 id 列表
func age_pickups() -> Array:
	var expired: Array = []
	for pickup_id in pickups.keys():
		var p: Dictionary = pickups[pickup_id]
		p["remaining_ticks"] = int(p["remaining_ticks"]) - 1
		if int(p["remaining_ticks"]) <= 0:
			expired.append(pickup_id)
	for pickup_id in expired:
		pickups.erase(pickup_id)
	return expired


func apply_buff(kind: String) -> void:
	var def: Dictionary = buff_defs.get(kind, {})
	var ticks := int(float(def.get("duration", 10.0)) * TICKS_PER_SECOND)
	# 事件驱动型（如扩容）不倒数，给一个足够长的剩余值即可
	if bool(def.get("until_event", false)):
		ticks = TICKS_PER_SECOND * 3600
	active_buffs[kind] = maxi(int(active_buffs.get(kind, 0)), ticks)


## 每步递减增益剩余时间，返回刚失效的 kind 列表。
## 标记为 until_event 的增益（例如扩容）不按时间结束，只有对应事件才会清掉它。
func age_buffs() -> Array:
	var expired: Array = []
	for kind in active_buffs.keys():
		var def: Dictionary = buff_defs.get(kind, {})
		if bool(def.get("until_event", false)):
			continue
		active_buffs[kind] = int(active_buffs[kind]) - 1
		if int(active_buffs[kind]) <= 0:
			expired.append(kind)
	for kind in expired:
		active_buffs.erase(kind)
	return expired


## channel: "speed" / "radius" / "yield"
func buff_mult(channel: String) -> float:
	var mult := 1.0
	for kind in active_buffs.keys():
		var def: Dictionary = buff_defs.get(kind, {})
		mult *= float(def.get("mult_" + channel, 1.0))
	return mult


func buff_remaining_seconds(kind: String) -> float:
	return float(int(active_buffs.get(kind, 0))) / float(TICKS_PER_SECOND)


# ---------------------------------------------------------------- 只读视图

func collection_view(filter: Dictionary = {}) -> Dictionary:
	var region = filter.get("region")
	var waste_rows: Array = []
	for waste_id in wastes.keys():
		var w: Dictionary = wastes[waste_id]
		if region is Rect2 and not region.has_point(w.pos):
			continue
		waste_rows.append({
			"id": waste_id,
			"item_id": w["item_id"],
			"position": w["pos"],
			"remaining": int(w["remaining"]),
		})
	waste_rows.sort_custom(func(a, b): return str(a["id"]) < str(b["id"]))

	var facility_rows: Array = []
	for facility_id in facilities.keys():
		var f: Dictionary = facilities[facility_id]
		if region is Rect2 and not region.has_point(f.pos):
			continue
		var stacks: Array = []
		for item_id in f["input"].keys():
			stacks.append({"item_id": item_id, "quantity": int(f["input"][item_id])})
		stacks.sort_custom(func(a, b): return str(a["item_id"]) < str(b["item_id"]))
		facility_rows.append({
			"id": facility_id,
			"position": f["pos"],
			"within_unload_range": false,
			"input_inventory": {
				"used_capacity": facility_input_used(f),
				"capacity": int(f.get("input_limit", 0)),
				"stacks": stacks,
			},
		})
	facility_rows.sort_custom(func(a, b): return str(a["id"]) < str(b["id"]))

	var material_rows: Array = []
	for mat_id in materials.keys():
		material_rows.append({"id": mat_id, "quantity": int(materials[mat_id])})
	material_rows.sort_custom(func(a, b): return str(a["id"]) < str(b["id"]))

	var device_rows: Array = []
	for device_id in devices.keys():
		var d: Dictionary = devices[device_id]
		device_rows.append({
			"id": device_id,
			"position": d["pos"],
			"mode": str(d.get("mode", "idle")),
			"grade": d.grade, "paused": d.paused, "stationed": d.stationed, "zones": d.zones.duplicate(true),
			"cargo_used": int(d.get("cargo_used", 0)),
			"capacity": int(d.get("capacity", 0)),
		})
	device_rows.sort_custom(func(a, b): return str(a["id"]) < str(b["id"]))

	return {
		"tick": tick,
		"robot": {
			"id": robot.get("id", ""),
			"position": robot.get("pos", Vector2.ZERO),
			"cargo": cargo_view(),
		},
		"cargo": cargo_view(),
		"waste": waste_rows,
		"facilities": facility_rows,
		"materials": material_rows,
		"devices": device_rows,
		"restoration": pollution.restoration(),
		"pollution_version": pollution.version,
		"waste_initial": initial_waste_count,
		"waste_remaining": wastes.size(),
		"pickups": pickup_rows(),
		"active_buffs": buff_rows(),
		"level_id": level_id,
		"level_name": level_name,
		"bench_level": industry.bench_level,
		"bench_here": industry.bench_here(self),
	}


func pickup_rows() -> Array:
	var rows: Array = []
	for pickup_id in pickups.keys():
		var p: Dictionary = pickups[pickup_id]
		rows.append({
			"id": pickup_id,
			"kind": p["kind"],
			"position": p["pos"],
			"is_debuff": p["is_debuff"],
			"remaining": int(p["remaining_ticks"]),
		})
	rows.sort_custom(func(a, b): return str(a["id"]) < str(b["id"]))
	return rows


func buff_rows() -> Array:
	var rows: Array = []
	for kind in active_buffs.keys():
		var def: Dictionary = buff_defs.get(kind, {})
		rows.append({
			"kind": kind,
			"name": str(def.get("name", kind)),
			"icon": str(def.get("icon", "")),
			"is_debuff": bool(def.get("debuff", false)),
			"remaining": float(int(active_buffs[kind])) / float(TICKS_PER_SECOND),
			"duration": float(def.get("duration", 1.0)),
			# 有些增益不是按秒结束，而是满足条件才结束（例如扩容在卸货时失效）
			"until_event": bool(def.get("until_event", false)),
		})
	rows.sort_custom(func(a, b): return str(a["kind"]) < str(b["kind"]))
	return rows


# ---------------------------------------------------------------- 快照

func _device_rows(residents_only: bool) -> Array:
	var device_rows: Array = []
	for device_id in devices.keys():
		var d: Dictionary = devices[device_id]
		if residents_only and not d.stationed:
			continue
		var d_cargo: Array = []
		for item_id in d["cargo"].keys():
			d_cargo.append({"item_id": item_id, "quantity": int(d["cargo"][item_id])})
		var task := {}
		var key := str(d.target_id)
		if d.mode == "return":
			key = "@field" if d.path_target == "@field" and not d.path.is_empty() else "@home"
		elif d.mode != "collect" or not wastes.has(key):
			key = ""
		if not key.is_empty():
			var steps := []
			if d.path_target == key:
				for cell: Vector2i in d.path:
					steps.append(cell.x + cell.y * pollution.width)
			task = {"target": key, "work": d.work if d.mode == "collect" else 0, "steps": steps}
		device_rows.append({
			"id": device_id, "task": task,
			"x": d["pos"].x, "y": d["pos"].y,
			"capacity": int(d.get("capacity", 0)),
			"cargo_used": int(d.get("cargo_used", 0)),
			"mode": str(d.get("mode", "idle")),
			"grade": d.grade, "paused": d.paused, "stationed": d.stationed, "zones": d.zones.duplicate(true),
			"cargo": d_cargo,
		})

	return device_rows


func region_save(include_residents := true) -> Dictionary:
	var waste_rows: Array = []
	for waste_id in wastes.keys():
		var w: Dictionary = wastes[waste_id]
		waste_rows.append({
			"id": waste_id,
			"item_id": w["item_id"],
			"x": w["pos"].x, "y": w["pos"].y,
			"remaining": int(w["remaining"]),
		})

	var facility_rows: Array = []
	for facility_id in facilities.keys():
		var f: Dictionary = facilities[facility_id]
		var stacks: Array = []
		for item_id in f["input"].keys():
			stacks.append({"item_id": item_id, "quantity": int(f["input"][item_id])})
		facility_rows.append({
			"id": facility_id,
			"x": f["pos"].x, "y": f["pos"].y,
			"input_limit": int(f.get("input_limit", 0)),
			"stacks": stacks, "output": f.output.duplicate(), "job": f.job.duplicate(true),
			"waiting_space": f.blocked,
		})

	var region := {
		"world_seed": world_seed, "generator_version": generator_version,
		"map_id": map_id, "depots": logistics.snapshot(),
		"level_id": level_id, "seed": seed_value,
		"waste": waste_rows, "initial_waste_count": initial_waste_count,
		"facilities": facility_rows, "pickups": pickup_save_rows(),
		"pollution": pollution.sparse_values(),
	}
	if include_residents:
		var residents := _device_rows(true)
		if not residents.is_empty():
			region.residents = residents
	return region


func to_save() -> Dictionary:
	var cargo_stacks: Array = []
	for item_id in cargo.keys():
		cargo_stacks.append({"item_id": item_id, "quantity": int(cargo[item_id])})

	var material_rows: Array = []
	for mat_id in materials.keys():
		material_rows.append({"id": mat_id, "quantity": int(materials[mat_id])})

	var result := region_save(false)
	result.merge({
		"schema_version": SCHEMA_VERSION, "industry": industry.snapshot(),
		"merchants": merchants.snapshot(tick), "trade": merchants.trade_snapshot(tick),
		"power": power.snapshot(), "ecology": ecology.snapshot(),
		"remediation": remediation.snapshot(), "planet": planet.snapshot(), "journal": journal.snapshot(),
		"recovery": recovery.snapshot(),
		"harvester_license": merchants.license_snapshot(), "harvesters": harvesters.snapshot(),
		"refineries": refineries.snapshot(),
		"production": industry.production.snapshot(), "water": water.snapshot(),
		"base_capacity": base_capacity,
		"tick": tick,
		"robot": {
			"id": robot.get("id", ""),
			"x": robot.get("pos", Vector2.ZERO).x,
			"y": robot.get("pos", Vector2.ZERO).y,
			"radius": float(robot.get("radius", 0.4)),
		},
		"cargo_capacity": cargo_capacity,
		"cargo": cargo_stacks,
		"materials": material_rows,
		"devices": _device_rows(false),
		"active_buffs": active_buffs.duplicate(),
		"upgrades": upgrades.duplicate(),
		"hp": hp,
		"hp_max": hp_max,
		"temp_capacity": temp_capacity,
	})
	# 水域账的其他消费者无需感知玩家层；只在玩家完整存档中写出。
	result.water["diving"] = water.diving
	if ConfigLoader.is_global(generator_version):
		result["world_size"] = [world_size.x, world_size.y]
		var ids := field_taken.keys()
		ids.sort()
		result["field_taken"] = ids
	# 无分拣的档不产生额外空账；实体线路与货箱只在全局快照保存一次。
	var sorting := ports.snapshot()
	if not sorting.get("lines", []).is_empty():
		result["ports"] = sorting
	var farm := kelp_farm.snapshot()
	if not farm.is_empty():
		result["kelp_farm"] = farm
	var aux := auxiliary.snapshot()
	if not aux.get("sites", {}).is_empty():
		result["auxiliaries"] = aux
	var stations := field_station.snapshot()
	if not stations.get("sites", {}).is_empty():
		result["field_stations"] = stations
	var vessel := skimmer.snapshot()
	if not vessel.is_empty():
		result["skimmer"] = vessel
	return result


func pickup_save_rows() -> Array:
	var rows: Array = []
	for pickup_id in pickups.keys():
		var p: Dictionary = pickups[pickup_id]
		rows.append({
			"id": pickup_id,
			"kind": p["kind"],
			"x": p["pos"].x, "y": p["pos"].y,
			"remaining_ticks": int(p["remaining_ticks"]),
		})
	return rows
