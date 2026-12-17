extends "res://tests/test_skimmer_ui.gd"

## 单独槽仅准备材料与双品质转子。改装、启停、领取全用界面，船自行取回原图湿件。
const ROTOR := "precision_rotor/4"
const COMMON := "precision_rotor/0"


func _shot(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _frame()
	await RenderingServer.frame_post_draw
	var filename := "res://dist/skimmer-deep-ui-%s-%d.png" % [label, DisplayServer.window_get_size().x]
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _shop() -> void:
	var panel := game._workshop
	var ui = panel.skimmer
	await _locate(W.SHORE + Vector2.DOWN)
	await _ground(W.SHORE)
	await _panel(251, 50)
	await _panel(253, 167)
	await _panel(250, 135)
	await _panel(250, 135)
	_check("保留水面机建造与待命入口", _active() and _boat().installed and not _boat().working and _fits())
	await _shot("surface")
	await _panel(145, 135)
	_check("已装机能查看潜航改装前置条件", _active() and ui.get("upgrading") == true and _fits())
	if failed:
		return
	await _panel(250, 135)
	_check("未装主机潜水不能预览或消耗", ui.pending.is_empty() and _boat().upgrade_reason == &"needs_dive"
		and not _boat().upgraded and sim.state.industry.products[ROTOR] == 2)
	await _shot("locked")
	await _panel(80, 135)
	_check("退出改装仍在原艇页", _active() and not ui.upgrading and _fits())
	await _panel(80, 135)
	await _panel(251, 84)
	_check("旧水域页制作实际潜水装备", not _active() and panel.data.water.gear == W.DEEP and sim.state.material_count("metal") == 0)
	await _panel(253, 167)
	await _panel(250, 135)
	_step_ticks(1)
	await _panel(145, 135)
	await _panel(250, 135)
	_check("启航时改装不可确认", ui.upgrading and _boat().working and _boat().upgrade_reason == &"not_idle" and ui.pending.is_empty())
	await _shot("working")
	await _panel(80, 135)
	await _panel(250, 135)
	_step_ticks(3)
	await _panel(285, 16)
	await _locate(W.SHORE + Vector2.DOWN * 3)
	await _ground(W.SHORE)
	await _panel(253, 167)
	await _panel(145, 135)
	_check("已靠泊仍须本人靠近", ui.upgrading and not _boat().working and _boat().phase == "idle"
		and _boat().upgrade_reason == &"out_of_range" and not panel.data.has("skimmer_order"))
	await _panel(285, 16)
	await _locate(W.SHORE + Vector2.DOWN)
	await _ground(W.SHORE)
	await _panel(253, 167)
	await _panel(145, 135)


func _refit() -> void:
	var panel := game._workshop
	var ui = panel.skimmer
	await _panel(38 + 59 * 4, 99)
	_check("外壳与转子品质各自选择", _active() and ui.upgrading and ui.deep_grade == 4 and ui.grade == 3
		and _boat().rotors == {COMMON: 1, ROTOR: 2} and _fits())
	if failed:
		print(_boat())
		return
	await _shot("choose")
	var before := sim.snapshot()
	var quote := sim.query({"kind": "skimmer_quote", "request": {"action": "upgrade", "rotor": ROTOR}})
	_tap(250, 135)
	_tap(250, 135, 2)
	await _frame()
	_check("双指只预览，确认前不动船和物料", not quote.is_empty() and ui.pending == quote and before == sim.snapshot() and _fits())
	if failed:
		print(panel.data.get("skimmer_order", {}), " ", quote)
		return
	await _shot("review")
	await _panel(80, 135)
	_check("取消预览保留当前选择且未消费", ui.pending.is_empty() and ui.upgrading and ui.deep_grade == 4 and before == sim.snapshot())
	await _panel(250, 135)
	await _panel(45, 167)
	_check("底栏退出清理未确认报价", not _active() and ui.pending.is_empty() and not ui.upgrading and sim.snapshot() == before)
	await _panel(253, 167)
	await _panel(145, 135)
	await _panel(274, 99)
	await _panel(250, 135)
	sim.state.industry.products[ROTOR] += 1
	game._refresh_workshop()
	await _frame()
	_check("真实库存变化令报价失效", not _boat().upgraded and ui.pending.is_empty() and panel.notice.contains("变化"))
	sim.state.industry.products[ROTOR] -= 1
	game._refresh_workshop()
	await _frame()
	await _panel(250, 135)
	_check("写盘失败保留旧机、转子和存档", await _blocked() and not _boat().upgraded and ui.pending.is_empty() and ui.upgrading)
	await _shot("rollback")
	await _panel(250, 135)
	_tap(250, 135)
	_tap(250, 135, 2)
	await _frame()
	var boat := _boat()
	_check("确认后只扣1件指定转子，无重复或误启航", boat.upgraded and not ui.upgrading and not boat.working
		and boat.phase == "idle" and boat.rotor == ROTOR and boat.casing == CASING and sim.state.industry.products == {COMMON: 1, ROTOR: 1})
	if failed:
		print(boat, " ", panel.notice)
		return
	_check("安装持久化后回执，泊口空舱不宣称已下潜", panel.notice.contains("改装") and _fits()
		and not boat.submerged and not sim.query().skimmer.submerged and not ui.voyage(boat).contains("潜航"))
	await _shot("installed")
	await _panel(145, 135)
	_check("不可重复改装", not ui.upgrading and ui.pending.is_empty() and _boat().upgrade_reason == &"already_upgraded")
	await _panel(250, 135)
	_step_ticks(4)
	await _frame()
	boat = _boat()
	_check("改装后浅水仍沿外壳速率作业", boat.phase == "outbound" and not boat.target_deep and not boat.submerged
		and boat.edge_ticks == 8 and ui.rates(boat) == Vector2i(boat.edge_ticks, boat.pick_ticks))
	await _shot("shallow")


func _seek(condition: Callable, maximum: int, step := 1) -> bool:
	for i in maximum:
		if condition.call(_boat()):
			return true
		sim.advance_to(sim.state.tick + step)
	return false


func _dive() -> void:
	var panel := game._workshop
	var ui = panel.skimmer
	# 空出真实出料仓，避免水面件先堵住。确认浅、深计数不混。
	for i in 200:
		if _boat().target_deep:
			break
		sim.advance_to(sim.state.tick + 60)
		game._refresh_workshop()
		if panel.data.water.station.used >= 27:
			await _frame()
			await _panel(80, 135)
			await _panel(251, 115)
			await _panel(253, 167)
	var boat := _boat()
	_check("15浅件清完才接深水目标，途经浅水不画潜航", boat.remaining == 0 and boat.deep_remaining == 8
		and boat.target_deep and not boat.submerged and not ui.voyage(boat).contains("潜航")
		and ui.rates(boat) == Vector2i(boat.deep_edge_ticks, boat.deep_pick_ticks))
	if failed:
		print(boat, " ", panel.data.water.station)
		return
	await _shot("crossing")
	# 最后一件浅水网可能仍在处理，等实际整批完工后再清空出料箱。
	sim.advance_to(sim.state.tick + panel.data.water.station.duration)
	game._refresh_workshop()
	await _frame()
	await _panel(80, 135)
	await _panel(251, 115)
	await _panel(253, 167)
	var goods := sim.state.material_count("metal")
	_check("深水原料尚未到仓", panel.data.water.station.used == 0 and goods == 7
		and sim.state.material_count("plastic") == 22 and sim.state.material_count("organic") == 16)
	await _panel(285, 16)
	await _locate(Vector2(-30.5, 26.5))
	var reached := _seek(func(row): return row.submerged and row.phase == "picking", 800)
	boat = _boat()
	_check("沿路径抵达真深水，船与主机各按物理位置显示", reached and sim.query().skimmer.submerged
		and sim.query().water.form == W.SURFACE and not sim.state.water.diving
		and sim.state.water.skimmer_depth(Vector2i(boat.position.floor())) == W.DEEP
		and boat.cargo.is_empty() and ui.voyage(boat).contains("潜航"))
	if failed:
		print(boat)
		return
	game._world_view.queue_redraw()
	game._hud.refresh(sim.query())
	await _shot("world")
	await _ground(boat.position)
	_check("点深海实体进入真实拾取页", _active() and _fits() and panel.data.skimmer.phase == "picking")
	await _shot("picking")
	_check("沉船按3格整件进机舱", _seek(func(row): return row.cargo == {"wet_wreck": 1}, 100))
	boat = _boat()
	game._refresh_workshop()
	await _frame()
	_check("返航货物未提前卸料也未入总库", boat.submerged and boat.deep_remaining == 7
		and ui.hold(boat).contains("3格") and panel.data.water.station.input == 0 and sim.state.material_count("metal") == goods)
	await _shot("cargo")
	await _panel(250, 135)
	_check("深水有货召回不丢件", not _boat().working and _boat().phase == "returning" and _boat().cargo == boat.cargo)
	var surfaced := _seek(func(row): return not row.submerged, 500)
	boat = _boat()
	game._refresh_workshop()
	await _frame()
	_check("驶回浅水精确上浮，转子仍供本趟返程", surfaced and boat.target_deep and not ui.voyage(boat).contains("潜航")
		and boat.cargo == {"wet_wreck": 1} and ui.rates(boat).x == boat.deep_edge_ticks)
	await _shot("surfaced")
	var landed := _seek(func(row): return row.phase == "idle", 1000)
	game._refresh_workshop()
	await _frame()
	var f: Dictionary = panel.data.water.station
	_check("到泊口后整件入站3/6，仍未进入总仓", landed and _boat().cargo.is_empty() and f.input == 3 and f.limit == 6
		and f.used == 0 and sim.state.material_count("metal") == goods)
	await _shot("station")
	sim.advance_to(sim.state.tick + 65)
	game._refresh_workshop()
	await _frame()
	_check("拆解后原水域站出料未自动领取", panel.data.water.station.output == {"metal": 4, "plastic": 1}
		and sim.state.material_count("metal") == goods)
	await _panel(80, 135)
	await _panel(251, 115)
	_check("旧水域页正常领取一次", sim.state.material_count("metal") == goods + 4)
	var loaded := Simulation.new()
	_check("重进保留改装、停机与深浅计数", SaveManager.load_into(loaded) and loaded.snapshot() == sim.snapshot()
		and loaded.query().skimmer.rotor == ROTOR and not loaded.query().skimmer.working and loaded.query().skimmer.deep_remaining == 7)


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
	sim.state.industry.discovered["casing"] = true
	sim.state.industry.discovered["precision_rotor"] = true
	sim.state.industry.products = {CASING: 1, COMMON: 1, ROTOR: 2}
	sim.state.add_materials(W.FLOAT)
	sim.state.add_materials(W.DIVE)
	await _shop()
	if not failed:
		await _refit()
	if not failed:
		await _dive()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
