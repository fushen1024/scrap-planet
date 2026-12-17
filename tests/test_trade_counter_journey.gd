extends "res://tests/test_sorting_journey.gd"

## AS · 不注资。借用 O 的真仓、走路、浮航和接线步骤，另造套件、选择零余额改装。
const LEDGER := {"metal": 6, "plastic": 2, "organic": 13}


func _run() -> void:
	_boot()
	var done := await _story()
	_check("首岸贸易柜台无注资旅程完整", done)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if done and not failed and passed == 21 else 1)


func _supplies() -> bool:
	# 固定「25 件」的历史账本从正式 v3 空档开始，不借用 v4 的新地形或直接激活候选。
	var created := SaveManager.start_slot(1, "new", SEED_A, ConfigLoader.GLOBAL_GENERATOR_VERSION,
		ConfigLoader.DEFAULT_WORLD_SIZE)
	if not created.get("ok", false):
		return _check("38157 v3 独立空档建立成功", false)
	game._slots.open(false)
	await _draw_frame()
	_tap(game._slots.slot_rect(1))
	await _draw_frame()
	if game._slots.visible or game.sim == null:
		return _check("通过正式继续入口打开 v3 历史槽", false)
	var w := game.sim.state
	if not _check("38157 v3 独立空槽无钱、无材料、无仓", SaveManager.active_slot == 1
			and w.generator_version == ConfigLoader.GLOBAL_GENERATOR_VERSION
			and w.world_seed == SEED_A and w.industry.coins == 0
			and w.materials.is_empty() and w.logistics.depots.is_empty()):
		return false
	for i in 3:
		if i:
			await _leave()
		if not await _gather():
			return false
	if not _check("三趟实捡25件", w.materials == {"metal": 24, "plastic": 11, "organic": 16}):
		return false
	await _panel(62, 16)
	await _panel(188, 135)
	for x in [55, 154, 253]:
		await _panel(x, 45)
		await _panel(240, 134, true)
	if not _check("合金坯、转子、套件净耗6/3/1", w.materials == {"metal": 18, "plastic": 8, "organic": 15}
			and w.industry.products.size() == 1 and str(w.industry.products.keys()[0]).begins_with("factory_kit/")):
		return false
	await _panel(109, 16)
	for i in 3:
		await _panel(158, 46)
	await _panel(192, 16)
	await _panel(147, 16)
	if not _check("只卖三金属得九币，放一座 A 仓", w.industry.coins == 9 and await _build(0)):
		return false
	await _panel(192, 16)
	await _panel(175, 93)
	await _panel(247, 46)
	await _leave()
	if not _check("实装浮航后余6/2/13，仓库未直送", w.materials == LEDGER and w.water.equipment == W.SURFACE
			and not w.logistics.depots[0].connected):
		return false
	await _energy()
	await _panel(254, 46)
	await _leave()
	if not _check("断电保留陆水两处实料", _power().supply == 0 and _loads() and await _open_sort()):
		return false
	if not _check("普通场留一送金属，水站送塑料，付5+4币归零", await _attach("normal", 0, "metal", 1, 1)
			and await _attach("wet", 0, "plastic", 1, 0) and w.industry.coins == 0):
		return false
	await _leave()
	return true


func _open_counter() -> bool:
	await _workbench()
	await _panel(192, 16)
	await _panel(147, 16)
	await _panel(45, 44)
	var counter = game._workshop.get("counter")
	return counter != null and counter.active


func _story() -> bool:
	if not await _supplies():
		return false
	var w := game.sim.state
	var kit: String = w.industry.products.keys()[0]
	if not _check("抵达实仓后打开贸易柜台", _walk(BERTHS[0]) and await _open_counter()):
		return false
	await _panel(250, 135)
	await _panel(250, 135, true)
	if not _check("扣真实套件，未强制加价、赠货或造销售", _box(0).get("trade_point", {}).get("kit") == kit
			and w.industry.products.is_empty() and w.industry.coins == 0 and _box(0).used == 0):
		return false
	await _leave()
	if not _check("离仓重开仍是同一扩建", _walk(Vector2(7.5, 29.5)) and _reopen() and _box(0).trade_point.kit == kit):
		return false
	w = game.sim.state
	await _energy()
	await _panel(254, 46)
	await _leave()
	var req := {"action": "trade_sell", "index": 0, "merchant_id": "salvage_union",
		"id": "plastic", "keep": 1, "quantity": 1}
	if not _check("发车后第23步仍是预约，不是可售塑料", _idle(60 + 23) and _box(0).used == 0 and _box(0).reserved == 3
			and game.sim.query({"kind": "sorting_quote", "request": req}).is_empty()):
		return false
	if not _check("第24步塑料先到，金属另占一位，不能远程整提", _idle(1) and _box(0).stock == {"plastic": 2}
			and _box(0).reserved == 1 and w.robot.pos.distance_to(BERTHS[0]) > 1.8
			and game.sim.query({"kind": "sorting_quote", "request": {"action": "collect", "index": 0}}).is_empty()):
		return false
	if not await _open_counter():
		return false
	await _panel(225, 45)
	await _panel(280, 105)
	await _panel(250, 135)
	var q := game.sim.query({"kind": "sorting_quote", "request": req})
	var price := 4 if floori(float(w.tick) / 1800.0) % 2 == 0 else 3
	if not _check("身在异地同区，保一卖一，按本轮实价", not q.is_empty() and q.price == price
			and game._workshop.get("counter").pending == q and w.materials == LEDGER):
		return false
	await _panel(250, 135, true)
	await _leave()
	print("AS PAID ", kit, " ", w.tick, " ", _box(0), " cash=", w.industry.coins)
	if not _check("只卖一份得实价，不提前入总库，不撤金属包", w.industry.coins == price and w.materials == LEDGER
			and _box(0).stock == {"plastic": 1} and _box(0).reserved == 1 and _reopen()):
		return false
	if not _check("金属第30步到；回到仓旁只领余货", _idle(6) and _box(0).stock == {"plastic": 1, "metal": 1}
			and await _claim(0, {"metal": 1, "plastic": 1}, "counter-remainder")):
		return false
	if not await _open_counter():
		return false
	await _panel(48, 135)
	await _panel(250, 135)
	await _leave()
	if not _check("确认拆柜不退件、钱或专线，旧仓仍在", not _box(0).has("trade_point") and _sort().lines.size() == 2
			and game.sim.state.industry.coins == price and game.sim.state.industry.products.is_empty()):
		return false
	if not await _open_sort():
		return false
	for source in ["wet", "normal"]:
		if not await _select(source, 0):
			return false
		await _panel(149, 135)
		await _panel(250, 135)
	await _leave()
	var move := game.sim.query({"kind": "relocation", "target": "depot", "index": 0, "position": BERTHS[1]})
	if not _check("拆柜断线后原仓解锁，不借柜台换取退款", not move.is_empty() and move.price == 0
			and move.from == BERTHS[0] and not move.connected and _sort().lines.is_empty()):
		return false
	await _workbench()
	await _panel(192, 16)
	await _panel(147, 16)
	await _panel(260, 74)
	if not game._placing or game._layout_kind != "move_depot":
		return false
	var screen := game.get_canvas_transform() * (BERTHS[1] * WorldView.TILE)
	_touch(game._hud.get_transform().affine_inverse() * screen)
	await _draw_frame()
	if game._pending_layout.get("payload", {}) != move:
		return false
	_touch(game._hud.confirm_rect().get_center())
	await _draw_frame()
	return _check("原仓实迁第二址，终账7/3/13，重开不复售", _reopen() and _sort().bins.is_empty()
		and game.sim.state.logistics.depots[0].pos == BERTHS[1] and not game.sim.state.logistics.depots[0].connected
		and game.sim.state.materials == {"metal": 7, "plastic": 3, "organic": 13}
		and game.sim.state.industry.coins == price)
