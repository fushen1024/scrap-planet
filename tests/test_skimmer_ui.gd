extends "res://tests/test_relocation_ui.gd"

## 隔离岸站夹具只预置制造材料和双品质外壳；造船、开停、回收走正式触屏。
const W := WorldState.Water
const CASING := "casing/3"


func _shot(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _frame()
	await RenderingServer.frame_post_draw
	var filename := "res://dist/skimmer-ui-%s-%d.png" % [label, DisplayServer.window_get_size().x]
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _tap(x: int, y: int, finger := 0) -> void:
	_touch(game._hud.get_transform() * (game._workshop._origin() + Vector2(x, y)), finger)


func _boat() -> Dictionary:
	return sim.query({"kind": "skimmer"})


func _active() -> bool:
	var panel := game._workshop
	return panel.visible and panel.get("skimmer") != null and panel.get("skimmer").active


func _locate(pos: Vector2) -> void:
	sim.state.robot.pos = pos
	game._hud.refresh(sim.query())
	game._update_camera(true)
	game._camera.force_update_scroll()
	await _frame()


func _entry() -> void:
	var panel := game._workshop
	_touch(game._hud.get_transform() * game._hud.workshop_rect().get_center())
	await _frame()
	await _panel(172, 94)
	_check("回收旧入口进入水域装备", panel.tab == 9 and _fits())
	await _shot("water")
	await _panel(253, 167)
	_check("水域装备有独立水面机入口", _active() and _fits())
	if failed:
		return
	await _panel(250, 135)
	_check("未装浮航不可预览", panel.get("skimmer").pending.is_empty() and not _boat().installed)
	await _shot("locked")
	await _panel(45, 167)
	_check("回水域页保留原装备与收取", not _active() and panel.visible and panel.tab == 9)
	await _panel(252, 50)
	_check("原浮航安装和费用正常", panel.data.water.gear == 1 and sim.state.material_count("metal") == 0)
	await _panel(191, 16)
	await _panel(113, 16)
	_check("新水面机不伪造本区陆地机", panel.tab == 7 and panel.data.fleet.is_empty())
	await _shot("fleet")
	await _panel(253, 167)
	await _panel(250, 135)
	_check("机队入口同页，未靠岸不可预览", _active() and not _boat().within_range
		and panel.get("skimmer").pending.is_empty())
	await _panel(45, 167)
	_check("从机队返回仍为机队页", not _active() and panel.tab == 7)
	await _panel(284, 16)

func _blocked() -> bool:
	var original := sim.snapshot()
	var digest := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	var staging := SaveManager.path(SaveManager.TEMP)
	if not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(staging) != OK:
		return false
	await _panel(250, 135)
	DirAccess.remove_absolute(staging)
	return sim.snapshot() == original and digest == FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) \
			and _active() and game._workshop.notice.contains("保存失败")


func _build() -> void:
	var panel := game._workshop
	await _locate(W.SHORE + Vector2.DOWN)
	await _ground(W.SHORE)
	await _panel(253, 167)
	var ui = panel.get("skimmer")
	_check("真实站点进入浮航可造页，工作船未出现", _active() and _boat().within_range
		and sim.query().skimmer.is_empty() and _fits())
	if failed:
		return
	await _panel(38 + 59 * 3, 99)
	_check("明确选择史诗防水外壳", ui.grade == 3 and panel.data.skimmer == _boat())
	await _shot("choose")
	var before := sim.snapshot()
	_tap(250, 135)
	_tap(250, 135, 2)
	await _frame()
	var quote := sim.query({"kind": "skimmer_quote", "request": {"action": "build", "casing": CASING}})
	_check("未画确认单，双指只预览不扣料", not quote.is_empty() and ui.pending == quote and sim.snapshot() == before and _fits())
	if failed:
		print(quote, " ", _boat(), " ", panel.notice)
		return
	await _shot("review")
	await _panel(80, 135)
	_check("明确取消不消费", ui.pending.is_empty() and sim.snapshot() == before)
	await _panel(250, 135)
	sim.state.industry.products[CASING] += 1
	game._refresh_workshop()
	await _frame()
	_check("实际存量变化使旧单作废", ui.pending.is_empty() and not _boat().installed and panel.notice.contains("变化"))
	sim.state.industry.products[CASING] -= 1
	game._refresh_workshop()
	await _frame()
	await _panel(250, 135)
	await _panel(45, 167)
	_check("未确认离开不造船，报价清空", not _active() and ui.pending.is_empty() and sim.snapshot() == before)
	await _panel(253, 167)
	await _panel(38 + 59 * 3, 99)
	await _panel(250, 135)
	_check("建造保存失败不扣件或显示成功", await _blocked() and not _boat().installed and ui.pending.is_empty())
	await _panel(38 + 59 * 3, 99)
	await _panel(250, 135)
	_tap(250, 135)
	_tap(250, 135, 2)
	await _frame()
	var boat := _boat()
	_check("双触确认只建一艘，精确扣1件且未自动启航", boat.installed and boat.grade == 3 and not boat.working
		and boat.phase == "idle" and boat.dock == boat.position and boat.cargo.is_empty()
		and sim.state.industry.products == {"casing/0": 1, CASING: 1} and _fits())
	if failed:
		print(boat, " ", panel.notice)
		return
	_check("水域分层与岸站副本可信", boat.remaining == 15 and panel.data.water.remaining == 23 and panel.data.fleet.is_empty())
	await _shot("idle")
	await _panel(285, 16)
	await _shot("dock")
	_touch(game.get_canvas_transform() * (boat.position * WorldView.TILE))
	await _frame()
	_check("地图实体直达水面作业，旧岸站未被替代", _active() and panel.tab == 9)


func _step_ticks(count: int) -> void:
	for i in count:
		game._process(1.0 / 30)


func _sail() -> void:
	var panel := game._workshop
	_check("启航保存失败留在泊点", await _blocked() and not _boat().working)
	_tap(250, 135)
	_tap(250, 135, 2)
	await _frame()
	_step_ticks(6)
	await _frame()
	var boat := _boat()
	_check("双指启航后只切换一次，真实非瞬移出航", boat.working and boat.phase == "outbound" and boat.position.x < boat.dock.x
		and boat.cargo.is_empty() and sim.query().skimmer.position == boat.position)
	if failed:
		print(boat, " ", panel.notice)
		return
	await _shot("outbound")
	await _panel(285, 16)
	await _locate(boat.dock)
	await _shot("world")
	for i in 200:
		if _boat().phase == "picking":
			break
		_step_ticks(1)
	_check("有拾取耗时，未提前结算", _boat().phase == "picking" and _boat().remaining == 15)
	await _shot("picking")
	for i in 40:
		if not _boat().cargo.is_empty():
			break
		_step_ticks(1)
	boat = _boat()
	_check("首件漂流桶只在机舱，玩家货舱与材料未变化", boat.phase == "returning" and boat.cargo == {"wet_drum": 1}
		and boat.remaining == 14 and sim.state.cargo.is_empty() and sim.state.water.station.input.is_empty()
		and sim.state.material_count("metal") == 0)
	if failed:
		print(boat)
		return
	_touch(game.get_canvas_transform() * (boat.position * WorldView.TILE))
	await _frame()
	_check("点击返航实体显示准确位置与载货", _active() and panel.data.skimmer.cargo == boat.cargo and panel.data.skimmer.position == boat.position)
	await _shot("cargo")
	_check("载货返航时保存失败，继续保有原货和指令", await _blocked() and _boat().cargo == boat.cargo and _boat().working)
	await _panel(250, 135)
	_check("召回只停新作业，已取货仍在返航", not _boat().working and _boat().phase == "returning" and _boat().cargo == boat.cargo)
	if failed:
		return
	for i in 200:
		if not sim.state.water.station.input.is_empty():
			break
		_step_ticks(1)
	boat = _boat()
	await _frame()
	_check("到2格泊口才进水域站，未直接入库", boat.position == boat.dock and boat.cargo.is_empty()
		and sim.state.water.station.input == {"wet_drum": 1} and sim.state.material_count("metal") == 0)
	await _shot("delivered")
	_step_ticks(65)
	await _frame()
	_check("首件只拆解一次，停机后不再采集", _boat().remaining == 14 and _boat().phase == "idle"
		and panel.data.water.station.output == {"metal": 1, "plastic": 2} and sim.state.material_count("metal") == 0)
	await _shot("ready")
	await _panel(80, 135)
	_check("前往原水域页，不自动领料", not _active() and panel.tab == 9 and sim.state.material_count("metal") == 0)
	await _panel(251, 115)
	_check("原收取按钮实际领取一次", panel.data.water.station.used == 0 and sim.state.material_count("metal") == 1
		and sim.state.material_count("plastic") == 2 and _boat().remaining == 14)
	var loaded := Simulation.new()
	_check("重开保留水面机、首件与待命状态", SaveManager.load_into(loaded) and loaded.snapshot() == sim.snapshot()
		and loaded.query().skimmer.position == boat.dock)

	sim = loaded
	game._start_session(sim)


func _blackout() -> void:
	var panel := game._workshop
	var power := {"type": "set_power", "payload": {"source_id": "starter", "enabled": false}}
	_check("重开后可关掉初始电源", sim.submit(power).ok)
	await _ground(W.SHORE)
	await _panel(253, 167)
	await _panel(250, 135)
	_check("水域站断电仍可开船", _active() and _boat().working)
	if failed:
		print(panel.tab, " ", _boat())
		return
	for i in 50:
		sim.advance_to(sim.state.tick + 60)
		if _boat().phase == "blocked":
			break
	game._refresh_workshop()
	await _frame()
	await _panel(45, 167)
	await _panel(253, 167)
	var boat := _boat()
	var station: Dictionary = panel.data.water.station
	_check("靠泊时停电，满站不吞货", boat.phase == "blocked" and boat.position == boat.dock
		and not boat.cargo.is_empty() and station.used == 0 and station.input == station.limit and panel.data.power.efficiency == 0)
	if failed:
		print(boat, " ", station)
		return
	var ui = panel.get("skimmer")
	_check("电网停摆显示停电而非收取空出料", ui.has_method("station_status") and ui.station_status(station, panel.data.power).contains("停电"))
	await _shot("blocked")
	await _panel(250, 135)
	_check("泊口等待时可以召回，保留原货", not _boat().working and _boat().cargo == boat.cargo)
	power.payload.enabled = true
	_check("电源可重新开启", sim.submit(power).ok)
	sim.advance_to(sim.state.tick + 65)
	game._refresh_workshop()
	await _frame()
	_check("复电后余货只卸一次，收船停航", _boat().phase == "idle" and _boat().cargo.is_empty()
		and not _boat().working and _boat().remaining == boat.remaining and sim.state.material_count("metal") == 1)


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
	sim.state.industry.products = {"casing/0": 1, CASING: 2}
	sim.state.add_materials(W.FLOAT)
	await _locate(Vector2(7.5, 29.5))
	await _entry()
	if not failed:
		await _build()
	if not failed:
		await _sail()
	if not failed:
		await _blackout()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
