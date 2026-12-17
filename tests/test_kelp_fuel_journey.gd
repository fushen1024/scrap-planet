extends "res://tests/test_kelp_economy.gd"

## 05.3 / 06.2 真实首区供电。只发玩家命令和方向输入，既不直接设负荷也不注入库存。
## 加速固定模拟步；测试槽只做实际存取，不模拟墙钟与离线结算。
const SEED_ID := 38157
const SUPPLY_STEPS := 300
# 运行期点火计数不随存档携带；跨会话合计只在测试账上相加。
var _paid_before_reopen := 0


func _grid_reading() -> Dictionary:
	return sim.query({"kind": "power"})


func _stored(amount: int) -> bool:
	return sim.state.material_count(KELP) == amount and _kelp().stored == amount \
		and sim.state.material_count("organic") == 36 and sim.state.industry.coins == 0


func _clean_and_plant() -> bool:
	var start := SaveManager.start_slot(2, "new", SEED_ID)
	if not start.ok:
		return false
	sim = start.simulation
	var w := sim.state
	if not _check(w.world_seed == SEED_ID and w.level_id == 1 and w.materials.is_empty()
			and w.industry.coins == 0 and w.industry.products.is_empty() and w.water.equipment == 0
			and _grid_reading().installed.is_empty(),
			"空档开始，未预置电源设备、钱、装备或原料"):
		return false
	if not _check(_drain_water() and w.initial_waste_count == 36 and w.wastes.is_empty()
			and w.water.taken.size() == 23 and w.water.equipment == Water.DEEP
			and w.materials == {"metal": 58, "plastic": 41, "organic": 36},
			"实驾清陆地36件、装浮航及潜水，西水23件全部运回加工入库"):
		print("KELP POWER salvage ", w.materials, " ", w.robot.pos)
		return false
	if not _check(_command("trade", {"action": "sell", "id": "metal", "quantity": 36}).ok
			and _command("trade", {"action": "sell", "id": "plastic", "quantity": 2}).ok
			and w.industry.coins == 112, "只变卖回收所得，36金属和2塑料到账112币"):
		return false
	var founders := {"coastal_kelp": 3, "floating_leaf": 1, "reef_fish": 2}
	for id in founders:
		var req := _species(id, founders[id])
		req.zone = "west_water"
		if not _command("buy_specimen", req).ok or not _command("introduce_species", req).ok:
			return false
	var wet: Dictionary = sim.query({"kind": "ecology"}).west_water
	if not _check(_stored(0) and wet.rows[0].quantity == 3 and wet.rows[1].quantity == 1
			and wet.rows[2].quantity == 2 and wet.stock.is_empty() and wet.quality == 10000,
			"实付112币在西水投3藻1叶2鱼，未自动获得可燃原料"):
		return false
	sim.advance_to(w.tick + PERIOD * 9)
	return _check(_kelp().population == 12 and _stored(0) and _go_to_bed() and _kelp().ready,
		"等到12株满床，再沿真实航线驶抵近海末株；到达本身不采收")


func _install_source() -> bool:
	if not _check(_command("power_install", {"world_seed": SEED_ID, "level_id": 1, "kind": "biomass"}).ok
			and sim.state.materials == {"metal": 19, "plastic": 37, "organic": 36}
			and _grid_reading().installed.kind == "biomass" and _local().industrial_load == 1
			and sim.query({"kind": "ecology"}).west_water.industrial_load == 0,
			"用3金属2塑料实装生物质机，治理义务计入陆地，不改写西水"):
		return false
	var selected := _command("set_biomass_fuel", {"world_seed": SEED_ID, "level_id": 1,
		"source_id": _grid_reading().installed.source_id, "fuel_id": KELP})
	return _check(selected.ok and _grid_reading().installed.get("fuel_id") == KELP and _stored(0),
		"明确指定海藻原料供电，不凭床中活株预支，也不自动切回有机")


func _furnace_balance(spent: int, left: int) -> bool:
	var site: Dictionary = _grid_reading().installed
	return site.fuel_id == KELP and site.fuel_left == left \
		and site.active_fuel_id == (KELP if left > 0 else "") \
		and sim.state.power.fuel_totals() == {"organic": 0, "kelp_biomass": spent - _paid_before_reopen}


func _bench(products: int, remaining: int) -> bool:
	var w := sim.state
	var count := 0
	for key in w.industry.products:
		if not key.begins_with("bearing/"):
			return false
		count += int(w.industry.products[key])
	var job: Dictionary = w.industry.production.job
	return count == products and w.material_count("metal") == 19 - 2 * products \
		and w.material_count("plastic") == 37 - products and job.get("remaining", 0) == remaining \
		and (job.is_empty() if remaining == 0 else job.cost == {"metal": 2, "plastic": 1})


func _starter(enabled: bool) -> bool:
	return _command("set_power", {"source_id": "starter", "enabled": enabled}).ok


func _produce() -> bool:
	return _command("blueprint", {"action": "start", "id": "plan_1", "rev": 1}).ok


func _stalled() -> bool:
	var power := _grid_reading()
	return not power.starter_enabled and power.lines == 1 and power.demand == 24 \
		and power.fuel_starved and power.supply == 0 and power.efficiency == 0


func _burning() -> bool:
	var power := _grid_reading()
	return not power.starter_enabled and power.lines == 1 and power.demand == 24 \
		and not power.fuel_starved and power.supply == 48 and power.efficiency == 1


func _at_bed() -> bool:
	var offer := _kelp()
	if not offer.ready or offer.population != 12 or not _stored(0):
		return false
	var cut := _command("harvest_kelp", offer.quote)
	return cut.ok and cut.data.materials == {KELP: 1} and _stored(1) and _kelp().population == 11 \
		and _reject("harvest_kelp", offer.quote)


func _restart() -> bool:
	if not SaveManager.save(sim):
		return false
	var before := sim.snapshot()
	var reopened := SaveManager.start_slot(2, "continue")
	if not reopened.ok or SaveManager.recovered:
		return false
	_paid_before_reopen += int(sim.state.power.fuel_totals()[KELP])
	sim = reopened.simulation
	return sim.snapshot() == before and not _grid_reading().starter_enabled \
		and sim.state.power.fuel_totals() == {"organic": 0, "kelp_biomass": 0}


func _furnace_story() -> bool:
	if not _check(_command("manufacture", {"amounts": [2, 1, 0]}).ok
			and _command("blueprint", {"action": "save"}).ok and _bench(1, 0)
			and _produce() and _starter(false), "自制首件轴承，存图启用生产，关闭原初电源"):
		return false
	sim.advance_to(sim.state.tick + 1)
	if not _check(_stalled() and _bench(1, 90) and _furnace_balance(0, 0) and _stored(0)
			and _kelp().population == 12, "有机36份且满床，只有待加工的24负载，缺实采藻停在90步"):
		return false
	if not _check(_at_bed() and _furnace_balance(0, 0), "实采一份入仓不提前扣，旧凭据不能重复采收"):
		return false
	var start := sim.state.tick
	if not _starter(true):
		return false
	sim.advance_to(start + 90)
	if not _check(_grid_reading().supply == 96 and _grid_reading().demand == 24
			and _furnace_balance(0, 0) and _stored(1) and _bench(2, 0),
			"原初96足够，90步一批完工，实采藻未燃烧"):
		return false
	if not _command("blueprint", {"action": "stop"}).ok or not _starter(false):
		return false
	sim.advance_to(start + 91)
	if not _check(_grid_reading().demand == 0 and _grid_reading().supply == 0
			and _furnace_balance(0, 0) and _stored(1), "关闭原初且零负荷，实物足够也不启炉"):
		return false
	var sale: Dictionary = _kelp().sale_offer.quote
	if sale.is_empty() or not _produce():
		return false
	var ignition := sim.state.tick
	sim.advance_to(ignition + 1)
	if not _check(_burning() and _furnace_balance(1, 299) and _bench(2, 89) and _stored(0)
			and _reject("merchant_sale", sale), "一份藻材只扣一次，48功率真实推进一格，旧卖单不能再扣货"):
		return false
	if not _check(_restart() and _furnace_balance(1, 299) and _bench(2, 89) and _stored(0),
			"二号槽真实落盘重开，保留指定燃料、已付299步及在制批"):
		return false
	var events := sim.advance_to(ignition + SUPPLY_STEPS - 1)
	var produced := events.filter(func(e): return e.type == &"auto_finished")
	if not _check(produced.size() == 3 and _burning() and _furnace_balance(1, 1)
			and _bench(5, 61) and _stored(0), "第299有效步三次完工，第四批剩61步，未重复收费"):
		return false
	sim.advance_to(ignition + SUPPLY_STEPS)
	if not _check(_burning() and _furnace_balance(1, 0) and _stored(0) and _bench(5, 60),
			"第300步仍供满电，已付炉时归零且没有额外扣料"):
		return false
	sim.advance_to(ignition + SUPPLY_STEPS + 1)
	if not _check(_stalled() and _furnace_balance(1, 0) and _stored(0) and _bench(5, 60),
			"第301步立即缺藻停机，保留36份有机及第四批进度"):
		return false
	sim.advance_to(start + PERIOD - 1)
	if not _check(_kelp().population == 11 and _stalled() and _stored(0)
			and _furnace_balance(1, 0) and _bench(5, 60), "采后899步仍少一株，旧炉时耗尽不会恢复"):
		return false
	sim.advance_to(start + PERIOD)
	if not _check(_kelp().population == 12 and _kelp().ready and _stalled() and _stored(0)
			and _furnace_balance(1, 0) and _bench(5, 60), "采后900步新长一株，仍不进入电网或补贴在制任务"):
		return false
	if not _check(_at_bed() and _furnace_balance(1, 0), "原地再次亲采回涨的末株，电网尚未消费"):
		return false
	sim.advance_to(start + PERIOD + 1)
	if not _check(_burning() and _stored(0) and _furnace_balance(2, 299) and _bench(5, 59),
			"第二份藻材实扣，停在60步的原批恢复而非重开"):
		return false
	if not _command("blueprint", {"action": "stop"}).ok:
		return false
	sim.advance_to(start + PERIOD + 60)
	if not _check(_burning() and _stored(0) and _furnace_balance(2, 240) and _bench(6, 0),
			"原批只用余下60步，合计首件加五次自动实产，第二炉仍有240"):
		return false
	sim.advance_to(start + PERIOD + 90)
	print("KELP FUEL t=", start, " → ", sim.state.tick, " heat=", _grid_reading().installed.fuel_left,
		" paid=", _paid_before_reopen + int(sim.state.power.fuel_totals()[KELP]), " products=", sim.state.industry.products)
	return _check(_grid_reading().demand == 0 and _stored(0) and _furnace_balance(2, 240)
		and _bench(6, 0) and _restart() and _furnace_balance(2, 240) and _stored(0), "停产30步未侵蚀已付炉时，重启仍无赠料")


func _init() -> void:
	SaveManager.use_test_directory()
	_check(_clean_and_plant() and _install_source() and _furnace_story(), "西水实采供电闭环")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == 24 else 1)
