extends SceneTree

## 04.1–04.2：仅设置装备与局部站位夹具，不给库存。通过正式查询取得金线，
## 逐段检查机器人四角，再用移动命令实驶。不是从空档开始的装备解锁旅程。
const Water := preload("res://systems/world/waterways.gd")
const RADIUS := 0.4
# 种子、装备、合法偏位、转向后的第一格。保留整机半径与真实障碍，
# 旧版误当障碍的深水面、干滩各单独跑正向路径。
const CASES := [
	[2024, Water.SURFACE, Vector2(-32.5, 8.17), Vector2(-31.5, 8.5)],
	[2024, Water.DEEP, Vector2(-45.5, 2.83), Vector2(-44.5, 2.5)],
	[38157, Water.SURFACE, Vector2(-32.17, 44.5), Vector2(-32.5, 43.5)],
	[38157, Water.DEEP, Vector2(-46.17, 45.5), Vector2(-46.5, 44.5)],
	[0, Water.SURFACE, Vector2(-32.5, 54.17), Vector2(-31.5, 54.5)],
	[0, Water.DEEP, Vector2(-46.5, 19.83), Vector2(-45.5, 19.5)],
	[2147483647, Water.SURFACE, Vector2(-39.5, 3.03), Vector2(-38.5, 3.5)],
	[2147483647, Water.DEEP, Vector2(-44.5, 2.83), Vector2(-43.5, 2.5)],
]
var sim: Simulation
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _clear(pos: Vector2) -> bool:
	return sim.state.water.can_stand(sim.map, pos, RADIUS)


func _safe(pos: Vector2, route: Array) -> bool:
	if route.is_empty() or route.back() != Water.SHORE:
		return false
	for point: Vector2 in route:
		for step in range(1, 17):
			var sample := pos.lerp(point, step / 16.0)
			if not _clear(sample):
				print("COLLISION ", pos, " -> ", point, " at ", sample)
				return false
		if pos.distance_to(point) > 1.01:
			return false
		pos = point
	return true


func _drive(route: Array) -> bool:
	for point: Vector2 in route:
		for attempt in 45:
			var delta: Vector2 = point - sim.state.robot.pos
			if delta.length() < 0.035:
				break
			if attempt == 44 or not sim.submit({"type": "set_move_input",
					"payload": {"direction": (delta * 4.0).limit_length()}}).ok:
				return false
			sim.advance_to(sim.state.tick + 1)
			if not _clear(sim.state.robot.pos):
				return false
	return sim.state.robot.pos.distance_to(Water.SHORE) < 0.035 and sim.query().water.near \
		and sim.state.water.station_access(sim.state.robot.pos) and not sim.state.water.diving


func _case(row: Array) -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, row[0]))
	sim.state.water.equipment = row[1]
	var start: Vector2 = row[2]
	var neighbor: Vector2 = row[3]
	var center := start.floor() + Vector2.ONE * 0.5
	var name := "%d / %s" % [row[0], "浮航" if row[1] == Water.SURFACE else "潜航"]
	sim.state.robot.pos = start
	if row[1] == Water.DEEP:
		_check(name + " 通过有效命令主动下潜", sim.submit({"type": "water_layer", "payload": {"diving": true}}).ok)
	_check(name + " 两端可站立，直接切角会碰障碍", _clear(start) and _clear(neighbor)
			and not _clear(start.lerp(neighbor, 0.125)))
	# HUD 同格内不重算路线，居中时取到的路线也必须允许同格侧移。
	sim.state.robot.pos = center
	var cached: Array = sim.query({"kind": "water_route"}).get("path", [])
	sim.state.robot.pos = start
	var before := sim.snapshot()
	var route: Dictionary = sim.query({"kind": "water_route"})
	var path: Array = route.get("path", [])
	_check(name + " 偏位返航全程不擦礁或越过装备界线", _safe(start, path))
	_check(name + " 同格侧移后缓存金线仍可走", _safe(start, cached))
	_check(name + " 查询不改货物、装备、位置或进度", before == sim.snapshot())
	_check(name + " 移动命令可沿指引返航至水域站", _drive(path))


func _guards() -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, 2024))
	var water := sim.state.water
	var start: Vector2 = CASES[0][2]
	_check("未装模块不提供航线", water.route_to_station(sim.map, start, RADIUS).is_empty())
	water.equipment = Water.SURFACE
	_check("拒绝从真实礁石和越界位置出发", water.terrain(Vector2i(-45, 3)) == Water.REEF
			and water.route_to_station(sim.map, Vector2(-44.5, 3.5), RADIUS).is_empty()
			and water.route_to_station(sim.map, Vector2(-49, 26), RADIUS).is_empty())
	var deep := Vector2(-37.5, 26.5)
	_check("只装浮航也能从海床上方回到水域站", water.terrain(Vector2i(deep.floor())) == Water.DEEP
			and water.form(deep) == Water.SURFACE and _safe(deep, water.route_to_station(sim.map, deep, RADIUS).get("path", [])))
	_check("不为无安全余量或无效尺寸提供金线", water.route_to_station(sim.map, start, 0.5).is_empty()
			and water.route_to_station(sim.map, start, 0.0).is_empty())
	var normal := water.route_to_station(sim.map, start, RADIUS)
	_check("正常返航仍指向首区岸站", normal.get("goal") == 1 and normal.get("hops") == []
			and not normal.get("path", []).is_empty() and normal.path.back() == Water.SHORE)
	var open := Vector2(-6.5, 26.5)
	var straight: Array = water.route_to_station(sim.map, open, RADIUS).get("path", [])
	_check("开阔水道不重复当前格心或引入额外停步", not straight.is_empty()
			and straight.front() == open + Vector2.RIGHT and _safe(open, straight))
	var blocked := TestMap.new()
	blocked.setup(64, 64, [[2, 26]])
	_check("岸站阻挡时不得复用旧航线", water.route_to_station(blocked, start, RADIUS).is_empty())


## 旧 MAX 坐标是开阔深浅交界。保留这条历史坐标的首段和 16 点整机净空，
## 此处首段是安全斜线，后续仍逐段检查格心和严格长度；障碍转角在 _case 单独冻结。
func _previous_deep_edge() -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, 2147483647))
	var start := Vector2(-31.83, 30.5)
	var first := Vector2(-31.5, 29.5)
	sim.state.water.equipment = Water.SURFACE
	sim.state.robot.pos = start
	var path: Array = sim.query({"kind": "water_route"}).get("path", [])
	var clear: bool = not path.is_empty() and path.front() == first
	for i in range(1, 17):
		clear = _clear(start.lerp(first, i / 16.0)) and clear
	_check("旧 MAX 深浅偏位仍安全，仅新规则允许这条旧阻水直线",
			clear and _safe(first, path.slice(1)) and _drive(path))


func _tap(game: GameRoot, pos: Vector2) -> void:
	for down: bool in [true, false]:
		var event := InputEventScreenTouch.new()
		event.position = game._hud.get_transform() * pos
		event.pressed = down
		event.index = 1
		game._input(event)


## 真实 HUD 从开阔入格段转向贴礁段。刚驶过格线时仍偏离转弯格心，
## 若照搬陆地的 pop_front，下一点会把金线引过右下方的岩角。
func _turn() -> void:
	var game: GameRoot = load("res://scenes/game/game.tscn").instantiate()
	root.add_child(game)
	game.set_process(false)
	game._audio_enabled = false
	game._vibration_enabled = false
	sim = game.sim
	# 从真实冻住的礁角进入，另用独立见证保留过去镜湖点的移动。
	var corner := Vector2(-45.5, 4.5)
	var next := corner + Vector2.RIGHT
	sim.state.water.equipment = Water.SURFACE
	sim.state.robot.pos = corner + Vector2.UP
	_check("真实 HUD 夹具使用默认种子原生礁格", sim.state.water.terrain(Vector2i(-45, 3)) == Water.REEF)
	var hud := game._hud
	hud.refresh(sim.query())
	var radar := Vector2(hud.size.x - 26, 62)
	_tap(game, radar)
	await process_frame
	await process_frame
	_tap(game, hud._atlas.button(&"places").get_center())
	await process_frame
	await process_frame
	_check("大图选中所在地名不直接切场或设置返航", hud.atlas_interactive()
		and hud._atlas.selected == 0 and game._destination == 0)
	_tap(game, hud._atlas.button(&"dismiss").get_center())
	await process_frame
	await process_frame
	_tap(game, hud._atlas.button(&"dock").get_center())
	var route := game._world_view.navigation
	_check("确认回水域站后，真礁转角先向下再向右", game._to_dock and route.size() > 1
			and route[0] == corner and route[1] == next)
	# 重新开图必须显示同一条真实路线的转角；允许合并同向直行段，不能跨角连线。
	_tap(game, radar)
	await process_frame
	await process_frame
	var atlas := hud._atlas
	var bend := atlas.projection.world(1, corner)
	_check("大图沿同一实际航线绘出转角", hud.atlas_interactive() and atlas._route.size() > 2
		and atlas._route[1] == bend and atlas._route[2].y == bend.y and atlas._route[2].x >= bend.x + 1.0)
	_tap(game, atlas.button(&"close").get_center())
	sim.submit({"type": "set_move_input", "payload": {"direction": Vector2.DOWN * 0.5}})
	for tick in 20:
		sim.advance_to(sim.state.tick + 1)
		hud.refresh(sim.query())
		game._update_route()
		if sim.state.robot.pos.y > 4.0:
			break
	var pos: Vector2 = sim.state.robot.pos
	_check("实际驾驶刚过格线，直接转向会压到岩角", pos.floor() == corner.floor()
			and _clear(pos) and not _clear(pos.lerp(next, 0.125)))
	route = game._world_view.navigation
	_check("过线后海图和世界保留同一转弯格心，不切过岩角", game._to_dock and not route.is_empty()
			and route.front() == corner and hud._route_path == route and _safe(pos, route))
	game.queue_free()


func _old_lake_corner() -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, 2024))
	sim.state.water.equipment = Water.SURFACE
	var old_corner := Vector2(-5.5, 15.5)
	var straight := old_corner + Vector2.DOWN
	var old_offset := old_corner + Vector2.RIGHT * 0.47
	sim.state.robot.pos = old_offset
	_check("旧镜湖内岸偏位可走，不再伪装成真岩角", _clear(old_offset) and _clear(old_offset.lerp(straight, 0.125)))
	var route: Array = sim.query({"kind":"water_route"}).get("path", [])
	_check("仍从原镜湖偏位按真实金线回到岸上", _safe(old_offset, route) and _drive(route))


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _run() -> void:
	for row in CASES:
		_case(row)
	_guards()
	_previous_deep_edge()
	_old_lake_corner()
	await _turn()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
