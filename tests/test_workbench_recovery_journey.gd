extends "res://tests/test_recovery_economy.gd"

## AU · 10.1 / 05.1 / 06.2。只用首岸一次勘测恢复生计；没有生物质机，也没有第二片农场。
const BILL := {"metal": 6, "plastic": 3, "organic": 1}


func _init() -> void:
	SaveManager.use_test_directory()
	var ready := _spend_down() and _walk_survey() and _grow() and _fund_kit() and _upgrade() and _reopen()
	if ready:
		_check(_resume_income(), "仅有的再生收入被升台中断后，仍可主动恢复采收并完成一次真实交易")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if ready and not failed and passed == 24 else 1)


## 基类 _exhaust 直接 setup 模拟器。这里必须保留由新建槽创建的世界和会话，再验证主档。
func _exhaust() -> bool:
	if not _check(SaveManager.is_test_directory() and not SaveManager.has_save()
			and SaveManager.slots()[0].status == "empty", "隔离首槽没有主档或备份"):
		return false
	var opened := SaveManager.start_slot(1, "new")
	if not opened.ok:
		return false
	sim = opened.simulation
	if not _check(sim.state.world_seed == 2024 and sim.state.generator_version == 1 and sim.state.tick == 0
			and SaveManager.owns_active_session(sim) and sim.query({"kind": &"visited"}) == {1: true}
			and sim.query({"kind": &"waypoints"}) == {1: true} and sim.state.industry.coins == 0 and sim.state.materials.is_empty() and sim.state.industry.products.is_empty(),
			"正常新建首槽，默认世界无钱无货"):
		return false
	var total := 0
	_arrived_pickups = 0
	for id in range(1, 21):
		if sim.state.level_id != id or not _run_region(false, true) or clears != 1 \
				or items + _arrived_pickups != sim.state.initial_waste_count or not sim._first_facility().input.is_empty() \
				or not sim._first_facility().output.is_empty():
			print("AU 清理未完成 ", id, " items=", items, " arrival=", _arrived_pickups, " pos=", sim.state.robot.pos)
			return false
		total += items + _arrived_pickups
		if id < 20 and not _drive_to_adjacent(id + 1):
			return false
	if not _check(total == 1312 and sim.state.visited.size() == 20 and _command("fast_travel", {"id": 1}).ok
			and sim.state.level_id == 1 and _drain_water() and sim.state.water.taken.size() == 23 and _depleted()
			and SaveManager.owns_active_session(sim), "真实接边驶遍 20 区并回收 1312 件陆地与 23 件西水废品"):
		return false
	print("AU NATIVE land=", total, " water=", sim.state.water.taken.size(), " tick=", sim.state.tick, " materials=", sim.state.materials)
	for id in IndustryRules.MATERIALS:
		while sim.state.material_count(id) > 0:
			var qty := mini(999, sim.state.material_count(id))
			if not _command("trade", {"action": "sell", "id": id, "quantity": qty}).ok:
				return false
	return sim.state.materials.is_empty() and sim.state.industry.products.is_empty()


func _harvest_and_sell(n: int) -> bool:
	var before := sim.state.industry.coins
	if not _command("harvest_fiber", _species(GRASS, n)).ok or _grass() < ROOTS:
		return false
	for i in n:
		var offer: Dictionary = sim.query({"kind": "industry"}).fiber_offer
		if offer.price != 2 or offer.available != n - i or not _command("trade", offer.quote).ok:
			return false
	return sim.state.industry.coins == before + 2 * n and sim.state.material_count("plant_fiber") == 0


func _fund_kit() -> bool:
	# 初始已有 11 株。只收超过 6 株的新增部分，并始终留够下一轮的自然繁殖量。
	for batch in 9:
		var count := 6 if batch < 8 else 3
		sim.advance_to(sim.state.tick + 900 * (1 if batch == 0 else count))
		if not _harvest_and_sell(count) or _grass() != ROOTS:
			return false
	if not _check(sim.state.industry.coins == 102 and _round_trip("metal", 1, 7) and sim.state.industry.coins == 95,
			"九轮留六共采售 51 份纤维得 102 币，一次金属买卖后余 95 币"):
		return false
	for id in BILL:
		if not _command("trade", {"action": "buy", "id": id, "quantity": BILL[id]}).ok:
			return false
	return _check(sim.state.industry.coins == 0 and sim.state.materials == BILL,
		"按常驻店实价购 6 金属、3 塑料、1 有机，余款为零")


func _upgrade() -> bool:
	var kit := ""
	for id in ["alloy_blank", "precision_rotor", "factory_kit"]:
		var request := {"line": "industrial", "amounts": IndustryRules.RECIPES[id].min}
		if not kit.is_empty():
			request.parts = {kit: 1}
		var made := _command("manufacture", request)
		if not made.ok or made.data.product != id:
			return false
		kit = "%s/%d" % [id, made.data.grade]
		if sim.state.industry.products != {kit: 1}:
			return false
	var q := sim.query({"kind": "workbench_quote", "kit": kit})
	if not _check(q.get("kit") == kit and _command("upgrade_workbench", q).ok
			and sim.state.industry.bench_level == 2 and _reject("upgrade_workbench", q)
			and sim.state.industry.products.is_empty(), "三道工序实扣对应品质零件，唯一套件用于升级首岸二级台"):
		return false
	print("AU UPGRADE tick=", sim.state.tick, " kit=", kit, " balance=", sim.state.industry.coins,
		" materials=", sim.state.materials, " grass=", _grass())
	return _check(SaveManager.save(sim), "无货无钱状态正常落盘")


func _reopen() -> bool:
	var tick := sim.state.tick
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok:
		return false
	sim = opened.simulation
	if not _check(not SaveManager.recovered and sim.state.tick == tick and sim.state.industry.bench_level == 2
			and sim.query({"kind": "power"}).sites.is_empty(), "主档重开保留二级台，未安装任何机组"):
		return false
	sim.advance_to(tick + 9000)
	var local := sim.query({"kind": "remediation"})
	var eco := sim.query({"kind": "ecology"})
	var planet := sim.query({"kind": "planet"})
	for key in planet.regions:
		if key != "region_1" and not planet.regions[key].populations.values().all(func(n): return n == 0):
			return false
	print("AU STALLED tick=", sim.state.tick, " source=", local.sources, " filters=", local.quotes,
		" cash=", sim.state.industry.coins, " stock=", eco.stock, " survey=", _survey().reason,
		" harvest=", eco.harvest_reason, " grass=", _grass(), " remaining=", planet.remaining)
	if not _check(_depleted() and planet.remaining == 0 and not planet.complete and planet.completed_tick == -1
			and sim.state.industry.coins == 0 and sim.state.industry.products.is_empty()
			and sim.state.materials.values().all(func(n): return n == 0) and eco.stock.is_empty()
			and _survey().reason == &"claimed" and _survey().bank == 1 and _survey().stage == 2,
			"五分钟后全图无废品回流、无别处种群或可卖资产，首岸勘测已用完"):
		return false
	return _check(local.sources == ["workbench"] and local.industrial_load == 1 and local.quotes.is_empty()
		and not local.installed and _grass() == ROOTS and eco.harvest_reason == &"industrial_load"
		and _reject("harvest_fiber", _species(GRASS, 1)) and _reject("trade", BUY_METAL)
		and _reject("buy_specimen", _species(GRASS, 1)) and _reject("manufacture", {"amounts": [0, 1, 2]}),
		"唯一污染源为制造台，原有繁育地停产；无滤芯、买不起材料或新苗，不能靠等待采收")


func _resume_income() -> bool:
	var q: Dictionary = sim.query({"kind": "industry"}).get("bench_retire_quote", {})
	var before := sim.snapshot()
	if q.is_empty() or not _command("retire_workbench", q).ok:
		return false
	before.industry.bench_level = 1
	if not _check(before == sim.snapshot() and _reject("retire_workbench", q)
			and sim.query({"kind": "remediation"}).industrial_load == 0
			and not sim.query({"kind": "planet"}).complete and SaveManager.save(sim),
			"只拆除二级改装，不退款、不返件、不赠滤芯或触发首达"):
		return false
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok:
		return false
	sim = opened.simulation
	if not _check(not SaveManager.recovered and sim.state.industry.bench_level == 1 and _grass() == ROOTS
			and sim.state.industry.coins == 0 and _survey().reason == &"claimed" and _depleted(),
			"主档保留一级台与原有六株，不重发勘测或材料"):
		return false
	sim.advance_to(sim.state.tick + 899)
	if not _check(_grass() == ROOTS and _reject("harvest_fiber", _species(GRASS, 1)), "差一步也不能提前收获"):
		return false
	sim.advance_to(sim.state.tick + 1)
	if not _harvest_and_sell(1) or sim.state.industry.coins != 2 or not SaveManager.save(sim):
		return false
	opened = SaveManager.start_slot(1, "continue")
	if not opened.ok:
		return false
	sim = opened.simulation
	print("AU RECOVERED tick=", sim.state.tick, " balance=", sim.state.industry.coins, " grass=", _grass())
	return not SaveManager.recovered and _grass() == ROOTS and sim.state.industry.coins == 2 \
		and _survey().reason == &"claimed" and _depleted() and _reject("retire_workbench", q)
