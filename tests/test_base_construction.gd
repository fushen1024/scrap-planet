extends SceneTree

const A := preload("res://data/automation_rules.gd")
const BASE := Vector2(7.5, 26.5)
const SITE := Vector2(10.5, 32.5)
const STORE := Vector2(4.5, 28.5)
var passed := 0
var failed := 0
var sim: Simulation


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _new(config := {}) -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0) if config.is_empty() else config)
	sim.state.add_materials({"metal": 60, "plastic": 30})
	sim.state.industry.coins = 200


func _quote(pos: Vector2) -> Dictionary:
	return sim.query({"kind": "relocation", "target": "facility", "index": 0, "position": pos})


func _move(offer: Dictionary) -> Dictionary:
	return sim.submit({"type": "move_facility", "payload": offer})


func _sites() -> void:
	_new()
	var old := sim.snapshot()
	var q := _quote(SITE)
	_check("预览空场迁址不收费，不改原状态", not q.is_empty() and q.price == 0 and q.routes.is_empty()
		and q.from == BASE and q.position == SITE and q.level_id == 1 and sim.snapshot() == old)
	_check("确认后处理场迁到新址", not q.is_empty() and _move(q).ok and sim.state.facilities.values()[0].pos == SITE)
	_new()
	var refused := true
	for point in [BASE, BASE + Vector2(3, 0), SITE + Vector2(0, 0.1), Vector2.INF, Vector2(-3.5, 26.5),
			Vector2(2.5, 26.5), Vector2(15.5, 21.5), Vector2(62.5, 32.5), Vector2(9.5, 37.5)]:
		refused = refused and _quote(point).is_empty()
	_check("原位、闸口、非格心、非法坐标、水域站、障碍、越界和废品拒绝", refused)
	_check("仓不能盖住处理场或制造台", sim.query({"kind": "placement", "position": Vector2(7.5, 24.5)}).is_empty()
		and sim.query({"kind": "placement", "position": Vector2(10.5, 24.5)}).is_empty())


func _confirm_again() -> void:
	_new()
	var q := _quote(SITE)
	var before := sim.snapshot()
	var bad := q.merged({"world_seed": 2024.0}, true)
	_check("种子必须是整数字段", _move(bad).code == &"invalid_payload" and sim.snapshot() == before)
	bad = q.merged({"level_id": 2}, true)
	_check("不能套用其他区的报价", _move(bad).code == &"quote_changed" and sim.snapshot() == before)
	sim.state.robot.pos = SITE
	before = sim.snapshot()
	_check("确认前场址被占须报告位置无效", _move(q).code == &"invalid_placement" and sim.snapshot() == before)
	sim.state.robot.pos = BASE
	var built := _store(STORE, true)
	before = sim.snapshot()
	_check("确认前新增接线，不能按旧的零币报价搬迁", built and _move(q).code == &"quote_changed" and sim.snapshot() == before)


func _geometry() -> void:
	var cfg := ConfigLoader.load_level_config(0)
	for dx in [0, 1, 2, 3]:
		var bad := cfg.duplicate(true)
		bad.blocked_cells.append([10 + dx, 32])
		_new(bad)
		_check("场址与闸口之间第 %d 格不可穿墙" % dx, _quote(SITE).is_empty())
	for offset in [Vector2i(0, 2), Vector2i(3, -2)]:
		var bad := cfg.duplicate(true)
		bad.blocked_cells.append([10 + offset.x, 32 + offset.y])
		_new(bad)
		_check("返航或制造台不得压障碍 %s" % offset, _quote(SITE).is_empty())
	var island := cfg.duplicate(true)
	for y in 64:
		island.blocked_cells.append([19, y])
	island.wastes = []
	island.landmarks = []
	_new(island)
	_check("陆岛不可跨过封闭格墙", _quote(Vector2(30.5, 35.5)).is_empty())
	var scenery := cfg.duplicate(true)
	scenery.buildings = [{"x": 13.4, "y": 30.5}]
	_new(scenery)
	_check("制造台避开地标建筑的落脚点", _quote(SITE).is_empty())
	_new()
	sim.state.robot.pos = SITE
	_check("机器人占位时拒绝", _quote(SITE).is_empty())
	sim.state.robot.pos = BASE
	sim.state.add_device("dev_0", SITE + Vector2(3, -2), 4)
	_check("设备在制造台范围内拒绝", _quote(SITE).is_empty())
	_new()
	sim.state.add_waste("new_waste", "crushed_can", SITE + Vector2(3, 0), 1)
	_check("闸口不可盖住废品", _quote(SITE).is_empty())
	_new()
	_check("未连线仓也不能被新制造台压住", _store(SITE + Vector2(3, -2), false) and _quote(SITE).is_empty())


func _store(pos: Vector2, connect: bool) -> bool:
	if not sim.submit({"type": "depot", "payload": {"position": pos}}).ok:
		return false
	if not connect:
		return true
	var index := sim.state.logistics.depots.size() - 1
	var bill := sim.query({"kind": "route", "index": index})
	return sim.submit({"type": "connect_depot", "payload": bill}).ok


func _transaction() -> void:
	var cfg := ConfigLoader.load_level_config(0)
	cfg.blocked_cells.append([7, 32])
	_new(cfg)
	var ready := _store(STORE, true) and _store(STORE + Vector2.DOWN * 2, false) and _store(Vector2(3.5, 32.5), true)
	_check("两条接线和一座未接线仓", ready)
	var q := _quote(SITE)
	var valid: bool = not q.is_empty() and q.routes.size() == 2 and q.routes[0].index == 0 and q.routes[1].index == 2
	_check("仅预览已接线的仓，顺序与仓号一致", valid)
	if not valid:
		return
	var total := 0
	for route in q.routes:
		var path: Array = route.path
		total += (path.size() - 1) * A.PRICE_PER_CELL
		valid = valid and path.front() == SITE and path.back() == sim.state.logistics.depots[route.index].pos
		for i in range(1, path.size()):
			valid = valid and path[i].distance_to(path[i - 1]) == 1.0 and sim.map.can_stand(path[i], 0.4)
	_check("逐格陆路避障，费用含额外两格绕行", valid and total == 19 and q.price == total and q.routes[1].price == 9)
	var before := sim.snapshot()
	var forged := q.duplicate(true)
	forged.routes[1].path[1] = BASE
	_check("篡改第二条线路整单拒绝", not _move(forged).ok and sim.snapshot() == before)
	forged = q.duplicate(true)
	forged.price = 0
	_check("篡改总价整单拒绝", not _move(forged).ok and sim.snapshot() == before)
	sim.state.industry.coins = total - 1
	before = sim.snapshot()
	_check("差一币不能部分迁移", _move(q).code == &"insufficient_coins" and sim.snapshot() == before)
	sim.state.industry.coins = total
	var d: Dictionary = sim.state.logistics.depots[2]
	d.packet = {"metal": 1}
	d.remaining = 7
	before = sim.snapshot()
	_check("预览后末仓发货，确认拒绝并保货", _quote(SITE).is_empty()
		and _move(q).code == &"depot_busy" and sim.snapshot() == before)
	d.remaining = 0
	d.blocked = true
	before = sim.snapshot()
	_check("堵仓倒计时清零仍不能迁", _quote(SITE).is_empty() and not _move(q).ok and sim.snapshot() == before)
	d.packet.clear()
	d.blocked = false
	var f: Dictionary = sim.state.facilities.values()[0]
	f.input = {"crushed_can": 1}
	sim.advance_to(1)
	f.output = {"plastic": 4}
	var expected := f.duplicate(true)
	expected.pos = SITE
	var result := _move(q)
	_check("迁移只改坐标，保留处理场对象、在制、输入与出料", result.ok
		and not expected.job.is_empty() and is_same(f, sim.state.facilities.values()[0]) and f == expected)
	var depots := sim.state.logistics.depots
	_check("一次扣清，原仓号及未接线状态不变", sim.state.industry.coins == 0 and depots[0].path == q.routes[0].path
		and not depots[1].connected and depots[1].path.is_empty() and depots[2].path == q.routes[1].path)
	q.routes[1].path.clear()
	_check("调用方不能借报价改写已建路线", depots[2].path.size() == 10)
	before = sim.snapshot()
	_check("旧报价重放不生效", not _move(q).ok and sim.snapshot() == before)


func _seeded(seed_value: int) -> bool:
	for index in 20:
		var cfg := ConfigLoader.load_level_config(index, seed_value)
		_new(cfg)
		var base: Vector2 = cfg.facilities[0].pos
		var reachable := sim.map.reachable_from(Vector2i(base))
		var offer := {}
		# 从基地附近开始找空地，不预设生成区基地和地图模板坐标。
		for ring in [5, 10, 15, 20, 25, 30]:
			for x in range(-ring, ring + 1, 2):
				for y in [ring, -ring]:
					offer = _quote(base + Vector2(x, y))
					if not offer.is_empty():
						break
				if not offer.is_empty():
					break
			if not offer.is_empty():
				break
		if offer.is_empty() or not _move(offer).ok:
			print("无法迁址 seed=", seed_value, " region=", index + 1)
			return false
		var pos: Vector2 = offer.position
		if not reachable.has(Vector2i(pos)) or not reachable.has(Vector2i(pos) + Vector2i(3, 0)):
			return false
		if not sim.map.can_stand(pos + Vector2(0, 1.2), sim.state.robot.radius):
			return false
		if sim.map.reachable_from(Vector2i(pos)) != reachable:
			return false
	return true


func _init() -> void:
	SaveManager.use_test_directory()
	_sites()
	_confirm_again()
	_geometry()
	_transaction()
	for seed_value in [2024, 0, 1024, 2147483647]:
		_check("种子 %d：20 区迁后地形连通集、闸口和返航位置有效" % seed_value, _seeded(seed_value))
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
