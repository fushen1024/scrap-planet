extends RefCounted

## 单请求、只读 g4 干路询价。只在 pump 消耗有界工作；缺冷地不是阻挡。
const Geo := preload("res://systems/world/world_geography.gd")
const Radius := Vector2(0.4, 0.4)
const MAX_ROUTE_CELLS := 2049  # 含起终点；存储与逐步驾驶共享这一上限。
const MAX_SAMPLED_CELLS := 24576
const MAX_PAGES := 384
const MAX_FRONTIER := 32768
const MAX_COLD_CENTERS := 4
const MAX_WALL_USEC := 5000000
const DEFAULT_WORK_LIMIT := 96
const MAX_WORK_LIMIT := 256
const SLICE_USEC := 1600
const PENDING := &"pending"
const READY := &"ready"
const BLOCKED := &"blocked"
const BUDGET := &"budget"
const UNAVAILABLE := &"unavailable"
const CANCELLED := &"cancelled"
const INVALID := &"invalid"
const _CLOSED := 4
const _DISTANCE_SHIFT := 3
const _DIRECTION_MASK := 3

var _geo: Geo
var _size := Vector2i.ZERO
var _status := INVALID
var _required := 0
var _expires := 0
var _from := Vector2i.ZERO
var _to := Vector2i.ZERO
var _origin_idx := 0
var _goal_idx := 0
var _endpoint_queue: Array[Vector2i] = []
var _endpoint_cursor := 0
var _cold_centers: Dictionary[int, bool] = {}
var _pages: Dictionary[Vector2i, bool] = {}
var _dry: Dictionary[int, bool] = {}
var _cost: Dictionary[int, int] = {}
var _heap: Geo.Frontier
var _active_idx := -1
var _direction := 0
var _clipped := false
var _trace_idx := -1
var _route := PackedVector2Array()
var _endpoints := {}
var _result := {}


func status() -> StringName:
	return _status


## 在 pending 且确实等待原生中心时给出 id。调用方异步准备，同一请求自然续行。
func required_center() -> int:
	return _required


func cancel() -> void:
	_result = {}
	_finish(CANCELLED)


## 一次性取结果。格皆为规范整数坐标，PackedVector2Array 不含局部偏移，首尾均在表里。
func take_result() -> Dictionary:
	var result := _result
	_result = {}
	return result


## 身份与站址许可由调用方绑定。这一步只做规范转换，不采样、不预热中心。
func begin(geo: Geo, from_id: int, from_local: Vector2, to_id: int, to_local: Vector2) -> StringName:
	_result = {}
	_finish(INVALID)
	if geo == null or geo.version != Geo.CONTINUITY or from_id == to_id:
		return _status
	var bounds := geo.world_size
	if bounds.x < 2 or bounds.y < 2 or bounds.x > Geo.CANDIDATE.x or bounds.y > Geo.CANDIDATE.y:
		return _status
	var source := geo.locate(from_id, from_local)
	var target := geo.locate(to_id, to_local)
	if source.get("id") != from_id or target.get("id") != to_id \
			or source.get("position") != from_local or target.get("position") != to_local:
		return _status
	_geo = geo
	_size = bounds
	_from = source.cell
	_to = target.cell
	_origin_idx = _index(_from)
	_goal_idx = _index(_to)
	_endpoints = {"from_id": from_id, "from_local": from_local, "to_id": to_id,
		"to_local": to_local, "start": _from, "goal": _to}
	_queue_endpoint(source.world_position, _from)
	_queue_endpoint(target.world_position, _to)
	_expires = Time.get_ticks_usec() + MAX_WALL_USEC
	_status = PENDING
	return _status


## 一次泵限制操作数与截止时刻；每次采样为有界单格，不得在这里绑定冷中心的整图。
func pump(work_limit := DEFAULT_WORK_LIMIT, time_usec := SLICE_USEC) -> StringName:
	if _status != PENDING:
		return _status
	_required = 0
	var now := Time.get_ticks_usec()
	var deadline := mini(_expires, now + clampi(time_usec, 1, SLICE_USEC))
	for _i in clampi(work_limit, 1, MAX_WORK_LIMIT):
		if Time.get_ticks_usec() >= deadline:
			break
		if _endpoint_cursor < _endpoint_queue.size():
			_check_endpoint()
		elif _heap == null:
			_start_search()
		elif _trace_idx >= 0:
			_trace()
		else:
			_search()
		if _status != PENDING or _required != 0:
			break
	if _status == PENDING and Time.get_ticks_usec() >= _expires:
		_finish(BUDGET)
	return _status


func _queue_endpoint(exact: Vector2, cell: Vector2i) -> void:
	var center := Vector2(cell) + Vector2.ONE * 0.5
	var first := Vector2i((exact.min(center) - Radius).floor())
	var last := Vector2i((exact.max(center) + Radius).floor())
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			_endpoint_queue.append(Vector2i(posmod(x, _size.x), y))


func _check_endpoint() -> void:
	var answer := _sample(_endpoint_queue[_endpoint_cursor])
	if answer < 0 or _status != PENDING:
		return
	if answer == 0:
		_finish(BLOCKED)
	else:
		_endpoint_cursor += 1


func _start_search() -> void:
	if _distance(_from) >= MAX_ROUTE_CELLS:
		_finish(BUDGET)
		return
	_cost[_origin_idx] = 0
	_heap = Geo.Frontier.new()
	_heap.push(_rank(_origin_idx, 0, _distance(_from)))


func _index(cell: Vector2i) -> int:
	return cell.y * _size.x + cell.x


func _cell(index: int) -> Vector2i:
	return Vector2i(index % _size.x, floori(float(index) / _size.x))


func _distance(cell: Vector2i) -> int:
	var dx := absi(cell.x - _to.x)
	return mini(dx, _size.x - dx) + absi(cell.y - _to.y)


## 同现有地理的最短剩余距离及规范索引择优，不取系统随机或泵调度时序。
static func _rank(index: int, distance: int, remaining: int) -> int:
	return ((distance + remaining) << (Geo.INDEX_BITS + Geo.H_BITS)) | (remaining << Geo.INDEX_BITS) | index


## 返回 1 干、0 非干、-1 暂缺/已停止。冷标志从不写入结果或通用寻路的负缓存。
func _sample(cell: Vector2i) -> int:
	if cell.y < 0 or cell.y >= _size.y:
		return 0
	var index := _index(cell)
	if _dry.has(index):
		return int(_dry[index])
	var page := Vector2i(cell.x >> 3, cell.y >> 3)
	if _dry.size() >= MAX_SAMPLED_CELLS or (not _pages.has(page) and _pages.size() >= MAX_PAGES):
		_finish(BUDGET)
		return -1
	_pages[page] = true
	var depth := _geo.sweeper_route_depth(cell)
	if depth == Geo.SWEEPER_DEPTH_COLD:
		var center := _geo.owner(cell)
		if center == 0:
			_finish(UNAVAILABLE)
		elif not _cold_centers.has(center) and _cold_centers.size() >= MAX_COLD_CENTERS:
			_finish(BUDGET)
		else:
			_cold_centers[center] = true
			_required = center
		return -1
	if depth < 0:
		_finish(UNAVAILABLE)
		return -1
	var dry := depth == Geo.LAND
	_dry[index] = dry
	return int(dry)


func _search() -> void:
	if _active_idx < 0:
		if _heap.count == 0:
			_finish(BUDGET if _clipped else BLOCKED)
			return
		var at := _heap.pop() & Geo.INDEX_MASK
		var record := _cost[at]
		if (record & _CLOSED) != 0:
			return
		_cost[at] = record | _CLOSED
		if at == _goal_idx:
			_trace_idx = at
			return
		_active_idx = at
		_direction = 0
		return
	if _direction >= Geo.STEPS.size():
		_active_idx = -1
		return
	var cell: Vector2i = _cell(_active_idx) + Geo.STEPS[_direction]
	if cell.y < 0 or cell.y >= _size.y:
		_direction += 1
		return
	cell.x = posmod(cell.x, _size.x)
	var index := _index(cell)
	var distance := (_cost[_active_idx] >> _DISTANCE_SHIFT) + 1
	var previous := int(_cost.get(index, -1))
	if previous >= 0 and ((previous & _CLOSED) != 0 or (previous >> _DISTANCE_SHIFT) <= distance):
		_direction += 1
		return
	var remaining := _distance(cell)
	if distance + remaining >= MAX_ROUTE_CELLS:
		_clipped = true
		_direction += 1
		return
	var answer := _sample(cell)
	if answer < 0 or _status != PENDING:
		return  # 冷页就绪后仍从相同邻格继续，不能绕过它。
	if answer == 1:
		if _heap.count >= MAX_FRONTIER:
			_finish(BUDGET)
			return
		_cost[index] = (distance << _DISTANCE_SHIFT) | _direction
		_heap.push(_rank(index, distance, remaining))
	_direction += 1


func _trace() -> void:
	if _route.size() >= MAX_ROUTE_CELLS:
		_finish(BUDGET)
		return
	var point := _cell(_trace_idx)
	_route.append(Vector2(point))
	if _trace_idx == _origin_idx:
		_route.reverse()
		_endpoints.cells = _route
		_result = _endpoints
		_finish(READY)
		return
	var direction := _cost[_trace_idx] & _DIRECTION_MASK
	point -= Geo.STEPS[direction]
	point.x = posmod(point.x, _size.x)
	_trace_idx = _index(point)


func _finish(value: StringName) -> void:
	_status = value
	_required = 0
	_geo = null
	_heap = null
	_endpoints = {}
	_endpoint_queue.clear()
	_endpoint_cursor = 0
	_cost.clear()
	_dry.clear()
	_pages.clear()
	_cold_centers.clear()
	_clipped = false
	_active_idx = -1
	_trace_idx = -1
	_route = PackedVector2Array()
