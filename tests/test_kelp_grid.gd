extends SceneTree

## 05.3 / 06.2 只检验共享电网：独立库存夹具、真生产预留、真实扣料入口。
const Grid := preload("res://core/power_grid.gd")
const Rules := preload("res://data/power_rules.gd")
const KELP := "kelp_biomass"
const DRY := {"id": "region_01", "kind": "biomass", "output": 48, "terrain_permille": 1000, "fuel_ticks": 300}
const WET := {"id": "region_01", "kind": "biomass", "output": 48, "terrain_permille": 1000,
	"fuel_ticks": 300, "fuel_id": KELP}
var passed := 0
var failed := 0


class RecordingWorld extends WorldState:
	var bills := []
	var allow := true

	func spend_materials(cost: Dictionary) -> bool:
		bills.append(cost.duplicate())
		return allow and super.spend_materials(cost)


func _check(ok: bool, label: String) -> bool:
	print("  [PASS] " if ok else "  [FAIL] ", label)
	if ok:
		passed += 1
	else:
		failed += 1
	return ok


func _next(g, w: WorldState, machines: Array, demand := 48, passive := 0) -> Dictionary:
	w.tick += 1
	return g.step(w, demand, passive, machines)


func _init() -> void:
	var g = Grid.new()
	var w := RecordingWorld.new()
	w.add_materials({KELP: 1, "organic": 2})
	var grant := _next(g, w, [WET])
	if _check(grant.ok and grant.get("fuel_cost") == {KELP: 1} and grant.fuel_spent == 1
			and grant.supply == 48 and w.materials == {"organic": 2} and w.bills == [{KELP: 1}],
			"海藻模式只扣一份藻，耗尽删键，不碰有机"):
		_switch(g, w)
		_mixed()
		_transaction()
		_idle()
		_storage()
		_invalid()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))


func _switch(g, w: RecordingWorld) -> void:
	var saved: Dictionary = g.snapshot()
	_check(Rules.TYPES.biomass.fuel_ticks == 300 and saved.fuel == {"region_01": 299}
		and saved.get("kelp_paid") == {"region_01": true} and g.has_paid_kelp()
		and g.active_fuel_id("region_01") == KELP, "第一步计入三百步，只存余下二百九十九步和藻标识")
	var paused := _next(g, w, [DRY.merged({"terrain_permille": 0}, true)])
	var covered := _next(g, w, [DRY], 48, 48)
	var idle := _next(g, w, [DRY], 0)
	_check(paused.supply == 0 and covered.fuel_spent == 0 and idle.fuel_cost.is_empty()
		and g.snapshot().fuel == saved.fuel and g.active_fuel_id("region_01") == KELP,
		"改回有机、停炉、被动够和零负载均不吞掉旧藻炉时")
	var copy = Grid.new()
	if not _check(copy.restore(JSON.parse_string(JSON.stringify(g.snapshot())), w.tick, [DRY])
			and copy.snapshot() == g.snapshot(), "切料后存取仍区分已付藻和下一份有机"):
		return
	var good := true
	for i in 299:
		var step := _next(copy, w, [DRY])
		good = good and step.supply == 48 and step.fuel_cost.is_empty()
	_check(good and w.bills.size() == 1 and not copy.has_paid_kelp() and not copy.snapshot().has("kelp_paid")
		and copy.snapshot().fuel.is_empty() and copy.active_fuel_id("region_01") == "",
		"计满三百步才清除标记，最后一步不重新启炉")
	var charge := _next(copy, w, [DRY])
	_check(charge.fuel_cost == {"organic": 1} and copy.active_fuel_id("region_01") == "organic"
		and not copy.snapshot().has("kelp_paid") and copy.snapshot().size() == 4,
		"下一次缺口才付有机，保持旧快照格式")
	var swapped := _next(copy, w, [WET])
	_check(swapped.fuel_spent == 0 and copy.active_fuel_id("region_01") == "organic"
		and copy.snapshot().fuel == {"region_01": 298}, "有机改海藻也用完上一炉，不凭空换燃料")


func _mixed() -> void:
	var w := RecordingWorld.new()
	var g = Grid.new()
	var b := DRY.merged({"id": "region_02"}, true)
	w.add_materials({"organic": 2})
	var free := _next(g, w, [WET])
	_check(free.work_units == 0 and free.fuel_starved and w.bills.is_empty(),
		"单机没藻绝不自动烧有机")
	var found := _next(g, w, [b, WET])
	_check(found.work_units == 1000000 and not found.fuel_starved and found.fuel_cost == {"organic": 1}
		and g.snapshot().fuel == {"region_02": 299}, "缺藻机不挡下一台有机机组，补足不显示缺料")
	w.add_materials({KELP: 1})
	var paid := _next(g, w, [WET, b])
	_check(paid.fuel_cost.is_empty() and g.snapshot().fuel == {"region_02": 298} and w.material_count(KELP) == 1,
		"旧炉优先于编号更早的新机")


func _transaction() -> void:
	var w := RecordingWorld.new()
	var g := Grid.new()
	var pair := {KELP: 1, "organic": 1}
	var sources := [DRY.merged({"id": "d"}, true), WET.merged({"id": "b"}, true),
		DRY.merged({"id": "c"}, true), WET.merged({"id": "a"}, true)]
	w.add_materials({KELP: 2, "organic": 2})
	w.industry.production.job = {"cost": pair.duplicate()}
	var state := g.snapshot()
	w.allow = false
	var refused := _next(g, w, sources, 192)
	_check(not refused.ok and w.bills == [pair] and w.materials == {KELP: 2, "organic": 2}
		and g.snapshot() == state, "两原料合并一次扣款，失败不动库存、炉时、余数与时钟")
	w.allow = true
	var half := g.step(w, 192, 0, sources)
	_check(half.ok and half.supply == 96 and half.work_units == 500000 and half.fuel_starved
		and half.fuel_spent == 2 and half.fuel_cost == pair and w.materials == pair and w.bills == [pair, pair],
		"同一步可重试，各自只用预留外的一份，库存不足按实际功率降速")
	_check(g.snapshot().fuel == {"a": 299, "c": 299} and g.snapshot().kelp_paid == {"a": true}
		and g.active_fuel_id("c") == "organic" and g.active_fuel_id("b") == "",
		"四机共抢时按稳定机位号分配，缺藻的第二机不影响第三机")
	state = g.snapshot()
	half.fuel_cost.clear()
	_check(not g.step(w, 192, 0, sources).ok and g.snapshot() == state and w.materials == pair
		and w.bills.size() == 2, "结果副本可改，重复步不二次扣费")
	var wait := _next(g, w, sources, 192)
	_check(wait.fuel_starved and wait.fuel_spent == 0 and wait.fuel_cost.is_empty() and w.materials == pair
		and w.bills.size() == 2, "预留未解除时仅已付两台供电，不对空账发起扣料")
	w.industry.production.job.clear()
	var full := _next(g, w, sources, 192)
	_check(full.work_units == Grid.WORK_SCALE and not full.fuel_starved and full.fuel_cost == pair
		and w.bills.size() == 3 and w.materials == {"organic": 0} and g.snapshot().kelp_paid == {"a": true, "b": true},
		"放开双预留后另两台才补缺，两台藻炉各有独立余时")
	var off := WET.merged({"terrain_permille": 0}, true)
	var fresh := Grid.new()
	var one := RecordingWorld.new()
	one.add_materials({KELP: 3})
	var none := _next(fresh, one, [off])
	var solar := {"id": "sun", "kind": "solar", "output": 24, "terrain_permille": 1000}
	var enough := _next(fresh, one, [WET, solar], 48, 24)
	var zero := _next(fresh, one, [WET], 0)
	_check(none.supply == 0 and enough.supply == 48 and zero.fuel_cost.is_empty() and one.bills.is_empty()
		and not fresh.has_paid_kelp() and one.material_count(KELP) == 3,
		"新装炉关闭、基地加被动足额或当前无需求均不烧第一份藻")
	var green := WET.merged({"terrain_permille": 1250}, true)
	var both := _next(fresh, one, [green, WET.merged({"id": "region_02"}, true)], 108)
	_check(both.supply == 108 and both.fuel_cost == {KELP: 2} and both.fuel_spent == 2
		and one.bills == [{KELP: 2}] and one.material_count(KELP) == 1,
		"同料多机合并为一次正数扣款，地形系数仍分别提供六十和四十八功率")


func _idle() -> void:
	var g := Grid.new()
	var w := RecordingWorld.new()
	w.add_materials({KELP: 1, "organic": 1})
	var part := _next(g, w, [WET], 72)
	var paid := g.snapshot()
	_check(part.work_units == 666666 and paid.remainder == 2 and paid.divisor == 3
		and paid.kelp_paid == {"region_01": true}, "部分供电保留工作分数与藻炉来源")
	w.tick = 1296001
	var parked := DRY.merged({"terrain_permille": 0}, true)
	_check(not g.advance_idle(w, 1, 0, []) and g.snapshot() == paid,
		"零负载快进不能抹去悬空的已付藻炉")
	_check(g.advance_idle(w, 1, 0, [parked]) and g.snapshot() == paid.merged({"last_tick": w.tick}, true)
		and w.bills == [{KELP: 1}], "十二小时无负载快进只改步号，切料不改已付炉时")
	var again := _next(g, w, [DRY], 72)
	_check(again.work_units == 666667 and again.fuel_cost.is_empty() and g.snapshot().fuel == {"region_01": 298}
		and g.active_fuel_id("region_01") == KELP and w.material_count("organic") == 1,
		"恢复调度接续累计分数，先用原来那一炉")


func _storage() -> void:
	var g := Grid.new()
	var w := RecordingWorld.new()
	w.add_materials({KELP: 2})
	_next(g, w, [WET], 72)
	var original := g.snapshot()
	var detached := g.snapshot()
	detached.kelp_paid.clear()
	detached.fuel.clear()
	_check(original == g.snapshot() and g.has_paid_kelp(), "快照中的已付炉时和类型均为副本")
	var healthy := true
	for marker in [null, 1, true, [], {}, {"region_01": 1}, {"region_01": false}, {"region_01": "true"},
			{"region_02": true}, {&"region_01": true}, {"region_01": true, "ghost": true}]:
		var data := original.merged({"kelp_paid": marker}, true)
		healthy = healthy and not g.restore(data, 1, [WET]) and original == g.snapshot()
	_check(healthy, "拒绝空藻账、假布尔、未付标记、错误机位和非字符串 ID，旧状态不被污染")
	healthy = true
	for fuel in [{}, {"region_01": 300}, {"region_01": 0}, {"region_01": true}, {"region_01": 1.5}]:
		healthy = healthy and not g.restore(original.merged({"fuel": fuel}, true), 1, [WET]) and original == g.snapshot()
	_check(healthy and not g.restore(original.merged({"mystery": true}), 1, [WET]) and original == g.snapshot(),
		"标签必须属于真实有余时的机位，不接受整份三百步、缺项或额外字段")
	var legacy := original.duplicate(true)
	legacy.erase("kelp_paid")
	_check(g.restore(legacy, 1, [WET]) and not g.has_paid_kelp() and g.active_fuel_id("region_01") == "organic"
		and g.snapshot() == legacy, "旧式四字段余炉总按已付有机解释，不按下次选藻推断")
	_check(g.restore(original, 1, [DRY]) and g.has_paid_kelp(), "旧炉和新选择允许相异，但已付类型必须保持")
	original.kelp_paid.clear()
	_check(g.active_fuel_id("region_01") == KELP and g.active_fuel_id("region_10") == ""
		and g.active_fuel_id(null) == "", "恢复后原数据变更不改活动账，未知机位不报燃料")


func _invalid() -> void:
	var w := RecordingWorld.new()
	var g := Grid.new()
	var blank := g.snapshot()
	var valid := true
	w.add_materials({KELP: 1, "organic": 1})
	for item in ["plant_fiber", "algae", "coastal_kelp", "KELP_BIOMASS", "", null, 2, {}, &"kelp_biomass"]:
		var bad := WET.merged({"fuel_id": item}, true)
		valid = valid and not g.step(w, 24, 0, [bad]).ok
	var fake := {"id": "solar", "kind": "solar", "output": 24, "terrain_permille": 1000, "fuel_id": KELP}
	_check(valid and not g.step(w, 24, 0, [fake]).ok and not g.step(w, 24, 0, [WET.merged({"amount": 1})]).ok
		and g.snapshot() == blank and w.bills.is_empty(), "拒绝错料、错类型、被动机夹带燃料以及自报扣量")
	w.tick = 1
	valid = true
	for bad in [-1, 0.1, true, null, INF, 2147483648]:
		w.materials[KELP] = bad
		valid = valid and not g.step(w, 24, 0, [WET]).ok and not g.advance_idle(w, 0, 0, [WET])
	_check(valid and g.snapshot() == blank and w.bills.is_empty(), "非法海藻库存使逐步和快进均原地拒绝")
	w.materials[KELP] = 1
	w.industry.production.job = {"cost": {KELP: 2}}
	_check(not g.step(w, 24, 0, [WET]).ok and g.snapshot() == blank, "超额预留不能烧成负数")
	w.industry.production.job.clear()
	w.materials.make_read_only()
	_check(not g.step(w, 24, 0, [WET]).ok and g.snapshot() == blank and w.material_count(KELP) == 1
		and w.bills.is_empty(), "只读库存不扣料，不产生免费工作量")
