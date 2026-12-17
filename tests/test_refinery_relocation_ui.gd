extends "res://tests/test_relocation_ui.gd"

## AN · 合成造站物资。使用正式触摸、精炼设置和银行存档；不预置精炼结果。
const OLD := Vector2(12.5, 31.5)
const DEST := Vector2(3.5, 31.5)
const KIT := "factory_kit/3"


func _row() -> Dictionary:
	return sim.query({"kind": "refinery"})


func _move_button() -> bool:
	return game._workshop._buttons.any(func(button): return button.rect.has_point(Vector2(190, 135)))


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	var path := "res://dist/refinery-ui-an-%s-%d.png" % [label, DisplayServer.window_get_size().x]
	print("CAPTURE ", path, " ", root.get_texture().get_image().save_png(path))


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
	sim.state.robot.pos = Vector2(7.5, 29.5)
	game._hud.dismiss_guide()
	game._hud._banner_t = -1
	game._update_camera(true)
	game._camera.force_update_scroll()
	sim.state.industry.discovered["factory_kit"] = true
	sim.state.industry.products[KIT] = 1
	sim.state.add_materials({"plant_fiber": 3})
	var q := sim.query({"kind": "refinery_build_quote", "position": OLD, "kit": KIT})
	_check("用唯一套件建精炼站，没有仓、星币或备用套件", sim.submit({"type": "build_refinery", "payload": q}).ok
		and sim.state.industry.coins == 0 and sim.state.industry.products.is_empty() and game._save_game(false))
	if not failed:
		await _empty_box()
	if not failed:
		await _move_site()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _empty_box() -> void:
	game._open_refinery()
	await _frame()
	var panel := game._workshop
	_check("未接线页可迁址，不以有仓为前提", panel.refinery.active and _move_button() and _fits()
		and _row().get("move_reason") == &"ok")
	if failed:
		return
	await _panel(210, 105)
	_check("设置草稿未应用，暂禁迁址以免丢失", panel.refinery.enabled and not _row().enabled and not _move_button())
	await _panel(270, 105)
	_check("启用但尚无进料时可选址", _row().enabled and _move_button())
	sim.advance_to(1)
	await _panel(190, 135)
	_check("旧按钮遇新工单须复查，不进入一片无效的地图", not game._placing and not _move_button()
		and _row().input == 3 and panel.notice.contains("在制"))
	if failed:
		return
	await _panel(210, 105)
	await _panel(270, 105)
	_check("关机仍有预留，禁止迁址", not _row().enabled and not _move_button() and _row().input == 3)
	await _photo("held")
	await _panel(210, 105)
	await _panel(270, 105)
	sim.advance_to(90)
	game._refresh_workshop()
	await _frame()
	_check("加工结束但箱未领不迁址", _row().output == 3 and not _move_button())
	await _panel(52, 135)
	_check("手领后入口恢复，三树脂实收", _row().output == 0 and _move_button() and _fits()
		and sim.state.material_count("bio_resin") == 3)
	await _photo("ready")


func _move_site() -> void:
	var panel := game._workshop
	var before := sim.snapshot()
	var quote := sim.query({"kind": "refinery_move_quote", "position": DEST})
	await _panel(190, 135)
	await _ground(OLD)
	_check("原址红色提示不能提交", game._placing and game._pending_layout.is_empty() and game._hud.layout_warning)
	_touch(game.get_canvas_transform() * (DEST * WorldView.TILE))
	_touch(game._hud.get_transform() * game._hud.confirm_rect().get_center(), 1)
	_check("未绘制确认不受理第二触点", game._placing and before == sim.snapshot())
	await _frame()
	_check("新址绿框与正式报价相符，说明免费和接线另付", not quote.is_empty() and game._hud.layout_confirm_drawn
		and game._hud.layout_confirm.contains("免费") and game._hud.layout_detail.contains("另")
		and game._pending_layout.get("payload") == quote and game._world_view.layout_preview.position == DEST)
	if failed:
		return
	await _photo("preview")
	_touch(game._hud.get_transform() * game._hud.cancel_rect().get_center())
	await _frame()
	_check("取消回站页，不扣不动", not game._placing and panel.refinery.active and before == sim.snapshot())
	if failed:
		print("取消时焦点/暂停/待恢复/选址：", game._has_focus, "/", game._app_paused,
			"/", game._live_sleep_pending, "/", game._placing)
		return
	var digest := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	for fault in [true, false]:
		await _panel(190, 135)
		await _ground(DEST)
		var temp := SaveManager.path(SaveManager.TEMP)
		if fault and (not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(temp) != OK):
			_check("可在隔离槽内模拟失败", false)
			return
		await _confirm()
		if fault:
			DirAccess.remove_absolute(temp)
			_check("落盘失败回滚原址、原库存和原存档字节", panel.notice.contains("保存失败")
				and sim.snapshot() == before and digest == FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)))
	_check("双触只迁一次，保留品质和开关，不改库存", _row().position == DEST and _row().kit == KIT
		and _row().enabled and sim.snapshot().industry == before.industry and sim.snapshot().materials == before.materials
		and panel.notice.contains("已迁") and _fits())
	await _photo("done")
	var loaded := Simulation.new()
	_check("新址同槽重开，旧单不能复用", SaveManager.load_into(loaded) and loaded.snapshot() == sim.snapshot()
		and loaded.query().refinery.port == DEST + Vector2.DOWN
		and not loaded.submit({"type": "move_refinery", "payload": quote}).ok)
