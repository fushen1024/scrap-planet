extends "res://tests/test_sorting_network.gd"

## AS。夹具只给套件和两处原有出料；实箱必须按正式路线发车、等时到货。
const KIT := "factory_kit/2"
const UNION := "salvage_union"
const GUILD := "growers_guild"
const INSTALL := {"action": "trade_install", "index": 0, "kit": KIT}
const REMOVE := {"action": "trade_remove", "index": 0}
const CUT := {"action": "disconnect", "source": "normal", "index": 0}
const TAKE := {"action": "collect", "index": 0}
const LIMIT := 2147483647


func _init() -> void:
	SaveManager.use_test_directory()
	_counter()
	_compete()
	_release()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if not failed and passed == 29 else 1)


func _prepare() -> bool:
	sim = fixture()
	if sim == null:
		return false
	sim.state.industry.discovered["factory_kit"] = true
	sim.state.industry.products[KIT] = 1
	sim.state.robot.pos = A
	return _cmd(_price(_connect("normal", 0, "metal", 1, 2))).ok


func _ask(n := 1, keep := 0, merchant := UNION, id := "metal") -> Dictionary:
	return {"action": "trade_sell", "index": 0, "id": id, "quantity": n, "keep": keep, "merchant_id": merchant}


func _bin() -> Dictionary:
	return _view().bins["0"]


func _ordinary(n := 1) -> Dictionary:
	return sim.query({"kind": "merchant_quote", "merchant_id": UNION, "id": "metal", "quantity": n})


func _counter() -> void:
	if not _check("真实仓接通，空箱不能凭空成交", _prepare() and _price(_ask()).is_empty()):
		return
	var w := sim.state
	var i := w.industry
	var q := _price(INSTALL)
	if not _check("已付分拣仓能扩建一座同址柜台", q.get("kit") == KIT and q.index == 0 and q.position == A
			and q.available == 1 and q.price == 0 and not _bin().has("trade_point")):
		return
	w.robot.pos = Vector2(7.5, 29.5)
	_check("远处不能安装，空闲仓不能套用", _reject(q) and _price(INSTALL).is_empty()
		and _price(INSTALL.merged({"index": 1}, true)).is_empty())
	w.robot.pos = A
	i.production.job = {"parts": {KIT: 1}}
	_check("生产预留套件不可用", _price(INSTALL).is_empty())
	i.production.job = {}
	_check("只扣确切质量一次，拒绝同单复用和重复装机", _reject(q.merged({"kit": "factory_kit/3"}, true))
		and _cmd(q).ok and _reject(q) and _price(INSTALL).is_empty() and i.products.is_empty()
		and i.coins == 95 and _bin().trade_point.kit == KIT)
	_check("最后一线即使空箱也不能暗拆付费柜台", _price(CUT).is_empty())
	sim.advance_to(1)
	_check("已发六份占位不是库存，暂停也不撤包", _bin().reserved == 6 and _bin().used == 0
		and _price(_ask()).is_empty() and _price(REMOVE).is_empty() and _cmd(_price(_config("normal", 0, false, 1, 2))).ok)
	sim.advance_to(30)
	_check("抵达前一步没有可卖量", _price(_ask()).is_empty())
	sim.advance_to(31)
	i.coins = 0
	var pickup := _price(TAKE)
	w.robot.pos = Vector2(7.5, 29.5)
	q = _price(_ask(5, 1))
	if not _check("离仓可售，零币也能按四件六币再一件四币核价", not q.is_empty() and q.price == 28
			and q.first_price == 6 and q.last_price == 4 and q.remaining == 12 and q.quantity == 5
			and _price(TAKE).is_empty() and _ordinary().is_empty()):
		return
	var strict := true
	for changes in [{"quantity": 0}, {"quantity": 7}, {"quantity": 2.0}, {"keep": -1}, {"keep": 2},
			{"keep": 13}, {"merchant_id": "mall"}, {"id": KIT}, {"id": "kelp_biomass"}, {"index": false}, {"extra": 1}]:
		strict = strict and _price(_ask(5, 1).merged(changes, true)).is_empty()
	for changes in [{"price": 29}, {"price": 28.0}, {"quantity": 4}, {"index": 1}, {"merchant_id": GUILD},
			{"keep": 0}, {"epoch": 1}, {"extra": 1}, {"quote_id": ""}]:
		strict = strict and _reject(q.merged(changes, true))
	_check("故意改量、超留量、错仓、别料、商人、浮点、额外字段无效", strict)
	i.coins = LIMIT - 27
	_check("钱包空间少一币整单拒无部分成交", _reject(q) and _price(_ask(5, 1)).is_empty())
	i.coins = 0
	var result := _cmd(_price(_ask(5, 1)))
	if not _check("一张手售回执、不入总仓，源头保留与箱内最后一份独立", result.ok and result.events.size() == 1
			and result.events[0].type == &"traded" and result.data.action == "sell"
			and not result.data.has("automatic") and not result.data.has("quote_id")
			and i.coins == 28 and w.material_count("metal") == 0 and _bin().stock == {"metal": 1}
			and _view().sources.normal.output.metal == 2 and _view().keeps.normal.metal == 2
			and sim.query({"kind": "journal"}).entries.has("manual_sale")):
		return
	w.robot.pos = A
	var last := _price(_ask())
	_check("销售后旧整提单失效，只提余数，手提后旧销售单也失效", not pickup.is_empty() and _reject(pickup)
		and _reject(q) and _cmd(_price(TAKE)).ok and w.material_count("metal") == 1 and _reject(last))
	w.facilities.values()[0].output.metal = 3
	_check("新货可复发", _cmd(_price(_config("normal", 0, true, 1, 2))).ok)
	sim.advance_to(62)
	_check("同量回填不复活已过期票据", _bin().stock == {"metal": 1} and _reject(last) and not _price(_ask()).is_empty())


func _compete() -> void:
	if not _check("第二局实装套件", _prepare() and _cmd(_price(INSTALL)).ok):
		return
	var w := sim.state
	w.add_materials({"metal": 12, "plastic": 1})
	sim.advance_to(31)
	var q := _price(_ask(5))
	var manual := _ordinary(3)
	var order := sim.query({"kind": "merchant_order_quote", "merchant_id": UNION})
	if not _check("普通商会与订单均有首档，仓售也消费同一余需", not manual.is_empty() and not order.is_empty()
			and _cmd(q).ok and w.material_count("metal") == 12 and _ordinary().first_price == 4):
		return
	_check("普通报价和旧订单均失效", not sim.submit({"type": "merchant_sale", "payload": manual}).ok
		and not sim.submit({"type": "merchant_order", "payload": order}).ok)
	q = _price(_ask())
	order = sim.query({"kind": "merchant_order_quote", "merchant_id": UNION})
	_check("新订单履约占用两份金属需求，原箱单失效", sim.submit({"type": "merchant_order", "payload": order}).ok
		and _reject(q) and _price(_ask()).remaining == 5 and _bin().used == 1)
	q = _price(_ask())
	var rule := {"world_seed": SEED, "id": "metal", "priority": UNION, "keep": 5, "min_price": 1, "enabled": true}
	if not _check("设普通自动出售留五", sim.submit({"type": "set_auto_sale", "payload": rule}).ok):
		return
	sim.advance_to(150)
	_check("本轮余需耗尽，不借总仓留量或自动销箱", _price(_ask()).is_empty() and _reject(q)
		and _bin().used == 1 and w.material_count("metal") == 5 and w.merchants.snapshot(150).stock[UNION].metal == 12)
	q = _price(_ask(1, 0, GUILD))
	sim.advance_to(1800)
	_check("换轮、停靠商会和远程价均重算", not q.is_empty() and _reject(q) and _price(_ask()).epoch == 1
		and _price(_ask()).price == 5 and _price(_ask(1, 0, GUILD)).price == 3)
	manual = _ordinary()
	q = _price(_ask())
	_check("普通手售后旧柜台单也不能重用", sim.submit({"type": "merchant_sale", "payload": manual}).ok
		and _reject(q) and _bin().used == 1)


func _release() -> void:
	if not _check("双源同仓实装", _prepare() and _cmd(_price(_connect("wet", 0, "plastic"))).ok
			and _cmd(_price(INSTALL)).ok):
		return
	var detach := _price(REMOVE)
	var prior := sim.state
	if not _check("安装后能明确断开非末线，仍有另一源", _cmd(_price(CUT)).ok and _bin().has("trade_point")
			and _reject(detach) and sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok):
		return
	var hidden: Simulation = sim.query({"kind": "neighbor", "id": 1}).get("simulation")
	_check("异地和邻区预览不允许交易，旧世界不能拆柜", _price(REMOVE).is_empty() and _reject(detach)
		and prior.ports.quote(prior, sim.map, REMOVE).is_empty() and hidden != null
		and hidden.query({"kind": "sorting_quote", "request": REMOVE}).is_empty())
	sim.advance_to(25)
	if not _check("远区四塑料仅到箱，回访绝不自动卖", _bin().used == 4 and sim.state.industry.coins == 91
			and sim.load_level(ConfigLoader.load_level_config(0, SEED)).ok):
		return
	sim.state.robot.pos = A
	_check("有库存不拆，售完才能明示拆除", _price(REMOVE).is_empty() and _cmd(_price(_ask(4, 0, UNION, "plastic"))).ok)
	var cash := sim.state.industry.coins
	_check("拆柜不送件不退币，末线释放后原仓可重新规划", _cmd(_price(REMOVE)).ok and not _bin().has("trade_point")
		and _cmd(_price({"action": "disconnect", "source": "wet", "index": 0})).ok
		and sim.state.industry.products.is_empty() and sim.state.industry.coins == cash
		and not sim.state.ports.bound_depot(1, 0))
