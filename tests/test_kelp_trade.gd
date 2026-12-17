extends SceneTree

## 只在隔离世界校验售点。边界夹具直接注入库存、预留和余额；
## 实采路径另用真实装备、物种、采收和商会命令，不将夹具当成玩家旅程。
const Fixture := preload("res://tests/test_recovery_integration.gd")
const Near := preload("res://tests/test_planet_integration.gd")
const SEED := 38157
const GUILD := "growers_guild"
const OTHER := "salvage_union"
const ITEM := "kelp_biomass"
const LIMIT := 2147483647
const EXPECTED := 49
var sim: Simulation
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _setup(n: int, legacy_travel := false) -> bool:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	# 报价拒绝例必须在同一时钟跨岸，只恢复通行权，不预造东岸或17区到访。
	if legacy_travel and not Near.legacy_fixture_access(sim, 17):
		return false
	if n > 0:
		sim.state.add_materials({ITEM: n})
	return true


func _quote() -> Dictionary:
	return sim.query({"kind": "merchant_quote", "merchant_id": GUILD, "id": ITEM, "quantity": 1})


func _offer() -> Dictionary:
	return sim.state.merchants.kelp_offer(sim.state)


func _cmd(action: String, payload: Dictionary) -> Dictionary:
	return sim.submit({"type": action, "payload": payload})


func _reject(payload: Dictionary, action := "merchant_sale") -> bool:
	var original := sim.snapshot()
	var out := _cmd(action, payload)
	return not out.ok and out.events.is_empty() and out.data.is_empty() and original == sim.snapshot()


func _trade() -> void:
	_setup(0)
	var empty := _offer()
	_check("零库存报远程单价，不签凭据", empty.id == ITEM and empty.merchant_id == GUILD and empty.name == "园艺商会"
		and not empty.docked and empty.price == 3 and empty.quantity == 1 and empty.available == 0
		and empty.reason == &"insufficient_materials" and empty.quote.is_empty() and _quote().is_empty())
	sim.state.add_materials({ITEM: 2, "metal": 9})
	var original := sim.snapshot()
	var market := sim.query({"kind": "merchants"})
	var metal := {"kind": "merchant_quote", "merchant_id": OTHER, "id": "metal", "quantity": 9}
	var old := sim.query(metal)
	var bid := _quote()
	_check("单件售卖与普通原料各自询价，不写账", bid == _offer().quote and _offer().reason == &"ok"
		and bid.action == "sell" and bid.id == ITEM and bid.quantity == 1 and bid.price == 3 and bid.available == 2
		and bid.epoch == 0 and bid.level_id == 1 and bid.world_seed == SEED and original == sim.snapshot()
		and old.price == 43 and market.merchants[0].offers.size() == 33 and market.merchants[1].offers.size() == 33)
	var tampered := _reject({}) and _reject({"merchant_id": GUILD, "id": ITEM, "quantity": 1})
	for field in bid:
		var missing := bid.duplicate()
		missing.erase(field)
		tampered = tampered and _reject(missing) and _reject(bid.merged({field: null}, true))
	for change in [{"merchant_id": OTHER}, {"price": 4}, {"price": 3.0}, {"quantity": true}, {"quantity": 1.0},
			{"quantity": 2}, {"automatic": true}, {"quote_id": ""}, {"action": "buy"}, {"world_seed": 1},
			{"level_id": 2}, {"id": &"kelp_biomass"}, {"id": "plant_fiber"}, {"epoch": 1}, {"docked": 0}]:
		tampered = tampered and _reject(bid.merged(change, true))
	_check("缺项、改价、跨区、布尔、浮点、异名及自动标志均整笔拒绝", tampered and _quote() == bid)
	var request := {"kind": "merchant_quote", "merchant_id": GUILD, "id": ITEM, "quantity": 1}
	var bad := sim.query(request.merged({"merchant_id": OTHER}, true)).is_empty()
	for n in [0, -1, 2, true, 1.0, LIMIT]:
		bad = bad and sim.query(request.merged({"quantity": n}, true)).is_empty()
	_check("仅园艺商会且数量严格等于整型一", bad)
	var result := _cmd("merchant_sale", bid)
	if not _check("单份扣货三币入账，只有一份真实成交回执", result.ok and result.events.size() == 1
			and result.events[0].type == &"traded" and result.events[0].tick == 0 and result.events[0].payload == result.data
			and result.data.merchant_id == GUILD and result.data.action == "sell" and result.data.id == ITEM
			and result.data.quantity == 1 and result.data.price == 3 and not result.data.has("quote_id")
			and not result.data.has("automatic") and sim.state.material_count(ITEM) == 1 and sim.state.industry.coins == 3):
		return
	_check("不占旧商会的需求、订单或货包，旧金属报价仍可用", sim.snapshot().merchants == original.merchants
		and sim.snapshot().trade == original.trade and sim.query(metal) == old and sim.query({"kind": "merchants"}) == market)
	_check("仍有余货也不能复用已成交凭据，回执也不是报价", _reject(bid) and _reject(result.data))
	sim.state.add_materials({ITEM: 1})
	sim.state.industry.coins = 0
	_check("同轮补回原库存和原余额，旧凭据仍作废", _reject(bid) and _quote().quote_id != bid.quote_id)
	_check("连续重新询价可售尽，最后一件清键", _cmd("merchant_sale", _quote()).ok and _cmd("merchant_sale", _quote()).ok
		and not sim.state.materials.has(ITEM) and sim.state.industry.coins == 6 and _quote().is_empty())
	_check("旧金属凭据仍能交割原九件四十三币", _cmd("merchant_sale", old).ok and sim.state.industry.coins == 49
		and sim.snapshot().merchants.stock == {OTHER: {"metal": 9}})


func _channels() -> void:
	if not _setup(3, true):
		_check("同拍切区售点夹具可读", false)
		return
	sim.state.industry.coins = 100
	var bid := _quote()
	var denied := _reject(bid, "trade") and _reject(bid, "merchant_buy") and _reject(bid, "merchant_order")
	for action in ["buy", "sell"]:
		denied = denied and _reject({"action": action, "quantity": 1, "id": ITEM}, "trade")
	for merchant in [OTHER, GUILD]:
		denied = denied and sim.query({"kind": "merchant_buy_quote", "id": ITEM, "merchant_id": merchant}).is_empty()
		for enabled in [true, false]:
			denied = denied and _reject({"world_seed": SEED, "id": ITEM, "enabled": enabled,
				"min_price": 1, "keep": 0, "priority": merchant}, "set_auto_sale")
	_check("不进入常驻店、采购、订单或自动规则", denied and _quote() == bid)
	var ledger := WorldState.Merchants.new()
	var rule := {"min_price": 1, "keep": 0, "priority": GUILD}
	var raw: Dictionary = sim.snapshot().trade
	raw.rules[ITEM] = rule
	_check("存档仍拒绝以海藻冒充普通收购档或自动货号", not ledger.restore({"epoch": 0, "stock": {GUILD: {ITEM: 1}}}, 0)
		and not ledger.restore_trade(raw, 0, WorldState.SCHEMA_VERSION))
	_check("非本世界商会的报价或提交都无效", ledger.quote(sim.state, bid).is_empty() and not ledger.sell(sim.state, bid).ok
		and _quote() == bid)
	var prior := sim.snapshot()
	sim.state.water.active = false
	var dry: bool = _offer().reason == &"habitat_mismatch" and _quote().is_empty() and _reject(bid)
	sim.state.water.active = true
	sim.state.water.world_seed += 1
	dry = dry and _quote().is_empty() and _reject(bid)
	sim.state.water.world_seed -= 1
	_check("西水停用或世界种子不符不准交易", dry and prior == sim.snapshot())
	var inactive := sim.state
	var visited := {1: true}
	var away: bool = sim.query({"kind": "visited"}) == visited
	for level in [2, 17]:
		visited[level] = true
		away = away and sim.load_level(ConfigLoader.load_level_config(level - 1, SEED)).ok \
			and sim.query({"kind": "visited"}) == visited and sim.state.tick == 0 \
			and _offer().reason == &"habitat_mismatch" and _offer().quote.is_empty() and _quote().is_empty() and _reject(bid)
	_check("东岸与同种海藻的其他海岸不能代售", away)
	_check("回到相同西岸也需新凭据", sim.load_level(ConfigLoader.load_level_config(0, SEED)).ok
		and _reject(bid) and _quote().price == 3 and _quote().quote_id != bid.quote_id)
	var current := sim.snapshot()
	var stale := inactive.merchants.sell(inactive, bid)
	_check("旧首区仍持共享钱包，但不能再拿脱离的旧库存套现", inactive.industry == sim.state.industry
		and inactive.merchants == sim.state.merchants and inactive != sim.state and not stale.ok and stale.events.is_empty()
		and inactive.material_count(ITEM) == 3 and inactive.merchants.quote(inactive, bid).is_empty() and sim.snapshot() == current)
	var again := _quote()
	_setup(3)
	sim.state.industry.coins = 100
	_check("相同种子、轮次、数量、余额的另一实例不能复用报价", _reject(again) and _quote().quote_id != again.quote_id)
	var issued := _quote()
	var detached := sim.state.merchants
	sim.state.merchants = WorldState.Merchants.new()
	_check("没有激活世界身份的商会不能直接接待", _quote().is_empty() and _reject(issued))
	sim.state.merchants.bind_active(sim.state)
	_check("当前世界改绑商会后，旧商会和旧签名均不能卖", _reject(issued)
		and not detached.sell(sim.state, issued).ok and _quote().quote_id != issued.quote_id)
	sim.setup(ConfigLoader.load_test_map())
	sim.state.add_materials({ITEM: 1})
	_check("测试地图不冒充真实西水", _offer().reason == &"habitat_mismatch" and _quote().is_empty())


func _conditions() -> void:
	_setup(1)
	var w := sim.state
	var first := _quote()
	w.add_materials({ITEM: 1})
	_check("库存增加即重询", _reject(first) and _quote().available == 2)
	var two := _quote()
	w.industry.coins += 1
	_check("余额改变即重询", _reject(two) and _quote().quote_id != two.quote_id)
	var fresh := _quote()
	w.industry.production.job = {"cost": {ITEM: 2}}
	_check("预留后无余货，不抢占在制成本", _reject(fresh) and _offer().available == 0 and _quote().is_empty())
	w.industry.production.job = {"cost": {ITEM: 1}}
	_check("仅卖预留外的一份", _offer().available == 1 and _cmd("merchant_sale", _quote()).ok
		and w.material_count(ITEM) == 1 and _quote().is_empty())
	w.industry.production.job.clear()
	w.industry.coins = LIMIT - 3
	var max_bid := _quote()
	w.industry.coins += 1
	_check("超过余额上限拒绝收货", _reject(max_bid) and _offer().reason == &"output_full" and _quote().is_empty()
		and w.material_count(ITEM) == 1)
	w.industry.coins -= 1
	_check("恰达上限仍可售出", _cmd("merchant_sale", _quote()).ok and w.industry.coins == LIMIT and not w.materials.has(ITEM))
	_setup(1)
	var bid := _quote()
	sim.state.materials.make_read_only()
	_check("只读库存不发价、不发生半笔交割", _quote().is_empty() and _reject(bid))
	_setup(1)
	var invalid := true
	for value in [true, 1.0, -1, LIMIT + 1]:
		sim.state.materials[ITEM] = value
		invalid = invalid and _quote().is_empty()
	_check("异常库存不隐式转成可变卖整数", invalid)


func _epochs() -> void:
	_setup(16)
	var remote := _quote()
	sim.advance_to(1799)
	_check("远程同轮有效，自动窗口不卖海藻", remote == _quote() and remote.price == 3
		and sim.state.material_count(ITEM) == 16 and sim.state.industry.coins == 0)
	sim.advance_to(1800)
	var local := _quote()
	_check("到港换轮重报四币", _reject(remote) and _offer().docked and local.price == 4 and local.epoch == 1)
	sim.advance_to(3600)
	_check("再次离港即便同价同库存也不能沿用旧报单", _reject(remote) and _reject(local)
		and _quote().epoch == 2 and _quote().price == 3)
	sim.advance_to(5400)
	var sold := true
	for i in 16:
		var bid := _quote()
		sold = sold and bid.price == 4 and bid.available == 16 - i and _cmd("merchant_sale", bid).ok
	_check("园艺商会不设回收上限，不占普通货号折价档", sold and sim.state.industry.coins == 64
		and sim.snapshot().merchants.stock.is_empty() and not sim.state.materials.has(ITEM))


func _assistance() -> void:
	sim = Fixture.exhausted(SEED)
	if not _check("隔离耗尽世界仍可求助", sim != null and sim.query({"kind": "recovery_order"}).available):
		return
	sim.state.industry.coins = 24
	if not _check("仅藻种无叶无鱼，不能把种群当成已采实物", _seed("coastal_kelp", 1)
			and sim.state.industry.coins == 0 and sim.query({"kind": "recovery_order"}).available):
		return
	sim.advance_to(1800)
	_check("已有自然生长也不抵扣未采库存", sim.query().water_populations.coastal_kelp == 3
		and sim.query({"kind": "recovery_order"}).assets == 0 and sim.query({"kind": "recovery_order"}).available)
	sim.state.add_materials({ITEM: 13})
	var row := sim.query({"kind": "recovery_order"})
	_check("已靠港仍按保底三币计，十三件未够四十二", row.available and row.assets == 39 and row.cost == 42)
	sim.state.add_materials({ITEM: 1})
	row = sim.query({"kind": "recovery_order"})
	_check("十四件保底足额，不能重复补贴", row.reason == &"sufficient_assets" and row.assets == 42)
	sim.state.industry.production.job = {"cost": {ITEM: 1}}
	row = sim.query({"kind": "recovery_order"})
	_check("预留一份只计三十九，待处理货仍阻止救助", row.assets == 39 and row.reason == &"pending_goods")
	sim.state.industry.production.job.clear()
	_check("异岸也计入可带回西岸的实物", sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok
		and sim.query({"kind": "recovery_order"}).reason == &"sufficient_assets" and _quote().is_empty())


func _seed(species: String, n: int) -> bool:
	var args := {"world_seed": SEED, "level_id": 1, "zone": "west_water", "species": species, "quantity": n}
	return _cmd("buy_specimen", args).ok and _cmd("introduce_species", args).ok


func _harvest() -> bool:
	var row := sim.query({"kind": "kelp"})
	if not row.get("available", false):
		return false
	sim.state.robot.pos = row.target
	var ready := sim.query({"kind": "kelp"})
	if not ready.ready or ready.quote.is_empty():
		return false
	var result := _cmd("harvest_kelp", ready.quote)
	return result.ok and result.events.size() == 1 and result.events[0].type == &"kelp_harvested"


func _cycle() -> void:
	_setup(0)
	var w := sim.state
	var home: Vector2 = w.robot.pos
	w.add_materials({"metal": 11, "plastic": 7, "organic": 4})
	var equipped: bool = _cmd("water_module", {"module": "float"}).ok and _cmd("water_module", {"module": "dive"}).ok
	for key in w.water.finds:
		w.water.taken[key] = true
	w.industry.coins = 280
	if not _check("模拟清场后真实购买、投放七藻四叶四鱼，不凭种群直接发币", equipped and w.ecology.advance(w, {})
			and _seed("coastal_kelp", 7) and _seed("floating_leaf", 4) and _seed("reef_fish", 4)
			and w.industry.coins == 0 and _quote().is_empty()):
		return
	if not _check("实际到藻床采到一件，生态保护量不可出售", _harvest() and w.material_count(ITEM) == 1
			and sim.query().water_populations.coastal_kelp == 6 and not _harvest()):
		return
	var initial := _quote()
	var state_before := sim.snapshot()
	var row := sim.query({"kind": "kelp"})
	_check("西水视图与工坊报价一致且只读", row.sale_offer.quote == initial and row.sale_offer == _offer()
		and sim.query({"kind": "industry"}).ecology.west_water.kelp.sale_offer == _offer() and sim.snapshot() == state_before)
	sim.advance_to(899)
	_check("尚差一步不会增产或主动卖出", _quote() == initial and w.material_count(ITEM) == 1
		and w.industry.coins == 0 and not _harvest())
	sim.advance_to(900)
	if not _check("再生后现场实采第二份，原单失效", _harvest() and w.material_count(ITEM) == 2 and _reject(initial)):
		return
	w.robot.pos = home
	var bid := _quote()
	var raw := sim.snapshot()
	if not _check("同档 JSON 重开仍有实物，但签名已换", sim.restore(JSON.parse_string(JSON.stringify(raw, "", true, true))).ok
			and sim.state.material_count(ITEM) == 2 and _reject(bid) and _quote().quote_id != bid.quote_id):
		return
	var remote := _quote()
	_check("首区陆地也可交货，远程一件三币", _cmd("merchant_sale", remote).ok and sim.state.material_count(ITEM) == 1
		and sim.state.industry.coins == 3 and _reject(remote))
	sim.advance_to(1800)
	var local := _quote()
	_check("新轮园艺商会到港再交一件四币，零货档可重开", local.price == 4 and _cmd("merchant_sale", local).ok
		and sim.state.industry.coins == 7 and not sim.state.materials.has(ITEM) and sim.restore(sim.snapshot()).ok
		and not sim.state.materials.has(ITEM) and sim.state.industry.coins == 7 and _quote().is_empty())


func _init() -> void:
	SaveManager.use_test_directory()
	_setup(1)
	if _check("实有藻材可向园艺商会取得单件报价", not _quote().is_empty()):
		_trade()
		_channels()
		_conditions()
		_epochs()
	_assistance()
	_cycle()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if passed == EXPECTED and failed == 0 else 1)
