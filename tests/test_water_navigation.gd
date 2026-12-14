extends "res://tests/test_regions.gd"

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


func _choose(index: int) -> void:
	var hud := game._hud
	hud.try_tap(Vector2(hud.size.x - 26, 62))
	hud.try_tap(hud.region_rect(index).get_center())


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
		for i in range(1, 5):
			if not world.state.water.can_stand(world.map, previous.lerp(point, i * 0.25), 0.4):
				return false
		previous = point
	return true


func _journey() -> void:
	_check("无模块不提供水路", sim.query({"kind": "water_route"}).is_empty())
	var land := _run_region(false, true) and _walk(W.SHORE, 0.12)
	_check("正常回收后在西岸安装浮航模块", land and sim.submit({"type": "water_module", "payload": {"module": "float"}}).ok)
	var x := sim.state.water.lake_x + 0.5
	_check("正常驾驶至湖中，满载真实水货", _steer(Vector2(x, 26.5)) and _steer(Vector2(x, 12.5))
		and sim.state.remaining_capacity() == 0 and sim.state.cargo.has("wet_net"))
	_refresh()
	var hud := game._hud
	hud.try_tap(Vector2(hud.size.x - 26, 62))
	_check("水域站所在卡片明确标出返航", hud.is_region_open() and hud.region_labels(0)[1].contains("返航"))
	await _shot("menu")
	var before := sim.snapshot()
	hud.try_tap(hud.region_rect(0).get_center())
	var path := game._world_view.navigation.duplicate()
	_check("点本区显示合法金线，穿过零坐标岸线到水域站", _valid_path(sim, path) and game._destination == 1)
	_check("查询导航不改变世界", before == sim.snapshot())
	_choose(0)
	_check("再点取消，不卸货不跳区", game._destination == 0 and game._world_view.navigation.is_empty() and before == sim.snapshot())
	_choose(0)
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
	sim.unlocked_level = 2
	var south := Vector2.ZERO
	for x in range(-46, -34):
		var pos := Vector2(x + 0.5, 61.5)
		if water.form(pos) == W.DEEP:
			south = pos
			break
	sim.state.robot.pos = south
	_refresh()
	_check("南侧深水测试点可站立", south.y > 60 and water.can_stand(sim.map, south, 0.4))
	var data: Dictionary = sim.query().water
	_check("海图提供本种子的实际地形副本", data.get("tiles") == water.tiles and data.get("seed") == water.world_seed)
	if data.has("tiles"):
		data.tiles[0] = 99
	_check("改动视图不影响碰撞格", water.tiles[0] == W.ROCK)
	_choose(1)
	_check("有水货点外区只提示，不跨区不误导", game._level_index == 0 and game._destination == 0
		and game._hud._feedback.contains("水域站"))
	_choose(0)
	_refresh()
	_check("深海南端路线能避开礁石且含登陆段", _valid_path(sim, game._world_view.navigation))
	await _shot("south")
	var chart = game._hud.get("_chart")
	var inside := chart != null
	if inside:
		for pos in [south, Vector2(-46.5, 1.5), Vector2(-46.5, 62.5), W.SHORE]:
			inside = inside and Rect2(2, 2, 50, 50).has_point(chart.project(pos, GameHud.MINIMAP_SIZE))
	_check("最南、最北、停靠点均留出图标边距", inside)
	_choose(0)


func _seeded() -> void:
	var all_finds := true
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
				var result := world.query({"kind": "water_route"})
				if row.item_id == "wet_wreck" and gear == W.SURFACE:
					all_finds = all_finds and result.is_empty()
				else:
					all_finds = all_finds and _valid_path(world, result.get("path", []))
		var image: Image = chart.chart_image(water.tiles, W.DEEP)
		for y in 64:
			for x in range(-W.WIDTH, 1):
				var color: Color = image.get_pixel(x + W.WIDTH, y)
				var code := water.terrain(Vector2i(x, y))
				var expected: Color = {W.DEEP: chart.DEEP, W.SURFACE: chart.SURFACE, W.REEF: chart.REEF}.get(code, chart.LAND)
				all_tiles = all_tiles and color.to_rgba32() == expected.to_rgba32()
	_check("三个种子的每个海图格对应真实河湖、深水、礁石与岸线", all_tiles)
	_check("三个种子全部水货点按装备分层可返航，不穿礁石", all_finds)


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
	local.unlocked_level = 17
	game._start_session(local)
	_check("其他区域满载浮航提示靠岸而非向东去首区", local.query().water.form == W.SURFACE
		and game._hud._hint.contains("靠岸") and not game._hud._hint.contains("水域站"))
	_check("外区不生成虚假水域站航路", local.query({"kind": "water_route"}).is_empty())
	_choose(16)
	_check("普通货在水中选陆地配送时先提示靠岸", game._hud._feedback.contains("靠岸") and game._destination == 0)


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
	_foreign()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
