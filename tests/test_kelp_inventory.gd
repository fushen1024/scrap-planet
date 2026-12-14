extends "res://tests/test_renewable_industry.gd"

## 06.2 / G09 仓库边界。这里主动准备隔离夹具；另由 test_kelp_economy 全程从空档起步。
const KELP := "kelp_biomass"
const ICON := preload("res://assets/materials/algae.png")
const M := preload("res://data/merchant_rules.gd")
const FILTER := {"amounts": [0, 1, 2]}
const COST := {"plastic": 1, "organic": 2}


func _catalog() -> void:
	var names := ConfigLoader.load_material_names()
	_check(names.size() == 6 and names.get(KELP) == "海藻原料" and names.get("plant_fiber") == "植物纤维"
		and names.get("bio_resin") == "生物树脂", "海藻原料是独立的第六种可存材料，不改陆生材料")
	_check(ICON is Texture2D and ICON.get_width() > 0 and ICON.get_height() > 0
		and ICON.resource_path == "res://assets/materials/algae.png", "专属原料图标是真实导入的藻图，不借用海藻苗")
	var items := ConfigLoader.load_waste_defs()
	var valid := not items.has(KELP) and not Water.GOODS.has(KELP)
	for source in [items, Water.GOODS]:
		for id in source:
			valid = valid and not source[id].materials.has(KELP)
	_check(valid and items.size() == 37 and Water.GOODS.size() == 3, "地表与打捞废品均不会直接拆出藻料")
	_check(IndustryRules.MATERIALS == ["metal", "plastic", "organic"] and IndustryRules.BUY == [10, 9, 8]
		and IndustryRules.SELL == [3, 2, 2] and IndustryRules.GRADES.size() == 5
		and IndustryRules.RECIPES.size() == 6 and not IndustryRules.RECIPES.has(KELP),
		"三原料、固定买卖价、六成品和五档品质不扩表")
	_check(IndustryRules.SUBSTITUTIONS == {"bio_resin": {"material": "plastic", "input": 3, "output": 2}}
		and IndustryRules.REFINING_BATCH == {"plant_fiber": 3, "bio_resin": 3},
		"树脂三抵塑料二仍是唯一折算，纤维加工配方不变")


func _warehouse() -> void:
	sim.setup(ConfigLoader.load_level_config(0))
	var w := sim.state
	_check(w.material_count(KELP) == 0 and w.materials.is_empty() and not w.item_materials.has(KELP)
		and not w.item_units.has(KELP) and w.cargo.is_empty(), "开局不送货、不占货舱或废品单位表")
	w.add_materials({KELP: 102})
	var copy: Dictionary = sim.query({"kind": "industry"}).materials
	_check(copy == {KELP: 102} and sim.snapshot().materials == [{"id": KELP, "quantity": 102}]
		and w.cargo.is_empty() and w.industry.products.is_empty() and w.water.station.output.is_empty(),
		"使用共享材料仓，不受自动物流仓九十九软限或三十成品格影响")
	copy.clear()
	# 当前无藻料图纸；模拟已有原料预留，核验共用仓的只读可用量与提交扣量。
	w.industry.production.job = {"cost": {KELP: 100}}
	_check(sim.query({"kind": "industry"}).materials == {KELP: 2} and w.material_count(KELP) == 102
		and w.can_afford({KELP: 2}) and not w.spend_materials({KELP: 3}) and w.material_count(KELP) == 102,
		"修改查询副本不能动库存，出库必须尊重共用预留")
	w.industry.production.job.clear()
	w.industry.coins = 500
	var valid := _reject("trade", {"id": KELP, "action": "buy"}) and _reject("trade", {"id": KELP, "action": "sell"})
	for merchant in M.MERCHANTS:
		var ask := {"merchant_id": merchant, "id": KELP}
		valid = valid and sim.query(ask.merged({"kind": "merchant_buy_quote"})).is_empty() \
			and not M.SUPPLIES[merchant].has(KELP) and _reject("merchant_buy", ask) \
			and _reject("set_auto_sale", {"world_seed": w.world_seed, "id": KELP, "priority": merchant,
				"enabled": true, "min_price": 1, "keep": 0})
		for order in M.ORDERS[merchant]:
			valid = valid and not order.has(KELP)
	_check(valid and sim.query({"kind": "merchants"}).rules.is_empty(),
		"不得直接买入、常驻回售、混作商会批购订单或启用自动出售")
	sim.advance_to(2 * M.AUTO_TICKS)
	_check(w.materials == {KELP: 102} and w.industry.coins == 500 and w.industry.products.is_empty(),
		"跨两个自动交易窗口没有静默入账或消耗")


func _manufacturing() -> bool:
	sim.setup(ConfigLoader.load_level_config(0))
	var control := Simulation.new()
	control.setup(ConfigLoader.load_level_config(0))
	var w := sim.state
	w.add_materials({KELP: 3, "plastic": 2})
	var valid := _reject("manufacture", FILTER) and _reject("refine_fiber", {"batches": 1})
	for args in [{"amounts": [0, 1, 0], "substitutions": {KELP: 2}},
			{"amounts": [0, 1, 2, 2]}, {"amounts": [0, 1, 0], "mapping": {KELP: "organic"}}]:
		valid = valid and _reject("manufacture", args)
	_check(valid and w.material_count(KELP) == 3, "不填补有机缺口，不代精制，不接自造第四种投入或映射")
	w.add_materials({"organic": 4})
	control.state.add_materials({"plastic": 2, "organic": 4})
	var query := FILTER.merged({"kind": "industry"})
	var plan: Dictionary = sim.query(query).preview
	if not _check(plan == control.query(query).preview and plan.ok and plan.product == "filter"
			and plan.cost == COST and plan.chances == IndustryRules.BASIC and _reject("manufacture",
			FILTER.merged({"substitutions": {KELP: 2}})), "持有藻料不改变旧滤芯配比、预览与品质概率"):
		return false
	var plain := control.submit({"type": "manufacture", "payload": FILTER})
	var made := _command("manufacture", FILTER)
	if not _check(made.ok and plain.ok and made.data == plain.data and w.industry.rng == control.state.industry.rng
			and w.material_count(KELP) == 3 and not w.industry.production.last.has("substitutions"),
			"同种子同输入的手作品质和随机流完全一致，不向图纸添料"):
		return false
	if not _command("blueprint", {"action": "save"}).ok or not _command("blueprint",
			{"action": "start", "id": "plan_1", "rev": 1}).ok:
		return false
	sim.advance_to(1)
	_check(w.industry.production.job.cost == COST and w.industry.production.reserved(KELP) == 0,
		"旧图纸只锁原有两种成本")
	var complete := sim.advance_to(Factory.PRODUCTION_TICKS)
	return _check(complete.any(func(e): return e.type == &"auto_finished" and e.payload.cost == COST)
		and w.material_count(KELP) == 3 and w.material_count("organic") == 0 and w.material_count("plastic") == 0,
		"旧图纸自动完成也不动藻料")


func _init() -> void:
	SaveManager.use_test_directory()
	_catalog()
	_warehouse()
	_check(_manufacturing(), "海藻只作可持有的独立收获物，不扩展生产配方")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
