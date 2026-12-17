extends "res://tests/test_planet_journey.gd"

## 10.1 逆境经营：20 陆区 + 西水走真实方向和指令，依次亏损买卖到只剩一株草种。
## 东岸勘测用屏幕触摸、拖动经玩家摇杆和正式工坊；生长等待加速推进正常模拟。
## 仅在 SaveManager.use_test_directory() 隔离槽重开，不给钱、不改地图、坐标或库存。
const MISSING := {"starflower": 1, "meadow_butterfly": 2}
const STARTER := {"fiber_grass": 1, "starflower": 1, "meadow_butterfly": 2}


func _main() -> void:
	var ok := await _run_shortage()
	_check(ok, "耗尽后调查只补缺苗，第一笔新现金来自真实生长和劳动")
	if is_instance_valid(game):
		game.free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == 33 else 1)


func _order() -> Dictionary:
	return sim.query({"kind": "recovery_order"})


func _eco() -> Dictionary:
	return sim.query({"kind": "ecology"})


func _wallet(cash: int, n := 0, metal := 0) -> bool:
	var w := sim.state
	return w.industry.coins == cash and w.industry.products.is_empty() and w.cargo.is_empty() \
			and w.material_count("plant_fiber") == n and w.material_count("metal") == metal \
			and w.materials.keys().all(func(k): return k in ["metal", "plant_fiber"] or w.material_count(k) == 0)


func _loss(id: String, n: int, ask: int, bid: int) -> bool:
	var w := sim.state
	var cash := w.industry.coins
	if w.material_count(id) != 0 or not _buy_material(id, n) or w.industry.coins != cash - n * ask \
			or w.material_count(id) != n:
		print("RESILIENCE buy failed ", id, " n=", n, " before=", cash, " after=", w.industry.coins, " actual=", w.material_count(id))
		return false
	var sale := _command("trade", {"action": "sell", "id": id, "quantity": n})
	print("RESILIENCE loss ", id, " n=", n, " before=", cash, " after=", w.industry.coins)
	return sale.ok and sale.data.price == bid * n and _wallet(cash - n * (ask - bid))


func _garden() -> bool:
	_tap_screen(game._hud.get_transform() * game._hud.workshop_rect().get_center())
	await _frame()
	await _panel(109, 16)
	await _panel(42, 167)
	return game._workshop.visible and game._workshop.ecology.active


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _frame()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/resilience-journey-" + label + ".png")


func _run_shortage() -> bool:
	if not _exhaust() or not _move(2):
		return false
	if not _check(_wallet(OLD_ROAD_SALE) and _eco().stock.is_empty() and _eco().quality == 10000 and _depleted(),
			"全星 1312+23 件沿真实接边路线拆卖得 6393 币，东岸无苗、原生物资耗尽"):
		return false
	var funded := _order()
	for n in [600, 200, 70, 25, 8, 3, 1]:
		if not _loss("metal", n, 10, 3):
			return false
	if not _check(_wallet(44) and _loss("organic", 3, 8, 2) and _wallet(26)
			and _loss("organic", 3, 8, 2) and _wallet(8),
			"来回交易 907 金属、6 有机，净亏 6385 币，原料归零且仍准确剩下 8 币"):
		return false
	if not await _boot() or not await _garden():
		return false
	await _panel(144, 105, true)
	var current := _order()
	print("RESILIENCE depleted tick=", sim.state.tick, " cash=", sim.state.industry.coins, " stock=", _eco().stock, " order=", current)
	if not _check(_wallet(0) and _eco().stock == {"fiber_grass": 1} and _eco().harvestable == 0 \
			and _reject("trade", {"action": "buy", "id": "metal"}) and _reject("harvest_fiber", {"world_seed": sim.state.world_seed, "level_id": 2, "species": "fiber_grass", "quantity": 1}),
			"工坊真买一株草种后无钱、无可售原料、未形成采收种群"):
		return false
	if not _check(funded.get("available") == false and current.get("available") == true \
			and current.grant == MISSING and current.stage == 0 and current.points.size() == 2,
			"富足时不出现委托，断供时只补缺少的一花二蝶"):
		return false
	return await _fieldwork(current) and await _revive()

func _finger(down: bool) -> void:
	var stick := game._joystick
	var event := InputEventScreenTouch.new()
	event.index = 3
	event.pressed = down
	event.position = stick.get_transform() * stick.idle_center()
	game._input(event)


func _walk_survey(point: Vector2, radius: float) -> bool:
	var start := sim.state.tick
	var path := AStarGrid2D.new()
	path.region = Rect2i(0, 0, sim.map.width, sim.map.height)
	path.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	path.update()
	for y in sim.map.height:
		for x in sim.map.width:
			var cell := Vector2i(x, y)
			path.set_point_solid(cell, sim.map.is_cell_blocked(cell))
	var waypoints := path.get_id_path(Vector2i(sim.state.robot.pos), Vector2i(point))
	if waypoints.is_empty() or game._workshop.visible:
		return false
	_finger(true)
	var stick := game._joystick
	var drag := InputEventScreenDrag.new()
	drag.index = 3
	for cell in waypoints:
		if sim.state.robot.pos.distance_to(point) < radius * 0.6:
			break
		var goal := Vector2(cell) + Vector2(0.5, 0.5)
		for frame in 100:
			var diff: Vector2 = goal - sim.state.robot.pos
			if diff.length() < 0.075:
				break
			if frame == 99 or not stick._active:
				print("寻路失败 ", sim.state.robot.pos, " goal=", goal)
				_finger(false)
				return false
			drag.position = stick.get_transform() * (stick.idle_center() + 12.0 * (diff * 4.0).limit_length())
			game._input(drag)
			game._process(1.0 / Simulation.STEPS_PER_SECOND)
	_finger(false)
	game._process(1.0 / Simulation.STEPS_PER_SECOND)
	await _frame()
	print("RESILIENCE WALK ", sim.state.robot.pos, " goal=", point, " ticks=", sim.state.tick - start)
	return not stick._active and sim._move_input == Vector2.ZERO and sim.state.tick > start \
			and sim.state.robot.pos.distance_to(point) <= radius


func _monitor() -> bool:
	_tap_screen(game._hud.get_transform() * game._hud.survey_rect().get_center())
	await _frame()
	return game._workshop.visible and game._workshop.ecology.service == "survey"


func _later() -> bool:
	# 已实地抵达第二点但尚未交，隔离槽模拟经过 60 秒。不能由读档过程代为领奖。
	if not SaveManager.save(sim):
		return false
	var start := sim.state.tick
	var pos: Vector2 = sim.state.robot.pos
	var receipt: Dictionary = sim.snapshot().recovery
	game.free()
	if not SaveManager.set_test_time(1700000060):
		return false
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	await _frame()
	var menu := game._slots
	_tap_screen(menu.get_transform() * menu.slot_rect(1).get_center())
	await _frame()
	for i in 200:
		if menu.offline.phase != "running":
			break
		game._process(1.0 / 60.0)
	if menu.offline.phase != "done" or menu.offline.report.coin_delta != 0:
		print("离线状态 ", menu.offline.phase, " ", menu.offline.report)
		return false
	await _frame()
	_tap_screen(menu.get_transform() * menu.offline_accept_rect().get_center())
	await _frame()
	game._audio_enabled = false
	game._vibration_enabled = false
	sim = game.sim
	print("RESILIENCE REOPEN ", start, " to ", sim.state.tick, " ", sim.snapshot().recovery)
	return not menu.visible and not game._workshop.visible and sim.state.tick == start + 1800 \
			and sim.state.robot.pos == pos and sim.snapshot().recovery == receipt and game._hud.survey.is_empty()


func _fieldwork(order: Dictionary) -> bool:
	if not _check(game._workshop.notice == "购入 1 份  -8 星际币" and game._workshop.data.recovery_order == order,
			"最后一笔草苗交易收据与可选委托同时可见"):
		return false
	await _photo("available")
	var original := sim.snapshot()
	if not _check(order.assets == 0 and order.cost == 34 and order.level_id == 2 and not order.ready \
			and order.quote.is_empty() and _reject("survey_recovery", {}),
			"缺额 34，未到第一点没有交付凭据"):
		return false
	await _panel(155, 167)
	if not _check(game._workshop.ecology.service == "survey" and sim.snapshot() == original,
			"无需关页重开，东岸生态园直接查看委托，不自动接受或补贴"):
		return false
	await _photo("offer")
	await _panel(250, 135)
	if not _check(not game._workshop.visible and game._hud.survey.target == order.target and original == sim.snapshot(),
			"前往只标方向，机器人不瞬移"):
		return false
	if not _check(await _walk_survey(order.target, order.range) and _order().ready and _order().stage == 0 and _wallet(0),
			"模拟触屏拖动摇杆到达首点，尚未提交前无进度"):
		return false
	await _photo("first")
	var old: Dictionary = _order().quote
	if not _check(not old.is_empty() and _live_step() and _reject("survey_recovery", old)
			and await _monitor(), "再过一步旧凭据失效，从地图指引返回现场办理"):
		return false
	old = _order().quote
	await _panel(250, 135, true)
	var first: Dictionary = sim.snapshot().recovery
	if not _check(first.stage == 1 and first.level_id == 2 and first.first_tick == sim.state.tick and _wallet(0)
			and _eco().stock == {"fiber_grass": 1} and _reject("survey_recovery", old),
			"首点双触只留一份记录，不送现金或苗"):
		return false
	if not _check(await _boot(false) and sim.snapshot().recovery == first and _order().target == order.points[1]
			and game._hud.survey.is_empty() and not game._workshop.visible and await _garden(),
			"不另行存盘直接重开，首点已确认，未强制追踪"):
		return false
	await _panel(155, 167)
	await _panel(250, 135)
	if not _check(await _walk_survey(order.points[1], order.range) and _order().ready and _order().stage == 1
			and _eco().stock == {"fiber_grass": 1}, "触屏摇杆抵达次点，仍待手动确认"):
		return false
	var second: Dictionary = _order().quote
	if not _check(not second.is_empty() and await _boot() and _order().ready and _reject("survey_recovery", second),
			"同世界同地点同步数重开，旧会话交付单不可重用"):
		return false
	second = _order().quote
	if not _check(await _later() and _order().ready and _order().stage == 1 and _reject("survey_recovery", second)
			and _eco().stock == {"fiber_grass": 1} and _wallet(0), "次点离线 60 秒后无人代领，当步新单才有效"):
		return false
	if not await _garden():
		return false
	await _panel(155, 167)
	var final_quote: Dictionary = _order().quote
	var before := sim.snapshot()
	await _photo("confirm")
	await _panel(250, 135, true)
	var expected: Dictionary = first.merged({"stage": 2, "claimed_tick": sim.state.tick, "grant": MISSING}, true)
	before.recovery = expected
	before.ecology.stock = STARTER.duplicate()
	print("RESILIENCE CLAIM ", sim.snapshot().recovery, " wallet=", sim.state.industry.coins, " stock=", _eco().stock)
	if not _check(sim.snapshot() == before and not _order().available and _wallet(0),
			"次点手动确认只补一花二蝶，除苗种和委托记录外整个世界不变"):
		return false
	await _photo("claimed")
	if not _check(_reject("survey_recovery", final_quote) and await _boot(false) and _wallet(0)
			and _eco().stock == STARTER and sim.snapshot().recovery == expected and _reject("survey_recovery", final_quote),
			"重复交、立即重开和再次交均无二次领取"):
		return false
	if not await _garden():
		return false
	await _panel(155, 167)
	return _check(game._workshop.ecology.service.is_empty() and _wallet(0) and _eco().stock == STARTER,
			"完单后入口退场，不再干扰正常经营")


func _populations() -> Array:
	return _eco().rows.map(func(row): return row.quantity)


func _grow(ticks: int) -> void:
	sim.advance_to(sim.state.tick + ticks)
	game._refresh_workshop()
	await _frame()


func _revive() -> bool:
	await _panel(55, 61)
	await _panel(248, 105)
	await _panel(155, 61)
	await _panel(248, 105)
	if not _check(_populations() == [1, 1, 0] and _eco().stock == {"meadow_butterfly": 2} and _wallet(0),
			"手动播草、植花各一株，不送成品"):
		return false
	var start := sim.state.tick
	await _grow(3600)
	await _panel(255, 61)
	await _panel(74, 105)
	await _panel(248, 105, true)
	if not _check(_populations() == [5, 3, 2] and _eco().stock.is_empty() and _wallet(0),
			"120 模拟秒自然生长至三株宿主才释放一对蝴蝶"):
		return false
	await _grow(5399)
	if not _check(_populations() == [10, 5, 3] and _eco().harvestable == 0 and _wallet(0),
			"草有余量但尚缺一只蝴蝶时仍不能采收"):
		return false
	await _grow(1)
	print("RESILIENCE MATURE ", sim.state.tick - start, " ticks ", _populations(), " surplus=", _eco().harvestable)
	if not _check(sim.state.tick == start + 9000 and _populations() == [11, 6, 4] and _eco().harvestable == 5,
			"总计 9000 模拟步，草花蝶 11/6/4，盈余五株"):
		return false
	await _panel(159, 135, true)
	if not _check(_populations() == [8, 6, 4] and _wallet(0, 3), "第一次采三，未替玩家售卖"):
		return false
	await _panel(159, 135)
	await _panel(159, 135)
	if not _check(_populations() == [6, 6, 4] and _wallet(0, 5) and _eco().harvestable == 0,
			"第二次仅采两株；第三次无余量，母株六株保留"):
		return false
	await _photo("harvest")
	await _panel(35, 135)
	var offer: Dictionary = game._workshop.data.fiber_offer
	if not _check(game._workshop.ecology.service == "fiber" and offer.available == 5 and offer.price == 2,
			"五份实物自愿出售，每份 2 币"):
		return false
	await _photo("outlet")
	for i in 5:
		await _panel(250, 135, true)
		if not _wallet((i + 1) * 2, 4 - i):
			print("出售后库存错误 ", i + 1, " ", sim.state.materials, " ", sim.state.industry.coins)
			return false
	await _panel(250, 135)
	if not _check(_wallet(10) and _reject("trade", offer.quote), "逐笔售完得 10 币，空仓与旧单不能再套现"):
		return false
	await _panel(42, 167)
	await _panel(109, 16)
	await _panel(245, 46, true)
	if not _check(_wallet(0, 0, 1) and _populations() == [6, 6, 4] and not _order().available,
			"用五份纤维实得的 10 币买一金属，钱包归零也不能再领"):
		return false
	print("RESILIENCE METAL ", sim.state.materials, " coins=", sim.state.industry.coins, " ", _populations())
	return _check(await _boot() and _wallet(0, 0, 1) and _depleted() and _populations() == [6, 6, 4]
			and not _order().available and _move(1) and not _order().available and _move(2) and _wallet(0, 0, 1)
			and _populations() == [6, 6, 4] and not _order().available and _eco().stock.is_empty(),
			"重开并双岸往返后不能重领，金属、母株与清场保留")
