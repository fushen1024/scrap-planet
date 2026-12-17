extends "res://tests/test_renewable_industry.gd"

## 真实软锁复现与恢复：不改档，不传送，不造币、垃圾、材料或种群。
## 仅覆盖默认世界首区，02 区触屏路线由独立用例验证。
const BUY_METAL := {"action": "buy", "id": "metal"}
const GRASS := "fiber_grass"
const FLOWER := "starflower"
const BUTTERFLY := "meadow_butterfly"
# 20 区实际接边路线改变拾取/增益时间；总收入来自原路实得 1089 金属、790 塑料、773 有机的卖价。
const ROAD_SALE_TOTAL := 1089 * 3 + 790 * 2 + 773 * 2


func _survey() -> Dictionary:
	return sim.query({"kind": "recovery_order"})


func _round_trip(id: String, n: int, loss: int) -> bool:
	var start := sim.state.industry.coins
	return _command("trade", {"action": "buy", "id": id, "quantity": n}).ok \
		and _command("trade", {"action": "sell", "id": id, "quantity": n}).ok \
		and sim.state.industry.coins == start - n * loss and sim.state.material_count(id) == 0


func _spend_down() -> bool:
	if not _exhaust():
		return false
	var w := sim.state
	if not _check(w.industry.coins == ROAD_SALE_TOTAL and _depleted(),
			"末期清空 20 陆区及西水域，接边实走所得原料全部变卖实得 6393"):
		return false
	if not _round_trip("organic", 6, 6):
		return false
	for n in [600, 200, 70, 25, 8, 3, 1]:
		if not _round_trip("metal", n, 7):
			return false
	if not _check(w.industry.coins == 8 and _command("buy_specimen", _species(GRASS, 1)).ok and w.industry.coins == 0,
			"合法低卖高买耗去 6349+36，再花 8 币只剩一株草苗"):
		return false
	sim.advance_to(w.tick + 9000)
	print("ZERO_WALLET tick=", w.tick, " cash=", w.industry.coins, " stock=", sim.query({"kind": "ecology"}).stock)
	return _check(_depleted() and w.industry.coins == 0 and w.materials.is_empty() and w.industry.products.is_empty()
		and sim.query({"kind": "ecology"}).stock == {GRASS: 1} and _reject("trade", BUY_METAL)
		and _reject("buy_specimen", _species(FLOWER, 1)) and _reject("harvest_fiber", _species(GRASS, 1)),
		"仅等待五分钟没有垃圾回流、免费收益或种群，无法买金属、买花或收草")


func _walk_survey() -> bool:
	var request := _survey()
	if not _check(request.get("available", false) and request.get("level_id") == 1
			and request.grant == {FLOWER: 1, BUTTERFLY: 2}, "正式调查只补缺的一花两蝶，不含已有草苗"):
		return false
	for phase in [0, 1]:
		var mission := _survey()
		if mission.stage != phase or not _walk(mission.target, 0.18):
			return false
		_step(Vector2.ZERO)
		var proof := _survey()
		if not proof.ready or proof.quote.is_empty():
			return false
		var done := _command("survey_recovery", proof.quote)
		var expected := "survey_started" if phase == 0 else "survey_completed"
		if not _check(done.ok and done.events[0].type == expected and _reject("survey_recovery", proof.quote)
				and sim.state.materials.is_empty() and sim.state.industry.coins == 0,
				"亲自走到调查点 %d，不发钱、不发材料、不可重复交付" % (phase + 1)):
			return false
	return _check(sim.query({"kind": "ecology"}).stock == {GRASS: 1, FLOWER: 1, BUTTERFLY: 2}
		and not _survey().available and _survey().quote.is_empty(), "总库存一草一花两蝶，每局同一份救助")


func _grow() -> bool:
	var w := sim.state
	var start := w.tick
	if not _command("introduce_species", _species(GRASS, 1)).ok or not _command("introduce_species", _species(FLOWER, 1)).ok:
		return false
	var pair := _species(BUTTERFLY, 2)
	sim.advance_to(start + 3599)
	if not _check(_reject("introduce_species", pair), "一花长到三花差一步，仍不能放蝶"):
		return false
	sim.advance_to(start + 3600)
	if not _command("introduce_species", pair).ok:
		return false
	sim.advance_to(start + 8999)
	if not _check(_reject("harvest_fiber", _species(GRASS, 1)) and w.industry.coins == 0,
			"蝶未长到四只，仍不能采集"):
		return false
	sim.advance_to(start + 9000)
	return _check(_grass() == 11 and sim.query({"kind": "ecology"}).harvestable == 5
		and w.materials.is_empty() and w.industry.coins == 0, "经真实生长 9000 步，草十一可采五，尚未产生收入")


func _sell() -> bool:
	var w := sim.state
	if not _command("harvest_fiber", _species(GRASS, 5)).ok or _grass() != ROOTS:
		return false
	for i in 5:
		var offer: Dictionary = sim.query({"kind": "industry"}).get("fiber_offer", {})
		if offer.get("price") != 2 or offer.get("available") != 5 - i or offer.quote.is_empty():
			return false
		var sold := _command("trade", offer.quote)
		if not sold.ok or sold.data.price != 2 or w.industry.coins != 2 * (i + 1) or w.material_count("plant_fiber") != 4 - i \
				or not _reject("trade", offer.quote) or (i < 4 and not _reject("trade", BUY_METAL)):
			return false
	if not _check(w.industry.coins == 10 and _command("trade", BUY_METAL).ok and w.industry.coins == 0
			and w.material_count("metal") == 1 and _reject("trade", BUY_METAL),
			"逐份卖五次才够首份金属；付足十币，不能透支第二份"):
		return false
	sim.advance_to(w.tick + 2700)
	if not _check(_command("harvest_fiber", _species(GRASS, 3)).ok and _grass() == ROOTS
			and _command("refine_fiber", {"batches": 1}).ok, "新一轮留足六株，实收三纤维、精炼三树脂"):
		return false
	var result := _command("manufacture", SAMPLE)
	if not result.ok or result.data.cost != DEBIT or result.data.product != "casing":
		return false
	var key := "casing/%d" % result.data.grade
	if not _command("trade", {"action": "sell", "id": key}).ok:
		return false
	var price := IndustryRules.product_price("casing", result.data.grade)
	print("RECOVERED tick=", w.tick, " price=", price, " key=", key, " cash=", w.industry.coins)
	if not _check(w.industry.coins == price and price >= 10 and w.material_count("metal") == 0
			and w.material_count("bio_resin") == 0 and _depleted() and not _survey().available,
			"真实投入金属和再生树脂制壳，售价足以继续购买金属，清理进度不倒退"):
		return false
	var one := _species(GRASS, 1)
	if not _command("buy_specimen", one).ok or not _command("introduce_species", one).ok \
			or not _command("harvest_fiber", one).ok:
		return false
	return _check(_command("trade", sim.query({"kind": "industry"}).fiber_offer.quote).ok
		and w.industry.coins == price - 8 + 2 and _grass() == ROOTS and _depleted(),
		"不等待生长而即买即种即收，八币进两币出，不能套利")


func _init() -> void:
	_check(_spend_down() and _walk_survey() and _grow() and _sell(), "无注资零余额调查、培育、交易与再生制造闭环")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
