extends "res://tests/test_relocation_ui.gd"

## 隔离的多品质套件和普通货夹具；建造、交料、收取都走实际触屏。
const KIT := "factory_kit/3"


func _shot(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _frame()
	await RenderingServer.frame_post_draw
	var filename := "res://dist/auxiliary-ui-%s-%d.png" % [label, DisplayServer.window_get_size().x]
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _station() -> Dictionary:
	return sim.query({"kind": "auxiliary"})


func _hud(box: Rect2, finger := 0) -> void:
	_touch(game._hud.get_transform() * box.get_center(), finger)


func _tap(x: int, y: int, finger := 0) -> void:
	_touch(game._hud.get_transform() * (game._workshop._origin() + Vector2(x, y)), finger)


func _active() -> bool:
	return game._workshop.visible and game._workshop.get("auxiliary") != null and game._workshop.get("auxiliary").active


func _entry() -> void:
	var panel := game._workshop
	_hud(game._hud.workshop_rect())
	await _frame()
	_check("回收页仍默认普通处理场", panel.visible and panel.tab == 0 and not _active() and _fits())
	await _shot("entry")
	await _panel(262, 46)
	_check("回收页可进入独立辅助台，旧主场和水域站不改", _active() and _fits())
	if failed:
		return
	await _panel(250, 135)
	_check("缺件无选址", _active() and not game._placing)
	await _shot("empty")
	await _panel(45, 167)
	_check("返回保留原回收页", not _active() and panel.visible and panel.tab == 0)
	await _panel(174, 94)
	_check("水域装备旧入口保持", panel.tab == 9)
	await _panel(23, 16)
	await _panel(43, 94)
	_check("旧迁址入口仍指主场", game._layout_kind == "move_facility")
	_hud(game._hud.cancel_rect())
	await _frame()

func _spot() -> Vector2:
	# 场景视口内且真实可建；卸货口不与主场、水站的触控距离重合。
	var visible := Rect2(Vector2(28, 67), game._hud.size - Vector2(56, 112))
	for x in [4, 12, 13, 14, 11, 10, 9, 8, 7, 6, 5, 3]:
		for y in [28, 29, 30, 31, 32, 27, 33, 26]:
			var p := Vector2(x + 0.5, y + 0.5)
			var port := p + Vector2.DOWN
			if not visible.has_point(game._ui_point(game.get_canvas_transform() * (p * WorldView.TILE))):
				continue
			if port.distance_to(sim.query().facilities[0].position) <= 2 or port.distance_to(WorldState.Water.SHORE) <= 2:
				continue
			if WorldView.Sites.validate_auxiliary(sim.state, sim.map, p):
				return p
	return Vector2.INF


func _locate(pos: Vector2) -> void:
	sim.state.robot.pos = pos
	game._hud.refresh(sim.query())
	game._update_camera(true)
	game._camera.force_update_scroll()
	await _frame()


func _blocked(x: int = -1) -> bool:
	var original := sim.snapshot()
	var digest := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	var staging := SaveManager.path(SaveManager.TEMP)
	if not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(staging) != OK:
		return false
	if x < 0:
		_hud(game._hud.confirm_rect())
	else:
		_tap(x, 135)
	await _frame()
	DirAccess.remove_absolute(staging)
	return sim.snapshot() == original and digest == FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) \
			and _active() and game._workshop.notice.contains("保存失败")


func _build_aux(spot: Vector2) -> void:
	var panel := game._workshop
	sim.state.industry.discovered["factory_kit"] = true
	sim.state.industry.products = {"factory_kit/0": 1, KIT: 2}
	sim.state.add_cargo("crushed_can", 5)
	_check("双品质与货舱夹具可独立存盘", game._save_game(false))
	var origin := sim.snapshot()
	_hud(game._hud.workshop_rect())
	await _frame()
	await _panel(262, 46)
	await _panel(38 + 59 * 3, 99)
	_check("明确选择史诗套件，选料未收费", _active() and panel.get("auxiliary").grade == 3 and _fits()
		and panel.data.get("auxiliary", {}) == _station() and sim.snapshot() == origin)
	if failed:
		return
	await _shot("kit")
	await _panel(250, 135)
	await _ground(sim.state.robot.pos)
	_check("重叠机身不可建", game._placing and game._hud.layout_warning and game._pending_layout.is_empty())
	await _shot("invalid")
	_touch(game.get_canvas_transform() * (spot * WorldView.TILE))
	_hud(game._hud.confirm_rect(), 1)
	_check("未画确认时同帧不扣件", sim.snapshot() == origin and game._placing)
	await _frame()
	var quote := sim.query({"kind": "auxiliary_quote", "request": {"action": "build", "position": spot, "kit": KIT}})
	_check("实际地块、等级和报价一致", not quote.is_empty() and game._pending_layout.get("payload") == quote
		and game._world_view.layout_preview.get("position") == spot and game._hud.layout_confirm_drawn)
	if failed:
		print(spot, " ", quote, " ", game._pending_layout)
		return
	await _shot("preview")
	_hud(game._hud.cancel_rect())
	await _frame()
	_check("取消保留套件和原档，回原页", sim.snapshot() == origin and _active() and not game._placing and game._joystick.visible)
	await _panel(38 + 59 * 3, 99)
	await _panel(250, 135)
	await _ground(spot)
	game.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await _frame()
	_check("系统返回也撤销预览", _active() and game._pending_layout.is_empty() and sim.snapshot() == origin)
	for fault in [true, false]:
		await _panel(38 + 59 * 3, 99)
		await _panel(250, 135)
		await _ground(spot)
		if fault:
			_check("建造保存失败不扣件、不挂虚拟站", await _blocked() and not _station().installed)
		else:
			await _confirm()
	_check("双指建成只扣一件史诗，原主厂和钱未动", _active() and _station().get("installed", false)
		and _station().position == spot and _station().kit == KIT and sim.state.industry.products == {"factory_kit/0": 1, KIT: 1}
		and sim.snapshot().facilities == origin.facilities and sim.state.industry.coins == origin.industry.coins)
	if failed:
		print(panel.notice, " ", _station())
		return
	await _shot("far")
	_check("辅助台不产生第二主场或自动接线", sim.query().facilities.size() == 1 and sim.query().auxiliary.port == spot + Vector2.DOWN
		and panel.data.depots.is_empty() and _fits())
	var built := sim.snapshot()
	await _panel(80, 135)
	await _panel(230, 135)
	_check("远程台页不产生扣货与取料", built == sim.snapshot() and not _station().within_range)
	await _panel(285, 16)
	await _locate(spot + Vector2(-2, 1))
	await _shot("world")
	_touch(game.get_canvas_transform() * (spot * WorldView.TILE - Vector2(0, 8)))
	await _frame()
	_check("点地图实物直达辅助页", _active())
	await _panel(285, 16)


func _toggle_grid() -> void:
	await _panel(45, 167)
	await _panel(254, 167)
	await _panel(252, 45)
	await _panel(45, 167)
	await _panel(262, 46)


func _operate(spot: Vector2) -> void:
	var panel := game._workshop
	await _locate(spot + Vector2.DOWN)
	var start := sim.snapshot()
	_check("真实出入口有手动权限，不变为造机主基地", _station().within_range
		and not game._hud._near_facility and game._hud._can_unload)
	await _shot("near")
	_hud(game._hud.button_rect())
	await _frame()
	_check("靠台卸货键仅打开操作页，未暗扣", _active() and start == sim.snapshot() and _fits())
	if failed:
		return
	await _shot("unload")
	# 按下一帧前刚多拾到一罐，不能让上一帧绘出的报价把新货一起吞掉。
	sim.state.add_cargo("crushed_can", 1)
	await _panel(80, 135)
	_check("已画出的交货单失效不扣新货", sim.state.cargo.crushed_can == 6 and _station().input == 0
		and panel.notice.contains("变化"))
	sim.state.take_cargo("crushed_can", 1)
	game._refresh_workshop()
	await _frame()
	_check("交货存盘失败整批回滚", await _blocked(80))
	_tap(80, 135)
	_tap(80, 135, 2)
	await _frame()
	_check("交普通货到独立入料仓，主场和湿站没收到", sim.state.cargo.is_empty() and _station().input == 5
		and sim.query().processing.input == 0 and sim.state.water.station.input.is_empty() and panel.notice.contains("辅助台"))
	if failed:
		return
	for i in 28:
		game._process(1.0 / 30)
	await _frame()
	_check("工作时显示真实剩余步，未进全局", panel.data.auxiliary.remaining == 32
		and panel.data.auxiliary.used == 0 and sim.state.material_count("metal") == 0)
	await _shot("running")
	await _toggle_grid()
	for i in 12:
		game._process(1.0 / 30)
	await _frame()
	_check("关闭供电时进度不动，面板据实显示", _active() and _station().remaining == 32
		and panel.data.power.efficiency == 0 and panel.data.power.auxiliary_lines == 1
		and panel.get("auxiliary")._status(panel.data.auxiliary, panel.data.power).contains("停电"))
	await _shot("blackout")
	await _toggle_grid()
	for i in 32:
		game._process(1.0 / 30)
	await _frame()
	_check("满电60步出料只入辅助箱，无自动转运", _station().output == {"metal": 5} and _station().used == 5
		and sim.query().processing.used == 0 and sim.state.material_count("metal") == 0)
	await _shot("ready")
	await _panel(284, 16)
	await _locate(Vector2(7.5, 29.5))
	_hud(game._hud.workshop_rect())
	await _frame()
	await _panel(262, 46)
	await _panel(230, 135)
	_check("出料有货时远离台口仍不可取", _active() and _station().collect_quote.is_empty()
		and _station().used == 5 and sim.state.material_count("metal") == 0)
	await _shot("remote")
	await _panel(284, 16)
	await _locate(spot + Vector2.DOWN)
	_touch(game.get_canvas_transform() * (spot * WorldView.TILE - Vector2(0, 29)))
	await _frame()
	_check("铭牌也能点回实台，靠近才有取料报价", _active() and not _station().collect_quote.is_empty())
	if failed:
		return
	_check("取货存盘失败保留实箱", await _blocked(230))
	_tap(230, 135)
	_tap(230, 135, 2)
	await _frame()
	_check("双触收取仅入账一次，清除失败提示", sim.state.material_count("metal") == 5 and _station().used == 0
		and panel.notice.contains("5") and not panel.notice.contains("失败"))
	await _shot("collected")
	var loaded := Simulation.new()
	_check("重开保留选定机位和已收状态", SaveManager.load_into(loaded) and loaded.snapshot() == sim.snapshot()
		and loaded.query({"kind":"auxiliary"}).position == spot and loaded.query().facilities.size() == 1)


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
	await _locate(Vector2(7.5, 29.5))
	var spot := _spot()
	print("候选地块：", spot)
	_check("可见合法真实地块", spot.is_finite())
	await _entry()
	if not failed:
		await _build_aux(spot)
	if not failed:
		await _operate(spot)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
