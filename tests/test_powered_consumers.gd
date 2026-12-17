extends SceneTree

const Work := preload("res://core/powered_work.gd")
var production_script: Variant = load("res://core/production.gd")
const A := preload("res://data/automation_rules.gd")
const R := preload("res://data/industry_rules.gd")
const HALF := 500000
var recycling: Variant = load("res://core/recycling.gd")
var passed := 0
var failed := 0


func _check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)


func _world() -> WorldState:
	var world := WorldState.new()
	world.setup(ConfigLoader.load_level_config(0))
	return world


func _start(world: WorldState, count := 2) -> void:
	var line = world.industry
	world.add_materials({"metal": count * 2, "plastic": count})
	line.manufacture(world, {"amounts": [2, 1, 0]})
	line.production.edit({"action": "save"})
	line.production.edit({"action": "start", "id": "plan_1", "rev": 1})


func _recycling() -> void:
	var w := _world()
	var f: Dictionary = w.facilities.values()[0]
	_check(not recycling.prepare(w, f), "空处理场不占功率")
	f.input = {"crushed_can": 8}
	f.output = {"metal": 32}
	_check(not recycling.prepare(w, f) and f.blocked and f.job.is_empty(), "输出不足不分配功率")
	w.industry.collect(w, {"facility_id": f.id})
	_check(recycling.prepare(w, f) and f.job.remaining == 60 and f.job.items == {"crushed_can": 6},
		"解除阻塞时仅预留一批")
	var before := f.duplicate(true)
	_check(recycling.prepare(w, f) and recycling.consume(w, f, 0).is_empty() and f == before,
		"重复准备和停电保持数量和计时")
	for i in 59:
		recycling.consume(w, f, Work.SCALE)
	recycling.consume(w, f, HALF)
	_check(f.job.remaining == 1 and f.job.work_credit == HALF and f.input.crushed_can == 8
		and f.output.is_empty(), "最后半步不提前提交")
	var row: Dictionary = JSON.parse_string(JSON.stringify(f))
	var copy := f.duplicate(true)
	copy.job = {}
	_check(not recycling.restore(w, copy, row, false), "旧版本处理场不可夹带部分进度")
	_check(recycling.restore(w, copy, row, true) and copy.job == f.job and copy.job.work_credit is int,
		"v15 回收进度按整数重建")
	var rejected := true
	for credit in [0, -1, 1000000, true, 0.1, "1"]:
		var corrupt := row.duplicate(true)
		corrupt.job.work_credit = credit
		rejected = rejected and not recycling.restore(w, f.duplicate(true), corrupt, true)
	_check(rejected, "处理场拒绝非规范部分进度")
	before = copy.duplicate(true)
	for units in [0, -1, true, Work.SCALE + 1, 1.0]:
		recycling.consume(w, copy, units)
	_check(copy == before, "断电和非法分配不重置已付进度")
	copy.output.metal = 31
	_check(not recycling.prepare(w, copy) and recycling.consume(w, copy, HALF).is_empty()
		and copy.job == before.job and copy.input == before.input, "提交前仓位冲突不吞料不失进度")
	copy.output.clear()
	_check(recycling.prepare(w, copy) and recycling.consume(w, copy, HALF - 1).is_empty()
		and recycling.consume(w, copy, 1) == {"metal": 6} and copy.input.crushed_can == 2,
		"释放仓位后精确到最后一单位交付")
	_check(recycling.consume(w, copy, Work.SCALE).is_empty() and copy.job.is_empty()
		and copy.output == {"metal": 6}, "consume 不自动启动下一批或重复入库")
	_check(recycling.prepare(w, copy) and copy.job.remaining == 60 and not copy.job.has("work_credit"),
		"下一批没有前批的部分进度")


func _factory() -> void:
	var w := _world()
	_start(w, 1)
	var line = w.industry
	var prod = line.production
	_check(not prod.prepare(w), "缺料产线没有需求")
	w.add_materials({"metal": 2, "plastic": 1})
	_check(prod.consume(w, Work.SCALE).is_empty() and prod.job.is_empty(), "派电后补料不得搭便车")
	_check(prod.prepare(w) and prod.job.remaining == 90 and prod.reserved("metal") == 2
		and prod.reserved_slots() == 1, "下次派电前预留实际投入与仓位")
	var before: Dictionary = prod.snapshot()
	_check(prod.prepare(w) and prod.consume(w, 0).is_empty() and prod.snapshot() == before,
		"断电不取消预留或偷跑")
	_check(not line.trade(w, {"action": "sell", "id": "metal"}).ok and not w.spend_materials({"plastic": 1}),
		"停电期间仍保护已预约的原料")
	for i in 89:
		prod.consume(w, Work.SCALE)
	prod.consume(w, HALF)
	prod.edit({"action": "stop"})
	_check(not prod.running and prod.prepare(w) and prod.job.remaining == 1 and prod.job.work_credit == HALF,
		"按批停机保留最后半步的供电需求")
	var row: Dictionary = JSON.parse_string(JSON.stringify(prod.snapshot()))
	var clone := _world()
	clone.materials = w.materials.duplicate()
	clone.industry.restore(line.snapshot())
	var restored: Variant = clone.industry.production
	_check(not production_script.new().restore(row, clone, false), "旧版本图纸批次不能夹带部分步")
	_check(restored.restore(row, clone, true) and restored.snapshot() == prod.snapshot()
		and restored.job.work_credit is int, "v15 还原在制版本、预留和部分步")
	var rejected := true
	for credit in [0, -1, 1000000, false, 1.5, "12"]:
		var corrupt := row.duplicate(true)
		corrupt.job.work_credit = credit
		rejected = rejected and not production_script.new().restore(corrupt, clone, true)
	_check(rejected, "图纸批次拒绝非法部分步")
	before = restored.snapshot()
	var rng_before: int = clone.industry.rng
	for units in [0, -1, true, Work.SCALE + 1, 1.0]:
		restored.consume(clone, units)
	_check(restored.snapshot() == before and rng_before == clone.industry.rng, "停电和非法配额不重抽品质")
	clone.materials.metal = 1
	_check(not restored.prepare(clone) and restored.consume(clone, HALF).is_empty() and restored.snapshot() == before
		and clone.industry.rng == rng_before, "并发扣料导致提交失败时不丢失已付部分步")
	clone.materials.metal = 2
	var key: String = clone.industry.products.keys()[0]
	clone.industry.products[key] = R.PRODUCT_LIMIT
	_check(not restored.prepare(clone) and restored.consume(clone, HALF).is_empty() and restored.snapshot() == before
		and clone.material_count("metal") == 2, "成品仓位冲突同样可恢复")
	clone.industry.products[key] = 1
	_check(restored.prepare(clone) and restored.consume(clone, HALF - 1).is_empty() and clone.industry.rng == rng_before,
		"最后一单位之前不扣料不抽品质")
	var output: Dictionary = restored.consume(clone, 1)
	_check(output == prod.consume(w, HALF) and output.get("rev") == 1 and clone.industry.snapshot() == line.snapshot()
		and clone.material_count("metal") == 0 and clone.material_count("plastic") == 0, "重开后产物、品质与扣料完全一致")
	clone.add_materials({"metal": 2, "plastic": 1})
	_check(not restored.prepare(clone) and restored.consume(clone, Work.SCALE).is_empty()
		and clone.material_count("metal") == 2, "停机批次完成后新料不再消耗")


func _compatibility() -> void:
	var w := _world()
	_start(w)
	var prod = w.industry.production
	var f: Dictionary = w.facilities.values()[0]
	f.input = {"crushed_can": 1}
	var done := []
	for i in A.PRODUCTION_TICKS:
		if not recycling.step(w, f).is_empty():
			done.append(i + 1)
		if not prod.step(w).is_empty():
			done.append(i + 1)
	_check(done == [60, 90], "兼容入口仍恰在第 60、90 步完成")
	var line = w.industry
	line.discovered.alloy_blank = true
	line.discovered.precision_rotor = true
	line.products = {"precision_rotor/4": 2}
	w.add_materials({"metal": 2, "organic": 2, "bio_resin": 6})
	line.manufacture(w, {"line": "industrial", "amounts": [1, 0, 1], "substitutions": {"bio_resin": 3},
		"parts": {"precision_rotor/4": 1}})
	prod.edit({"action": "save"})
	prod.edit({"action": "start", "id": "plan_2", "rev": 1})
	_check(prod.prepare(w) and prod.reserved("organic") == 1 and prod.reserved("bio_resin") == 3
		and prod.reserved("precision_rotor/4") == 1 and not w.spend_materials({"organic": 1}),
		"供电前保护生物质、树脂和指定品质零件")
	var completed := 0
	for i in 180:
		if not prod.consume(w, HALF).is_empty():
			completed += 1
	_check(completed == 1 and not line.products.has("precision_rotor/4") and w.material_count("bio_resin") == 0
		and w.material_count("organic") == 0, "持续半速工业批次仅扣一次真实零件和替代原料")


func _init() -> void:
	var ready: bool = production_script.new().has_method("prepare") and production_script.new().has_method("consume")
	_check(ready, "供电需求准备和实际工作量分离")
	if ready:
		_recycling()
		_factory()
		_compatibility()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
