extends SceneTree

## 用正式场景的点击入口验证自动化面板。测试库存与余额为合成数据。
var game: GameRoot
var sim: Simulation
var panel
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


func _frame() -> void:
	await process_frame
	await process_frame


func _tap(x: int, y: int) -> void:
	game._press(panel._origin() + Vector2(x, y), 2)
	await _frame()


func _shot(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/android/v03-" + key + ".png")


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	root.add_child(game)
	game.set_process(false)
	game._audio_enabled = false
	sim = game.sim
	panel = game._workshop
	sim.state.robot.pos = Vector2(7.5, 27.5)
	sim.state.add_materials({"metal": 40, "plastic": 30, "organic": 12})
	sim.state.industry.coins = 100
	sim.submit({"type": "craft_device", "payload": {}})
	sim.submit({"type": "manufacture", "payload": {"amounts": [2, 1, 0]}})
	game._hud.refresh(sim.query())
	game._update_camera(true)
	game._camera.force_update_scroll()
	game._open_workshop()
	await _frame()
	await _tap(192, 16)
	_check("进入图纸库", panel.tab == 5)
	await _tap(218, 46)
	var production = sim.state.industry.production
	_check("新存配方", production.plans.size() == 1)
	await _tap(32, 131)
	_check("显示命名输入框", panel._rename.visible)
	panel._rename.text = "节材轴承"
	await _tap(215, 128)
	_check("中文命名", not panel._rename.visible and production.plans.get("plan_1", {}).get("name") == "节材轴承")
	await _shot("book")
	await _tap(225, 131)
	_check("启用后进入产线", production.running and panel.tab == 6)
	sim.advance_to(35)
	game._refresh_workshop()
	await _frame()
	await _shot("line")
	await _tap(143, 131)
	_check("暂停保留当前工作", not production.running and not production.job.is_empty())
	await _tap(105, 16)
	var upgrade: Vector2 = panel._origin() + Vector2(238, 131)
	game._press(upgrade, 2)
	game._press(upgrade, 3)
	await _frame()
	_check("同帧双触只升一级", sim.state.devices.dev_0.grade == 1 and sim.state.industry.coins == 90)
	await _tap(52, 131)
	var center := game.get_canvas_transform() * (Vector2(7.5, 26.5) * 16.0)
	game._press(center, 2)
	await _frame()
	_check("显示作业区预览", not game._pending_layout.is_empty() and sim.state.devices.dev_0.zones.is_empty())
	game._press(game._hud.confirm_rect().get_center(), 2)
	await _frame()
	_check("提交作业区", panel.visible and panel.tab == 7 and sim.state.devices.dev_0.zones.has("1"))
	await _shot("fleet")
	await _tap(147, 16)
	var old := sim.snapshot()
	var target := game.get_canvas_transform() * (Vector2(4.5, 28.5) * 16.0)
	await _tap(82, 131)
	game._press(target, 2)
	await _frame()
	_check("建仓预览", not game._pending_layout.is_empty() and sim.snapshot() == old)
	game._press(game._hud.cancel_rect().get_center(), 2)
	_check("取消建仓不扣材料", not game._placing and sim.snapshot() == old)
	game._open_workshop(8)
	await _frame()
	await _tap(82, 131)
	game._press(target, 2)
	await _frame()
	game._press(game._hud.confirm_rect().get_center(), 2)
	await _frame()
	_check("确认建仓", panel.visible and sim.state.logistics.depots.size() == 1)
	old = sim.snapshot()
	await _tap(230, 131)
	_check("预览五格路线", game._pending_layout.get("payload", {}).get("price") == 5)
	await _shot("route")
	game._press(game._hud.cancel_rect().get_center(), 2)
	_check("取消路线不收币", sim.snapshot() == old and not game._placing)
	game._open_workshop(8)
	await _frame()
	await _tap(230, 131)
	game._press(game._hud.confirm_rect().get_center(), 2)
	await _frame()
	_check("支付并回到物流页", panel.visible and panel.tab == 8 and sim.state.industry.coins == 85)
	await _shot("depot")
	var copy := Simulation.new()
	_check("接线后已保存", SaveManager.load_into(copy) and copy.state.industry.coins == 85 and copy.state.logistics.depots[0].connected)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
