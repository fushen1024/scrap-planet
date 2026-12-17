extends "res://tests/test_merchant_journey.gd"

## 05.4 / 10.1 触控成交、采购、规则和在制预留；两槽从零拾取，不改钱、原料、品质或时钟。
## 只有故意重放旧报价的负例走 submit，所有成功操作来自主场景输入。
const GARDEN := "growers_guild"
var _finished := false


func _run() -> void:
	_boot()
	await _trade_story()
	if not _finished and failed == 0:
		_check("旅程不应提前中止", false)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _market() -> Dictionary:
	return game.sim.query({"kind": "merchants", "trade_quotes": true})


func _merchant(index := 0) -> Dictionary:
	return _market().merchants[index]


func _balance(coins: int, metal: int, plastic: int, organic: int) -> bool:
	var w := game.sim.state
	return w.industry.coins == coins and w.material_count("metal") == metal \
			and w.material_count("plastic") == plastic and w.material_count("organic") == organic


func _until(at: int) -> bool:
	if game.sim.state.tick > at:
		return false
	for i in at - game.sim.state.tick:
		_step(Vector2.ZERO)
	return game.sim.state.tick == at


func _reopen_trade(slot: int) -> bool:
	var saved := game.sim.snapshot()
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	_boot()
	_tap(game._slots.slot_rect(slot))
	# JSON 浮点往返只容忍增益秒数的末位误差；其余字段、余额和 tick 必须严格相同。
	var fresh := game.sim.snapshot()
	if absf(fresh.buff_timer - saved.buff_timer) < 1e-12:
		fresh.buff_timer = saved.buff_timer
	return SaveManager.active_slot == slot and not game._slots.visible and not SaveManager.recovered \
			and fresh == saved and int(saved.get("schema_version", 0)) >= 17


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/trade-journey-" + label + ".png")


func _close_shop() -> void:
	if game._workshop.visible:
		await _panel(285, 15)


func _page(x: int) -> bool:
	await _close_shop()
	if not await _enter():
		return false
	await _panel(x, 167)
	return game._workshop.visible


func _pending() -> Dictionary:
	return game._workshop.merchant.pending.duplicate(true)


func _stale(command: String, payload: Dictionary) -> bool:
	var backup := game.sim.snapshot()
	var result := game.sim.submit({"type": command, "payload": payload})
	return not result.ok and result.events.is_empty() and game.sim.snapshot() == backup


func _bearings() -> bool:
	await _close_shop()
	_touch(game._hud.workshop_rect().get_center())
	await _draw_frame()
	await _panel(62, 16)
	await _panel(139, 134)
	await _panel(148, 48)
	await _panel(148, 48)
	await _panel(148, 76)
	for i in 4:
		await _panel(240, 134)
	await _panel(192, 16)
	await _panel(218, 46)
	await _close_shop()
	var industry := game.sim.state.industry
	print("REAL GRADES ", industry.products, " ", game.sim.state.materials)
	return _check("连做四个轴承并存图，不改随机源，实有普通与稀有两档",
			_balance(0, 5, 2, 6) and industry.products == {"bearing/0": 3, "bearing/2": 1}
			and industry.production.plans.size() == 1)


func _trade_story() -> void:
	if not _check("一号空档实捡 13 金属、6 塑料、6 有机，余额零", await _pick_slot(1, SITE_SEED)
			and _balance(0, 13, 6, 6) and game.sim.state.tick == 1396):
		return
	var current := _merchant()
	if not _check("首轮可选订单、限购整包，自动卖货默认关闭", current.has("supplies") and current.has("order")
			and _market().get("rules") == {} and _market().get("next_auto_ticks") == 104):
		print("商人 ", current.keys())
		return
	var initial := game.sim.snapshot()
	var old := await _review_first()
	if old.is_empty():
		return
	if not _check("未交付的整单不占货，切到另一个世界也不扣费", game.sim.snapshot() == initial
			and await _switch_menu() and await _pick_slot(2, OTHER_SEED) and _balance(0, 13, 6, 6)):
		return
	if not _check("同库存同回合的另一个世界不能执行旧报价", _stale("merchant_order", old)
			and _market().rules.is_empty() and _merchant().order.price == 19):
		return
	if not await _bearings() or not await _grade_and_keep():
		return
	var other := game.sim.snapshot()
	if not await _switch_menu():
		return
	_tap(game._slots.slot_rect(1))
	if not _check("返回原档，回合、存货、账款不变，未继承另一档的规则", game.sim.snapshot() == initial
			and _stale("merchant_order", old) and _market().rules.is_empty()):
		return
	if not await _deliver() or not await _bands() or not await _buy_once() or not await _expire():
		return
	if not await _switch_menu():
		return
	_tap(game._slots.slot_rect(2))
	_finished = _check("回到二号档，商人需求、自动规则及预留履约均与离开时相同", game.sim.snapshot() == other
			and game.sim.state.world_seed == OTHER_SEED and _market().rules.size() == 2)


func _review_first() -> Dictionary:
	var before := game.sim.snapshot()
	if not await _page(159):
		return {}
	var pack: Dictionary = _merchant().supplies[0]
	await _panel(261, 112)
	if not _check("货运金属每包 4 件 39 币，余额不足不能购买", game._workshop.merchant.mode == "buy"
			and pack.id == "metal" and pack.price == 39 and pack.quantity == 4 and pack.remaining == 2
			and _pending().is_empty() and game.sim.snapshot() == before):
		print("采购 ", pack, " ", _pending())
		return {}
	await _panel(208, 167)
	var order: Dictionary = _merchant().order
	if not _check("首单两金属一塑料，报价 19 含奖励 3", game._workshop.merchant.mode == "order"
			and not order.fulfilled and order.bonus == 3 and order.price == 19 and order.lines.size() == 2
			and order.lines[0].id == "metal" and order.lines[0].quantity == 2
			and order.lines[1].id == "plastic" and order.lines[1].quantity == 1):
		print("订单 ", order)
		return {}
	await _panel(261, 112, true)
	var quote := _pending()
	if not _check("双触核对只出报价，不直接交单", quote.has("quote_id") and quote == order.quote
			and game.sim.snapshot() == before):
		return {}
	await _photo("order")
	await _panel(248, 135)
	if not _check("自愿取消不占用货品、不扣款，也不锁死当期订单", _pending().is_empty()
			and _merchant().order.quote == quote and game.sim.snapshot() == before):
		return {}
	await _panel(261, 112)
	return _pending()


func _available(merchant_index: int, id: String) -> int:
	for row in _merchant(merchant_index).offers:
		if row.id == id:
			return row.remaining
	return -1


func _grade_and_keep() -> bool:
	if not await _page(268):
		return false
	var before := game.sim.snapshot()
	await _panel(263, 46)
	await _panel(286, 75)
	await _panel(73, 104)
	if not _check("只改草稿不生效，不污染实际规则", game.sim.snapshot() == before and _market().rules.is_empty()):
		return false
	await _panel(187, 134)
	if not _check("放弃编辑，恢复原先未启用的规则", game.sim.snapshot() == before
			and not game._workshop.auto_sale.enabled and game._workshop.auto_sale.keep == 0):
		return false
	await _panel(263, 46)
	await _panel(286, 75)
	await _panel(73, 104)
	await _panel(264, 134, true)
	var metal := {"keep": 1, "min_price": 1, "priority": GARDEN}
	if not _check("保存金属保留 1，园艺优先，不按最高价改选商家", _market().rules.get("metal") == metal):
		print("规则 ", _market().rules)
		return false
	for i in 4:
		await _panel(149, 46)
	for i in 2:
		await _panel(192, 46)
	if not _check("手选稀有轴承，不是任意品质", game._workshop.auto_sale.id == "bearing/2"):
		print("选择 ", game._workshop.auto_sale.id)
		return false
	await _panel(263, 46)
	await _panel(264, 134)
	var rare := {"keep": 0, "min_price": 1, "priority": HAUL}
	if not _check("稀有轴承与金属共两条规则，普通档不在其中", _market().rules == {"metal": metal, "bearing/2": rare}):
		return false
	await _photo("grade")
	await _close_shop()
	if not _until(1498):
		return false
	_touch(game._hud.workshop_rect().get_center())
	await _draw_frame()
	await _panel(192, 16)
	await _panel(225, 131)
	if not _check("第 1499 步两金属一塑料为在制预留，尚未卖货", _until(1499) and _balance(0, 5, 2, 6)
			and game.sim.state.industry.production.job.get("cost") == {"metal": 2, "plastic": 1}):
		return false
	await _panel(143, 131)
	if not _check("v17 自动边界前重开，在制与规则一并恢复", _reopen_trade(2)
			and _market().next_auto_ticks == 1 and _market().rules.get("bearing/2") == rare):
		return false
	var first := _available(0, "metal")
	var second := _available(1, "metal")
	if not _until(1500):
		return false
	var industry := game.sim.state.industry
	print("RARE AUTO tick=", game.sim.state.tick, " wallet=", industry.coins, " products=", industry.products,
			" materials=", game.sim.state.materials)
	if not _check("先保留生产 2 和自用 1，只售 2 金属给低价园艺；稀有轴承按档成交", _balance(24, 3, 2, 6)
			and industry.products == {"bearing/0": 3} and industry.production.reserved("metal") == 2
			and _available(0, "metal") == first and _available(1, "metal") == second - 2
			and _available(0, "bearing/2") == 5 and _available(0, "bearing/0") == 6):
		return false
	if not _check("第 1500 步交割后重开，下一步不重复出售", _reopen_trade(2)
			and _market().next_auto_ticks == 150 and _until(1501) and _balance(24, 3, 2, 6)):
		return false
	return _check("开工后第 90 步仍能兑现预留，留存一金属", _until(1588) and _balance(24, 1, 1, 6)
			and game.sim.state.industry.production.job.is_empty()
			and game.sim.state.industry.production.reserved("metal") == 0)


func _deliver() -> bool:
	if not await _page(208):
		return false
	await _panel(261, 112)
	var quote := _pending()
	if not _check("回档后重新取得有效整单报价", quote.get("price") == 19 and quote.has("quote_id")):
		return false
	await _panel(140, 135, true)
	if not _check("同帧双触只交一份，按真实品项共扣两金属一塑料", _balance(19, 11, 5, 6)
			and _merchant().order.fulfilled and _available(0, "metal") == 10 and _available(0, "plastic") == 11):
		return false
	return _check("不能重复交付，读档后也保留收购记录", _stale("merchant_order", quote)
			and _reopen_trade(1) and _merchant().order.fulfilled and _balance(19, 11, 5, 6))


func _bands() -> bool:
	if not await _page(268):
		return false
	await _panel(263, 46)
	for i in 3:
		await _panel(141, 75)
		await _panel(286, 75)
	await _panel(264, 134)
	var policy := {"keep": 3, "min_price": 4, "priority": HAUL}
	if not _check("设置逐件底价 4，留 3，货运优先", _market().rules.get("metal") == policy):
		return false
	await _photo("floor")
	await _close_shop()
	var offer := _price(8)
	if not _check("八件整卖均价过线，但尾件只有 3 币", offer.get("price") == 34 and offer.get("last_price") == 3):
		print("阶梯 ", offer)
		return false
	if not _check("前一模拟步无提前代卖", _until(1499) and _balance(19, 11, 5, 6)):
		return false
	if not _check("只售 2×6 加 4×4，低价两件没有被均价掩盖", _until(1500)
			and _balance(47, 5, 5, 6) and _available(0, "metal") == 4 and _available(1, "metal") == 6):
		print("实得 ", game.sim.state.industry.coins, " ", game.sim.state.materials)
		return false
	print("FLOOR AUTO tick=", game.sim.state.tick, " wallet=", game.sim.state.industry.coins,
			" tail=", _price().get("price"), " materials=", game.sim.state.materials)
	if not _check("读档再过一轮扫描，不会低价清掉尾货", _reopen_trade(1)
			and _until(1650) and _balance(47, 5, 5, 6) and _available(0, "metal") == 4):
		return false
	if not await _page(268):
		return false
	await _panel(263, 46)
	await _panel(264, 134)
	return _check("关闭规则立刻停用，不追扣材料", _market().rules.is_empty() and _balance(47, 5, 5, 6))


func _plastic_pack() -> Dictionary:
	for pack in _merchant().supplies:
		if pack.id == "plastic":
			return pack
	return {}


func _buy_once() -> bool:
	if not await _page(159):
		return false
	await _panel(288, 71)
	var before := game.sim.snapshot()
	var pack := _plastic_pack()
	await _panel(261, 112, true)
	var quote := _pending()
	if not _check("一整包四塑料限购一次，双触核对不扣费", pack.get("remaining") == 1
			and quote.has("quote_id") and quote.get("price") == 35 and quote == pack.quote
			and game.sim.snapshot() == before):
		print("货包 ", pack, " ", quote)
		return false
	await _photo("supply")
	await _panel(248, 135)
	if not _check("取消采购不扣费也不占份额", _pending().is_empty() and game.sim.snapshot() == before):
		return false
	await _panel(261, 112)
	await _panel(140, 135, true)
	if not _check("只扣一次 35 币，塑料 5→9，不改收购需求", _balance(12, 5, 9, 6)
			and _plastic_pack().remaining == 0 and _available(0, "plastic") == 11 and _stale("merchant_buy", quote)):
		return false
	await _close_shop()
	_touch(game._hud.workshop_rect().get_center())
	await _draw_frame()
	await _panel(109, 16)
	for i in 8:
		await _panel(165, 73)
	for i in 4:
		await _panel(165, 100)
	if not _check("常驻商城卖出真实余料，余额重新充足", _balance(36, 5, 1, 2)):
		return false
	if not _reopen_trade(1) or not await _page(159):
		return false
	await _panel(288, 71)
	await _panel(261, 112)
	await _photo("sold-out")
	return _check("重开后有 36 币仍不能买第二包 35 币塑料", _plastic_pack().remaining == 0
			and _pending().is_empty() and _balance(36, 5, 1, 2) and _stale("merchant_buy", quote))


func _expire() -> bool:
	if not await _page(208):
		return false
	await _panel(227, 45)
	if not _until(1799):
		return false
	await _panel(261, 112)
	var old := _pending()
	if not _check("换班前远程园艺整单仍可核对", old.get("price") == 10 and old.has("quote_id")
			and _balance(36, 5, 1, 2)):
		print("远程整单 ", old)
		return false
	if not _until(1800):
		return false
	var shifted := game.sim.snapshot()
	await _panel(140, 135)
	if not _check("过期无惩罚，不能沿用旧确认，下一轮库存重新开放", _balance(36, 5, 1, 2)
			and shifted == game.sim.snapshot() and _pending().is_empty() and _plastic_pack().remaining == 1
			and _stale("merchant_order", old) and _market().epoch == 1 and not _merchant().order.fulfilled):
		return false
	await _photo("expired")
	print("TRADE RESET tick=", game.sim.state.tick, " wallet=", game.sim.state.industry.coins,
			" materials=", game.sim.state.materials)
	return _check("跨轮关闭规则保持不变，重开后无追卖或重复扣款", _reopen_trade(1)
			and _market().rules.is_empty() and _until(1950) and _balance(36, 5, 1, 2))
