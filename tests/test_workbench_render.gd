extends SceneTree

## 使用隔离模拟与一份套件存档夹具。无头只断言纹理选择和位置；--capture 另外逐像素比较。
const PREVIOUS := preload("res://assets/industry/fabrication_workbench.png")
const UPGRADED := preload("res://assets/industry/levels/fabrication_workbench_2.png")
const BUILD := preload("res://core/base_construction.gd")
const SITE := Vector2(10.5, 32.5)
const EXPECTED := 15
var passed := 0
var failed := 0
var sim := Simulation.new()
var view := WorldView.new()
var camera := Camera2D.new()


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _art(world: Simulation) -> Texture2D:
	return view.call("_bench_texture", world.query({"kind": "collection"}))


func _capture(label: String) -> Image:
	camera.force_update_scroll()
	view.queue_redraw()
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	var folder := "res://dist"
	DirAccess.make_dir_recursive_absolute(folder)
	var name := "workbench-%s-%d.png" % [label, image.get_width()]
	if image.save_png(folder.path_join(name)) != OK:
		push_error("无法保存工作台截图：" + name)
		failed += 1
	return image


func _compare(old: Image, upgraded: Image, source: Vector2) -> void:
	var transform := root.get_stretch_transform() * view.get_global_transform_with_canvas()
	var live := Rect2i(transform * WorldView.bench_rect(source * WorldView.TILE))
	var ghost := Rect2i(transform * WorldView.bench_rect(SITE * WorldView.TILE))
	var changes := Vector3i.ZERO
	for y in old.get_height():
		for x in old.get_width():
			if old.get_pixel(x, y) == upgraded.get_pixel(x, y):
				continue
			if live.has_point(Vector2i(x, y)):
				changes.x += 1
			elif ghost.has_point(Vector2i(x, y)):
				changes.y += 1
			else:
				changes.z += 1
	print("同镜头像素变化：现场 / 迁址预览 / 其他 = ", changes)
	_check("原址实体发生可见变化", changes.x > 0)
	_check("迁场虚影同步呈现升级", changes.y > 0)
	_check("不改动两个原足印外的像素", changes.z == 0)


func _flow(capture: bool) -> void:
	var config := ConfigLoader.load_level_config(0)
	sim.setup(config)
	var fixture := sim.snapshot()
	fixture.industry.discovered.factory_kit = true
	fixture.industry.products["factory_kit/0"] = 1
	_check("隔离的普通套件夹具可恢复", sim.restore(fixture).ok)
	view.setup(sim, config)
	_check("实体与迁址共享工作台纹理选择器", view.has_method("_bench_texture"))
	if failed:
		return
	_check("首区初始仍是一级工作台", _art(sim) == PREVIOUS)
	_check("没有首区授权、旧视图或未知等级保留一级美术",
		view.call("_bench_texture", {"bench_level": 2}) == PREVIOUS
		and view.call("_bench_texture", {"bench_here": true, "bench_level": 3}) == PREVIOUS)
	var source: Vector2 = sim.query().facilities[0].position
	var footprint := WorldView.bench_rect(source * WorldView.TILE)
	_check("工作台保留占地和触控位置", footprint == Rect2((source + BUILD.BENCH.position) * WorldView.TILE,
		BUILD.BENCH.size * WorldView.TILE) and footprint.size == Vector2(48, 36))
	var relocation := {"kind": "relocation", "target": "facility", "index": 0, "position": SITE}
	view.layout_preview = sim.query(relocation)
	var quote := sim.query({"kind": "workbench_quote", "kit": "factory_kit/0"})
	_check("通过正式接口取得迁址与升级报价", not quote.is_empty() and not view.layout_preview.is_empty())
	if failed:
		return
	var before: Image
	if capture:
		before = await _capture("preview-I")
	_check("确认升级后才显示二级美术", sim.submit({"type": "upgrade_workbench", "payload": quote}).ok
		and _art(sim) == UPGRADED)
	_check("升级不新增处理场、不改变原迁址报价", sim.query().facilities.size() == 1
		and sim.query(relocation) == view.layout_preview and WorldView.bench_rect(source * WorldView.TILE) == footprint)
	# 实测相机居中时，320×192 画布的右侧小地图会覆盖旧的长标签。
	var center := Vector2(160, 96)
	var target := WorldView.bench_tag(center)
	_check("新旧工作台都保留原点击区域", target == Rect2(242, 57, 38, 12))
	var badge: Rect2 = view.call("_bench_badge", center) if view.has_method("_bench_badge") else target
	var map_left := 320.0 - GameHud.MINIMAP_SIZE - GameHud.MINIMAP_MARGIN
	_check("居中时二级牌可点且不盖台图、不被小地图遮挡", target.encloses(badge)
		and badge.size.x >= 12 and badge.size.y == 12 and badge.end.x <= map_left - 2
		and not WorldView.bench_rect(center).intersects(badge))
	var saved := sim.snapshot()
	if capture:
		var after := await _capture("preview-II")
		_compare(before, after, source)
	_check("绘制与预览不改变模拟", saved == sim.snapshot())
	_check("场址迁移后附属工作台仍为二级", sim.submit({"type": "move_facility", "payload": view.layout_preview}).ok
		and sim.query().facilities[0].position == SITE and _art(sim) == UPGRADED)
	view.layout_preview.clear()
	if capture:
		await _capture("relocated")
	var reopened := Simulation.new()
	_check("恢复同一首区保留升级和新位置", reopened.restore(sim.snapshot()).ok
		and reopened.query().facilities[0].position == SITE and _art(reopened) == UPGRADED)
	_check("实际跨区后虽共享加速，非首区仍沿用旧工作台图", _drive_to_second(reopened)
		and reopened.query().bench_level == 2 and _art(reopened) == PREVIOUS)
	var neighbor := reopened.query({"kind": "neighbor", "id": 1})
	_check("邻区只读副本仍能看见首区二级台", not neighbor.is_empty() and _art(neighbor.simulation) == UPGRADED)


# 与升级渲染无关的起点用受控夹具；过边、登记到访和远区持久投影走真实规则。
func _drive_to_second(world: Simulation) -> bool:
	for road in world.state.water.roads:
		if road.target != 2:
			continue
		var dir := Vector2(road.dir)
		var start := Vector2(road.center) - dir
		if not world.state.water.can_stand(world.map, start, world.state.robot.radius):
			return false
		world.state.robot.pos = start
		if not world.submit({"type": &"set_move_input", "payload": {"direction": dir}}).ok:
			return false
		var crossed := false
		for i in 32:
			for event in world.advance_to(world.state.tick + 1):
				if event.type == &"road_crossed" and event.payload.level_id == 2:
					crossed = true
			if crossed:
				break
		world.reset_move_input()
		return crossed and world.state.level_id == 2 and world.query({"kind": &"visited"}).has(2)
	return false


func _run() -> void:
	var capture := OS.get_cmdline_user_args().has("--capture")
	if capture and DisplayServer.get_name() == "headless":
		push_error("工作台像素比较必须使用图形渲染器")
		quit(1)
		return
	root.add_child(view)
	view.set_process(false)
	root.add_child(camera)
	camera.position = Vector2(168, 440)
	camera.make_current()
	await process_frame
	await _flow(capture)
	view.queue_free()
	camera.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED + (3 if capture else 0)))
