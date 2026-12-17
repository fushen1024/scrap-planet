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
const EV_UPGRADED := &"upgraded"
const SaveCodec := preload("res://systems/progress/save_codec.gd")
const RemoteLand := preload("res://systems/world/remote_land.gd")
const ArrivalCache := preload("res://systems/world/arrival_cache.gd")
const EV_OVERLOADED := &"overloaded"

# ---------------------------------------------------------------- 命令类型
const CMD_SET_MOVE_INPUT := &"set_move_input"
const CMD_UNLOAD_CARGO := &"unload_cargo"
const CMD_CRAFT_DEVICE := &"craft_device"
const CMD_UPGRADE := &"upgrade"
var _storage_schema := WorldState.SCHEMA_VERSION
const SweeperTransit := preload("res://systems/world/sweeper_dispatch.gd")
const SweeperRoute := preload("res://systems/world/sweeper_route.gd")
const SweeperRelay := preload("res://systems/world/sweeper_relay.gd")
const SWEEPER_QUOTE_USEC := 5000000
const SWEEPER_CONFIRM_USEC := 60000000
var _sweeper_transit := SweeperTransit.new()
var _sweeper_search: SweeperRoute
var _sweeper_center_job: ArrivalCache.Calculation
var _sweeper_quote := {}
var _sweeper_serial := 0
const FIELD_SCHEMA := 45
const RELEASE_FIELD_SWEEP := true
const FIELD_PROTOCOL := 3
var _field_protocol := 0
var _field_cross := {}
const FIELD_QUOTE_USEC := 5000000
var _field_sweeper: RefCounted
var _field_ask := {}
var _field_offline := {}

const Rules := preload("res://data/collection_rules.gd")
const STEPS_PER_SECOND := Rules.STEPS_PER_SECOND
const ROBOT_SPEED := Rules.ROBOT_SPEED
const PICKUP_RADIUS := Rules.PICKUP_RADIUS
const UNLOAD_RANGE := Rules.UNLOAD_RANGE
const DEVICE_IGNORE_NEAR_BASE := Rules.DEVICE_IGNORE_NEAR_BASE
const UPGRADE_NAMES := Rules.UPGRADE_NAMES
const UPGRADE_MAX_LEVEL := Rules.UPGRADE_MAX_LEVEL
const RECIPE_SWEEPER := Rules.RECIPE_SWEEPER

var state := WorldState.new()
# 邻区副本只保留当地已装标记，不持有全局治理、历史、库存或报价。
var _preview_level := 0
# 候选只在同步调度的对应阶段放行一次。null 不代表停电；停电是整型 0。
var _production_grant: Variant = null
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

## 驾驶按地理接壤面；到访和快移独立于驻留、旧版货运路网编号。
var _legacy_unlocked := 0
var _waypoints := {}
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
const MerchantRules := preload("res://data/merchant_rules.gd")
const IndustryRules := preload("res://data/industry_rules.gd")


# 只由正式存档会话持有。驻机同样调用 _activate，不能用是否预览判断。
var _session_land := {}
var _arrivals := ArrivalCache.new()
var _profiling := false
var _durations := {}
var _hits := 0
var _misses := 0


func _reset_arrivals(candidate: WorldState) -> void:
	_arrivals.prime(candidate)
	_durations = {}
	_hits = 0
	_misses = 0


func _started() -> int:
	return Time.get_ticks_usec() if _profiling else -1


func _elapsed(name: String, start: int) -> void:
	if start >= 0:
		_durations[name] = int(_durations.get(name, 0)) + Time.get_ticks_usec() - start


## 主场景显式启用后才累计微秒。只交出聚合量，不暴露玩家、地名或坐标。
func _arrival_metrics(request: Dictionary) -> Dictionary:
	if _preview_level or (request.has("enabled") and not request.enabled is bool):
		return {}
	if request.has("enabled"):
		_profiling = request.enabled
	var result := {"durations": _durations, "hits": _hits, "misses": _misses, "pending": _arrivals.pending()}
	_durations = {}
	_hits = 0
	_misses = 0
	return result


func _prepare_arrival(request: Dictionary) -> Dictionary:
	var region = request.get("region")
	var motion = request.get("motion")
	var budget = request.get("budget_usec", ArrivalCache.SLICE_USEC)
	if not _manual_world() or state.robot.is_empty() or not (region is Rect2 or region is Rect2i) \
			or not motion is Vector2 or not budget is int:
		return {}
	var start := _started()
	if not _arrivals.bind_world(state, get_meta(&"save_generation", 0)):
		return {}
	var bounds: Rect2 = region if region is Rect2 else Rect2(region)
	var result := _arrivals.prepare(state, bounds, motion, budget)
	_elapsed("arrival_prepare", start)
	return result


func session_land_view() -> Dictionary:
	return _session_land.duplicate(true)


func setup(world_config: Dictionary) -> void:
	_storage_schema = WorldState.SCHEMA_VERSION
	_sweeper_transit = SweeperTransit.new()
	_sweeper_transit.bind_tick(0)
	_preview_level = 0
	_regions = {}
	_freight = Freight.new()
	_endpoints.clear()
	var fresh := WorldState.new()
	fresh.setup(world_config)
	_reset_arrivals(fresh)
	_remote = RemoteBases.new(get_script(), fresh.world_seed, fresh.generator_version, fresh.world_size)
	_legacy_unlocked = 0
	_waypoints = {}
	_activate(fresh, world_config)
	_arrive()
	state.industry.bind_mall(state, self)


func _activate(candidate: WorldState, world_config: Dictionary, ecology_bound := false,
		terrain: TestMap = null, keep_land := true, preserve_field := false) -> void:
	if not preserve_field:
		_reset_field_runtime()
	_session_land = world_config.duplicate(true) if keep_land and not _preview_level \
			and ConfigLoader.is_global(candidate.generator_version) else {}
	cancel_sweeper_quote()
	state = candidate
	state.power.bind_active(state, self)
	if not _preview_level:
		state.industry.bind_bench(state)
		state.merchants.bind_active(state)
		state.industry.bind_salvage(state)
		state.ports.bind_active(state)
		state.refineries.bind_active(state)
		state.auxiliary.bind_active(state, self)
		state.field_station.bind_active(state)
		state.skimmer.bind_active(state)
	_parked.clear()
	var active_key := str(state.level_id)
	# 跨区机器可能已交给热驻地，而该区的冻结副本还没写回。
	# 每个热区都以当前权威机队为准；不能在玩家切去第三地时释放其编号。
	for key in _regions:
		if key == active_key or (_remote != null and _remote.running.has(key)):
			continue
		for resident in _regions[key].get("residents", []):
			_parked[resident.id] = true
	if _remote != null:
		for key in _remote.running:
			if key != active_key:
				for resident_id in _remote.running[key].devices:
					_parked[resident_id] = true
	if terrain != null:
		map = terrain
	else:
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


## 保留旧入口的参数形状，但不信任调用方提供的地表或调试授权。
func load_level(world_config: Dictionary, _debug_jump := false) -> Dictionary:
	var id = world_config.get("level_id")
	if not id is int or world_config.get("world_seed") != state.world_seed \
			or world_config.get("generator_version") != state.generator_version \
			or world_config.get("world_size", Vector2i.ZERO) != state.world_size:
		return _fail(ERR_INVALID_PAYLOAD)
	return _enter_level(id)


func _enter_level(id: int, _debug_jump := false, landing := Vector2.INF) -> Dictionary:
	return _change_level(id, landing)


## 只有已访的全球快移能尝试备用落点。旧程序布局保证处理场可用，
## 但不保证出生格一定是干岸；不改原生地形、真实驾驶位置或存档坐标。
func _travel_destination(candidate: WorldState, terrain: TestMap) -> Vector2:
	var spawn: Vector2 = candidate.robot.pos
	if not ConfigLoader.is_global(state.generator_version):
		return spawn
	if candidate.water.geo == null or not candidate.water.geo.in_center(candidate.level_id, spawn):
		return Vector2.INF
	var radius: float = state.robot.radius
	candidate.water.equipment = state.water.equipment
	if candidate.water.can_stand(terrain, spawn, radius):
		return spawn
	var base: Vector2 = candidate.facilities.values()[0].pos
	if not base.is_finite() or not terrain.can_stand(base, radius):
		return Vector2.INF
	# 缺省朝南，之后按东、北、西尝试相邻干格，最后才停在实际场址格心。
	for offset: Vector2 in [Vector2.DOWN, Vector2.RIGHT, Vector2.UP, Vector2.LEFT, Vector2.ZERO]:
		var point := base.floor() + Vector2.ONE * 0.5 + offset
		if point.distance_to(base) <= UNLOAD_RANGE and terrain.can_stand(point, radius) \
				and terrain.clear_segment(point, base) and candidate.water.geo.in_center(candidate.level_id, point) \
				and candidate.water.terrain(Vector2i(point.floor())) == WorldState.Water.LAND \
				and candidate.water.can_stand(terrain, point, radius):
			return point
	return Vector2.INF


## 先完整装配目的地。冷地图、异地驻机、合法落点或旧基地任一失败均不得发布半个世界。
func _change_level(id: int, landing: Vector2) -> Dictionary:
	var start := _started()
	var result := _transfer_level(id, landing)
	_elapsed("arrival_commit", start)
	return result


func _transfer_level(id: int, landing: Vector2) -> Dictionary:
	if not _manual_world():
		return _fail(ERR_INVALID_COMMAND)
	if id < 1 or id > ConfigLoader.load_level_list().size() or id == state.level_id:
		return _fail(ERR_INVALID_PAYLOAD)
	if landing == Vector2.INF:
		if not _waypoint_open(id):
			return _fail(&"level_locked")
		if not state.cargo.is_empty():
			return _fail(&"cargo_not_empty")
	else:
		# 有限坐标只允许真实过界，不允许用菜单或任意目标坐标绕过首次驾驶。
		if not landing.is_finite() or state.robot.is_empty():
			return _fail(ERR_INVALID_PAYLOAD)
		var crossing := _crossing_at(state.robot.pos)
		if crossing.get("id") != id or crossing.get("position") != landing:
			return _fail(ERR_INVALID_PAYLOAD)

	var key := str(id)
	var here := str(state.level_id)
	if _regions.has(here) or _remote.running.has(here) \
			or (not _regions.has(key) and (state.visited.has(id) or _remote.running.has(key))):
		return _fail(ERR_INVALID_SAVE)
	if not ConfigLoader.is_global(state.generator_version) \
			and (not state.visited.has(state.level_id) or state.visited.has(id) != _regions.has(key)):
		return _fail(ERR_INVALID_SAVE)
	# 必须先从缓存移交所有权，再把本步真实驻机/货物写入。之后任意失败
	# 都只丢弃未发布候选，不可能再次使用部分还原的空壳。
	var started := _started()
	var globe := _arrivals.bind_world(state, get_meta(&"save_generation", 0))
	var stage := _arrivals.take(id, state.world_seed, state.generator_version, state.world_size) if globe else {}
	if _profiling and globe:
		_hits += int(not stage.is_empty())
		_misses += int(stage.is_empty())
	var next: WorldState
	var world_config: Dictionary
	var terrain: TestMap
	if stage.is_empty():
		next = WorldState.new()
		world_config = RemoteLand.prepare(next, id, state.world_seed, true, state.generator_version, state.world_size)
	else:
		next = stage.world
		world_config = stage.config
		terrain = stage.terrain
	if world_config.is_empty() or next.level_id != id or next.facilities.is_empty() \
			or next.world_seed != state.world_seed or next.generator_version != state.generator_version \
			or next.world_size != state.world_size:
		_elapsed("arrival_restore", started)
		return _fail(ERR_INVALID_SAVE)
	if _regions.has(key):
		var region: Dictionary = _remote.running[key].region_save() if _remote.running.has(key) else _regions[key]
		if region.is_empty() or not SaveCodec.apply_region(next, region, false, false, world_config, _storage_schema):
			_elapsed("arrival_restore", started)
			return _fail(ERR_INVALID_SAVE)
	if terrain == null:
		terrain = TestMap.new()
		terrain.setup(world_config.map_width, world_config.map_height, world_config.blocked_cells)
	_elapsed("arrival_restore", started)
	started = _started()
	var destination: Vector2 = landing if landing.is_finite() else _travel_destination(next, terrain)
	if not next.carry_player_from(state, destination, terrain):
		_elapsed("arrival_fleet", started)
		return _fail(&"landing_blocked")
	if not next.carry_fleet_from(state, terrain):
		_elapsed("arrival_fleet", started)
		return _fail(ERR_INVALID_SAVE)

	# 现有远端不能因换区悄悄丢失。离开的基地是唯一可能需要新增唤醒的端点。
	var endpoints := _endpoints_for(state, id, _freight)
	var keep := _field_keep(_sweeper_keep(endpoints, _sweeper_transit))
	for endpoint in keep:
		if endpoint != key and endpoint != here and not _remote.running.has(endpoint):
			_elapsed("arrival_fleet", started)
			return _fail(ERR_INVALID_SAVE)
	var leaving := state.region_save()
	if not _remote._stage_prepared(leaving, here in keep, _arrivals if globe else null):
		_elapsed("arrival_fleet", started)
		return _fail(ERR_INVALID_SAVE)

	_elapsed("arrival_fleet", started)
	# 发布区：从此处开始没有可拒绝的步骤；所有跨区共享账只换持有人、不重新生产或结算。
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
	if next.water._surface != null:
		state.water.adopt_land(next.water)
	else:
		state.water.bind_map(world_config)
	next.water = state.water
	next.water.sync_layer(next.robot.pos)
	next.skimmer = state.skimmer
	next.materials = state.materials.duplicate()
	next.field_taken = state.field_taken
	next.visited = state.visited.duplicate()

	_regions[here] = leaving
	_remote.release(key)
	_regions.erase(key)
	_endpoints = endpoints
	var timer := _buff_timer
	cancel_field_sweep_quote()
	_activate(next, world_config, false, terrain, true, true)
	if _field_sweeper != null and not _field_sweeper.rebind_active(self):
		push_error("切区时无法保留野外机队任务")
	_buff_timer = timer
	_arrive()
	if state.water._remote_key.z >= 0:
		_session_land = world_config
		ConfigLoader.finish_land_entry(state.water._remote_key, world_config)
	return _ok([])


## 当前和候选会话采用相同的端点选择规则，不能在切区前错误地跳过即将离开的基地。
func _endpoints_for(world: WorldState, active_id: int, freight: Freight) -> Array:
	var endpoints := freight.needed()
	for key in world.auxiliary.connected_levels() + world.field_station.connected_levels():
		if key != str(active_id) and key not in endpoints:
			endpoints.append(key)
	if world.ports.needs_home() and "1" not in endpoints:
		endpoints.append("1")
	return endpoints


static func _sweeper_keep(endpoints: Array, transit) -> Array:
	if transit.count() == 0:
		return endpoints
	var keep := endpoints.duplicate()
	for key in transit.needed():
		if key not in keep:
			keep.append(key)
	return keep


func _active_endpoints() -> Array:
	return _endpoints_for(state, state.level_id, _freight)


func _sync_endpoints() -> void:
	_endpoints = _active_endpoints()
	for key in _endpoints:
		if key != str(state.level_id) and not _remote.ensure(key, _regions):
			push_error("缺少已校验的运输区域 " + key)


func _route_freight(payload: Dictionary, paid := false) -> Dictionary:
	var target = payload.get("target")
	if paid and not ConfigLoader.is_global(state.generator_version):
		return _fail(ERR_INVALID_COMMAND)
	if not paid and payload.size() != 1:
		return _fail(ERR_INVALID_PAYLOAD)
	if not target is int or target < 0 or (paid and target == 0) or target == state.level_id \
			or (target > 0 and (not state.visited.has(state.level_id) or not state.visited.has(target) or not _regions.has(str(target)))):
		return _fail(&"freight_target")
	var key := str(target)
	var opened: bool = target > 0 and not _remote.running.has(key)
	if opened and not _remote.ensure(key, _regions):
		return _fail(&"freight_target")
	var error := _freight.connect_world(state, _remote.running, state.visited, payload) if paid \
			else _freight.configure_world(state, _remote.running, target, state.visited)
	if not error.is_empty():
		if opened:
			_remote.release(key)
		return _fail(error)
	_sync_endpoints()
	var receipt := {"source": state.level_id, "target": target}
	if paid:
		# 接线成功才返回独立收据。视图中的报价或路径不作为在途货物存据。
		receipt["from_depot"] = payload.from_depot
		receipt["to_depot"] = payload.to_depot
		receipt["price"] = payload.price
	return _ok([{"type": &"dispatch_changed", "tick": state.tick, "payload": receipt}])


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


## 手动建造、改装和拆除只接受当前活动世界。邻区、后台源、未提交候选和已被换掉的槽均无权操作。
func _bench_manual() -> bool:
	return not _preview_level and not has_meta(&"pending_continue") and not has_meta(&"resume_lock") \
		and (not has_meta(&"save_generation") or get_meta(&"save_generation") == SaveManager.current_generation())


## 被存档系统托管的辅助台操作只属于当前活动会话；独立模拟不访问存档。
func _auxiliary_manual() -> bool:
	return _manual_world()


## 仅当前托管存档所有者有商城手工权限；独立模拟还需绑定真实新建/解档世界。
func _mall_manual() -> bool:
	return _manual_world()


## 手动世界操作（跨区、主动潜水、快移、停发）仅属于当前活动会话或独立模拟。
func _manual_world() -> bool:
	return _bench_manual() and (not has_meta(&"save_generation") or SaveManager.owns_active_session(self))


## 继续候选只可推进已排好的自动批次；手动制样、改图和购图必须来自当前前台。
func _manual_production() -> bool:
	return not _preview_level and not has_meta(&"pending_continue") and not has_meta(&"resume_lock")


## 换归属只变更坐标参考系。未发现的中心不接受建设、驻机或场站操作；
## 世界贸易、共享制造、野外探索及其他已访基地的后台调度不受该判断影响。
func _outside_unvisited_center() -> bool:
	return ConfigLoader.is_global(state.generator_version) and not state.visited.has(state.level_id)


func _uses_current_center(kind: StringName) -> bool:
	return kind in [CMD_UNLOAD_CARGO, CMD_CRAFT_DEVICE, CMD_UPGRADE, &"collect_output", &"device", &"depot",
		&"connect_depot", &"move_depot", &"move_facility", &"depot_line", &"field_station", &"auxiliary", &"sorting",
		&"build_refinery", &"move_refinery", &"connect_refinery", &"disconnect_refinery", &"collect_refinery", &"return_refinery_delivery",
		&"set_refinery", &"install_harvester", &"set_harvester", &"survey_recovery", &"introduce_species",
		&"harvest_fiber", &"install_filter", &"place_solar", &"power_install", &"retire_biomass",
		&"upgrade_workbench", &"retire_workbench", &"install_kelp_farm", &"harvest_kelp", &"skimmer"]


func _freight_holds_depot(index: int) -> bool:
	return ConfigLoader.is_global(state.generator_version) and _freight.blocks_depot(state.level_id, index)


func _freight_holds_facility() -> bool:
	return ConfigLoader.is_global(state.generator_version) and _freight.blocks_move(state.level_id)


func storage_schema() -> int:
	return _storage_schema


func _local_depot_line_access() -> bool:
	return state != null and _manual_world() and SaveManager.owns_active_session(self) \
			and ConfigLoader.is_global(state.generator_version) and state.visited.has(state.level_id) \
			and state.water.geo != null and state.water.geo.in_center(state.level_id, state.robot.pos)


func _local_depot_line_quote(index: int, action: String) -> Dictionary:
	if not _local_depot_line_access() or _freight.blocks_local_drain(state.level_id, index):
		return {}
	return state.logistics.line_quote(state, index, action, _storage_schema < WorldState.Logistics.DRAIN_SCHEMA)


func _local_depot_line(payload: Dictionary) -> Dictionary:
	if not _local_depot_line_access() or not SaveManager.committing_depot_line(self):
		return _fail(ERR_INVALID_COMMAND)
	if not payload.get("index") is int or not payload.get("action") is String:
		return _fail(ERR_INVALID_PAYLOAD)
	if _freight.blocks_local_drain(state.level_id, payload.index):
		return _fail(&"depot_bound")
	var result := state.logistics.change_line(state, payload, _storage_schema < WorldState.Logistics.DRAIN_SCHEMA)
	if result != &"ok":
		return _fail(result)
	if payload.action == "start" and _storage_schema < WorldState.Logistics.DRAIN_SCHEMA:
		_storage_schema = WorldState.Logistics.DRAIN_SCHEMA
		_remote.set_storage_schema(_storage_schema)
	var depot: Dictionary = state.logistics.depots[payload.index]
	return _ok([{"type": &"depot_line_changed", "tick": state.tick, "payload": {
		"index": payload.index, "action": payload.action, "draining": is_same(depot.get("draining"), true),
		"connected": depot.connected}}])


func _submit(command: Dictionary) -> Dictionary:
	if _preview_level:
		return _fail(ERR_INVALID_COMMAND)
	if not (command.get("type") is String or command.get("type") is StringName) or not command.get("payload", {}) is Dictionary:
		return _fail(ERR_INVALID_PAYLOAD)

	var type := StringName(command.get("type", ""))
	var payload: Dictionary = command.get("payload", {})
	if _outside_unvisited_center() and _uses_current_center(type):
		return _fail(&"center_unvisited")
	if type in [&"manufacture", &"blueprint"] or (type == &"merchant_buy" and payload.get("id") == MerchantRules.UNION_BEARING.id):
		if not _manual_production():
			return _fail(ERR_INVALID_COMMAND)
	var emitted: Array = []

	match type:
		&"sweeper_dispatch":
			return _submit_sweeper_dispatch(payload)
		&"field_sweep":
			return _submit_field_sweep(payload)
		&"depot_line":
			return _local_depot_line(payload)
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
		&"station_dispatch":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			return state.field_station.dispatch(state, _remote.running, payload)
		&"auxiliary":
			if not _auxiliary_manual():
				return _fail(ERR_INVALID_COMMAND)
			var result := state.auxiliary.command(state, map, payload)
			if result.ok and payload.get("action") in ["connect", "remove"]:
				_sync_endpoints()
			return result
		&"sorting":
			if _preview_level or has_meta(&"pending_continue") or has_meta(&"resume_lock"):
				return _fail(ERR_INVALID_COMMAND)
			var sorted := state.ports.command(state, map, payload)
			if sorted.ok:
				_sync_endpoints()
			return sorted
		&"build_refinery", &"move_refinery", &"connect_refinery", &"disconnect_refinery", &"collect_refinery", &"set_refinery", \
			&"return_refinery_delivery":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			match type:
				&"build_refinery":
					return state.refineries.build(state, map, payload)
				&"move_refinery":
					return state.refineries.move_site(state, map, payload)
				&"connect_refinery":
					return state.refineries.connect_line(state, map, payload)
				&"disconnect_refinery":
					return state.refineries.disconnect_line(state, payload)
				&"collect_refinery":
					return state.refineries.collect(state, payload)
				&"return_refinery_delivery":
					return state.refineries.return_delivery(state, payload, self)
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
		&"fast_travel":
			if payload.size() != 1 or not payload.get("id") is int:
				return _fail(ERR_INVALID_PAYLOAD)
			var from := state.level_id
			var result := _enter_level(payload.id)
			if not result.ok:
				return result
			return _ok([{"type": &"fast_traveled", "tick": state.tick,
				"payload": {"from": from, "level_id": state.level_id}}])
		&"freight", &"freight_link":
			if not _manual_world():
				return _fail(ERR_INVALID_COMMAND)
			return _route_freight(payload, type == &"freight_link")
		CMD_SET_MOVE_INPUT:
			if not _manual_world():
				return _fail(ERR_INVALID_COMMAND)
			var dir = payload.get("direction", Vector2.ZERO)
			if not (dir is Vector2) or not _is_finite_vec(dir as Vector2):
				return _fail(ERR_INVALID_PAYLOAD)
			_move_input = (dir as Vector2).limit_length(1.0)
			# 纯意图，不产生位移，位移在 advance_to 里结算
			return _ok(emitted)

		CMD_UNLOAD_CARGO:
			if not _manual_world():
				return _fail(ERR_INVALID_COMMAND)
			return _do_unload(payload)

		CMD_CRAFT_DEVICE:
			return _do_craft(payload)

		&"water_layer":
			if not _manual_world() or state.robot.is_empty():
				return _fail(ERR_INVALID_COMMAND)
			if payload.size() != 1 or not payload.get("diving") is bool:
				return _fail(ERR_INVALID_PAYLOAD)
			var error := state.water.set_diving(map, state.robot.pos, state.robot.radius, payload.diving)
			if not error.is_empty():
				return _fail(error)
			return _ok([{"type": &"water_layer_changed", "tick": state.tick,
				"payload": {"diving": state.water.diving}}])
		&"water_module":
			if not _manual_world():
				return _fail(ERR_INVALID_COMMAND)
			var error := state.water.install(state, payload.get("module"))
			if not error.is_empty():
				return _fail(error)
			return _ok([{"type": &"module_installed", "tick": state.tick, "payload": {"gear": state.water.equipment}}])
		&"collect_output":
			return state.industry.collect(state, payload)
		&"manufacture":
			return state.industry.manufacture(state, payload)
		&"salvage_rotor":
			if not _bench_manual():
				return _fail(ERR_INVALID_COMMAND)
			return state.industry.salvage_rotor(state, payload)
		&"reclaim_kit":
			return state.industry.reclaim_kit(state, payload)
		&"upgrade_workbench":
			if not _bench_manual():
				return _fail(ERR_INVALID_COMMAND)
			return _track_change(state.industry.upgrade_workbench(state, payload))
		&"retire_workbench":
			if not _bench_manual():
				return _fail(ERR_INVALID_COMMAND)
			return _track_change(state.industry.retire_workbench(state, payload))
		&"trade":
			return state.industry.trade(state, payload)
		&"mall_blueprint_buy":
			return state.industry.buy_mall_blueprint(state, payload)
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
		&"set_kelp_sale":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			return state.kelp_farm.configure_sale(state, payload)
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
		&"place_solar":
			return _track_change(state.power.place_solar(state, payload))
		&"power_install":
			return _track_change(state.power.install(state, payload))
		&"set_power":
			return _track_change(state.power.set_enabled(state, payload))
		&"retire_biomass":
			if _preview_level:
				return _fail(ERR_INVALID_COMMAND)
			return _track_change(state.power.retire_biomass(state, payload))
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
		if state.industry.bench_level == 2 and result.data.get("action") in ["install", "retire_biomass"]:
			state.industry.invalidate_bench()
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
			if payload.get("index") is int and _freight_holds_depot(payload.index):
				return _fail(&"depot_busy")
			error = state.logistics.move_depot(state, map, payload)
		&"move_facility":
			if _field_sweeper != null and str(state.level_id) in _field_sweeper.job_homes():
				return _fail(&"field_sweeper_in_progress")
			if _freight_holds_facility():
				return _fail(&"depot_busy")
			error = Construction.move_facility(state, map, payload)
			if error.is_empty():
				_retarget_base()
		&"device":
			error = _configure_device(payload)
	if not error.is_empty():
		return _fail(error)
	if kind in [&"blueprint", &"move_facility"]:
		state.industry.invalidate_bench()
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
			_revoke_field_assignment(device.id)
		"assign_region":
			# 主动指定本地地形即派驻。旧 clear_zone/随行命令保留原意。
			if not _manual_world() or not is_same(p.get("region"), state.level_id) or p.size() != 3:
				return ERR_INVALID_PAYLOAD
			device.stationed = true
			device.zones.erase(region)
			_revoke_field_assignment(device.id)
		"clear_zone":
			device.zones.erase(region)
			_revoke_field_assignment(device.id)
		"station":
			# 仅影响下一次换区，不打断当前任务或清空载货。
			device.stationed = not device.stationed
			if not device.stationed:
				_revoke_field_assignment(device.id)
			return &""
		"pause":
			device.paused = not device.paused
			if _field_sweeper != null:
				_field_sweeper.pause_assignment(device.id, device.paused)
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
	var count := state.devices.size() + _parked.size() + _sweeper_transit.count() + field_sweeper_markers().size()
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
	while state.devices.has("dev_%d" % serial) or _parked.has("dev_%d" % serial) \
			or _sweeper_transit.contains("dev_%d" % serial) \
			or (_field_sweeper != null and _field_sweeper._jobs.has("dev_%d" % serial)):
		serial += 1
	var device_id := "dev_%d" % serial
	state.spend_materials(cost)
	state.add_device(device_id, spawn, int(recipe["capacity"]))
	# 只影响连续世界新造的清扫机。读档、明确随行、旧世代都沿用原本的驻留选择。
	if recipe_id == RECIPE_SWEEPER and state.generator_version == ConfigLoader.Geography.CONTINUITY:
		state.devices[device_id].stationed = true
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

	if facility_id == WorldState.Water.WET:
		if not state.water.station_access(state.robot.pos):
			return _fail(ERR_OUT_OF_RANGE)
	elif state.robot["pos"].distance_to(facility["pos"]) > UNLOAD_RANGE:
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
	if _preview_level or has_meta(&"pending_continue") or has_meta(&"resume_lock"):
		return []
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
	var velocity := _velocity
	_step_move()
	# 被拒的过界不触发额外吸附。驻留、生产和已经上路的车辆仍按真实步进一次。
	if state.robot.pos == before or _cross_road(before, velocity):
		state.water.sync_layer(state.robot.pos)
		_step_pickup()
	if not _step_automation():
		push_error("自动化调度失败 tick=%d" % state.tick)
	_step_buffs_and_level()


## 在线和离线共用完全相同的自动系统。玩家运动/吸附在此前，玩家专属效果在此后。
func _step_automation(first_event := 0, offline := false) -> bool:
	# 自动续派仅在线；离线只继续已持久化并绑定本次凭证的实际在途。
	var held := {}
	if not _preview_level and not offline and _field_sweeper != null:
		_field_sweeper.pump_assignments(state.tick)
		held = _field_sweeper.held_dock()
	# 未访地不执行本区普通机队作业；已发现远地仍照常推进。
	if not _outside_unvisited_center():
		_step_devices(null, held)
	_remote.step_devices(state, _pending_events, held)
	if _field_busy():
		if offline and _field_offline.is_empty():
			return false
		_pending_events.append_array(_field_sweeper.step_after_player())
		var observations: Array = _field_sweeper.drain_observations()
		if offline:
			_field_offline.observations.append_array(observations)
	# 本区和远区已各自步进；本步到站不能再以驻机身份走第二次。
	if not _preview_level and _sweeper_transit.count() > 0:
		_pending_events.append_array(_sweeper_transit.step(state.tick, state.world_size, _adopt_sweeper))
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


## 仅供离线事务持有的候选副本使用。失败整份丢弃，事件按小片移交，不保留整个离线窗口的日志。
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
			or not _endpoints.is_empty() or not state.pickups.is_empty() \
			or _sweeper_transit.count() > 0 or _field_busy() \
			or not state.logistics.depots.is_empty() or state.ports.needs_home() \
			or not _offline_local_devices_still() or not _remote.can_idle_skip(_regions):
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
	if state.kelp_farm.sale_enabled() or not state.merchants.trade_snapshot(now).rules.is_empty():
		var interval := WorldState.Merchants.AUTO_TICKS
		return mini(limit, now + interval - now % interval)
	return limit


## Only a native, empty local machine exactly at its home can be omitted.
## In either eligible _tick_device branch the only assignment would be the
## same idle mode. Offline never supplies held_dock or launches a field job.
## The existing guards still own industry, remote, power and trading horizons.
func _offline_local_devices_still() -> bool:
	if state.devices.is_empty():
		return true
	if _preview_level or _outside_unvisited_center() or _field_sweeper!=null \
			or not _reserved.is_empty() or state.facilities.size()!=1:
		return false
	var home = _first_facility().get("pos")
	if not home is Vector2 or not home.is_finite():
		return false
	for device: Dictionary in state.devices.values():
		if not device.get("paused") is bool or (not device.paused and not state.wastes.is_empty()) \
				or device.get("pos")!=home or device.get("mode")!="idle" \
				or not is_same(device.get("cargo_used"),0) or device.get("cargo")!={} \
				or device.get("target_id")!="" or device.get("path")!=[] or device.get("path_target")!="" \
				or not is_same(device.get("work"),0) or device.get("avoid",{})!={} \
				or not is_same(device.get("stuck_ticks",0),0):
			return false
	return true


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
	var keep := _field_keep(_sweeper_keep(_endpoints, _sweeper_transit))
	var remote := _remote.prepare(state, _regions, keep)
	_production_grant = &"reserve"
	var automatic := state.industry.production.prepare(state)
	_production_grant = null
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
	_remote.consume(state, _regions, _pending_events, work_units, keep)
	# 普通处理场先实际出料；全局水站和实体分拣每步各由主世界调度一次。
	if not _preview_level and not state.ports.step(state, _remote.running, _pending_events):
		return false
	if automatic:
		_production_grant = work_units
		var finished := state.industry.production.consume(state, work_units)
		_production_grant = null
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
	if ConfigLoader.is_global(state.generator_version):
		# 试走保留原锚点，用全局地表按轴滑动；切换时另以新归属严格校验落点。
		return state.water.can_drive(map, point, radius, true)
	var afloat := state.water.equipment > 0
	var road := Roads.crossing(state.water.roads, point, radius, afloat)
	if road.is_empty():
		return state.water.can_stand(map, point, radius, true)
	return Roads.landing(road, point, radius, afloat).is_finite()


## 仅处理已通过机身碰撞的本步位置；两代地理绝不混用坐标。
func _crossing_at(pos: Vector2) -> Dictionary:
	if ConfigLoader.is_global(state.generator_version):
		if state.water.geo == null:
			return {}
		return state.water.geo.locate(state.level_id, pos)
	var afloat := state.water.equipment > 0
	var road := Roads.crossing(state.water.roads, pos, state.robot.radius, afloat)
	if road.is_empty():
		return {"id": state.level_id, "position": pos}
	var landing := Roads.landing(road, pos, state.robot.radius, afloat)
	return {"id": road.target, "position": landing} if landing.is_finite() else {}


## 所属荒野不是到访。预览没有授权，已有许可也不会因为路过重复发事件。
func _arrive() -> bool:
	if _preview_level or state.visited.has(state.level_id):
		return false
	if ConfigLoader.is_global(state.generator_version) \
			and (state.water.geo == null or not state.water.geo.in_center(state.level_id, state.robot.pos)):
		return false
	state.visited[state.level_id] = true
	_waypoints[state.level_id] = true
	return true


## 冰面来自原生雪岭的干地配置，既不延伸到浮航/浅滩，也不把整个属地荒野视作冰面。
func _on_ice(pos: Vector2) -> bool:
	if not _slippery or state.water.terrain(Vector2i(pos.floor())) != WorldState.Water.LAND:
		return false
	return not ConfigLoader.is_global(state.generator_version) \
			or (state.water.geo != null and state.water.geo.in_center(state.level_id, pos))


func _cross_road(before: Vector2, old_velocity: Vector2) -> bool:
	var proposed: Vector2 = state.robot.pos
	var where := _crossing_at(proposed)
	var from := state.level_id
	if where.get("id") == from:
		if not _on_ice(proposed):
			_velocity = Vector2.ZERO
		if _arrive():
			_pending_events.append({"type": &"center_visited", "tick": state.tick, "payload": {"level_id": from}})
		return true
	var direction := _move_input
	var velocity := _velocity
	var known := state.visited.has(where.get("id"))
	# INF 是快移入口的哨兵。缺页或不合法的接边决不能降级成快移。
	if where.is_empty() or not where.position.is_finite() or not _enter_level(where.id, false, where.position).ok:
		state.robot.pos = before
		_velocity = old_velocity
		state.water.hint = "无法进入邻地 · 请检查岸线和落点"
		return false
	_move_input = direction
	_velocity = velocity if _on_ice(state.robot.pos) else Vector2.ZERO
	_pending_events.append({"type": &"road_crossed", "tick": state.tick,
		"payload": {"from": from, "level_id": state.level_id, "carried": state.used_capacity(),
			"local_shift": state.robot.pos - proposed}})
	if not known and state.visited.has(state.level_id):
		_pending_events.append({"type": &"center_visited", "tick": state.tick, "payload": {"level_id": state.level_id}})
	return true


func _step_move() -> void:
	state.water.hint = ""
	if _on_ice(state.robot.pos):
		_step_move_slippery()
		return
	_velocity = Vector2.ZERO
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

	# 过缝前在原坐标系内计速。仅实际通过的轴能把本步速度带入冰面。
	_velocity = (pos - Vector2(state.robot.pos)) * float(STEPS_PER_SECOND)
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


func _pickup_radius() -> float:
	return PICKUP_RADIUS * state.buff_mult("radius") * _magnet_upgrade_mult()


func _step_pickup() -> void:
	var pos: Vector2 = state.robot["pos"]
	var radius := _pickup_radius()
	if not _outside_unvisited_center():
		state.water.collect(state, radius, _pending_events)
	if state.water.form(pos) != WorldState.Water.LAND:
		return
	var candidates := state.player_wastes_near(pos, radius)
	if candidates.is_empty():
		return

	# 一次把范围内装得下的全都卷走，做出"成片清扫"的手感，
	# 而不是一件一件消失。顺序按距离 → id 稳定排列。
	for row in candidates:
		var waste_id: String = row["id"]
		var field: bool = row.has("field_item")
		var item_id: String
		if field:
			item_id = row.field_item
		else:
			var waste: Dictionary = state.get_waste(waste_id)
			if waste.is_empty():
				continue
			item_id = str(waste.item_id)
		var unit := state.unit_of(item_id)
		# 容量不足时跳过整件，不拆分，移动不受影响。
		if unit < 1 or state.remaining_capacity() < unit:
			continue
		var payload := {"waste_id": waste_id, "item_id": item_id, "quantity": 1, "position": row.pos}
		if field:
			# 只允许由 player_wastes_near 核验过归属、原生位置和可达性的野外件。
			# 驻机与随行机只读经营中心原生表；不能把渲染副本再投进机器预约账。
			if state.field_taken.has(waste_id) or state.has_waste(waste_id):
				continue
			state.field_taken[waste_id] = true
			payload["field"] = true
			payload["level_id"] = state.level_id
		elif not state.take_one_waste(waste_id):
			continue
		state.add_cargo(item_id, 1)
		_pending_events.append({"type": EV_WASTE_COLLECTED, "tick": state.tick, "payload": payload})


## 自动清扫机按编号领任务，返航时可选本区集运站。
## 这是玩家第一件"替我干活"的东西，也是循环闭合的关键。
## 只允许普通存档命名空间或独立测试槽；升级仍需当前槽玩家确认。
func _field_stage_available() -> bool:
	return (RELEASE_FIELD_SWEEP and SaveManager.directory == "user://") or SaveManager.is_test_directory()


func _field_context(candidate: Simulation) -> bool:
	return candidate == self and not _preview_level and state != null \
		and state.generator_version == ConfigLoader.Geography.CONTINUITY and state.water.geo != null


func _field_controller():
	if _field_sweeper == null:
		var script := load("res://systems/world/field_sweeper_controller.gd") as GDScript
		if script == null:
			return null
		_field_sweeper = script.new()
		_field_sweeper._bind_authority(_field_context)
		if not _field_sweeper.attach(self):
			_field_sweeper = null
	return _field_sweeper


func _field_query_allowed() -> bool:
	return _field_stage_available() and _manual_world() and SaveManager.owns_active_session(self) \
		and not _outside_unvisited_center() and state.generator_version == ConfigLoader.Geography.CONTINUITY


func _field_view(phase: StringName) -> Dictionary:
	return {"phase": phase, "region": state.level_id, "route": PackedVector2Array(), "payload": {}}


func begin_field_sweep_quote(device_id: String) -> Dictionary:
	return _begin_field_sweep_device_quote(device_id, "")


func field_envelope_version() -> int:
	return _field_protocol if _storage_schema == FIELD_SCHEMA else 0


## 只给明确同意 v45 的跨区整片作业。原有地图派送仍不隐式启用野外规则。
func begin_field_sweep_region_quote(device_id: String, target_id: int) -> Dictionary:
	cancel_field_sweep_quote()
	if not _field_query_allowed() or field_envelope_version() == 2:
		return _field_view(&"disabled")
	if target_id == state.level_id:
		return begin_field_sweep_quote(device_id)
	if _field_controller() == null or not _field_sweeper.assignment_room(device_id):
		return _field_view(&"unavailable")
	if target_id < 1 or target_id > SweeperTransit.DISTRICTS:
		return _field_view(&"invalid")
	var route := _begin_sweeper_quote(device_id, Vector2i.ZERO, target_id, true)
	_field_cross = {"id": device_id, "target": target_id, "serial": _sweeper_serial}
	return _field_cross_view(route)


func _field_cross_view(raw: Dictionary) -> Dictionary:
	var view := raw.duplicate(true)
	view["cross_region"] = true
	view["docking"] = false
	view["region"] = _field_cross.target
	if view.phase == &"ready":
		if _sweeper_quote.is_empty() or _field_destination_station(_sweeper_quote.target, _sweeper_quote.base).is_empty():
			view.phase = &"unavailable"
			view["detail"] = &"destination_unavailable"
			view.payload = {}
			view.route = PackedVector2Array()
			view.erase("confirm_by")
			cancel_field_sweep_quote()
		else:
			_field_cross["payload"] = view.payload.duplicate()
	elif view.phase != &"pending":
		cancel_field_sweep_quote()
	return view


func _field_destination_station(target: int, expected: Vector2) -> String:
	if not state.visited.has(target) or _facility_position(target, true) != expected:
		return ""
	var key := str(target)
	var live: WorldState = _remote.running.get(key)
	if live != null:
		return live.facilities.keys()[0] if live.facilities.size() == 1 else ""
	var sites: Array = _regions.get(key, {}).get("facilities", [])
	return sites[0].get("id", "") if sites.size() == 1 else ""


func _field_commit_authorized() -> bool:
	var storage := load("res://systems/progress/save_manager.gd") as GDScript
	return _field_query_allowed() and storage.has_method("committing_field_sweep") \
		and is_same(storage.call("committing_field_sweep", self), true)


func _submit_cross_field(payload: Dictionary) -> Dictionary:
	if _field_cross.is_empty() or field_envelope_version() == 2 or not _sweeper_quote_current() \
			or _sweeper_serial != _field_cross.serial or payload != _field_cross.get("payload", {}):
		return _fail(&"quote_changed")
	var quote := _sweeper_quote
	if not quote.whole_region or quote.target != _field_cross.target \
			or quote.device_id != _field_cross.id or not _field_sweeper.assignment_room(quote.device_id):
		return _fail(&"quote_changed")
	var site := _field_destination_station(quote.target, quote.base)
	if site.is_empty():
		return _fail(&"destination_unavailable")
	var result := _submit_sweeper_dispatch(payload, true)
	if not result.ok:
		return result
	_field_cross = {}
	if not _field_sweeper.grant_cross_assignment(quote.device_id, quote.target, site, payload.quote_id):
		return _fail(&"assignment_changed")
	_storage_schema = FIELD_SCHEMA
	_field_protocol = FIELD_PROTOCOL
	_remote.set_storage_schema(_storage_schema)
	result.data = {"field_cross": true, "destination": quote.target,
		"station": site, "device_id": quote.device_id}
	return result


func _begin_field_sweep_device_quote(device_id: String, native_id: String) -> Dictionary:
	cancel_field_sweep_quote()
	if not _field_query_allowed():
		return _field_view(&"disabled")
	if _field_controller() == null or state.facilities.size() != 1:
		return _field_view(&"unavailable")
	if not _field_sweeper.assignment_room(device_id) or not _field_sweeper._ready_device(device_id, _first_facility(), true):
		return _field_view(&"busy")
	var cursor = state.water.geo.field_cursor(state.level_id) if native_id.is_empty() else null
	if cursor == null and native_id.is_empty():
		return _field_view(&"unavailable")
	_field_ask = {"id": device_id, "cursor": cursor, "pending": "",
		"candidates": [] if native_id.is_empty() else [native_id], "slices": 0,
		"deadline": Time.get_ticks_usec() + FIELD_QUOTE_USEC}
	return _field_view(&"pending")


func cancel_field_sweep_quote() -> void:
	if not _field_cross.is_empty():
		_field_cross = {}
		cancel_sweeper_quote()
	if not _field_ask.is_empty() and _field_sweeper != null:
		_field_sweeper.cancel(_field_ask.id)
	_field_ask = {}


func _finish_field_preview(phase: StringName) -> Dictionary:
	cancel_field_sweep_quote()
	return _field_view(phase)


func pump_field_sweep_quote() -> Dictionary:
	if not _field_cross.is_empty():
		if not _field_query_allowed() or field_envelope_version() == 2 or _sweeper_serial != _field_cross.serial:
			return _finish_field_preview(&"stale")
		return _field_cross_view(pump_sweeper_quote())
	if not _field_query_allowed() or _field_ask.is_empty():
		return _finish_field_preview(&"stale")
	var ask := _field_ask
	var now := Time.get_ticks_usec()
	if now >= int(ask.get("confirm_by", ask.deadline)):
		return _finish_field_preview(&"budget")
	if ask.has("view"):
		return ask.view.duplicate(true)
	if ask.slices >= 360:
		return _finish_field_preview(&"budget")
	ask.slices += 1
	if ask.cursor != null:
		var catalog: Dictionary = ask.cursor.pump(state.water.geo, state.field_taken)
		if catalog.status == &"pending":
			return _field_view(&"pending")
		if catalog.status != &"remaining":
			return _finish_field_preview(&"no_work" if catalog.status == &"complete" else &"unavailable")
		# 同一半开地名内先试靠真实接收站最近的件。和目录原顺序解耦但稳定。
		var at: Vector2i = state.water.geo.absolute(state.level_id, Vector2i(_first_facility().pos.floor()))
		ask.candidates = _field_sweeper.ordered_near(catalog.ids, at).slice(0, 4)
		ask.cursor = null
		return _field_view(&"pending")
	if ask.pending.is_empty():
		if ask.candidates.is_empty():
			return _finish_field_preview(&"budget")
		ask.pending = ask.candidates.pop_front()
		if _field_sweeper.begin_quote(ask.id, ask.pending, true).get("phase") != &"pending":
			ask.pending = ""
		return _field_view(&"pending")
	_field_sweeper.pump_quote(_field_sweeper.frame + 1)
	var view: Dictionary = _field_sweeper.inspect(ask.id)
	if view.get("phase") == &"ready":
		var result := _field_view(&"ready")
		ask.confirm_by = now + SWEEPER_CONFIRM_USEC
		result.confirm_by = ask.confirm_by
		result["docking"] = view.docking
		result.payload = {"quote_id": view.token}
		for p: Vector2i in _field_sweeper._quotes[ask.id].proof.outbound:
			result.route.append(Vector2(p) + Vector2.ONE * 0.5)
		ask.view = result
		return result.duplicate(true)
	if view.get("phase") != &"pending":
		_field_sweeper.cancel(ask.id)
		ask.pending = ""
	return _field_view(&"pending")


func _submit_field_sweep(payload: Dictionary) -> Dictionary:
	if not _field_commit_authorized():
		return _fail(ERR_INVALID_COMMAND)
	if not _field_cross.is_empty():
		return _submit_cross_field(payload)
	if _field_ask.is_empty() or not _field_ask.has("view") or Time.get_ticks_usec() >= _field_ask.confirm_by \
			or payload != _field_ask.view.payload or not _field_sweeper.confirm_assignment(_field_ask.id, payload.quote_id):
		return _fail(&"quote_changed")
	var id: String = _field_ask.id
	var departure := not is_same(_field_ask.view.get("docking"), true)
	_field_ask = {}
	if _storage_schema < FIELD_SCHEMA:
		_field_protocol = FIELD_PROTOCOL
	_storage_schema = FIELD_SCHEMA
	_remote.set_storage_schema(_storage_schema)
	return _ok([{"type": &"field_sweeper_departed" if departure else &"field_sweeper_assigned", "tick": state.tick,
		"payload": {"device_id": id, "level_id": state.level_id}}])


func _field_keep(keep: Array) -> Array:
	if _field_sweeper == null:
		return keep
	var keys := keep.duplicate()
	for home in _field_sweeper.needed():
		if home not in keys:
			keys.append(home)
	return keys


func _revoke_field_assignment(id: String) -> void:
	if _field_sweeper != null:
		_field_sweeper.revoke_assignment(id)


func _field_busy() -> bool:
	return _field_sweeper != null and _field_sweeper.boundary_blocked()


func cancel_field_sweeper_at_boundary(device_id: String) -> bool:
	return _field_query_allowed() and _field_sweeper != null and _field_sweeper.pause_assignment(device_id, true)


func field_sweeper_markers() -> Array:
	return _field_sweeper.markers() if _field_sweeper != null and not _preview_level else []


func _field_assignment_here() -> bool:
	return _field_sweeper != null and not _preview_level and _field_sweeper.has_assignment_home(state.level_id)


func _field_area_cleared() -> bool:
	if _field_sweeper == null or _preview_level:
		return false
	return _field_sweeper.assignment_status().any(func(row):
		return row.home == state.level_id and row.status == &"complete")


func _reset_field_runtime() -> void:
	_field_sweeper = null
	_field_ask = {}
	_field_cross = {}
	_field_offline = {}
	_field_protocol = 0
	if has_meta(&"field_sweeper_controller"):
		remove_meta(&"field_sweeper_controller")


func _clear_offline_field_evidence() -> void:
	_field_offline = {}


func _bind_offline_field_evidence(scope: Dictionary) -> bool:
	if _storage_schema != FIELD_SCHEMA or not has_meta(&"pending_continue") or not _field_offline.is_empty() \
			or scope.get("candidate") != get_instance_id() or scope.get("world") != state.get_instance_id() \
			or scope.get("source_tick") != state.tick or not scope.get("target_tick") is int:
		return false
	var allowed := {}
	if _field_sweeper != null:
		for row: Dictionary in _field_sweeper.snapshot_rows():
			allowed[row.device] = row
	_field_offline = {"scope": scope.duplicate(true), "jobs": allowed, "observations": []}
	return true


func _field_returned_home(home: int, device: String) -> bool:
	if home == state.level_id:
		return state.devices.has(device)
	var remote: WorldState = _remote.running.get(str(home))
	if remote != null:
		return remote.devices.has(device)
	var frozen: Dictionary = _regions.get(str(home), {})
	return frozen.get("residents", []).any(func(row): return row.id == device)


func _checked_offline_field_delta(scope: Dictionary) -> Variant:
	if _field_offline.is_empty() or _field_offline.scope != scope or scope.world != state.get_instance_id() \
			or scope.candidate != get_instance_id() or scope.target_tick != state.tick:
		return null
	var picked := {}
	var unloaded := {}
	for note: Dictionary in _field_offline.observations:
		var job: Dictionary = _field_offline.jobs.get(note.device, {})
		if job.is_empty() or note.job != job.id or note.field != job.field or note.route_id != job.route_id \
				or note.home != job.home or note.station != job.station or note.item != job.item \
				or note.unit != job.unit or note.owners != ["field"] or note.tick <= scope.source_tick \
				or note.tick > scope.target_tick:
			return null
		match note.type:
			"claim":
				if picked.has(job.field) or job.used > 0 or note.phase != "pickup" or not note.pickup_committed \
						or not note.before.is_empty() or note.after != {job.item: 1} \
						or note.used_before != 0 or note.used_after != job.unit \
						or note.position != Vector2(job.cell[0] + 0.5, job.cell[1] + 0.5):
					return null
				picked[job.field] = true
			"unload":
				if unloaded.has(note.device) or (job.used == 0 and not picked.has(job.field)) \
						or note.phase != "unload" or not note.transfer_committed \
						or note.before != {job.item: 1} or not note.after.is_empty() \
						or note.used_before != job.unit or note.used_after != 0 \
						or note.station_after != note.station_before + 1 \
						or note.position != Vector2(job.station_world[0], job.station_world[1]):
					return null
				unloaded[note.device] = true
			_:
				return null
	var active := {}
	if _field_sweeper != null:
		for actual: Dictionary in _field_sweeper.snapshot_rows():
			active[actual.device] = actual
	for id in _field_offline.jobs:
		var original: Dictionary = _field_offline.jobs[id]
		var loaded: bool = original.used > 0 or picked.has(original.field)
		if active.has(id):
			var current: Dictionary = active[id]
			if state.devices.has(id) or current.id != original.id or current.route_id != original.route_id \
					or current.used != (original.unit if loaded and not unloaded.has(id) else 0):
				return null
		elif not _field_returned_home(original.home, id) or (loaded and not unloaded.has(id)):
			return null
	var result := picked.keys()
	result.sort()
	return result


func _sweeper_preview(phase: StringName, radius := 0.0, detail := &"") -> Dictionary:
	return {"phase": phase, "radius": radius, "detail": detail,
		"route": PackedVector2Array(), "payload": {}}


func cancel_sweeper_quote() -> void:
	_sweeper_serial += 1
	_sweeper_quote = {}
	if _sweeper_search != null:
		_sweeper_search.cancel()
		_sweeper_search = null
	# 已发起的原生图计算只回收、不阻塞，也不会因反复点图而累积。
	if _sweeper_center_job != null and _sweeper_center_job.done:
		_sweeper_center_job = null


func _sweeper_device_ready(device: Dictionary) -> bool:
	return not device.is_empty() and device.cargo.is_empty() and device.cargo_used == 0 \
		and (device.paused or device.mode == "idle") and map.can_stand(device.pos, SweeperTransit.RADIUS)


func _sweeper_stamp(device: Dictionary) -> String:
	return JSON.stringify([device.id, device.pos.x, device.pos.y, device.grade, device.capacity,
		device.paused, device.stationed, device.mode, device.target_id, device.work, device.zones], "", true, true)


## 新派工只接收命名地形 ID。点击位置不决定落点或工作半径。
func begin_sweeper_region_quote(device_id: String, target_id: int) -> Dictionary:
	if target_id < 1 or target_id > SweeperTransit.DISTRICTS:
		cancel_sweeper_quote()
		return _sweeper_preview(&"invalid")
	return _begin_sweeper_quote(device_id, Vector2i.ZERO, target_id)


## 兼容原有按世界格询价；从旧版在途记录抵达仍使用原本的格心和半径。
func begin_sweeper_quote(device_id: String, target_world: Vector2i) -> Dictionary:
	return _begin_sweeper_quote(device_id, target_world, 0)


func _begin_sweeper_quote(device_id: String, target_world: Vector2i, region_id: int, relay := false) -> Dictionary:
	cancel_sweeper_quote()
	if _preview_level or not _manual_world() or _outside_unvisited_center() \
			or state.generator_version != ConfigLoader.Geography.CONTINUITY:
		return _sweeper_preview(&"invalid")
	var geo := state.water.geo
	if geo == null or target_world.x < 0 or target_world.x >= state.world_size.x \
			or target_world.y < 0 or target_world.y >= state.world_size.y:
		return _sweeper_preview(&"invalid")
	var device := state.get_device(device_id)
	if not _sweeper_device_ready(device):
		return _sweeper_preview(&"busy")
	var whole := region_id != 0
	var radius := 0.0 if whole else float(Auto.RANGES[device.grade])
	var target := region_id if whole else geo.owner(target_world)
	if not state.visited.has(target):
		return _sweeper_preview(&"unvisited", radius)
	var base := _facility_position(target, true)
	if not base.is_finite():
		return _sweeper_preview(&"unavailable", radius)
	if whole:
		# 到已勘察处理站所在格心。干路脚印、全程寻路和站点连通性仍按原流程校验。
		target_world = geo.absolute(target, Vector2i(base.floor()))
		if geo.owner(target_world) != target:
			return _sweeper_preview(&"unavailable", radius)
	var point := Vector2(geo.relative(target, target_world)) + Vector2.ONE * 0.5
	if target == state.level_id:
		if not state.sweeper_target(map, point):
			return _sweeper_preview(&"invalid", radius)
		var same := _sweeper_preview(&"local_ready", radius)
		same["position"] = point
		return same
	if not Rect2(0, 0, map.width, map.height).has_point(point) or not _regions.has(str(target)):
		return _sweeper_preview(&"invalid", radius)
	if _sweeper_transit.count() >= SweeperTransit.MAX_TRIPS:
		return _sweeper_preview(&"busy", radius, &"fleet_limit")
	_sweeper_search = SweeperRelay.new() if relay else SweeperRoute.new()
	var phase := _sweeper_search.begin(geo, state.level_id, device.pos, target, point)
	if phase != &"pending":
		cancel_sweeper_quote()
		return _sweeper_preview(&"invalid", radius, phase)
	_sweeper_quote = {"device_id": device_id, "source": state.level_id, "target": target,
		"point": point, "world_point": target_world, "base": base, "radius": radius, "paused": device.paused,
		"whole_region": whole,
		"stamp": _sweeper_stamp(device), "generation": get_meta(&"save_generation", 0),
		"state_id": state.get_instance_id(), "geo_id": geo.get_instance_id(),
		"deadline": Time.get_ticks_usec() + SWEEPER_QUOTE_USEC}
	return _sweeper_preview(&"pending", radius)


func _sweeper_quote_current() -> bool:
	if _sweeper_quote.is_empty() or _preview_level or not _manual_world() or _outside_unvisited_center():
		return false
	var quote := _sweeper_quote
	if quote.has("confirm_by") and Time.get_ticks_usec() >= int(quote.confirm_by):
		return false
	var device := state.get_device(quote.device_id)
	return _sweeper_device_ready(device) and _sweeper_stamp(device) == quote.stamp \
		and state.level_id == quote.source and state.get_instance_id() == quote.state_id \
		and get_meta(&"save_generation", 0) == quote.generation and state.water.geo != null \
		and state.water.geo.get_instance_id() == quote.geo_id and state.visited.has(quote.target) \
		and _regions.has(str(quote.target)) and _facility_position(quote.target, true) == quote.base


func _sweeper_center(id: int) -> StringName:
	var geo := state.water.geo
	if geo._has_center_config(id, false):
		return &"ready"
	if _sweeper_center_job != null:
		if not _sweeper_center_job.done:
			return &"pending"
		var done := _sweeper_center_job
		_sweeper_center_job = null
		if done.token == _sweeper_serial and done.target == id:
			# 本帧只绑定一份 64² 静态地形；寻路预算从下一帧继续计。
			if done.value.is_empty() or not geo._prepare_center(id, done.value, false):
				return &"unavailable"
			return &"pending"
	var request := ConfigLoader._arrival_request(id, state.world_seed, _arrivals._inputs)
	if request.is_empty():
		return &"unavailable"
	_sweeper_center_job = ArrivalCache.Calculation.new()
	_sweeper_center_job.begin(_sweeper_serial, id, false, request)
	return &"pending"


func _sweeper_quote_finish(phase: StringName, radius: float, detail := &"") -> Dictionary:
	cancel_sweeper_quote()
	return _sweeper_preview(phase, radius, detail)


func pump_sweeper_quote() -> Dictionary:
	var radius := float(_sweeper_quote.get("radius", 0.0))
	if not _sweeper_quote_current():
		return _sweeper_quote_finish(&"stale", radius)
	var quote := _sweeper_quote
	if quote.has("view"):
		return quote.view.duplicate(true)
	if Time.get_ticks_usec() >= quote.deadline:
		return _sweeper_quote_finish(&"budget", radius)
	if not quote.has("route"):
		if _sweeper_search == null:
			return _sweeper_quote_finish(&"stale", radius)
		var phase := _sweeper_search.pump()
		if phase == &"pending":
			var wanted := _sweeper_search.required_center()
			if wanted > 0 and _sweeper_center(wanted) == &"unavailable":
				if _sweeper_search is SweeperRelay and _sweeper_search.abandon_relay():
					return _sweeper_preview(&"pending", radius)
				return _sweeper_quote_finish(&"unavailable", radius)
			return _sweeper_preview(&"pending", radius)
		if phase != &"ready":
			return _sweeper_quote_finish(&"no_route" if phase == &"blocked" else phase, radius)
		var route := _sweeper_search.take_result()
		_sweeper_search = null
		if route.is_empty() or route.get("to_id") != quote.target or route.get("to_local") != quote.point \
				or not route.get("cells") is PackedVector2Array or route.cells.is_empty() \
				or Vector2i(route.cells[route.cells.size() - 1]) != quote.world_point:
			return _sweeper_quote_finish(&"unavailable", radius)
		if quote.whole_region:
			route["whole_region"] = true
		quote["route"] = route
		# 同一帧不叠加 A*、终点底图装配和本地洪泛。
		return _sweeper_preview(&"pending", radius)
	var center := _sweeper_center(quote.target)
	if center == &"pending":
		return _sweeper_preview(&"pending", radius)
	if center != &"ready":
		return _sweeper_quote_finish(&"unavailable", radius)
	var cfg := state.water.geo.center_config(quote.target, false)
	if cfg.is_empty():
		return _sweeper_quote_finish(&"unavailable", radius)
	var terrain := TestMap.new()
	terrain.setup(cfg.map_width, cfg.map_height, cfg.blocked_cells)
	if not terrain.can_stand(quote.point, SweeperTransit.RADIUS) \
			or not terrain.reachable_from(Vector2i(quote.base.floor())).has(Vector2i(quote.point.floor())):
		return _sweeper_quote_finish(&"invalid", radius)
	var wire := PackedVector2Array()
	for cell: Vector2 in quote.route.cells:
		wire.append(cell + Vector2.ONE * 0.5)
	var token := JSON.stringify([get_instance_id(), _sweeper_serial, quote.state_id, quote.geo_id,
		quote.generation, quote.stamp, quote.target, quote.world_point.x, quote.world_point.y], "", true, true).sha256_text()
	var view := _sweeper_preview(&"ready", radius, &"paused" if quote.paused else &"")
	view["route"] = wire
	view["payload"] = {"quote_id": token}
	view["paused"] = quote.paused
	quote["confirm_by"] = Time.get_ticks_usec() + SWEEPER_CONFIRM_USEC
	view["confirm_by"] = quote.confirm_by
	quote["view"] = view
	return view.duplicate(true)


func _submit_sweeper_dispatch(payload: Dictionary, cross_field := false) -> Dictionary:
	# 普通派工不借用野外存档授权；显式跨区整片作业走自己的事务。
	if not (_field_commit_authorized() if cross_field else SaveManager.committing_sweeper_dispatch(self)):
		return _fail(ERR_INVALID_COMMAND)
	if payload.size() != 1 or not payload.get("quote_id") is String or not _sweeper_quote_current() \
			or payload != _sweeper_quote.get("view", {}).get("payload", {}):
		return _fail(&"quote_changed")
	var quote := _sweeper_quote
	var key := str(quote.target)
	if _sweeper_transit.count() >= SweeperTransit.MAX_TRIPS or not _remote.ensure(key, _regions):
		return _fail(&"destination_unavailable")
	var device := state.get_device(quote.device_id)
	if not _sweeper_transit.add(device, quote.route, state.world_size):
		return _fail(&"quote_changed")
	# 世界、几何、站址、保留资源和身份核验完毕才移交源区域设备。
	_revoke_field_assignment(device.id)
	_release_reservation(device.id)
	state.devices.erase(device.id)
	_parked.erase(device.id)
	_storage_schema = maxi(_storage_schema, SweeperTransit.SCHEMA)
	_remote.set_storage_schema(_storage_schema)
	cancel_sweeper_quote()
	return _ok([{"type": &"sweeper_dispatched", "tick": state.tick,
		"payload": {"device_id": device.id, "source": quote.source, "level_id": quote.target}}])


func _adopt_sweeper(row: Dictionary) -> bool:
	var key := str(row.target)
	if row.target == state.level_id:
		if not state.adopt_sweeper(row, map):
			return false
		_parked.erase(row.id)
		return true
	if not _remote.ensure(key, _regions) or not _remote.adopt_sweeper(state, row):
		return false
	_parked[row.id] = true
	return true


## 只报告当前处理站作业区，不把野外原生件、邻地或未勘察预览计作已清。
func _sweeper_area_cleared() -> bool:
	if _preview_level or not state.visited.has(state.level_id) or not state.wastes.is_empty() \
			or state.devices.is_empty() or state.facilities.is_empty():
		return false
	var home: Vector2 = _first_facility().pos
	for device: Dictionary in state.devices.values():
		if device.mode != "idle" or device.cargo_used != 0 or not device.cargo.is_empty() \
				or device.pos.distance_to(home) > Rules.DEVICE_DEPOSIT_RANGE * 1.5:
			return false
	return true


func _sweeper_workshop_phase(device: Dictionary, to_field: bool) -> StringName:
	match device.mode:
		"collect":
			return &"pickup" if device.work > 0 else (&"moving" if not device.target_id.is_empty() else &"searching")
		"return":
			if not to_field and device.cargo_used > 0:
				var facility := _first_facility()
				if not facility.is_empty() and device.pos.distance_to(facility.pos) <= Rules.DEVICE_DEPOSIT_RANGE and map.clear_segment(device.pos, facility.pos):
					var left: int = facility.input_limit - state.facility_input_used(facility)
					if not device.cargo.is_empty() and device.cargo.keys().all(func(id): return state.unit_of(id) > left):
						return &"blocked"
			return &"returning"
		_:
			return &"idle" if device.paused else &"searching"


func _step_devices(active: WorldState = null, held_dock: Dictionary = {}) -> void:
	if state.devices.is_empty():
		return
	var ids: Array = state.devices.keys()
	ids.sort()
	for device_id in ids:
		if not state.devices.has(device_id):
			continue
		var device: Dictionary = state.devices[device_id]
		if held_dock.has(device_id):
			var base: Vector2 = _first_facility().pos
			if device.pos != base:
				device.mode = "return"
				_move_via_path(device, base, "@home", Auto.SPEED[device.grade])
			if device.pos == base:
				device.mode = "idle"
				if device.path_target == "@home":
					device.path = []
					device.path_target = ""
			continue
		_tick_device(device, state if active == null else active)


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


static func _path_length(path: Array) -> float:
	var length := 0.0
	for i in range(1, path.size()):
		length += Vector2i(path[i - 1]).distance_to(path[i])
	return length


## 只在返航起点比较两条可走路线。已出发不追逐空位，站点失效则改回主场。
func _try_field(active: WorldState, device: Dictionary, base: Vector2) -> bool:
	if device.path_target == "@home" and not device.path.is_empty():
		return false
	var station := active.field_station
	if not station.bound(state.level_id):
		return false
	var pos: Vector2 = device.pos
	var port := station.fleet_port(active, state, device)
	if not port.is_finite() or not _accessible(port) or not _accessible(pos):
		return false
	if device.path_target != "@field" or device.path.is_empty():
		var origin := Vector2i(pos.floor())
		var path := _device_grid.get_id_path(origin, Vector2i(port.floor()))
		var home := _device_grid.get_id_path(origin, Vector2i(base.floor()))
		if path.is_empty() or (not home.is_empty() and _path_length(path) >= _path_length(home)):
			device.path_target = "@home"
			device.path = home
			return false
		device.path_target = "@field"
		device.path = path
	if pos.distance_to(port) <= Rules.DEVICE_DEPOSIT_RANGE and map.clear_segment(pos, port):
		var receipt := station.receive_device(active, state, device, map)
		device.path_target = ""
		device.path = []
		if receipt.is_empty():
			return false
		_finish_deposit(device, receipt.id, receipt.moved)
		return true
	if not _move_via_path(device, port, "@field", Auto.SPEED[device.grade]):
		return false
	_check_stuck(device)
	return true


func _tick_device(device: Dictionary, active: WorldState) -> void:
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
			if cargo_used > 0 and _try_field(active, device, base):
				return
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
	if device.path_target == "@field":
		device.path = []
		device.path_target = ""
	var batch := state.transfer_batch(device.cargo, facility)
	_finish_deposit(device, facility.id, batch.moved)


func _finish_deposit(device: Dictionary, facility_id: String, moved: Array) -> void:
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
			"facility_id": facility_id,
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
	if not state.buff_defs.is_empty() and not _outside_unvisited_center():
		_buff_timer += 1.0 / float(STEPS_PER_SECOND)
		var interval := float(_buff_config.get("spawn_interval", 11.0))
		if _buff_timer >= interval:
			_buff_timer = 0.0
			_spawn_buff_pickup()

	# 玩家踩到就生效
	if not _outside_unvisited_center():
		_collect_pickup_near_robot()

	# 在处理场旁边修机：每秒回 5 点完整度
	if state.hp < state.hp_max and not _outside_unvisited_center():
		var facility_regen := _first_facility()
		if not facility_regen.is_empty():
			if state.robot["pos"].distance_to(facility_regen["pos"]) <= UNLOAD_RANGE:
				state.hp = mini(state.hp_max, state.hp + 1)

	# 清场仍发一次反馈，旧地标不发放下一编号的通行权。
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
	var landing: Vector2 = facility["pos"] + Vector2(0.0, 1.2)
	if not state.water.can_stand(map, landing, state.robot.radius):
		landing = facility.pos
	if state.water.can_stand(map, landing, state.robot.radius):
		state.robot.pos = landing
		state.water.sync_layer(landing)
	state.hp = int(float(state.hp_max) * 0.4)
	_move_input = Vector2.ZERO
	_pending_events.append({
		"type": EV_OVERLOADED,
		"tick": state.tick,
		"payload": {"hp": state.hp},
	})


# ================================================================ 入口 3：query

func _blocked_route(goal: int, reason: String) -> Dictionary:
	return {"goal": goal, "hops": [], "path": [], "arrived": false, "blocked": true, "reason": reason}


## 旧档保留原有快移权；全球地形必须确实到访经营中心。
func _waypoint_open(id: int) -> bool:
	return is_same(_waypoints.get(id), true) and (not ConfigLoader.is_global(state.generator_version) \
			or is_same(state.visited.get(id), true))


## 旧地形只连接真实到访过、当前装备可通的双向共享边。全球地形没有分区路网。
func _atlas_links() -> Array:
	var links := []
	var exits := {}
	for id: int in state.visited:
		exits[id] = Roads.exits_for(id, state.world_seed, state.generator_version)
	for id: int in exits:
		for road: Dictionary in exits[id]:
			if not Roads._valid_edge(road) or road.target <= id or not exits.has(road.target):
				continue
			if Roads._connected(id, road, exits[road.target], state.water.equipment > 0):
				links.append({"from": id, "to": road.target})
	return links


## 开图时只复制当前可知的标记。缺少实测站址时留空，不能因看地图而
## 装配一张未踏足的冷地图。这里只预告快移，提交仍按当步重验货物和落点。
func _atlas_data() -> Dictionary:
	if _preview_level or state.robot.is_empty() or state.facilities.is_empty():
		return {}
	var globe := ConfigLoader.is_global(state.generator_version)
	var facilities := {}
	for id: int in state.visited:
		var pos := _facility_position(id, true)
		if pos.is_finite():
			facilities[id] = pos
	var travel := {}
	if _manual_world() and state.cargo.is_empty():
		for id: int in _waypoints:
			if id != state.level_id and _waypoint_open(id):
				travel[id] = true
	var water_count := 0
	var land_count := 0
	for item in state.cargo:
		if WorldState.Water.GOODS.has(item):
			water_count += int(state.cargo[item])
		else:
			land_count += int(state.cargo[item])
	var landmarks := []
	if globe and state.water.geo != null:
		landmarks = state.water.geo.discovered_landmarks(state.field_taken)
	return {"facilities": facilities, "dock": state.water.station.pos, "travel": travel,
		"visited": state.visited.duplicate(), "waypoints": _waypoints.duplicate(),
		"links": [] if globe else _atlas_links(), "landmarks": landmarks,
		"water_count": water_count, "land_count": land_count}


## 空图没有造访记录，已迁移的场必须用驻留现场或最近一次冻结的实际位置。
func _facility_position(id: int, known_only := false) -> Vector2:
	if id == state.level_id:
		return _first_facility().pos
	var key := str(id)
	var live: WorldState = _remote.running.get(key)
	if live != null:
		return Vector2.INF if live.facilities.is_empty() else live.facilities.values()[0].pos
	if _regions.has(key):
		var placed: Array = _regions[key].get("facilities", [])
		if placed.is_empty() or not placed[0].has("x") or not placed[0].has("y"):
			return Vector2.INF
		return Vector2(placed[0].x, placed[0].y)
	if known_only or state.water.geo == null:
		return Vector2.INF
	var cfg := state.water.geo.center_config(id, false)
	var original: Array = cfg.get("facilities", [])
	return Vector2.INF if original.is_empty() else original[0].pos


## 全局引路只投影真实可走格。path 沿一路径连续展开，hops 每次变更地名时记录一次。
func _global_directions(goal: int, dock: bool) -> Dictionary:
	var geo := state.water.geo
	if geo == null:
		return _blocked_route(goal, "世界地形暂不可用")
	var target := WorldState.Water.SHORE if dock else _facility_position(goal)
	if not target.is_finite() or not geo.owns_position(goal, target):
		return _blocked_route(goal, "无法定位目的地")
	var pos: Vector2 = state.robot.pos
	var arrived := goal == state.level_id and not _outside_unvisited_center() \
			and (state.water.station_access(pos) if dock else pos.distance_to(target) <= UNLOAD_RANGE)
	if arrived:
		return {"goal": goal, "hops": [], "path": [], "arrived": true, "blocked": false}
	var path := state.water.path_to_place(map, pos, goal, target, state.robot.radius)
	if path.is_empty():
		return _blocked_route(goal, "前方无法通行 · 沿岸绕行或检查浮航模块")
	var cells: Array[Vector2i] = []
	for point in path:
		cells.append(geo.absolute(state.level_id, Vector2i(point.floor())))
	var hops := geo.hops(state.level_id, cells)
	if (goal != state.level_id and hops.is_empty()) or (not hops.is_empty() and hops.back() != goal):
		return _blocked_route(goal, "无法接续引路")
	return {"goal": goal, "hops": hops, "path": path, "arrived": arrived}


func _directions(goal: int, dock := false) -> Dictionary:
	var start := _started()
	var result := _route_to(goal, dock)
	_elapsed("route", start)
	return result


func _route_to(goal: int, dock: bool) -> Dictionary:
	if goal < 1 or goal > ConfigLoader.load_level_list().size() or state.facilities.is_empty():
		return {}
	if ConfigLoader.is_global(state.generator_version):
		return _global_directions(goal, dock)
	var pos: Vector2 = state.robot.pos
	var radius: float = state.robot.radius
	var current := goal == state.level_id
	var hops := Roads.geographic_route(state.level_id, goal, state.world_seed,
			state.water.equipment > 0, state.generator_version)
	if not current and hops.is_empty():
		return _blocked_route(goal, "当前装备找不到连通的岸线或水路")
	var path := []
	var arrived := false
	if current:
		var target: Vector2 = WorldState.Water.SHORE if dock else _first_facility().pos
		arrived = state.water.station_access(pos) if dock else pos.distance_to(target) <= UNLOAD_RANGE
		if dock:
			if not state.water.active:
				return _blocked_route(goal, "当前地点没有水域站")
			path = state.water.route_to_station(map, pos, radius).get("path", [])
		else:
			path = state.water.path_to_point(map, pos, target, radius)
	else:
		for side in state.water.roads:
			if side.target == hops[0]:
				path = state.water.path_to_edge(map, pos, side, radius)
				break
	if path.is_empty() and not arrived:
		return _blocked_route(goal, "前方无法通行 · 沿岸绕行或检查浮航模块")
	return {"goal": goal, "hops": hops, "path": path, "arrived": arrived}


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
const VirginPreview := preload("res://systems/world/virgin_region_preview.gd")


## 只有场景明确请求、且本区没有任何进度或安装记录时，才省略邻区模拟副本。
func _virgin_neighbor(id: int) -> bool:
	var key := str(id)
	return not _preview_level and id != state.level_id and not _regions.has(key) and not _remote.running.has(key) \
		and not state.ecology._plots.has(key) and not state.remediation.installed_for(id) \
		and not state.field_station.bound(id) and not state.auxiliary.bound(id) \
		and state.harvesters.marker(state, id).is_empty() and state.refineries.marker(state, id).is_empty()


func _neighbor_preview(id: int, view_filter: Dictionary) -> Dictionary:
	if _preview_level or id == state.level_id or id < 1 or id > ConfigLoader.load_level_list().size():
		return {}
	var globe := ConfigLoader.is_global(state.generator_version)
	var visible := false
	if globe:
		var region = view_filter.get("region")
		if not region is Rect2 or state.water.geo == null:
			return {}
		for center in state.water.geo.visible_centers(state.level_id, region):
			if center.id == id:
				visible = true
				break
	else:
		for road in state.water.roads:
			if road.target == id:
				visible = true
				break
	if not visible:
		return {}
	var virgin := not globe and is_same(view_filter.get("render_only"), true) and _virgin_neighbor(id)
	if virgin and is_same(view_filter.get("page_terrain"), true):
		var chunked := ConfigLoader.preview_land(id - 1, state.world_seed)
		if not chunked.is_empty() and VirginPreview.supports(chunked.config):
			return {"virgin": VirginPreview.new(chunked.config, chunked.plan), "config": chunked.config}
	# 已访回望仍需真实的区域和驻机副本。仅场景双标查询可借静态核。
	var streamed: bool = not globe and not virgin and id >= 4 and id <= 20 \
			and is_same(view_filter.get("render_only"), true) and is_same(view_filter.get("page_terrain"), true)
	var cfg: Dictionary
	if not streamed:
		cfg = ConfigLoader.load_level_config(id - 1, state.world_seed, state.generator_version, state.world_size)
		if cfg.is_empty() or cfg.get("level_id") != id:
			return {}
		if virgin and VirginPreview.supports(cfg):
			return {"virgin": VirginPreview.new(cfg), "config": cfg}
	var copy := Simulation.new()
	copy._preview_level = id
	copy._preview_filter = state.remediation.installed_for(id)
	copy._preview_harvester = state.harvesters.marker(state, id).duplicate()
	copy._preview_refinery = state.refineries.marker(state, id).duplicate(true)
	copy._preview_field_station = state.field_station.marker(state, id).duplicate(true)
	copy._preview_auxiliary = state.auxiliary.marker(state, id).duplicate(true)
	if streamed:
		cfg = RemoteLand.prepare(copy.state, id, state.world_seed, true)
		if cfg.is_empty():
			return {}
	else:
		copy.state.setup(cfg)
	copy.state.tick = state.tick
	copy.state.visited = state.visited.duplicate()
	copy.state.field_taken = state.field_taken.duplicate()
	# 邻区预览只复制等级，不能把玩家的全局工业账交给副本。
	copy.state.industry.bench_level = state.industry.bench_level
	var key := str(id)
	var row: Dictionary = _remote.running[key].region_save() if _remote.running.has(key) else _regions.get(key, {})
	if _regions.has(key) and row.is_empty():
		return {}
	if not row.is_empty() and not SaveCodec.apply_region(copy.state, row, false, false, cfg, _storage_schema):
		return {}
	# 只复制邻区自身的种群及西岸的真实水况，不交出苗库或水站库存。
	var eco := state.ecology.snapshot()
	var preview := {"version": eco.version, "stock": {}, "plots": {}}
	if eco.plots.has(key):
		preview.plots[key] = eco.plots[key]
	copy.state.water.equipment = state.water.equipment
	if copy.state.water.active:
		copy.state.water.taken = state.water.taken.duplicate()
		if eco.plots.has("west_water"):
			preview.plots["west_water"] = eco.plots["west_water"]
	# 即便没有投种，也要按应用区域记录后的真实地表和当前步重新采样。
	if not copy.state.ecology.restore(copy.state, preview, WorldState.SCHEMA_VERSION, {}):
		return {}
	copy._storage_schema = _storage_schema
	copy._remote = RemoteBases.new(get_script(), copy.state.world_seed, copy.state.generator_version,
		copy.state.world_size, _storage_schema)
	copy._activate(copy.state, cfg, true)
	return {"simulation": copy, "config": cfg}


func query(view_filter: Dictionary = {}) -> Dictionary:
	var kind := StringName(view_filter.get("kind", &"collection"))
	if _outside_unvisited_center() and kind in [&"zone", &"relocation", &"placement", &"route",
			&"skimmer_quote", &"field_station_quote", &"auxiliary_quote", &"sorting_quote",
			&"refinery_move_quote", &"refinery_build_quote", &"refinery_route", &"remediation_quote",
			&"solar_site_quote", &"workbench_quote"]:
		return {}
	if kind == &"arrival_prepare":
		return _prepare_arrival(view_filter)
	if kind == &"arrival_cancel":
		_arrivals.cancel()
		return {}
	if kind == &"arrival_metrics":
		return _arrival_metrics(view_filter)
	if kind == &"return_status":
		if _preview_level or state.robot.is_empty():
			return {}
		return {"rows": ReturnStatus.collect(state, _remote.running, _freight.view(state, _remote.running).lines)}
	if kind == &"visited":
		return {} if _preview_level else state.visited.duplicate()
	if kind == &"waypoints":
		return {} if _preview_level else _waypoints.duplicate()
	if kind == &"depot_line_quote":
		var index = view_filter.get("index")
		var action = view_filter.get("action")
		return _local_depot_line_quote(index, action) if index is int and action is String else {}
	if kind == &"freight_quote":
		if not ConfigLoader.is_global(state.generator_version) or not _manual_world():
			return {}
		return _freight.quote_world(state, _remote.running, _regions, state.visited, view_filter)
	if kind == &"atlas":
		return _atlas_data()
	if kind == &"field_items":
		var bounds = view_filter.get("region")
		if _preview_level or not bounds is Rect2 or not ConfigLoader.is_global(state.generator_version):
			return {}
		var landmarks := []
		var geo := state.water.geo
		if geo != null and bounds.is_finite() and bounds.has_area():
			# 地标锚点是左上格；仅把视觉查询向左上扩展，不能放大吸附半径。
			var visual: Rect2 = bounds.grow_individual(3.0, 2.0, 0.0, 0.0)
			if visual.size.x > state.world_size.x or visual.size.y > state.world_size.y:
				visual = bounds
			landmarks = geo.field_landmarks(state.level_id, visual)
		return {"items": state.visible_field(bounds), "landmarks": landmarks}
	if kind == &"water_route":
		if state.robot.is_empty():
			return {}
		return _directions(1, true)
	if kind == &"directions":
		var goal = view_filter.get("id")
		return _directions(goal) if goal is int and not state.facilities.is_empty() else {}
	if kind == &"sweeper_transit_view":
		return {} if _preview_level else {"sweeper_transit": _sweeper_transit.markers(state.world_size)}
	if kind == &"neighbor_fleet":
		var key := str(view_filter.get("id", 0))
		if _preview_level or key == str(state.level_id):
			return {"devices": []}
		# 热驻地即使机队为空也优先于旧存档。按设备号而非位置去重，允许多机同时卸货。
		var live: WorldState = _remote.running.get(key)
		var residents: Array = live.devices.values() if live != null else _regions.get(key, {}).get("residents", [])
		var rows := []
		var seen := {}
		for device: Dictionary in residents:
			var id: String = device.id
			if not device.stationed or seen.has(id) or state.devices.has(id) or _sweeper_transit.contains(id):
				continue
			seen[id] = true
			var pos: Vector2 = device.pos if live != null else Vector2(device.x, device.y)
			rows.append({"id": id, "position": pos, "capacity": device.capacity, "cargo_used": device.cargo_used})
		var fleet := {"devices": rows}
		# 西岸离开后仍由活动世界唯一的艇推进，邻视只拿当前帧标记与去重名单。
		if ConfigLoader.is_global(state.generator_version) and not _preview_level \
				and state.level_id != 1 and is_same(view_filter.get("id"), 1):
			fleet["skimmer"] = state.skimmer.marker(state).duplicate(true)
			fleet["taken"] = state.water.taken.duplicate()
		return fleet
	if kind == &"neighbor":
		var id = view_filter.get("id")
		return _neighbor_preview(id, view_filter) if id is int else {}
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
			return {} if _freight_holds_facility() else Construction.quote(state, map, point)
		if target == "depot":
			return {} if _freight_holds_depot(index) else state.logistics.relocation(state, map, index, point)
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
		return {} if not _auxiliary_manual() or not request is Dictionary else state.auxiliary.quote(state, map, request)
	if kind == &"sorting":
		return {} if _preview_level else state.ports.view(state, _remote.running)
	if kind == &"sorting_quote":
		if has_meta(&"pending_continue") or has_meta(&"resume_lock"):
			return {}
		var request = view_filter.get("request")
		return {} if _preview_level or not request is Dictionary else state.ports.quote(state, map, request)
	if kind == &"refinery":
		return {} if _preview_level else state.refineries.view(state, map, self)
	if kind == &"refinery_move_quote":
		return {} if _preview_level else state.refineries.move_quote(state, map, view_filter.get("position"))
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
	if kind == &"solar_site_quote":
		return state.power.solar_quote(state, view_filter.get("position"))
	if kind == &"power":
		return state.power.view(state)
	if kind == &"mall_blueprint_offer":
		return state.industry.mall_blueprint_offer(state)
	if kind == &"merchants":
		return state.merchants.view(state, is_same(view_filter.get("trade_quotes"), true), _manual_production())
	if kind == &"kit_reclaim_quote":
		return {} if view_filter.size() != 2 else state.industry.kit_reclaim_quote(state, view_filter.get("id"))
	if kind == &"rotor_salvage_quote":
		if not _bench_manual() or view_filter.size() != 2:
			return {}
		return state.industry.salvage_quote(state, view_filter.get("id"))
	if kind == &"workbench_quote":
		return state.industry.workbench_quote(state, {"kit": view_filter.get("kit")}) if _bench_manual() else {}
	if kind == &"merchant_quote":
		return state.merchants.quote(state, view_filter)
	if kind == &"merchant_buy_quote":
		if _preview_level or (view_filter.get("id") == MerchantRules.UNION_BEARING.id and not _manual_production()):
			return {}
		return state.merchants.buy_quote(state, view_filter)
	if kind == &"merchant_order_quote":
		return state.merchants.order_quote(state, view_filter)
	if kind == &"industry":
		var data := state.industry.view(state, view_filter)
		var manual := _bench_manual()
		var local_bench := manual and not _outside_unvisited_center()
		if view_filter.get("depot_line_index") is int:
			var quotes := {}
			for action: String in ["start", "cancel", "disconnect"]:
				var order := _local_depot_line_quote(view_filter.depot_line_index, action)
				if not order.is_empty():
					quotes[action] = order
			data["depot_line_quotes"] = quotes
			data["depot_line_cross_region"] = _freight.blocks_local_drain(state.level_id, view_filter.depot_line_index)
		data.bench_retire_quote = state.industry.bench_retire_quote(state) if local_bench else {}
		if not local_bench:
			data.bench_quotes = {}
		if manual and is_same(view_filter.get("rotor_salvage"), true):
			var offers := {}
			for sku in data.products:
				if sku.begins_with("precision_rotor/"):
					offers[sku] = state.industry.salvage_quote(state, sku)
			data["rotor_offers"] = offers
		if is_same(view_filter.get("kit_reclaim"), true):
			var reclaim := {}
			if _mall_manual():
				for sku in data.products:
					if sku.begins_with("factory_kit/"):
						var quote := state.industry.kit_reclaim_quote(state, sku)
						if not quote.is_empty():
							reclaim[sku] = quote
			data["kit_reclaim_offers"] = reclaim
		data.power = state.power.view(state)
		data.ecology = _ecology_view()
		if not _preview_level and is_same(view_filter.get("sorting"), true):
			data["sorting"] = state.ports.view(state, _remote.running)
		data["field_station_bound"] = not _preview_level and state.field_station.bound(state.level_id)
		data["auxiliary_bound"] = not _preview_level and state.auxiliary.bound(state.level_id)
		if not _preview_level and is_same(view_filter.get("field_station"), true):
			data["field_station"] = state.field_station.view(state)
		if not _preview_level and is_same(view_filter.get("auxiliary"), true):
			data["auxiliary"] = state.auxiliary.view(state)
		if not _preview_level and is_same(view_filter.get("skimmer"), true):
			data["skimmer"] = state.skimmer.view(state)
		data["refinery_index"] = -1 if _preview_level else state.refineries.bound_depot(state.level_id)
		if not _preview_level and is_same(view_filter.get("refinery"), true):
			data["refinery"] = state.refineries.view(state, map, self)
			data["refinery_quote"] = state.refineries.build_quote(state, map, view_filter.get("position"), view_filter.get("kit"))
			data["refinery_route"] = state.refineries.route_quote(state, map, view_filter.get("index"))
		if not _preview_level and is_same(view_filter.get("harvester"), true):
			data["harvester_offer"] = state.merchants.harvester_offer(state)
		# 只在确实打开生态园时核对全图、库存和可步行调查点。
		if not _preview_level and is_same(view_filter.get("recovery_order"), true):
			data["recovery_order"] = state.recovery.view(state, _regions, _remote.running, map, _freight.snapshot())
		if view_filter.get("merchant") is Dictionary:
			data.market = state.merchants.view(state, is_same(view_filter.get("trade_quotes"), true), _manual_production())
			data.merchant_quote = state.merchants.quote(state, view_filter.merchant)
		data.water = state.water.view(state, _pickup_radius())
		data.remote = _remote.order.duplicate()
		data.current_region = state.level_id
		data["center_visited"] = state.visited.has(state.level_id)
		data["freight_holds_facility"] = _freight_holds_facility()
		data.outposts = _remote.outposts(state, _regions, state.visited)
		if not _preview_level and is_same(view_filter.get("station_network"), true):
			data["station_network"] = state.field_station.network(state, _remote.running, data.outposts)
		data.freight = _freight.view(state, _remote.running)
		data["field_assignment_here"] = _field_assignment_here()
		data["sweeper_area_cleared"] = _sweeper_area_cleared() and not data.field_assignment_here
		data["field_sweep_available"] = _field_query_allowed()
		data["field_sweeps"] = []
		data["field_assignments"] = _field_sweeper.assignment_status() if _field_sweeper != null else []
		data["field_area_cleared"] = data.field_assignments.any(func(row):
			return row.home == state.level_id and row.status == &"complete")
		for row: Dictionary in field_sweeper_markers():
			data.field_sweeps.append({"id": row.id, "region": row.region, "status": row.phase})
		data.fleet = []
		for device: Dictionary in state.devices.values():
			var to_field: bool = device.mode == "return" and device.path_target == "@field" and not device.path.is_empty()
			var phase := _sweeper_workshop_phase(device, to_field)
			data.fleet.append({"id": device.id, "grade": device.grade, "zone": device.zones.get(str(state.level_id), {}).duplicate(),
				"to_field": to_field, "phase": phase, "phase_label": "等处理场腾位" if phase == &"blocked" else "",
				"stationed": device.stationed, "paused": device.paused, "mode": device.mode, "used": device.cargo_used, "capacity": device.capacity})
		data["sweeper_transit"] = []
		if not _preview_level:
			for row: Dictionary in _sweeper_transit.markers(state.world_size):
				# 暂停的是到达后的本地作业，不是假装它当前不在行驶。
				data.sweeper_transit.append({"id": row.id, "region": row.target,
					"status": &"blocked" if row.blocked else &"moving",
					"label": "到达后待命" if row.paused and not row.blocked else ""})
		return data
	if kind == &"status":
		return {
			"ready": not state.robot.is_empty(), "tick": state.tick,
			"world_seed": state.world_seed, "generator_version": state.generator_version,
			"world_size": state.world_size, "center_visited": state.visited.has(state.level_id),
			"level_id": state.level_id, "position": state.robot.get("pos", Vector2.ZERO),
			"used": state.used_capacity(), "capacity": state.capacity_effective(),
			"waste_remaining": state.wastes.size(), "device_count": state.devices.size(),
			"sweeper_area_cleared": _sweeper_area_cleared() and not _field_assignment_here(),
			"field_assignment_here": _field_assignment_here(), "field_sweeps_active": _field_busy(),
			"field_area_cleared": _field_area_cleared(),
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
	view["center_visited"] = not _preview_level and state.visited.has(state.level_id)
	view["visited"] = {} if _preview_level else state.visited.duplicate()
	view["waypoints"] = {} if _preview_level else _waypoints.duplicate()
	view["water"] = state.water.view(state, _pickup_radius())
	if not _preview_level:
		view["sorting"] = state.ports.marker(state, state.level_id)
		view["skimmer"] = state.skimmer.marker(state) if state.water.active else {}
	view["depots"] = state.logistics.depots.duplicate(true)
	view["can_afford_device"] = not _outside_unvisited_center() and state.can_afford(current_craft_cost(RECIPE_SWEEPER))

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
			row["within_unload_range"] = not _outside_unvisited_center() \
				and state.robot["pos"].distance_to(facility["pos"]) <= UNLOAD_RANGE
	return view


# ================================================================ 入口 4/5：snapshot / restore

func snapshot() -> Dictionary:
	var started := _started()
	var data := state.to_save()
	if _storage_schema != WorldState.SCHEMA_VERSION:
		data["schema_version"] = _storage_schema
	# 原生快照也要用 String 键，不能靠 JSON 读写把 StringName 转为 String。
	data["regions"] = _remote.snapshot(_regions)
	if _storage_schema >= SweeperTransit.SCHEMA and _sweeper_transit.count() > 0:
		data["sweeper_transit"] = _sweeper_transit.snapshot()
	if _storage_schema == FIELD_SCHEMA:
		data["field_sweeps"] = {"version": _field_protocol,
			"jobs": _field_sweeper.snapshot_rows() if _field_sweeper != null else [],
			"assignments": _field_sweeper.snapshot_assignments() if _field_sweeper != null else []}
	data.freight = _freight.snapshot()
	# 历史路网上限冻结，仅供旧车次校验。按整型升序写出，JSON 不会混淆字符串与整数键。
	data.unlocked_level = _legacy_unlocked
	data.visited = state.visited.keys()
	data.visited.sort()
	data.waypoints = _waypoints.keys()
	data.waypoints.sort()
	data.gate_inside = _gate_inside
	data.buff_timer = _buff_timer
	_elapsed("snapshot", started)
	return data


## 供渲染层读取污染场的副本，画面不直接引用权威数据
func copied_pollution() -> PackedFloat32Array:
	return state.pollution.copy_values()


func copied_pollution_baseline() -> PackedFloat32Array:
	return state.pollution.copy_baseline()


## 只读技术页。游标由每个视图保管，场身份只在本进程有效，绝不进入存档。
func pollution_updates(source: int, since: int) -> Dictionary:
	return state.pollution.page_updates(source, since)


func pollution_page(key: Vector2i) -> Dictionary:
	return state.pollution.copy_page(key)


func restore(save_state: Dictionary) -> Dictionary:
	return _restore(save_state, false)


func _restore_session(save_state: Dictionary) -> Dictionary:
	return _restore(save_state, true)


func _restore(save_state: Dictionary, session: bool) -> Dictionary:
	if SaveCodec.unknown_version(save_state):
		return _fail(ERR_UNSUPPORTED_SAVE_VERSION)
	var decoded := SaveCodec.decode_session(save_state) if session else SaveCodec.decode(save_state)
	if decoded.is_empty():
		return _fail(ERR_INVALID_SAVE)
	var candidate: WorldState = decoded.world
	if not decoded.get("visited") is Dictionary or not decoded.get("waypoints") is Dictionary:
		return _fail(ERR_INVALID_SAVE)
	var storage_schema: int = decoded.storage_schema
	var remote := RemoteBases.new(get_script(), candidate.world_seed, candidate.generator_version, candidate.world_size,
		storage_schema)
	var endpoints := _endpoints_for(candidate, candidate.level_id, decoded.freight)
	var transit = decoded.get("sweeper_transit")
	if transit == null:
		transit = SweeperTransit.new()
	transit.bind_tick(candidate.tick)
	var keep := _sweeper_keep(endpoints, transit).duplicate()
	for job: Dictionary in decoded.get("field_sweeps", []) + decoded.get("field_assignments", []):
		if str(job.home) not in keep:
			keep.append(str(job.home))
	for key in decoded.regions:
		if not remote.stage_departure(decoded.regions[key], key in keep):
			return _fail(ERR_INVALID_SAVE)
	for key in keep:
		if key != str(candidate.level_id) and not remote.running.has(key):
			return _fail(ERR_INVALID_SAVE)

	# 所有跨区引用、线路和驻留机的装配都必须先在候选内通过。
	_reset_arrivals(candidate)
	_preview_level = 0
	_regions = decoded.regions
	_remote = remote
	_freight = decoded.freight
	_sweeper_transit = transit
	_endpoints = endpoints
	_legacy_unlocked = decoded.unlocked
	# 只在候选完整解码、唤醒成功后更换会话格式，失败仍留在原档。
	_storage_schema = storage_schema
	candidate.visited = decoded.visited
	_waypoints = decoded.waypoints
	_activate(candidate, decoded.config, true)
	_field_protocol = int(decoded.get("field_envelope_version", 2)) if _storage_schema == FIELD_SCHEMA else 0
	if _storage_schema == FIELD_SCHEMA and not decoded.get("field_assignments", []).is_empty():
		if _field_controller() == null or not _field_sweeper.restore_rows(decoded.field_sweeps) \
				or not _field_sweeper.restore_assignments(decoded.field_assignments):
			return _fail(ERR_INVALID_SAVE)
	state.industry.bind_mall(state, self)
	if session and state.water._remote_key.z >= 0:
		_session_land = decoded.config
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
