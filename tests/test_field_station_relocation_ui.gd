extends "res://tests/test_field_station_ui.gd"

## AF · 使用正式触屏入口。只在隔离测试槽预置资金和起始空站。
func _run() -> void:
	if not SaveManager.is_test_directory():
		quit(1)
		return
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
	var q := sim.query({"kind": "field_station_quote", "request": {"action": "build", "position": Vector2(12.5, 31.5)}})
	_check("测试槽建立现场集运站", not q.is_empty() and sim.submit({"type": "field_station", "payload": q}).ok)
	if not failed:
		await _relocate()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _visible_site() -> Vector2:
	var bounds := Rect2(Vector2(26, 62), game._hud.size - Vector2(52, 105))
	for x in [4, 5, 6, 7, 3, 8, 9, 12, 13, 14, 11, 10]:
		for y in [31, 30, 29, 28, 27, 32, 33, 26]:
			var p := Vector2(x + 0.5, y + 0.5)
			if not bounds.has_point(game._ui_point(game.get_canvas_transform() * (p * WorldView.TILE))):
				continue
			if p.distance_to(_station().position) > 5.0 and WorldView.Sites.validate_field(sim.state, sim.map, p):
				return p
	return Vector2.INF


func _relocate() -> void:
	await _locate(Vector2(7.5, 29.5))
	var hud := game._hud
	var target := _visible_site()
	_check("镜头内存在非重叠合法目标", target.is_finite() and game._save_game(false))
	if failed:
		return
	_hud(hud.workshop_rect())
	await _frame()
	await _panel(261, 70)
	_check("触屏由回收页进入集运站，所有按钮不重叠", _active() and _fits() and _station().installed)
	await _panel(155, 133)
	_check("迁址前停发", not _station().enabled and _fits())
	var original := sim.snapshot()
	var old := _station()
	await _shot("af-ready")
	await _panel(202, 133)
	_check("空站可点迁址，不打开拆除确认", game._placing and game._layout_kind == "field_station"
		and game._pending_layout.is_empty() and hud.layout_prompt.contains("迁址"))
	if failed:
		return
	await _ground(sim.state.robot.pos)
	_check("已占用地块禁止支付", hud.layout_warning and game._pending_layout.is_empty())
	_touch(game.get_canvas_transform() * (target * WorldView.TILE))
	_hud(hud.confirm_rect(), 1)
	_check("未绘制的同帧报价绝不付款", game._placing and sim.snapshot() == original)
	await _frame()
	var offer: Dictionary = game._pending_layout.get("payload", {})
	_check("显示新线、全程费用与不退款说明", offer.get("action") == "move" and offer.price == offer.cells
		and hud.layout_confirm_drawn and hud.layout_detail.contains("不退") and hud.layout_confirm.contains(str(offer.price))
		and game._world_view.layout_preview.path == offer.path and offer.position == target)
	if failed:
		return
	await _shot("af-preview")
	_hud(hud.cancel_rect())
	await _frame()
	_check("取消直接返回站页，原线和资金不变", _active() and _fits() and sim.snapshot() == original)
	await _panel(202, 133)
	await _ground(target)
	_check("写盘失败回滚位置、费用和旧档", await _blocked() and sim.snapshot() == original)
	await _panel(202, 133)
	await _ground(target)
	await _confirm()
	var moved := _station()
	_check("双触只支付一次、保持停发、地图与面板一致", _active() and _fits() and not moved.enabled
		and moved.coins == old.coins - offer.price and moved.position == target and sim.query().field_station.path == offer.path)
	_check("收到迁址回执", game._workshop.notice.contains("已迁"))
	var saved := Simulation.new()
	_check("隔离档重开一致", SaveManager.load_into(saved) and saved.snapshot() == sim.snapshot())
	await _shot("af-done")
	if failed:
		return
	await _panel(285, 16)
	await _locate(moved.port)
	sim.state.add_cargo("crushed_can", 6)
	game._open_field_station()
	await _frame()
	await _panel(56, 133)
	_check("新址收货，暂停状态下货物留站", _station().used == 6 and sim.state.cargo.is_empty())
	await _panel(202, 133)
	_check("有货时不能开迁址预览", not game._placing and _active() and _fits())
	await _panel(155, 133)
	sim.advance_to(sim.state.tick + 1)
	game._refresh_workshop()
	await _frame()
	await _panel(202, 133)
	_check("在途时也不能开迁址预览", _station().count == 6 and not game._placing and _active() and _fits())
