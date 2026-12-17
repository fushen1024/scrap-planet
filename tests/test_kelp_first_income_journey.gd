extends "res://tests/test_renewable_industry.gd"

## AC / 05.4、06.2、10.1：空槽到首笔自动藻材收入。沿用方向输入和实物回收助手。
## 不读示例档、不赠转子或资金。计时为模拟步，未包含菜单阅读、选路和真人操作耗时。
const Market := preload("res://data/merchant_rules.gd")
const KELP := "kelp_biomass"
const SEEDS := [2024, 38157, 0, ConfigLoader.MAX_WORLD_SEED]
const RESERVE := 3
var _land_tick := -1


func _init() -> void:
	for world_seed in SEEDS:
		SaveManager.use_test_directory()
		var ok := SaveManager.is_test_directory() and _salvage(world_seed) and _build() and _sell_surplus()
		_check(ok, "种子 %d 从零开局到首笔自动海藻成交" % world_seed)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _farm() -> Dictionary:
	return sim.query({"kind": "kelp_farm"})


func _run_region(last: bool, stop_before_gate := false) -> bool:
	if not super(last, stop_before_gate):
		return false
	_land_tick = sim.state.tick
	return true


func _salvage(world_seed: int) -> bool:
	var start := SaveManager.start_slot(1, "new", world_seed)
	if not start.ok:
		return false
	sim = start.simulation
	var w := sim.state
	if not _check(w.world_seed == world_seed and w.tick == 0 and w.level_id == 1
			and sim.query({"kind": "waypoints"}) == {1: true} and sim.query({"kind": "visited"}) == {1: true}
			and w.materials.is_empty() and w.industry.coins == 0 and w.industry.products.is_empty()
			and w.water.equipment == 0 and _farm().population == 0 and not _farm().installed
			and not _farm().blueprint.owned, "新建空档，无装备、库存、资金、种群或许可"):
		return false
	if not _check(_drain_water() and w.initial_waste_count == 36 and items == 59 and w.wastes.is_empty() and w.water.taken.size() == 23
			and w.water.equipment == Water.DEEP and w.cargo.is_empty() and w.industry.coins == 0,
			"摇杆清空首区，实付两套模块并加工全部水货"):
		print("AC SALVAGE BLOCKED seed=", world_seed, " collected=", items, " land=", w.initial_waste_count, " water=", w.water.taken.size())
		return false
	print("AC SALVAGE seed=", world_seed, " land_tick=", _land_tick, " shore_tick=", w.tick, " materials=", w.materials)
	return _check(_command("trade", {"action": "sell", "id": "metal", "quantity": 40}).ok
		and _command("trade", {"action": "sell", "id": "plastic", "quantity": 16}).ok
		and w.industry.coins == 152, "只售回收所得 40 金属和 16 塑料，收入 152 币")


func _build() -> bool:
	var w := sim.state
	var founders := {"coastal_kelp": 3, "floating_leaf": 1, "reef_fish": 2}
	for id in founders:
		var request := _species(id, founders[id])
		request.zone = "west_water"
		if not _command("buy_specimen", request).ok or not _command("introduce_species", request).ok:
			return false
	var quote: Dictionary = _farm().blueprint.quote
	if not _check(_farm().population == 3 and w.industry.coins == 40 and quote.get("price") == 40
			and _command("merchant_buy", quote).ok and _farm().blueprint.owned and w.industry.coins == 0
			and w.industry.products.is_empty(), "西水投三藻一叶两鱼花费 112，余款购买图纸不送机组"):
		return false
	var before := w.materials.duplicate()
	var blank := _command("manufacture", {"line": "industrial", "amounts": [3, 0, 0]})
	if not blank.ok or blank.data.product != "alloy_blank":
		return false
	var part := "alloy_blank/%d" % blank.data.grade
	var made := _command("manufacture", {"line": "industrial", "amounts": [2, 1, 0], "parts": {part: 1}})
	before.metal -= 5
	before.plastic -= 1
	if not _check(made.ok and made.data.product == "precision_rotor" and w.materials == before
			and w.industry.products == {"precision_rotor/%d" % made.data.grade: 1},
			"五金一塑经合金坯实制一枚转子，沿用自然抽取的品质"):
		return false
	var rotor := "precision_rotor/%d" % made.data.grade
	var planted := w.tick
	sim.advance_to(planted + 5399)
	if not _check(_farm().quotes.is_empty() and _farm().reason == &"ecology_incomplete"
			and _farm().stored == 0, "鱼群未达标的最后一步不能提前装机或收取"):
		return false
	sim.advance_to(planted + 5400)
	var ticket: Dictionary = _farm().quotes.get(rotor, {})
	if not _check(_farm().population == 9 and not ticket.is_empty() and _command("install_kelp_farm", ticket).ok
			and w.industry.products.is_empty() and _farm().installed and not _farm().enabled
			and not _farm().sale.enabled and _farm().sale.keep == RESERVE,
			"自然生长 180 秒后核销对应转子，初始停机、停卖，建议库存留三"):
		return false
	print("AC INSTALLED seed=", w.world_seed, " tick=", w.tick, " rotor=", rotor, " period=", _farm().period_ticks)
	var control := {"world_seed": w.world_seed, "level_id": 1, "enabled": true}
	return _check(_command("set_kelp_farm", control.merged({"keep": 6, "quota": -1})).ok
		and _command("set_kelp_sale", control.merged({"keep": RESERVE, "min_price": 3})).ok
		and _farm().reason == &"ok" and _farm().stored == 0 and w.industry.coins == 0,
		"开启持续采收和自动出售，母床留六与仓库留三分别核算")


func _sell_surplus() -> bool:
	var w := sim.state
	var start := w.tick
	var period: int = _farm().period_ticks
	var surplus := start + (RESERVE + 1) * period
	var due := ceili(float(surplus) / Market.AUTO_TICKS) * Market.AUTO_TICKS
	var events := sim.advance_to(due - 1)
	var cuts := events.filter(func(e): return e.type == &"kelp_harvested")
	if not _check(not events.any(func(e): return e.type == &"traded") and w.industry.coins == 0
			and cuts.size() == RESERVE + int(surplus < due) and _farm().stored == cuts.size()
			and cuts[0].tick == start + period and cuts.all(func(e): return e.payload.automatic and e.payload.quantity == 1),
			"开机至首笔交易前一步只有实际采收，未提前发钱"):
		return false
	events = sim.advance_to(due)
	var trades := events.filter(func(e): return e.type == &"traded")
	var price := 4 if due % (2 * Market.VISIT_TICKS) >= Market.VISIT_TICKS else 3
	if not _check(trades.size() == 1 and trades[0].tick == due and trades[0].payload.automatic
			and trades[0].payload.id == KELP and trades[0].payload.merchant_id == "growers_guild"
			and trades[0].payload.quantity == 1 and trades[0].payload.coin_delta == price
			and w.industry.coins == price and _farm().harvested == RESERVE + 1
			and _farm().stored == RESERVE and _farm().population >= 6,
			"第四份产出的首个交易窗口只售一份，成交按当时到港或远程价"):
		return false
	print("AC RECEIPT seed=", w.world_seed, " first_cut=", cuts[0].tick, " surplus=", surplus, " sale=", due,
			" seconds=", float(due) / Simulation.STEPS_PER_SECOND, " coins=", price, " stored=", _farm().stored)
	if not SaveManager.save(sim):
		return false
	var saved := sim.snapshot()
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok:
		return false
	sim = opened.simulation
	return _check(not SaveManager.recovered and saved == sim.snapshot()
		and not sim.advance_to(due + Market.AUTO_TICKS).any(func(e): return e.type == &"traded")
		and _farm().stored == RESERVE and sim.state.industry.coins == price,
		"主档同钟续玩，跨下一个交易窗口也不重收或透支留量")
