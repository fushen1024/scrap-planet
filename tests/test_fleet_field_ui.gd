extends "res://tests/test_field_station_ui.gd"

## 在正式场景打开机队，观察送站状态，再从集运站停发。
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
	var q := sim.query({"kind": "field_station_quote", "request": {"action": "build", "position": Vector2(12.5, 31.5)}})
	_check("建站", not q.is_empty() and sim.submit({"type": "field_station", "payload": q}).ok)
	if not failed:
		await _route(q)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _route(q: Dictionary) -> void:
	await _locate(Vector2(7.5, 29.5))
	sim.state.add_device("dev_1", q.path[3], 4)
	var d: Dictionary = sim.state.devices.dev_1
	for i in 4:
		sim.state.device_add_cargo(d, "crushed_can", 1)
	sim.advance_to(1)
	game._open_workshop(7)
	await _frame()
	var panel := game._workshop
	_check("机队显示送站且按钮在屏内", panel.visible and panel.tab == 7 and panel.data.fleet[0].to_field and _fits())
	await _shot("fleet-z")
	await _panel(285, 16)
	game._open_field_station()
	await _frame()
	_check("站点页显示运行状态", _active() and _fits() and _station().enabled)
	await _shot("station-z")
	await _panel(155, 133)
	_check("点击暂停立即撤回送站路线", not _station().enabled and not sim.query({"kind":"industry"}).fleet[0].to_field)
	await _shot("paused-z")
	await _panel(285, 16)
	game._open_workshop(7)
	await _frame()
	_check("机队改显示普通返航并保留四件", panel.data.fleet[0].used == 4 and not panel.data.fleet[0].to_field and _fits())
	var saved := Simulation.new()
	_check("点击操作已存入隔离档", SaveManager.load_into(saved) and not saved.query({"kind":"field_station"}).enabled
		and saved.state.devices.dev_1.cargo_used == 4)
