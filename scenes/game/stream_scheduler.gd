extends RefCounted

## 只管理主线程显示副本。缓存命中绝不能成为切换模拟或登记到访的依据。
## 隐藏的回望副本和已解绑的空壳合用两个位置，不计必须显示的视口内节点。
const Geo := preload("res://systems/world/world_geography.gd")
const STANDBY := 2
const OPTIONAL_USEC := 2000
const FRAME_GUARD_USEC := 30000
const REENTRY_USEC := 700000
const WARM_RETRY_USEC := 100000

var _parked: Dictionary[int, Dictionary] = {}
var _idle: Array[WorldView] = []
var reused := 0
var rebound := 0
var created := 0
var pending := 0
var warmed := 0
var missing := 0
var _ahead := Rect2i()
var _ready := false
var _warm_retry_at := 0
var _warm_retry_pending := 0
var _visible := Rect2i()
var _active := 0


func expire(now: int) -> void:
	for id in _parked.keys():
		if now >= _parked[id].until:
			invalidate(id)


func _make_room() -> void:
	if count() < STANDBY:
		return
	if not _idle.is_empty():
		_idle.pop_back().queue_free()
		return
	var id: int = _parked.keys().front()
	var old: WorldView = _parked[id].node
	_parked.erase(id)
	old.release_preview()
	old.queue_free()


func park(id: int, node: WorldView, now: int) -> void:
	# 只应从唯一的可见映射转入。调用者重复提交同一节点不能把它同时放进空壳池。
	if _parked.has(id):
		if _parked[id].node == node:
			return
		invalidate(id)
	_make_room()
	node.hide()
	node.process_mode = Node.PROCESS_MODE_DISABLED
	_parked[id] = {"node": node, "until": now + REENTRY_USEC}


func take(id: int) -> WorldView:
	if not _parked.has(id):
		return null
	var node: WorldView = _parked[id].node
	_parked.erase(id)
	reused += 1
	node.process_mode = Node.PROCESS_MODE_INHERIT
	return node


func acquire(parent: Node) -> WorldView:
	if _idle.is_empty() and not _parked.is_empty():
		invalidate(_parked.keys().front())
	if _idle.is_empty():
		var fresh := WorldView.new()
		fresh.hide()
		fresh.preview_only = true
		fresh.z_index = -1
		parent.add_child(fresh)
		created += 1
		return fresh
	rebound += 1
	var node: WorldView = _idle.pop_back()
	node.process_mode = Node.PROCESS_MODE_INHERIT
	node.set_process(true)
	return node


func recycle(node: WorldView) -> void:
	_make_room()
	node.release_preview()
	node.process_mode = Node.PROCESS_MODE_DISABLED
	_idle.append(node)


func invalidate(id: int) -> void:
	if _parked.has(id):
		var node: WorldView = _parked[id].node
		_parked.erase(id)
		recycle(node)


func count() -> int:
	return _idle.size() + _parked.size()


func clear() -> void:
	for id in _parked.keys():
		invalidate(id)
	for node in _idle:
		node.queue_free()
	_idle.clear()
	drain_counts()


func drain_counts() -> void:
	reused = 0
	rebound = 0
	created = 0
	warmed = 0
	missing = 0


## 可选队列按当前视野覆盖旧意图，最多一项目的地准备、一项前方地表。
## 不保留模拟、触点、预览快照或跨帧回调。真正的当前视口不经过此预算。
func request(active: int, bounds: Rect2, motion: Vector2) -> void:
	var start := Vector2i(bounds.position.floor())
	_visible = Rect2i(start, Vector2i(bounds.end.ceil()) - start)
	var lead := Vector2i((motion * 8.0).round())
	var ahead := _visible.merge(Rect2i(_visible.position + lead, _visible.size))
	if active != _active or ahead != _ahead:
		_ahead = ahead
		_ready = false
		_warm_retry_at = 0
		_active = active


func cancel(sim: Simulation) -> void:
	if _active > 0:
		sim.query({"kind": &"arrival_cancel"})
	_active = 0
	_ready = false
	_warm_retry_at = 0
	pending = 0


func pump(sim: Simulation, view: WorldView, geo: Geo, motion: Vector2, frame_start: int) -> void:
	if _active == 0:
		return
	var now := Time.get_ticks_usec()
	var limit := mini(frame_start + FRAME_GUARD_USEC, now + OPTIONAL_USEC)
	if limit <= now:
		return
	# C 在准备页之间、B 在 8×8 页之间检查剩余时间。单次原子工作可能越界，必须实测。
	var arrival := sim.query({"kind": &"arrival_prepare", "region": _visible,
		"motion": motion, "budget_usec": limit - now})
	pending = int(arrival.get("pending", 0))
	if _ready or motion.is_zero_approx():
		return
	now = Time.get_ticks_usec()
	# 冷中心、到期及暂缺采样不是“前方已暖”。只在 C 有新进展或宽限到期时重试，
	# 不为一个无法预热的同视口逐帧遍历；新视野则立即发出新请求。
	var remaining := limit - now
	if remaining < 250 or (now < _warm_retry_at and pending >= _warm_retry_pending):
		pending += 1
		return
	var pages := view.warm_pages(geo, _active, _ahead, remaining)
	warmed += maxi(0, pages)
	_ready = pages == 0
	_warm_retry_at = Time.get_ticks_usec() + WARM_RETRY_USEC if pages < 0 else 0
	_warm_retry_pending = pending
	if not _ready:
		pending += 1
