extends "res://tests/test_android.gd"

## 合成的第四区测试槽，真实选档与主场景；SubViewport 只验证逻辑画布和输入，不是截图或真机。
const BASE := Vector2(8.5, 26.5) * WorldView.TILE
const ORIGINAL := Rect2(242, 25, 38, 12)
const DISTRICT := Rect2(260, 22, 56, 15)
var screen := SubViewport.new()


func _tap(point: Vector2) -> void:
	_touch(point, 0)
	_touch(point, 0, false)


func _resize(width: int) -> void:
	screen.size = Vector2i(width, 192)
	game._on_viewport_resized()
	game._update_camera(true)
	game._camera.force_update_scroll()


func _label() -> Rect2:
	var view := game._world_view
	return view.get_global_transform_with_canvas() * view.bench_label(BASE)


func _narrow() -> void:
	_resize(320)
	var view := game._world_view
	var canvas := view.get_global_transform_with_canvas()
	var hud := game._hud
	var label := _label()
	print("320 × 192: ", label, " / ", DISTRICT, " overlap=", label.intersection(DISTRICT))
	_check("原始碰撞位置与父版实图相符", canvas * WorldView.bench_tag(BASE) == ORIGINAL
		and ORIGINAL.intersection(DISTRICT).size == Vector2(20, 12) and hud._level_name == "干涸河床")
	_check("制造台完整可见，不盖地名、处理场或小地图", label.size == ORIGINAL.size
		and not label.intersects(DISTRICT) and not label.intersects(Rect2(140, 60, 40, 12))
		and label.end.y <= 40 and (canvas * WorldView.bench_rect(BASE)).encloses(label))
	_check("II 级窄牌本来就不相交，不挪位", canvas * view._bench_badge(BASE) == Rect2(242, 25, 15, 12))
	for point in [label.get_center(), ORIGINAL.position + Vector2(4, 6)]:
		_tap(point)
		_check("可见铭牌和旧标签范围均进入制造页 %s" % point, game._workshop.visible
			and game._workshop.tab == 1 and not game._joystick._active)
		game._workshop.hide()
	game.sim._gate_active = true
	_tap(ORIGINAL.get_center())
	_check("历史闸门不再遮住铭牌或截断可点范围", _label() == label and game._workshop.visible
		and game._workshop.tab == 1 and not game._joystick._active)
	game._workshop.hide()
	game.sim._gate_active = false

	hud.hide()
	_check("隐藏 HUD 不预留地名行", _label() == ORIGINAL)
	hud.show()
	hud.placing = true
	_check("选址提示取代普通 HUD，不误避让", _label() == ORIGINAL)
	hud.placing = false
	game._open_region_select()
	_tap(ORIGINAL.get_center())
	_check("区域面板独占点击，隐藏的现场铭牌不响应", hud.is_region_open() and _label() == ORIGINAL
		and not game._workshop.visible)
	hud.close_region_select()
	_check("返回现场立即恢复避让", _label() == label and label != ORIGINAL)
	game._layout_controls(Rect2(20, 12, 280, 168))
	# 可点台内 y=12..40，进度 y=16.375..30.375，剩余两段均放不下 12 高的牌。
	_check("没有安全台内净空时保留原位，不把遮挡转给进度行", _label() == ORIGINAL)
	game._layout_controls(Rect2(28, 6, 280, 168))
	var progress := Rect2(206.5, 10.375, 98, 14)
	_check("首选位置压到进度时改用台内下沿", not _label().intersects(progress)
		and _label() == Rect2(199, 28, 38, 12))
	game._layout_controls(Rect2(8, 3, 312, 120))
	_check("安全区缩放后地名左沿在原牌右侧，窄屏也不移动", hud.scale == Vector2.ONE * 0.625
		and (hud.get_global_transform_with_canvas() * Vector2(hud.size.x - 60, 22)).x > ORIGINAL.end.x
		and _label() == ORIGINAL)

	_resize(320)
	game._camera.position = BASE
	game._camera.reset_smoothing()
	game._camera.force_update_scroll()
	var lower := _label()
	_tap(Vector2(270, 63))
	_check("移镜后无地名碰撞，重叠处仍由小地图优先接收", lower == Rect2(242, 57, 38, 12)
		and hud.is_region_open() and not game._workshop.visible)
	hud.close_region_select()


func _wide() -> void:
	_resize(424)
	var hud := game._hud
	var view := game._world_view
	var original := Rect2(294, 25, 38, 12)
	var district := Rect2(364, 22, 56, 15)
	print("424 × 192: ", _label(), " / ", district)
	_check("宽屏保留 32 逻辑像素间隔", _label() == original and district.position.x - _label().end.x == 32)
	_tap(original.get_center())
	_check("宽屏原标签可点", game._workshop.visible and game._workshop.tab == 1)
	game._workshop.hide()
	var solar := {"target": "solar", "position": Vector2(14.5, 24.5)}
	view.layout_preview = solar
	_check("预览太阳能与旧标签相交仍使用台内位置", WorldView.bench_tag(BASE).intersects(WorldView.solar_rect(solar.position))
		and _label() == Rect2(251, 24, 38, 12) and view._bench_badge(BASE).position == view.bench_label(BASE).position)
	view.layout_preview = {}

	hud._devices = 1
	var shifted := BASE - Vector2(16, 0)
	_check("同帧加入清扫机数量后按加长的地名行避让", view.bench_label(shifted) != WorldView.bench_tag(shifted))
	hud._devices = 0
	var water := hud._water
	hud._water = {"form": WorldState.Water.SURFACE, "depth": WorldState.Water.SURFACE,
		"diving": false, "home": true, "remaining": 23, "area": "镜湖"}
	# 这行从 x=340 开始，比「干涸河床」左伸 24；沿镜头右移一格，原牌右沿为 348。
	var east := BASE + Vector2(16, 0)
	_check("浮航用水域提示宽度且不覆盖陆地区名", view.bench_label(east) != WorldView.bench_tag(east)
		and _label() == original and hud._level_name == "干涸河床")
	hud._water = water
	_check("上岸当帧恢复原标签，无旧宽度残留", _label() == original)

	game._layout_controls(Rect2(20, 4, 350, 180))
	var shifted_plate := hud.get_global_transform_with_canvas() * Rect2(hud.size.x - 60, 22, 56, 15)
	_check("非零安全区缩放后宽屏也会撞名，移到台内", shifted_plate.intersects(original)
		and not shifted_plate.intersects(_label()) and _label() == Rect2(251, 24, 38, 12))
	_tap(_label().get_center())
	_check("安全区偏移不会让制造页失去焦点", game._workshop.visible and game._workshop.tab == 1)
	game._workshop.hide()
	_resize(424)
	_check("去掉安全区后宽屏恢复原位", _label() == original)


func _run() -> void:
	var fixture := Simulation.new()
	fixture.setup(ConfigLoader.load_level_config(3, 38157))
	# 仍使用旧布局和原生四区，不伪造地名到访或历史通行上限。
	var west := {}
	for road in fixture.state.water.roads:
		if road.dir == Vector2i.LEFT:
			west = fixture.query({"kind": &"neighbor", "id": road.target})
			break
	_check("西邻可只读预览且仅在独立目录写入第四区合成槽", not west.is_empty()
		and SaveManager.is_test_directory() and SaveManager.save(fixture))
	var disk := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	screen.size = Vector2i(320, 192)
	root.add_child(screen)
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	screen.add_child(game)
	game.set_process(false)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	_check("启动进入选档", game._slots.visible and game._slots._rows[0].status == "ready")
	_tap(game._slots.slot_rect(1).get_center())
	_check("继续后为第 4 区原始出生点与基地", not game._slots.visible and game.sim.state.world_seed == 38157
		and game.sim.state.level_id == 4 and game.sim.state.robot.pos == Vector2(8.5, 28.5)
		and game.sim.query().facilities[0].position * WorldView.TILE == BASE and not game.sim.is_gate_active())
	if not failed:
		var before := game.sim.snapshot()
		_narrow()
		_wide()
		_check("显示和点击不推进模拟或改写存档", game.sim.snapshot() == before
			and FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) == disk)
	screen.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
