extends "res://tests/test_auxiliary_ui.gd"

## Y · 复用正式场景触控和故障注入。图形模式传入 -- --capture 留图。
func _shot(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _frame()
	await RenderingServer.frame_post_draw
	var file := "res://dist/field-station-ui-%s-%d.png" % [label, DisplayServer.window_get_size().x]
	DirAccess.make_dir_recursive_absolute("res://dist")
	if root.get_texture().get_image().save_png(file) != OK:
		push_error("保存截图失败 " + file)


func _station() -> Dictionary:
	return sim.query({"kind": "field_station"})


func _active() -> bool:
	return game._workshop.visible and game._workshop.field_station.active


func _offer() -> Dictionary:
	var bounds := Rect2(Vector2(28, 67), game._hud.size - Vector2(56, 112))
	for x in [12, 13, 14, 4, 11, 10, 9, 8, 7, 6, 5, 3]:
		for y in [28, 29, 30, 31, 32, 27, 33, 26]:
			var p := Vector2(x + 0.5, y + 0.5)
			var port := p + Vector2.DOWN
			if not bounds.has_point(game._ui_point(game.get_canvas_transform() * (p * WorldView.TILE))):
				continue
			if port.distance_to(sim.query().facilities[0].position) <= 2 or port.distance_to(WorldState.Water.SHORE) <= 2:
				continue
			var q := sim.query({"kind": "field_station_quote", "request": {"action": "build", "position": p}})
			if not q.is_empty():
				return q
	return {}


func _construct(offer: Dictionary) -> void:
	var spot: Vector2 = offer.position
	var original := sim.snapshot()
	var hud := game._hud
	_hud(hud.workshop_rect())
	await _frame()
	_check("回收主页按钮无遮挡", game._workshop.visible and game._workshop.tab == 0 and _fits())
	await _shot("entry")
	await _panel(261, 70)
	_check("回收页可进野外集运站", _active() and _fits() and not _station().installed)
	if failed:
		return
	await _shot("empty")
	await _panel(246, 133)
	_check("开启地图选址", game._placing and game._layout_kind == "field_station" and game._pending_layout.is_empty())
	await _ground(sim.state.robot.pos)
	_check("占地冲突无报价", hud.layout_warning and game._pending_layout.is_empty())
	_touch(game.get_canvas_transform() * (spot * WorldView.TILE))
	_hud(hud.confirm_rect(), 1)
	_check("同帧连触不能跳过路线预览", sim.snapshot() == original and game._placing)
	await _frame()
	_check("预览展示实际专线和合计费用", game._pending_layout.get("payload") == offer
		and game._world_view.layout_preview.get("path") == offer.path and hud.layout_confirm_drawn
		and offer.price == 20 + offer.cells and offer.path.size() == offer.cells + 1)
	if failed:
		print("候选 ", spot, " 报价 ", offer, " 实际 ", game._pending_layout)
		return
	await _shot("preview")
	_hud(hud.cancel_rect())
	await _frame()
	_check("取消预览回站页，资金未动", _active() and not game._placing and sim.snapshot() == original)
	for fault in [true, false]:
		await _panel(246, 133)
		await _ground(spot)
		if fault:
			_check("建站保存失败回滚扣款和站点", await _blocked() and not _station().installed)
		else:
			await _confirm()
	_check("双指确认只扣一次，主场仍唯一", _active() and _fits() and _station().installed
		and _station().position == spot and _station().coins == 80 - offer.price and sim.query().facilities.size() == 1)
	if failed:
		print(game._workshop.notice, " ", _station())
		return
	var built := sim.snapshot()
	await _panel(56, 133)
	_check("远离站口不可隔空交货", not _station().within_range and built == sim.snapshot())
	await _panel(285, 16)


func _dispatch(spot: Vector2) -> void:
	await _locate(spot + Vector2.DOWN)
	var before := sim.snapshot()
	var hud := game._hud
	_check("站口有独立卸货入口", _station().within_range and hud._can_unload and not hud._near_facility)
	await _shot("near")
	_hud(hud.button_rect())
	await _frame()
	_check("卸货入口先打开集运站，无暗扣", _active() and _fits() and before == sim.snapshot())
	if failed:
		return
	await _shot("unload")
	await _panel(155, 133)
	_check("手动暂停，站点仍存在", _active() and not _station().enabled and _fits())
	await _panel(155, 133)
	_check("恢复派送", _station().enabled)
	_check("交货存盘失败原货仍在", await _blocked(56) and sim.snapshot() == before)
	_tap(56, 133)
	_tap(56, 133, 1)
	await _frame()
	_check("交货仅一次，先入站，主场未到账", sim.state.cargo.is_empty() and _station().used == 12
		and _station().count == 0 and sim.query().processing.input == 0)
	if failed:
		return
	var saved := Simulation.new()
	_check("从独立槽位重开仍有待发货", SaveManager.load_into(saved) and saved.snapshot() == sim.snapshot())
	var ticks: int = _station().ticks
	var middle := 1 + floori(ticks * 0.5)
	sim.advance_to(middle)
	game._workshop.notice = ""
	game._refresh_workshop()
	await _frame()
	var row := _station()
	_check("首包实际在途，次包留站，面板同步", row.count == 6 and row.used == 6
		and row.remaining == ticks + 1 - middle and game._workshop.data.field_station.remaining == row.remaining and _fits())
	await _shot("transit")
	var in_flight := sim.snapshot()
	await _panel(254, 133)
	_check("有货不可拆", game._workshop.field_station.pending.is_empty() and sim.snapshot() == in_flight)
	await _panel(285, 16)
	await _locate(Vector2(7.5, 29.5))
	game._world_view.queue_redraw()
	await _frame()
	_check("地图沿真实专线显示货包", sim.query().field_station.path == row.path and sim.query().field_station.count == 6)
	await _shot("map")
	sim.advance_to(1 + ticks * 2)
	game._open_field_station()
	await _frame()
	_check("两包送达站点清空", _active() and _station().count == 0 and _station().used == 0 and _fits())
	if failed:
		return
	var empty := sim.snapshot()
	_tap(254, 133)
	_tap(254, 133, 1)
	await _frame()
	_check("空站双触仅进入二次核对", not game._workshop.field_station.pending.is_empty() and sim.snapshot() == empty and _fits())
	await _shot("remove")
	await _panel(75, 133)
	_check("取消拆除保留专线", game._workshop.field_station.pending.is_empty() and sim.snapshot() == empty)
	await _panel(254, 133)
	await _panel(230, 133)
	_check("确认拆除无退款且地图同步清除", not _station().installed and _station().coins == row.coins
		and sim.query().get("field_station", {}).is_empty() and _fits())
	_check("重开后站点不会再现", SaveManager.load_into(saved) and saved.snapshot() == sim.snapshot())


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	var opened := SaveManager.start_slot(1, "new", 38157)
	game._start_session(opened.simulation)
	game._audio_enabled = false
	game._vibration_enabled = false
	sim = game.sim
	game._hud.dismiss_guide()
	game._hud._banner_t = -1
	await _frame()
	sim.state.industry.coins = 80
	sim.state.add_cargo("crushed_can", 12)
	await _locate(Vector2(7.5, 29.5))
	var offer := _offer()
	_check("隔离货舱有真实可建地块", not offer.is_empty() and sim.state.used_capacity() == 12 and game._save_game(false))
	if not failed:
		await _construct(offer)
	if not failed:
		await _dispatch(offer.position)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
