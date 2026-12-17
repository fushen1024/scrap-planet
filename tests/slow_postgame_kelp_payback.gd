extends "res://tests/test_natural_offline_ending.gd"

## BH / 06.2、10.1。真实空槽达标后，不再有原废。先在线实跑 226800 步核算回本；
## 其后另测 120 秒冷继续，不把这笔离线收入算进回本线。仅拨隔离测试时钟。
const Market := preload("res://data/merchant_rules.gd")
const SPAN := 226800
const COLD := 120
const RESERVE := 3
const CHECKS := 29
var _west_paid := 0
var _cost := 0
var _opening := 0
var _cuts := 0
var _sold := 0
var _earned := 0
var _paid_tick := -1
var _last_sale := -1


func _main() -> void:
	var ready := _prepare() and _online_reference() and _offline_first() and _install_paid()
	var ok := ready and _run_line() and _reinvest() and _cold_tail()
	_check(ok, "空槽首达后，西水独立产线靠自动交易回本，再购金属并异区冷续玩")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if ok and failed == 0 and passed == CHECKS else 1)


## 沿用 AK 的逐项购买和投放。只截取西水三群这一笔实付，不把其他十五处算进来。
func _plant_region(west := false, short_id := "") -> bool:
	var before := sim.state.industry.coins
	if not super(west, short_id):
		return false
	if west:
		if _west_paid != 0 or sim.state.level_id != 1:
			return false
		_west_paid = before - sim.state.industry.coins
	return true


func _farm() -> Dictionary:
	return sim.query({"kind": "kelp_farm"})


func _healthy() -> bool:
	var view := _planet()
	return _depleted() and view.complete and view.remaining == 0 and view.display_basis_points == 10000 \
		and view.regions.west_water.quality == 10000 and _archive_ok() and sim.snapshot().journal.first_mask == _first_mask


func _install_paid() -> bool:
	if not _move(1):
		return false
	var w := sim.state
	var empty := func(f): return f.stacks.is_empty() and f.output.is_empty() and f.job.is_empty()
	if not _check(_healthy() and _west_paid > 0 and sim.snapshot().facilities.all(empty)
			and w.materials.values().all(func(v): return v == 0) and w.industry.products.is_empty()
			and not _farm().installed and not _farm().blueprint.owned and _farm().stored == 0,
			"全星原废与残料用尽，西水已真实付款复育，未获赠图纸或机组"):
		return false
	var before := w.industry.coins
	var quote: Dictionary = _farm().blueprint.quote
	if not _check(not quote.is_empty() and _command("merchant_buy", quote).ok and _farm().blueprint.owned
			and quote.price > 0 and before - w.industry.coins == quote.price, "按当前报价实购西水图纸"):
		return false
	var paid := w.industry.coins
	if not _check(_buy_material("metal", 5) and _buy_material("plastic", 1)
			and paid - w.industry.coins == 5 * IndustryRules.BUY[0] + IndustryRules.BUY[1]
			and w.material_count("metal") == 5 and w.material_count("plastic") == 1, "花现款回购五金一塑"):
		return false
	_opening = w.industry.coins
	_cost = _west_paid + before - _opening
	var blank := _command("manufacture", {"line": "industrial", "amounts": [3, 0, 0]})
	if not blank.ok or blank.data.product != "alloy_blank":
		return false
	var part := "alloy_blank/%d" % blank.data.grade
	var made := _command("manufacture", {"line": "industrial", "amounts": [2, 1, 0], "parts": {part: 1}})
	if not made.ok or made.data.product != "precision_rotor":
		return false
	var rotor := "precision_rotor/%d" % made.data.grade
	var ticket: Dictionary = _farm().quotes.get(rotor, {})
	if not _check(not ticket.is_empty() and _command("install_kelp_farm", ticket).ok
			and _farm().installed and not _farm().enabled and not _farm().sale.enabled
			and w.materials.values().all(func(v): return v == 0) and w.industry.products.is_empty()
			and w.industry.coins == _opening, "实造合金坯和随机品质转子，安装时只核销一件"):
		return false
	var site: Vector2 = sim.query().kelp_farm.site
	if not _check(site.x < 0 and w.water.form(site) == Water.SURFACE and w.water.area(site) == "近海"
			and not w.water.route_to_station(sim.map, site, w.robot.radius).is_empty(), "机位在实际近海浅水，可合法返航"):
		return false
	print("BH PAID west=", _west_paid, " plan=", quote.price, " materials=", paid - _opening, " total=", _cost,
			" cash=", _opening, " rotor=", rotor, " period=", _farm().period_ticks, " site=", site)
	var control := {"world_seed": w.world_seed, "level_id": 1, "enabled": true}
	return _check(_command("set_kelp_farm", control.merged({"keep": 6, "quota": -1})).ok
		and _command("set_kelp_sale", control.merged({"keep": RESERVE, "min_price": Market.KELP.remote})).ok
		and _move(2) and sim.state.level_id == 2 and _farm().enabled and _farm().sale.enabled
		and _farm().harvested == 0 and _healthy(), "持续采收留六株，自动出售留三份，转至二区经营")


## 收入只认逐笔收据，再与仓库、机组计数和余额独立对账。不把未售库存按市价入账。
func _post(event: Dictionary) -> bool:
	var p: Dictionary = event.payload
	if event.type == &"kelp_harvested":
		if not p.automatic or p.zone != "west_water" or p.quantity != 1 or p.species != "coastal_kelp":
			return false
		_cuts += 1
	elif event.type == &"traded":
		var docked: bool = event.tick % (Market.VISIT_TICKS * 2) >= Market.VISIT_TICKS
		var price: int = Market.KELP.docked if docked else Market.KELP.remote
		if event.tick <= _last_sale or event.tick % Market.AUTO_TICKS != 0 or p.action != "sell" \
				or not p.automatic or p.id != Market.KELP.id or p.merchant_id != Market.KELP.merchant_id \
				or p.docked != docked or p.quantity < 1 or p.price != p.quantity * price or p.coin_delta != p.price:
			return false
		_sold += p.quantity
		_earned += p.price
		_last_sale = event.tick
		if _earned >= _cost and _paid_tick < 0:
			_paid_tick = event.tick
		return _cuts - _sold == RESERVE
	return event.type != &"planet_restored"


func _run_line() -> bool:
	var start := sim.state.tick
	var timer := Time.get_ticks_usec()
	while sim.state.tick < start + SPAN:
		var target := mini(sim.state.tick + Market.VISIT_TICKS, start + SPAN)
		for event in sim.advance_to(target):
			if not _post(event):
				return false
		var f := _farm()
		if sim.state.tick != target or f.population < 6 or f.harvested != _cuts or f.stored != _cuts - _sold \
				or sim.state.industry.coins != _opening + _earned or not _planet().complete:
			return false
	print("BH ONLINE from=", start, " to=", sim.state.tick, " us=", Time.get_ticks_usec() - timer,
			" cuts=", _cuts, " sales=", _sold, " revenue=", _earned, " cash=", sim.state.industry.coins,
			" stored=", _farm().stored, " population=", _farm().population, " payback_tick=", _paid_tick)
	return _check(_paid_tick > start and _paid_tick <= start + SPAN and _sold >= 122 and _cuts > _sold
		and _earned >= _cost + IndustryRules.BUY[0] and _healthy(),
		"实跑 226800 步，自动实收覆盖西水复育、装机及再买一金属，原首达不变")


func _reinvest() -> bool:
	if not _check(_buy_material("metal", 1) and sim.state.material_count("metal") == 1
			and sim.state.industry.coins == _opening + _earned - IndustryRules.BUY[0]
			and sim.state.industry.coins >= _opening + _cost and SaveManager.save(sim),
			"回本后再买一份金属，仍覆盖专项成本并在异区保存"):
		return false
	var disk := SaveManager._read(1, SaveManager.SAVE)
	# 磁盘材料为行数组，JSON 数字为浮点。整档交给正式恢复器，再逐项对比有类型的库存和档案。
	var check := Simulation.new()
	return _check(disk.tick == sim.state.tick and disk.last_wall_time == _wall + 93 and check.restore(disk).ok
		and check.query({"kind": "planet_archive"}) == _record and check.state.industry.coins == sim.state.industry.coins
		and check.state.materials == sim.state.materials and check.state.material_count("metal") == 1
		and check.state.material_count(Market.KELP.id) == _cuts - _sold, "主档库存和首达与交易后的现场一致")


func _cold_tail() -> bool:
	var cash := sim.state.industry.coins
	var settled := _continue_at(93 + COLD, COLD)
	if not _check(not settled.is_empty() and settled.archive.is_empty() and _healthy()
			and settled.report.get("kelp_harvested", 0) > 0 and settled.report.get("kelp_sold", 0) > 0,
			"从磁盘正式冷继续，另计 120 秒仍有自动采收和交易，不再首达"):
		return false
	var report: Dictionary = settled.report
	var f := _farm()
	print("BH COLD cuts=", report.kelp_harvested, " sales=", report.kelp_sold, " revenue=", report.kelp_revenue,
			" cash=", sim.state.industry.coins, " stored=", f.stored, " population=", f.population)
	if not _check(f.harvested == _cuts + report.kelp_harvested and f.population >= 6
			and f.stored == f.harvested - _sold - report.kelp_sold and f.stored >= RESERVE
			and report.coin_delta == report.kelp_revenue and report.kelp_revenue >= report.kelp_sold * Market.KELP.remote
			and sim.state.industry.coins == cash + report.kelp_revenue and sim.state.material_count("metal") == 1,
			"离线毛产、成交、净库存和余额逐一相符"):
		return false
	var wallet := sim.state.industry.coins
	var again := _continue_at(93 + COLD, 0)
	return _check(not again.is_empty() and again.archive.is_empty() and _healthy() and _farm() == f
		and sim.state.industry.coins == wallet and sim.state.material_count("metal") == 1, "同刻再开无重付、无补发、无档案改写")
