extends "res://tests/test_merchant_ui.gd"

## 沿用真实回收与触屏流程。只在模拟推进到下个轮次时人为控制等待长度。
func _freight() -> Dictionary:
	return panel.data.market.merchants[0]


func _double(x: int, y: int) -> void:
	var point: Vector2 = panel._origin() + Vector2(x, y)
	game._press(point, 2)
	game._press(point, 3)
	await _frame()


func _flow() -> void:
	await _open()
	var merchant = panel.merchant
	await _tap(159, 167)
	var ready: bool = merchant.get("mode") == "buy" and _freight().has("supplies") and _freight().has("order")
	_check(ready, "星际商人可切换采购、出售和订单")
	if not ready:
		return
	var before := sim.snapshot()
	await _tap(261, 112)
	_check(merchant.pending.is_empty() and _freight().supplies[0].quote.is_empty()
		and sim.snapshot() == before, "零余额可查看整包价格，不能采购")
	await _tap(208, 167)
	await _tap(261, 112)
	_check(merchant.mode == "order" and merchant.pending.is_empty()
		and sim.snapshot() == before, "缺货订单不可提交，不提前扣物或罚款")
	await _tap(284, 16)
	var visited_second := await _clean_visit_second()
	_check(visited_second, "实际收取首区材料、引路驾驶到二区，再在地图选择返回")
	if not visited_second:
		return
	game._hud.refresh(sim.query())
	await _open()
	await _tap(208, 167)
	var order: Dictionary = _freight().order.duplicate(true)
	_check(order.lines.size() == 2 and not order.quote.is_empty() and order.bonus == 3,
		"订单列出两项真实需求及已计入总价的奖励")
	if order.quote.is_empty():
		return
	await _shot("exchange-order")
	before = sim.snapshot()
	game._press(panel._origin() + Vector2(261, 112), 2)
	game._press(panel._origin() + Vector2(140, 135), 3)
	await _frame()
	_check(merchant.pending == order.quote and sim.snapshot() == before, "核对尚未绘制，同帧第二指不得交付")
	await _shot("exchange-order-review")
	await _tap(248, 135)
	_check(merchant.pending.is_empty() and sim.snapshot() == before, "取消订单不扣货")
	await _tap(261, 112)
	await _tap(42, 167)
	_check(not merchant.active and merchant.pending.is_empty() and sim.snapshot() == before, "核对时返回常驻商城，取消待交付")
	await _tap(254, 167)
	await _tap(208, 167)
	await _tap(261, 112)
	var metal: int = sim.state.material_count("metal")
	var plastic: int = sim.state.material_count("plastic")
	await _double(140, 135)
	_check(sim.state.industry.coins == order.price and _freight().order.fulfilled
		and sim.state.material_count("metal") == metal - 2 and sim.state.material_count("plastic") == plastic - 1
		and _freight().offers[0].remaining == 10 and _freight().offers[1].remaining == 11,
		"双指交付只结算一次，两项库存和商人收购量均守恒")
	await _shot("exchange-delivered")
	before = sim.snapshot()
	await _tap(261, 112)
	_check(merchant.pending.is_empty() and sim.snapshot() == before, "同轮不可重复交付")

	await _tap(107, 167)
	for i in 2:
		if i == 1:
			await _tap(288, 71)
		await _tap(196, 112)
		await _tap(261, 112)
		await _tap(140, 135)
	var coins: int = sim.state.industry.coins
	_check(merchant.mode == "sale" and coins >= 78, "原出售路径仍能用剩余真实需求赚取货款")
	await _tap(159, 167)
	await _tap(288, 71)
	await _tap(261, 112)
	_check(merchant.pending == _freight().supplies[1].quote and merchant.pending.get("id") == "plastic",
		"切换货包后只核对选中的塑料")
	await _tap(248, 135)
	await _tap(227, 45)
	await _tap(261, 112)
	_check(merchant.pending.get("id") == "organic", "切换商人改用对方的真实供货")
	await _tap(248, 135)
	await _tap(80, 45)
	await _tap(261, 112)
	await _tap(62, 16)
	_check(merchant.pending.is_empty() and not merchant.active and sim.state.industry.coins == coins,
		"换页取消采购待确认")
	await _tap(109, 16)
	await _tap(254, 167)
	await _tap(159, 167)
	await _tap(261, 112)
	sim.advance_to(sim.state.tick + panel.data.market.remaining_ticks)
	before = sim.snapshot()
	await _tap(140, 135)
	_check(merchant.pending.is_empty() and panel.notice.contains("报价") and before == sim.snapshot(),
		"换班后核对价无效，不按新报价自动采购")
	await _tap(208, 167)
	_check(_freight().order.lines[0].id == "bearing/0" and _freight().order.quote.is_empty(),
		"换班后的新单按成品品质精准匹配，不拿材料代交")
	await _shot("exchange-product-order")
	await _tap(159, 167)
	await _tap(261, 112)
	sim.advance_to(sim.state.tick + panel.data.market.remaining_ticks)
	game._refresh_workshop()
	before = sim.snapshot()
	game._press(panel._origin() + Vector2(140, 135), 3)
	_check(merchant.pending.is_empty() and sim.snapshot() == before, "刷新清除过期采购及旧命中区")
	await _frame()
	await _shot("exchange-supply")
	var supply: Dictionary = _freight().supplies[0].duplicate(true)
	metal = sim.state.material_count("metal")
	await _double(261, 112)
	_check(merchant.pending == supply.quote and supply.remaining == 2 and supply.price == 39
		and supply.quantity == 4 and sim.snapshot() == before, "按显示的库存、件数和总价冻结整包")
	await _shot("exchange-buy-review")
	await _double(140, 135)
	_check(sim.state.industry.coins == coins - 39 and sim.state.material_count("metal") == metal + 4
		and _freight().supplies[0].remaining == 1 and panel.notice.contains("购入"),
		"同帧确认仅扣一包货款，按包入库并扣减商人库存")
	await _tap(261, 112)
	await _tap(140, 135)
	before = sim.snapshot()
	await _tap(261, 112)
	_check(merchant.pending.is_empty() and sim.snapshot() == before and _freight().supplies[0].remaining == 0
		and sim.state.industry.coins == coins - 78 and sim.state.material_count("metal") == metal + 8,
		"售罄后余额和库存不再变化")
	await _shot("exchange-sold-out")
	var loaded := Simulation.new()
	_check(SaveManager.load_into(loaded) and loaded.snapshot() == sim.snapshot(), "货包与支付正常落盘重开")
	await _tap(208, 167)
	await _tap(261, 112)
	var had_offer: bool = not merchant.pending.is_empty()
	var moved := _change_under_open_panel(2)
	before = sim.snapshot()
	game._refresh_workshop()
	game._press(panel._origin() + Vector2(140, 135), 4)
	_check(had_offer and moved and sim.state.level_id == 2 and merchant.pending.is_empty()
		and panel.notice.contains("报价") and before == sim.snapshot(), "切至已解锁区域，清除旧订单和同帧命中区")
