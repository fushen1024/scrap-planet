extends "res://tests/test_relocation_ui.gd"

## 隔离场景夹具：只预置经费、机位和两处出料，正向操作走正式触屏。
const A := Vector2(4.5, 28.5)
const B := Vector2(9.5, 29.5)


func _shot(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _frame()
	await RenderingServer.frame_post_draw
	var filename := "res://dist/sorting-ui-%s-%d.png" % [label, DisplayServer.window_get_size().x]
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _board() -> Dictionary:
	return sim.query({"kind": "sorting"})


func _line(source: String, index: int) -> Dictionary:
	for item in _board().lines:
		if item.source == source and item.index == index:
			return item
	return {}


func _button(x: int, y: int, finger := 0) -> void:
	_touch(game._hud.get_transform() * (game._workshop._origin() + Vector2(x, y)), finger)


func _pay() -> void:
	_touch(game._hud.get_transform() * game._hud.confirm_rect().get_center(), 2)


func _cancel() -> void:
	_touch(game._hud.get_transform() * game._hud.cancel_rect().get_center(), 3)
	await _frame()


func _blocked(action := "layout") -> bool:
	var original := sim.snapshot()
	var digest := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	var staging := SaveManager.path(SaveManager.TEMP)
	if not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(staging) != OK:
		return false
	if action == "layout":
		_pay()
	else:
		_button(250, 135)
	await _frame()
	DirAccess.remove_absolute(staging)
	return sim.snapshot() == original and digest == FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) \
			and game._workshop.visible and game._workshop.notice.contains("保存失败")


func _old_layout() -> void:
	var panel := game._workshop
	game._open_workshop(8)
	await _frame()
	var before := sim.snapshot()
	await _panel(82, 131)
	_touch(game.get_canvas_transform() * (A * WorldView.TILE))
	_pay()
	_check("连点未画出的建仓确认不扣材料", game._placing and sim.snapshot() == before)
	if failed:
		return
	await _frame()
	_check("旧建仓写盘失败保留原料与存档", await _blocked())
	await _panel(82, 131)
	await _ground(A)
	await _confirm()
	_check("建仓双指确认仅一座", sim.state.logistics.depots.size() == 1 and panel.tab == 8)
	before = sim.snapshot()
	_button(230, 131)
	_pay()
	_check("旧直送线未画出时双指不能支付", game._placing and sim.snapshot() == before)
	await _frame()
	_check("确认后无法落盘不留旧线、扣款或成功提示", await _blocked())
	await _panel(230, 131)
	await _confirm()
	_check("重试旧直送线一次扣足五币", panel.data.depots[0].connected and panel.data.coins == before.industry.coins - 5)
	await _panel(260, 74)
	await _ground(Vector2(13.5, 27.5))
	_check("已接仓迁址写盘失败保留原址、原线和原币", not game._pending_layout.is_empty() and await _blocked())
	game._open_workshop(0)
	await _frame()
	await _panel(43, 94)
	await _ground(Vector2(10.5, 32.5))
	_check("已接场同时迁线写盘失败保留原址和原币", not game._pending_layout.is_empty() and await _blocked())
	game._open_workshop(8)
	await _frame()
	await _panel(82, 131)
	await _ground(B)
	await _confirm()
	await _panel(102, 47)
	_check("可分别选两仓，旧直送不自动成为分拣", panel.data.depots.size() == 2 and panel.depot == 0
		and _board().get("lines") == [] and _fits())
	await _shot("logistics")


func _ports() -> void:
	var panel := game._workshop
	await _panel(45, 76)
	var port = panel.get("sorting")
	_check("现有物流页进入首区普口、首仓、金属", port != null and port.active and port.source == "normal"
		and port.index == 0 and port.id == "metal" and panel.data.sorting == _board() and _fits())
	if failed:
		return
	await _panel(43, 105)
	await _panel(155, 105)
	_check("优先、保留先作草稿", port.priority == 2 and port.keep == 1 and _board().lines.is_empty())
	var before := sim.snapshot()
	_button(250, 135)
	_pay()
	_check("分拣地图同帧不付未展示的五格线", game._placing and game._layout_kind == "sorting"
		and game._pending_layout.get("payload", {}).get("price") == 5 and sim.snapshot() == before)
	await _frame()
	var q: Dictionary = game._pending_layout.payload
	_check("完整真实路径、源仓与30步运输预览一致", q.path.size() == 6 and q.path[-1] == A
		and q.ticks == 30 and game._hud.refinery_path == q.path and game._world_view.layout_preview.path == q.path)
	await _shot("route")
	await _cancel()
	_check("地图取消回原分拣草稿，不付费", port.active and port.keep == 1 and port.priority == 2
		and sim.snapshot() == before and not game._placing and game._joystick.visible)
	await _panel(250, 135)
	_check("分拣线写盘失败不挂接、不收费", await _blocked() and port.active)
	await _panel(250, 135)
	await _confirm()
	var direct := _line("normal", 0)
	if direct.is_empty() or direct.priority != 2 or direct.keep != 1:
		print("首线 ", direct, " ", panel.notice, " ", port.priority, " ", port.keep)
	_check("分拣线正式接通，与原直送各自真实", not direct.is_empty() and direct.priority == 2 and direct.keep == 1
		and panel.data.depots[0].connected and sim.state.industry.coins == before.industry.coins - 5)
	if failed:
		return
	before = sim.snapshot()
	await _panel(250, 135)
	_check("已接线仅回看，无确认单", game._layout_kind == "sorting_view" and game._pending_layout.is_empty()
		and game._hud.refinery_path == direct.path)
	_pay()
	game.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await _frame()
	_check("回看返回保留端口且不重复扣币", port.active and sim.snapshot() == before and not game._placing)
	await _panel(150, 44)
	_check("第二仓沿用同源金属保留量", port.index == 1 and port.keep == 1)
	await _panel(250, 135)
	await _confirm()
	_check("普通场向第二仓优先发货", _line("normal", 1).get("priority") == 1 and _board().lines.size() == 2)
	await _panel(150, 44)
	await _panel(45, 44)
	await _panel(248, 44)
	_check("水域站、仓1、塑料可指定", port.source == "wet" and port.index == 0 and port.id == "plastic" and _fits())
	await _shot("wet")
	await _panel(250, 135)
	_check("水站口至首仓是独立的四格线路", game._pending_layout.get("payload", {}).get("price") == 4)
	await _confirm()
	_check("三条分拣线、两处箱体，分计费用", _board().lines.size() == 3 and _board().bins.size() == 2
		and sim.state.industry.coins == before.industry.coins - 9)
	await _panel(250, 105)
	await _panel(250, 135)
	_check("启停配置生效，未返费或重收", not _line("wet", 0).enabled and sim.state.industry.coins == before.industry.coins - 9)
	await _panel(250, 105)
	await _panel(250, 135)


func _shipment() -> void:
	var panel := game._workshop
	var port = panel.sorting
	var w := sim.state
	var start := w.materials.duplicate()
	w.water.station.output = {"plastic": 2}
	w.facilities.values()[0].output = {"metal": 8}
	game._process(1.0 / 30)
	await _frame()
	_check("同源分流：优先仓6、次仓1、留1；水站独运2；不自动入库", _line("normal", 1).packet == 6
		and _line("normal", 0).packet == 1 and _line("wet", 0).packet == 2 and _board().bins["0"].reserved == 3
		and w.facilities.values()[0].output.get("metal") == 1 and w.materials == start)
	await _shot("transit")
	await _panel(150, 135)
	_check("在途禁断线", port.pending.is_empty() and _board().lines.size() == 3)
	await _panel(284, 16)
	game._hud.dismiss_guide()
	for tick in 12:
		game._process(1.0 / 30)
	game._update_camera(true)
	await _shot("network")
	for tick in 18:
		game._process(1.0 / 30)
	game._open_workshop(8)
	await _frame()
	await _panel(45, 76)
	var bin: Dictionary = _board().bins["0"]
	_check("首仓两源入实箱，未加全局，不误计旧直送", bin.stock == {"metal": 1, "plastic": 2}
		and bin.used == 3 and bin.reserved == 0 and w.materials == start and _board().bins["1"].used == 6)
	await _shot("packed")
	_check("有货但远离时不提供可用的手提热区", not panel._buttons.any(func(item): return item.rect.has_point(Vector2(53, 135))))
	await _panel(53, 135)
	await _panel(150, 135)
	_check("远程不能提货，有库存不可断线", port.pending.is_empty() and w.materials == start)
	w.robot.pos = A
	game._refresh_workshop()
	await _frame()
	_check("靠仓陆地上才启用实际手提入口", panel._buttons.any(func(item): return item.rect.has_point(Vector2(53, 135))))
	await _panel(53, 135)
	_check("陆地靠仓整箱过目，不改库存", port.pending.get("action") == "collect" and w.materials == start)
	await _shot("collect")
	if failed:
		return
	await _panel(53, 135)
	_check("取消提货不清箱", _board().bins["0"].used == 3 and port.pending.is_empty())
	await _panel(53, 135)
	_check("提货写盘失败回滚实箱与库存", await _blocked("collect") and port.pending.is_empty())
	await _panel(53, 135)
	_button(250, 135)
	_button(250, 135, 2)
	await _frame()
	_check("双指手提整箱一次", _board().bins["0"].used == 0 and sim.state.material_count("metal") == start.metal + 1
		and sim.state.material_count("plastic") == start.plastic + 2 and port.pending.is_empty())
	await _shot("taken")
	await _panel(150, 135)
	_check("空线断开二次核对", port.pending.get("action") == "disconnect")
	await _shot("unlink")
	var cash := sim.state.industry.coins
	await _panel(250, 135)
	_check("断开一线不退币，另一来源和二仓完整", _board().lines.size() == 2
		and _board().bins["1"].used == 6 and sim.state.industry.coins == cash)
	var loaded := Simulation.new()
	_check("正常重开保留箱与世界账，不恢复草稿", SaveManager.load_into(loaded) and loaded.snapshot() == sim.snapshot())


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
	sim.state.add_materials({"metal": 40, "plastic": 28, "organic": 8})
	sim.state.industry.coins = 70
	_check("独立经费夹具安装浮航并保存", sim.submit({"type": "water_module", "payload": {"module": "float"}}).ok
		and game._save_game(false))
	game._hud.refresh(sim.query())
	game._update_camera(true)
	game._camera.force_update_scroll()
	await _frame()
	if not failed:
		await _old_layout()
	if not failed:
		await _ports()
	if not failed:
		await _shipment()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
