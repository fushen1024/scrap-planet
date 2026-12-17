extends "res://tests/test_regions.gd"

const AtlasDriver := preload("res://tests/world42_atlas_driver.gd")

## 正式运行入口。首区只用摇杆与正常产出；南边界和异区水格另用隔离夹具。
const W := preload("res://systems/world/waterways.gd")
var game: GameRoot
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _refresh() -> void:
	game._hud.refresh(sim.query())
	game._update_camera(true)
	game._camera.force_update_scroll()


func _shot(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var filename := "res://dist/water-" + key + "-" + str(DisplayServer.window_get_size().x) + ".png"
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _choose(index: int, action: int) -> void:
	var hud := game._hud
	hud.try_tap(Vector2(hud.size.x - 26, 62))
	if action == 2 or action == 3:
		await AtlasDriver.action(hud, &"dock" if action == 2 else &"cancel")
	elif await AtlasDriver.place(hud, index + 1):
		await AtlasDriver.action(hud, &"travel" if action == 1 else &"guide")


func _steer(goal: Vector2) -> bool:
	for i in 550:
		var offset: Vector2 = goal - sim.state.robot.pos
		if offset.length() < 0.065:
			_step(Vector2.ZERO)
			return true
		_step((offset * 4.0).limit_length())
	return false


func _valid_path(world: Simulation, route: Array) -> bool:
	if route.is_empty() or route.back() != W.SHORE:
		return false
	var previous: Vector2 = world.state.robot.pos
	for point: Vector2 in route:
		if previous.distance_to(point) > 1.01:
			return false
		for i in range(1, 17):
			if not world.state.water.can_stand(world.map, previous.lerp(point, i / 16.0), 0.4):
				return false
		previous = point
	return true


func _journey() -> void:
	var no_gear := sim.query({"kind": "water_route"})
	_check("无模块可沿干岸找到水域站，不借用浮航", not no_gear.get("blocked", false)
			and _valid_path(sim, no_gear.get("path", [])))
	var land := _run_region(false, true) and _walk(W.SHORE, 0.12)
	_check("正常回收后在西岸安装浮航模块", land and sim.submit({"type": "water_module", "payload": {"module": "float"}}).ok)
	var x := sim.state.water.lake_x + 0.5
	_check("正常驾驶至湖中，满载真实水货", _steer(Vector2(x, 26.5)) and _steer(Vector2(x, 12.5))
		and sim.state.remaining_capacity() == 0 and sim.state.cargo.has("wet_net"))
	_refresh()
	var hud := game._hud
	hud.try_tap(Vector2(hud.size.x - 26, 62))
	var map_painted := await AtlasDriver.ready(hud)
	_check("地图提供独立回水域站按钮", map_painted and hud._atlas.button(&"dock").has_area())
	await _shot("menu")
	var before := sim.snapshot()
	await AtlasDriver.place(hud, 1)
	_check("选中水域站所在区仅选择，不导航、不传送", hud.is_region_open() and game._destination == 0
			and sim.snapshot() == before)
	await process_frame
	await process_frame
	await AtlasDriver.action(hud, &"dismiss")
	await AtlasDriver.action(hud, &"dock")
	var path := game._world_view.navigation.duplicate()
	_check("点本区显示合法金线，穿过零坐标岸线到水域站", _valid_path(sim, path) and game._destination == 1)
	_check("查询导航不改变世界", before == sim.snapshot())
	await _choose(0, 3)
	_check("选取消路线，不卸货不跳区", game._destination == 0 and game._world_view.navigation.is_empty() and before == sim.snapshot())
	await _choose(0, 2)
	_refresh()
	await _shot("lake")
	var deviated := _steer(Vector2(x - 1.0, 12.5))
	game._update_route()
	var rerouted := game._world_view.navigation.duplicate()
	_check("偏离航线后仍能重算且不改变目的地", deviated and path != rerouted and _valid_path(sim, rerouted))
	path = rerouted
	var arrived := not path.is_empty()
	for point in path:
		if not _steer(point):
			arrived = false
			break
		game._update_route()
	_refresh()
	_check("沿路径开回岸上后关闭引导", arrived and sim.query().water.near and sim.query().water.form == W.LAND
		and game._world_view.navigation.is_empty() and game._destination == 0)
	hud.try_tap(hud.button_rect().get_center())
	_check("返航后使用原有卸货按钮交付整件", arrived and sim.state.used_capacity() == 6 and sim.state.facility_input_used(sim.state.water.station) == 6)


func _edge() -> void:
	var water := sim.state.water
	water.equipment = W.DEEP
	var south := Vector2.ZERO
	for x in range(-46, -34):
		var pos := Vector2(x + 0.5, 61.5)
		if water.terrain(Vector2i(pos.floor())) == W.DEEP and water.can_stand(sim.map, pos, 0.4):
			south = pos
			break
	sim.state.robot.pos = south
	_refresh()
	_check("南侧深水真实可站立，已装模块仍默认浮航",
			south.y > 60 and water.can_stand(sim.map, south, 0.4) and water.form(south) == W.SURFACE)
	# HUD 只执行已画出的层按钮，等待真实绘制后点按。
	await process_frame
	await process_frame
	var layer_in := game._hud.try_tap(game._hud.layer_rect().get_center())
	_check("HUD 真实触点主动进入海床层", layer_in and water.diving and water.form(south) == W.DEEP)
	await process_frame
	await process_frame
	var layer_out := game._hud.try_tap(game._hud.layer_rect().get_center())
	_check("HUD 真实触点显式上浮，原地表仍深水", layer_out and not water.diving
			and water.form(south) == W.SURFACE and water.terrain(Vector2i(south.floor())) == W.DEEP)
	var data: Dictionary = sim.query().water
	_check("海图提供本种子的实际地形副本", data.get("tiles") == water.tiles and data.get("seed") == water.world_seed)
	if data.has("tiles"):
		data.tiles[0] = 99
	_check("改动视图不影响碰撞格", water.tiles[0] == W.ROCK)
	var still := sim.snapshot()
	var hud := game._hud
	hud.try_tap(Vector2(hud.size.x - 26, 62))
	await AtlasDriver.place(hud, 2)
	_check("海上选外区不会传送，仍可明确选择回水域站", hud.is_region_open()
			and game._level_index == 0 and game._destination == 0 and sim.snapshot() == still)
	await process_frame
	await process_frame
	await AtlasDriver.action(hud, &"dismiss")
	await AtlasDriver.action(hud, &"dock")
	_refresh()
	_check("深海南端路线能避开礁石且含登陆段", _valid_path(sim, game._world_view.navigation))
	await _shot("south")
	var chart = game._hud.get("_chart")
	var inside := chart != null
	if inside:
		for pos in [south, Vector2(-46.5, 1.5), Vector2(-46.5, 62.5), W.SHORE]:
			inside = inside and Rect2(2, 2, 50, 50).has_point(chart.project(pos, GameHud.MINIMAP_SIZE))
	_check("最南、最北、停靠点均留出图标边距", inside)
	await _choose(0, 3)


func _seeded() -> void:
	var all_finds := true
	var layer_ok := true
	var all_tiles := true
	var chart = game._hud._chart
	for seed_value in [0, 1024, 2147483647]:
		var world := Simulation.new()
		world.setup(ConfigLoader.load_level_config(0, seed_value))
		var water := world.state.water
		for gear in [W.SURFACE, W.DEEP]:
			water.equipment = gear
			for row in water.finds.values():
				world.state.robot.pos = row.position
				water.sync_layer(row.position)
				var result := world.query({"kind": "water_route"})
				all_finds = all_finds and _valid_path(world, result.get("path", []))
				var layer := W.item_layer(row.item_id)
				layer_ok = layer_ok and water.find_layer(row.id) == layer and water.form(row.position) == W.SURFACE
				if layer == W.DEEP:
					var dive := world.submit({"type": "water_layer", "payload": {"diving": true}})
					layer_ok = layer_ok and dive.ok == (gear == W.DEEP)
					if dive.ok:
						layer_ok = layer_ok and water.form(row.position) == W.DEEP \
							and world.submit({"type": "water_layer", "payload": {"diving": false}}).ok
		var image: Image = chart.chart_image(water.tiles)
		for y in 64:
			for x in range(-W.WIDTH, 1):
				var color: Color = image.get_pixel(x + W.WIDTH, y)
				var code := water.terrain(Vector2i(x, y))
				var expected: Color = {W.DEEP: chart.DEEP, W.SURFACE: chart.SURFACE, W.REEF: chart.REEF,
						W.SHOAL: chart.SHOAL, W.ROCK: chart.ROCK}.get(code, chart.LAND)
				all_tiles = all_tiles and color.to_rgba32() == expected.to_rgba32()
	_check("三个种子的每个海图格对应真实河湖、深水、礁石与岸线", all_tiles)
	_check("三个种子全部真实水货点从水面返航，不穿礁石", all_finds)
	_check("全部水货身份和装备许可分层，不按海图颜色决定潜航", layer_ok)


func _foreign() -> void:
	var local := Simulation.new()
	local.setup(ConfigLoader.load_level_config(16, 0))
	local.state.water.equipment = W.SURFACE
	var pos := Vector2.ZERO
	for y in range(1, 63):
		for x in range(1, 63):
			if local.state.water.terrain(Vector2i(x, y)) == W.SURFACE:
				pos = Vector2(x, y) + Vector2.ONE * 0.5
				break
		if pos != Vector2.ZERO:
			break
	local.state.robot.pos = pos
	local.state.add_cargo("crushed_can", local.state.capacity_effective())
	game._start_session(local)
	_check("其他区域满载浮航提示靠岸而非向东去首区", local.query().water.form == W.SURFACE
		and game._hud._hint.contains("靠岸") and not game._hud._hint.contains("水域站"))
	var dock := local.query({"kind": "water_route"})
	_check("外区不会伪造当地水域站，只能引向首区或明确不可达", not local.state.water.station_access(pos)
			and dock.get("goal") == 1 and (dock.get("blocked", false) or dock.get("hops", []).back() == 1)
			and not dock.get("arrived", false))
	var expected := local.query({"kind": "directions", "id": 17})
	var before := local.snapshot()
	await _choose(16, 0)
	_check("普通货在水中可选陆地引路，但不传送、不卸货", local.snapshot() == before
			and (game._destination == 17) == not expected.get("blocked", false)
			and game._world_view.navigation == expected.get("path", []))


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	root.add_child(game)
	game.set_process(false)
	game._audio_enabled = false
	game._vibration_enabled = false
	game._hud._banner_t = -1
	sim = game.sim
	await _journey()
	await _edge()
	_seeded()
	await _foreign()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
