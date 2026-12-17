extends SceneTree

## G07 纯几何验收。建仓用真实命令和隔离材料夹具，未写入玩家存档。
const FILE := "res://core/sorting_routes.gd"
const Sites := preload("res://core/refinery_sites.gd")
const FIRST := Vector2(4.5, 28.5)
const SECOND := Vector2(9.5, 29.5)
const LAND := Vector2(7.5, 26.5)
const SHORE := Vector2(2.5, 26.5)
var sim := Simulation.new()
var routes
var passed := 0
var failed := 0


func _check(ok: bool, label: String) -> bool:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)
	return ok


func _build(at: Vector2) -> bool:
	return sim.submit({"type": "depot", "payload": {"position": at}}).ok


func _init() -> void:
	SaveManager.use_test_directory()
	sim.setup(ConfigLoader.load_level_config(0, 38157))
	sim.state.add_materials({"metal": 6, "plastic": 4})
	var ready := _check(_build(FIRST) and _build(SECOND), "首区两座实体仓按真实位置建成")
	if _check(ResourceLoader.exists(FILE), "存在独立的首区分拣寻路模块") and ready:
		routes = load(FILE)
		_graph()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))


func _valid(q: Dictionary, start: Vector2, dest: Vector2, count: int) -> bool:
	if q.size() != 6 or q.from != start or q.to != dest or q.path[0] != start or q.path.back() != dest \
			or q.path.size() != count + 1 or q.length != count or q.ticks != 6 * count or q.price != count:
		return false
	for i in q.path.size():
		var p: Vector2 = q.path[i]
		if not sim.map.can_stand(p, 0.4) or sim.state.water.form(p) != sim.state.water.LAND \
				or (i > 0 and p.distance_to(q.path[i - 1]) != 1):
			return false
	return true


func _graph() -> void:
	var w := sim.state
	var before := sim.snapshot()
	_check(_valid(routes.route(w, sim.map, "normal", 0), LAND, FIRST, 5), "普通场→仓1 五格三十步")
	_check(_valid(routes.route(w, sim.map, "normal", 1), LAND, SECOND, 5), "普通场→仓2 同价不同路")
	_check(_valid(routes.route(w, sim.map, "wet", 0), SHORE, FIRST, 4), "水站→仓1 四格二十四步")
	_check(_valid(routes.route(w, sim.map, "wet", 1), SHORE, SECOND, 10), "水站→仓2 十格六十步")
	_check(before == sim.snapshot(), "看价不接线、不扣款、不产生货包")
	_check(not routes.can_collect(w, sim.map, 0), "初始出生点超出仓库手取距离")


	var offer: Dictionary = routes.route(w, sim.map, "normal", 0)
	offer.path[1] = SHORE
	offer.path.clear()
	offer.ticks = 0
	_check(_valid(routes.route(w, sim.map, "normal", 0), LAND, FIRST, 5) and sim.snapshot() == before,
		"篡改路径副本不改变仓、货或下一次路径报价")
	var invalid := true
	for source in ["facility_starter", "facility_wet", "wet ", "normal_1", "WET", "", &"normal", null, 0]:
		invalid = invalid and routes.route(w, sim.map, source, 0).is_empty()
	_check(invalid, "只接受两种正式来源字符串")
	for index in [-1, 2, 6, 0.0, null, false, "0"]:
		invalid = invalid and routes.route(w, sim.map, "normal", index).is_empty() and not routes.can_collect(w, sim.map, index)
	_check(invalid, "拒绝假仓号、错类型及不存在的实仓")
	_check(routes.route(null, sim.map, "normal", 0).is_empty() and routes.route(w, null, "normal", 0).is_empty()
		and not routes.can_collect(w, null, 0), "空地图或缺失世界不报价格")
	w.water.station.pos = SHORE + Vector2.UP
	_check(routes.route(w, sim.map, "wet", 0).is_empty(), "伪造水站位置无效")
	w.water.station.pos = SHORE
	var factory: Dictionary = w.facilities.values()[0]
	factory.pos = Vector2(7.25, 26.5)
	_check(routes.route(w, sim.map, "normal", 0).is_empty(), "普通场非格心无效")
	factory.pos = LAND
	var d: Dictionary = w.logistics.depots[0]
	var rejected := true
	for pos in [Vector2.INF, Vector2(NAN, 1.5), Vector2(-1.5, 28.5), Vector2(0.5, 26.5),
			Vector2(63.5, 26.5), Vector2(6, 25.5), SHORE, Vector2(8.5, 21.5)]:
		d.pos = pos
		rejected = rejected and routes.route(w, sim.map, "wet", 0).is_empty()
	d.pos = FIRST
	_check(rejected, "非有限、非格心、负海域、区界、重合和干渠旧仓不能接线")
	var other := Simulation.new()
	other.setup(ConfigLoader.load_level_config(1, 38157))
	other.state.logistics.depots.append(d.duplicate(true))
	other.state.robot.pos = FIRST
	_check(routes.route(other.state, other.map, "normal", 0).is_empty()
		and routes.route(other.state, other.map, "wet", 0).is_empty() and not routes.can_collect(other.state, other.map, 0),
		"异区同坐标同号仓不等同于首区实体仓")
	var blocked := Sites.terrain(w)
	blocked._blocked["7:26"] = true
	_check(routes.route(w, blocked, "normal", 0).is_empty(), "不能从封死的起点穿出")
	blocked = Sites.terrain(w)
	blocked._blocked["6:26"] = true
	var bypass: Dictionary = routes.route(w, blocked, "normal", 0)
	_check(_valid(bypass, LAND, FIRST, 5) and not bypass.path.has(Vector2(6.5, 26.5)), "普通货路绕开实有障碍，不拉直穿越")
	for cell in ["3:28", "5:28", "4:27", "4:29"]:
		blocked._blocked[cell] = true
	_check(routes.route(w, blocked, "wet", 0).is_empty() and routes.route(w, blocked, "normal", 0).is_empty(),
		"四邻被围时两种源均不可达")
	_land_mask()
	_collect()
	_relocate()


func _land_mask() -> void:
	var w := sim.state
	var raw: TestMap = Sites.terrain(w)
	var old: String = w.water.rows[27]
	var river := old
	for x in range(4, 8):
		river[x] = "w"
	w.water.rows[27] = river
	var direct: Array = w.logistics.route_from(raw, LAND, FIRST)
	var q: Dictionary = routes.route(w, raw, "normal", 0)
	_check(direct.size() == 6 and w.water.form(direct[-2]) == w.water.SURFACE and _valid(q, LAND, FIRST, 7),
		"旧最短线需穿水时在有效格内重算最短路，七格绕岸送达")
	_check(w.water.rows[27] == river and raw._blocked == sim.map._blocked,
		"寻路不改原图障碍、岸线或导航格")
	w.water.rows[27] = old
	var edge := TestMap.new()
	var wall := []
	for x in range(1, 63):
		wall.append([x, 27])
	edge.setup(64, 64, wall)
	_check(not w.logistics.route_from(edge, LAND, FIRST).is_empty()
		and routes.route(w, edge, "normal", 0).is_empty(),
		"只剩沿外圈过界的捷径时不接线")
	var old_pos: Vector2 = w.logistics.depots[0].pos
	w.logistics.depots[0].pos = Vector2(21.5, 46.5)
	_check(sim.map.is_cell_blocked(Vector2i(21, 46)) and routes.route(w, TestMap.new(), "normal", 0).is_empty(),
		"导航副本不可抹去真实硬化地上的磐石")
	w.logistics.depots[0].pos = old_pos


func _collect() -> void:
	var w := sim.state
	var origin: Vector2 = w.robot.pos
	w.robot.pos = FIRST + Vector2.RIGHT * 1.8
	_check(routes.can_collect(w, sim.map, 0) and not routes.can_collect(w, sim.map, 1), "手提阈值含 1.8 格，仓号不能串用")
	w.robot.pos = FIRST + Vector2.RIGHT * 1.801
	_check(not routes.can_collect(w, sim.map, 0), "超过取货半径立即拒绝")
	w.robot.pos = FIRST + Vector2.ONE
	var wall := Sites.terrain(w)
	wall._blocked["5:28"] = true
	wall._blocked["4:29"] = true
	_check(routes.can_collect(w, sim.map, 0) and wall.can_stand(w.robot.pos, w.robot.radius)
		and wall.can_stand(FIRST, w.robot.radius) and not routes.can_collect(w, wall, 0),
		"即便直线距离达标且两头可站，仍不能斜穿两块磐石之间")
	w.robot.pos = FIRST + Vector2.RIGHT
	var old: String = w.water.rows[28][5]
	w.water.rows[28][5] = "w"
	w.water.equipment = 2
	_check(not routes.can_collect(w, sim.map, 0), "浮航或潜水装备不放宽陆地手提")
	w.water.rows[28][5] = old
	w.water.equipment = 0
	w.robot.pos = Vector2.INF
	_check(not routes.can_collect(w, sim.map, 0), "无效机器人坐标不能提货")
	w.robot.pos = origin


func _relocate() -> void:
	var w := sim.state
	var moved := Vector2(11.5, 17.5)
	var offer: Dictionary = sim.query({"kind": "relocation", "target": "facility", "index": 0, "position": moved})
	if not _check(not offer.is_empty() and sim.submit({"type": "move_facility", "payload": offer}).ok,
			"普通场可正式迁至干渠北侧，水站不动"):
		return
	var route: Dictionary = routes.route(w, sim.map, "normal", 1)
	_check(_valid(route, moved, SECOND, 18) and route.path.has(Vector2(7.5, 21.5)),
		"迁后经真实西端绕渠，曼哈顿十四格实际十八格，计十八币一百零八步")
	_check(_valid(routes.route(w, sim.map, "wet", 1), SHORE, SECOND, 10), "水站到同仓仍为十格")
	var empty := TestMap.new()
	empty.setup(64, 64, [])
	var shortcut: Array = w.logistics.route_from(empty, moved, SECOND)
	_check(shortcut.size() == 15 and routes.route(w, empty, "normal", 1) == route,
		"旧副本直穿干渠仅十四格，分拣仍须复原可通行的十八格迂回线")
	var restored := Simulation.new()
	if not _check(restored.restore(JSON.parse_string(JSON.stringify(sim.snapshot(), "", true, true))).ok,
			"搬迁与两仓经完整 JSON 恢复成功"):
		return
	_check(route == routes.route(restored.state, Sites.terrain(restored.state), "normal", 1),
		"读档重建相同首尾、线路、费用和旅时")
	w.add_materials({"metal": 12, "plastic": 8})
	var all := true
	for point in [Vector2(11.5, 28.5), Vector2(5.5, 31.5), Vector2(8.5, 31.5), Vector2(13.5, 29.5)]:
		all = all and _build(point)
	if not _check(all and w.logistics.depots.size() == 6, "六个物流仓都可按原规则合法建造"):
		return
	for i in 6:
		for source in ["normal", "wet"]:
			var q: Dictionary = routes.route(w, sim.map, source, i)
			all = all and not q.is_empty() and _valid(q, moved if source == "normal" else SHORE,
				w.logistics.depots[i].pos, q.length)
	_check(all, "选择的是六个真实仓号中的材料仓，双仓配额由业务层控制")
