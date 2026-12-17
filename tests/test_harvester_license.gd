extends "res://tests/test_renewable_industry.gd"

## 06.2 / G10。商会一次性图纸独立于每轮货包、需求和玩家试制配方。
const Merchants := preload("res://core/merchants.gd")
const NAME := "riparian_harvester"
const GUILD := "growers_guild"
const OTHER := "salvage_union"
const EMPTY_LICENSE := {"version": 1, "purchased_tick": -1}


func _board(include_quotes := true) -> Array:
	return sim.query({"kind": "merchants", "trade_quotes": include_quotes}).merchants


func _bid(merchant := GUILD, id := NAME) -> Dictionary:
	return sim.query({"kind": "merchant_buy_quote", "merchant_id": merchant, "id": id})


func _licence() -> Dictionary:
	return sim.state.merchants.call("license_snapshot")


func _fresh(balance: int) -> void:
	sim.setup(ConfigLoader.load_level_config(0))
	sim.state.industry.coins = balance


func _tamper(q: Dictionary) -> bool:
	for field in q:
		var changed := q.duplicate()
		changed.erase(field)
		if not _reject("merchant_buy", changed):
			return false
		changed[field] = float(q[field]) if q[field] is int else not q[field] if q[field] is bool else "bad"
		if not _reject("merchant_buy", changed):
			return false
	for fields in [{"price": 0}, {"coin_delta": 50}, {"quantity": 2}, {"automatic": true}, {"merchant_id": OTHER},
			{"id": "organic"}, {"action": "sell"}, {"owned": true}, {"world_seed": 1}, {"epoch": 500}]:
		if not _reject("merchant_buy", q.merged(fields, true)):
			return false
	return true


func _sale() -> bool:
	_fresh(49)
	if not _check(_board()[1].get("blueprint", {}).get("id") == NAME,
			"园艺商会独立提供河岸采收机图纸"):
		return false
	var w := sim.state
	_check(_bid().is_empty() and _board()[1].blueprint.price == 50 and _board()[1].blueprint.reason == &"insufficient_coins"
		and not _board()[1].blueprint.owned and _licence() == EMPTY_LICENSE,
		"差一币无凭据，不预先解锁")
	w.industry.coins = 100
	var before := sim.snapshot()
	var q := _bid()
	var remote: Dictionary = _board()[1].blueprint
	if not _check(q.get("price") == 50 and q.quantity == 1 and q.coin_delta == -50 and not q.docked
			and remote.quote == q and remote.reason == &"ok" and not remote.owned and remote.name == "河岸采收机图纸"
			and _board(false)[1].blueprint.quote.is_empty() and _board()[0].blueprint.is_empty()
			and _board()[1].supplies.size() == 1 and _board()[1].offers.size() == 33 and before == sim.snapshot(),
			"远程同价，常规看板不含临时凭据，33种收购项及原料包个数不变"):
		return false
	remote.quote.price = 1
	_check(_bid() == q and _tamper(q) and _reject("merchant_sale", q) and _reject("merchant_order", q)
		and _reject("trade", {"id": NAME, "action": "buy"}) and _bid(OTHER).is_empty()
		and _bid(GUILD, "riparian_harvester/0").is_empty(), "逐项防伪、禁止跨动作和伪等级，别家无权发证")
	w.industry.coins = 99
	_check(_reject("merchant_buy", q), "余额发生变化仍足额也需重新确认")
	w.industry.coins = 100
	var peer := Simulation.new()
	if not _check(peer.restore(before).ok and not peer.submit({"type": "merchant_buy", "payload": q}).ok
			and peer.snapshot() == before and not Merchants.new().buy(w, q).ok and sim.snapshot() == before,
			"同种同状态的其他存档与临时账本不能套用旧凭据"):
		return false
	sim.advance_to(1799)
	_check(_bid() == q, "同轮最后一步仍为远程报价")
	sim.advance_to(1800)
	if not _check(_reject("merchant_buy", q) and _bid().docked and _bid().epoch == 1 and _bid().price == 50,
			"到访换轮作废旧报价，靠港仍只收五十币"):
		return false
	q = _bid()
	var expected := sim.snapshot()
	expected.industry.coins -= 50
	expected["harvester_license"] = {"version": 1, "purchased_tick": w.tick}
	var bought := _command("merchant_buy", q)
	if not _check(bought.ok and bought.data.action == "buy" and bought.data.id == NAME and bought.data.price == 50
			and bought.data.coin_delta == -50 and not bought.data.has("quote_id") and bought.events.size() == 1
			and bought.events[0].type == &"traded" and bought.events[0].payload == bought.data and sim.snapshot() == expected
			and _licence().purchased_tick == 1800 and w.merchants.call("has_harvester_license"),
			"购买只记永久权利及实际付款时间；不发零件、不赠配方、不算成就"):
		return false
	_check(_reject("merchant_buy", q) and _bid().is_empty() and _board()[1].blueprint.owned
		and _board()[1].blueprint.reason == &"already_owned" and _board()[1].blueprint.quote.is_empty(),
		"余额仍够也不能买第二份")
	var rule := {"world_seed": w.world_seed, "id": NAME, "enabled": true, "priority": GUILD, "keep": 0, "min_price": 1}
	_check(_reject("set_auto_sale", rule) and _reject("trade", {"action": "sell", "id": NAME})
		and sim.query({"kind": "merchant_quote", "merchant_id": GUILD, "id": NAME, "quantity": 1}).is_empty(),
		"不进入回收或自动售卖，不能变现")
	sim.advance_to(3600)
	var pack := _bid(GUILD, "organic")
	return _check(_bid().is_empty() and pack.price == 31 and _command("merchant_buy", pack).ok
		and w.material_count("organic") == 4 and w.industry.coins == 19 and _licence().purchased_tick == 1800
		and _board()[1].blueprint.owned and _bid().is_empty(), "下一轮原料照常补货，买包不重置永久许可")


func _migrate() -> void:
	var model: Variant = Merchants.new()
	var old_ok := true
	for version in range(3, 24):
		for old in [null, EMPTY_LICENSE]:
			model = Merchants.new()
			old_ok = old_ok and model.restore_license(old, 99, version) and model.license_snapshot() == EMPTY_LICENSE \
				and not model.has_harvester_license()
		model = Merchants.new()
		old_ok = old_ok and not model.restore_license({"version": 1, "purchased_tick": 0}, 99, version)
	_check(old_ok, "v3–23 空许可正常迁移，拒绝旧格式夹带已购权")
	var invalid := true
	for raw in [null, {}, false, {"version": 1}, {"purchased_tick": 0}, {"version": 2, "purchased_tick": 0},
			{"version": true, "purchased_tick": 0}, {"version": 1, "purchased_tick": 0, "price": 0}]:
		model = Merchants.new()
		invalid = invalid and not model.restore_license(raw, 99, 24) and model.license_snapshot() == EMPTY_LICENSE
	for value in [true, null, [], {}, "1", -2, 1.5, 100, INF, NAN, 2147483648]:
		model = Merchants.new()
		invalid = invalid and not model.restore_license({"version": 1, "purchased_tick": value}, 99, 24) \
			and model.license_snapshot() == EMPTY_LICENSE
	_check(invalid, "v24 缺账、错型、未知字段或未来时间都不能当成已购")
	model = Merchants.new()
	var raw := {"version": 1, "purchased_tick": 0}
	_check(model.restore_license(JSON.parse_string(JSON.stringify(raw)), 0, 24) and model.has_harvester_license()
		and model.purchase_tick() == 0 and not model.restore_license(EMPTY_LICENSE, 1, 24) and model.license_snapshot() == raw,
		"零步购入与未购有别，已恢复的凭据不允许再覆盖")


func _earned() -> bool:
	_fresh(0)
	if not _check(sim.state.materials.is_empty() and _run_region(false, true),
			"空档摇杆清完首区，无注资、无直改库存"):
		return false
	var w := sim.state
	if not _command("trade", {"action": "sell", "id": "metal", "quantity": 16}).ok \
			or not _command("trade", {"action": "sell", "id": "plastic"}).ok:
		return false
	var blank := _command("manufacture", {"line": "industrial", "amounts": [3, 0, 0]})
	if not blank.ok:
		return false
	var part := "alloy_blank/%d" % blank.data.grade
	var rotor := _command("manufacture", {"line": "industrial", "amounts": [2, 1, 0], "parts": {part: 1}})
	if not _check(rotor.ok and rotor.data.product == "precision_rotor" and w.industry.coins == 50
			and not w.merchants.call("has_harvester_license"), "首区实卖 16 金属和 1 塑料够 50 币，已造转子也不送图纸"):
		return false
	var old := sim.snapshot()
	old.schema_version = 23
	old.unlocked_level = 1
	old.erase("visited")
	old.erase("waypoints")
	old.water.erase("diving")
	old.erase("harvester_license")
	old.erase("harvesters")
	if not _check(sim.restore(JSON.parse_string(JSON.stringify(old, "", true, true))).ok and _licence() == EMPTY_LICENSE
			and sim.state.industry.products == w.industry.products, "带精密转子的旧档迁移不丢库存，不推定已购"):
		return false
	sim.advance_to((floori(float(sim.state.tick) / 3600.0) + 1) * 3600)
	var q := _bid()
	var now := sim.state.tick
	if not _check(q.get("price") == 50 and not q.docked and _command("merchant_buy", q).ok
			and sim.state.industry.coins == 0 and _licence().purchased_tick == now
			and sim.state.industry.products == w.industry.products,
			"真实收入远程一次购入，恰好扣尽 50 币，不吞安装所需转子"):
		return false
	var saved := sim.snapshot()
	# 与 SaveManager 使用相同的全精度，比较整个实走世界（含位置和计时），不仅是许可。
	var loaded := sim.restore(JSON.parse_string(JSON.stringify(saved, "", true, true)))
	var after := sim.snapshot()
	if not loaded.ok:
		print("许可恢复失败：", loaded.code)
	for key in saved:
		if after.get(key) != saved[key]:
			print("重开后变化：", key)
	return _check(loaded.ok and after == saved
		and _bid().is_empty() and _reject("merchant_buy", q) and _board()[1].blueprint.owned,
		"正式 JSON 重开不重复扣款、不重复解锁")


func _init() -> void:
	if _sale():
		_migrate()
		_check(_earned(), "首区采集与真实商会许可形成可承担路径")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
