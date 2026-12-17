extends RefCounted

## 会话私有的单次地表准备。只缓存原生布局、零步空世界和空导航底图。
## 预约、污染差异、已拿物、驻机、货包、移站等只在 _change_level 从当步读取。
const Land := preload("res://systems/world/remote_land.gd")
const LIMIT := 4  # 当前站的离场底图，前方和两个最近的旁向/折返目标
const SLICE_USEC := 2000
const LEAD := 12.0
const PAD := 9.0  # 斜向与静止也覆盖一页及外沿邻格；不改变实际视口或吸附范围。


## 每个会话最多一个纯数据计算。只传独立的数组、标量与字典，不传地图、
## 缓存、WorldState 或节点。在工作线程只计算，主线程只取已完成结果。
class Calculation extends RefCounted:
	var token: int
	var target: int
	var survey: bool
	var task := -1
	var done := false
	var value := {}

	func begin(serial: int, id: int, habitat: bool, request: Dictionary) -> void:
		token = serial
		target = id
		survey = habitat
		# 无帧时钟时走同步兜底，不提交无法异步回收的工作。
		if not Engine.get_main_loop() is SceneTree:
			done = true
			return
		# 引用从排队时就保持到主线程回收；会话先被释放也不会丢掉未启动的任务。
		task = WorkerThreadPool.add_task(_build.bind(habitat, request, self), false, "Native land")
		if task < 0:
			done = true

	func _build(habitat: bool, request: Dictionary, _keep_alive: RefCounted) -> void:
		var output: Dictionary
		if habitat:
			output = Land.Habitat._profile_for_entry(request.config, request.entry)
		else:
			output = ConfigLoader._arrival_layout(request)
		# 参数中的强引用让已经切走的会话也能回收任务；没有回指模拟或场景。
		call_deferred(&"_finish", output, self)

	func _finish(output: Dictionary, _keep_alive: RefCounted) -> void:
		# 结果可见不等于线程池已登记结束；不在同一次 deferred 刷新里轮询。
		# 单次帧回调只留结果和计算凭证，换档后也能回收，不持有场景或模拟。
		if not WorkerThreadPool.is_task_completed(task):
			var tree := Engine.get_main_loop() as SceneTree
			if tree != null:
				tree.process_frame.connect(_finish.bind(output, self), CONNECT_ONE_SHOT)
			return
		if WorkerThreadPool.wait_for_task_completion(task) == OK:
			value = output
		done = true


var _session := -1
var _identity := Vector4i.ZERO
var _geo_id := 0
var _serial := 0
var _slots := {}
var _wanted: Array[int] = []
var _job: Calculation
var _inputs := {}


func prime(world: WorldState) -> void:
	cancel()
	_inputs = ConfigLoader._arrival_inputs() if ConfigLoader.is_global(world.generator_version) else {}


func cancel() -> void:
	_slots.clear()
	_wanted.clear()
	_session = -1
	_geo_id = 0
	_identity = Vector4i.ZERO
	# 不等待、不复用旧请求，也不在反复取消时堆积新任务。
	if _job != null and _job.done:
		_job = null


func bind_world(world: WorldState, generation: int) -> bool:
	var geo := world.water.geo
	if geo == null or not ConfigLoader.is_global(world.generator_version) \
			or geo.version != world.generator_version or geo.world_seed != world.world_seed \
			or geo.world_size != world.world_size:
		cancel()
		return false
	var identity := Vector4i(world.world_seed, world.generator_version, world.world_size.x, world.world_size.y)
	if _session != generation or _identity != identity or _geo_id != geo.get_instance_id():
		cancel()
		_session = generation
		_identity = identity
		_geo_id = geo.get_instance_id()
	return true


## 以当前格为原点，看速度投影、下一屏四边和四角。地名归属边不一定在中心
## 旁边，故不能只检查 visible_centers。转身直接重排；超额先淘汰旧方向。
func _targets(world: WorldState, region: Rect2, motion: Vector2) -> Array[int]:
	var result: Array[int] = []
	var geo := world.water.geo
	var pos: Vector2 = world.robot.pos
	var half := region.size * 0.5
	var aim := motion.limit_length(1.0)
	var lead := pos + aim * (half + Vector2.ONE * LEAD)
	var expanded := region.expand(lead).grow(PAD)
	var lo := expanded.position
	var hi := expanded.end - Vector2.ONE * 0.001
	var candidates := [lead, Vector2(hi.x, pos.y), Vector2(lo.x, pos.y), Vector2(pos.x, lo.y),
		Vector2(pos.x, hi.y), lo, hi, Vector2(lo.x, hi.y), Vector2(hi.x, lo.y)]
	for point: Vector2 in candidates:
		var owner := geo.owner(geo.absolute(world.level_id, Vector2i(point.floor())))
		if owner != 0 and owner != world.level_id and not result.has(owner):
			result.append(owner)
			if result.size() == LIMIT - 1:
				break
	if not result.is_empty():
		result.append(world.level_id)
	return result


func _select(ids: Array[int]) -> void:
	_wanted = ids
	for id in ids:
		if _slots.has(id):
			continue
		if _slots.size() >= LIMIT:
			for old in _slots.keys():
				if not ids.has(old):
					_slots.erase(old)
					break
		_serial += 1
		_slots[id] = {"token": _serial}


## 过时、已消费、跨会话或已转向的任务不再发布。只在主线程装配权威地表；
## 按生成身份校验，不把普通预览的可变字典当原生来源。
func _accept(geo: ConfigLoader.Geography) -> void:
	if _job == null or not _job.done:
		return
	var job := _job
	_job = null
	var id := job.target
	var slot: Dictionary = _slots.get(id, {})
	if slot.get("token") != job.token or not _wanted.has(id):
		return
	if job.value.is_empty():
		slot.failed = true
		return
	if job.survey:
		Land._remember_profile(slot.config, job.value)
	elif not geo._prepare_center(id, job.value):
		slot.failed = true


## 每一步只处理一份原生配置、网格或未发布的零步世界。原生生成、分位点、
## 64 个 8×8 页面、装饰与栖地洪泛走纯数据任务，不能挤入场景绘制回调。
func _next(geo: ConfigLoader.Geography, id: int) -> bool:
	var slot: Dictionary = _slots[id]
	if slot.get("failed", false):
		return false
	if not slot.has("config"):
		if not geo._has_center_config(id):
			if _job != null:
				return false
			var request := ConfigLoader._arrival_request(id, geo.world_seed, _inputs)
			if request.is_empty():
				slot.failed = true
				return true
			_job = Calculation.new()
			_job.begin(slot.token, id, false, request)
			return true
		var cfg := geo.center_config(id)
		if cfg.get("world_seed") != geo.world_seed or cfg.get("generator_version") != geo.version \
				or cfg.get("world_size") != geo.world_size or cfg.get("level_id") != id \
				or cfg.get("world_origin") != geo.anchor(id):
			slot.failed = true
		else:
			slot.config = cfg
		return true

	var config: Dictionary = slot.config
	if not Land._has_profile(config) and _job == null:
		var list: Array = _inputs.get("levels", [])
		if id > list.size() or list[id - 1].id != id:
			slot.failed = true
			return true
		_job = Calculation.new()
		_job.begin(slot.token, id, true, {"config": config.duplicate(true), "entry": list[id - 1].duplicate(true)})
		return true
	if not slot.has("terrain"):
		var terrain := TestMap.new()
		terrain.setup(config.map_width, config.map_height, config.blocked_cells)
		slot.terrain = terrain
		return true
	if not slot.has("world"):
		var fresh := WorldState.new()
		fresh.setup(config)
		slot.world = fresh
		return true
	return false


func pending() -> int:
	var count := 0
	for id in _wanted:
		var slot: Dictionary = _slots[id]
		if not slot.get("failed", false) and (not slot.has("world") or not Land._has_profile(slot.config)):
			count += 1
	return count


func prepare(world: WorldState, region: Rect2, motion: Vector2, budget: int) -> Dictionary:
	var started := Time.get_ticks_usec()
	var until := started + clampi(budget, 0, SLICE_USEC)
	if not region.has_area() or not region.is_finite() or region.size.x > 256 or region.size.y > 256 \
			or absf(region.position.x) > world.world_size.x * 2 or absf(region.position.y) > world.world_size.y * 2 \
			or not motion.is_finite() or budget <= 0:
		return {}
	var geo := world.water.geo
	var ids := _targets(world, region, motion)
	var hits := 0
	for id in ids:
		if _slots.has(id) and _slots[id].has("world"):
			hits += 1
	_select(ids)
	if Time.get_ticks_usec() < until:
		_accept(geo)
	for id in ids:
		if Time.get_ticks_usec() >= until:
			break
		_next(geo, id)
	var ready := 0
	for id in ids:
		if _slots[id].has("world") and Land._has_profile(_slots[id].config):
			ready += 1
	return {"ready": ready, "pending": pending(), "hits": hits}


## 在 apply_region 或其他可失败的写入前移交所有权；即使后续拒绝，也不能
## 重新命中已被改变的候选。未完成的请求永不阻塞驾驶，改走原同步装配。
func take(id: int, world_seed: int, version: int, size: Vector2i) -> Dictionary:
	if _identity != Vector4i(world_seed, version, size.x, size.y) or not _slots.has(id):
		return {}
	var slot: Dictionary = _slots[id]
	_slots.erase(id)
	_wanted.erase(id)
	if not slot.has("world") or slot.get("failed", false):
		return {}
	var fresh: WorldState = slot.world
	if fresh.tick != 0 or fresh.level_id != id or fresh.world_seed != world_seed \
			or fresh.generator_version != version or fresh.world_size != size \
			or fresh.water.geo == null or fresh.water.geo.get_instance_id() != _geo_id:
		return {}
	return slot
