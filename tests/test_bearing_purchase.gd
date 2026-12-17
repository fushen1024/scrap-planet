extends "res://tests/test_harvester_license.gd"

## AV：合约夹具只准备余额和材料。发现和试制仍走真实命令；空槽旅程另测。
const SKU := "union_bearing"
const PRINT := {"product": "bearing", "amounts": [3, 1, 0], "model": 1}


func _offer() -> Dictionary:
	return _board()[0].get("production_blueprint", {})


func _price() -> Dictionary:
	return _bid(OTHER, SKU)


func _prototype(money := 10) -> bool:
	_fresh(money)
	sim.state.add_materials({"metal": 20, "plastic": 10})
	return _command("manufacture", {"amounts": [2, 1, 0]}).ok


func _buy_sheet() -> void:
	_fresh(10)
	if not _check(_offer().get("price") == 10 and _offer().reason == &"not_discovered"
			and _price().is_empty(), "商人明码标价 10 币，须先亲手试制轴承"):
		return
	if not _check(_prototype(9) and _offer().reason == &"insufficient_coins" and _price().is_empty(),
			"差一币保持可见，不签发购买凭据"):
		return
	var w := sim.state
	w.industry.coins = 20
	var before := sim.snapshot()
	var q := _price()
	if not _check(q.get("price") == 10 and q.coin_delta == -10 and q.quantity == 1 and q.plan_id == "plan_1"
			and q.recipe == PRINT and q == _offer().quote and _offer().name == "同盟轴承"
			and _board(false)[0].production_blueprint.quote.is_empty() and _board()[1].production_blueprint.is_empty()
			and _board()[0].supplies.size() == 2 and _board()[0].offers.size() == 33 and sim.snapshot() == before,
			"图纸独立于整包与 33 货号，询价绑定实际配方、预计编号和余额"):
		return
	q.recipe.amounts[0] = 0
	_check(_reject("merchant_buy", q) and _price().recipe == PRINT, "客户端不能替换图纸或修改配置")
	q = _price()
	var bad := false
	for key in q:
		var copy := q.duplicate(true)
		copy.erase(key)
		bad = bad or not _reject("merchant_buy", copy)
		copy[key] = float(q[key]) if q[key] is int else "bad"
		bad = bad or not _reject("merchant_buy", copy)
	_check(not bad and _reject("merchant_buy", q.merged({"source": {}}))
		and _reject("merchant_buy", q.merged({"recipe": PRINT.merged({"amounts": [3.0, 1, 0]}, true)}, true))
		and _reject("merchant_sale", q) and _reject("merchant_order", q) and _bid(GUILD, SKU).is_empty(),
		"报价逐键、类型、签发商会及动作防伪")
	var peer := Simulation.new()
	_check(peer.restore(before).ok and not peer.submit({"type": "merchant_buy", "payload": q}).ok
		and peer.snapshot() == before and not Merchants.new().buy(w, q).ok, "同种同态新会话或异主账本不可代购")
	w.industry.coins -= 1
	_check(_reject("merchant_buy", q), "余额变化仍足额也需重核")
	w.industry.coins += 1
	sim.advance_to(1800)
	_check(_reject("merchant_buy", q) and not _price().docked and _price().price == 10, "换班报价过期，远程同价")
	q = _price()
	_check(_command("blueprint", {"action": "save"}).ok and _reject("merchant_buy", q),
		"核对后另存导致序号变化，不会覆盖自制图")
	q = _price()
	var b = w.industry.production
	var expected := sim.snapshot()
	expected.industry.coins -= 10
	expected.production.serial = 2
	expected.production.plans.plan_2 = {"name": "同盟轴承", "versions": [PRINT],
		"source": {"sku": SKU, "tick": w.tick}}
	var result := _command("merchant_buy", q)
	if not _check(result.ok and result.events.size() == 1 and result.events[0].type == &"traded"
			and result.data.id == SKU and result.data.plan_id == "plan_2" and not result.data.has("quote_id")
			and result.data == result.events[0].payload and sim.snapshot() == expected,
			"实付只添带购买来源的新 V1，不赠发现、材料、成品、不改上次样品、随机序列或在制"):
		return
	_check(_reject("merchant_buy", q) and _price().is_empty() and _offer().reason == &"already_owned"
		and _reject("trade", {"action": "sell", "id": SKU}) and _reject("trade", {"action": "buy", "id": SKU})
		and _reject("set_auto_sale", {"world_seed": w.world_seed, "id": SKU, "enabled": true, "priority": OTHER,
			"keep": 0, "min_price": 1}), "不重复收费，不能回卖原图、常驻直购或列为自动货号")
	var ref := {"id": "plan_2", "rev": 1}
	_check(_command("blueprint", ref.merged({"action": "rename", "name": "增材"})).ok
		and _command("blueprint", ref.merged({"action": "copy"})).ok and b.plans.plan_2.source.tick == w.tick
		and not b.plans.plan_3.has("source") and b.plans.plan_3.versions[0] == PRINT,
		"命名不抹来源，副本不是第二次购买")
	_check(_command("blueprint", ref.merged({"action": "delete"})).ok and _price().is_empty()
		and _command("blueprint", {"action": "delete", "id": "plan_3", "rev": 1}).ok
		and w.industry.coins == 10 and _reject("merchant_buy", q) and _command("merchant_buy", _price()).ok
		and w.industry.coins == 0 and b.plans.plan_4.versions[0] == PRINT, "删除原图不退款，有等配副本不重购，删净方可重新付费")


func _competition() -> void:
	if not _check(_prototype() and _command("blueprint", {"action": "save"}).ok
			and _command("blueprint", {"action": "start", "id": "plan_1", "rev": 1}).ok, "首件配方先上机"):
		return
	sim.advance_to(20)
	var quote := _price()
	var before := sim.snapshot().production as Dictionary
	var b = sim.state.industry.production
	_check(_command("merchant_buy", quote).ok and b.selected == before.selected and b.job == before.job
		and b.job.remaining == 70 and b.last == before.last and b.plans.plan_2.versions[0] == PRINT,
		"购买不打断其他图纸已在制的任务，也不替玩家换线")
	_check(_reject("blueprint", {"action": "save", "source": {"sku": SKU, "tick": 0}})
		and _reject("blueprint", {"action": "purchase", "id": "plan_1", "rev": 1}),
		"不能用普通图纸操作伪装成购买")
	if not _prototype():
		return
	var old := sim.state
	quote = _price()
	# Leave by the real shared boundary, not the retired level gate.
	grid.region = Rect2i(0, 0, sim.map.width, sim.map.height)
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	grid.update()
	for y in sim.map.height:
		for x in sim.map.width:
			var cell := Vector2i(x, y)
			grid.set_point_solid(cell, sim.map.is_cell_blocked(cell))
	_check(_drive_to_adjacent(2) and _reject("merchant_buy", quote)
		and not old.merchants.buy(old, quote).ok and _command("merchant_buy", _price()).ok
		and sim.state.industry.production.plans.plan_1.source.sku == SKU, "切区作废旧报价，只有当前世界可交割")
	if sim.state.level_id != 2:
		return
	var shifted := sim.snapshot()
	shifted.regions["1"].production = shifted.production.duplicate(true)
	_check(not sim.restore(shifted).ok and sim.state.industry.coins == 0,
		"不能在分区藏第二份全局图纸来源")
	if not _prototype():
		return
	var setup := true
	for i in Factory.MAX_PLANS:
		setup = setup and _command("blueprint", {"action": "save"}).ok
	_check(setup and _offer().reason == &"library_full" and _price().is_empty()
		and sim.state.industry.coins == 10, "满 32 图不签单、不替换、钱不动")
	var full := sim.snapshot()
	full.production.plans.erase("plan_1")
	full.production.serial = 99999
	_check(sim.restore(full).ok and _price().is_empty() and _offer().reason == &"library_full",
		"历史图号用尽也不发无效报价")


## 将包价放大四倍核账。即便按最低配方每次都出传说，也不能纯购料再回售获利。
func _costs() -> void:
	if not _prototype():
		return
	var supplier: Dictionary = _board()[0]
	var pack := {}
	for row in supplier.supplies:
		pack[row.id] = row.price
	if not _check(pack == {"metal": 39, "plastic": 35} and IndustryRules.BUY == [10, 9, 8],
			"比较真实整包价与商城价，取低者"):
		return
	var minimum := int(pack.metal) * 2 + int(pack.plastic)
	var paid := int(pack.metal) * 3 + int(pack.plastic)
	var best := IndustryRules.product_price("bearing", 4)
	for epoch in 2:
		sim.advance_to(1800 * epoch)
		for merchant in _board():
			for offer in merchant.offers:
				if offer.id.begins_with("bearing/"):
					best = maxi(best, offer.unit_price)
	_check(minimum == 113 and paid == 152 and best == 28 and 4 * best < minimum and minimum < paid,
		"两商会到离港和常驻最高 28，低于最低购料 28.25 与原图 38")


func _init() -> void:
	SaveManager.use_test_directory()
	_buy_sheet()
	_competition()
	_costs()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
