extends "res://tests/test_android.gd"

## 用真实首区和相机边界复现遮挡。预置潜航能力和位置，触控与移动走正式输入。
const W := preload("res://systems/world/waterways.gd")
var stick: TouchJoystick


func _frame() -> void:
	await process_frame
	await process_frame


func _shot(label: String) -> void:
	var args := OS.get_cmdline_user_args()
	if DisplayServer.get_name() == "headless" or not args.has("--capture"):
		return
	await RenderingServer.frame_post_draw
	var path := "res://dist/%s-stick-%s-%d.png" % ["old" if args.has("old") else "new", label, DisplayServer.window_get_size().x]
	print("CAPTURE ", path, " ", root.get_texture().get_image().save_png(path))


func _drawn() -> Vector2:
	if stick.has_method("display_center"):
		return stick.call("display_center")
	return stick._center if stick._active else stick.idle_center()


func _clear() -> bool:
	var canvas := game._world_view.get_global_transform_with_canvas()
	var robot := canvas * Rect2(game.sim.state.robot.pos * 16.0 - Vector2(12, 12), Vector2(24, 24))
	var transform := stick.get_global_transform_with_canvas()
	var base := transform * Rect2(_drawn() - Vector2(18, 18), Vector2(36, 36))
	var thumb := transform * Rect2(_drawn() + stick._thumb_offset - Vector2(8, 8), Vector2(16, 16))
	var safe := transform * Rect2(Vector2.ZERO, stick.size)
	return not base.intersects(robot) and not thumb.intersects(robot) and safe.grow(0.01).encloses(base) \
		and safe.grow(0.01).encloses(thumb)


func _place(at: Vector2) -> void:
	game.sim.state.robot.pos = at
	game._hud.refresh(game.sim.query({"kind": "collection"}))
	game._update_camera(true)
	game._camera.force_update_scroll()
	await _frame()


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	root.add_child(game)
	game.set_process(false)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	game._audio_enabled = false
	game._vibration_enabled = false
	game._hud.dismiss_guide()
	game._hud._banner_t = -1
	stick = game._joystick
	var w := game.sim.state
	w.water.equipment = W.DEEP
	_check("邻岸可预览，不需写入历史通行编号", not game.sim.query({"kind": &"neighbor",
		"id": 2, "render_only": true, "page_terrain": true}).is_empty())
	var normal := stick.idle_center()
	await _frame()
	_check("开局仍用原来的左下角", _drawn() == normal and _clear())
	await _shot("home")
	var edge := Vector2(-46.5, 62.5)
	print("WATER ", w.world_seed, " ", w.water.form(edge), " ", w.water.can_stand(game.sim.map, edge, 0.4))
	await _place(edge)
	var dive := game.sim.submit({"type": &"water_layer", "payload": {"diving": true}})
	game._dispatch_events(dive.events)
	game.sim.advance_to(w.tick + 13)
	await _frame()
	var snapshot := game.sim.snapshot()
	var pos := game._world_view.get_global_transform_with_canvas() * (edge * 16.0)
	print("EDGE robot=", pos, " idle=", normal, " drawn=", _drawn())
	_check("主动下潜的西南测试点与原底座重叠", dive.ok and w.water.form(edge) == W.DEEP
		and w.water.can_stand(game.sim.map, edge, 0.4) and pos.distance_to(normal) < 18)
	_check("停船时让出完整角色范围", _clear() and _drawn() != normal and stick.accepts_press(_drawn()))
	await _shot("idle")
	var moved := _drawn()
	if DisplayServer.get_name() != "headless" and OS.get_cmdline_user_args().has("--capture"):
		stick.hide()
		await _frame()
		await _shot("reference")
		stick.show()
		await _frame()
	_touch(moved, 1)
	_drag(moved + Vector2(0, -6), 1)
	await _frame()
	_check("在新显示位置轻推保持半速", stick._active and _drawn() == moved
		and game.sim._move_input.is_equal_approx(Vector2.UP * 0.5) and _clear())
	_touch(moved, 1, false)
	_touch(normal, 2)
	_drag(normal + Vector2(6, 0), 2)
	await _frame()
	_check("原位盲按仍以手指为圆心，图案不遮挡", stick._center == normal and _clear()
		and game.sim._move_input == Vector2.RIGHT * 0.5)
	await _shot("held")
	_touch(moved, 3)
	_drag(moved + Vector2(0, 12), 3)
	_touch(moved, 3, false)
	_check("第二指不改变半推", stick._touch_index == 2 and game.sim._move_input == Vector2.RIGHT * 0.5)
	_drag(normal + Vector2(21, 0), 2)
	await _frame()
	_check("满推时摇杆帽也不压住潜航艇", _clear() and game.sim._move_input == Vector2.RIGHT)
	_touch(normal, 2, false, true)
	await _frame()
	_check("系统取消后没有残留移动或模拟变化", not stick._active and game.sim._move_input == Vector2.ZERO
		and game.sim.snapshot() == snapshot and _clear())
	await _place(Vector2(-45.5, 61.5))
	_check("历史海图南端也无遮挡", _clear())
	await _place(edge)
	game._layout_controls(Rect2(12, stick.size.y - 186, 280, 168))
	await _frame()
	_check("安全区平移缩放后仍避开角色", _clear() and stick.scale == Vector2.ONE * 0.875)
	var anchor := stick.get_transform() * stick.idle_center()
	_touch(anchor, 4)
	_drag(anchor + Vector2(5.25, 0), 4)
	await _frame()
	_check("缩放后盲按半速且避让", _clear() and game.sim._move_input.is_equal_approx(Vector2.RIGHT * 0.5))
	await _shot("inset")
	game._on_viewport_resized()
	await _frame()
	_check("布局恢复后释放持有手指", not stick._active and game.sim._move_input == Vector2.ZERO and _clear())
	_touch(normal, 5)
	_drag(normal + Vector2(6, 0), 5)
	game.sim.advance_to(w.tick + 5)
	game._update_camera(true)
	game._camera.force_update_scroll()
	await _frame()
	_check("避让时真实推进模拟仍向右移动", w.robot.pos.x > edge.x and is_equal_approx(w.robot.pos.y, edge.y)
		and game.sim._move_input == Vector2.RIGHT * 0.5 and _clear())
	await _place(edge)
	await _place(Vector2(-44.125, 62.5))
	_check("刚离开重叠区仍保持避让", _drawn() == moved and _clear())
	await _place(Vector2(-43.5, 62.5))
	_check("留足间距后回位", _drawn() == normal and _clear())
	await _place(Vector2(-44.125, 62.5))
	_check("折返经过同一位置不反复跳动", _drawn() == normal and _clear())
	await _place(Vector2(-40.5, 55.5))
	_check("移镜后恢复原图位，拖动锚点和速度不变", _drawn() == normal and stick._center == normal
		and game.sim._move_input == Vector2.RIGHT * 0.5 and _clear())
	await _place(edge)
	_check("按住返回角落仍然避让", _clear() and stick._center == normal and game.sim._move_input == Vector2.RIGHT * 0.5)
	_touch(game._hud.workshop_rect().get_center(), 6)
	await _frame()
	_check("第二指打开工坊立即停步", game._workshop.visible and not stick._active and game.sim._move_input == Vector2.ZERO)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
