extends SceneTree

const Geo := preload("res://systems/world/world_geography.gd")
const Route := preload("res://systems/world/sweeper_route.gd")
const West := preload("res://systems/world/west_pages.gd")
var passed := 0
var failed := 0


class Field extends Geo:
	var unavailable := false
	var default_depth := West.LAND
	var cold := 0
	var samples := 0
	var overrides := {}

	func _init(world_dimensions := Vector2i(32, 8)) -> void:
		_size = world_dimensions
		_version = CONTINUITY
		_origins = {1: Vector2i.ZERO, 2: Vector2i(_size.x >> 1, 0)}

	func owner(cell: Vector2i) -> int:
		if cell.x < 0 or cell.x >= _size.x or cell.y < 0 or cell.y >= _size.y:
			return 0
		return 1 if cell.x < _size.x >> 1 else 2

	func sweeper_route_depth(cell: Vector2i) -> int:
		samples += 1
		if owner(cell) == 0 or unavailable:
			return -1
		if owner(cell) == cold:
			return -2
		return int(overrides.get(cell, default_depth))


func _init() -> void:
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
	print("[PASS] " if ok else "[FAIL] ", label)


func _finish(route: Route, batch := 256) -> StringName:
	for _i in 120000:
		var status := route.pump(batch)
		if status != &"pending" or route.required_center() != 0:
			return status
	return &"test_pump_bound"


func _fixture(field: Field, start: Vector2, end: Vector2) -> Route:
	var route := Route.new()
	route.begin(field, 1, start, 2, end)
	return route


func _land_only(cells: PackedVector2Array, geo: Geo) -> bool:
	var before := Vector2i(-1, -1)
	for p in cells:
		var cell := Vector2i(p)
		if Vector2(cell) != p or geo.sweeper_route_depth(cell) != West.LAND:
			return false
		if before.x >= 0:
			var dx := absi(cell.x - before.x)
			if mini(dx, geo.world_size.x - dx) + absi(cell.y - before.y) != 1:
				return false
		before = cell
	return cells.size() >= 2


func _run() -> void:
	var field := Field.new()
	var route := Route.new()
	var origin := Vector2(15.5, 3.5)
	var goal := Vector2(0.5, 3.5)
	var init := route.begin(field, 2, origin, 1, goal)
	_check("启动询价不探地表", init == &"pending" and field.samples == 0)
	var finalized := _finish(route, 1)
	var row := route.take_result()
	_check("经线首尾相邻且保留局部精确位置", finalized == &"ready" and row.get("from_local") == origin \
		and row.get("to_local") == goal and row.get("start") == Vector2i(31, 3) and row.get("goal") == Vector2i(0, 3) \
		and row.get("cells") == PackedVector2Array([Vector2(31, 3), Vector2(0, 3)]))
	_check("路径结果只可取一次", route.take_result().is_empty())

	field = Field.new()
	field.overrides[Vector2i(15, 4)] = West.SHOAL
	var a := _fixture(field, Vector2(14.5, 4.5), Vector2(1.5, 4.5))
	var b := _fixture(field, Vector2(14.5, 4.5), Vector2(1.5, 4.5))
	var first := _finish(a, 1)
	var second := _finish(b, 256)
	var p: PackedVector2Array = a.take_result().get("cells", PackedVector2Array())
	var q: PackedVector2Array = b.take_result().get("cells", PackedVector2Array())
	_check("对称绕浅水保持最短且与泵分片无关", first == &"ready" and second == &"ready" \
		and p == q and p.size() == 6 and _land_only(p, field))

	field = Field.new()
	field.cold = 2
	route = _fixture(field, Vector2(14.5, 4.5), Vector2(1.5, 4.5))
	var sleeping := _finish(route)
	_check("冷中心保留待续并报告归属，不误判不通", sleeping == &"pending" and route.required_center() == 2 \
		and route.take_result().is_empty())
	field.cold = 0
	_check("补齐原中心后继续同一查询", _finish(route) == &"ready" and route.required_center() == 0 \
		and _land_only(route.take_result().get("cells", PackedVector2Array()), field))

	field = Field.new()
	field.default_depth = West.DEEP
	field.overrides[Vector2i(14, 4)] = West.LAND
	field.overrides[Vector2i(17, 4)] = West.LAND
	route = _fixture(field, Vector2(14.5, 4.5), Vector2(1.5, 4.5))
	_check("探索耗尽才报不通", _finish(route) == &"blocked" and route.take_result().is_empty())

	field = Field.new()
	field.overrides[Vector2i(13, 4)] = West.ROCK
	route = _fixture(field, Vector2(14.05, 4.5), Vector2(1.5, 4.5))
	_check("格心是干地但 0.4 半径碰岩的精确起点拒绝", _finish(route) == &"blocked")
	route = _fixture(field, Vector2(14.5, 0.05), Vector2(1.5, 4.5))
	_check("机身跨南北极不允许绕进另一极", _finish(route) == &"blocked")

	field = Field.new()
	field.unavailable = true
	route = _fixture(field, Vector2(14.5, 4.5), Vector2(1.5, 4.5))
	_check("地表缺失与实证不通分开", _finish(route) == &"unavailable")
	route = _fixture(field, Vector2(14.5, 4.5), Vector2(1.5, 4.5))
	route.cancel()
	_check("取消不会复活旧请求或产出路径", route.status() == &"cancelled" and route.pump() == &"cancelled" \
		and route.take_result().is_empty() and route.required_center() == 0)
	field = Field.new()
	field._version = Geo.VERSION
	_check("g3 旧生成不借用新版清扫路线", Route.new().begin(field, 1, Vector2(14.5, 4.5), 2, Vector2(1.5, 4.5)) == &"invalid")

	field = Field.new(Vector2i(2048, 1024))
	# 目标格同属干地，但四邻由真岩围住；起点一侧连通图过大，预算耗尽不叫“已证不通”。
	for d in Geo.STEPS:
		field.overrides[Vector2i(1300, 512) + d] = West.ROCK
	route = _fixture(field, Vector2(500.5, 512.5), Vector2(276.5, 512.5))
	_check("总预算耗尽明确报 budget，且不产出路线", _finish(route) == &"budget" and route.take_result().is_empty())

	var geo := ConfigLoader.geography(38157, Geo.CONTINUITY, Geo.CANDIDATE)
	var virgin := 0
	for id in range(3, 21):
		if not geo._centers.has(id):
			virgin = id
			break
	var geocache := geo._centers.keys().duplicate()
	_check("真实冷中心只报告待准备，未建新页或中心", virgin != 0 \
		and geo.sweeper_route_depth(geo.anchor(virgin) + Vector2i(31, 31)) == Geo.SWEEPER_DEPTH_COLD \
		and geo._centers.keys() == geocache)
	var from_cfg := geo.center_config(1, false)
	var to_cfg := geo.center_config(2, false)
	route = Route.new()
	var ready := not from_cfg.is_empty() and not to_cfg.is_empty() \
		and route.begin(geo, 1, from_cfg.robot_pos, 2, to_cfg.facilities[0].pos) == &"pending"
	var result := _finish(route) if ready else &"invalid"
	var real: PackedVector2Array = route.take_result().get("cells", PackedVector2Array())
	_check("原生 g4 38157 一区出生点到二区处理场走真实干地", result == &"ready" \
		and real.size() >= 2 and _land_only(real, geo))
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
