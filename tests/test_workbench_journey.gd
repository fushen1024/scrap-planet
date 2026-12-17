extends "res://tests/test_merchant_journey.gd"

## 05.1 / 10.1 真实首区升级；所有支出、制造、选档及迁场均经正式触控。
## 零余额、零库存新档；只读取状态与报价，不注入物资、不改随机源或时间。
var _done := false


func _run() -> void:
	_boot()
	await _bench_story()
	if not _done and failed == 0:
		_check("工作台旅程不应提前中止", false)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _industry() -> Dictionary:
	return game.sim.query({"kind": "industry"})


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	var prefix := "res://dist/workbench-journey-" + label
	if label in ["base", "moved"]:
		# 保留进入区域瞬时画面，再等地名条按正式动效淡出；不调用模拟步。
		root.get_texture().get_image().save_png(prefix + "-transition.png")
		for i in 210:
			await process_frame
		await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(prefix + ".png")


func _open() -> void:
	if not game._workshop.visible:
		_touch(game._hud.workshop_rect().get_center())
		await _draw_frame()


func _close() -> void:
	if game._workshop.visible:
		await _panel(285, 15)


func _wait(steps: int) -> void:
	for i in steps:
		_step(Vector2.ZERO)


func _count(id: String) -> int:
	var products: Dictionary = game.sim.state.industry.products
	var total := 0
	for key in products:
		if key.get_slice("/", 0) == id:
			total += int(products[key])
	return total


func _inventory(metal: int, plastic: int, organic: int) -> bool:
	var w := game.sim.state
	return w.material_count("metal") == metal and w.material_count("plastic") == plastic \
			and w.material_count("organic") == organic and w.industry.coins == 0


func _kits() -> bool:
	await _panel(62, 16)
	await _panel(188, 135)
	for i in 2:
		await _panel(55, 45)
		await _panel(240, 134)
		if _count("alloy_blank") != 1:
			return false
		await _panel(154, 45)
		await _panel(240, 134)
		if _count("alloy_blank") != 0 or _count("precision_rotor") != 1:
			return false
		await _panel(253, 45)
		await _panel(240, 134)
		if _count("precision_rotor") != 0 or _count("factory_kit") != i + 1:
			return false
		print("BENCH KIT ", game.sim.state.industry.products, " ", game.sim.state.materials)
	return _inventory(12, 5, 14)


func _sample() -> bool:
	await _close()
	await _open()
	await _panel(62, 16)
	await _panel(139, 134)
	await _panel(148, 48)
	await _panel(148, 48)
	await _panel(148, 76)
	await _panel(240, 134)
	await _panel(192, 16)
	await _panel(218, 46)
	await _panel(225, 131)
	await _close()
	_wait(1)
	var b := game.sim.state.industry.production
	print("BENCH START ", game.sim.state.tick, " ", b.job, " ", game.sim.state.industry.products)
	return _inventory(10, 4, 14) and _count("bearing") == 1 and b.plans.size() == 1 and b.running \
			and b.job.get("remaining") == 89 and b.reserved("metal") == 2 and b.reserved("plastic") == 1


func _bench_story() -> void:
	if not _check("空档开局，摇杆采集、卸料与收取", await _pick_slot(2, SITE_SEED)):
		return
	for i in 2:
		await _close()
		if not await _gather():
			return
	if not _check("三次真实采集得 24 金属、11 塑料、16 有机，余额零", _inventory(24, 11, 16)):
		return
	if not _check("两条合金坯→转子→套件链净耗 12 金属、6 塑料、2 有机", await _kits()):
		return
	if not _check("自主制造轴承、存图、开工，第 1 步预留 2 金属和 1 塑料", await _sample()):
		return
	if not _check("首区附属台初始一级，在制与下批均为 90 步", _times(1, 90, 90)
			and game.sim.query().get("bench_here") == true):
		return
	var started := game.sim.state.tick - 1
	await _photo("base")
	if not await _upgrade():
		return
	if not _check("升级当步完整重开，原工单仍余 89 步", _restore_bench() and _times(2, 90, 75)
			and _remaining() == 89 and _stock_after_upgrade()):
		return
	_wait(14)
	await _photo("built")
	if not await _relocate():
		return
	var moved := _site()
	if not _check("新址重开保留二级附属台、指定品质余量及原工单", _restore_bench() and _times(2, 90, 75)
			and _site() == moved and _remaining() == 75 and _stock_after_upgrade()):
		return
	_done = await _batches(started)


func _restore_bench() -> bool:
	var saved := game.sim.snapshot()
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	_boot()
	_tap(game._slots.slot_rect(2))
	var current := game.sim.snapshot()
	# JSON 浮点往返只容忍增益秒数的末位误差；工作台和整笔工单必须完全匹配。
	if absf(current.buff_timer - saved.buff_timer) < 1e-12:
		current.buff_timer = saved.buff_timer
	return SaveManager.active_slot == 2 and not game._slots.visible and not SaveManager.recovered \
			and current == saved and int(saved.get("schema_version", 0)) >= 18


func _times(level: int, now: int, later: int) -> bool:
	var view := _industry()
	return view.get("bench_level") == level and view.get("bench_ticks") == now \
			and view.get("next_bench_ticks") == later and game.sim.query().get("bench_level") == level


func _remaining() -> int:
	return game.sim.state.industry.production.job.get("remaining", 0)


func _stock_after_upgrade() -> bool:
	return _inventory(10, 4, 14) and game.sim.state.industry.products == {"factory_kit/1": 1, "bearing/1": 1}


func _upgrade() -> bool:
	var panel := game._workshop
	var w := game.sim.state
	var original := game.sim.snapshot()
	var job := w.industry.production.job.duplicate(true)
	var quote := game.sim.query({"kind": "workbench_quote", "kit": "factory_kit/2"})
	var quotes: Dictionary = _industry().get("bench_quotes", {})
	if not _check("优秀与稀有各一件，所选稀有未预留，核价绑定当前场址", quote.has("quote_id")
			and quotes.size() == 2 and quotes.has("factory_kit/1") and quotes.get("factory_kit/2") == quote
			and quote.get("available") == 1 and quote.get("site") == _site()
			and w.industry.production.reserved("factory_kit/2") == 0):
		print("工作台报价 ", quote, " ", quotes)
		return false
	await _open()
	await _panel(62, 16)
	await _panel(190, 135)
	await _panel(254, 167)
	var bench = panel.get("bench")
	if not _check("工业页进工作台，默认预选低档未动用仓库", bench != null and bench.active
			and bench.selected == 1 and game.sim.snapshot() == original):
		return false
	await _panel(156, 104)
	await _panel(248, 135, true)
	if not _check("改选稀有，双触核对不扣件", bench.selected == 2 and bench.pending == quote
			and game.sim.snapshot() == original):
		return false
	await _photo("review")
	await _panel(248, 135)
	if not _check("取消核对不耗件，也不改变在制批次", bench.pending.is_empty()
			and game.sim.snapshot() == original):
		return false
	await _panel(248, 135)
	if not _check("取消后重新核对仍是原稀有件，未悄悄切回优秀", bench.pending == quote):
		return false
	await _panel(140, 135, true)
	if not _check("双触确认只扣这件稀有套件，保留优秀和原工单预留", _stock_after_upgrade()
			and w.industry.production.job == job.merged({"pre_upgrade": true})
			and _times(2, 90, 75) and bench.pending.is_empty()):
		print("升级后 ", w.industry.products, " ", _industry().get("bench_level"), " ", w.industry.production.job)
		return false
	await _photo("installed")
	var after := game.sim.snapshot()
	await _panel(248, 135)
	await _panel(140, 135)
	if not _check("二级不再报价，也不能误扣另一品质", _industry().bench_quotes.is_empty()
			and game.sim.snapshot() == after):
		return false
	await _close()
	return true


func _batches(started: int) -> bool:
	_wait(74)
	if not _check("在制第 89 步仍余一步，之前的套件和样品均不动", game.sim.state.tick == started + 89
			and _remaining() == 1 and _times(2, 90, 75) and _stock_after_upgrade()):
		return false
	_wait(1)
	print("BENCH OLD batch_steps=", game.sim.state.tick - started, " ", game.sim.state.materials)
	if not _check("原批正好 90 步完成，首次实扣两金属一塑料", game.sim.state.tick == started + 90
			and _remaining() == 0 and _count("bearing") == 2 and _inventory(8, 3, 14)):
		return false
	_wait(1)
	if not _check("下批转为 75 步，第一步后剩 74", _remaining() == 74 and _times(2, 75, 75)
			and not game.sim.state.industry.production.job.has("pre_upgrade")
			and _count("bearing") == 2 and _inventory(8, 3, 14)):
		return false
	await _open()
	await _panel(192, 16)
	await _panel(62, 16)
	await _panel(143, 131)
	if not _check("真实产线停止续批，当前二级工单继续", not game.sim.state.industry.production.running
			and _remaining() == 74):
		return false
	await _photo("line")
	await _close()
	_wait(73)
	if not _check("二级第 74 步尚未交货，重开不抢先完成", _remaining() == 1 and _restore_bench()
			and _remaining() == 1 and _times(2, 75, 75) and _count("bearing") == 2 and _inventory(8, 3, 14)):
		return false
	_wait(1)
	print("BENCH NEW batch_steps=", game.sim.state.tick - started - 90, " ", game.sim.state.materials,
			" ", game.sim.state.industry.products)
	if not _check("新批正好 75 步完成，成品和原料逐件对账", game.sim.state.tick == started + 165
			and _count("bearing") == 3 and _inventory(6, 2, 14) and _remaining() == 0):
		return false
	_wait(1)
	return _check("关停后无新扣款，重开仍持有未用的优秀套件", _restore_bench() and _times(2, 75, 75)
			and _count("bearing") == 3 and _inventory(6, 2, 14) and _remaining() == 0 and _count("factory_kit") == 1
			and game.sim.state.industry.products.get("factory_kit/1") == 1)


func _site() -> Vector2:
	return game.sim.state.facilities.values()[0].pos


func _move_quote() -> Dictionary:
	# 按真实触点筛选合法位置，避免点到顶栏、底端重选提示或确认区域。
	var hud := game._hud
	var blocked := [hud.prompt_rect(), hud.detail_rect(), hud.cancel_rect(), hud.confirm_rect()]
	for delta in [Vector2(3, 3), Vector2(4, 3), Vector2(5, 2), Vector2(3, 4), Vector2(0, 4), Vector2(-4, 2)]:
		var pos: Vector2 = _site() + delta
		var point := hud.get_transform().affine_inverse() * (game.get_canvas_transform() * (pos * WorldView.TILE))
		if blocked.any(func(box): return box.has_point(point)):
			continue
		var query := game.sim.query({"kind": "relocation", "target": "facility", "index": 0, "position": pos})
		if query.get("position") == pos and query.get("price") == 0:
			return query
	return {}


func _preview_move(offer: Dictionary) -> void:
	await _open()
	await _panel(43, 94)
	var screen := game.get_canvas_transform() * (offer.position * WorldView.TILE as Vector2)
	_touch(game._hud.get_transform().affine_inverse() * screen)
	await _draw_frame()


func _relocate() -> bool:
	await _close()
	var old := game.sim.snapshot()
	var job := game.sim.state.industry.production.job.duplicate(true)
	var offer := _move_quote()
	if not _check("有合法的免费迁址报价，旧场址只读", not offer.is_empty() and offer.from == _site()
			and offer.price == 0 and offer.position != offer.from):
		return false
	await _preview_move(offer)
	print("BENCH MOVE ", offer, " ", game._world_view.layout_preview)
	if not _check("触摸选址显示处理场和附属台的预览，不实际搬运", game._placing
			and game._pending_layout.get("payload") == offer and game._world_view.layout_preview == offer
			and game.sim.snapshot() == old):
		return false
	await _photo("ghost")
	_touch(game._hud.cancel_rect().get_center())
	await _draw_frame()
	if not _check("取消迁场清除预览，场址、在制和仓库未变", not game._placing
			and game._world_view.layout_preview.is_empty() and game.sim.snapshot() == old):
		return false
	await _preview_move(offer)
	_touch(game._hud.confirm_rect().get_center())
	await _draw_frame()
	await _close()
	await _photo("moved")
	return _check("正式确认迁场后在制和材料不变，新址生效且无残留预览", _site() == offer.position
			and game._world_view.layout_preview.is_empty() and not game._placing
			and game.sim.state.industry.production.job == job and _inventory(10, 4, 14))
