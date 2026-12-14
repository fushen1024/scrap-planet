extends SceneTree

## 05.1 / G05-G07 首区制造台原位改装。固定建筑等级，不根据消耗套件的品质改变等级或速度。
const Recycling := preload("res://core/recycling.gd")
const Production := preload("res://core/production.gd")
const KIT := "factory_kit/2"
const HALF := 500000
var passed := 0
var failed := 0


func _check(ok: bool, label: String) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _world(stock := true) -> WorldState:
	var w := WorldState.new()
	w.setup(ConfigLoader.load_level_config(0))
	if stock:
		w.industry.discovered = {"factory_kit": true}
		w.industry.products = {KIT: 2, "factory_kit/4": 1}
	return w


func _quote(w: WorldState, key: Variant = KIT) -> Dictionary:
	var line: Variant = w.industry
	return line.workbench_quote(w, {"kit": key})


func _reject(w: WorldState, payload: Dictionary) -> bool:
	var line: Variant = w.industry
	var before := w.to_save()
	var result: Dictionary = line.upgrade_workbench(w, payload)
	return not result.ok and result.events.is_empty() and result.data.is_empty() and w.to_save() == before


func _proof() -> void:
	var w := _world()
	var line: Variant = w.industry
	line.coins = 17
	w.add_materials({"organic": 6})
	var before := w.to_save()
	var view: Dictionary = line.view(w, {})
	var q := _quote(w)
	if not _check(view.bench_here and view.bench_level == 1 and view.bench_ticks == 90 and view.next_bench_ticks == 90
			and q.get("kit") == KIT and q.site == w.facilities.values()[0].pos and q.available == 2
			and view.bench_quotes.size() == 2 and view.bench_quotes[KIT] == q, "只对真实首区有货等级出具原址报价"):
		return
	view.bench_quotes[KIT].available = 0
	_check(q == _quote(w) and w.to_save() == before, "报价视图不持有实际库存，询价不写档")
	var valid := true
	for key in ["factory_kit", "factory_kit/02", "factory_kit/0", "factory_kit/5", "alloy_blank/2", &"factory_kit/2", 2, null]:
		valid = valid and _quote(w, key).is_empty()
	_check(valid, "不存在的货号、库存或非字符串不能隐式选档")
	valid = _reject(w, {}) and _reject(w, q.merged({"price": 0}))
	for field in q:
		var changed := q.duplicate()
		changed.erase(field)
		valid = valid and _reject(w, changed)
		changed[field] = float(q[field]) if q[field] is int else "bad"
		valid = valid and _reject(w, changed)
	_check(valid and _reject(w, q.merged({"site": q.site + Vector2.UP}, true))
		and _reject(w, q.merged({"kit": "factory_kit/4"}, true)), "缺字段、等值浮点、伪造场址及换档不扣货")
	var other := _world()
	_check(_reject(other, q) and line.workbench_quote(other, {"kit": KIT}).is_empty()
		and not line.upgrade_workbench(other, q).ok and w.to_save() == before, "同种同货异实例不能签发或使用旧单")
	other.setup(ConfigLoader.load_test_map())
	other.industry.products = line.products.duplicate()
	other.industry.discovered = line.discovered.duplicate()
	_check(_quote(other).is_empty() and _reject(other, q), "测试地图不冒充首区")
	w.level_id = 2
	_check(_quote(w).is_empty() and _reject(w, q), "其他区域不能建造首区工作台")
	w.level_id = 1
	w.facilities.values()[0].pos += Vector2.RIGHT
	_check(_reject(w, q) and _quote(w).site == q.site + Vector2.RIGHT, "随处理场移动，旧址报价作废")
	q = _quote(w)
	line.production.job = {"parts": {KIT: 2}}
	_check(_quote(w).is_empty() and _reject(w, q) and not _quote(w, "factory_kit/4").is_empty(), "已预留套件不计入可建数，不擅自换品质")
	line.production.job = {}
	_check(line.trade(w, {"action": "sell", "id": KIT}).ok and _reject(w, q) and _quote(w).available == 1,
		"出售改变余量后必须重新确认")
	q = _quote(w)
	var old: Dictionary = line.snapshot()
	var result: Dictionary = line.upgrade_workbench(w, q)
	_check(result.ok and result.events.size() == 1 and result.events[0].type == &"workbench_upgraded"
		and result.events[0].payload == result.data and result.data.kit == KIT and result.data.site == q.site
		and line.products == {"factory_kit/4": 1} and line.bench_level == 2, "确认仅扣一件指定品质，升级固定 II 级")
	_check(line.coins == old.coins and line.rng == old.rng and line.discovered == old.discovered
		and w.materials == {"organic": 6} and _reject(w, q) and line.view(w, {}).bench_quotes.is_empty(),
		"无额外扣币、扣料或重抽；重复建造无效")


func _craft(w: WorldState) -> String:
	w.add_materials({"metal": 6, "plastic": 3, "organic": 1})
	var key := ""
	for amounts in [[3, 0, 0], [2, 1, 0], [1, 2, 1]]:
		var payload := {"line": "industrial", "amounts": amounts}
		if not key.is_empty():
			payload.parts = {key: 1}
		var made := w.industry.manufacture(w, payload)
		if not made.ok:
			return ""
		key = "%s/%d" % [made.data.product, made.data.grade]
	return key


func _loaded(w: WorldState, raw: Dictionary) -> WorldState:
	var copy := _world(false)
	copy.materials = w.materials.duplicate()
	var line: Variant = copy.industry
	var industry: Dictionary = JSON.parse_string(JSON.stringify(w.industry.snapshot()))
	var row: Dictionary = JSON.parse_string(JSON.stringify(raw))
	if line.restore(industry, 18) and line.production.restore(row, copy, true):
		return copy
	return null


func _batch() -> void:
	var w := _world(false)
	var line: Variant = w.industry
	var prod = line.production
	var kit := _craft(w)
	if not _check(kit.begins_with("factory_kit/") and line.products == {kit: 1} and Recycling.total(w.materials) == 0,
			"制造坯、转子和套件，投入六金属三塑料一有机后无上游余货"):
		return
	w.add_materials({"metal": 6, "plastic": 3})
	if not _check(line.manufacture(w, {"amounts": [2, 1, 0]}).ok and prod.edit({"action": "save"}) == &""
			and prod.edit({"action": "start", "id": "plan_1", "rev": 1}) == &"" and prod.prepare(w)
			and prod.consume(w, HALF).is_empty(), "先启动旧台生产并支付半步电力"):
		return
	var before: Dictionary = prod.snapshot()
	var q := _quote(w, kit)
	before.job.pre_upgrade = true
	if not _check(line.upgrade_workbench(w, q).ok and not line.products.has(kit) and prod.snapshot() == before
			and prod.reserved("metal") == 2 and prod.reserved("plastic") == 1,
			"套件自用不影响已锁版本、预留和半步电力"):
		return
	var view: Dictionary = line.view(w, {})
	_check(view.bench_level == 2 and view.bench_ticks == 90 and view.next_bench_ticks == 75
		and prod.consume(w, 0).is_empty() and prod.snapshot() == before, "停电不推进；旧批90，新批75")
	var invalid := true
	for marker in [false, 0, 1, null, "true"]:
		var corrupt := before.duplicate(true)
		corrupt.job.pre_upgrade = marker
		invalid = invalid and _loaded(w, corrupt) == null
	var missing := before.duplicate(true)
	missing.job.erase("pre_upgrade")
	_check(invalid and _loaded(w, missing) == null, "II 级拒绝伪标记或无标记超过75步")
	var legacy := _world()
	legacy.materials = w.materials.duplicate()
	legacy.industry.discovered.bearing = true
	_check(not Production.new().restore(before, legacy, true), "I 级不能夹带升级前批次标记")
	var copy := _loaded(w, before)
	if not _check(copy != null and copy.industry.production.snapshot() == before,
			"重开仍按旧版图纸和原90步计时"):
		return
	var restored = copy.industry.production
	for i in 89:
		restored.step(copy)
	_check(restored.job.get("remaining") == 1 and restored.consume(copy, HALF - 1).is_empty()
		and copy.material_count("metal") == 4 and restored.consume(copy, 1).get("product") == "bearing"
		and copy.material_count("metal") == 2 and restored.job.is_empty(), "旧批最后一个供电单位才扣料交付")
	_check(restored.prepare(copy) and restored.job.remaining == 75 and not restored.job.has("pre_upgrade")
		and restored.consume(copy, HALF).is_empty(), "新批只需75步，没有旧批标识")
	var raw: Dictionary = restored.snapshot()
	var bad := raw.duplicate(true)
	bad.job.remaining = 76
	var too_long := _loaded(copy, bad) == null
	bad.job.remaining = 91
	bad.job.pre_upgrade = true
	_check(too_long and _loaded(copy, bad) == null, "新批最多75步，带旧标记也不得超过90步")
	var final_world := _loaded(copy, raw)
	if not _check(final_world != null and final_world.industry.production.snapshot() == raw,
			"新批半步进度也能重开"):
		return
	var end = final_world.industry.production
	end.edit({"action": "stop"})
	for i in 74:
		end.step(final_world)
	_check(end.job.get("remaining") == 1 and end.consume(final_world, HALF - 1).is_empty()
		and end.consume(final_world, 1).get("product") == "bearing" and Recycling.total(final_world.materials) == 0
		and not end.prepare(final_world), "75步精确交付后按批停机，不重复消费")


func _saves() -> void:
	var w := _world()
	var line: Variant = w.industry
	var old: Dictionary = line.snapshot()
	old.erase("bench_level")
	_check(line.restore(old, 17) and line.bench_level == 1 and not line.restore(old, 18),
		"旧行业档默认为 I，v18 起缺等级拒绝")
	var before: Dictionary = line.snapshot()
	var valid := true
	for level in [true, false, 0, 3, 1.5, "2", null]:
		valid = valid and not line.restore(old.merged({"bench_level": level}), 18) and line.snapshot() == before
	_check(valid, "拒绝非法等级且不改原行业状态")
	var forged := old.merged({"bench_level": 2})
	_check(not line.restore(forged, 17) and not line.restore(forged.merged({"discovered": {}, "products": {}}, true), 18),
		"旧格式不能夹带 II，未发现套件不能凭空建造")
	var fixed := true
	for grade in 5:
		w = _world()
		line = w.industry
		var key := "factory_kit/%d" % grade
		line.products = {key: 1}
		fixed = fixed and line.upgrade_workbench(w, _quote(w, key)).ok and line.products.is_empty() \
			and line.bench_level == 2 and line.view(w, {}).next_bench_ticks == 75
	_check(fixed, "五种品质均准确消耗，建筑等级及新批时长固定")


func _init() -> void:
	SaveManager.use_test_directory()
	var w := _world()
	if _check(w.industry.has_method("workbench_quote") and w.industry.has_method("upgrade_workbench"),
			"制造台支持只读报价和原子改装"):
		_proof()
		_batch()
		_saves()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
