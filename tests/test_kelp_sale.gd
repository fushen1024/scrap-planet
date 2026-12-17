extends "res://tests/test_kelp_farm_journey.gd"

const SALE := {"world_seed": SEED, "level_id": 1, "enabled": true, "keep": 1, "min_price": 3}


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	var sim := _commission()
	if sim:
		var base := sim.snapshot()
		_limits(base)
		_remote_sale(sim)
		_fuel_and_sale(base)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


## 用真实的旧字段形状复刻同一台设备，不能仅改版本号来测试销售规则。
func _v35(base: Dictionary) -> Dictionary:
	var old := base.duplicate(true)
	old.schema_version = 35
	old.unlocked_level = 1
	old.erase("visited")
	old.erase("waypoints")
	old.water.erase("diving")
	return old


func _limits(base: Dictionary) -> void:
	var sim := Simulation.new()
	if not _check("v35 旧档装机后默认不卖，保留原机组、实料和额度", sim.restore(_v35(base)).ok
			and not _farm(sim).sale.enabled and sim.snapshot().kelp_farm == base.kelp_farm
			and sim.snapshot().materials == base.materials and sim.state.industry.coins == base.industry.coins):
		return
	var w := sim.state
	w.materials[KELP] = 9
	var origin := sim.snapshot()
	for patch in [{"keep": -1}, {"keep": 100}, {"keep": 1.0}, {"min_price": 2}, {"min_price": 5},
			{"enabled": 1}, {"level_id": 2}, {"world_seed": SEED + 1}, {"price": 3}]:
		_check("拒绝错误指令 %s" % str(patch), not _send(sim, "set_kelp_sale", SALE.merged(patch, true))
			and sim.snapshot() == origin)
	for rule in [null, {}, {"keep": 0, "min_price": 2}, {"keep": 100, "min_price": 3},
			{"keep": 1, "min_price": 3, "extra": true}]:
		var bad := origin.duplicate(true)
		bad.kelp_farm.sale = rule
		_check("拒绝损坏规则 %s" % str(rule), _reject(bad))
	var bid: Dictionary = sim.query({"kind": "kelp"}).sale_offer.quote
	_check("只保存一次，未到窗口不卖", _send(sim, "set_kelp_sale", SALE) and not _send(sim, "set_kelp_sale", SALE)
		and w.material_count(KELP) == 9 and w.industry.coins == 0 and _farm(sim).sale.price == 4)
	_check("旧协议不接受夹带规则", _reject(_v35(sim.snapshot())))
	var view: Dictionary = _farm(sim).sale
	view.keep = 99
	_check("修改副本不改真实留量", _farm(sim).sale.keep == 1)
	var events := sim.advance_to(w.tick + _farm(sim).sale.next_ticks)
	var trades := events.filter(func(e): return e.type == &"traded")
	_check("停机也按到港价卖八份，留一份", trades.size() == 1 and trades[0].payload.automatic
		and trades[0].payload.quantity == 8 and trades[0].payload.price == 32
		and w.material_count(KELP) == 1 and w.industry.coins == 32 and not _farm(sim).enabled)
	_check("同一窗口不重放，手动旧单失效", not bid.is_empty() and w.merchants.step_auto(w).is_empty()
		and not _send(sim, "merchant_sale", bid) and w.industry.coins == 32)
	_check("取消规则移除存档字段", _send(sim, "set_kelp_sale", SALE.merged({"enabled": false}, true))
		and not sim.snapshot().kelp_farm.has("sale"))
	w.materials[KELP] = 4
	sim.advance_to(28800)
	_check("已停卖跨轮仍保留库存", w.material_count(KELP) == 4 and _farm(sim).sale.price == 3)
	_check("允许只等到港", _send(sim, "set_kelp_sale", SALE.merged({"min_price": 4}, true)))
	sim.advance_to(30599)
	_check("远程低于底价不卖", w.material_count(KELP) == 4 and w.industry.coins == 32)
	w.industry.coins = 2147483642
	sim.advance_to(30600)
	_check("换轮用新价，钱包只够一份就只卖一份", w.material_count(KELP) == 3 and w.industry.coins == 2147483646)
	sim.advance_to(30750)
	_check("余量不够一份不扣料", w.material_count(KELP) == 3 and w.industry.coins == 2147483646)


func _fuel_and_sale(base: Dictionary) -> void:
	SaveManager.use_test_directory()
	SaveManager.set_test_time(START)
	var sim := Simulation.new()
	if not _check("燃料对照从同一机组开始", sim.restore(base).ok):
		return
	sim.state.materials[KELP] = 5
	var fuel := {"world_seed": SEED, "level_id": 1, "source_id": "region_01", "fuel_id": KELP}
	if not _check("仅启用生物质炉，留一份发电", _send(sim, "set_biomass_fuel", fuel)
			and _send(sim, "set_power", {"source_id": "region_01", "enabled": true})
			and _configure(sim, true) and _send(sim, "set_kelp_sale", SALE) and SaveManager.save(sim)):
		return
	var cold := _settle(10)
	if not _check("五份卖四、点火一份，未重复扣料", cold.phase == &"done" and cold.report.get("kelp_sold") == 4
			and cold.report.kelp_revenue == 16 and cold.report.fuel_used == {KELP: 1}
			and cold.report.material_delta[KELP] == -5 and _farm(cold.simulation).stored == 0):
		return
	var panel := ReportPanel.new()
	var mixed: Dictionary = cold.report.duplicate(true)
	mixed.skimmer_collected = 1
	mixed.refined = 1
	mixed.blockers = [{"place": "西岸", "reason": "缺料", "action": "补料"}]
	panel.show_report(mixed)
	var labels := []
	for i in range(panel._inventory_pages(), panel._pages() + 1):
		panel.turn(i - panel.page)
		labels.append(panel._next_label())
	_check("点火、专线、清扫、销售和待处理页互不遮挡", labels == [
		"点火耗材 >", "精炼专线 >", "水面清扫 >", "海藻收支 >", "返回时待处理 >", "回概览"])


func _remote_sale(sim: Simulation) -> void:
	if not _check("回岸并开启采收和自动出售", _gate(sim)
			and _send(sim, "set_power", {"source_id": "starter", "enabled": true})
			and _configure(sim, true) and _send(sim, "set_kelp_sale", SALE)):
		return
	sim.advance_to(sim.state.tick + 100)
	if not _check("二区不可改西岸规则，保留排程", sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok
			and not _send(sim, "set_kelp_sale", SALE.merged({"keep": 3}, true))
			and _farm(sim).sale.keep == 1 and SaveManager.save(sim)):
		return
	var online := Simulation.new()
	if not _check("异区读档恢复开关", online.restore(sim.snapshot()).ok and _farm(online).sale.enabled):
		return
	var events := online.advance_to(online.state.tick + 2700)
	var trades := events.filter(func(e): return e.type == &"traded" and e.payload.id == KELP)
	var income := 0
	for trade in trades:
		income += trade.payload.price
	_check("在线三批分次入账", trades.size() == 3 and income >= 9 and income <= 12 and _farm(online).stored == 1)
	var cold := _settle(90)
	if not _check("离线毛产量及收入各计一次，净库存不变", cold.phase == &"done"
			and cold.report.get("kelp_harvested") == 3 and cold.report.get("kelp_sold") == 3
			and cold.report.get("kelp_revenue") == income and cold.report.sold == 3 and cold.report.sold_value == income
			and cold.report.coin_delta == income and cold.report.material_delta.get(KELP, 0) == 0):
		print(cold.report)
		return
	var panel := ReportPanel.new()
	panel.show_report(cold.report)
	panel.turn(panel._detail_pages() - 1)
	_check("净变化为零仍能查看海藻收支", panel._next_label() == "海藻收支 >")
	var actual: Dictionary = cold.simulation.snapshot()
	var expected := online.snapshot()
	for field in ["tick", "kelp_farm", "ecology", "power", "materials", "industry", "production"]:
		_check("在线离线一致 · " + field, actual[field] == expected[field])
	var again := _settle(90)
	_check("同钟重进不再入账", again.phase == &"done" and again.report.is_empty()
		and again.simulation.state.industry.coins == online.state.industry.coins)
