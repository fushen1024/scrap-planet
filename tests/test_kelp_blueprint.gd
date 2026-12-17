extends "res://tests/test_harvester_license.gd"

## X / 05.4 近海采藻机和河岸采收机各自授权，共用园艺商会与实际余额。
const FARM := "kelp_harvester"
const Near := preload("res://tests/test_planet_integration.gd")


## 仅读这一旧地理的历史字段形状；现代到访、快移及主动潜水从不被倒写。
func _v32(data: Dictionary) -> Dictionary:
	var old := data.duplicate(true)
	old.schema_version = 32
	old.unlocked_level = 1
	old.erase("visited")
	old.erase("waypoints")
	old.water.erase("diving")
	return old


func _purchase() -> void:
	_fresh(39)
	var w := sim.state
	var poor := w.merchants.kelp_blueprint_offer(w)
	_check(poor.price == 40 and poor.reason == &"insufficient_coins" and poor.quote.is_empty()
		and _bid(GUILD, FARM).is_empty() and w.merchants.kelp_purchase_tick() == -1, "缺一币不可购买")
	w.industry.coins = 130
	var before := sim.snapshot()
	var q := _bid(GUILD, FARM)
	var offer: Dictionary = _board()[1].kelp_blueprint
	if not _check(not q.is_empty() and q.price == 40 and q.coin_delta == -40 and not q.docked
			and offer.name == "近海采藻机图纸" and offer.quote == q and _board()[0].kelp_blueprint.is_empty()
			and _board(false)[1].kelp_blueprint.quote.is_empty() and _board()[1].blueprint.id == NAME
			and sim.snapshot() == before, "两份图纸分别询价，未申请报价时不发凭据"):
		return
	_check(_tamper(q) and _reject("merchant_sale", q) and _reject("merchant_order", q)
		and _reject("merchant_buy", q.merged({"id": NAME}, true)) and _bid(OTHER, FARM).is_empty(),
		"拒绝假票、串用商会及更换图纸")
	var other := Simulation.new()
	_check(other.restore(before).ok and not other.submit({"type": "merchant_buy", "payload": q}).ok
		and other.snapshot() == before, "相同存档的新会话不共用报价")
	w.industry.coins -= 1
	_check(_reject("merchant_buy", q), "余额已变化，仍足额也需重新核价")
	w.industry.coins += 1
	sim.advance_to(1800)
	_check(_reject("merchant_buy", q) and _bid(GUILD, FARM).docked and _bid(GUILD, FARM).price == 40,
		"轮换作废远程报价，靠港价格相同")
	q = _bid(GUILD, FARM)
	var expected := sim.snapshot()
	expected.harvester_license["kelp_tick"] = w.tick
	expected.industry.coins -= 40
	var result := _command("merchant_buy", q)
	if not _check(result.ok and result.events.size() == 1 and result.events[0].type == &"traded"
			and result.data.id == FARM and result.data.coin_delta == -40 and not result.data.has("quote_id")
			and sim.snapshot() == expected and w.merchants.kelp_purchase_tick() == 1800
			and not w.merchants.has_harvester_license(), "付四十币仅登记海藻图纸，不送货物或河岸许可"):
		return
	_check(_reject("merchant_buy", q) and _bid(GUILD, FARM).is_empty() and _board()[1].kelp_blueprint.owned
		and _board()[1].kelp_blueprint.reason == &"already_owned" and _licence().purchased_tick == -1,
		"重复购买不扣币")
	sim.advance_to(1801)
	_check(_command("merchant_buy", _bid()).ok and w.industry.coins == 40
		and _licence() == {"version": 1, "purchased_tick": 1801, "kelp_tick": 1800}, "先买海藻再买河岸，分别保留时间")
	expected = sim.snapshot()
	_check(sim.restore(JSON.parse_string(JSON.stringify(expected, "", true, true))).ok
		and sim.snapshot() == expected and _bid(GUILD, FARM).is_empty() and _bid().is_empty(),
		"两种许可整档 JSON 重开均不重发")
	var stale := _v32(expected)
	_check(not sim.restore(stale).ok and sim.snapshot() == expected, "v32 夹带采藻许可拒绝，当前世界不变")


func _migration() -> void:
	_fresh(90)
	if not _check(_command("merchant_buy", _bid()).ok and not _licence().has("kelp_tick"), "旧河岸证保留原始字段"):
		return
	var previous := _v32(sim.snapshot())
	_check(sim.restore(previous).ok and _bid().is_empty() and _bid(GUILD, FARM).price == 40
		and _licence() == previous.harvester_license and sim.state.industry.coins == 40
		and sim.state.merchants.kelp_purchase_tick() == -1, "v32 河岸证迁移不送采藻证")
	_check(_command("merchant_buy", _bid(GUILD, FARM)).ok and sim.state.industry.coins == 0
		and _licence() == {"version": 1, "purchased_tick": 0, "kelp_tick": 0}, "零步同购，九十币恰好付清")
	var rule := {"world_seed": sim.state.world_seed, "id": FARM, "enabled": true, "priority": GUILD, "keep": 0, "min_price": 1}
	_check(_reject("set_auto_sale", rule) and _reject("trade", {"action": "sell", "id": FARM})
		and sim.query({"kind": "merchant_quote", "merchant_id": GUILD, "id": FARM, "quantity": 1}).is_empty(),
		"图纸不能回售或列入自动卖货")
	var model := Merchants.new()
	var safe := true
	for value in [null, true, false, -1, -2, 1.5, "1", 6, INF, NAN, [], {}]:
		safe = safe and not model.restore_license(EMPTY_LICENSE.merged({"kelp_tick": value}), 5, 33)
	safe = safe and not model.restore_license(EMPTY_LICENSE.merged({"kelp_tick": 0, "price": 0}), 5, 33)
	safe = safe and not model.restore_license(EMPTY_LICENSE.merged({"kelp_tick": 0}), 5, 32)
	_check(safe and model.license_snapshot() == EMPTY_LICENSE, "未购哨兵、错型、未来时间、旧版及额外字段均不写入")
	var record := EMPTY_LICENSE.merged({"kelp_tick": 0})
	_check(model.restore_license(record, 5, 33) and model.kelp_purchase_tick() == 0
		and not model.restore_license(EMPTY_LICENSE, 5, 33) and model.license_snapshot() == record,
		"失败后可恢复一份合法许可，成功后不可覆盖")


func _activation() -> void:
	_fresh(40)
	# 精确同拍切区：旧存档仅给快移权，不给二区到访与报价。
	var licensed := Near.legacy_fixture_access(sim, 2)
	var before := sim.query({"kind": "visited"})
	var old := sim.state
	var q := _bid(GUILD, FARM)
	var moved := sim.load_level(ConfigLoader.load_level_config(1, old.world_seed))
	_check(licensed and before == {1: true} and moved.ok and sim.query({"kind": "visited"}) == {1: true, 2: true}
		and not q.is_empty() and _reject("merchant_buy", q) and not old.merchants.buy(old, q).ok
		and old.merchants.kelp_blueprint_offer(old).quote.is_empty() and sim.state.industry.coins == 40
		and _command("merchant_buy", _bid(GUILD, FARM)).ok and sim.state.industry.coins == 0,
		"换区后冻结旧世界报价，当前区可远程购入")


func _init() -> void:
	SaveManager.use_test_directory()
	_purchase()
	_migration()
	_activation()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
