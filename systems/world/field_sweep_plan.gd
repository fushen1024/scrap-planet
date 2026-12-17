extends RefCounted

## 同地名的只读站址 → 原生普通件 → 原路返回证书。不能派工、预约、写档或授予访问。
## 调用方从真实驻地取得站址，在每次使用前重验会话、已领取、站址与处理场资格。
const Geo := preload("res://systems/world/world_geography.gd")
const NATIVE := Rect2(0, 0, Geo.CENTER, Geo.CENTER)
const RADIUS := Vector2(0.4, 0.4)
const MAX_SAMPLED := 4096
const MAX_PAGES := 128
const MAX_ROUTE_CELLS := 257
const MAX_WORK := 96
const SLICE_USEC := 1500

var _geo: WeakRef
var _status := &"invalid"
var _wait_for := 0
var _owner := 0
var _id := ""
var _size := Vector2i.ZERO
var _start := Vector2i.ZERO
var _goal := Vector2i.ZERO
var _station_world := Vector2.ZERO
var _cursor: RefCounted
var _endpoints: Array[Vector2i] = []
var _endpoint_at := 0
var _limit := MAX_SAMPLED
var _pages := {}
var _dry: Dictionary[Vector2i, bool] = {}
var _parents: Dictionary[Vector2i, Vector3i] = {}
var _queue: Array[Vector2i] = []
var _head := 0
var _direction := 0
var _clipped := false
var _trace := 0
var _trace_at := Vector2i.ZERO
var _outbound: Array[Vector2i] = []
var _return: Array[Vector2i] = []
var _result := {}


func begin(geo: Geo, owner: int, station_local: Vector2, field_id: String, sample_limit := MAX_SAMPLED) -> StringName:
	_reset()
	if geo == null or geo.version != Geo.CONTINUITY or not station_local.is_finite() \
			or not NATIVE.has_point(station_local) or field_id.length() > Geo.MAX_FIELD_ID_LENGTH:
		return _status
	var start := geo.locate(owner, station_local)
	if start.get("id") != owner or start.get("position") != station_local:
		return _status
	var parts := field_id.rsplit("_", true, 3)
	if parts.size() != 4 or parts[3] != "field" or parts[1].length() > 4 or parts[2].length() > 4 \
			or not parts[1].is_valid_int() or not parts[2].is_valid_int():
		return _status
	var goal := Vector2i(int(parts[1]), int(parts[2]))
	var size := geo.world_size
	if not Rect2i(Vector2i.ZERO, size).has_point(goal) or geo.owner(goal) != owner \
			or field_id != geo.entity_id(goal, "field"):
		return _status
	_geo = weakref(geo)
	_owner = owner
	_id = field_id
	_size = size
	_start = start.cell
	_goal = goal
	_station_world = start.world_position
	_limit = clampi(sample_limit, 1, MAX_SAMPLED)
	_cursor = geo.field_cursor(owner)
	if _cursor == null:
		return _status
	_status = &"pending"
	return _status


## 每片最多一次只读目录推进，或最多 96 个图操作；不在路由片中生成冷中心。
## cold 表示调用方可按 required_center() 准备原生中心后恢复。预算或冷失败不证明无路。
func pump(geo: Geo, work_limit := MAX_WORK, time_usec := SLICE_USEC) -> StringName:
	if _geo != null and (geo == null or _geo.get_ref() != geo):
		return &"invalid"
	if _status not in [&"pending", &"cold"] or work_limit <= 0 or time_usec <= 0:
		return _status
	_status = &"pending"
	_wait_for = 0
	if _cursor != null:
		var entries: Dictionary = _cursor.call("pump", geo, {}, mini(work_limit, MAX_WORK), time_usec)
		if entries.status == &"pending":
			return _status
		if entries.status != &"remaining" or not entries.ids.has(_id):
			_finish(&"invalid")
			return _status
		# 这片目录已发布 ID；点查既不试放新布局，也不采样其他地名。
		var row := geo.field_item(_id)
		if row.get("id") != _id or row.get("owner") != _owner or row.get("cell") != _goal \
				or row.get("kind") != "waste" or row.get("remaining") != 1 or row.get("item_id", "") == "" \
				or NATIVE.has_point(row.position):
			_finish(&"invalid")
			return _status
		_cursor = null
		_queue_endpoint(_station_world, _start)
		_queue_endpoint(Vector2(_goal) + Vector2.ONE * 0.5, _goal)
		return _status
	var deadline := Time.get_ticks_usec() + mini(time_usec, SLICE_USEC)
	for i in mini(work_limit, MAX_WORK):
		if Time.get_ticks_usec() >= deadline:
			break
		if _endpoint_at < _endpoints.size():
			_check_endpoint(geo)
		elif _queue.is_empty():
			_queue.append(_start)
			_parents[_start] = Vector3i(_start.x, _start.y, 0)
		elif _trace > 0:
			_trace_one()
		else:
			_search_one(geo)
		if _status != &"pending":
			break
	return _status


func required_center() -> int:
	return _wait_for if _status == &"cold" else 0


func cancel() -> void:
	_reset()
	_status = &"cancelled"


func take_result() -> Dictionary:
	var result := _result if _geo != null and _geo.get_ref() != null else {}
	_result = {}
	return result


func _queue_endpoint(point: Vector2, cell: Vector2i) -> void:
	# 站址与格心间直线的保守包围盒；四向格心段半径 0.4 仅触及相邻的两个格。
	var center := Vector2(cell) + Vector2.ONE * 0.5
	var first := Vector2i((point.min(center) - RADIUS).floor())
	var last := Vector2i((point.max(center) + RADIUS).floor())
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			_endpoints.append(Vector2i(posmod(x, _size.x), y))


func _check_endpoint(geo: Geo) -> void:
	match _sample(geo, _endpoints[_endpoint_at]):
		1: _endpoint_at += 1
		0: _finish(&"blocked")


## 1=本区干地，0=已证非本区干地，-1=未完成。未准备或出额不得写入负缓存。
func _sample(geo: Geo, cell: Vector2i) -> int:
	if cell.y < 0 or cell.y >= _size.y or geo.owner(cell) != _owner:
		return 0
	if _dry.has(cell):
		return int(_dry[cell])
	var page := Vector2i(cell.x >> 3, cell.y >> 3)
	if _dry.size() >= _limit or (not _pages.has(page) and _pages.size() >= MAX_PAGES):
		_finish(&"budget")
		return -1
	var depth := geo.sweeper_route_depth(cell)
	if depth == Geo.SWEEPER_DEPTH_COLD:
		_wait_for = _owner
		_status = &"cold"
		return -1
	if depth < 0:
		_finish(&"unavailable")
		return -1
	_pages[page] = true
	var dry := depth == Geo.LAND
	_dry[cell] = dry
	return int(dry)


func _search_one(geo: Geo) -> void:
	if _head >= _queue.size():
		_finish(&"budget" if _clipped else &"blocked")
		return
	if _direction == Geo.STEPS.size():
		_direction = 0
		_head += 1
		return
	var current := _queue[_head]
	var cell: Vector2i = current + Geo.STEPS[_direction]
	cell.x = posmod(cell.x, _size.x)
	if _parents.has(cell):
		_direction += 1
		return
	var sample := _sample(geo, cell)
	if sample < 0:
		return
	_direction += 1
	if sample == 0:
		return
	var distance := _parents[current].z + 1
	if distance >= MAX_ROUTE_CELLS:
		_clipped = true
		return
	_parents[cell] = Vector3i(current.x, current.y, distance)
	if cell == _goal:
		_trace = distance + 1
		_trace_at = cell
		_outbound.resize(_trace)
		_return.resize(_trace)
		return
	_queue.append(cell)


func _trace_one() -> void:
	var back := _parents[_trace_at]
	_outbound[_trace - 1] = _trace_at
	_return[_return.size() - _trace] = _trace_at
	_trace -= 1
	if _trace > 0:
		_trace_at = Vector2i(back.x, back.y)
		return
	_result = {"owner": _owner, "id": _id, "station_world": _station_world,
		"field_world": Vector2(_goal) + Vector2.ONE * 0.5, "outbound": _outbound, "return": _return}
	_finish(&"ready")


func _finish(status: StringName) -> void:
	_status = status
	_cursor = null
	_pages = {}
	_dry.clear()
	_parents.clear()
	_queue = []
	_outbound = []
	_return = []


func _reset() -> void:
	_finish(&"invalid")
	_geo = null
	_wait_for = 0
	_endpoints = []
	_endpoint_at = 0
	_head = 0
	_direction = 0
	_clipped = false
	_trace = 0
	_result = {}
