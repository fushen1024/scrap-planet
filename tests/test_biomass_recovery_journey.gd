extends "res://tests/test_recovery_water_journey.gd"

## AL / 05.3、06.2、10.1：实走默认空世界。除隔离档的离线时钟外不改任何游戏状态。
## 先验证两岸都背负真实治理义务且资产全空；迁址、停机或等待都不应消除此义务。
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const START := 1700000000
const BILL := {"metal": 3, "plastic": 2}
const INSTALL_BUDGET := 96
var actual_sale_total := 0


func _init() -> void:
	SaveManager.use_test_directory()
	_check(SaveManager.is_test_directory() and _exhaust() and _spend() and _install(1)
		and _install(2) and _stranded() and _rescue() and _recover_income() and _filter(), "两岸同时污染、零余额且无苗种时仍能主动恢复经营")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


## 仍从旧生成器默认空档开始，保留 1,312 陆件与 23 水件的原始验收。
## 先用继承的真实接边驾驶发现地名；已发现的返程才允许空舱快移。
func _exhaust() -> bool:
	var fresh := SaveManager.start_slot(1, "new")
	if not fresh.ok:
		return false
	sim = fresh.simulation
	var levels := ConfigLoader.load_level_list()
	if not _check(sim.state.tick == 0 and sim.state.generator_version == 1 and sim.state.industry.coins == 0
			and sim.state.materials.is_empty() and sim.state.industry.products.is_empty()
			and sim.query({"kind": &"visited"}) == {1: true} and sim.query({"kind": &"waypoints"}) == {1: true},
			"默认旧地理空档开始，不改位置、资源、通行或种群"):
		return false
	var total := 0
	for id in range(1, levels.size() + 1):
		if sim.state.level_id != id and not _drive_center(id):
			return false
		var already: int = sim.state.initial_waste_count - sim.state.wastes.size()
		if not _run_region(false, true):
			print("AL 实驶清理卡住 level=", id, " pos=", sim.state.robot.pos)
			return false
		total += already + items
	if not _check(levels.size() == 20 and total == 1312 and sim.state.visited.size() == 20 and _bank(1),
			"按真实边界到访、正常吸附并回收原 20 陆区共 1312 件，再返回首岸"):
		return false
	if not _check(_drain_water() and _depleted() and sim.state.water.taken.size() == 23,
			"实造浮航和潜水、主动切层、返干岸交货，清尽原西水 23 件"):
		return false
	var w := sim.state
	var stock := w.materials.duplicate()
	for i in IndustryRules.MATERIALS.size():
		var id: String = IndustryRules.MATERIALS[i]
		actual_sale_total += int(stock.get(id, 0)) * IndustryRules.SELL[i]
		while w.material_count(id) > 0:
			var qty := mini(999, w.material_count(id))
			var sale := _command("trade", {"action": "sell", "id": id, "quantity": qty})
			if not sale.ok or sale.data.price != qty * IndustryRules.SELL[i]:
				return false
	print("AL DEPLETED land=", total, " wet=", w.water.taken.size(), " tick=", w.tick, " raw=", stock, " sales=", actual_sale_total)
	return _check(w.materials.is_empty() and w.industry.coins == actual_sale_total
			and actual_sale_total > INSTALL_BUDGET and w.industry.products.is_empty(),
			"陆水实物变卖按实际产出和原单价核清，无免费货币与存货")


func _spend() -> bool:
	var available := sim.state.industry.coins
	if not _check(_depleted() and available == actual_sale_total and sim.state.water.taken.size() == 23,
			"全星球原生废品实耗尽，余额恰等于已逐笔核对的交易流水"):
		return false
	# 实驾过界改变增益耗时，所以不继承旧闸切图的 6719 币指纹。
	# 旧买卖价差仍为 6/7；先清除模 7 的余数，再逐批减到原来恰够两套机组的 96。
	var organic := posmod((available - INSTALL_BUDGET) * 6, 7)
	if organic > 0 and not _round_trip("organic", organic, 6):
		return false
	var metal := 0
	while sim.state.industry.coins > INSTALL_BUDGET:
		var n := mini(floori(sim.state.industry.coins / 10.0),
				floori((sim.state.industry.coins - INSTALL_BUDGET) / 7.0))
		if n < 1 or not _round_trip("metal", n, 7):
			return false
		metal += n
	print("AL SPEND available=", available, " metal=", metal, " organic=", organic, " balance=", sim.state.industry.coins)
	return _check(sim.state.industry.coins == INSTALL_BUDGET and metal * 7 + organic * 6 == available - INSTALL_BUDGET
			and not _survey().available, "每批照旧价差真实交易，恰留下两套机组的采购款")


func _empty() -> bool:
	var w := sim.state
	return w.industry.coins == 0 and w.materials.values().all(func(n): return n == 0) \
		and w.industry.products.is_empty() and w.cargo.is_empty() and _depleted()


func _bank(n: int) -> bool:
	return sim.state.level_id == n or (sim.query({"kind": &"visited"}).has(n)
			and sim.submit({"type": &"fast_travel", "payload": {"id": n}}).ok)


func _plant(kind: String) -> Dictionary:
	return {"world_seed": sim.state.world_seed, "level_id": sim.state.level_id, "kind": kind}


func _install(n: int) -> bool:
	if not _bank(n):
		return false
	for id in BILL:
		if not _command("trade", {"action": "buy", "id": id, "quantity": BILL[id]}).ok:
			return false
	var result := _command("power_install", _plant("biomass"))
	if not _check(result.ok and result.data.cost == BILL and sim.state.industry.coins == 96 - 48 * n
			and sim.query({"kind": "remediation"}).industrial_load == 1,
			"第 %d 岸付 48 买料并安装生物质机，负荷实增一项" % n):
		return false
	return _check(_command("set_power", {"source_id": "region_%02d" % n, "enabled": false}).ok
		and sim.query({"kind": "remediation"}).industrial_load == 1
		and _reject("power_install", _plant("solar")), "第 %d 岸关机不等于治理，也不能覆盖原机位" % n)


func _relocate() -> bool:
	for y in sim.map.height:
		for x in sim.map.width:
			var pos := Vector2(x + 0.5, y + 0.5)
			var q := sim.query({"kind": "relocation", "target": "facility", "position": pos})
			if not q.is_empty() and q.price == 0:
				return q.from != pos and _command("move_facility", q).ok \
					and sim.query({"kind": "remediation"}).site == pos
	return false


func _offline() -> bool:
	if not SaveManager.save(sim):
		return false
	var before := sim.snapshot()
	var job := Settlement.new()
	var settled := job.begin(1, START + 300)
	for i in 200:
		if settled.phase != &"running":
			break
		job.pump()
		settled = job.progress()
	if settled.phase != &"done" or settled.report.get("coin_delta") != 0:
		return false
	sim = settled.simulation
	var after := sim.snapshot()
	return not SaveManager.recovered and after.tick == before.tick + 9000 and after.recovery == before.recovery \
		and after.power.sites == before.power.sites and after.ecology.stock.is_empty() and _empty()


func _blocked(n: int) -> bool:
	if not _bank(n):
		return false
	var local := sim.query({"kind": "remediation"})
	var eco := sim.query({"kind": "ecology"})
	var survey := _survey()
	var plant := sim.query({"kind": "power"})
	var grass := {"world_seed": sim.state.world_seed, "level_id": n, "species": GRASS, "quantity": 1}
	print("AL BANK ", n, " tick=", sim.state.tick, " cash=", sim.state.industry.coins, " stock=", eco.stock,
		" source=", local.sources, " survey=", survey.reason, " harvest=", eco.harvest_reason)
	return _check(_empty() and local.sources == ["biomass"] and local.industrial_load == 1
		and not local.installed and local.quotes.is_empty() and plant.sites.size() == 2
		and not plant.installed.enabled and plant.installed.fuel_left == 0
		and eco.stock.is_empty() and eco.harvestable == 0 and not survey.available and survey.stage == 0
		and survey.assets == 0 and survey.reason == &"unsuitable_habitat" and survey.quote.is_empty()
		and _reject("buy_specimen", grass) and _reject("harvest_fiber", grass) and _reject("trade", BUY_METAL)
		and _reject("manufacture", {"amounts": [0, 1, 2]}), "第 %d 岸无货无苗，无法买苗、采纤、买料、制滤芯或勘测" % n)


func _stranded() -> bool:
	if not _check(_empty() and _relocate() and _survey().reason == &"unsuitable_habitat",
			"第二岸确实整站免费迁址，真实机组负荷跟随原站"):
		return false
	if not _check(_offline(), "同一隔离档冷读并结算五分钟，无免费收入、苗种或废品回流"):
		return false
	var planet := sim.query({"kind": "planet"})
	for row in planet.regions.values():
		if not row.populations.values().all(func(n): return n == 0):
			return false
	return _check(planet.remaining == 0 and not planet.complete and planet.completed_tick == -1
		and planet.regions.region_1.industrial_load == 1 and planet.regions.region_2.industrial_load == 1
		and _bank(3) and _survey().reason == &"wrong_bank", "全域无种群，非河岸无勘测，清空不等于通关") \
		and _blocked(1) and _blocked(2)


func _rescue() -> bool:
	var p := sim.query({"kind": "power"})
	var request: Dictionary = p.get("retire_quote", {})
	print("AL EXIT cash=", sim.state.industry.coins, " survey=", _survey().reason, " retirement=", request)
	return _check(not request.is_empty() and _command("retire_biomass", request).ok
		and _survey().available and _empty() and _reject("retire_biomass", request), "主动报废第二岸停用机组，不返料不返款，让原有勘测恢复可用")


func _species(id: String, qty: int) -> Dictionary:
	return {"world_seed": sim.state.world_seed, "level_id": sim.state.level_id, "species": id, "quantity": qty}


func _recover_income() -> bool:
	var planet := sim.query({"kind": "planet"})
	if not _check(planet.regions.region_1.industrial_load == 1 and planet.regions.region_2.industrial_load == 0
			and not planet.complete and planet.completed_tick == -1 and _run_region(false, true),
			"剩余第一岸污染仍在，不影响另一岸的真实勘测"):
		return false
	for phase in [0, 1]:
		var mission := _survey()
		if not mission.available or mission.stage != phase or not _walk(mission.target, 0.18):
			return false
		_step(Vector2.ZERO)
		var proof := _survey()
		if not proof.ready or not _command("survey_recovery", proof.quote).ok:
			return false
	if not _check(_empty() and _survey().stage == 2 and _survey().bank == 2
			and sim.query({"kind": "ecology"}).stock == {GRASS: 1, FLOWER: 1, BUTTERFLY: 2},
			"亲自走到两处新勘测点，只获得最小繁殖种群"):
		return false
	for id in [GRASS, FLOWER]:
		if not _command("introduce_species", _species(id, 1)).ok:
			return false
	sim.advance_to(sim.state.tick + 3600)
	if not _command("introduce_species", _species(BUTTERFLY, 2)).ok:
		return false
	for count in [5, 6, 2]:
		sim.advance_to(sim.state.tick + 900 * count + (900 if count == 5 else 0))
		if not _command("harvest_fiber", _species(GRASS, count)).ok or _grass() != ROOTS:
			return false
		for i in count:
			var offer: Dictionary = sim.query({"kind": "industry"}).fiber_offer
			if not _command("trade", offer.quote).ok:
				return false
	return _check(sim.state.industry.coins == 26 and _depleted() and not _survey().available,
		"依靠生长分批采售 13 份纤维实得 26 币，每轮保留六株")


func _filter() -> bool:
	if not _bank(1):
		return false
	for id in ["plastic", "organic"]:
		var count := 1 if id == "plastic" else 2
		if not _command("trade", {"action": "buy", "id": id, "quantity": count}).ok:
			return false
	var made := _command("manufacture", {"amounts": [0, 1, 2]})
	if not made.ok or made.data.product != "filter":
		return false
	var q := sim.query({"kind": "remediation_quote", "filter": "filter/%d" % made.data.grade})
	if not _check(_command("install_filter", q).ok and sim.state.industry.coins == 1
			and sim.state.industry.products.is_empty() and SaveManager.save(sim),
			"实付 25 币购一塑两有机，制造并消费滤芯治理第一岸"):
		return false
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok:
		return false
	sim = opened.simulation
	var planet := sim.query({"kind": "planet"})
	var p := sim.query({"kind": "power"})
	print("AL RECOVERED tick=", sim.state.tick, " balance=", sim.state.industry.coins, " sites=", p.sites.size())
	return _check(not SaveManager.recovered and p.sites.size() == 1 and p.installed.kind == "biomass"
		and planet.regions.region_1.industrial_load == 0 and planet.regions.region_2.industrial_load == 0
		and _depleted() and sim.state.industry.coins == 1 and _survey().stage == 2
		and sim.query({"kind": "remediation"}).installed and _bank(2) and not _survey().available
		and sim.query({"kind": "power"}).installed.is_empty() and not planet.complete and planet.completed_tick == -1,
		"重开保留一台已治理机组、一个空机位和一币，不重领、不刷废品、不误通关")
