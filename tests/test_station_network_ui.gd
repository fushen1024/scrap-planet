extends "res://tests/test_field_station_ui.gd"

const Demo := preload("res://tests/preview_station_network.gd")


func _active() -> bool:
	return game._workshop.visible and game._workshop.tab == 11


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
	game._open_field_station()
	await _frame()
	await _panel(40, 167)
	_check("空站网可进入", _active() and _fits() and game._workshop.data.station_network.is_empty())
	await _panel(192, 119)
	_check("空态回到回收页", game._workshop.tab == 0)
	await _panel(285, 16)
	SaveManager.use_test_directory()
	var example := Demo.open_example()
	var ready: bool = example.get("ok", false) and Demo.prepare_example(example.simulation)
	_check("独立旧档五站样例装载，不改写前一个空站测试档", ready)
	if ready:
		game._start_session(example.simulation)
		game._hud.dismiss_guide()
		game._hud._banner_t = -1
		sim = game.sim
	if not failed:
		await _controls()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _controls() -> void:
	var panel := game._workshop
	game._open_workshop(8)
	await _frame()
	await _panel(40, 105)
	_check("物流进入基地调度", panel.tab == 10 and _fits())
	await _panel(255, 167)
	_check("调度进入全区集运，继承二区选择", _active() and _fits() and panel.selected_base == 2
		and panel.data.station_network.size() == 5 and not panel.data.station_network[1].enabled)
	if failed:
		return
	await _shot("aa-off")
	await _panel(141, 46)
	_check("翻到末页，选中第四区", panel.selected_base == 4 and _fits())
	await _panel(70, 104)
	_check("选择第五区", panel.selected_base == 5)
	await _shot("aa-page")
	await _panel(23, 46)
	await _panel(69, 101)
	_check("跨页返回第二区", panel.selected_base == 2)
	_check("断写时回滚目标站并保留原档", await _blocked(238) and not panel.data.station_network[1].enabled)
	_tap(238, 133)
	_tap(238, 133, 1)
	await _frame()
	var rows: Array = panel.data.station_network
	_check("同帧双触只恢复二区一次", _fits() and rows[0].enabled and rows[1].enabled and not rows[2].enabled and sim.state.level_id == 1)
	var saved := Simulation.new()
	_check("远程操作已落盘", SaveManager.load_into(saved) and saved.snapshot().field_stations == sim.snapshot().field_stations)
	sim.advance_to(2)
	game._refresh_workshop()
	await _frame()
	_check("异区发车后库存、在途分别六格", panel.data.station_network[1].used == 6 and panel.data.station_network[1].packet == 6)
	await _shot("aa-live")
	await _panel(238, 133)
	_check("再次暂停仍有末班车", not panel.data.station_network[1].enabled and panel.data.station_network[1].packet == 6)
	sim.advance_to(2 + int(panel.data.station_network[1].duration))
	game._refresh_workshop()
	await _frame()
	var row: Dictionary = panel.data.station_network[1]
	_check("末班车仅交一包，余六格留站", row.packet == 0 and row.main_used == 6 and row.used == 6)
	await _panel(44, 167)
	_check("返回原调度页仍选二区", panel.tab == 10 and panel.selected_base == 2 and _fits())
	await _panel(285, 16)
	game._open_field_station()
	await _frame()
	await _panel(42, 166)
	_check("从站点进入默认本区", _active() and panel.selected_base == 1 and _fits())
