extends "res://tests/test_power_panel.gd"

## 隔离首区夹具仅预置建设资源、潜水及全清。藻料来自实种实收，耗电来自实际自动制造。
const ALGAE := "kelp_biomass"
const TOTAL := 27


func _shot(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _frame()
	await RenderingServer.frame_post_draw
	var filename := "res://dist/biomass-ui-%s-%d.png" % [key, DisplayServer.window_get_size().x]
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _board() -> Dictionary:
	return sim.query({"kind": "power"})


func _fuel(next: String, current: String, left: int) -> bool:
	var grid := _board()
	var machine: Dictionary = grid.installed
	return panel.data.power == grid and machine.get("fuel_id") == next \
		and machine.get("active_fuel_id") == current and machine.fuel_left == left


func _two_keys() -> bool:
	for x in [104, 175]:
		if not panel._buttons.any(func(item): return item.rect.has_point(Vector2(x, 132))):
			return false
	return _fits()


func _harvest() -> bool:
	var w := sim.state
	w.industry.coins = 400
	w.add_materials({"metal": 35, "plastic": 24, "organic": 5})
	w.water.equipment = WorldState.Water.DEEP
	for key in w.water.finds:
		w.water.taken[key] = true
	if not w.ecology.advance(w, {}):
		return false
	var seeds := {"coastal_kelp": 7, "floating_leaf": 4, "reef_fish": 4}
	for species in seeds:
		var args := {"world_seed": w.world_seed, "level_id": w.level_id, "zone": "west_water",
			"species": species, "quantity": seeds[species]}
		for kind in ["buy_specimen", "introduce_species"]:
			if not sim.submit({"type": kind, "payload": args}).ok:
				return false
	var original: Vector2 = w.robot.pos
	w.robot.pos = sim.query({"kind": "kelp"}).target
	var quote: Dictionary = sim.query({"kind": "kelp"}).quote
	var result := sim.submit({"type": "harvest_kelp", "payload": quote})
	w.robot.pos = original
	return result.ok and w.material_count(ALGAE) == 1 and game._save_game(false)


func _saved() -> bool:
	var loaded := Simulation.new()
	return SaveManager.load_into(loaded) and loaded.snapshot() == sim.snapshot()


func _advance(steps: int) -> void:
	sim.advance_to(sim.state.tick + steps)
	game._refresh_workshop()
	await _frame()


func _blocked(x := 175) -> bool:
	var original := sim.snapshot()
	var digest := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	var staging := SaveManager.path(SaveManager.TEMP)
	if not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(staging) != OK:
		return false
	await _tap(x, 132)
	DirAccess.remove_absolute(staging)
	return sim.snapshot() == original and digest == FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) \
		and panel.visible and panel.notice.contains("保存失败") and _two_keys()


func _install() -> void:
	game._open_workshop(0)
	await _frame()
	await _tap(254, 167)
	var before := sim.snapshot()
	await _tap(267, 72)
	_check("回收进入供电，未装机不出现切料键", panel.power.selected == 3 and not _two_keys() and _fits())
	_press(258, 132)
	_press(158, 132, 2)
	await _frame()
	_check("生物质预览不被第二指确认", panel.power.pending.get("kind") == "biomass"
		and sim.snapshot() == before and _fits())
	await _shot("preview")
	await _tap(258, 132)
	_check("取消不扣，下一炉尚不存在", panel.power.pending.is_empty() and sim.snapshot() == before)
	await _tap(258, 132)
	await _tap(158, 132)
	_check("真实安装后旧开关旁出现两个独立燃料键", _board().installed.kind == "biomass" and _two_keys())
	if failed:
		return
	_check("装机扣三金二塑，默认下炉有机、空炉不预扣", _fuel("organic", "", 0)
		and sim.state.material_count("metal") == 32 and sim.state.material_count("plastic") == 22
		and _board().fuel_stocks == {"organic": 5, ALGAE: 1})
	await _shot("default")
	await _tap(45, 72)
	before = sim.snapshot()
	await _tap(175, 132)
	_check("切到非生物质页后原切料热区失效", not _two_keys() and before == sim.snapshot())
	await _tap(267, 72)
	_check("阻止写盘时回滚选料及库存，不留成功回执", await _blocked() and _fuel("organic", "", 0))
	await _shot("failed")
	_press(175, 132)
	_press(104, 132, 2)
	await _frame()
	_check("同帧第二指不得改回有机；重试清除失败提示", _fuel(ALGAE, "", 0)
		and not panel.notice.contains("保存失败") and _saved())
	var hash_before := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	await _tap(175, 132)
	_check("重复点已选项不更改档案", _fuel(ALGAE, "", 0)
		and hash_before == FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)))
	await _advance(25)
	_check("空载选海藻不点火", _fuel(ALGAE, "", 0) and _board().fuel_stocks == {"organic": 5, ALGAE: 1})


func _run_load() -> void:
	_check("启动实耗电的自动制造", sim.submit({"type": "manufacture", "payload": {"amounts": [2, 1, 0]}}).ok
		and sim.submit({"type": "blueprint", "payload": {"action": "save"}}).ok
		and sim.submit({"type": "blueprint", "payload": {"action": "start", "id": "plan_1", "rev": 1}}).ok)
	await _advance(3)
	_check("基础供电足够时有负载也不补燃", _board().demand == 24 and _fuel(ALGAE, "", 0)
		and _board().fuel_stocks[ALGAE] == 1)
	await _tap(254, 46)
	await _advance(1)
	_check("有缺口才扣一份海藻，本炉余299步", _fuel(ALGAE, ALGAE, 299) and _board().supply == 48
		and _board().fuel_stocks == {"organic": 5, ALGAE: 0})
	await _shot("burn")
	_check("燃烧中阻盘保留原本炉和下炉", await _blocked(104))
	await _tap(104, 132)
	_check("换下炉有机不覆盖本炉海藻，写盘可还原", _fuel("organic", ALGAE, 299) and _saved())
	_check("铭牌同时显示本炉海藻余步与下炉有机额定时长",
		panel.power._fuel_plate(_board().installed) == "本炉 海藻余299步  ·  下炉 有机 300步/份")
	await _advance(1)  # 让换料后的首次真实调度入图，不截取命令刚清空供需缓存的瞬间。
	await _shot("mixed")
	await _tap(258, 132)
	await _advance(3)
	_check("关机不扣余炉时，未影响原供电开关", not _board().installed.enabled and _board().efficiency == 0
		and _fuel("organic", ALGAE, 298))
	await _shot("paused")
	await _tap(258, 132)
	await _advance(298)
	_check("海藻已付炉时严格用尽，未提前扣有机", _fuel("organic", "", 0) and _board().fuel_stocks.organic == 5)
	await _advance(1)
	_check("首次需新炉才补指定有机", _fuel("organic", "organic", 299) and _board().fuel_stocks.organic == 4)
	await _tap(175, 132)
	_check("库存零仍可指定下炉海藻，不补扣不丢本炉", _fuel(ALGAE, "organic", 299) and _saved())
	await _advance(1)
	await _shot("none-next")
	await _advance(299)
	_check("缺海藻不回退，4份有机保留，真实工单缺电", _fuel(ALGAE, "", 0) and _board().fuel_starved
		and _board().demand == 24 and _board().supply == 0 and _board().fuel_stocks.organic == 4)
	_check("缺料提示不误报缺有机", not panel.power._status(_board()).contains("缺少有机"))
	await _shot("starved")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = game._hud.get_transform() * (panel._origin() + Vector2(104, 132))
	click.pressed = true
	game._input(click)
	click.pressed = false
	game._input(click)
	await _frame()
	_check("鼠标手动改回有机也不会在点击时即扣货", _fuel("organic", "", 0) and _board().fuel_stocks.organic == 4)
	await _advance(1)
	_check("下一调度恢复供电且只扣一份", _fuel("organic", "organic", 299) and _board().fuel_stocks.organic == 3)
	var back := InputEventKey.new()
	back.keycode = KEY_ESCAPE
	back.pressed = true
	game._input(back)
	await _frame()
	_check("Esc 沿用原退出，关闭面板不清选择", not panel.visible and not panel.power.active and _board().installed.fuel_id == "organic")
	game._open_workshop(0)
	await _frame()
	await _tap(254, 167)
	_check("重开自动定位本机及下一炉，窄屏热区不越界", panel.power.selected == 3 and _two_keys()
		and _fuel("organic", "organic", 299))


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
	panel = game._workshop
	await _frame()
	_check("隔离档实种七株海藻，保留六株，实收一份", _harvest())
	if not failed:
		await _install()
	if not failed:
		await _run_load()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != TOTAL))
