extends SceneTree

const R := preload("res://data/industry_rules.gd")
const Catalog := preload("res://core/industrial_catalog.gd")
const A := preload("res://data/automation_rules.gd")
const BLANK := {"line": "industrial", "amounts": [3, 0, 0]}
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
	sim.state.add_materials({"metal": 80, "plastic": 50, "organic": 20})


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


func _rotor(grade: int) -> Dictionary:
	return {"line": "industrial", "amounts": [2, 1, 0], "parts": {"alloy_blank/%d" % grade: 1}}


func _chain() -> void:
	_new()
	_check(_plan({"amounts": [3, 1, 0]}).product == "bearing", "旧配比仍然只在基础配方中匹配")
	_check(_deny(_rotor(0)), "没有真实合金坯不能制造转子或回退成轴承")
	_check(_deny({"line": "industrial", "amounts": [3, 0, 0], "target": "alloy_blank"}), "未发现不能定向")
	var blank := _make(BLANK)
	_check(blank.ok and blank.data.product == "alloy_blank" and blank.data.cost == {"metal": 3}, "工业首级实扣三份金属")
	if not blank.ok:
		return
	var key := "alloy_blank/%d" % blank.data.grade
	_check(_deny({"amounts": [2, 1, 0], "parts": {key: 1}}), "基础制造不静默忽略零件")
	_check(_deny({"line": "industrial", "amounts": [3, 1, 0], "parts": {key: 2}}), "超量零件不可吞没")
	_check(_deny({"line": "industrial", "amounts": [3, 1, 0], "parts": {key: 1.0}}), "命令不收浮点零件数量")
	_check(_deny(_rotor((blank.data.grade + 1) % 5)), "无对应品质不代扣其他档")
	var rotor := _make(_rotor(blank.data.grade))
	_check(rotor.ok and rotor.data.product == "precision_rotor" and rotor.data.parts == {key: 1}
		and not sim.state.industry.products.has(key), "次级消耗指定品质合金坯")
	if not rotor.ok:
		return
	var input := {"precision_rotor/%d" % rotor.data.grade: 1}
	var kit := _make({"line": "industrial", "amounts": [1, 2, 1], "parts": input})
	_check(kit.ok and kit.data.product == "factory_kit" and kit.data.parts == input
		and sim.state.industry.products == {"factory_kit/%d" % kit.data.grade: 1}, "三级装配仅剩制造台套件")
	_check(sim.state.materials == {"metal": 74, "plastic": 47, "organic": 19}, "三级制造原料守恒")
	var clone := Simulation.new()
	_check(clone.restore(sim.snapshot()).ok and clone.snapshot() == sim.snapshot(), "零件耗尽后仍可恢复实际图纸样本")


func _quality() -> void:
	_new()
	var line = sim.state.industry
	line.discovered.alloy_blank = true
	line.products = {"alloy_blank/0": 1, "alloy_blank/4": 1}
	var before := sim.snapshot()
	var normal := _plan(_rotor(0))
	var best := _plan(_rotor(4))
	_check(normal.ok and best.ok and normal.chances == R.BASIC and best.chances[4] > normal.chances[4]
		and best.chances[4] < 1 and before == sim.snapshot(), "高品质提高概率但不保底，预览不推进随机状态")
	var valid := true
	for grade in 5:
		line.products["alloy_blank/%d" % grade] = 1
		var candidate := _rotor(grade)
		candidate.amounts = [99, 50, 20]
		if grade == 0:
			sim.state.add_materials({"metal": 19})
		var plan := _plan(candidate)
		if not plan.ok:
			valid = false
			continue
		var total := 0.0
		for p in plan.chances:
			valid = valid and p >= 0.0 and p < 1.0
			total += p
		valid = valid and is_equal_approx(total, 1.0)
	_check(valid, "超额投入与五档零件组合概率有界且归一")
	line.products = {"alloy_blank/0": R.PRODUCT_LIMIT}
	_check(_deny(BLANK) and _make(_rotor(0)).ok and sim.query({"kind": "industry"}).used == R.PRODUCT_LIMIT,
		"满仓禁止净增，允许原子换件且不超仓")


func _automation() -> void:
	_new()
	var line = sim.state.industry
	line.discovered.alloy_blank = true
	line.products = {"alloy_blank/0": 2, "alloy_blank/4": 2}
	var sample := _rotor(4)
	_check(_make(sample).ok and _blueprint("save") and _blueprint("start"), "图纸记录实际零件并启用自动制造")
	sample.parts.clear()
	var prod = line.production
	sim.advance_to(10)
	var expected := {"alloy_blank/4": 1}
	_check(prod.job.get("parts") == expected and prod.reserved("alloy_blank/4") == 1, "开工按品质预留且输入无引用泄漏")
	if prod.job.get("parts") != expected:
		return
	var view := sim.query({"kind": "industry"})
	_check(not view.products.has("alloy_blank/4") and view.products["alloy_blank/0"] == 2, "展示仅可用零件")
	var before := sim.snapshot()
	var trade := sim.submit({"type": "trade", "payload": {"action": "sell", "id": "alloy_blank/4"}})
	_check(not trade.ok and sim.snapshot() == before and _deny(_rotor(4)), "预留零件不可出售或被手动装配抢占")
	_check(_make(_rotor(0)).ok and _blueprint("update") and _blueprint("start", 2)
		and prod.job.rev == 1 and prod.selected.rev == 2, "改配低档零件只影响下一批")
	var bad := sim.snapshot()
	bad.production.job.parts = {"alloy_blank/0": 1}
	before = sim.snapshot()
	_check(not sim.restore(bad).ok and sim.snapshot() == before, "读档拒绝篡改预留品质")
	bad = sim.snapshot()
	bad.production.plans.plan_1.versions[0].model = 1
	_check(not sim.restore(bad).ok and sim.snapshot() == before, "旧图纸格式不能绕过工业零件需求")
	var clone := Simulation.new()
	_check(clone.restore(JSON.parse_string(JSON.stringify(before))).ok, "浮点 JSON 数字可安全恢复为整数零件")
	var events := sim.advance_to(A.PRODUCTION_TICKS)
	_check(events.size() == 1 and events[0].type == &"auto_finished" and events[0].payload.parts == expected
		and not line.products.has("alloy_blank/4") and line.products["alloy_blank/0"] == 1, "旧批只扣原版高品质零件一次")
	_check(clone.advance_to(A.PRODUCTION_TICKS) == events and clone.snapshot() == sim.snapshot(), "恢复后消耗和随机结果一致")
	events = sim.advance_to(A.PRODUCTION_TICKS * 3)
	_check(events.size() == 1 and events[0].payload.rev == 2 and not line.products.has("alloy_blank/0")
		and prod.job.is_empty() and prod.running, "下批切换版本，此后缺零件等待")
	line.products["alloy_blank/0"] = 1
	_check(sim.advance_to(A.PRODUCTION_TICKS * 4).size() == 1 and not line.products.has("alloy_blank/0"), "同品质补货后自动恢复")


func _catalog() -> void:
	var graph := R.RECIPES.duplicate(true)
	_check(Catalog.valid(graph), "全部正式配方依赖均有效")
	graph.alloy_blank.parts = {"factory_kit": 1}
	_check(not Catalog.valid(graph), "拒绝循环制造链")
	graph.alloy_blank.parts = {"bearing": 1}
	_check(not Catalog.valid(graph), "拒绝超过三层的制造链")
	graph.alloy_blank.parts = {"undefined_component": 1}
	_check(not Catalog.valid(graph), "拒绝未知前置零件")
	graph.alloy_blank.parts = {"bearing": 0}
	_check(not Catalog.valid(graph), "拒绝零成本零件配置")


func _pricing() -> void:
	_new()
	var stock = sim.state.industry
	var expected := {
		"bearing": [10, 13, 16, 20, 24],
		"casing": [10, 13, 16, 20, 24],
		"filter": [10, 13, 16, 20, 24],
		"alloy_blank": [10, 12, 14, 17, 20],
		"precision_rotor": [19, 22, 25, 29, 33],
		"factory_kit": [29, 32, 36, 41, 48],
	}
	var purchase := {}
	for id in expected:
		var recipe: Dictionary = R.RECIPES[id]
		var cost := 0
		var sale := 0
		for i in R.MATERIALS.size():
			cost += int(recipe.min[i]) * int(R.BUY[i])
			sale += int(recipe.min[i]) * int(R.SELL[i])
		for part in recipe.get("parts", {}):
			cost += int(purchase[part]) * int(recipe.parts[part])
			sale += int(expected[part][0]) * int(recipe.parts[part])
		purchase[id] = cost
		if recipe.has("parts"):
			_check(expected[id][0] > sale and expected[id].max() < cost, id + " 普通档覆盖投入，买料制顶级不套利")
		stock.discovered[id] = true
		var matched := true
		for grade in R.GRADES.size():
			var key := "%s/%d" % [id, grade]
			stock.products[key] = 2
			var before: int = stock.coins
			var quote: int = sim.query({"kind": "industry"}).get("product_prices", {}).get(key, -1)
			var result := sim.submit({"type": "trade", "payload": {"action": "sell", "id": key, "quantity": 2}})
			matched = matched and quote == expected[id][grade] and result.ok and result.data.price == 2 * quote \
				and stock.coins == before + 2 * quote and not stock.products.has(key)
		_check(matched, id + " 五档展示单价与批量到账一致")


func _run() -> void:
	_pricing()
	_catalog()
	_chain()
	_quality()
	_automation()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
