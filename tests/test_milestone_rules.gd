extends SceneTree

## 10.2 / G11 分类只读。操作使用正式命令；为覆盖所有分支，在内存中准备物料和清理夹具。
## 不携带资源的真实通关测试另见 test_second_seed。
const PATH := "res://data/milestone_rules.gd"
const RECEIPTS := ["waste_collected", "cargo_unloaded", "batch_completed", "output_collected", "manufactured",
	"device_crafted", "manual_sale", "order", "auto_finished", "auto_sale", "species_introduced", "filter_installed"]
const CATEGORIES := ["salvage", "mechanics", "industry", "ecology", "rebirth"]
var rules: Variant
var passed := 0
var failed := 0
var sim := Simulation.new()


func _check(ok: bool, label: String) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _submit(kind: String, payload: Dictionary) -> Array:
	var result := sim.submit({"type": kind, "payload": payload})
	return result.events if result.ok else []


func _found(events: Array, id: String) -> bool:
	var original := events.duplicate(true)
	var hits := 0
	for event in events:
		if rules.for_event(event) == id:
			hits += 1
	return hits == 1 and events == original


func _layout() -> void:
	var keys: Array = rules.ORDER.duplicate()
	keys.append("planet_restored")
	var seen := {}
	var valid := true
	for id in keys:
		var row: Dictionary = rules.RULES.get(id, {})
		valid = valid and row.get("category") in CATEGORIES and row.name.length() in range(1, 9) \
			and row.description.length() in range(1, 24) and not seen.has(id)
		seen[id] = true
	_check(valid and rules.ORDER == RECEIPTS and seen.size() == rules.RULES.size(),
		"固定十二项收据和一项独立首通，不设经验、币或时间门槛")
	valid = true
	for category in CATEGORIES:
		valid = valid and rules.ABILITIES[category].name.length() == 2 \
			and rules.RULES.values().any(func(row): return row.category == category)
	_check(valid and rules.ABILITIES.size() == 5, "五类都有可见说明和对应成就")
	var clean: bool = rules.for_event({}) == ""
	for key in RECEIPTS + ["planet_restored", "traded", "device_collected", "specimen_bought"]:
		for bad in [null, [], 3, {}, {"quantity": 0}]:
			clean = clean and rules.for_event({"type": key, "tick": 1, "payload": bad}).is_empty()
	_check(clean, "空包、未知事件、假首通、购买与自动拾取不会代填手动历史")


func _industry() -> void:
	sim.setup(ConfigLoader.load_level_config(0))
	var w := sim.state
	var empty := sim.snapshot()
	var active: Dictionary = rules.abilities(w)
	_check(active == {"salvage": true, "mechanics": false, "industry": false, "ecology": false, "rebirth": false}
		and rules.abilities(w, true).mechanics and sim.snapshot() == empty, "初始能力不借币解锁，驻留异区设备不漏计")
	var f: Dictionary = w.facilities.facility_starter
	w.robot.pos = w.wastes.values()[0].pos
	_check(_found(sim.advance_to(1), "waste_collected"), "主机真实吸附")
	w.robot.pos = f.pos
	var depot := {"facility_id": f.id}
	_check(_found(_submit("unload_cargo", depot), "cargo_unloaded"), "有效交料")
	_check(_found(sim.advance_to(61), "batch_completed"), "真实出料批次")
	_check(_found(_submit("collect_output", depot), "output_collected"), "玩家领取处理结果")
	w.add_materials({"metal": 40, "plastic": 20, "organic": 6})
	w.industry.coins = 900
	_check(not rules.abilities(w).industry and not rules.abilities(w).mechanics, "仓库存量与币不等价于能力")
	_check(_found(_submit("manufacture", {"amounts": [2, 1, 0]}), "manufactured")
		and rules.abilities(w).industry and not rules.abilities(w).mechanics, "研究制造不依赖先造清扫机")
	_check(_found(_submit("craft_device", {}), "device_crafted") and rules.abilities(w).mechanics, "真实造机收据")
	var q := sim.query({"kind": "merchant_order_quote", "merchant_id": "salvage_union"})
	var quote := {"type": &"traded", "tick": w.tick, "payload": q}
	_check(not q.is_empty() and rules.for_event(quote).is_empty(), "订单询价不是付讫收据")
	var sold := _submit("merchant_order", q)
	if _check(_found(sold, "order") and not _found(sold, "manual_sale"), "交货订单与普通卖货互斥"):
		var invalid := true
		for field in ["order_id", "lines", "merchant_id", "coin_delta", "price", "bonus"]:
			var changed: Dictionary = sold[0].duplicate(true)
			changed.payload.erase(field)
			invalid = invalid and rules.for_event(changed).is_empty()
		var partial: Dictionary = sold[0].duplicate(true)
		partial.payload.lines.pop_back()
		_check(invalid and rules.for_event(partial).is_empty(), "缺行、缺款或不完整订单均不记账")
	_check(_submit("merchant_order", q).is_empty() and not _found(_submit("trade", {"action": "buy", "id": "metal"}), "manual_sale")
		and _found(_submit("trade", {"action": "sell", "id": "metal"}), "manual_sale"), "拒单与进货不算销售")
	q = sim.query({"kind": "merchant_quote", "merchant_id": "growers_guild", "id": "organic", "quantity": 1})
	_check(_found(_submit("merchant_sale", q), "manual_sale"), "主动商会售货也有真实收据")
	_submit("blueprint", {"action": "save"})
	_submit("blueprint", {"action": "start", "id": "plan_1", "rev": 1})
	_submit("set_auto_sale", {"world_seed": w.world_seed, "id": "metal", "enabled": true,
		"min_price": 1, "keep": 8, "priority": "salvage_union"})
	var events := sim.advance_to(151)
	_check(_found(events, "auto_finished") and not _found(events, "manufactured"), "自动蓝图实际完工不冒充研究")
	var trades := events.filter(func(e): return e.type == &"traded")
	_check(trades.size() == 2 and trades.all(func(e): return rules.for_event(e) == "auto_sale"),
		"两家商会同一步的成交都只映射为自动售卖")


func _habitat() -> void:
	sim.setup(ConfigLoader.load_level_config(0))
	var w := sim.state
	for key in w.wastes.keys():
		w.take_one_waste(key)
	w.industry.coins = 50
	sim.advance_to(1)
	var payload := {"world_seed": w.world_seed, "level_id": 1, "species": "fiber_grass", "quantity": 1}
	_check(not _found(_submit("buy_specimen", payload), "species_introduced") and not rules.abilities(w).ecology,
		"购买苗种不当成投放")
	_check(_found(_submit("introduce_species", payload), "species_introduced") and rules.abilities(w).ecology
		and not rules.abilities(w).industry and not rules.abilities(w).rebirth, "生态可以先于工业，单区不等于通关")
	sim.setup(ConfigLoader.load_level_config(2))
	sim.state.add_materials({"plastic": 1, "organic": 2})
	_submit("manufacture", {"amounts": [0, 1, 2]})
	var row := sim.query({"kind": "remediation"})
	_check(not row.quotes.is_empty() and _found(_submit("install_filter", row.quotes.values()[0]), "filter_installed"),
		"实际用掉单件滤芯才登记改造")


func _init() -> void:
	if _check(ResourceLoader.exists(PATH), "成长规则已提供"):
		rules = load(PATH)
		_layout()
		_industry()
		_habitat()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
