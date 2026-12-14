extends "res://tests/test_planet_journey.gd"

## 06.2 / G09 原废彻底耗尽后重建产出。加速模拟步，不改墙钟，不预置装备、币、原料、
## 种群或坐标。使用正式命令，非 UI 验收，也不是放置离线收益。
const KELP := "kelp_biomass"
const GUILD := "growers_guild"
const PERIOD := 900
const SALES := 84
var _cash := 0
var _docked := 0
var _earned := 0


func _kelp() -> Dictionary:
	return sim.query({"kind": "kelp"})


func _go_to_bed() -> bool:
	var w := sim.state
	var target: Vector2 = _kelp().target
	if not target.is_finite() or target.x >= 0 or w.water.form(target) != Water.SURFACE \
			or w.water.area(target) != "近海":
		return false
	var route: Dictionary = w.water.route_to_station(sim.map, target, w.robot.radius)
	if route.is_empty():
		return false
	var path: Array = route.path.duplicate()
	path.reverse()
	path.append(target)
	for next in path:
		if not _steer(next):
			return false
	return w.robot.pos.distance_to(target) < 0.065 and _kelp().ready


func _seed_bed() -> bool:
	if not _exhaust():
		return false
	var w := sim.state
	_cash = w.industry.coins
	if not _check(_depleted() and w.water.taken.size() == 23 and _planet().remaining == 0
			and w.materials.is_empty() and _plant_region(true) and _cash - w.industry.coins == 256,
			"空材料仓实付256币，仅在西水投六藻四叶四鱼"):
		return false
	var start := _kelp()
	if not _check(start.population == 6 and start.surplus == 0 and start.stored == 0
			and start.quote.is_empty() and start.sale_offer.quote.is_empty(), "母床刚达标不赠原料、报价或提前收成"):
		return false
	sim.advance_to(w.tick + PERIOD * 6)
	var full := _kelp()
	if not _check(full.population == 12 and full.surplus == 6 and not full.ready and full.quote.is_empty()
			and w.materials.is_empty() and w.industry.coins == _cash - 256, "满床仍须亲自出航，不在岸上自动入库"):
		return false
	return _check(_go_to_bed() and _kelp().population == 12, "沿实际航线以方向输入抵达近海可站立的末株格心")


func _take() -> bool:
	var offer := _kelp()
	if offer.population != 12 or not offer.ready or offer.quote.is_empty() or not sim.state.materials.is_empty():
		return false
	var before := sim.state.industry.coins
	var cut := _command("harvest_kelp", offer.quote)
	return cut.ok and cut.events.size() == 1 and cut.events[0].type == &"kelp_harvested" \
		and cut.data.materials == {KELP: 1} and sim.state.materials == {KELP: 1} and _kelp().population == 11 \
		and sim.state.industry.coins == before


func _reload_cargo() -> bool:
	var old: Dictionary = _kelp().sale_offer.quote
	var saved := sim.snapshot()
	var copy := Simulation.new()
	if old.is_empty() or not copy.restore(JSON.parse_string(JSON.stringify(saved, "", true, true))).ok:
		return false
	sim = copy
	return sim.snapshot() == saved and _reject("merchant_sale", old) and _kelp().stored == 1


func _sell_one() -> int:
	var w := sim.state
	var before := w.industry.coins
	var offer: Dictionary = _kelp().sale_offer
	var docked := w.tick % 3600 >= 1800
	var price := 4 if docked else 3
	if offer.merchant_id != GUILD or offer.docked != docked or offer.price != price or offer.available != 1:
		return 0
	var sale := _command("merchant_sale", offer.quote)
	if not sale.ok or sale.events.size() != 1 or sale.events[0].type != &"traded" \
			or sale.data.id != KELP or sale.data.quantity != 1 or sale.data.price != price \
			or sale.data.coin_delta != price or w.industry.coins != before + price or not w.materials.is_empty() \
			or _kelp().population != 11 or not _kelp().sale_offer.quote.is_empty():
		return 0
	return price


func _income() -> bool:
	var since := sim.state.tick
	for i in SALES:
		if i > 0:
			sim.advance_to(sim.state.tick + PERIOD - 1)
			if _kelp().population != 11 or not sim.state.materials.is_empty():
				return false
			sim.advance_to(sim.state.tick + 1)
		if not _take():
			print("KELP CUT BLOCKED ", i, " tick=", sim.state.tick, " ", _kelp())
			return false
		if i == 0 and not _check(_reload_cargo(), "带实采原料重开，旧报价不能卖，新库存只保留一份"):
			return false
		var price := _sell_one()
		if price < 3:
			print("KELP SALE BLOCKED ", i, " tick=", sim.state.tick, " ", _kelp())
			return false
		_earned += price
		_docked += int(price == 4)
		if not sim.state.industry.products.is_empty() or not sim.state.cargo.is_empty():
			return false
	var w := sim.state
	print("KELP RENEWAL tick=", w.tick, " initial=", _cash, " cost=256 docked=", _docked,
		" remote=", SALES - _docked, " receipts=", _earned, " now=", w.industry.coins)
	if not _check(w.tick == since + (SALES - 1) * PERIOD and _docked == 42 and _earned == 294
			and w.industry.coins == _cash - 256 + _earned and w.materials.is_empty(),
			"连续84次单株实采、手卖，42次到港与42次远程合计294币，已收回种群成本"):
		return false
	var wet: Dictionary = sim.query({"kind": "ecology"}).west_water
	return _check(_depleted() and wet.quality == 10000 and wet.stock.is_empty()
		and wet.rows.all(func(row): return row.quantity >= row.goal) and _kelp().population == 11,
		"藻床留十一株，水生三群不退，清理与旧料归零均保持")


func _instant_loss() -> bool:
	var w := sim.state
	var now := w.tick
	var before := w.industry.coins
	var payload := {"world_seed": w.world_seed, "level_id": 1, "zone": "west_water",
		"species": "coastal_kelp", "quantity": 1}
	if not _command("buy_specimen", payload).ok or not _command("introduce_species", payload).ok \
			or w.industry.coins != before - 24 or not _take():
		return false
	var price := _sell_one()
	if not _check(price in [3, 4] and w.tick == now and w.industry.coins == before - 24 + price
			and _kelp().population == 11 and w.materials.is_empty(), "即时购苗再种再收净亏至少20币，不能无时间套利"):
		return false
	var bought := _buy_material("metal", 1)
	print("KELP REINVEST immediate_loss=", 24 - price, " cash=", w.industry.coins, " inventory=", w.materials)
	return _check(bought and w.industry.coins == before - 24 + price - 10 and w.industry.coins > _cash
		and w.materials == {"metal": 1} and _depleted(), "抵消复育与试错成本后仍可购回一份金属，余额高于清废时")


func _init() -> void:
	SaveManager.use_test_directory()
	sim.setup(ConfigLoader.load_level_config(0))
	var ready := _check(_kelp().get("material") == KELP, "正式开局存在可查询的西水海藻资源")
	_check(ready and _seed_bed() and _income() and _instant_loss(), "原废耗尽后按真实近海采收持续再经营")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
