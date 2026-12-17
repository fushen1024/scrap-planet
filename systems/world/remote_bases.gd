extends RefCounted

## 远区只运行驻留机队、回收和运输。不推进玩家、增益、解锁或共享制造。
const RemoteLand := preload("res://systems/world/remote_land.gd")
const ArrivalCache := preload("res://systems/world/arrival_cache.gd")
const Codec := preload("res://systems/progress/save_codec.gd")
const Recycling := preload("res://core/recycling.gd")
const Work := preload("res://core/powered_work.gd")
var running := {}
var order := []
var _workers := {}
var _levels := []
var _stalled := {}
var _simulation: GDScript
var _world_seed: int
var _generator_version: int
var _world_size: Vector2i
var _storage_schema: int


func _init(simulation: GDScript = null, world_seed := ConfigLoader.DEFAULT_WORLD_SEED,
		version := 0, world_size := Vector2i.ZERO, storage_schema := WorldState.SCHEMA_VERSION) -> void:
	_simulation = simulation
	_world_seed = world_seed
	_generator_version = ConfigLoader.generator_version(world_seed) if version == 0 else version
	_world_size = world_size
	_storage_schema = storage_schema


func set_storage_schema(storage_schema: int) -> void:
	_storage_schema = storage_schema


## 离线快进的只读前置检查。只接受已校验并由 region_save 规范化的冻结快照。
## _busy 仅用于按需唤醒：断线、满仓、待收和暂停机队也不能据此认定为安全空档。
func can_idle_skip(regions: Dictionary) -> bool:
	if not running.is_empty() or not order.is_empty() or not _workers.is_empty() or not _stalled.is_empty():
		return false
	for key in regions:
		var region = regions[key]
		if not region is Dictionary or not region.get("level_id") is int or str(region.level_id) != key \
				or region.get("world_seed") != _world_seed or region.get("generator_version") != _generator_version \
				or not region.get("depots") is Array \
				or not region.depots.is_empty() or not region.get("facilities") is Array or region.facilities.is_empty():
			return false
		if region.has("residents") and (not region.residents is Array or not region.residents.is_empty()):
			return false
		for f in region.facilities:
			if not f is Dictionary or not f.get("stacks") is Array or not f.stacks.is_empty() \
					or not f.get("output") is Dictionary or not f.output.is_empty() \
					or not f.get("job") is Dictionary or not f.job.is_empty() or not is_same(f.get("waiting_space"), false):
				return false
	return true


func _busy(region: Dictionary) -> bool:
	if not region.get("residents", []).is_empty():
		return true
	var connected := false
	for d in region.depots:
		if not d.packet.is_empty():
			return true
		connected = connected or d.connected
	if connected:
		for f in region.facilities:
			if not f.stacks.is_empty() or not f.output.is_empty():
				return true
	return false


## 先核对类型与范围，防止缺值、非整数或溢出值在 int 转换时变成其他地点。
func _region_key(region: Dictionary) -> String:
	var id = region.get("level_id")
	if not (id is int or id is float) or not (id >= 1 and id <= ConfigLoader.load_level_list().size()) or int(id) != id:
		return ""
	return str(int(id))


## 仅接受本次 region_save 或已完整解码的远区。切区前调用方先完成其余校验，
## 成功之后才可发布新活动区。旧区与远区同时持有同一份设备时拒绝覆盖。
func stage_departure(region: Dictionary, force_open: bool) -> bool:
	return _stage_prepared(region, force_open, null)


func _stage_prepared(region: Dictionary, force_open: bool, arrivals: ArrivalCache) -> bool:
	var key := _region_key(region)
	if key.is_empty() or region.get("world_seed") != _world_seed or running.has(key) \
			or region.get("generator_version") != _generator_version:
		return false
	if not force_open and not _busy(region):
		return true
	return _open(key, region, arrivals)


func track(region: Dictionary) -> void:
	# 兼容旧调用：已运行的地点重复跟踪不重建、不重置进度。
	var key := _region_key(region)
	if key.is_empty() or (not running.has(key) and _busy(region) and not _open(key, region)):
		push_error("远区产线配置与区域快照不一致")


## 供运输调度唤醒没有驻留机队的已访问基地，拒绝未访问和当前区域。
func ensure(key: String, regions: Dictionary) -> bool:
	return running.has(key) or (regions.get(key) is Dictionary and _open(key, regions[key]))


func _open(key: String, region: Dictionary, arrivals: ArrivalCache = null) -> bool:
	if running.has(key):
		return true
	if key.is_empty() or _region_key(region) != key:
		return false
	# 只借地图和零进度的底图，设备、库存与在途每次以本步 region 为准。
	var prepared := arrivals.take(int(region.level_id), _world_seed, _generator_version, _world_size) \
			if arrivals != null else {}
	var base: WorldState
	var cfg: Dictionary
	var terrain: TestMap
	if prepared.is_empty():
		base = WorldState.new()
		cfg = RemoteLand.prepare(base, int(region.level_id), _world_seed, false, _generator_version, _world_size)
	else:
		base = prepared.world
		cfg = prepared.config
		terrain = prepared.terrain
	if cfg.is_empty() or not Codec.apply_region(base, region, false, false, cfg, _storage_schema):
		return false
	if not base.devices.is_empty():
		if _simulation == null:
			return false
		# 独立的寻路图、预约和事件队列。仅调用机队步骤，避免递归推进世界。
		var worker = _simulation.new()
		worker._activate(base, cfg, false, terrain, false)
		_workers[key] = worker
	running[key] = base
	order = running.keys()
	order.sort_custom(func(a, b): return int(a) < int(b))
	return true


## 已打开的无设备远端没有 _workers 条目；接收真实驻机时补开并解除旧满仓休眠。
func adopt_sweeper(active: WorldState, row: Dictionary) -> bool:
	var key := str(row.target)
	var owner: WorldState = running.get(key)
	if owner == null or owner.world_seed != active.world_seed or _simulation == null \
			or owner.generator_version != active.generator_version or owner.world_size != active.world_size:
		return false
	var worker = _workers.get(key)
	var terrain: TestMap
	var cfg := {}
	if worker == null:
		cfg = active.water.geo.center_config(owner.level_id, false)
		if cfg.is_empty():
			return false
		terrain = TestMap.new()
		terrain.setup(cfg.map_width, cfg.map_height, cfg.blocked_cells)
	else:
		terrain = worker.map
	if not owner.adopt_sweeper(row, terrain):
		return false
	owner.tick = active.tick
	if worker == null:
		worker = _simulation.new()
		worker._activate(owner, cfg, false, terrain, false)
		_workers[key] = worker
	_stalled.erase(key)
	return true


## 已到站的野外机交还普通机队后，若远端原无设备则补建同一站点工作器。
func ready_field_sweeper_return(active: WorldState, key: String) -> bool:
	var owner: WorldState = running.get(key)
	if owner == null or _simulation == null or owner.world_seed != active.world_seed \
			or owner.generator_version != active.generator_version or owner.world_size != active.world_size:
		return false
	if not _workers.has(key):
		var cfg := active.water.geo.center_config(owner.level_id, false)
		if cfg.is_empty():
			return false
		var terrain := TestMap.new()
		terrain.setup(cfg.map_width, cfg.map_height, cfg.blocked_cells)
		var worker = _simulation.new()
		worker._activate(owner, cfg, false, terrain, false)
		_workers[key] = worker
	_stalled.erase(key)
	return true


func release(key: String) -> void:
	running.erase(key)
	_workers.erase(key)
	_stalled.erase(key)
	order.erase(key)


func step_devices(active: WorldState, events: Array, held_dock: Dictionary = {}) -> void:
	if _workers.is_empty():
		return
	for key in order:
		if not _workers.has(key):
			continue
		var worker = _workers[key]
		var world: WorldState = worker.state
		var base: Dictionary = world.facilities.values()[0]
		world.tick = active.tick
		if _stalled.has(key):
			if world.facility_input_used(base) >= _stalled[key]:
				continue
			_stalled.erase(key)
		worker._step_devices(active, held_dock)
		if not worker._pending_events.is_empty():
			# 交料完成的当步设备也会短暂切到 idle，需要下一步重新派工。
			events.append_array(worker._pending_events)
			worker._pending_events.clear()
			continue
		var idle := true
		var waiting := false
		for device in world.devices.values():
			if device.mode == "idle" and not device.cargo_used and (device.paused or device.get("avoid", {}).is_empty()):
				continue
			if device.mode == "return" and device.cargo_used > 0:
				if device.pos.distance_to(base.pos) <= worker.Rules.DEVICE_DEPOSIT_RANGE and worker.map.clear_segment(device.pos, base.pos):
					var free: int = base.input_limit - world.facility_input_used(base)
					if device.cargo.keys().all(func(id): return world.unit_of(id) > free):
						waiting = true
						continue
			idle = false
			break
		if idle and waiting:
			# 只有等待交货的设备。处理场或运输车腾出空间后再试，避免每帧整队重交。
			_stalled[key] = world.facility_input_used(base)
		elif idle:
			_workers.erase(key)


func _has_work(remote: WorldState) -> bool:
	var connected := false
	for depot in remote.logistics.depots:
		if not depot.packet.is_empty():
			return true
		connected = connected or depot.connected
	for f in remote.facilities.values():
		if not f.input.is_empty() and not f.blocked:
			return true
		if connected and not f.output.is_empty():
			return true
	return false


func _freeze(key: String, world: WorldState, regions: Dictionary) -> void:
	regions[key] = world.region_save()
	release(key)


## 货车先更新在途端点；结算前只预留真正参与本轮的普通处理场。水站由主世界统一调度。
func prepare(active: WorldState, regions: Dictionary, keep: Array = []) -> int:
	if order.is_empty():
		return 0
	var demand := 0
	for key in order.duplicate():
		var remote: WorldState = running[key]
		if key not in keep and remote.devices.is_empty() and not remote.logistics.depots.any(func(d): return d.connected):
			# 末车驶离后无接线、无驻留的收货区回到普通冻结状态，读档后同样如此。
			_freeze(key, remote, regions)
			continue
		remote.materials = active.materials
		remote.tick = active.tick
		for f in remote.facilities.values():
			if Recycling.prepare(remote, f):
				demand += 1
	return demand


func consume(active: WorldState, regions: Dictionary, events: Array, work_units: int, keep: Array = []) -> void:
	if order.is_empty():
		return
	# 无任务或断电也必须推进物流。保持区域数字顺序及每区先出料、后运输的事件顺序。
	for key in order.duplicate():
		var remote: WorldState = running[key]
		var first := events.size()
		for f in remote.facilities.values():
			var output := Recycling.consume(remote, f, work_units)
			if not output.is_empty():
				events.append({"type": &"batch_completed", "tick": active.tick,
					"payload": {"facility_id": f.id, "materials": output}})
		remote.logistics.step(remote, events, active.ports.managed(remote.level_id))
		for i in range(first, events.size()):
			events[i].payload.level_id = remote.level_id
		if key not in keep and (not _workers.has(key) or _stalled.has(key)) and not _has_work(remote):
			_freeze(key, remote, regions)


func step(active: WorldState, regions: Dictionary, events: Array, keep: Array = []) -> void:
	prepare(active, regions, keep)
	consume(active, regions, events, Work.SCALE, keep)


## 工坊只取摘要。直接读取运行中区域，避免每帧重建所有地图的完整快照。
func outposts(active: WorldState, regions: Dictionary, visited: Dictionary = {}) -> Array:
	var rows := []
	if _levels.is_empty():
		_levels = ConfigLoader.load_level_list()
	for entry in _levels:
		# 屏幕预览或仅经过外围不提供货运资格。
		if ConfigLoader.is_global(active.generator_version) and not is_same(visited.get(entry.id), true):
			continue
		var key := str(entry.id)
		var live: WorldState = active if entry.id == active.level_id else running.get(key)
		var remaining := 0
		var stationed := 0
		var blocked := false
		if live != null:
			remaining = live.wastes.size()
			for device in live.devices.values():
				if device.stationed:
					stationed += 1
			for f in live.facilities.values():
				blocked = blocked or f.blocked or Recycling.total(f.output) >= Recycling.OUTPUT_LIMIT
			for depot in live.logistics.depots:
				blocked = blocked or depot.blocked
		elif regions.has(key):
			var saved: Dictionary = regions[key]
			stationed = saved.get("residents", []).size()
			remaining = saved.waste.size()
			for f in saved.facilities:
				blocked = blocked or f.get("waiting_space", false) or Recycling.total(f.output) >= Recycling.OUTPUT_LIMIT
		else:
			continue
		var row := {"id": entry.id, "name": entry.name, "stationed": stationed,
			"remaining": remaining, "blocked": blocked}
		if ConfigLoader.is_global(active.generator_version):
			var depots: Array = live.logistics.depots if live != null else regions[key].depots
			var linked := []
			for index in depots.size():
				if depots[index].connected and not is_same(depots[index].get("draining"), true):
					linked.append(index)
			row.linked_depots = linked
		rows.append(row)
	return rows


func snapshot(regions: Dictionary) -> Dictionary:
	var result := regions.duplicate(true)
	for key in order:
		result[key] = running[key].region_save()
	return result
