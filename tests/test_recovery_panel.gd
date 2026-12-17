extends "res://tests/test_ecology_ui.gd"

const AtlasDriver := preload("res://tests/world42_atlas_driver.gd")

## 耗尽世界为前置夹具。之后两点均走正常移动、手动勘测，种植至采收全无注资。
func _picture(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	var filename := "res://dist/recovery-panel-" + key + "-" + str(DisplayServer.window_get_size().x) + ".png"
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _order() -> Dictionary:
	return sim.query({"kind": "recovery_order"})


func _bank() -> void:
	await _shop()
	await _tap(42, 167)


func _ordinary() -> void:
	await _bank()
	var before := sim.snapshot()
	await _tap(155, 167)
	_check(panel.ecology.service.is_empty() and not panel.data.recovery_order.available
		and sim.snapshot() == before, "未清空的普通世界不出现复育委托，不给苗")
	await _tap(35, 135)
	_check(panel.ecology.service == "fiber" and panel.data.fiber_offer.available == 0,
		"在生态园可查纤维实价，空仓不会变成原料商店")
	await _tap(250, 135)
	_check(sim.snapshot() == before, "没有采收成果时不能凭空卖出")
	await _tap(42, 167)
	_check(panel.ecology.service.is_empty() and panel.ecology.active, "纤维页可返回原生态园")
	await _tap(284, 16)


func _reload() -> bool:
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok:
		return false
	game._start_session(opened.simulation)
	sim = game.sim
	panel = game._workshop
	game._hud._banner_t = -1
	await _frame()
	return true


func _move_to_site(order: Dictionary) -> bool:
	grid.region = Rect2i(0, 0, sim.map.width, sim.map.height)
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	grid.update()
	for y in range(sim.map.height):
		for x in range(sim.map.width):
			var cell := Vector2i(x, y)
			grid.set_point_solid(cell, sim.map.is_cell_blocked(cell))
	last_dir = Vector2.ZERO
	velocity = Vector2.ZERO
	var arrived := _walk(order.target, order.range * 0.6)
	_step(Vector2.ZERO)
	game._process(1.0 / 30)
	game._update_camera(true)
	await _frame()
	return arrived and _order().ready


func _aim() -> void:
	await _bank()
	var order := _order()
	var before := sim.snapshot()
	_check(order.available and not order.ready and order.stage == 0 and order.assets == 0
		and panel.data.recovery_order == order, "清空耗尽后才出现真实委托")
	_check(game._hud.has_method("native_status") and game._hud.native_status() == "陆地原废已清"
		and not sim.query({"kind": "planet"}).complete, "原废已清不是星球完成，消除剩零却显示 99% 的歧义")
	await _picture("available")
	# 仅模拟底部存在占位回执，不能挡住已满足条件的入口。
	panel.notice = "已有一条回执"
	panel.queue_redraw()
	await _frame()
	await _tap(155, 167, true)
	_check(panel.ecology.service == "survey" and before == sim.snapshot(), "原有提示不遮挡委托，查看不等于接受或完成")
	if panel.ecology.service != "survey":
		return
	await _picture("offer")
	await _tap(250, 135)
	_check(not panel.visible and game._hud.get("survey").target == order.target and before == sim.snapshot(),
		"前往仅标出地点，不能瞬移或领取")
	await _picture("tracking")
	game._press(game._hud.survey_rect().get_center(), 1)
	await _frame()
	_check(panel.ecology.service == "survey" and panel.visible, "方向提示可重开本地勘测委托")
	await _tap(55, 135)
	_check(game._hud.get("survey").is_empty() and before == sim.snapshot() and panel.ecology.service.is_empty(),
		"取消追踪不破坏可用委托或预支苗种")
	await _tap(155, 167)
	await _tap(250, 135)


func _visit(index: int) -> bool:
	var order := _order()
	if not await _move_to_site(order):
		_check(false, "摇杆输入到达现场 " + str(index))
		return false
	_check(_order().stage == index and sim.state.industry.coins == 0 and game._hud.get("survey").ready,
		"实驾抵达第 %d 点不自动勘测、不发钱" % (index + 1))
	var expected := game._ui_point(game.get_canvas_transform() * (order.target * WorldView.TILE))
	_check(game._hud.get("survey_mark") != null and game._hud.get("survey_mark").distance_to(expected) < 0.1,
		"勘测圈匹配相机跟随后的实际目标格")
	if index == 1:
		_check(not game._hud.is_banner_playing(), "回岸后追踪优先，临时地名条不能遮住勘测按钮")
	await _picture("arrival" + str(index))
	game._press(game._hud.survey_rect().get_center(), 1)
	await _frame()
	await _picture("review" + str(index))
	var before := sim.snapshot()
	var staging := SaveManager.path(SaveManager.TEMP)
	var blocked := SaveManager.is_test_directory() and DirAccess.make_dir_absolute(staging) == OK
	if blocked:
		await _tap(250, 135, true)
		DirAccess.remove_absolute(staging)
	_check(blocked and panel.notice.contains("保存失败") and before == sim.snapshot(),
		"第 %d 点磁盘失败，退回已确认前的状态" % (index + 1))
	await _tap(250, 135, true)
	_check(panel.ecology.service == "survey" and _order().stage == index + 1
		and sim.state.industry.coins == 0 and game._hud.get("survey").is_empty(),
		"双指显式勘测第 %d 点仅一次，无金钱进账" % (index + 1))
	if index == 0:
		_check(_stock(0) + _stock(1) + _stock(2) == 0 and panel.notice.contains("首点"),
			"首点有回执无奖励")
		await _picture("first")
		await _tap(250, 135)
		_check(not panel.visible and game._hud.get("survey").target == _order().target,
			"玩家自行选择前往第二点")
		if not await _reload():
			_check(false, "首点重开")
			return false
		_check(_order().stage == 1 and game._hud.get("survey").is_empty(), "重开保留首点进度，不自动接管追踪")
		await _switch_bank(1)
		await _tap(155, 167)
		_check(_order().reason == &"wrong_bank" and panel.ecology.service.is_empty() and _order().stage == 1,
			"调查中途去对岸不能接第二单，不丢失已完成的首点")
		await _switch_bank(0)
		await _tap(155, 167)
		await _tap(250, 135)
	else:
		_check(_stock(0) == 1 and _stock(1) == 1 and _stock(2) == 2 and _count(0) + _count(1) + _count(2) == 0,
			"只给缺少的实物，不自动引种")
		await _picture("claimed")
		before = sim.snapshot()
		await _tap(250, 135)
		await _tap(42, 167)
		await _tap(155, 167)
		_check(panel.ecology.service.is_empty() and before == sim.snapshot(), "结单后不再出现入口，也不能重领")
	return true


## 通过可见小地图切岸。没有别的苗种时，不允许挪走原岸最后一组。
func _switch_bank(index: int) -> void:
	if panel.visible:
		await _tap(284, 16)
	game._press(Vector2(game._hud.size.x - 31, 65), 2)
	await _frame()
	await AtlasDriver.place(game._hud, index + 1)
	await AtlasDriver.action(game._hud, &"travel")
	await _frame()
	await _bank()


func _other_bank() -> void:
	await _switch_bank(1)
	var before := sim.snapshot()
	var row: Dictionary = panel.data.ecology.rows[0]
	_check(panel.data.ecology.level_id == 2 and panel.data.recovery_order.bank == 1
		and row.stock == 1 and row.get("reserved_founders") == 1,
		"异岸保留总持有，标明勘测岸需预留的最后一株")
	await _tap(248, 105, true)
	_check(before == sim.snapshot() and _count(0) == 0 and _stock(0) == 1,
		"勘测岸尚未起步时，对岸投放按钮不动用预留苗种")
	await _picture("reserved")
	await _switch_bank(0)
	_check(panel.data.ecology.level_id == 1 and _stock(0) == 1
		and panel.data.ecology.rows[0].get("reserved_founders", 0) == 0,
		"返回委托岸可自主投放，持有量不变")


func _grow(seconds: int) -> void:
	sim.advance_to(sim.state.tick + seconds * Simulation.STEPS_PER_SECOND)
	game._refresh_workshop()
	await _frame()


func _harvest() -> void:
	await _tap(55, 61)
	await _tap(248, 105)
	await _tap(155, 61)
	await _tap(248, 105)
	await _grow(121)
	await _tap(255, 61)
	await _tap(74, 105)
	await _tap(248, 105)
	await _grow(181)
	_check(_count(0) > 8 and _count(1) >= 4 and _count(2) >= 4 and panel.data.ecology.harvestable >= 3,
		"自种草、花，满足宿主再放归蝶；自然增殖可采收")
	await _tap(159, 135)
	_check(sim.state.material_count("plant_fiber") == 3 and sim.state.industry.coins == 0,
		"收获实际余量，不自动售卖")
	await _picture("harvest")
	await _tap(35, 135)
	var offer: Dictionary = panel.data.fiber_offer
	_check(offer.available == 3 and offer.price > 0 and not offer.quote.is_empty(),
		"展示实有采收、单件价格和不可买入")
	await _picture("fiber")
	var staging := SaveManager.path(SaveManager.TEMP)
	var blocked := SaveManager.is_test_directory() and DirAccess.make_dir_absolute(staging) == OK
	if blocked:
		await _tap(250, 135, true)
		DirAccess.remove_absolute(staging)
	_check(blocked and panel.notice.contains("保存失败") and sim.state.material_count("plant_fiber") == 3
		and sim.state.industry.coins == 0, "纤维结算写盘失败不损失实物、不冒称售出")
	offer = panel.data.fiber_offer
	await _tap(250, 135, true)
	_check(sim.state.material_count("plant_fiber") == 2 and sim.state.industry.coins == offer.price
		and panel.data.fiber_offer.available == 2 and panel.notice.contains("售出"),
		"双指只售一份，按真实价格入账")
	_check(not game._hud.cargo_hint().contains("保存失败"), "面板重试成功后背景不残留失败提示")
	await _picture("sold")
	var before := sim.snapshot()
	game._on_industry_command({"type": "trade", "payload": offer.quote})
	_check(sim.snapshot() == before and panel.notice.contains("变化"), "持仓变化后旧报价不能再售")
	_check(await _reload() and sim.snapshot() == before and _order().stage == 2,
		"重开保留实得收入和不可重领的结单记录")


func _flow() -> void:
	var supported := game._hud.has_method("survey_rect") and panel.ecology.get("service") != null
	_check(supported, "生态园提供有条件的勘测入口和常驻只售纤维页")
	if not supported:
		return
	await _ordinary()
	SaveManager.use_test_directory()
	var source := preload("res://tests/test_recovery_integration.gd").exhausted(2024)
	if source == null or not SaveManager.save(source) or not await _reload():
		_check(false, "重开耗尽夹具")
		return
	await _aim()
	if failed > 0:
		return
	for index in 2:
		if not await _visit(index):
			return
	await _other_bank()
	await _harvest()
