extends "res://tests/test_sorting_ui.gd"

## AS。合成套件和首批出料。界面用正式触屏、拟真文件写入失败，检查按钮、回执与回滚。
const KIT := "factory_kit/2"


func _capture(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _frame()
	await RenderingServer.frame_post_draw
	var filename := "res://dist/trade-ui-as-%s-%d.png" % [label, DisplayServer.window_get_size().x]
	if DirAccess.make_dir_recursive_absolute("res://dist") != OK or root.get_texture().get_image().save_png(filename) != OK:
		_check("截图已保存：" + filename, false)
		return
	print("CAPTURE ", filename)


func _guard(label: String, ok: bool) -> bool:
	_check(label, ok)
	return ok


func _ui() -> void:
	var w := sim.state
	var panel := game._workshop
	w.robot.pos = Vector2(7.5, 29.5)
	w.add_materials({"metal": 3, "plastic": 2})
	w.industry.coins = 5
	w.industry.discovered["factory_kit"] = true
	w.industry.products[KIT] = 1
	w.facilities.values()[0].output = {"metal": 6}
	if not _guard("建实仓", sim.submit({"type": "depot", "payload": {"position": A}}).ok):
		return
	w.robot.pos = A
	var req := {"action": "connect", "source": "normal", "index": 0, "id": "metal", "priority": 1, "keep": 0}
	var q := sim.query({"kind": "sorting_quote", "request": req})
	if not _guard("付5币精确接通，余额0", sim.submit({"type": "sorting", "payload": q}).ok and game._save_game(false)):
		return
	game._open_workshop(8)
	await _frame()
	await _panel(45, 44)
	var booth = panel.get("counter")
	if not _guard("物流页已接线实体仓直达扩建页", booth != null and booth.active and _fits()):
		return
	var before := sim.snapshot()
	_button(250, 135)
	_button(250, 135, 1)
	await _frame()
	_check("建造确认须先绘制，双指不能连扣", booth.pending.get("kit") == KIT and before == sim.snapshot())
	await _capture("build")
	await _panel(64, 135)
	_check("取消不耗件", booth.pending.is_empty() and before == sim.snapshot())
	await _panel(250, 135)
	_check("建柜失败不扣套件、不写半柜", await _blocked("install"))
	await _panel(250, 135)
	await _panel(250, 135)
	if not _guard("实装只扣一次，未自动卖货", _board().bins["0"].has("trade_point")
			and sim.state.industry.products.is_empty() and sim.state.industry.coins == 0):
		return
	sim.advance_to(31)
	sim.state.robot.pos = Vector2(7.5, 29.5)
	game._refresh_workshop()
	await _frame()
	await _panel(152, 105)
	await _panel(280, 105)
	await _capture("stock")
	await _panel(250, 135)
	if not _guard("远程可选售2留1，逐件核价", _fits() and booth.pending.get("quantity") == 2
			and booth.pending.keep == 1 and booth.pending.price == 12):
		return
	await _capture("offer")
	var cash := sim.state.industry.coins
	var config := {"action": "configure", "source": "normal", "index": 0, "enabled": false, "priority": 1, "keep": 0}
	q = sim.query({"kind": "sorting_quote", "request": config})
	if not _guard("确认前线路变化", sim.submit({"type": "sorting", "payload": q}).ok):
		return
	await _panel(250, 135)
	_check("过期触击不入账", _board().bins["0"].used == 6 and sim.state.industry.coins == cash
		and booth.pending.is_empty())
	await _panel(250, 135)
	_check("卖货写盘失败实箱、库存、币、成就和存档字节均回滚", await _blocked("sell"))
	await _panel(250, 135)
	_button(250, 135)
	_button(250, 135, 2)
	await _frame()
	if not _guard("重复确认只卖一次，不进普通库存", _board().bins["0"].used == 4
			and sim.state.industry.coins == 12 and sim.state.material_count("metal") == 0 and _fits()):
		return
	await _capture("receipt")
	sim.state.robot.pos = A
	var take := sim.query({"kind": "sorting_quote", "request": {"action": "collect", "index": 0}})
	if not _guard("正式手提余货后可拆", sim.submit({"type": "sorting", "payload": take}).ok and game._save_game(false)):
		return
	game._refresh_workshop()
	await _frame()
	await _panel(47, 135)
	_check("拆除预览说明不退件", booth.pending.get("action") == "trade_remove" and booth.pending.refund == 0)
	await _capture("remove")
	_check("拆柜写盘失败仍装着", await _blocked("remove"))
	await _panel(47, 135)
	await _panel(250, 135)
	var reopened := Simulation.new()
	_check("拆柜后原仓原线仍在，余货和余额重开一致", not _board().bins["0"].has("trade_point")
		and sim.state.material_count("metal") == 4 and sim.state.industry.coins == 12
		and SaveManager.load_into(reopened) and reopened.snapshot() == sim.snapshot())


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
	await _ui()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if not failed and passed == 16 else 1)
