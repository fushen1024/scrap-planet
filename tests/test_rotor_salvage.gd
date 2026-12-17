extends SceneTree

## BA。交易边界以隔离库存夹具验证；实际从空档制造另见 test_rotor_salvage_journey。
const Rules := preload("res://data/industry_rules.gd")
const LegacyFixture := preload("res://tests/test_planet_integration.gd")
const SEED := 38157
const SKU := "precision_rotor/2"
const MAX_COUNT := 2147483647
const START := 1700000000
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	print("  [PASS] " if ok else "  [FAIL] ", label)
	if ok:
		passed += 1
	else:
		failed += 1
	return ok


func _fixture(sku := SKU, count := 1) -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	sim.state.industry.discovered = {"alloy_blank": true, "precision_rotor": true}
	sim.state.industry.products = {sku: count}
	return sim


func _quote(sim: Simulation, sku: Variant = SKU) -> Dictionary:
	return sim.query({"kind": "rotor_salvage_quote", "id": sku})


func _salvage(sim: Simulation, q: Dictionary) -> Dictionary:
	return sim.submit({"type": "salvage_rotor", "payload": q})


func _reject(sim: Simulation, q: Dictionary) -> bool:
	var before := sim.snapshot()
	var result := _salvage(sim, q)
	return not result.ok and result.events.is_empty() and result.data.is_empty() and sim.snapshot() == before


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	var ready := _quote(_fixture())
	if _check("只读报价只拆一件指定稀有转子，回收二金属", ready.get("id") == SKU
			and ready.quantity == 1 and ready.metal == 2 and ready.available == 1 and ready.price == 25):
		_exact()
		_chain()
		_reserved()
		_storage()
		_ownership()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if not failed and passed == 45 else 1)


func _exact() -> void:
	for grade in Rules.GRADES.size():
		var sku := "precision_rotor/%d" % grade
		var sim := _fixture(sku)
		var w := sim.state
		w.industry.products["bearing/1"] = 1
		w.industry.discovered.bearing = true
		var before := sim.snapshot()
		var q := _quote(sim, sku)
		var pure := sim.snapshot() == before
		var result := _salvage(sim, q)
		_check("品质 %d 精准销一件，成品仓只释放一格，不触发售卖或品质抽取" % grade,
			pure and result.ok and result.events.size() == 1 and result.events[0].type == &"rotor_salvaged"
			and result.data == {"id": sku, "quantity": 1, "materials": {"metal": 2}}
			and w.materials == {"metal": 2} and w.industry.coins == 0 and w.industry.products == {"bearing/1": 1}
			and w.industry.rng == before.industry.rng and w.industry.discovered == before.industry.discovered
			and w.industry.production.snapshot() == before.production and _reject(sim, q))
	var sim := _fixture(SKU, 2)
	var q := _quote(sim)
	var strict := true
	for bad in [false, 2.0, &"precision_rotor/2", "precision_rotor/02", "precision_rotor/5", "precision_rotor", "bearing/2"]:
		strict = strict and _quote(sim, bad).is_empty()
	for change in [{"metal": 6}, {"metal": 2.0}, {"price": 0}, {"quantity": true}, {"quantity": 2},
			{"id": "precision_rotor/1"}, {"world_seed": 0}, {"available": 1}, {"extra": 0}, {"quote_id": ""}]:
		strict = strict and _reject(sim, q.merged(change, true))
	_check("伪造返料、错档、浮点、数量、签名和多余字段不生效", strict and _reject(sim, {}))
	var clone := _fixture(SKU, 2)
	_check("同种同量不同实例也拒绝", _reject(clone, q))
	var w := sim.state
	w.materials.metal = MAX_COUNT - 1
	_check("原料上限差一，整单不拆", _quote(sim).is_empty() and _reject(sim, q))
	w.materials.metal -= 1
	_check("刚好容纳，旧价已过期，新单只拆一份", _reject(sim, q) and _salvage(sim, _quote(sim)).ok
		and w.material_count("metal") == MAX_COUNT and w.industry.products == {SKU: 1})
	var sold := _fixture()
	q = _quote(sold)
	_check("普通卖出后不允许拆已售的件", sold.submit({"type": "trade",
			"payload": {"action": "sell", "id": SKU}}).ok and _quote(sold).is_empty() and _reject(sold, q))
	var installed := _fixture()
	q = _quote(installed)
	var ship := installed.state
	ship.industry.discovered.casing = true
	ship.industry.products["casing/0"] = 1
	ship.water.equipment = WorldState.Water.DEEP
	ship.robot.pos = WorldState.Water.SHORE
	for request in [{"action": "build", "casing": "casing/0"}, {"action": "upgrade", "rotor": SKU}]:
		var ticket := installed.query({"kind": "skimmer_quote", "request": request})
		if not _check("水面机真实命令 " + request.action, installed.submit({"type": "skimmer", "payload": ticket}).ok):
			return
	_check("潜水改装凭证不可拆成库存", _quote(installed).is_empty() and _reject(installed, q)
		and ship.skimmer.snapshot().deep.rotor == SKU)
	var refilled := _fixture("precision_rotor/0")
	refilled.state.add_materials({"metal": 5, "plastic": 1})
	var previous := _quote(refilled, "precision_rotor/0")
	refilled.submit({"type": "trade", "payload": {"action": "sell", "id": "precision_rotor/0"}})
	var blank := _make(refilled, [3, 0, 0])
	var again := _make(refilled, [2, 1, 0], {"alloy_blank/%d" % blank.data.grade: 1})
	refilled.state.add_materials({"metal": 5, "plastic": 1})
	_check("同质转子重新生产、仓量还原也不复活旧拆单", again.ok and again.data.grade == 0
		and _reject(refilled, previous) and not _quote(refilled, "precision_rotor/0").is_empty())
	var readonly := _fixture()
	q = _quote(readonly)
	readonly.state.materials.make_read_only()
	_check("只读材料表不得先扣成品", _quote(readonly).is_empty() and _reject(readonly, q))
	var frozen := _fixture()
	q = _quote(frozen)
	frozen.state.industry.products.make_read_only()
	_check("只读成品表不得先发料", _quote(frozen).is_empty() and _reject(frozen, q))
	var hidden := _fixture()
	q = _quote(hidden)
	hidden.state.industry.discovered.erase("precision_rotor")
	_check("孤立成品键不能替代制造发现", _quote(hidden).is_empty() and _reject(hidden, q))
	var other := _fixture()
	other.state.industry.products["precision_rotor/4"] = 1
	var ticket := _quote(other)
	var merchant := other.query({"kind": "merchant_quote", "id": SKU, "quantity": 1, "merchant_id": "salvage_union"})
	_check("拆解一件后商会旧报价失效，不牵连传说档", not merchant.is_empty() and _salvage(other, ticket).ok
		and not other.submit({"type": "merchant_sale", "payload": merchant}).ok
		and other.state.industry.products == {"precision_rotor/4": 1} and other.state.industry.coins == 0)
	var auto := _fixture()
	ticket = _quote(auto)
	var rule := {"world_seed": SEED, "id": SKU, "priority": "salvage_union", "keep": 0, "min_price": 1, "enabled": true}
	var armed := auto.submit({"type": "set_auto_sale", "payload": rule})
	auto.advance_to(150)
	_check("自动交易先成交则不能再拆，不凭空发金属", armed.ok and auto.state.industry.products.is_empty()
		and auto.state.industry.coins > 0 and auto.state.material_count("metal") == 0 and _reject(auto, ticket))
	var full := _fixture(SKU, Rules.PRODUCT_LIMIT)
	var one := _quote(full)
	_check("满成品仓也能释放一格，不能重放同一张单", _salvage(full, one).ok and _reject(full, one)
		and full.state.industry.products[SKU] == Rules.PRODUCT_LIMIT - 1 and full.state.material_count("metal") == 2)


func _make(sim: Simulation, amounts: Array, parts := {}) -> Dictionary:
	return sim.submit({"type": "manufacture", "payload": {"line": "industrial", "amounts": amounts, "parts": parts}})


func _chain() -> void:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	var w := sim.state
	w.add_materials({"metal": 5, "plastic": 1})
	var first := _make(sim, [3, 0, 0])
	if not _check("三份金属实造一坯", first.ok and first.data.product == "alloy_blank"):
		return
	var second := _make(sim, [2, 1, 0], {"alloy_blank/%d" % first.data.grade: 1})
	if not _check("再付二金属、一塑料和一坯得到一转子", second.ok and second.data.product == "precision_rotor"
			and w.material_count("metal") == 0 and w.material_count("plastic") == 0):
		return
	var sku := "precision_rotor/%d" % second.data.grade
	w.active_buffs["yield"] = 100
	var q := _quote(sim, sku)
	_check("即使三倍回收增益也只返二金属，不能重复制造或变币", w.buff_mult("yield") == 3 and _salvage(sim, q).ok
		and w.material_count("metal") == 2 and w.material_count("plastic") == 0
		and not _make(sim, [3, 0, 0]).ok and not _make(sim, [2, 1, 0]).ok
		and w.industry.products.is_empty() and w.industry.coins == 0 and _reject(sim, q))


func _reserved() -> void:
	var sim := _fixture(SKU, 2)
	var w := sim.state
	w.add_materials({"metal": 1, "plastic": 2, "organic": 1})
	var kit := _make(sim, [1, 2, 1], {SKU: 1})
	if not _check("真实装配一套件，占用一转子", kit.ok and w.industry.products.get(SKU) == 1
			and sim.submit({"type": "blueprint", "payload": {"action": "save"}}).ok):
		return
	var bid := _quote(sim)
	var task := {"action": "start", "id": "plan_1", "rev": 1}
	_check("选中待开工配方保护指定品质件", not bid.is_empty() and sim.submit({"type": "blueprint",
			"payload": task}).ok and _quote(sim).is_empty() and _reject(sim, bid))
	w.add_materials({"metal": 1, "plastic": 2, "organic": 1})
	sim.advance_to(1)
	if not _check("开工后停机也不解锁加工中预留", w.industry.production.reserved(SKU) == 1
			and sim.submit({"type": "blueprint", "payload": {"action": "stop"}}).ok
			and _quote(sim).is_empty() and _reject(sim, bid)):
		return
	w.industry.products[SKU] = 2
	_check("另有一份同品质可拆且现存批次不丢预留", _quote(sim).get("available") == 1
		and _salvage(sim, _quote(sim)).ok and w.industry.production.reserved(SKU) == 1 and w.industry.products[SKU] == 1)
	sim.advance_to(90)
	_check("批次如期消耗最后一件，余回收的二金属", not w.industry.products.has(SKU)
		and w.industry.production.job.is_empty() and w.material_count("metal") == 2)


func _storage() -> void:
	var sim := _fixture()
	# 只有跨区子案需要隔离 v41 许可；不把首区以外的历史许可记成已到访。
	var travel_ready := LegacyFixture.legacy_fixture_access(sim, 2)
	var q := _quote(sim)
	if not _check("新开真实会话，重开使旧签失效", travel_ready and not q.is_empty() and SaveManager.save(sim) and _reopen(q)):
		return
	var active := SaveManager.start_slot(1, "continue")
	if not _check("隔离档可进入", active.ok):
		return
	sim = active.simulation
	q = _quote(sim)
	var lease := SaveManager.suspend(sim)
	_check("暂停不可报价或执行", lease.ok and _quote(sim).is_empty() and _reject(sim, q)
		and SaveManager.cancel_suspend(sim, lease.lease))
	var opening := SaveManager.prepare_continue(1, START + 1)
	if not _check("离线候选可正常读取，不允许手工拆解", opening.ok and _quote(opening.simulation).is_empty()
			and _reject(opening.simulation, q)):
		return
	var pending: Simulation = opening.simulation
	# 候选不能走玩家步进。采用正式离线自动步进到授权目标，再从同一候选构造变异。
	var start := pending.state.tick
	var target := start + Simulation.STEPS_PER_SECOND
	var stepped := pending._advance_automation(start, target)
	if not _check("正常离线候选不误拦", stepped.ok and pending.state.tick == target
			and not SaveManager._pending(opening.source, pending).is_empty()):
		return
	var ledger = pending.state.industry
	var direct: Dictionary = ledger.salvage_quote(pending.state, SKU)
	_check("绕过 UI 调用领域交易也不可混入离线收益", ledger.salvage_rotor(pending.state, direct).ok
		and SaveManager._pending(opening.source, pending).is_empty())
	var prior := sim.state
	if not _check("切换区域成功", sim.submit({"type": &"fast_travel", "payload": {"id": 2}}).ok
			and sim.state.level_id == 2 and sim.state.visited.has(2)):
		return
	var near: Simulation = sim.query({"kind": "neighbor", "id": 1}).get("simulation")
	_check("跨区报价失效，预览不能拆", prior.industry.salvage_quote(prior, SKU).is_empty()
		and _reject(sim, q) and near != null and _quote(near).is_empty() and _reject(near, q))


func _reopen(q: Dictionary) -> bool:
	var sim := Simulation.new()
	return SaveManager.load_into(sim) and _reject(sim, q) and not _quote(sim).is_empty()


## 与拆除制造台相同：作废旧槽实例本身的手动权限，而非只依靠写盘时的代次拦截。
func _ownership() -> void:
	SaveManager.use_test_directory()
	var opening := SaveManager.start_slot(1, "new", SEED)
	if not _check("隔离槽一绑定实际代次", SaveManager.is_test_directory() and opening.ok):
		return
	var old: Simulation = opening.simulation
	old.state.industry.discovered = {"alloy_blank": true, "precision_rotor": true}
	old.state.industry.products = {SKU: 2}
	var request := {"kind": "industry", "rotor_salvage": true}
	var q := _quote(old)
	if not _check("切档前有可售拆实物及对应票据", q.get("available") == 2
			and old.query(request).get("rotor_offers", {}).get(SKU) == q and SaveManager.save(old)):
		return
	var main := SaveManager.path(SaveManager.SAVE)
	var backup := SaveManager.path(SaveManager.BACKUP)
	var first := FileAccess.get_sha256(main)
	var previous := FileAccess.get_sha256(backup)
	var before := old.snapshot()
	var second := SaveManager.start_slot(2, "new", SEED)
	if not _check("切至相同种子的第二槽，主备均有基准", second.ok and not first.is_empty()
			and not previous.is_empty() and old.get_meta(&"save_generation") != SaveManager.current_generation()):
		return
	var active := SaveManager.path(SaveManager.SAVE)
	var other := FileAccess.get_sha256(active)
	_check("旧槽直询和面板都不再给报价", _quote(old).is_empty() and old.query(request).get("rotor_offers", {}).is_empty())
	_check("旧槽手里已有的完整票据也不得实扣", _reject(old, q) and old.snapshot() == before)
	_check("旧世界禁止写入，两槽和原备份字节不动", not SaveManager.save(old) and main != active
		and first == FileAccess.get_sha256(main) and previous == FileAccess.get_sha256(backup)
		and not other.is_empty() and other == FileAccess.get_sha256(active))
	var reopened := SaveManager.start_slot(1, "continue")
	if not _check("切回原档也要重新询价", reopened.ok and not SaveManager.recovered and reopened.simulation.snapshot() == before
			and _reject(reopened.simulation, q) and _quote(old).is_empty()):
		return
	var live: Simulation = reopened.simulation
	var current := _quote(live)
	var salvaged := _salvage(live, current)
	var sold := live.submit({"type": "trade", "payload": {"action": "sell", "id": SKU}})
	_check("当前前台实拆一件售一件，按各自规则结算", salvaged.ok and sold.ok and live.state.industry.products.is_empty()
		and live.state.materials == {"metal": 2} and live.state.industry.coins == current.price
		and SaveManager.save(live) and other == FileAccess.get_sha256(active))
