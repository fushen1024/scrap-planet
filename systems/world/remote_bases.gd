extends RefCounted

## 远区只运行驻留机队、回收和运输。不推进玩家、增益、解锁或共享制造。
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


func _init(simulation: GDScript = null, world_seed := ConfigLoader.DEFAULT_WORLD_SEED) -> void:
	_simulation = simulation
	_world_seed = world_seed


## 离线快进的只读前置检查。只接受已校验并由 region_save 规范化的冻结快照。
## _busy 仅用于按需唤醒：断线、满仓、待收和暂停机队也不能据此认定为安全空档。
func can_idle_skip(regions: Dictionary) -> bool:
	if not running.is_empty() or not order.is_empty() or not _workers.is_empty() or not _stalled.is_empty():
		return false
	for key in regions:
		var region = regions[key]
		if not region is Dictionary or not region.get("level_id") is int or str(region.level_id) != key \
				or region.get("world_seed") != _world_seed or not region.get("depots") is Array \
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


func track(region: Dictionary) -> void:
	if _busy(region) and not _open(str(region.level_id), region):
		push_error("远区产线配置与区域快照不一致")


## 供运输调度唤醒没有驻留机队的已访问基地，拒绝未访问和当前区域。
func ensure(key: String, regions: Dictionary) -> bool:
	return running.has(key) or (regions.has(key) and _open(key, regions[key]))


func _open(key: String, region: Dictionary) -> bool:
	if running.has(key):
		return true
	var cfg := ConfigLoader.load_level_config(int(region.level_id) - 1, _world_seed)
	var base := WorldState.new()
	base.setup(cfg)
	if not Codec.apply_region(base, region, false, false, cfg):
		return false
	if not base.devices.is_empty():
		# 独立的寻路图、预约和事件队列。仅调用机队步骤，避免递归推进世界。
		var worker = _simulation.new()
		worker._activate(base, cfg)
		_workers[key] = worker
	running[key] = base
	order = running.keys()
	order.sort_custom(func(a, b): return int(a) < int(b))
	return true


func release(key: String) -> void:
	running.erase(key)
	_workers.erase(key)
	_stalled.erase(key)
	order.erase(key)


func step_devices(active: WorldState, events: Array) -> void:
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
		worker._step_devices()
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
func outposts(active: WorldState, regions: Dictionary) -> Array:
	var rows := []
	if _levels.is_empty():
		_levels = ConfigLoader.load_level_list()
	for entry in _levels:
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
		rows.append({"id": entry.id, "name": entry.name, "stationed": stationed,
			"remaining": remaining, "blocked": blocked})
	return rows


func snapshot(regions: Dictionary) -> Dictionary:
	var result := regions.duplicate(true)
	for key in order:
		result[key] = running[key].region_save()
	return result
