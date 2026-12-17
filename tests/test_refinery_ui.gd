extends "res://tests/test_harvester_ui.gd"

## 正常清理、建仓、制件、售料、种养和收获。选址和支付走游戏实际输入。
func _picture(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	var filename := "res://dist/refinery-ui-" + key + "-" + str(DisplayServer.window_get_size().x) + ".png"
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _station() -> Dictionary:
	return panel.data.refinery


func _project(p: Vector2) -> Vector2:
	return game.get_canvas_transform() * (p * WorldView.TILE)


func _hud_tap(box: Rect2, twice := false) -> void:
	var p := game._hud.get_transform() * box.get_center()
	game._press(p, 1)
	if twice:
		game._press(p, 2)
	await _frame()


func _spot(kit := "") -> Vector2:
	# 只查询可见、手可点的地块，不指定或修改地图。
	for x in ([-5, -4, -6, -3, -7, 3, 4, 5, 6] if kit != "" else [4, 5, 3, 6, 2, 1, -2]):
		for y in [1, 0, 2, 3, -1, -2]:
			var p := Vector2(sim.state.robot.pos).floor() + Vector2(x + 0.5, y + 0.5)
			if not Rect2(Vector2(15, 44), game._hud.size - Vector2(30, 80)).has_point(game._ui_point(_project(p))):
				continue
			var q := {"kind": "placement", "position": p} if kit == "" \
				else {"kind": "refinery_build_quote", "position": p, "kit": kit}
			if not sim.query(q).is_empty():
				return p
	return Vector2.INF


func _supply() -> bool:
	await _shop()
	await _tap(42, 167)
	await _tap(35, 135)
	await _tap(52, 135)
	_check(panel.refinery.active and not _station().installed and panel.refinery.grade == -1,
		"纤维菜单进入精炼站，不冒充已持有套件")
	await _tap(250, 135)
	_check(panel.visible and not game._placing, "无可用件不能选址")
	await _picture("empty")
	await _tap(284, 16)
	if not _run_region(false, true):
		return false
	game._update_camera(true)
	game._camera.force_update_scroll()
	game._hud.refresh(sim.query())
	game._announce_region()
	game._hud._process(game._hud.BANNER_IN)
	_check("陆地原废已清" in game._hud._banner_sub and "99%" not in game._hud._banner_sub,
		"地名条如实标注本地原废已清，不用恢复率替代")
	await _frame()
	await _picture("cleared")
	game._hud._banner_t = -1
	await _shop()
	await _tap(62, 16)
	await _tap(190, 135)
	for i in 2:
		for x in [51, 154, 253]:
			await _tap(x, 45)
			await _tap(240, 134)
	_check(panel.data.used == 2 and panel.data.products.keys().all(func(k): return k.begins_with("factory_kit/")),
		"真实工业链制出两件套件")
	await _tap(191, 16)
	await _tap(151, 16)
	await _tap(60, 135)
	var depot := _spot()
	if not depot.is_finite() or not game._placing:
		print("建仓条件", depot, " ", panel.data)
		return false
	game._press(_project(depot), 1)
	await _frame()
	await _hud_tap(game._hud.confirm_rect())
	_check(panel.data.depots.size() == 1 and panel.data.depots[0].pos == depot,
		"实物建仓，普通场未连接不冒充树脂专线")
	for id in ["metal", "organic", "plastic"]:
		var n := sim.state.material_count(id)
		if n > 0 and not sim.submit({"type": "trade", "payload": {"action": "sell", "id": id, "quantity": n}}).ok:
			return false
	game._refresh_workshop()
	await _tap(284, 16)
	# 移近可用空格，预览与仓库都落在可视区中间，不被 HUD 遮住。
	if not _walk(depot + Vector2.UP * 2, 0.6):
		return false
	_step(Vector2.ZERO)
	game._update_camera(true)
	game._camera.force_update_scroll()
	await _shop()
	await _tap(42, 167)
	for i in 3:
		await _tap(55 + i * 98, 61)
		for j in [0, 2, 1][i]:
			await _tap(74, 105)
		await _tap(144, 105)
		await _tap(248, 105)
	for i in 4:
		await _advance(30 * (240 if i == 0 else 90))
		await _tap(159, 135)
	_check(panel.data.ecology.plant_fiber == 12, "实际种养和收获取得 12 份纤维")
	await _tap(35, 135)
	await _picture("entry")
	await _tap(52, 135)
	return panel.refinery.active and not _station().kits.is_empty() and panel.data.ecology.plant_fiber == 12


func _build() -> bool:
	var keys: Array = _station().kits.keys()
	keys.sort()
	var kit: String = keys.back()
	var grade := int(kit.get_slice("/", 1))
	var button := 38 + 59 * grade
	var before := sim.snapshot()
	var count: int = panel.data.products[kit]
	var coins: int = panel.data.coins
	await _tap(button, 98)
	await _picture("kit")
	await _tap(250, 135)
	var spot := _spot(kit)
	_check(game._layout_kind == "refinery" and spot.is_finite(), "套件选择进入真实地图选址")
	if not spot.is_finite():
		return false
	var depot: Vector2 = panel.data.depots[0].pos
	game._press(_project(depot), 1)
	await _frame()
	_check(game._pending_layout.is_empty() and game._hud.layout_warning and before == sim.snapshot(),
		"仓位冲突标红，不生成确认")
	await _picture("invalid")
	game._press(_project(spot), 1)
	game._press(game._hud.get_transform() * game._hud.confirm_rect().get_center(), 2)
	await _frame()
	var quote := sim.query({"kind": "refinery_build_quote", "kit": kit, "position": spot})
	_check(game._world_view.layout_preview.get("position") == spot and game._pending_layout.get("payload") == quote
		and game._hud.layout_confirm_drawn and before == sim.snapshot(), "显示 3×3 实际选址和指定档，未画报价前禁止同帧支付")
	await _picture("preview")
	await _hud_tap(game._hud.cancel_rect())
	_check(panel.refinery.active and not game._placing and game._joystick.visible
		and before == sim.snapshot(), "取消选址还原控制，不吞套件")
	for fault in [true, false]:
		await _tap(button, 98)
		await _tap(250, 135)
		game._press(_project(spot), 1)
		await _frame()
		var staging := SaveManager.path(SaveManager.TEMP)
		if fault and (not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(staging) != OK):
			return false
		await _hud_tap(game._hud.confirm_rect(), true)
		if fault:
			DirAccess.remove_absolute(staging)
			_check(panel.notice.contains("保存失败") and before == sim.snapshot(), "建站写盘失败，不吞套件")
	_check(panel.refinery.active and _station().installed and not _station().enabled
		and _station().kit == kit and _station().position == spot and panel.data.coins == coins
		and panel.data.products.get(kit, 0) == count - 1, "实扣所选套件一件，初装停机")
	if not _station().installed:
		return false
	await _picture("built")
	await _tap(284, 16)
	_check(sim.query().refinery.position == spot and sim.query().refinery.route.is_empty(), "只显示真实精炼站，不虚构运输线")
	_check(_walk(_station().port + Vector2.DOWN, 0.6), "真实移动到站口附近")
	_step(Vector2.ZERO)
	game._hud.refresh(sim.query())
	game._update_camera(true)
	game._camera.force_update_scroll()
	await _frame()
	await _picture("world")
	game._press(_project(spot) - Vector2(0, 12), 1)
	await _frame()
	_check(panel.visible and panel.refinery.active, "点真站直达控制页")
	return panel.visible and panel.refinery.active


func _refine() -> void:
	var before := sim.snapshot()
	await _tap(166, 105)
	await _tap(56, 105)
	await _tap(210, 105)
	_check(panel.refinery.keep == 9 and panel.refinery.enabled and before == sim.snapshot(),
		"保护量和开关预编辑不影响运行")
	await _tap(270, 105, true)
	await _advance(12)
	_check(_station().input == 3 and _station().job.remaining == 78 and panel.data.ecology.plant_fiber == 9
		and panel.data.power.refinery_lines == 1, "真实扣纤维、供电并精炼")
	await _picture("running")
	await _tap(210, 105)
	await _tap(270, 105)
	await _advance(100)
	_check(not _station().enabled and _station().job.get("remaining") == 78, "停机保留已扣在制")
	await _tap(210, 105)
	await _tap(270, 105)
	await _advance(240)
	_check(_station().output == 3 and panel.data.ecology.bio_resin == 0 and _station().input == 0,
		"保底 9 生效，出料箱不算仓库库存")
	await _picture("waiting")
	await _tap(52, 135, true)
	_check(_station().output == 0 and panel.data.ecology.bio_resin == 3, "手动取货只结一次本地箱")
	await _tap(23, 105)
	await _tap(270, 105)
	await _advance(200)
	_check(_station().output == 6 and panel.data.ecology.bio_resin == 3 and panel.data.ecology.plant_fiber == 3,
		"无人领取时满箱停机，不继续扣料")
	await _picture("full")


func _dedicated_continue() -> bool:
	# 停在首包半途且末批仍在制；时钟仅在测试目录可推进。
	game._open_slots()
	var menu := game._slots
	if not menu.visible or not SaveManager.set_test_time(1700000030):
		return false
	game._press(menu.slot_rect(1).get_center(), 2)
	await _frame()
	for i in 2000:
		if menu.offline.phase != &"running":
			break
		game._process(1.0 / 60.0)
		if i % 20 == 19:
			await _frame()
	await _frame()
	var report: Dictionary = menu.offline.report
	_check(menu.offline.phase == &"done" and report.get("refined") == 1
		and report.get("refinery_deliveries") == 3 and report.shipped == 3
		and report.material_delta.get("bio_resin") == 9, "实际继续报表区分新炼一批、三趟到仓和九份入库")
	if report.is_empty():
		return false
	await _picture("report")
	await _hud_tap(menu.offline_next_rect())
	_check(menu.offline.page == 1 and menu.offline.rows.size() == 1 and menu.offline.rows[0].name == "生物树脂",
		"库存页只显示根库存净变化")
	await _picture("net")
	await _hud_tap(menu.offline_next_rect())
	_check(menu.offline.page == 2, "真实结算专线统计独立分页")
	await _picture("dedicated")
	await _hud_tap(menu.offline_accept_rect())
	sim = game.sim
	panel = game._workshop
	await _shop()
	await _tap(42, 167)
	await _tap(35, 135)
	await _tap(52, 135)
	return panel.refinery.active


func _transport() -> bool:
	var before := sim.snapshot()
	var coins: int = panel.data.coins
	await _tap(250, 135, true)
	var route := sim.query({"kind": "refinery_route", "index": 0})
	_check(game._layout_kind == "refinery_route" and not route.is_empty() and game._pending_layout.get("payload") == route
		and game._world_view.layout_preview.get("path") == route.path and before == sim.snapshot(),
		"仓库专线用真实格价与运输延时，双触不能直接支付")
	if route.is_empty() or game._pending_layout.is_empty():
		print("route ", route, " coins ", coins, " ", panel.notice, " ", game._hud.layout_prompt)
		return false
	_check(game._hud.get("refinery_path") == route.path, "地表专线图按实报价完整路径绘制")
	await _picture("route")
	await _hud_tap(game._hud.cancel_rect())
	_check(panel.refinery.active and before == sim.snapshot(), "取消专线不收费")
	_check(game._hud.get("refinery_path") == [], "取消后专线示意清空")
	await _tap(250, 135)
	var staging := SaveManager.path(SaveManager.TEMP)
	if not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(staging) != OK:
		return false
	await _hud_tap(game._hud.confirm_rect())
	DirAccess.remove_absolute(staging)
	_check(panel.notice.contains("保存失败") and before == sim.snapshot() and _station().route.is_empty(),
		"接线存盘失败，不保留假线路或扣币")
	await _tap(250, 135)
	await _hud_tap(game._hud.confirm_rect(), true)
	_check(panel.data.coins == coins - route.price and _station().route.path == route.path,
		"确认后按真实路长只付一次")
	await _advance(maxi(1, mini(40, floori(route.ticks / 2.0))))
	_check(_station().packet == 3 and _station().remaining > 0 and panel.data.ecology.bio_resin == 3,
		"在途不冒充已入库")
	await _picture("transit")
	before = sim.snapshot()
	await _tap(250, 135, true)
	_check(before == sim.snapshot() and panel.refinery.pending.is_empty(), "在途不能断线")
	await _tap(284, 16)
	await _picture("packet")
	if not await _dedicated_continue():
		return false
	_check(_station().packet == 0 and _station().output == 0 and panel.data.ecology.bio_resin == 12,
		"逐包送达，库存与实收相符")
	await _picture("arrived")
	await _tap(191, 16)
	await _tap(151, 16)
	await _tap(252, 76)
	_check(panel.visible and not game._placing and panel.data.refinery_index == 0,
		"已绑定仓库禁止在物流页移仓，需明确断线")
	await _picture("bound")
	await _tap(191, 16)
	await _tap(109, 16)
	await _tap(42, 167)
	await _tap(35, 135)
	await _tap(52, 135)
	before = sim.snapshot()
	await _tap(250, 135, true)
	_check(panel.refinery.pending == _station().disconnect_quote and before == sim.snapshot(), "断线前再次说明不退款")
	await _picture("disconnect")
	await _tap(52, 135)
	_check(panel.refinery.pending.is_empty() and before == sim.snapshot(), "取消断线保留线路")
	await _tap(250, 135)
	await _tap(250, 135, true)
	_check(_station().route.is_empty() and panel.data.coins == coins - route.price, "明确断线不退费")
	return true


func _dedicated_report() -> void:
	# 无净增也能按批次查看精炼活动；不把站内出料混充仓库净增。
	var report := preload("res://scenes/game/offline_report_panel.gd").new()
	report.show_report({"credited_seconds": 4, "capped": false, "refined": 1,
		"refinery_deliveries": 0, "material_delta": {}, "product_delta": {}})
	report.turn(1)
	_check(report.page == 1 and report.rows.is_empty(), "专线报告无库存变化仍可查看，不造虚假流水")
	report.turn(1)
	_check(report.page == 0, "专线明细与概览往返")


func _flow() -> void:
	var initial := SaveManager.start_slot(1, "new", ConfigLoader.DEFAULT_WORLD_SEED)
	if not initial.ok:
		_check(false, "新建隔离测试世界")
		return
	game._start_session(initial.simulation)
	sim = game.sim
	panel = game._workshop
	await _frame()
	_dedicated_report()
	var exists: bool = panel.get("refinery") != null
	_check(exists, "有可触控的精炼站面板")
	if not exists:
		return
	if not await _supply() or not await _build():
		_check(false, "实物流程可跑通")
		return
	await _refine()
	if not await _transport():
		_check(false, "路线可跑通")
		return
	var loaded := Simulation.new()
	_check(SaveManager.load_into(loaded) and loaded.snapshot() == sim.snapshot(), "重开保留精炼站、出货、停开及断线状态")
