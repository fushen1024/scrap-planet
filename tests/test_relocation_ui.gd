extends SceneTree

## 用正式场景与触摸入口检查迁址流程；合成存档，图形模式加 -- --capture 留图。
var game: GameRoot
var sim: Simulation
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	print("  [PASS] " if ok else "  [FAIL] ", label)
	if ok:
		passed += 1
	else:
		failed += 1


func _frame() -> void:
	await process_frame
	await process_frame


func _touch(pos: Vector2, finger := 0) -> void:
	var event := InputEventScreenTouch.new()
	event.index = finger
	event.position = pos
	event.pressed = true
	game._input(event)
	event.pressed = false
	game._input(event)


func _panel(x: float, y: float) -> void:
	_touch(game._hud.get_transform() * (game._workshop._origin() + Vector2(x, y)))
	await _frame()


func _shot(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	var folder := "res://dist"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-dir=res://dist/") and not ".." in arg:
			folder = arg.trim_prefix("--output-dir=")
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(folder)
	var name := "move-%dx%d-%s.png" % [frame.get_width(), frame.get_height(), label]
	if frame.save_png(folder.path_join(name)) != OK:
		push_error("无法保存：" + name)


func _ground(cell: Vector2) -> void:
	_touch(game.get_canvas_transform() * (cell * WorldView.TILE))
	await _frame()


func _confirm() -> void:
	var button := game._hud.get_transform() * game._hud.confirm_rect().get_center()
	_touch(button)
	_touch(button, 1)
	await _frame()


func _fits() -> bool:
	var panel := game._workshop
	var controls: Array = panel._buttons
	for i in controls.size():
		var rect: Rect2 = controls[i].rect
		if not Rect2(Vector2.ZERO, panel.size).encloses(Rect2(rect.position + panel._origin(), rect.size)):
			return false
		for j in i:
			if rect.intersects(controls[j].rect):
				return false
	return not controls.is_empty()


func _exercise() -> void:
	var panel := game._workshop
	var hud := game._hud
	_touch(hud.get_transform() * hud.workshop_rect().get_center())
	await _frame()
	_check("从工坊进入普通回收页", panel.visible and panel.tab == 0)
	await _shot("recycle")
	await _panel(43, 94)
	_check("普通场迁址进入地图，先选点再确认", game._placing and game._layout_kind == "move_facility"
		and game._pending_layout.is_empty() and hud.layout_confirm.is_empty() and "处理场" in hud.layout_prompt)
	if failed:
		return
	var site := Vector2(10.5, 32.5)
	var old := sim.snapshot()
	await _ground(site)
	_check("未接线的处理场免费，预览不产生费用", game._pending_layout.get("type") == "move_facility"
		and game._pending_layout.payload.price == 0 and "免费" in hud.layout_prompt and sim.snapshot() == old)
	game.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	_check("系统返回清除处理场预览", not game._placing and game._world_view.layout_preview.is_empty()
		and game._pending_layout.is_empty() and sim.snapshot() == old)
	var first := Vector2(4.5, 28.5)
	var second := Vector2(13.5, 28.5)
	var free_site := Vector2(15.5, 30.5)
	var paid_site := Vector2(13.5, 27.5)
	for pos in [first, second]:
		sim.submit({"type": "depot", "payload": {"position": pos}})
	sim.submit({"type": "connect_depot", "payload": sim.query({"kind": "route", "index": 0})})
	game._open_workshop()
	await _frame()
	await _panel(192, 16)
	await _panel(147, 16)
	await _panel(287, 47)
	_check("从自动进入物流并选第二仓", panel.tab == 8 and panel.depot == 1 and _fits())
	if failed:
		return
	await _shot("depot")
	await _panel(260, 74)
	_check("迁移第二仓保留原址标记", game._placing and game._layout_kind == "move_depot"
		and game._world_view.layout_preview.get("from") == second and not game._joystick.visible)
	old = sim.snapshot()
	await _ground(free_site)
	_check("未接仓显示免费与接线报价，不自动接线", game._pending_layout.get("type") == "move_depot"
		and game._pending_layout.payload.price == 0 and "免费" in hud.layout_prompt
		and "接线" in hud.layout_prompt and sim.snapshot() == old)
	await _shot("free")
	await _ground(second)
	_check("改点原址清空上次确认", game._pending_layout.is_empty() and hud.layout_confirm.is_empty()
		and "原址" in hud.layout_prompt and game._world_view.layout_preview.get("valid") == false)
	await _ground(first)
	_check("占用格禁止迁移且给出提示", game._pending_layout.is_empty() and not hud.layout_prompt.is_empty())
	await _shot("invalid")
	_touch(hud.get_transform() * hud.cancel_rect().get_center())
	await _frame()
	_check("迁仓取消恢复操作且零变动", not game._placing and game._joystick.visible and sim.snapshot() == old)
	game._open_workshop(8)
	await _frame()
	await _panel(260, 74)
	await _ground(free_site)
	await _confirm()
	var depots: Array = sim.query({"kind": "industry"}).depots
	_check("迁未接仓不扣费、不改变仓号", panel.visible and panel.tab == 8 and panel.depot == 1
		and depots[0].pos == first and depots[1].pos == free_site and not depots[1].connected
		and sim.state.industry.coins == old.industry.coins and "迁" in panel.notice)
	if failed:
		return
	await _panel(230, 131)
	await _confirm()
	_check("迁后可从原接线入口接通", panel.data.depots[1].connected)
	var coins: int = panel.data.coins
	sim.state.industry.coins = 0
	game._refresh_workshop()
	await _frame()
	await _panel(260, 74)
	await _ground(paid_site)
	_check("预算不足仍显示新线，不可提交", game._pending_layout.is_empty() and hud.layout_confirm.is_empty()
		and not game._world_view.layout_preview.get("path", []).is_empty() and "不足" in hud.layout_prompt + hud.layout_detail)
	await _shot("short")
	_touch(hud.get_transform() * hud.cancel_rect().get_center())
	sim.state.industry.coins = coins
	game._open_workshop(8)
	await _frame()
	await _panel(260, 74)
	_touch(game.get_canvas_transform() * (paid_site * WorldView.TILE))
	_touch(hud.get_transform() * hud.confirm_rect().get_center(), 1)
	_check("同帧两指不能确认尚未展示的报价", game._placing and sim.state.industry.coins == coins)
	await _frame()
	var quote := sim.query({"kind": "relocation", "target": "depot", "index": 1, "position": paid_site})
	_check("接线仓保留完整报价及新线路", not quote.is_empty() and game._pending_layout.get("payload") == quote
		and ("%d 币" % quote.price) in hud.layout_prompt and game._world_view.layout_preview.get("path") == quote.path)
	if failed:
		return
	await _shot("reroute")
	_touch(hud.get_transform() * Vector2(60, 16))
	_check("提示条不穿透到地图", game._pending_layout.get("payload") == quote)
	await _confirm()
	_check("同帧双触只支付一次，保留连接", panel.visible and panel.depot == 1 and panel.data.depots[1].connected
		and panel.data.depots[1].pos == paid_site and panel.data.coins == coins - quote.price)
	coins = panel.data.coins
	await _panel(190, 16)
	_check("工坊回收页触区可达", panel.tab == 0 and _fits())
	await _panel(43, 94)
	old = sim.snapshot()
	await _ground(site)
	quote = sim.query({"kind": "relocation", "target": "facility", "index": 0, "position": site})
	_check("同时预览全部付费线路与总价", not quote.is_empty() and quote.routes.size() == 2
		and game._world_view.layout_preview.get("routes") == quote.routes and game._pending_layout.get("payload") == quote
		and ("%d 币" % quote.price) in hud.layout_prompt and sim.snapshot() == old)
	if failed:
		return
	await _shot("facility")
	await _confirm()
	_check("迁场回到回收页且保留操作结果", panel.visible and panel.tab == 0 and "迁" in panel.notice
		and sim.query().facilities[0].position == site and panel.data.coins == coins - quote.price)
	await _shot("success")
	var copy := Simulation.new()
	_check("两种迁址均已保存", SaveManager.load_into(copy) and copy.query().facilities[0].position == site
		and copy.query().depots[1].pos == paid_site and copy.state.industry.coins == panel.data.coins)
	var busy: Dictionary = sim.state.logistics.depots[1]
	busy.packet = {"metal": 1}
	busy.remaining = 2
	game._open_workshop(0)
	await _frame()
	await _panel(43, 94)
	_check("有在途货物时无法迁场", panel.visible and not game._placing)
	busy.remaining = 0
	busy.blocked = true
	game._open_workshop(8)
	await _frame()
	await _panel(260, 74)
	_check("堵仓也不可迁仓", panel.visible and not game._placing)
	await _shot("busy")
	await _panel(102, 48)
	await _panel(260, 74)
	_check("其他货包不影响空仓迁址", game._placing and game._layout_value == 0)
	game._cancel_overlay()
	for width in [320, 424]:
		game._layout_controls(Rect2(0, 0, width, 192))
		game._open_workshop(8)
		await _frame()
		_check("物流触区不重叠 %d" % width, _fits())
		game._open_workshop(0)
		await _frame()
		_check("回收触区不重叠 %d" % width, _fits())
	game._layout_controls(Rect2(28, 6, 280, 168))
	game._open_workshop(8)
	await _frame()
	await _panel(260, 74)
	_touch(hud.get_transform() * hud.cancel_rect().get_center())
	_check("安全区缩放后可取消", not game._placing and not panel.visible)


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	root.add_child(game)
	game.set_process(false)
	game._audio_enabled = false
	game._vibration_enabled = false
	sim = game.sim
	sim.state.robot.pos = Vector2(7.5, 29.5)
	sim.state.add_materials({"metal": 40, "plastic": 28})
	sim.state.industry.coins = 520
	game._hud.refresh(sim.query())
	game._update_camera(true)
	game._camera.force_update_scroll()
	await _frame()
	await _exercise()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
