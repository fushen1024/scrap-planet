extends "res://tests/test_auxiliary_ui.gd"

## 从西水复育完成的 v27 实档出发，预置两种转子和用于核价的星币。
const LEGACY := "res://tests/fixtures/kelp_fuel_v27.json"
const BASIC_ROTOR := "precision_rotor/0"
const RARE_ROTOR := "precision_rotor/2"


func _shot(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _frame()
	await RenderingServer.frame_post_draw
	var path := "res://dist/kelp-farm-%s-%d.png" % [label, DisplayServer.window_get_size().x]
	print("CAPTURE ", path, " ", root.get_texture().get_image().save_png(path))


func _farm() -> Dictionary:
	return sim.query({"kind": "kelp"}).farm


func _active() -> bool:
	var workshop := game._workshop
	return workshop.visible and workshop.ecology.service == "kelp" and workshop.ecology.kelp.farm_open


func _double() -> void:
	_tap(242, 135)
	_tap(242, 135, 1)
	await _frame()


func _store() -> void:
	game._open_workshop(2)
	await _frame()
	await _panel(254, 167)
	await _panel(222, 46)
	await _panel(155, 167)
	await _panel(50, 110)


func _purchase() -> void:
	var panel := game._workshop
	var ui = panel.ecology.kelp
	var before := sim.snapshot()
	game._open_kelp()
	await _frame()
	_check("进入近海藻床保留手采、追踪和售卖区域", panel.ecology.service == "kelp" and not ui.farm_open and _fits())
	await _shot("bed")
	await _panel(255, 46)
	_check("采藻机入口显示商会图纸，余额不足无报价", _active() and _fits()
		and not _farm().blueprint.owned and _farm().blueprint.quote.is_empty())
	await _panel(242, 135)
	_check("无报价无法扣费", ui.order.is_empty() and before == sim.snapshot())
	sim.state.industry.coins = 60
	_check("测试星币与转子存盘", game._save_game(false))
	game._refresh_workshop()
	await _frame()
	before = sim.snapshot()
	await _double()
	_check("双触仅核对报价", not ui.order.is_empty() and ui.order == _farm().blueprint.quote and _fits() and sim.snapshot() == before)
	await _shot("plan")
	await _panel(50, 135)
	_check("取消购买不扣币", ui.order.is_empty() and _active() and sim.snapshot() == before)
	await _panel(242, 135)
	sim.state.industry.coins = 0
	game._refresh_workshop()
	await _frame()
	_check("过期报价自动清除", ui.order.is_empty() and panel.notice.contains("变化"))
	sim.state.industry.coins = 60
	game._refresh_workshop()
	await _frame()
	await _panel(242, 135)
	_check("付款落盘失败原账不变", await _blocked(242) and not _farm().blueprint.owned and ui.order.is_empty())
	await _panel(242, 135)
	await _double()
	_check("一次购买永久图纸，不替玩家安装", _farm().blueprint.owned and not _farm().installed
		and sim.state.industry.coins == 20 and ui.order.is_empty() and _fits())


func _fit_rotor() -> void:
	var panel := game._workshop
	var ui = panel.ecology.kelp
	var before := sim.snapshot()
	_check("默认选中可用普通转子", ui.grade == 0 and _farm().quotes.has(BASIC_ROTOR))
	await _panel(97, 96)
	_check("不能选择没有的转子", ui.grade == 0)
	await _panel(156, 96)
	_check("选中稀有转子，未提交前不扣库存", ui.grade == 2 and sim.snapshot() == before)
	await _shot("assembly")
	await _double()
	_check("装机确认绑定所选转子，双触不消耗", ui.order == _farm().quotes.get(RARE_ROTOR) and not ui.order.is_empty()
		and _fits() and sim.snapshot() == before)
	await _shot("confirm")
	await _panel(50, 135)
	_check("取消安装保留品质和图纸", ui.order.is_empty() and ui.grade == 2 and sim.snapshot() == before)
	await _panel(242, 135)
	_check("安装落盘失败不吞零件", await _blocked(242) and not _farm().installed)
	await _panel(242, 135)
	await _double()
	_check("只扣所选转子并待命", _fits() and _farm().installed and not _farm().enabled and _farm().grade == 2
		and sim.state.industry.products.get(BASIC_ROTOR) == 1 and not sim.state.industry.products.has(RARE_ROTOR))


func _controls() -> void:
	var panel := game._workshop
	await _panel(80, 104)
	await _panel(230, 104)
	_check("留七株、采三份，未开机前只改策略", _farm().keep == 7 and _farm().quota == 3 and not _farm().enabled)
	await _double()
	_check("双触开启仍只开一次", _farm().enabled and _fits())
	var remain: int = _farm().remaining
	sim.advance_to(sim.state.tick + 5)
	game._refresh_workshop()
	await _frame()
	_check("真实断电不推进", _farm().remaining == remain and panel.data.power.efficiency == 0.0)
	await _shot("dark")
	var result := sim.submit({"type": "set_power", "payload": {"source_id": "starter", "enabled": true}})
	sim.advance_to(sim.state.tick + 360)
	game._refresh_workshop()
	await _frame()
	_check("供电后实际进度变化", result.ok and _farm().remaining < remain and _farm().remaining > 0 and _fits())
	await _shot("working")
	var beacon: Dictionary = sim.query().kelp_farm
	_check("作业浮台挂在真实近海，指示已通电工时", beacon.running and beacon.site.x < 0 and beacon.progress > 0)
	panel.hide()
	# 仅将测试相机对准西岸实体锚点，玩家和机组位置保持不变。
	var camera_position: Vector2 = game._camera.position
	game._camera.position = beacon.site * WorldView.TILE
	game._camera.force_update_scroll()
	game._world_view.queue_redraw()
	await _frame()
	await _shot("sea")
	game._camera.position = camera_position
	game._camera.force_update_scroll()
	await _store()
	_check("园艺商会已购图纸直达设备，不再扣币", _active() and _farm().blueprint.owned and _fits())
	await _panel(242, 135)
	var loaded := Simulation.new()
	_check("停机落盘并重开保留当前进度与策略", not _farm().enabled and SaveManager.load_into(loaded)
		and loaded.query({"kind": "kelp"}).farm == _farm())
	await _panel(50, 135)
	_check("返回原藻床清空未确认单", not _active() and panel.ecology.service == "kelp"
		and panel.ecology.kelp.order.is_empty() and _fits())
	await _panel(255, 46)
	await _panel(45, 166)
	_check("退回西水生态园", panel.ecology.west and panel.ecology.service.is_empty() and not _active())


func _run() -> void:
	if not SaveManager.is_test_directory() or DirAccess.copy_absolute(ProjectSettings.globalize_path(LEGACY),
			ProjectSettings.globalize_path(SaveManager.path(SaveManager.SAVE))) != OK:
		quit(1)
		return
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok:
		print("无法打开测试世界 ", opened)
		quit(1)
		return
	game._start_session(opened.simulation)
	game._audio_enabled = false
	game._vibration_enabled = false
	sim = game.sim
	game._hud.dismiss_guide()
	game._hud._banner_t = -1
	sim.state.industry.products[BASIC_ROTOR] = 1
	sim.state.industry.products[RARE_ROTOR] = 1
	sim.state.industry.discovered["precision_rotor"] = true
	await _frame()
	_check("西水旧档升级后不送图纸、不造机", _farm().population == 8 and not _farm().blueprint.owned and not _farm().installed)
	if not failed:
		await _purchase()
	if not failed:
		await _fit_rotor()
	if not failed:
		await _controls()
	if not failed:
		game._workshop.hide()
		await _frame()
		SaveManager.use_test_directory()
		var fresh := SaveManager.start_slot(1, "new", 38157)
		game._start_session(fresh.simulation)
		sim = game.sim
		sim.state.industry.coins = 60
		game._hud.dismiss_guide()
		await _frame()
		await _store()
		_check("无浮航也能从园艺商会核价", game._workshop.merchant.pending.get("id") == "kelp_harvester" and _fits())
		await _shot("guild")
		await _panel(142, 135)
		_check("商会购入一次保留图纸，未复育不能装机", sim.state.industry.coins == 20 and _farm().blueprint.owned
			and not _farm().installed and _farm().quotes.is_empty())
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
