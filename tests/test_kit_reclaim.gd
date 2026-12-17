extends "res://tests/test_rotor_salvage.gd"

const KIT := "factory_kit/3"
const OUTPUT := "precision_rotor/0"


func _stock(key := KIT, quantity := 1) -> Simulation:
	var sim := _fixture(key, quantity)
	sim.state.industry.discovered.factory_kit = true
	return sim


func _offer(sim: Simulation, key: Variant = KIT) -> Dictionary:
	return sim.query({"kind": "kit_reclaim_quote", "id": key})


func _reclaim(sim: Simulation, q: Dictionary) -> Dictionary:
	return sim.submit({"type": "reclaim_kit", "payload": q})


func _denied(sim: Simulation, q: Dictionary) -> bool:
	var before := sim.snapshot()
	var r := _reclaim(sim, q)
	return not r.ok and r.data.is_empty() and r.events.is_empty() and sim.snapshot() == before


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_grades()
	_limits()
	_sessions()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != 23))


func _grades() -> void:
	for grade in Rules.GRADES.size():
		var key := "factory_kit/%d" % grade
		var sim := _stock(key, 2)
		var industry := sim.state.industry
		industry.products[OUTPUT] = 1
		industry.products[SKU] = 1
		var previous := _quote(sim)
		var q := _offer(sim, key)
		var r := _reclaim(sim, q)
		_check("指定品质 %d 只拆一件，普通转子合并堆叠" % grade, r.ok and r.events.size() == 1
			and r.events[0].type == &"kit_reclaimed" and r.data == {"id": key, "quantity": 1, "products": {OUTPUT: 1}}
			and industry.products == {key: 1, OUTPUT: 2, SKU: 1} and industry.coins == 0)
		_check("品质 %d 的旧套件票、转子票均失效" % grade, _denied(sim, q) and not previous.is_empty() and _reject(sim, previous))
	var live := _stock()
	var ticket := _offer(live)
	for change in [{"output_quantity": 2}, {"quantity": 1.0}, {"output_id": SKU}, {"id": "factory_kit/1"},
			{"price": 0}, {"extra": true}]:
		_check("拒绝改动 %s" % str(change), _denied(live, ticket.merged(change, true)))


func _limits() -> void:
	var sim := _stock(KIT, Rules.PRODUCT_LIMIT)
	var q := _offer(sim)
	_check("满仓等量置换，禁止溢出或重放", _reclaim(sim, q).ok and _denied(sim, q)
		and sim.state.industry.products == {KIT: Rules.PRODUCT_LIMIT - 1, OUTPUT: 1})
	var frozen := _stock()
	q = _offer(frozen)
	frozen.state.industry.products.make_read_only()
	_check("冻结库存不发货", _offer(frozen).is_empty() and _denied(frozen, q))
	var sold := _stock()
	q = _offer(sold)
	var rule := {"world_seed": SEED, "id": KIT, "priority": "salvage_union", "keep": 0, "min_price": 1, "enabled": true}
	var live := sold.submit({"type": "set_auto_sale", "payload": rule})
	sold.advance_to(150)
	_check("自动售出后不可再拆", live.ok and sold.state.industry.products.is_empty()
		and sold.state.industry.coins > 0 and _denied(sold, q))
	var invalid := _stock()
	invalid.state.industry.products[OUTPUT] = -1
	_check("拒绝非法产物堆叠", _offer(invalid).is_empty())


func _sessions() -> void:
	var old := _stock()
	var q := _offer(old)
	_check("同种子其他实例不能套用报价", not q.is_empty() and _denied(_stock(), q))
	var opening := SaveManager.start_slot(1, "new", SEED)
	if not opening.ok:
		_check("打开隔离槽", false)
		return
	var sim: Simulation = opening.simulation
	sim.state.industry.products = {KIT: 1}
	sim.state.industry.discovered = old.state.industry.discovered.duplicate()
	q = _offer(sim)
	var lease := SaveManager.suspend(sim)
	_check("暂停不再出票或拆件", lease.ok and not q.is_empty() and _offer(sim).is_empty()
		and _denied(sim, q) and SaveManager.cancel_suspend(sim, lease.lease))
	var next := SaveManager.start_slot(2, "new", SEED)
	_check("换档后旧实例和直接行业调用都不可回收", next.ok and _offer(sim).is_empty() and _denied(sim, q)
		and not sim.state.industry.reclaim_kit(sim.state, q).ok and sim.state.industry.products == {KIT: 1})
