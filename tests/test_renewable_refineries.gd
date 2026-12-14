extends "res://tests/test_renewable_industry.gd"

## 05.2 / 06.2 / G07 夹具仅提供仓库建设和测试库存，不代替独立无注资旅程。
const BASIC := "factory_kit/0"
const BEST := "factory_kit/4"
const DEPOT := Vector2(4.5, 28.5)
const STEP := 90
const FIBER := "plant_fiber"
const RESIN := "bio_resin"


func _fresh() -> void:
	sim.setup(ConfigLoader.load_level_config(0))
	sim.state.industry.discovered = {"factory_kit": true}
	sim.state.industry.products = {BASIC: 1, BEST: 1}
	sim.state.industry.coins = 70
	sim.state.add_materials({"metal": 9, "plastic": 6, FIBER: 12})


func _view() -> Dictionary:
	return sim.query({"kind": "refinery"})


func _bid(pos: Vector2, kit := BEST) -> Dictionary:
	return sim.query({"kind": "refinery_build_quote", "position": pos, "kit": kit})


func _site() -> Dictionary:
	for y in range(24, 42):
		for x in range(4, 21):
			var q := _bid(Vector2(x + 0.5, y + 0.5))
			if not q.is_empty():
				return q
	return {}


func _route() -> Dictionary:
	return sim.query({"kind": "refinery_route", "index": 0})


func _enable(enabled: bool, keep := 0) -> bool:
	return _command("set_refinery", {"world_seed": sim.state.world_seed, "level_id": 1,
		"enabled": enabled, "keep": keep}).ok


func _advance(n: int) -> Array:
	return sim.advance_to(sim.state.tick + n)


func _count(events: Array, kind: StringName) -> int:
	return events.filter(func(e): return e.type == kind).size()


func _save() -> bool:
	var before := sim.snapshot()
	return sim.restore(JSON.parse_string(JSON.stringify(before, "", true, true))).ok and sim.snapshot() == before


func _denied(kind: String, q: Dictionary) -> bool:
	var valid := not q.is_empty() and _reject(kind, q.merged({"other": 1}))
	for field in q:
		var bad := q.duplicate(true)
		bad.erase(field)
		valid = valid and _reject(kind, bad)
		bad[field] = float(q[field]) if q[field] is int else null
		valid = valid and _reject(kind, bad)
	return valid


func _rejected_site(changes: Dictionary) -> bool:
	var raw := sim.snapshot()
	raw.refineries.sites["1"].merge(changes, true)
	return not Simulation.new().restore(raw).ok


func _reserved_fiber() -> bool:
	# 只在独立域夹具造一份将来可能出现的原料锁；不让模拟器推进虚构图纸。
	var clone := Simulation.new()
	if not clone.restore(sim.snapshot()).ok:
		return false
	var w := clone.state
	w.industry.production.job = {"cost": {FIBER: 10}}
	w.tick += 1
	var before := w.materials.duplicate()
	if not _check(w.refineries.prepare(w) == 0 and w.materials == before and not w.refineries.consume(w, 0, []),
			"制造预留后仅剩两份则不装料，不能绕过电网调度"):
		return false
	var grant := w.power.step(w, 0, 0, 0)
	if not grant.ok or not w.refineries.consume(w, grant.work_units, []):
		return false
	w.tick += 1
	w.industry.production.job.cost[FIBER] = 9
	var ok: bool = w.refineries.prepare(w) == 1 and w.material_count(FIBER) == 9
	grant = w.power.step(w, 0, 0, 1)
	return _check(ok and grant.ok and not w.refineries.consume(w, float(grant.work_units), [])
		and w.refineries.consume(w, grant.work_units, []) and not w.refineries.consume(w, grant.work_units, [])
		and w.refineries.snapshot().sites["1"].job.remaining == STEP - 1, "正余三份仅扣一批，拒浮点及重放电量")


func _install() -> bool:
	_fresh()
	if not _check(_view().get("supported", false) and not _view().installed and _view().kits == {BEST: 1, BASIC: 1},
			"合法地图提供独立站位，品质分别列出"):
		return false
	if not _command("depot", {"position": DEPOT}).ok:
		return false
	var q := _site()
	if not _check(q.get("kit") == BEST and _denied("build_refinery", q) and _bid(q.position, "factory_kit/04").is_empty()
			and _bid(DEPOT).is_empty() and _bid(q.position + Vector2(0.1, 0)).is_empty(),
			"干地格心、实有套件、报价字段及严格类型"):
		return false
	sim.state.industry.production.job = {"parts": {BEST: 1}}
	_check(_bid(q.position).is_empty() and _view().kits == {BASIC: 1} and _reject("build_refinery", q),
		"另一条制造线预留的同档件不参与安装")
	sim.state.industry.production.job.clear()
	if not _check(_save() and _reject("build_refinery", q), "同种同库存重开，不能复用旧站址报价"):
		return false
	q = _bid(q.position)
	var bought := _command("build_refinery", q)
	if not _check(bought.ok and bought.events[0].type == &"refinery_built" and _view().installed
			and _view().position == q.position and _view().kit == BEST and sim.state.industry.products == {BASIC: 1}
			and sim.state.industry.coins == 70 and _reject("build_refinery", q) and _view().period_ticks == STEP,
			"只扣一件指定档套件，固定工时，无额外币费且不能重复建"):
		return false
	var off := sim.state.materials.duplicate()
	_advance(5)
	return _check(sim.state.materials == off and not _view().enabled and _view().job.is_empty()
		and _view().collect_quote.is_empty() and sim.state.facilities.size() == 1, "默认未开机，不占普通场，不预扣材料")


func _station() -> bool:
	if not _install() or not _enable(true, 10):
		return false
	_advance(1)
	_check(_view().input == 0 and sim.state.material_count(FIBER) == 12 and _view().reason == &"insufficient_materials"
		and not _enable(true, 100), "不可动用保留量或越界设置")
	if not _enable(true, 0) or not _reserved_fiber():
		return false
	if not _command("set_power", {"source_id": "starter", "enabled": false}).ok:
		return false
	_advance(3)
	_check(_rejected_site({"output": 3}) and _rejected_site({"job": {"remaining": STEP - sim.state.tick - 1}})
		and _rejected_site({"built_tick": sim.state.tick + 1}) and _rejected_site({"output": 1})
		and _rejected_site({"kit": "factory_kit/04"}), "拒未来建造、非法档位、非整包或超理论工时的存档")
	if not _check(_view().job == {"remaining": STEP} and _view().input == 3 and sim.state.material_count(FIBER) == 9
			and _view().output == 0 and sim.state.material_count(RESIN) == 0, "停电仅装入一批，无空转进度"):
		return false
	if not _enable(false) or not _command("set_power", {"source_id": "starter", "enabled": true}).ok:
		return false
	_advance(STEP)
	_check(_view().job.remaining == STEP and _save() and _view().input == 3,
		"停机跨越完整工期仍保留已扣输入，重启可续")
	if not _enable(true):
		return false
	_advance(STEP - 1)
	_check(_view().job.remaining == 1 and _view().output == 0 and _view().collect_quote.is_empty(),
		"差一步不发出料凭据")
	var events := _advance(1)
	if not _check(_count(events, &"refinery_finished") == 1 and _view().output == 3 and _view().input == 0
			and _view().job.is_empty() and sim.state.material_count(RESIN) == 0, "加工完成只入出料仓，不直接给全局树脂"):
		return false
	var old: Dictionary = _view().collect_quote
	_advance(STEP * 3)
	if not _check(_view().output == 6 and _view().job.is_empty() and sim.state.material_count(FIBER) == 6
			and _view().reason == &"output_full" and _reject("collect_refinery", old),
			"两批填满就停，不透支第三批，旧提货额作废"):
		return false
	var q: Dictionary = _view().collect_quote
	var valid := _denied("collect_refinery", q)
	sim.state.materials[RESIN] = 2147483642
	valid = valid and _reject("collect_refinery", q) and _view().collect_quote.is_empty()
	sim.state.materials.erase(RESIN)
	return _check(valid and _command("collect_refinery", _view().collect_quote).ok and _view().output == 0
		and sim.state.material_count(RESIN) == 6 and _reject("collect_refinery", q), "提货核对金额与容量，整仓只领一次")


func _line() -> bool:
	if not _enable(false):
		return false
	var q := _route()
	if not _check(q.get("index") == 0 and q.path[0] == _view().port and q.path.back() == DEPOT
			and q.length == q.path.size() - 1 and q.price == q.length and q.ticks == q.length * 6
			and _denied("connect_refinery", q) and not sim.state.logistics.depots[0].connected,
			"独立第二仓口按真实四邻域收费，不能伪造价格或路径"):
		return false
	var bad := q.duplicate(true)
	bad.path[1] = Vector2.ZERO
	sim.state.industry.coins = q.price - 1
	_check(_reject("connect_refinery", q) and _view().route.is_empty(), "缺一币不通线")
	sim.state.industry.coins = q.price
	if not _check(_reject("connect_refinery", bad) and _command("connect_refinery", q).ok
			and sim.state.industry.coins == 0 and _reject("connect_refinery", q) and _route().is_empty()
			and not sim.state.logistics.depots[0].connected and sim.state.logistics.depots[0].packet.is_empty(),
			"新线扣费一次，旧普通仓未接线、无包、不借机开通旧线路"):
		return false
	var paid := q.duplicate(true)
	var delay: int = q.ticks
	var old: Dictionary = _view().disconnect_quote
	q.path.clear()
	if not _enable(true):
		return false
	var events := _advance(STEP)
	if not _check(_view().packet == 3 and _view().remaining == delay and _view().route.path.size() > 1 and _view().output == 0
			and _count(events, &"refinery_finished") == 1 and _count(events, &"refinery_sent") == 1
			and _view().collect_quote.is_empty() and _view().disconnect_quote.is_empty()
			and _reject("disconnect_refinery", old) and _save(), "出货同一步派车，不扣首格时间，包不能手领或断线"):
		return false
	var lane: Dictionary = sim.snapshot().refineries.sites["1"].link
	_check(_rejected_site({"link": lane.merged({"sent_tick": lane.linked_tick}, true)})
		and _rejected_site({"link": lane.merged({"quantity": 3})}) and _rejected_site({"link": lane.merged({"ticks": 1})}),
		"拒发车早于接线次步、伪造货量或强写里程")
	_check(_rejected_site({"link": lane.merged({"sent_tick": -1}, true), "output": 3}),
		"已过接线首步且空车，不能同时有未发的整包")
	if not _enable(false) or not _command("set_power", {"source_id": "starter", "enabled": false}).ok:
		return false
	sim.state.materials[RESIN] = 97
	events = _advance(delay - 1)
	_check(_view().remaining == 1 and sim.state.material_count(RESIN) == 97 and _count(events, &"refinery_arrived") == 0,
		"停电停产照运，末步前不可到账")
	events = _advance(7)
	if not _check(_view().blocked and _view().remaining == 0 and _view().packet == 3 and _save()
			and sim.state.material_count(RESIN) == 97 and _count(events, &"refinery_arrived") == 0,
			"容量仅余二，整包留在终点，重开不重复发车或入账"):
		return false
	sim.state.materials[RESIN] = 96
	events = _advance(5)
	if not _check(not _view().blocked and _view().packet == 0 and _count(events, &"refinery_arrived") == 1
			and sim.state.material_count(RESIN) == 99 and _reject("disconnect_refinery", old),
			"释放容量后实收三件且事件只发一次，旧断线凭据失效"):
		return false
	var off: Dictionary = _view().disconnect_quote
	var active: bool = _denied("disconnect_refinery", off) and _command("disconnect_refinery", off).ok
	_check(sim.state.industry.coins == 0 and _reject("connect_refinery", _route()), "断线无退款，旧线路不赠重接额度")
	sim.state.industry.coins = q.price
	return _check(active and _view().route.is_empty() and _reject("disconnect_refinery", off)
		and _reject("connect_refinery", paid) and _command("connect_refinery", _route()).ok
		and sim.state.industry.coins == 0 and _reject("disconnect_refinery", off), "空线可断不可退费，重新接线仍需新报价付款")


func _init() -> void:
	_check(_station() and _line(), "套件建厂、独立生产、实际出库和仓储运输闭环")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
