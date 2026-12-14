class_name Simulation
extends RefCounted

## 核心模拟。对外只暴露 docs/INTERFACES.md 里的五个入口：
##   submit(command) -> result
##   advance_to(target_tick) -> events
##   query(view_filter) -> read model
##   snapshot() -> save state
##   restore(save_state) -> result
##
## 约束：所有资源变化都必须在 submit / advance_to 的事务里完成，
## 场景与 UI 不得直接修改 WorldState。

# ---------------------------------------------------------------- 错误码
const OK := &"ok"
const ERR_INVALID_COMMAND := &"invalid_command"
const ERR_INVALID_PAYLOAD := &"invalid_payload"
const ERR_UNKNOWN_ENTITY := &"unknown_entity"
const ERR_OUT_OF_RANGE := &"out_of_range"
const ERR_EMPTY_CARGO := &"empty_cargo"
const ERR_NO_ACCEPTED_ITEMS := &"no_accepted_items"
const ERR_OUTPUT_FULL := &"output_full"
const ERR_INVALID_SAVE := &"invalid_save"
const ERR_UNSUPPORTED_SAVE_VERSION := &"unsupported_save_version"
const ERR_INSUFFICIENT_MATERIALS := &"insufficient_materials"
const ERR_UPGRADE_MAXED := &"upgrade_maxed"

# ---------------------------------------------------------------- 事件类型
const EV_WASTE_COLLECTED := &"waste_collected"
const EV_CARGO_UNLOADED := &"cargo_unloaded"
const EV_DEVICE_CRAFTED := &"device_crafted"
const EV_DEVICE_DEPOSIT := &"device_deposit"
const EV_DEVICE_COLLECTED := &"device_collected"
const EV_BUFF_GAINED := &"buff_gained"
const EV_BUFF_EXPIRED := &"buff_expired"
const EV_LEVEL_CLEARED := &"level_cleared"
const EV_LEVEL_GATE_REACHED := &"level_gate_reached"
const EV_UPGRADED := &"upgraded"
const SaveCodec := preload("res://systems/progress/save_codec.gd")
const EV_OVERLOADED := &"overloaded"

# ---------------------------------------------------------------- 命令类型
const CMD_SET_MOVE_INPUT := &"set_move_input"
const CMD_UNLOAD_CARGO := &"unload_cargo"
const CMD_CRAFT_DEVICE := &"craft_device"
const CMD_UPGRADE := &"upgrade"

const Rules := preload("res://data/collection_rules.gd")
const STEPS_PER_SECOND := Rules.STEPS_PER_SECOND
const ROBOT_SPEED := Rules.ROBOT_SPEED
const PICKUP_RADIUS := Rules.PICKUP_RADIUS
const UNLOAD_RANGE := Rules.UNLOAD_RANGE
const GATE_RANGE := Rules.GATE_RANGE
const DEVICE_IGNORE_NEAR_BASE := Rules.DEVICE_IGNORE_NEAR_BASE
const UPGRADE_NAMES := Rules.UPGRADE_NAMES
const UPGRADE_MAX_LEVEL := Rules.UPGRADE_MAX_LEVEL
const RECIPE_SWEEPER := Rules.RECIPE_SWEEPER

var state := WorldState.new()
# 邻区副本只保留当地已装标记，不持有全局治理、历史、库存或报价。
var _preview_level := 0
var _preview_filter := false
var _preview_harvester := {}
var _preview_refinery := {}
var _preview_auxiliary := {}
var _preview_field_station := {}
var map := TestMap.new()

var _move_input := Vector2.ZERO
var _pending_events: Array = []

## 增益刷新
var _buff_config: Dictionary = {}
var _buff_timer := 0.0
var _pickup_lifetime_ticks := 900

## 地块闸口：清干净后出现，走上去进下一块地
var unlocked_level := 1
var _regions: Dictionary = {}
# 驻留设备仍占用全局编号和造价阶梯。只有切区或读档会改变这份远区索引。
var _parked := {}
const Roads := preload("res://systems/world/region_roads.gd")
const RemoteBases := preload("res://systems/world/remote_bases.gd")
var _remote := RemoteBases.new(get_script())
const Freight := preload("res://systems/world/freight.gd")
var _freight := Freight.new()
var _endpoints := []
var _gate_inside := false
var _gate_active := false
var _gate_pos := Vector2.ZERO

## 清扫机目标预约：waste_id -> device_id。
## 没有预约的话，所有机器会同时算出同一件"最远的垃圾"并一起冲过去，
## 谁先抢到谁赢，其余立刻改算又算出同一个目标，于是原地打转。
var _reserved: Dictionary = {}
## 冰面地形：输入变成加速度，松手会滑行
var _slippery := false
var _velocity := Vector2.ZERO


const Auto := preload("res://data/automation_rules.gd")
const OfflinePolicy := preload("res://systems/progress/offline_policy.gd")
const OFFLINE_SLICE := 32
const Construction := preload("res://core/base_construction.gd")
var _land := {}
var _device_grid := AStarGrid2D.new()
const Recycling := preload("res://core/recycling.gd")
const IndustryRules := preload("res://data/industry_rules.gd")


func setup(world_config: Dictionary) -> void:
	_preview_level = 0
	_regions = {}
	_freight = Freight.new()
	_endpoints.clear()
	var fresh := WorldState.new()
	fresh.setup(world_config)
	_remote = RemoteBases.new(get_script(), fresh.world_seed)
	unlocked_level = fresh.level_id
	_activate(fresh, world_config)


func _activate(candidate: WorldState, world_config: Dictionary, ecology_bound := false) -> void:
	state = candidate
	if not _preview_level:
		state.merchants.bind_active(state)
		state.power.bind_active(state)
		state.ports.bind_active(state)
		state.auxiliary.bind_active(state)
		state.field_station.bind_active(state)
		state.skimmer.bind_active(state)
	_parked.clear()
	for region in _regions.values():
		for resident in region.get("residents", []):
			_parked[resident.id] = true
	map.setup(int(world_config.get("map_width", 64)),
		int(world_config.get("map_height", 64)),
		world_config.get("blocked_cells", []))
	_move_input = Vector2.ZERO
	_pending_events.clear()

	_buff_config = world_config.get("buff_config", {})
	_buff_timer = 0.0
	_pickup_lifetime_ticks = int(float(_buff_config.get("pickup_lifetime", 30.0)) * float(STEPS_PER_SECOND))
	_gate_inside = false
	_gate_active = state.wastes.is_empty() and state.initial_waste_count > 0
	_gate_pos = _first_facility().pos + Vector2(3, 0) if _gate_active else Vector2.ZERO
	_reserved.clear()
	for device in state.devices.values():
		if not device.target_id.is_empty():
			_reserved[device.target_id] = device.id
	_land.clear()
	_slippery = bool(world_config.get("slippery", false))
	_velocity = Vector2.ZERO
	# Codec 和独立预览已按最终区域重新绑定，不重复洪泛搜索整张地图。
	if not ecology_bound:
		state.ecology.bind_active(state)


## 地块只保存本区变化，材料、升级全局共享，驻留清扫机随区域保存。
func load_level(world_config: Dictionary, debug_jump := false) -> Dictionary:
	return _change_level(world_config, debug_jump, Vector2.INF)


func _change_level(world_config: Dictionary, debug_jump: bool, landing: Vector2) -> Dictionary:
	# 选区、越界和远区必须属于同一世界；在切换共享水域状态前拒绝错配。
	if world_config.get("world_seed", ConfigLoader.DEFAULT_WORLD_SEED) != state.world_seed \
			or world_config.get("generator_version", WorldState.GENERATOR_VERSION) != state.generator_version:
		return _fail(ERR_INVALID_PAYLOAD)
	var id := int(world_config.get("level_id", 0))
	if id < 1 or id == state.level_id or world_config.get("facilities", []).is_empty():
		return _fail(ERR_INVALID_PAYLOAD)
	if not landing.is_finite() and not state.cargo.is_empty():
		return _fail(&"cargo_not_empty")
	if id > unlocked_level and not (debug_jump and OS.is_debug_build()):
		return _fail(&"level_locked")
	var next := WorldState.new()
	next.setup(world_config)
	var key := str(id)
	var region: Dictionary = _remote.running[key].region_save() if _remote.running.has(key) else _regions.get(key, {})
	if not region.is_empty() and not SaveCodec.apply_region(next, region, false, false, world_config):
		return _fail(ERR_INVALID_SAVE)
	if landing.is_finite():
		if state.used_capacity() > next.base_capacity + state.capacity_effective() - state.base_capacity:
			return _fail(ERR_OUTPUT_FULL)
		next.robot.pos = landing
		next.cargo = state.cargo.duplicate()
	next.tick = state.tick
	next.industry = state.industry
	next.merchants = state.merchants
	next.power = state.power
	next.remediation = state.remediation
	next.planet = state.planet
	next.journal = state.journal
	next.recovery = state.recovery
	next.harvesters = state.harvesters
	next.kelp_farm = state.kelp_farm
	next.refineries = state.refineries
	next.auxiliary = state.auxiliary
	next.field_station = state.field_station
	next.ports = state.ports
	next.ecology = state.ecology
	next.water = state.water
	next.water.bind_map(world_config)
	next.skimmer = state.skimmer
	next.materials = state.materials.duplicate()
	next.upgrades = state.upgrades.duplicate()
	next.hp = state.hp
	next.active_buffs = state.active_buffs.duplicate()
	next.temp_capacity = state.temp_capacity
	next.cargo_capacity = next.base_capacity + Rules.CAPACITY_PER_LEVEL * int(next.upgrades.get("capacity", 0))
	var base: Vector2 = next.facilities.values()[0].pos
	for device in state.devices.values():
		if device.stationed:
			continue
		next.add_device(device.id, base, device.capacity)
		var carried: Dictionary = next.devices[device.id]
		carried.cargo = device.cargo.duplicate()
		carried.cargo_used = device.cargo_used
		carried.grade = device.grade
		carried.paused = device.paused
		carried.zones = device.zones.duplicate(true)
	_regions[str(state.level_id)] = state.region_save()
	_remote.track(_regions[str(state.level_id)])
	_remote.release(key)
	_regions.erase(key)
	unlocked_level = maxi(unlocked_level, id)
	_activate(next, world_config)
	_sync_endpoints()
	return _ok([])


## 仅在线路变更、读档和换区时唤醒两端。停运的末班车保留收货区直至交付。
func _active_endpoints() -> Array:
	var endpoints := _freight.needed()
	for key in state.auxiliary.connected_levels() + state.field_station.connected_levels():
		if key != str(state.level_id) and key not in endpoints:
			endpoints.append(key)
	if state.ports.needs_home() and "1" not in endpoints:
		endpoints.append("1")
	return endpoints


func _sync_endpoints() -> void:
	_endpoints = _active_endpoints()
	for key in _endpoints:
		if key != str(state.level_id) and not _remote.ensure(key, _regions):
			push_error("缺少已校验的运输区域 " + key)


func _route_freight(payload: Dictionary) -> Dictionary:
	var target = payload.get("target")
	if not target is int or target < 0 or target > unlocked_level or target == state.level_id:
		return _fail(&"freight_target")
	var key := str(target)
	var opened: bool = target > 0 and not _remote.running.has(key)
	if opened and not _remote.ensure(key, _regions):
		return _fail(&"freight_target")
	var error := _freight.configure(state, _remote.running, target, unlocked_level)
	if not error.is_empty():
		if opened:
			_remote.release(key)
		return _fail(error)
	_sync_endpoints()
	return _ok([{"type": &"dispatch_changed", "tick": state.tick,
		"payload": {"source": state.level_id, "target": target}}])


func gate_position() -> Vector2:
	return _gate_pos


func is_gate_active() -> bool:
	return _gate_active


# ================================================================ 入口 1：submit

func submit(command: Dictionary) -> Dictionary:
	# 只消费本次成功回执。来自行业等子系统的事件不经过 _ok，也不应重复进入逐步队列。
	var result := _submit(command)
	if result.ok and not _preview_level and not result.events.is_empty():
		state.journal.observe(state, _regions, _remote.running, result.events)
	return result


func _submit(command: Dictionary) -> Dictionary:
	if not (command.get("type") is String or command.get("type") is StringName) or not command.get("payload", {}) is Dictionary:
		return _fail(ERR_INVALID_PAYLOAD)

	var type := StringName(command.get("type", ""))
	var payload: Dictionary = command.get("payload", {})
	var emitted: Array = []

	match type:
		&"skimmer":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			return state.skimmer.command(state, map, payload)
		&"field_station":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			var result := state.field_station.command(state, map, payload)
			if result.ok and payload.get("action") in ["build", "remove"]:
				_sync_endpoints()
			return result
		&"auxiliary":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			var result := state.auxiliary.command(state, map, payload)
			if result.ok and payload.get("action") in ["connect", "remove"]:
				_sync_endpoints()
			return result
		&"sorting":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			var sorted := state.ports.command(state, map, payload)
			if sorted.ok:
				_sync_endpoints()
			return sorted
		&"build_refinery", &"connect_refinery", &"disconnect_refinery", &"collect_refinery", &"set_refinery":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			match type:
				&"build_refinery":
					return state.refineries.build(state, map, payload)
				&"connect_refinery":
					return state.refineries.connect_line(state, map, payload)
				&"disconnect_refinery":
					return state.refineries.disconnect_line(state, payload)
				&"collect_refinery":
					return state.refineries.collect(state, payload)
			return state.refineries.configure(state, payload)
		&"install_harvester", &"set_harvester":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			if type == &"install_harvester":
				return state.harvesters.install(state, payload)
			return state.harvesters.configure(state, payload)
		&"survey_recovery":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			return state.recovery.visit(state, _regions, _remote.running, map, payload, _freight.snapshot())
		&"set_guide":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			return state.journal.set_guide(state, payload)
		&"freight":
			return _route_freight(payload)
		CMD_SET_MOVE_INPUT:
			var dir = payload.get("direction", Vector2.ZERO)
			if not (dir is Vector2) or not _is_finite_vec(dir as Vector2):
				return _fail(ERR_INVALID_PAYLOAD)
			_move_input = (dir as Vector2).limit_length(1.0)
			# 纯意图，不产生位移，位移在 advance_to 里结算
			return _ok(emitted)

		CMD_UNLOAD_CARGO:
			return _do_unload(payload)

		CMD_CRAFT_DEVICE:
			return _do_craft(payload)

		&"water_module":
			var error := state.water.install(state, payload.get("module"))
			if not error.is_empty():
				return _fail(error)
			return _ok([{"type": &"module_installed", "tick": state.tick, "payload": {"gear": state.water.equipment}}])
		&"collect_output":
			return state.industry.collect(state, payload)
		&"manufacture":
			return state.industry.manufacture(state, payload)
		&"upgrade_workbench":
			return _track_change(state.industry.upgrade_workbench(state, payload))
		&"trade":
			return state.industry.trade(state, payload)
		&"merchant_sale":
			if _preview_level and payload.get("id") == "kelp_biomass":
				return _fail(ERR_INVALID_COMMAND)
			return state.merchants.sell(state, payload)
		&"merchant_buy":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			return state.merchants.buy(state, payload)
		&"merchant_order":
			return state.merchants.fulfill(state, payload)
		&"set_auto_sale":
			return state.merchants.set_auto_sale(state, payload)
		&"install_kelp_farm", &"set_kelp_farm":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			if type == &"install_kelp_farm":
				return state.kelp_farm.install(state, payload)
			return state.kelp_farm.configure(state, payload)
		&"harvest_kelp":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			return _track_change(state.ecology.harvest_kelp(state, map, payload))
		&"buy_specimen", &"refine_fiber":
			return state.ecology.command(state, type, payload)
		&"introduce_species", &"harvest_fiber":
			return _track_change(state.ecology.command(state, type, payload))
		&"install_filter":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			return _track_change(state.remediation.install(state, payload))
		&"power_install":
			return _track_change(state.power.install(state, payload))
		&"set_power":
			return _track_change(state.power.set_enabled(state, payload))
		&"set_biomass_fuel":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			return state.power.set_biomass_fuel(state, payload)
		&"blueprint", &"depot", &"connect_depot", &"move_depot", &"move_facility", &"device":
			return _automation_command(type, payload)
		CMD_UPGRADE:
			return _do_upgrade(payload)

		_:
			return _fail(ERR_INVALID_COMMAND)


## 成功命令的事件只通过原回执交付；不能再压入逐步事件队列。
func _track_change(result: Dictionary) -> Dictionary:
	if result.ok and not _preview_level:
		result.events.append_array(state.planet.advance(state, _regions, _remote.running, result.events))
	return result


func _automation_command(kind: StringName, payload: Dictionary) -> Dictionary:
	var error: StringName = &"invalid_payload"
	match kind:
		&"blueprint":
			error = state.industry.production.edit(payload)
		&"depot":
			if payload.get("position") is Vector2:
				error = state.logistics.build(state, map, payload.position)
		&"connect_depot":
			error = state.logistics.connect_depot(state, map, payload)
		&"move_depot":
			error = state.logistics.move_depot(state, map, payload)
		&"move_facility":
			error = Construction.move_facility(state, map, payload)
			if error.is_empty():
				_retarget_base()
		&"device":
			error = _configure_device(payload)
	if not error.is_empty():
		return _fail(error)
	return _ok([{"type": &"automation_changed", "tick": state.tick, "payload": {"kind": kind}}])


func _retarget_base() -> void:
	_land.clear()
	if _gate_active:
		_gate_pos = _first_facility().pos + Vector2(3, 0)
		_gate_inside = false
	# 返航路径以固定键 @home 缓存。只失效旧的返航路线，不重置载货、采集进度与废品预约。
	for device in state.devices.values():
		if device.path_target == "@home" or device.mode == "return":
			device.path = []
			device.path_target = ""
			device.stuck_ticks = 0


func _accessible(pos: Vector2) -> bool:
	if _land.is_empty():
		_land = map.reachable_from(Vector2i(_first_facility().pos))
		# 与基地连通的陆地是整支机队共用的寻路图。切区后随 _land 重建。
		_device_grid.region = Rect2i(0, 0, map.width, map.height)
		_device_grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
		_device_grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
		_device_grid.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
		_device_grid.update()
		_device_grid.fill_solid_region(_device_grid.region, true)
		for cell in _land:
			_device_grid.set_point_solid(cell, false)
	return _land.has(Vector2i(pos.floor()))


func _configure_device(p: Dictionary) -> StringName:
	var device := state.get_device(str(p.get("id", "")))
	if device.is_empty():
		return ERR_UNKNOWN_ENTITY
	var region := str(state.level_id)
	match p.get("action", ""):
		"upgrade":
			if device.grade >= Auto.UPGRADES.size():
				return ERR_UPGRADE_MAXED
			var price: int = Auto.UPGRADES[device.grade]
			if state.industry.coins < price:
				return &"insufficient_coins"
			state.industry.coins -= price
			device.grade += 1
			device.capacity += 1
			return &""
		"zone":
			var point = p.get("position")
			if not point is Vector2 or not point.is_finite() or not map.can_stand(point, 0.4) or not _accessible(point):
				return &"invalid_placement"
			device.zones[region] = {"x": point.x, "y": point.y}
		"clear_zone":
			device.zones.erase(region)
		"station":
			# 仅影响下一次换区，不打断当前任务或清空载货。
			device.stationed = not device.stationed
			return &""
		"pause":
			device.paused = not device.paused
		_:
			return ERR_INVALID_PAYLOAD
	_release_reservation(device.id)
	device.target_id = ""
	device.path = []
	device.work = 0
	return &""


func _do_upgrade(payload: Dictionary) -> Dictionary:
	var kind := str(payload.get("kind", ""))
	if not Rules.UPGRADE_KINDS.has(kind):
		return _fail(ERR_INVALID_PAYLOAD)

	var facility := _nearest_facility_in_range()
	if facility.is_empty():
		return _fail(ERR_OUT_OF_RANGE)

	var level := int(state.upgrades.get(kind, 0))
	if level >= UPGRADE_MAX_LEVEL:
		return _fail(ERR_UPGRADE_MAXED)

	var costs: Array = Rules.UPGRADE_COSTS[kind]
	var cost: Dictionary = costs[level]
	var payment = payload.get("payment", "materials")
	if payment == "coins":
		var price: int = IndustryRules.UPGRADE_PRICE[level]
		if state.industry.coins < price:
			return _fail(&"insufficient_coins")
		state.industry.coins -= price
	elif payment == "materials":
		if not state.spend_materials(cost):
			return _fail(ERR_INSUFFICIENT_MATERIALS)
	else:
		return _fail(ERR_INVALID_PAYLOAD)
	state.upgrades[kind] = level + 1

	# 货舱升级直接加容量，速度和磁力在读取时按等级换算
	if kind == "capacity":
		state.cargo_capacity += Rules.CAPACITY_PER_LEVEL

	var events: Array = [{
		"type": EV_UPGRADED,
		"tick": state.tick,
		"payload": {"kind": kind, "level": level + 1},
	}]
	# 命令类事件只通过返回值交出：既压进 _pending_events 又返回会让调用方
	# 分发一次、主循环再分发一次，同一条事件被记录两遍。
	return _ok(events)


## 制造价随已有机器数量递增：机器是帮手，不该让玩家挂机通关
func current_craft_cost(recipe_id: String) -> Dictionary:
	var recipe: Dictionary = Rules.RECIPES.get(recipe_id, {})
	var base: Dictionary = recipe.get("cost", {})
	var count := state.devices.size() + _parked.size()
	var mult := 1.0 + Rules.CRAFT_PRICE_STEP * float(count)
	var cost: Dictionary = {}
	for mat_id in base.keys():
		cost[mat_id] = int(ceil(float(base[mat_id]) * mult))
	return cost


## 当前等级的下一级成本，没有下一级时返回空字典
func next_upgrade_cost(kind: String) -> Dictionary:
	var level := int(state.upgrades.get(kind, 0))
	if level >= UPGRADE_MAX_LEVEL:
		return {}
	var costs: Array = Rules.UPGRADE_COSTS.get(kind, [])
	if level >= costs.size():
		return {}
	return costs[level].duplicate()


func _do_craft(payload: Dictionary) -> Dictionary:
	var recipe_id := str(payload.get("recipe_id", RECIPE_SWEEPER))
	if not Rules.RECIPES.has(recipe_id):
		return _fail(ERR_INVALID_PAYLOAD)

	# 制造要在处理场旁边，和设备交付点保持一致
	var facility := _nearest_facility_in_range()
	if facility.is_empty():
		return _fail(ERR_OUT_OF_RANGE)

	var recipe: Dictionary = Rules.RECIPES[recipe_id]
	var cost: Dictionary = current_craft_cost(recipe_id)
	if not state.can_afford(cost):
		return _fail(ERR_INSUFFICIENT_MATERIALS)

	var spawn = payload.get("position", facility.pos + Vector2(0.8, 0.8))
	if not spawn is Vector2 or not can_place_device(spawn, payload.has("position")):
		return _fail(&"invalid_placement")
	var serial := 0
	while state.devices.has("dev_%d" % serial) or _parked.has("dev_%d" % serial):
		serial += 1
	var device_id := "dev_%d" % serial
	state.spend_materials(cost)
	state.add_device(device_id, spawn, int(recipe["capacity"]))
	var events: Array = [{
		"type": EV_DEVICE_CRAFTED,
		"tick": state.tick,
		"payload": {"device_id": device_id, "recipe_id": recipe_id, "cost": cost},
	}]
	# 命令类事件只通过返回值交出：既压进 _pending_events 又返回会让调用方
	# 分发一次、主循环再分发一次，同一条事件被记录两遍。
	return _ok(events)


func can_place_device(pos: Vector2, check_occupancy := true) -> bool:
	if not pos.is_finite() or not map.can_stand(pos, 0.4):
		return false
	if check_occupancy:
		if state.water.active and pos.distance_to(WorldState.Water.SHORE) < 1.0:
			return false
		for depot in state.logistics.depots:
			if pos.distance_to(depot.pos) < 0.9:
				return false
		if pos.distance_to(state.robot.pos) < 0.8:
			return false
		for d in state.devices.values():
			if pos.distance_to(d.pos) < 0.8:
				return false
		var goal: Vector2 = _first_facility().pos
		if map.find_path(Vector2i(pos), Vector2i(goal)).is_empty():
			return false
	for f in state.facilities.values():
		if pos.distance_to(f.pos) < 0.8:
			return false
	return true


func _nearest_facility_in_range() -> Dictionary:
	var best: Dictionary = {}
	var best_d := 1e9
	for facility_id in state.facilities.keys():
		var f: Dictionary = state.facilities[facility_id]
		var d: float = state.robot["pos"].distance_to(f["pos"])
		if d <= UNLOAD_RANGE && d < best_d:
			best_d = d
			best = f
	return best


func _do_unload(payload: Dictionary) -> Dictionary:
	var facility_id := str(payload.get("facility_id", ""))
	if state.facilities.is_empty() or facility_id.is_empty():
		return _fail(ERR_INVALID_PAYLOAD)

	var facility: Dictionary = state.get_facility(facility_id)
	if facility.is_empty():
		return _fail(ERR_UNKNOWN_ENTITY)

	if state.robot["pos"].distance_to(facility["pos"]) > UNLOAD_RANGE:
		return _fail(ERR_OUT_OF_RANGE)

	if state.cargo.is_empty():
		return _fail(ERR_EMPTY_CARGO)

	var batch := state.transfer_batch(state.cargo, facility)
	var moved: Array = batch.moved
	if moved.is_empty():
		if not batch.accepted and facility_id != WorldState.Water.WET:
			for id in state.cargo:
				if WorldState.Water.GOODS.has(id):
					return _fail(&"wet_only")
		return _fail(ERR_OUTPUT_FULL if batch.accepted else ERR_NO_ACCEPTED_ITEMS)

	# 临时扩容在上交后失效
	if state.cargo.is_empty():
		state.temp_capacity = 0
		if state.active_buffs.has("capacity"):
			state.active_buffs.erase("capacity")

	var events: Array = [{
		"type": EV_CARGO_UNLOADED,
		"tick": state.tick,
		"payload": {"facility_id": facility_id, "moved": moved, "materials": {}},
	}]
	var result := _ok(events)
	result.data = events[0].payload.duplicate(true)
	return result


# ================================================================ 入口 2：advance_to

func advance_to(target_tick: int) -> Array:
	# 不越过快照、电网和生境共用的可恢复步号上限。
	target_tick = mini(target_tick, WorldState.MAX_TICK)
	if target_tick <= state.tick:
		return []

	var produced: Array = []
	while state.tick < target_tick:
		_step_once()
		produced.append_array(_drain_pending())
	return produced


func _step_once() -> void:
	state.tick += 1
	var before: Vector2 = state.robot.pos
	_step_move()
	if state.robot.pos != before:
		_cross_road(before)
	_step_pickup()
	if not _step_automation():
		push_error("自动化调度失败 tick=%d" % state.tick)
	_step_buffs_and_level()


## 在线和离线共用完全相同的自动系统。玩家运动/吸附在此前，玩家专属效果在此后。
func _step_automation(first_event := 0, offline := false) -> bool:
	_step_devices()
	_remote.step_devices(state, _pending_events)
	# 玩家已先尝试拾取；水面机每步只由全局真实航图调度一次，再采样水质。
	if not _preview_level and not state.skimmer.step(state, _pending_events):
		return false
	# 栖地采样包含驻留机本步清理。远区休眠不能停表，也不能另开一份种群。
	if not state.ecology.advance(state, _remote.running):
		return false
	if not _endpoints.is_empty():
		var first := _pending_events.size()
		_freight.step(state, _remote.running, _pending_events)
		if _pending_events.size() != first:
			_endpoints = _active_endpoints()
	if not _step_industry():
		return false
	# 全星球共用一个销售窗口。先完成本步制造和物流，再按可用量卖出。
	if state.tick % WorldState.Merchants.AUTO_TICKS == 0:
		_pending_events.append_array(state.merchants.step_auto(state))
	# 在线包含本步玩家拾取，离线只看当前切片内本步新增的事件。
	if not _preview_level:
		_pending_events.append_array(state.planet.advance(state, _regions, _remote.running, _pending_events, first_event))
		if _pending_events.size() > first_event:
			state.journal.observe(state, _regions, _remote.running, _pending_events, first_event, offline)
	return true


## 仅供离线事务持有的候选副本使用。失败整份丢弃，事件按小片移交，不保留 12 小时的日志。
func _advance_automation(first: int, last: int) -> Dictionary:
	if first != state.tick or last <= first or last - first > OFFLINE_SLICE \
			or last > WorldState.MAX_TICK or not _pending_events.is_empty():
		return {"ok": false, "code": &"invalid_interval"}
	for tick in range(first + 1, last + 1):
		state.tick = tick
		if not _step_automation(_pending_events.size(), true):
			return {"ok": false, "code": &"automation_failed"}
		# 已激活的限时处理倍率在本步加工后到期。不新增或拾取道具，不修机、不进闸。
		state.age_pickups()
		state.age_buffs()
	return {"ok": true, "tick": state.tick, "events": _drain_pending()}


## 只在确实没有逐步工作时快进。若有自动销售规则，最多到下一次交易；成交可能
## 释放成品仓位或消耗原料，下一片必须重新判定。任何不能证明的情况均回到逐步内核。
func _automation_idle_until(limit: int) -> int:
	var now := state.tick
	if limit <= now or limit > WorldState.MAX_TICK or limit - now > OfflinePolicy.MAX_SECONDS * STEPS_PER_SECOND \
			or not _pending_events.is_empty() \
			or not state.devices.is_empty() or not _endpoints.is_empty() or not state.pickups.is_empty() \
			or not state.logistics.depots.is_empty() or state.ports.needs_home() \
			or not _remote.can_idle_skip(_regions):
		return now
	for id in state.active_buffs:
		if not state.buff_defs.get(id, {}).get("until_event", false):
			return now
	for f in state.facilities.values():
		if not f.input.is_empty() or not f.job.is_empty():
			return now
	var wet: Dictionary = state.water.station
	# 只为已证成的整批堵塞放宽空输入条件。任何仍在制、会变的增益、可能清出成品的实体线路都走逐步。
	if not wet.job.is_empty() or (not wet.input.is_empty() and
			(not state.active_buffs.is_empty() or not state.water.skimmer_station_stalled(state))) \
			or not state.industry.production.can_idle_skip(state) or not state.ecology.can_idle_skip(state) \
			or not state.refineries.can_idle_skip() or not state.auxiliary.can_idle_skip(state) \
			or not state.field_station.can_idle_skip(state) \
			or not state.skimmer.can_idle_skip(state):
		return now
	if not state.merchants.trade_snapshot(now).rules.is_empty():
		var interval := WorldState.Merchants.AUTO_TICKS
		return mini(limit, now + interval - now % interval)
	return limit


func _advance_idle(first: int, last: int) -> Dictionary:
	if first != state.tick or last <= first or _automation_idle_until(last) != last:
		return {"ok": false, "code": &"not_idle"}
	state.tick = last
	if not state.ecology.skip_idle(state, last - first) or not state.power.advance_idle(state, first) \
			or not state.skimmer.advance_idle(state, first):
		return {"ok": false, "code": &"idle_clock_failed"}
	if last % WorldState.Merchants.AUTO_TICKS == 0:
		_pending_events.append_array(state.merchants.step_auto(state))
		if not _preview_level and not _pending_events.is_empty():
			state.journal.observe(state, _regions, _remote.running, _pending_events, 0, true)
	return {"ok": true, "tick": last, "events": _drain_pending()}


## 先锁住真实用料和仓位，再给全星球调度一次。制造的有机原料预留优先于新启炉。
func _step_industry() -> bool:
	var local := []
	for f in state.facilities.values():
		if Recycling.prepare(state, f):
			local.append(f)
	var wet := state.water.prepare(state)
	var remote := _remote.prepare(state, _regions, _endpoints)
	var automatic := state.industry.production.prepare(state)
	var lines := local.size() + int(wet) + remote + int(automatic)
	# 两岸采收共查一次真实生境；独立计数，不能挤占普通线的数量上限。
	var cutting := state.harvesters.prepare(state)
	if cutting < 0:
		return false
	# 先锁住制造图纸，再按区序扣除精炼原料。本步新采的纤维不追领工作量。
	var refining := state.refineries.prepare(state)
	if refining < 0:
		return false
	var auxiliary := 0 if _preview_level else state.auxiliary.prepare(state)
	if auxiliary < 0:
		return false
	var marine := state.kelp_farm.prepare(state)
	if marine < 0:
		return false
	var dispatch := state.power.step(state, lines, cutting, refining, auxiliary, marine)
	if not dispatch.ok:
		return false
	var work_units: int = dispatch.work_units
	for f in local:
		var produced := Recycling.consume(state, f, work_units)
		if not produced.is_empty():
			_pending_events.append({"type": &"batch_completed", "tick": state.tick,
				"payload": {"facility_id": f.id, "materials": produced}})
	if wet:
		state.water.consume(state, _pending_events, work_units)
	# 物流不受断电影响。刚入库的材料从下一次调度起可用于新批次，不能追领本步工作量。
	state.logistics.step(state, _pending_events, state.ports.managed(state.level_id))
	_remote.consume(state, _regions, _pending_events, work_units, _endpoints)
	# 普通处理场先实际出料；全局水站和实体分拣每步各由主世界调度一次。
	if not _preview_level and not state.ports.step(state, _remote.running, _pending_events):
		return false
	if automatic:
		var finished := state.industry.production.consume(state, work_units)
		if not finished.is_empty():
			_pending_events.append({"type": &"auto_finished", "tick": state.tick, "payload": finished})
	# 断电只停加工，不截断独立货线上的在途树脂。
	if not state.refineries.consume(state, work_units, _pending_events) \
			or (not _preview_level and not state.auxiliary.consume(state, work_units, _pending_events)):
		return false
	if not _preview_level and not state.auxiliary.transport(state, _remote.running, _pending_events):
		return false
	# 末端交货晚于本步开工与辅台分料，下一步起普通场才能使用新货。
	if not _preview_level and not state.field_station.transport(state, _remote.running, _pending_events):
		return false
	return state.harvesters.consume(state, work_units, _pending_events) \
		and state.kelp_farm.consume(state, work_units, _pending_events)


func _can_drive(point: Vector2, radius: float) -> bool:
	var road := Roads.crossing(state.water.roads, point, radius, state.water.equipment > 0)
	if road.is_empty():
		return state.water.can_stand(map, point, radius, true)
	if road.target > unlocked_level:
		state.water.hint = "%02d 区未开放 · 先清理并过闸" % road.target
		return false
	var limit: int = road.base + state.capacity_effective() - state.base_capacity
	if state.used_capacity() > limit:
		state.water.hint = "邻区限载 %d · 请先卸货" % limit
		return false
	for id in WorldState.Water.GOODS:
		if state.cargo.has(id):
			state.water.hint = "水域专属件请先送回水域站"
			return false
	return true


func _cross_road(before: Vector2) -> void:
	var road := Roads.crossing(state.water.roads, state.robot.pos, state.robot.radius, state.water.equipment > 0)
	if road.is_empty():
		return
	var from := state.level_id
	var landing: Vector2 = state.robot.pos - Vector2(road.dir) * Roads.SIZE
	# 向西或向北刚刚越线时，浮点舍入可能将落点写成无效的 64.0。
	landing = landing.clamp(Vector2.ZERO, Vector2.ONE * (Roads.SIZE - 0.00001))
	var direction := _move_input
	var velocity := _velocity
	var timer := _buff_timer
	var cfg := ConfigLoader.load_level_config(road.target - 1, state.world_seed)
	var result := _change_level(cfg, false, landing)
	if not result.ok:
		state.robot.pos = before
		state.water.hint = "邻区载入失败"
		return
	_move_input = direction
	_velocity = velocity if velocity != Vector2.ZERO else direction * ROBOT_SPEED
	_buff_timer = timer
	_pending_events.append({"type": &"road_crossed", "tick": state.tick,
		"payload": {"from": from, "level_id": state.level_id, "carried": state.used_capacity()}})


func _step_move() -> void:
	state.water.hint = ""
	if _slippery:
		_step_move_slippery()
		return
	if _move_input == Vector2.ZERO:
		return
	var speed := ROBOT_SPEED * state.buff_mult("speed") * _speed_upgrade_mult()
	var delta := _move_input * (speed / float(STEPS_PER_SECOND))
	var pos: Vector2 = state.robot["pos"]
	var radius := float(state.robot.get("radius", 0.4))

	# 分轴推进，撞墙时保留另一轴的位移，手感更顺
	var next_x := Vector2(pos.x + delta.x, pos.y)
	if _can_drive(next_x, radius):
		pos = next_x
	var next_y := Vector2(pos.x, pos.y + delta.y)
	if _can_drive(next_y, radius):
		pos = next_y

	state.robot["pos"] = pos


## 冰面：输入改变的是加速度，松手后靠惯性滑行并逐渐减速
func _step_move_slippery() -> void:
	var speed := ROBOT_SPEED * state.buff_mult("speed") * _speed_upgrade_mult()
	var target_vel := _move_input * speed

	if _move_input.length() > 0.05:
		# 踩到冰面时，加速比平地慢，方向也不会立刻改变
		_velocity = _velocity.lerp(target_vel, 0.16)
	else:
		# 松手后缓慢滑行，靠摩擦停下
		_velocity = _velocity.lerp(Vector2.ZERO, 0.028)

	if _velocity.length() < 0.05:
		_velocity = Vector2.ZERO
		return

	var delta := _velocity / float(STEPS_PER_SECOND)
	var pos: Vector2 = state.robot["pos"]
	var radius := float(state.robot.get("radius", 0.4))

	var next_x := Vector2(pos.x + delta.x, pos.y)
	if _can_drive(next_x, radius):
		pos = next_x
	else:
		_velocity.x = 0.0
	var next_y := Vector2(pos.x, pos.y + delta.y)
	if _can_drive(next_y, radius):
		pos = next_y
	else:
		_velocity.y = 0.0

	state.robot["pos"] = pos


func _step_pickup() -> void:
	var pos: Vector2 = state.robot["pos"]
	var radius := PICKUP_RADIUS * state.buff_mult("radius") * _magnet_upgrade_mult()
	state.water.collect(state, radius, _pending_events)
	if state.water.form(pos) != WorldState.Water.LAND:
		return
	var candidates := state.query_wastes_near(pos, radius)
	if candidates.is_empty():
		return

	# 一次把范围内装得下的全都卷走，做出"成片清扫"的手感，
	# 而不是一件一件消失。顺序按距离 → id 稳定排列。
	for row in candidates:
		var waste_id: String = row["id"]
		var waste: Dictionary = state.get_waste(waste_id)
		if waste.is_empty():
			continue
		var item_id := str(waste["item_id"])
		var unit := state.unit_of(item_id)
		# 容量不足时跳过整件，不拆分，移动不受影响
		if state.remaining_capacity() < unit:
			continue
		if not state.take_one_waste(waste_id):
			continue
		state.add_cargo(item_id, 1)
		_pending_events.append({
			"type": EV_WASTE_COLLECTED,
			"tick": state.tick,
			"payload": {
				"waste_id": waste_id,
				"item_id": item_id,
				"quantity": 1,
				"position": waste["pos"],
			},
		})


## 自动清扫机：找最近的垃圾 → 采满 → 回处理场交料。
## 这是玩家第一件"替我干活"的东西，也是循环闭合的关键。
func _step_devices() -> void:
	if state.devices.is_empty():
		return
	var ids: Array = state.devices.keys()
	ids.sort()
	for device_id in ids:
		if not state.devices.has(device_id):
			continue
		_tick_device(state.devices[device_id])


## 找某个位置附近、装得下的最近一件垃圾。
## 跳过被别的机器预约的目标，以及这台机器判定"走不到"的垃圾。
func _valid_target(device: Dictionary, w: Dictionary) -> bool:
	if not _accessible(w.pos):
		return false
	var f := _first_facility()
	if not state.item_materials.has(w.item_id) or (not f.accepted_items.is_empty() and not f.accepted_items.has(w.item_id)):
		return false
	var zone: Dictionary = device.zones.get(str(state.level_id), {})
	return zone.is_empty() or Vector2(zone.x, zone.y).distance_to(w.pos) <= Auto.RANGES[device.grade]


func _nearest_unreserved_within(center: Vector2, radius: float, capacity_left: int,
		base: Vector2, min_base_dist: float, device: Dictionary) -> Dictionary:
	var dev_id := str(device["id"])
	var rows := state.query_wastes_near(center, radius)
	for row in rows:
		var r: Dictionary = row
		var waste_id := str(r["id"])
		var w: Dictionary = state.get_waste(waste_id)
		if w.is_empty():
			continue
		var owner := str(_reserved.get(waste_id, ""))
		if not owner.is_empty() && owner != dev_id:
			continue
		if _is_avoided(device, waste_id):
			continue
		var unit := state.unit_of(str(w["item_id"]))
		if unit > capacity_left:
			continue
		if not _valid_target(device, w):
			continue
		if not device.zones.has(str(state.level_id)) and min_base_dist > 0.0 && base.distance_to(w["pos"]) < min_base_dist:
			continue
		return {"id": waste_id, "pos": r["pos"], "unit": unit}
	return {}


## 先领远处任务，剩余可选目标都在基地附近时就近收尾。手动作业区始终优先。
func _farthest_unreserved_from(base: Vector2, capacity_left: int,
		min_base_dist: float, device: Dictionary) -> Dictionary:
	var dev_id := str(device["id"])
	var best: Dictionary = {}
	var best_d := -1.0
	var nearby := {}
	var nearest := INF
	var has_distant := false
	var free_roam: bool = not device.zones.has(str(state.level_id))
	for waste_id in state.wastes.keys():
		var wid := str(waste_id)
		var owner := str(_reserved.get(wid, ""))
		if not owner.is_empty() && owner != dev_id:
			continue
		if _is_avoided(device, wid):
			continue
		var w: Dictionary = state.wastes[waste_id]
		var unit := state.unit_of(str(w["item_id"]))
		if unit > device.capacity or not _valid_target(device, w):
			continue
		var d: float = base.distance_to(w["pos"])
		if free_roam and d < min_base_dist:
			var distance: float = device.pos.distance_squared_to(w.pos)
			if unit <= capacity_left and distance < nearest:
				nearest = distance
				nearby = {"id": wid, "pos": w.pos, "unit": unit}
			continue
		has_distant = true
		if unit <= capacity_left and d > best_d:
			best_d = d
			best = {"id": wid, "pos": w["pos"], "unit": unit}
	return best if has_distant else nearby


func _is_avoided(device: Dictionary, waste_id: String) -> bool:
	var avoid: Dictionary = device.get("avoid", {})
	if not avoid.has(waste_id):
		return false
	return int(avoid[waste_id]) > state.tick


## 清理过期的拉黑记录，避免字典越攒越大
func _prune_avoid(device: Dictionary) -> void:
	var avoid: Dictionary = device.get("avoid", {})
	if avoid.is_empty():
		return
	var drop: Array = []
	for waste_id in avoid.keys():
		if int(avoid[waste_id]) <= state.tick:
			drop.append(waste_id)
	for waste_id in drop:
		avoid.erase(waste_id)
	device["avoid"] = avoid


func _release_reservation(dev_id: String) -> void:
	var drop: Array = []
	for waste_id in _reserved.keys():
		if str(_reserved[waste_id]) == dev_id:
			drop.append(waste_id)
	for waste_id in drop:
		_reserved.erase(waste_id)


func _claim(waste_id: String, dev_id: String, device: Dictionary) -> void:
	_reserved[waste_id] = dev_id
	device["target_id"] = waste_id


## 当前应该追哪一件垃圾：先粘住已预约的，再顺手捡，最后去远征
func _pick_target(device: Dictionary, capacity_left: int, base: Vector2, pos: Vector2) -> Dictionary:
	var dev_id := str(device["id"])
	_prune_avoid(device)

	var keep := str(device.get("target_id", ""))
	if not keep.is_empty() and state.has_waste(keep) and not _is_avoided(device, keep):
		var owner := str(_reserved.get(keep, ""))
		if owner.is_empty() || owner == dev_id:
			var w: Dictionary = state.get_waste(keep)
			var unit := state.unit_of(str(w["item_id"]))
			if unit <= capacity_left and _valid_target(device, w):
				_reserved[keep] = dev_id
				return {"id": keep, "pos": w["pos"], "unit": unit}

	if not keep.is_empty():
		_release_reservation(dev_id)
	device["target_id"] = ""
	device.work = 0
	# 满舱和全部已预约时无需反复扫描全图。
	if capacity_left <= 0 or _reserved.size() == state.wastes.size():
		return {}

	var near := _nearest_unreserved_within(pos, 4.0, capacity_left, base,
		DEVICE_IGNORE_NEAR_BASE, device)
	if not near.is_empty():
		_claim(str(near["id"]), dev_id, device)
		return near

	var far := _farthest_unreserved_from(base, capacity_left, DEVICE_IGNORE_NEAR_BASE, device)
	if not far.is_empty():
		_claim(str(far["id"]), dev_id, device)
		return far

	return {}


func _tick_device(device: Dictionary) -> void:
	var facility := _first_facility()
	if facility.is_empty():
		return

	var pos: Vector2 = device["pos"]
	var base: Vector2 = facility["pos"]
	var dev_id := str(device["id"])
	var cargo_used := int(device.get("cargo_used", 0))
	var capacity := int(device.get("capacity", 6))
	var capacity_left := capacity - cargo_used

	# 既没货、场上也没垃圾：释放预约后回基地待命，不要杵在原地
	if cargo_used <= 0 && state.wastes.is_empty():
		if not device.target_id.is_empty():
			_release_reservation(dev_id)
			device.target_id = ""
		if pos.distance_to(base) > Rules.DEVICE_DEPOSIT_RANGE * 1.5:
			device["mode"] = "return"
			_move_via_path(device, base, "@home", Auto.SPEED[device.grade])
			_check_stuck(device)
		else:
			device["mode"] = "idle"
		return

	# 返航中的余货先交清，避免处理场堵塞时逐帧扫描整张地图。
	var unloading: bool = device.mode == "return" and cargo_used > 0
	var target := {} if device.paused or unloading else _pick_target(device, capacity_left, base, pos)
	# 满载、剩余空间装不下整件或没有可领任务时回场。
	if target.is_empty():
		if cargo_used > 0 or pos.distance_to(base) > Rules.DEVICE_DEPOSIT_RANGE * 1.5:
			device["mode"] = "return"
			if pos.distance_to(base) <= Rules.DEVICE_DEPOSIT_RANGE and map.clear_segment(pos, base):
				if cargo_used > 0:
					_device_deposit(device, facility)
				else:
					device["mode"] = "idle"
			else:
				_move_via_path(device, base, "@home", Auto.SPEED[device.grade])
				_check_stuck(device)
		else:
			device["mode"] = "idle"
		return

	var target_pos: Vector2 = target["pos"]
	var target_id := str(target["id"])
	var target_unit := int(target["unit"])

	# 够得着就收，够不着就走
	if pos.distance_to(target_pos) <= Rules.DEVICE_PICKUP_RADIUS and map.clear_segment(pos, target_pos):
		device.mode = "collect"
		device.work += 1
		if device.work < Auto.PICK_TICKS[device.grade]:
			return
		device.work = 0
		var target_waste: Dictionary = state.get_waste(target_id)
		if target_waste.is_empty():
			return
		var target_item := str(target_waste["item_id"])
		if state.take_one_waste(target_id):
			state.device_add_cargo(device, target_item, target_unit)
			# 拿到就释放预约，别的机器可以来接手下一件
			_reserved.erase(target_id)
			device["target_id"] = ""
			_pending_events.append({
				"type": EV_DEVICE_COLLECTED,
				"tick": state.tick,
				"payload": {
					"device_id": device["id"], "level_id": state.level_id,
					"waste_id": target_id,
					"item_id": target_item,
					"position": target_pos,
				},
			})
		return

	device["mode"] = "collect"
	_move_towards(device, target_pos, target_id, Auto.SPEED[device.grade])
	_check_stuck(device)


## 卡死检测：连续一段时间几乎没位移，就认定这个目标到不了，换个目标
func _check_stuck(device: Dictionary) -> void:
	var pos: Vector2 = device["pos"]
	var last: Vector2 = device.get("last_pos", pos)
	var moved := last.distance_to(pos)
	device["last_pos"] = pos
	if moved < 0.02:
		device["stuck_ticks"] = int(device.get("stuck_ticks", 0)) + 1
	else:
		device["stuck_ticks"] = 0
	if int(device.get("stuck_ticks", 0)) > 60:
		_avoid_target(device, str(device.get("target_id", "")))


## 追踪格心，允许对角线但不切墙角。从任意摆放点或读档位置先回到所在格中心。
func _move_via_path(device: Dictionary, target: Vector2, key: String, speed: float) -> bool:
	var pos: Vector2 = device.pos
	if device.path_target != key or device.path.is_empty():
		if not _accessible(target) or not _accessible(pos):
			return false
		device.path_target = key
		device.path = _device_grid.get_id_path(Vector2i(pos.floor()), Vector2i(target.floor()))
		if device.path.is_empty():
			return false
	var path: Array = device.path
	# 半径 0.4，拐弯前距格心至多 0.05，给墙边预留容差。
	while not path.is_empty():
		var waypoint := Vector2(path.front()) + Vector2.ONE * 0.5
		if pos.distance_to(waypoint) > 0.05:
			_move_entity(device, waypoint, speed)
			return true
		path.pop_front()
	_move_entity(device, target, speed)
	return true


## 朝垃圾移动；走不通就把这件垃圾拉黑，换下一个
func _move_towards(device: Dictionary, target: Vector2, target_id: String, speed: float) -> void:
	if not _move_via_path(device, target, target_id, speed):
		_avoid_target(device, target_id)


## 把一件到不了的垃圾对这台机器拉黑一段时间，避免反复扑上去
func _avoid_target(device: Dictionary, waste_id: String) -> void:
	if waste_id.is_empty():
		return
	var avoid: Dictionary = device.get("avoid", {})
	avoid[waste_id] = state.tick + 900
	device["avoid"] = avoid
	device["path"] = []
	device["path_target"] = ""
	device["target_id"] = ""
	device["stuck_ticks"] = 0
	_reserved.erase(waste_id)


func _device_deposit(device: Dictionary, facility: Dictionary) -> void:
	var batch := state.transfer_batch(device.cargo, facility)
	var moved: Array = batch.moved
	if moved.is_empty():
		device.mode = "return"
		return
	for row in moved:
		device.cargo_used -= state.unit_of(row.item_id) * int(row.quantity)
	device.mode = "idle" if device.cargo_used == 0 else "return"
	_pending_events.append({
		"type": EV_DEVICE_DEPOSIT,
		"tick": state.tick,
		"payload": {
			"device_id": device["id"], "level_id": state.level_id,
			"facility_id": facility["id"],
			"moved": moved,
			"materials": {},
		},
	})


func _first_facility() -> Dictionary:
	for facility_id in state.facilities.keys():
		return state.facilities[facility_id]
	return {}


## 供机器人和设备共用的直线移动 + 碰撞
func _move_entity(entity: Dictionary, target: Vector2, speed: float) -> void:
	var pos: Vector2 = entity["pos"]
	var dir := (target - pos)
	if dir.length() < 0.001:
		return
	var delta := dir.limit_length(speed / float(STEPS_PER_SECOND))
	var radius := 0.4

	var next_x := Vector2(pos.x + delta.x, pos.y)
	if map.can_stand(next_x, radius):
		pos = next_x
	var next_y := Vector2(pos.x, pos.y + delta.y)
	if map.can_stand(next_y, radius):
		pos = next_y
	entity["pos"] = pos


func _drain_pending() -> Array:
	if _pending_events.is_empty():
		return []
	var out := _pending_events.duplicate(true)
	_pending_events.clear()
	return out


# ---------------------------------------------------------------- 增益与地块

func _step_buffs_and_level() -> void:
	# 拾取物寿命
	state.age_pickups()

	# 生效中的增益倒计时
	var expired_kinds := state.age_buffs()
	for kind in expired_kinds:
		_pending_events.append({
			"type": EV_BUFF_EXPIRED,
			"tick": state.tick,
			"payload": {"kind": kind},
		})

	# 定时刷出新的增益/减益
	if not state.buff_defs.is_empty():
		_buff_timer += 1.0 / float(STEPS_PER_SECOND)
		var interval := float(_buff_config.get("spawn_interval", 11.0))
		if _buff_timer >= interval:
			_buff_timer = 0.0
			_spawn_buff_pickup()

	# 玩家踩到就生效
	_collect_pickup_near_robot()

	# 在处理场旁边修机：每秒回 5 点完整度
	if state.hp < state.hp_max:
		var facility_regen := _first_facility()
		if not facility_regen.is_empty():
			if state.robot["pos"].distance_to(facility_regen["pos"]) <= UNLOAD_RANGE:
				state.hp = mini(state.hp_max, state.hp + 1)

	# 清干净后开闸口，走上去进下一块地
	if not _gate_active and state.wastes.is_empty() and state.initial_waste_count > 0:
		var facility := _first_facility()
		if not facility.is_empty():
			_gate_pos = facility["pos"] + Vector2(3.0, 0.0)
			_gate_active = true
			_pending_events.append({
				"type": EV_LEVEL_CLEARED,
				"tick": state.tick,
				"payload": {"level_id": state.level_id, "gate": _gate_pos},
			})

	if _gate_active:
		var inside: bool = state.cargo.is_empty() and state.robot.pos.distance_to(_gate_pos) <= GATE_RANGE
		if inside and not _gate_inside:
			var count := ConfigLoader.load_level_list().size()
			unlocked_level = maxi(unlocked_level, mini(state.level_id + 1, count))
			_pending_events.append({
				"type": EV_LEVEL_GATE_REACHED, "tick": state.tick,
				"payload": {"level_id": state.level_id, "final": state.level_id == count},
			})
		_gate_inside = inside


## 确定性随机：同一 tick 与 salt 得到同一结果，存档重放不会错位
func _rand01(salt: int) -> float:
	var n: int = state.tick * 2654435761 + salt * 40503
	n = (n ^ (n >> 13)) * 1274126177
	return float(abs(n) & 0xFFFF) / 65535.0


func _spawn_buff_pickup() -> void:
	var max_pickups := int(_buff_config.get("max_pickups", 5))
	if state.pickups.size() >= max_pickups:
		return

	# 按权重挑一种
	var kinds: Array = state.buff_defs.keys()
	kinds.sort()
	var total_weight := 0.0
	for kind in kinds:
		var def: Dictionary = state.buff_defs[kind]
		total_weight += float(def.get("weight", 1))
	if total_weight <= 0.0:
		return
	var roll := _rand01(11) * total_weight
	var chosen := str(kinds[0])
	for kind in kinds:
		var def: Dictionary = state.buff_defs[kind]
		roll -= float(def.get("weight", 1))
		if roll <= 0.0:
			chosen = str(kind)
			break

	# 按增益类型决定刷在哪：扩容去垃圾密集处，加速一半在基地旁一半在远区
	var chosen_def: Dictionary = state.buff_defs.get(chosen, {})
	var rule := str(chosen_def.get("spawn_rule", "anywhere"))
	var base_pos := Vector2(32.0, 32.0)
	var facility_for_rule := _first_facility()
	if not facility_for_rule.is_empty():
		base_pos = facility_for_rule["pos"]

	for attempt in range(36):
		var candidate := Vector2.ZERO
		if rule == "near_waste" and not state.wastes.is_empty():
			var keys: Array = state.wastes.keys()
			var pick: Dictionary = state.wastes[keys[_rand_index(keys.size(), attempt)]]
			candidate = pick["pos"] + Vector2(_rand01(71 + attempt) * 3.0 - 1.5,
				_rand01(89 + attempt) * 3.0 - 1.5)
		elif rule == "split":
			if attempt % 2 == 0:
				var ang := _rand01(101 + attempt) * TAU
				candidate = base_pos + Vector2(cos(ang), sin(ang)) * (4.0 + _rand01(113 + attempt) * 9.0)
			else:
				candidate = Vector2(3.0 + _rand01(37 + attempt) * 58.0,
					23.0 + _rand01(53 + attempt) * 38.0)
		else:
			candidate = Vector2(3.0 + _rand01(37 + attempt) * 58.0,
				23.0 + _rand01(53 + attempt) * 38.0)

		if not map.can_stand(candidate, 0.5):
			continue
		if candidate.distance_to(state.robot["pos"]) < 3.0:
			continue
		# 不要扎堆：彼此至少隔开 6 格
		if _too_close_to_pickup(candidate, 6.0):
			continue
		var from_base := candidate.distance_to(base_pos)
		if rule == "split" && attempt % 2 == 0 && from_base > 15.0:
			continue
		if rule == "split" && attempt % 2 == 1 && from_base < 12.0:
			continue
		if rule == "far" && from_base < 14.0:
			continue
		state.add_pickup("pk_%d_%d" % [state.tick, attempt], chosen, candidate,
			_pickup_lifetime_ticks)
		return


func _too_close_to_pickup(pos: Vector2, min_dist: float) -> bool:
	for pickup_id in state.pickups.keys():
		var p: Dictionary = state.pickups[pickup_id]
		if pos.distance_to(p["pos"]) < min_dist:
			return true
	return false


func _rand_index(count: int, salt: int) -> int:
	if count <= 0:
		return 0
	return int(_rand01(211 + salt * 7) * float(count)) % count


func _collect_pickup_near_robot() -> void:
	if state.pickups.is_empty():
		return
	var radius := float(_buff_config.get("pickup_radius", 0.9))
	var pos: Vector2 = state.robot["pos"]
	var taken: Array = []
	for pickup_id in state.pickups.keys():
		var p: Dictionary = state.pickups[pickup_id]
		if pos.distance_to(p["pos"]) <= radius:
			taken.append(pickup_id)

	for pickup_id in taken:
		var p: Dictionary = state.pickups[pickup_id]
		var kind := str(p["kind"])
		state.remove_pickup(pickup_id)
		state.apply_buff(kind)
		_apply_buff_effect(kind)
		_pending_events.append({
			"type": EV_BUFF_GAINED,
			"tick": state.tick,
			"payload": {
				"kind": kind,
				"is_debuff": bool(p["is_debuff"]),
				"position": p["pos"],
			},
		})


## 一次性的增益效果（持续型的效果走 buff_mult）
func _apply_buff_effect(kind: String) -> void:
	var def: Dictionary = state.buff_defs.get(kind, {})
	var bonus := int(def.get("bonus_capacity", 0))
	if bonus > 0:
		state.temp_capacity += bonus

	var damage := int(def.get("damage", 0))
	if damage > 0:
		state.hp = maxi(0, state.hp - damage)
		if state.hp <= 0:
			_force_return_home()


## 机体被打空：强制回处理场维修，不没收货舱，只损失时间
func _force_return_home() -> void:
	var facility := _first_facility()
	if facility.is_empty():
		return
	state.robot["pos"] = facility["pos"] + Vector2(0.0, 1.2)
	state.hp = int(float(state.hp_max) * 0.4)
	_move_input = Vector2.ZERO
	_pending_events.append({
		"type": EV_OVERLOADED,
		"tick": state.tick,
		"payload": {"hp": state.hp},
	})


# ================================================================ 入口 3：query

func _directions(goal: int) -> Dictionary:
	var minimum := state.used_capacity() - state.capacity_effective() + state.base_capacity
	var hops := Roads.route(state.level_id, goal, unlocked_level, minimum)
	if goal != state.level_id and hops.is_empty():
		return {"blocked": true} if goal > 0 and goal <= unlocked_level else {}
	var pos: Vector2 = state.robot.pos
	var path := []
	if state.water.form(pos) == 0 and pos.x >= 0:
		if goal == state.level_id:
			var nav: TestMap = state.water.navigation_map(map)
			for cell in nav.find_path(Vector2i(pos), Vector2i(_first_facility().pos), false):
				path.append(Vector2(cell) + Vector2.ONE * 0.5)
		else:
			for side in state.water.roads:
				if side.target == hops[0]:
					path = state.water.path_to_edge(map, pos, side)
					break
	return {"goal": goal, "hops": hops, "path": path}


func _kelp_view() -> Dictionary:
	if _preview_level:
		return {}
	var data := state.ecology.kelp_view(state, map)
	if not data.is_empty():
		data["sale_offer"] = state.merchants.kelp_offer(state)
		data["farm"] = state.kelp_farm.view(state)
	return data


func _ecology_view() -> Dictionary:
	var data := state.ecology.view(state)
	data["remediation"] = {} if _preview_level else state.remediation.view(state)
	data["harvesters"] = {} if _preview_level else state.harvesters.view(state)
	if not _preview_level and not data.west_water.is_empty():
		data.west_water["kelp"] = _kelp_view()
	return data


const ReturnStatus := preload("res://systems/progress/return_status.gd")


func query(view_filter: Dictionary = {}) -> Dictionary:
	var kind := StringName(view_filter.get("kind", &"collection"))
	if kind == &"return_status":
		if _preview_level or state.robot.is_empty():
			return {}
		return {"rows": ReturnStatus.collect(state, _remote.running, _freight.view(state, _remote.running).lines)}
	if kind == &"water_route":
		if state.robot.is_empty():
			return {}
		return state.water.route_to_station(map, state.robot.pos, state.robot.get("radius", 0.4))
	if kind == &"directions":
		var goal = view_filter.get("id")
		return _directions(goal) if goal is int and not state.facilities.is_empty() else {}
	if kind == &"neighbor_fleet":
		var key := str(view_filter.get("id", 0))
		var live: WorldState = _remote.running.get(key)
		var rows := []
		if live != null:
			for device in live.devices.values():
				rows.append({"position": device.pos, "capacity": device.capacity, "cargo_used": device.cargo_used})
		elif _regions.has(key):
			for device in _regions[key].get("residents", []):
				rows.append({"position": Vector2(device.x, device.y), "capacity": device.capacity, "cargo_used": device.cargo_used})
		return {"devices": rows}
	if kind == &"neighbor":
		var id = view_filter.get("id")
		for road in state.water.roads:
			if road.target == id and id <= unlocked_level:
				var cfg := ConfigLoader.load_level_config(id - 1, state.world_seed)
				var copy := Simulation.new()
				copy._preview_level = id
				copy._preview_filter = state.remediation.installed_for(id)
				copy._preview_harvester = state.harvesters.marker(state, id).duplicate()
				copy._preview_refinery = state.refineries.marker(state, id).duplicate(true)
				copy._preview_field_station = state.field_station.marker(state, id).duplicate(true)
				copy._preview_auxiliary = state.auxiliary.marker(state, id).duplicate(true)
				copy.state.setup(cfg)
				copy.unlocked_level = unlocked_level
				copy.state.tick = state.tick
				# 邻区预览只复制等级，不能把玩家的全局工业账交给副本。
				copy.state.industry.bench_level = state.industry.bench_level
				var key := str(id)
				var row: Dictionary = _remote.running[key].region_save() if _remote.running.has(key) else _regions.get(key, {})
				if not row.is_empty() and not SaveCodec.apply_region(copy.state, row, false, false, cfg):
					return {}
				# 只复制邻区自身的种群及西岸的真实水况，不交出苗库或水站库存。
				var eco := state.ecology.snapshot()
				var preview := {"version": eco.version, "stock": {}, "plots": {}}
				if eco.plots.has(key):
					preview.plots[key] = eco.plots[key]
				if copy.state.water.active:
					copy.state.water.equipment = state.water.equipment
					copy.state.water.taken = state.water.taken.duplicate()
					if eco.plots.has("west_water"):
						preview.plots["west_water"] = eco.plots["west_water"]
				# 即便没有投种，也要按应用区域记录后的真实地表和当前步重新采样。
				if not copy.state.ecology.restore(copy.state, preview, WorldState.SCHEMA_VERSION, {}):
					return {}
				copy._remote = RemoteBases.new(get_script(), copy.state.world_seed)
				copy._activate(copy.state, cfg, true)
				return {"simulation": copy, "config": cfg}
		return {}
	if kind == &"zone":
		var point = view_filter.get("position")
		var device := state.get_device(str(view_filter.get("id", "")))
		if device.is_empty() or not point is Vector2 or not point.is_finite() or not map.can_stand(point, 0.4) or not _accessible(point):
			return {}
		return {"position": point, "radius": Auto.RANGES[device.grade]}
	if kind == &"relocation":
		var point = view_filter.get("position")
		var target = view_filter.get("target")
		if not (target is String or target is StringName):
			return {}
		var index = view_filter.get("index", 0 if target == "facility" else null)
		if not point is Vector2 or not index is int or state.facilities.is_empty():
			return {}
		if target == "facility" and index == 0:
			return Construction.quote(state, map, point)
		if target == "depot":
			return state.logistics.relocation(state, map, index, point)
		return {}
	if kind == &"placement":
		var point = view_filter.get("position")
		if point is Vector2:
			return state.logistics.preview(state, map, point)
		return {}
	if kind == &"route":
		var index = view_filter.get("index")
		return state.logistics.quote(state, map, index) if index is int else {}
	if kind == &"habitat_sites":
		# 布景初始化时按需取得副本，不把大批地形锚点放入逐帧视图。
		return {"land": state.ecology.descriptor(state), "water": state.ecology.descriptor(state, true)}
	if kind == &"skimmer":
		return {} if _preview_level else state.skimmer.view(state)
	if kind == &"skimmer_quote":
		var request = view_filter.get("request")
		return {} if _preview_level or not request is Dictionary else state.skimmer.quote(state, map, request)
	if kind == &"field_station":
		return {} if _preview_level else state.field_station.view(state)
	if kind == &"field_station_quote":
		var request = view_filter.get("request")
		return {} if _preview_level or not request is Dictionary else state.field_station.quote(state, map, request)
	if kind == &"auxiliary":
		return {} if _preview_level else state.auxiliary.view(state)
	if kind == &"auxiliary_quote":
		var request = view_filter.get("request")
		return {} if _preview_level or not request is Dictionary else state.auxiliary.quote(state, map, request)
	if kind == &"sorting":
		return {} if _preview_level else state.ports.view(state, _remote.running)
	if kind == &"sorting_quote":
		var request = view_filter.get("request")
		return {} if _preview_level or not request is Dictionary else state.ports.quote(state, map, request)
	if kind == &"refinery":
		return {} if _preview_level else state.refineries.view(state, map)
	if kind == &"refinery_build_quote":
		return {} if _preview_level else state.refineries.build_quote(state, map, view_filter.get("position"), view_filter.get("kit"))
	if kind == &"refinery_route":
		return {} if _preview_level else state.refineries.route_quote(state, map, view_filter.get("index"))
	if kind == &"harvesters":
		return {} if _preview_level else state.harvesters.view(state)
	if kind == &"recovery_order":
		return {} if _preview_level else state.recovery.view(state, _regions, _remote.running, map, _freight.snapshot())
	if kind == &"guide":
		return {} if _preview_level else state.journal.guide(state)
	if kind == &"journal":
		return {} if _preview_level else state.journal.view(state, not _parked.is_empty())
	if kind == &"planet_archive":
		# 只读既有首通记录，启动时不为了查历史而生成全部地图。
		return {} if _preview_level else state.planet.snapshot().archive
	if kind == &"planet":
		return {} if _preview_level else state.planet.view(state, _regions, _remote.running)
	if kind == &"remediation":
		return {} if _preview_level else state.remediation.view(state)
	if kind == &"remediation_quote":
		return {} if _preview_level else state.remediation.quote(state, {"filter": view_filter.get("filter")})
	if kind == &"kelp_farm":
		return {} if _preview_level else state.kelp_farm.view(state)
	if kind == &"kelp":
		return _kelp_view()
	if kind == &"ecology":
		return _ecology_view()
	if kind == &"power":
		return state.power.view(state)
	if kind == &"merchants":
		return state.merchants.view(state, is_same(view_filter.get("trade_quotes"), true))
	if kind == &"workbench_quote":
		return state.industry.workbench_quote(state, {"kit": view_filter.get("kit")})
	if kind == &"merchant_quote":
		return state.merchants.quote(state, view_filter)
	if kind == &"merchant_buy_quote":
		return {} if _preview_level else state.merchants.buy_quote(state, view_filter)
	if kind == &"merchant_order_quote":
		return state.merchants.order_quote(state, view_filter)
	if kind == &"industry":
		var data := state.industry.view(state, view_filter)
		data.power = state.power.view(state)
		data.ecology = _ecology_view()
		if not _preview_level and is_same(view_filter.get("sorting"), true):
			data["sorting"] = state.ports.view(state, _remote.running)
		data["field_station_bound"] = not _preview_level and state.field_station.bound(state.level_id)
		if not _preview_level and is_same(view_filter.get("field_station"), true):
			data["field_station"] = state.field_station.view(state)
		if not _preview_level and is_same(view_filter.get("auxiliary"), true):
			data["auxiliary"] = state.auxiliary.view(state)
		if not _preview_level and is_same(view_filter.get("skimmer"), true):
			data["skimmer"] = state.skimmer.view(state)
		data["refinery_index"] = -1 if _preview_level else state.refineries.bound_depot(state.level_id)
		if not _preview_level and is_same(view_filter.get("refinery"), true):
			data["refinery"] = state.refineries.view(state, map)
			data["refinery_quote"] = state.refineries.build_quote(state, map, view_filter.get("position"), view_filter.get("kit"))
			data["refinery_route"] = state.refineries.route_quote(state, map, view_filter.get("index"))
		if not _preview_level and is_same(view_filter.get("harvester"), true):
			data["harvester_offer"] = state.merchants.harvester_offer(state)
		# 只在确实打开生态园时核对全图、库存和可步行调查点。
		if not _preview_level and is_same(view_filter.get("recovery_order"), true):
			data["recovery_order"] = state.recovery.view(state, _regions, _remote.running, map, _freight.snapshot())
		if view_filter.get("merchant") is Dictionary:
			data.market = state.merchants.view(state, is_same(view_filter.get("trade_quotes"), true))
			data.merchant_quote = state.merchants.quote(state, view_filter.merchant)
		data.water = state.water.view(state)
		data.remote = _remote.order.duplicate()
		data.current_region = state.level_id
		data.outposts = _remote.outposts(state, _regions)
		data.freight = _freight.view(state, _remote.running)
		data.fleet = []
		for device in state.devices.values():
			data.fleet.append({"id": device.id, "grade": device.grade, "zone": device.zones.get(str(state.level_id), {}).duplicate(),
				"stationed": device.stationed, "paused": device.paused, "mode": device.mode, "used": device.cargo_used, "capacity": device.capacity})
		return data
	if kind == &"status":
		return {
			"ready": not state.robot.is_empty(), "tick": state.tick,
			"world_seed": state.world_seed, "generator_version": state.generator_version,
			"level_id": state.level_id, "position": state.robot.get("pos", Vector2.ZERO),
			"used": state.used_capacity(), "capacity": state.capacity_effective(),
			"waste_remaining": state.wastes.size(), "device_count": state.devices.size(),
			"restoration": state.pollution.restoration(), "hp": state.hp,
		}
	if kind != &"collection":
		return {}
	var view := state.collection_view(view_filter)
	view["populations"] = state.ecology.populations(state)
	view["water_populations"] = state.ecology.water_populations(state)
	if not _preview_level:
		view["kelp_farm"] = state.kelp_farm.marker(state)
	view["refinery"] = (_preview_refinery.duplicate(true) if _preview_level == state.level_id else {}) if _preview_level \
		else state.refineries.marker(state, state.level_id)
	view["field_station"] = (_preview_field_station.duplicate(true) if _preview_level == state.level_id else {}) if _preview_level \
		else state.field_station.marker(state, state.level_id)
	view["auxiliary"] = (_preview_auxiliary.duplicate(true) if _preview_level == state.level_id else {}) if _preview_level \
		else state.auxiliary.marker(state, state.level_id)
	view["harvester"] = (_preview_harvester.duplicate() if _preview_level == state.level_id else {}) if _preview_level \
		else state.harvesters.marker(state, state.level_id)
	view["filter_installed"] = (_preview_level == state.level_id and _preview_filter) if _preview_level \
		else state.remediation.installed_for(state.level_id)
	if not state.facilities.is_empty():
		view["processing"] = Recycling.view(state, _first_facility())
	view["roads"] = state.water.roads.duplicate(true)
	view["unlocked"] = unlocked_level
	view["water"] = state.water.view(state)
	if not _preview_level:
		view["sorting"] = state.ports.marker(state, state.level_id)
		view["skimmer"] = state.skimmer.marker(state) if state.water.active else {}
	view["depots"] = state.logistics.depots.duplicate(true)
	view["can_afford_device"] = state.can_afford(current_craft_cost(RECIPE_SWEEPER))

	# 升级信息由核心提供，UI 不自己算成本
	view["upgrades"] = state.upgrades.duplicate()
	view["craft_cost"] = current_craft_cost(RECIPE_SWEEPER)
	view["hp"] = state.hp
	view["hp_max"] = state.hp_max
	view["temp_capacity"] = state.temp_capacity
	view["gate_active"] = _gate_active
	view["gate_pos"] = _gate_pos
	var costs: Dictionary = {}
	for upgrade_kind in Rules.UPGRADE_KINDS:
		costs[upgrade_kind] = next_upgrade_cost(upgrade_kind)
	view["upgrade_costs"] = costs

	# 处理场的交互距离由核心计算，场景不重复实现
	for row in view["facilities"]:
		var facility: Dictionary = state.get_facility(row["id"])
		if not facility.is_empty():
			row["within_unload_range"] = \
				state.robot["pos"].distance_to(facility["pos"]) <= UNLOAD_RANGE
	return view


# ================================================================ 入口 4/5：snapshot / restore

func snapshot() -> Dictionary:
	var data := state.to_save()
	data.regions = _remote.snapshot(_regions)
	data.freight = _freight.snapshot()
	data.unlocked_level = unlocked_level
	data.gate_inside = _gate_inside
	data.buff_timer = _buff_timer
	return data


## 供渲染层读取污染场的副本，画面不直接引用权威数据
func copied_pollution() -> PackedFloat32Array:
	return state.pollution.copy_values()


func copied_pollution_baseline() -> PackedFloat32Array:
	return state.pollution.copy_baseline()


func restore(save_state: Dictionary) -> Dictionary:
	if SaveCodec.unknown_version(save_state):
		return _fail(ERR_UNSUPPORTED_SAVE_VERSION)
	var decoded := SaveCodec.decode(save_state)
	if decoded.is_empty():
		return _fail(ERR_INVALID_SAVE)
	_preview_level = 0
	_regions = decoded.regions
	_activate(decoded.world, decoded.config, true)
	_remote = RemoteBases.new(get_script(), state.world_seed)
	for region in _regions.values():
		_remote.track(region)
	unlocked_level = decoded.unlocked
	_freight = decoded.freight
	_sync_endpoints()
	_buff_timer = float(save_state.get("buff_timer", 0.0))
	_gate_inside = _gate_active and save_state.get("gate_inside", false)
	return _ok([])


func reset_move_input() -> void:
	_move_input = Vector2.ZERO
	_velocity = Vector2.ZERO


func _ok(events: Array) -> Dictionary:
	return {"ok": true, "code": OK, "data": {}, "events": events}


func _fail(code: StringName) -> Dictionary:
	return {"ok": false, "code": code, "data": {}, "events": []}


func _is_finite_vec(v: Vector2) -> bool:
	return v.is_finite()


func _speed_upgrade_mult() -> float:
	return 1.0 + Rules.SPEED_PER_LEVEL * float(int(state.upgrades.get("speed", 0)))


func _magnet_upgrade_mult() -> float:
	return 1.0 + Rules.MAGNET_PER_LEVEL * float(int(state.upgrades.get("magnet", 0)))
