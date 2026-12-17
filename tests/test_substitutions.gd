extends SceneTree

const R := preload("res://data/industry_rules.gd")
const A := preload("res://data/automation_rules.gd")
const REAL := {"metal": 1, "bio_resin": 3}
var sim: Simulation
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _new() -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	sim.state.robot.pos = sim.state.facilities.facility_starter.pos + Vector2.DOWN
	sim.state.add_materials({"metal": 18, "plastic": 12, "organic": 6, "bio_resin": 12})


func _make(payload: Dictionary) -> Dictionary:
	return sim.submit({"type": "manufacture", "payload": payload})


func _plan(payload: Dictionary) -> Dictionary:
	var query := payload.duplicate(true)
	query.kind = "industry"
	return sim.query(query).preview


func _deny(payload: Dictionary) -> bool:
	var before := sim.snapshot()
	var result := _make(payload)
	return not result.ok and result.events.is_empty() and sim.snapshot() == before


func _blueprint(action: String, rev := 1) -> bool:
	return sim.submit({"type": "blueprint", "payload": {"action": action, "id": "plan_1", "rev": rev}}).ok


func _resin(qty := 3) -> Dictionary:
	return {"amounts": [1, 0, 0], "substitutions": {"bio_resin": qty}}


func _matching() -> void:
	_new()
	var before := sim.snapshot()
	var plain := _plan({"amounts": [1, 6, 0]})
	var resin := _plan(_resin(9))
	_check(plain.ok and resin.ok and plain.product == resin.product and plain.chances == resin.chances
		and resin.cost == {"metal": 1, "bio_resin": 9}, "树脂九份与塑料六份等效，预览只列真实成本")
	var mixed := _plan({"amounts": [2, 1, 0], "substitutions": {"bio_resin": 3}})
	_check(mixed.ok and mixed.product == "casing" and mixed.chances == _plan({"amounts": [2, 3, 0]}).chances
		and mixed.cost == {"metal": 2, "plastic": 1, "bio_resin": 3}, "先折算再匹配，混合投入从轴承改判外壳")
	_check(sim.snapshot() == before, "预览不修改库存或品质随机状态")
	var input := _resin()
	var result := _make(input)
	_check(result.ok and result.data.product == "casing" and result.data.chances == R.BASIC
		and result.data.cost == REAL and sim.state.material_count("plastic") == 12
		and sim.state.material_count("bio_resin") == 9, "完全替代满足最低量，仅扣实际用料")
	if not result.ok:
		return
	input.substitutions.clear()
	result.data.substitutions.clear()
	var last: Dictionary = sim.state.industry.production.last
	_check(last.amounts == [1, 0, 0] and last.substitutions == {"bio_resin": 3}
		and last.mapping == {"bio_resin": "plastic"}, "原始投入与替代映射独立保存")
	var forced := _resin()
	forced.amounts = [4, 0, 0]
	forced.target = "casing"
	_check(_plan(forced).product == "casing", "定向制造使用折算后的最低量")
	forced.target = "bearing"
	_check(_deny(forced), "替代材料不能跳过已发现限制")


func _invalid() -> void:
	_new()
	var valid := true
	for substitutes in [false, null, [], "bio_resin", {"plastic": 3}, {"unknown": 3}, {"plant_fiber": 3},
			{"bio_resin": 0}, {"bio_resin": -3}, {"bio_resin": true}, {"bio_resin": 3.0},
			{"bio_resin": 2}, {"bio_resin": 4}, {"bio_resin": 102}, {"bio_resin": 3, "other": 1}]:
		valid = valid and _deny({"amounts": [2, 1, 0], "substitutions": substitutes})
	_check(valid, "未知、伪造、非整批及越界替代拒绝，不能静默回退")
	_check(_deny({"amounts": [2, 1, 0], "substitutions": {"bio_resin": 15}}), "短缺不能改扣已有塑料")
	sim.state.add_materials({"plastic": 100})
	_check(_deny({"amounts": [2, 98, 0], "substitutions": {"bio_resin": 3}}), "折算后单项仍受上限约束")
	var before := sim.snapshot()
	var purchase := sim.submit({"type": "trade", "payload": {"action": "buy", "id": "bio_resin"}})
	var sell := sim.submit({"type": "trade", "payload": {"action": "sell", "id": "bio_resin"}})
	_check(not purchase.ok and not sell.ok and sim.snapshot() == before, "不向商城添加再生资源或免费来源")


func _refine() -> void:
	_new()
	var industry = sim.state.industry
	var before := sim.snapshot()
	_check(industry.has_method("refine_fiber"), "提供独立的再生加工接口")
	if not industry.has_method("refine_fiber"):
		return
	_check(not industry.refine_fiber(sim.state, 1).ok and sim.snapshot() == before, "缺纤维时不产出树脂")
	sim.state.add_materials({"plant_fiber": 6})
	before = sim.snapshot()
	var valid := true
	for count in [0, -1, 1.0, true, "1", 3, 2147483647]:
		valid = valid and not industry.refine_fiber(sim.state, count).ok and sim.snapshot() == before
	_check(valid, "非法及超库存的加工批量无副作用")
	var output: Dictionary = industry.refine_fiber(sim.state, 2)
	_check(output.ok and sim.state.material_count("plant_fiber") == 0 and sim.state.material_count("bio_resin") == 18
		and output.events.size() == 1, "按真实纤维加工两批，生成一次结算")
	sim.state.add_materials({"plant_fiber": 3, "bio_resin": 2147483647 - 18})
	before = sim.snapshot()
	_check(not industry.refine_fiber(sim.state, 1).ok and sim.snapshot() == before, "产量越界不扣纤维")


func _replay() -> void:
	_new()
	var line = sim.state.industry
	var prod = line.production
	var sample := _make(_resin())
	_check(sample.ok and _blueprint("save") and _blueprint("start"), "替代图纸可自动启动")
	if not sample.ok:
		return
	sim.advance_to(12)
	_check(prod.job.cost == REAL and prod.reserved("bio_resin") == 3 and prod.reserved("plastic") == 0,
		"预留真实树脂，不锁虚拟塑料")
	_check(_deny(_resin(9)), "手动制造不能抢占排产树脂")
	_check(_make({"amounts": [1, 2, 0]}).ok and _blueprint("update") and _blueprint("start", 2),
		"同成品下一版可切回真实塑料")
	var before := sim.snapshot()
	var bad := sim.snapshot()
	bad.production.plans.plan_1.versions[0].mapping.bio_resin = "metal"
	_check(not sim.restore(bad).ok and sim.snapshot() == before, "拒绝偷换替代目标")
	bad = sim.snapshot()
	bad.production.plans.plan_1.versions[0].substitutions.bio_resin = 2
	_check(not sim.restore(bad).ok and sim.snapshot() == before, "拒绝图纸中的非整批替代")
	bad = sim.snapshot()
	bad.production.job.cost = {"metal": 1, "plastic": 2}
	_check(not sim.restore(bad).ok and sim.snapshot() == before, "不能把在制预留换成等效原料")
	var clone := Simulation.new()
	var loaded: bool = clone.restore(JSON.parse_string(JSON.stringify(before))).ok
	_check(loaded, "替代批次可通过 JSON 存档往返")
	var events := sim.advance_to(A.PRODUCTION_TICKS * 2)
	_check(events.size() == 2 and events[0].payload.cost == REAL and events[1].payload.cost == {"metal": 1, "plastic": 2}
		and sim.state.material_count("bio_resin") == 6 and sim.state.material_count("plastic") == 8,
		"改版按批次生效，只消费各自绑定的输入")
	_check(loaded and events == clone.advance_to(A.PRODUCTION_TICKS * 2) and clone.snapshot() == sim.snapshot(),
		"恢复后原料与品质随机序列完全一致")


func _graded() -> void:
	_new()
	var line = sim.state.industry
	line.discovered.alloy_blank = true
	line.discovered.precision_rotor = true
	line.products = {"precision_rotor/4": 2, "precision_rotor/0": 1}
	var payload := {"line": "industrial", "amounts": [1, 0, 1],
		"parts": {"precision_rotor/4": 1}, "substitutions": {"bio_resin": 3}}
	var alt := _plan(payload)
	payload.amounts = [1, 2, 1]
	payload.erase("substitutions")
	_check(alt.ok and alt.product == "factory_kit" and alt.chances == _plan(payload).chances,
		"工业配方替代与高品质零件加成可共存")
	if not alt.ok:
		return
	payload.amounts = [1, 0, 1]
	payload.substitutions = {"bio_resin": 3}
	_check(_make(payload).ok and _blueprint("save") and _blueprint("start"), "工业替代图纸可启用")
	sim.advance_to(1)
	var clone := Simulation.new()
	var loaded: bool = clone.restore(JSON.parse_string(JSON.stringify(sim.snapshot()))).ok
	_check(loaded and clone.state.industry.production.reserved("precision_rotor/4") == 1
		and clone.state.industry.production.reserved("bio_resin") == 3, "重开同时锁定树脂及指定档零件")
	var events := sim.advance_to(A.PRODUCTION_TICKS * 2)
	_check(events.size() == 1 and not line.products.has("precision_rotor/4") and line.products["precision_rotor/0"] == 1
		and sim.state.material_count("bio_resin") == 6 and sim.state.material_count("plastic") == 12,
		"高档耗尽后停机，不擅自改扣低档和塑料")


func _stock_contract() -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	var old := sim.snapshot()
	old.schema_version = 13
	old.unlocked_level = 1
	old.erase("visited")
	old.erase("waypoints")
	old.water.erase("diving")
	old.erase("merchants")
	_check(sim.restore(old).ok and sim.snapshot().schema_version >= 14 and not sim.state.materials.has("bio_resin")
		and not sim.state.materials.has("plant_fiber"), "旧档迁移不赠送纤维或树脂")
	sim.state.add_materials({"plant_fiber": 3, "metal": 1})
	var clone := Simulation.new()
	var loaded: bool = clone.restore(JSON.parse_string(JSON.stringify(sim.snapshot()))).ok
	_check(loaded and clone.state.material_count("plant_fiber") == 3 and clone.state.industry.refine_fiber(clone.state, 1).ok
		and clone.state.material_count("bio_resin") == 3, "新版原纤维持久化且只能真实加工一次")
	var before := clone.snapshot()
	var private_stock := true
	for id in ["plant_fiber", "bio_resin"]:
		for merchant in ["salvage_union", "growers_guild"]:
			var q := clone.query({"kind": "merchant_quote", "merchant_id": merchant, "id": id, "quantity": 1})
			private_stock = private_stock and not q.get("ok", false) and not clone.submit({"type": "merchant_sale", "payload": q}).ok
	_check(private_stock and clone.snapshot() == before, "两个商会均不能购入再生材料")
	var intact := true
	for quantity in [-1, 0.1, 2147483648, true]:
		var bad := before.duplicate(true)
		for row in bad.materials:
			if row.id == "bio_resin":
				row.quantity = quantity
		intact = intact and not clone.restore(bad).ok and clone.snapshot() == before
	_check(intact, "越界或非整数树脂存档拒绝且不污染当前状态")
	_check(clone.submit({"type": "manufacture", "payload": _resin()}).ok and clone.state.material_count("bio_resin") == 0
		and not clone.submit({"type": "manufacture", "payload": _resin()}).ok, "持久化纤维加工后仅能支付一次等效配方")


func _run() -> void:
	_stock_contract()
	_matching()
	_invalid()
	_refine()
	_replay()
	_graded()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
