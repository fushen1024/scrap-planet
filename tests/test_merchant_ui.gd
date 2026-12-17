extends "res://tests/test_regions.gd"

## 不注资：先驾驶、拆解和收取首区材料，再从原有工坊入口制造、交易。
var game: GameRoot
var panel
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _frame() -> void:
	await process_frame
	await process_frame


func _tap(x: int, y: int) -> void:
	game._press(panel._origin() + Vector2(x, y), 2)
	await _frame()


func _shot(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	var filename := "res://dist/merchant-" + key + "-" + str(DisplayServer.window_get_size().x) + ".png"
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _open() -> void:
	game._press(game._hud.workshop_rect().get_center(), 1)
	await _frame()
	await _tap(109, 16)
	await _tap(254, 167)


func _atlas_tap(point: Vector2) -> void:
	var event := InputEventScreenTouch.new()
	event.index = 2
	event.position = game._hud.get_transform() * point
	event.pressed = true
	game._input(event)
	event.pressed = false
	game._input(event)


func _atlas_place(index: int) -> bool:
	var hud := game._hud
	_atlas_tap(Vector2(hud.size.x - 26, 62))
	await _frame()
	var first := hud._atlas.button(&"places")
	if not hud.atlas_interactive() or not first.has_area():
		return false
	_atlas_tap(first.get_center())
	await _frame()
	var action := hud._atlas.button(&"next" if index > hud._atlas.selected else &"prev")
	if not action.has_area():
		return false
	_atlas_tap(action.get_center())
	await _frame()
	return hud.atlas_interactive() and hud._atlas.selected == index


## 旧地图仍用真正的地形/接边。收取原料后通过可见地图选择引路，绝不改坐标或访问账。
func _clean_visit_second() -> bool:
	if not _run_region(false, true) or sim.query({"kind": &"visited"}).has(2):
		return false
	var hud := game._hud
	hud.refresh(sim.query())
	if not await _atlas_place(1) or not hud.route_action_rect(1).has_area():
		return false
	var before := sim.snapshot()
	_atlas_tap(hud.route_action_rect(1).get_center())
	await _frame()
	if not hud.atlas_interactive() or sim.snapshot() != before or not hud.route_action_rect(0).has_area():
		return false
	_atlas_tap(hud.route_action_rect(0).get_center())
	var path := game._world_view.navigation.duplicate()
	if path.is_empty() or hud.is_region_open():
		return false
	var outward := Vector2.ZERO
	for road in sim.state.water.roads:
		if road.target == 2:
			outward = Vector2(road.dir)
	if outward.is_zero_approx():
		return false
	for point: Vector2 in path:
		var timeout := 100
		while sim.state.robot.pos.distance_to(point) > 0.065:
			var move := ((point - Vector2(sim.state.robot.pos)) * 4.0).limit_length()
			if timeout == 0 or not sim.submit({"type": &"set_move_input", "payload": {"direction": move}}).ok:
				return false
			timeout -= 1
			game._dispatch_events(sim.advance_to(sim.state.tick + 1))
	if not sim.submit({"type": &"set_move_input", "payload": {"direction": outward}}).ok:
		return false
	for i in 20:
		game._dispatch_events(sim.advance_to(sim.state.tick + 1))
		if sim.state.level_id == 2:
			break
	sim.reset_move_input()
	last_dir = Vector2.ZERO
	game._update_camera(true)
	if sim.state.level_id != 2 or not sim.query({"kind": &"visited"}).has(2) \
			or not sim.query({"kind": &"waypoints"}).has(2):
		return false
	if not await _atlas_place(0) or not hud.route_action_rect(1).has_area():
		return false
	_atlas_tap(hud.route_action_rect(1).get_center())
	await _frame()
	return sim.state.level_id == 1 and not hud.is_region_open() and sim.state.cargo.is_empty()


## 保留打开报价时异步切区的旧竞态探针：这是已实际到访后的正式命令，不改任何授权状态。
func _change_under_open_panel(goal: int) -> bool:
	var result := sim.submit({"type": &"fast_travel", "payload": {"id": goal}})
	if result.ok:
		game._dispatch_events(result.events)
	return result.ok


func _flow() -> void:
	_check(_run_region(false, true) and sim.state.material_count("metal") >= 6, "正常清区和收取，不直接填仓")
	game._hud.refresh(sim.query())
	await _open()
	var merchant = panel.get("merchant")
	_check(panel.visible and panel.tab == 2 and merchant != null and merchant.active
		and panel.data.has("market") and panel.data.market.merchants.size() == 2, "交易页从常驻商城进入实时报价")
	if merchant == null or not panel.data.has("market"):
		return
	var initial := sim.snapshot()
	var board: Array = panel.data.market.merchants
	_check(board[0].docked != board[1].docked and board[0].name != board[1].name, "停靠与远程渠道各一，商人有独立名称")
	var remote := 1 if board[0].docked else 0
	await _tap(80 if remote == 0 else 227, 45)
	_check(panel.data.merchant_quote.get("merchant_id") == board[remote].merchant_id, "可换到远程商人且仍有实时需求")
	await _shot("remote")
	await _tap(227 if remote == 0 else 80, 45)
	await _tap(160, 112)
	_check(panel.data.merchant_quote.get("quantity") == 2, "逐件增加销售量")
	await _tap(106, 112)
	_check(panel.data.merchant_quote.get("quantity") == 1, "逐件减少销售量")
	await _tap(196, 112)
	var quote: Dictionary = panel.data.merchant_quote.duplicate(true)
	if quote.is_empty():
		_check(false, "已备货的商人应可报价")
		return
	_check(quote.quantity == mini(quote.available, quote.remaining) and quote.quantity > 1
		and quote.first_price >= quote.last_price and quote.price >= quote.quantity * quote.last_price
		and quote.price <= quote.quantity * quote.first_price, "最多取库存与需求的较小值，展示逐件单价范围和总价")
	await _shot("docked")
	game._press(panel._origin() + Vector2(261, 112), 2)
	game._press(panel._origin() + Vector2(140, 135), 3)
	_check(merchant.pending == quote and sim.snapshot() == initial, "预览未绘制时同帧第二指不能卖出")
	await _frame()
	await _shot("confirm")
	await _tap(248, 135)
	_check(merchant.pending.is_empty() and sim.snapshot() == initial, "取消报价零扣款、零交货")
	await _tap(261, 112)
	await _tap(62, 16)
	_check(not merchant.active and merchant.pending.is_empty() and panel.tab == 1, "换页清理旧确认")
	await _tap(109, 16)
	await _tap(254, 167)
	await _tap(261, 112)
	await _tap(284, 16)
	_check(not panel.visible and merchant.pending.is_empty() and not merchant.active, "关闭面板清理确认")
	await _open()
	await _tap(261, 112)
	var stock: int = sim.state.material_count("metal")
	var money: int = sim.state.industry.coins
	sim.advance_to(sim.state.tick + panel.data.market.remaining_ticks)
	await _tap(140, 135)
	_check(merchant.pending.is_empty() and sim.state.material_count("metal") == stock
		and sim.state.industry.coins == money and panel.notice.contains("报价") and not panel.notice.contains("路线"),
		"确认前已换班：核心拒绝旧报价，提示交易而非路线")
	await _shot("stale")
	await _tap(261, 112)
	sim.advance_to(sim.state.tick + panel.data.market.remaining_ticks)
	game._refresh_workshop()
	game._press(panel._origin() + Vector2(140, 135), 4)
	_check(merchant.pending.is_empty() and sim.state.industry.coins == money
		and sim.state.material_count("metal") == stock, "报价自动过期，原确认区域在新画面前不响应")
	await _frame()
	await _tap(160, 112)
	await _tap(261, 112)
	quote = merchant.pending.duplicate(true)
	if quote.is_empty():
		_check(false, "换班后可重新报价")
		return
	game._press(panel._origin() + Vector2(140, 135), 2)
	game._press(panel._origin() + Vector2(140, 135), 3)
	await _frame()
	_check(merchant.pending.is_empty() and sim.state.industry.coins == money + quote.price
		and sim.state.material_count("metal") == stock - quote.quantity
		and panel.data.market.merchants[0].offers[0].remaining == quote.remaining - quote.quantity,
		"双指确认仅出售一次，货、币和实际商人需求全部守恒")
	await _shot("sold")
	await _tap(42, 167)
	_check(not merchant.active and panel.tab == 2, "保留旧商城入口")
	stock = sim.state.material_count("metal")
	await _tap(157, 46)
	_check(sim.state.material_count("metal") == stock - 1, "原商城单卖仍可使用")
	await _tap(62, 16)
	await _tap(148, 48)
	await _tap(148, 48)
	await _tap(148, 76)
	await _tap(240, 134)
	var products: Dictionary = sim.state.industry.products
	_check(products.size() == 1, "用实际材料生产一个分品质成品")
	if products.is_empty():
		return
	var key: String = products.keys()[0]
	await _tap(109, 16)
	await _tap(254, 167)
	for i in 3:
		await _tap(288, 71)
	await _tap(261, 112)
	_check(merchant.pending.get("id") == key and merchant.pending.get("quantity") == 1, "用成品的真实品质档报价")
	await _shot("product")
	await _tap(140, 135)
	await _tap(261, 112)
	_check(sim.state.industry.products.is_empty() and merchant.pending.is_empty()
		and panel.data.merchant_quote.is_empty(), "成交只移除该品质成品，售空禁用核价")
	var loaded := Simulation.new()
	_check(SaveManager.load_into(loaded) and loaded.state.industry.coins == sim.state.industry.coins
		and loaded.query({"kind": "merchants"}) == sim.query({"kind": "merchants"}), "正式出售路径写盘重开后需求与余额一致")


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	root.add_child(game)
	game.set_process(false)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	game._audio_enabled = false
	game._vibration_enabled = false
	game._hud._banner_t = -1
	sim = game.sim
	panel = game._workshop
	await _frame()
	await _flow()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
