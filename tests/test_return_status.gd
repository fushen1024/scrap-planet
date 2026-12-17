extends SceneTree

const Report := preload("res://systems/progress/offline_report.gd")
const Policy := preload("res://systems/progress/offline_policy.gd")
const Status := preload("res://systems/progress/return_status.gd")
var passed := 0
var failed := 0


func _check(label: String, valid: bool) -> void:
	if valid:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _fresh(index := 0) -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(index, 38157))
	return sim


func _rows(sim: Simulation) -> Array:
	return sim.query({"kind": &"return_status"}).rows


func _settle(sim: Simulation, cancel := false) -> Dictionary:
	var report := Report.new()
	report.begin(sim, Policy.plan(10, 11, sim.state.tick))
	var slice := sim._advance_automation(sim.state.tick, sim.state.tick + 30)
	if not slice.ok:
		return {"error": true}
	report.record(slice.events)
	if cancel:
		report.cancel()
	return report.finish(sim)


func _production() -> void:
	var sim := _fresh()
	var w := sim.state
	var clear := _settle(sim)
	_check("静置无负载，不多出待处理或潜航字段", clear.get("credited_seconds") == 1
		and not clear.has("blockers") and not clear.has("deep_skimmer"))
	w.add_materials({"metal": 2, "plastic": 1})
	w.industry.manufacture(w, {"amounts": [2, 1, 0]})
	var factory := w.industry.production
	factory.edit({"action": "save"})
	factory.edit({"action": "start", "id": "plan_1", "rev": 1})
	var note := _settle(sim)
	_check("缺料报告定位到自动制造并可直接行动", note.get("blockers") == [
		{"place": "自动制造", "reason": "原料不足", "action": "按图纸补料"}])
	var before := sim.snapshot()
	var rows := _rows(sim)
	rows[0].reason = "改动副本"
	_check("读取和改写提示不改变世界、报告或下一次查询", sim.snapshot() == before
		and note.blockers == _rows(sim) and note.blockers != rows)
	w.add_materials({"metal": 2, "plastic": 1})
	_check("末步补足原料不沿用旧调度的缺料提示", factory.status == "等待原料" and _rows(sim).is_empty())
	w.industry.products = {"bearing/0": 30}
	_check("满仓提示在重新调度前也准确", _rows(sim)[0].reason == "成品仓满")
	factory.edit({"action": "stop"})
	_check("主动停机不催促出售", _rows(sim).is_empty())
	_check("取消后不泄露候选的待处理清单", _settle(sim, true).is_empty())


func _power() -> void:
	var sim := _fresh()
	var w := sim.state
	w.power.set_enabled(w, {"source_id": "starter", "enabled": false})
	_check("没有待加工任务时关闭电源不报故障", not _settle(sim).has("blockers"))
	var f: Dictionary = w.facilities.values()[0]
	f.input = {"crushed_can": 1}
	var note := _settle(sim)
	_check("实际工单遇到停电有明确操作提示", note.get("blockers") == [
		{"place": "全球电网", "reason": "停电", "action": "检查发电机"}] and f.job.remaining == 60)
	w.power.set_enabled(w, {"source_id": "starter", "enabled": true})
	var resumed := _settle(sim)
	_check("任务恢复立即清除旧提示，库存没有提前进账", not resumed.has("blockers")
		and f.job.remaining < 60 and resumed.material_delta.is_empty())


func _regional() -> void:
	var sim := _fresh()
	var base := _fresh(1).state
	var w := sim.state
	var wet := w.water.station
	wet.input = {"wet_wreck": 1}
	wet.output = {"metal": 28, "plastic": 7}
	var f: Dictionary = w.facilities.values()[0]
	f.input = {"crushed_can": 2}
	f.output = {"metal": 35}
	var note := _settle(sim)
	_check("按下批实际空间识别未达36格的两处堵塞", note.blockers.size() == 2
		and note.blockers[0].place == "西岸水域站" and note.blockers[1].place == "1区处理场")
	var to: Dictionary = base.facilities.values()[0]
	to.input = {"crushed_can": to.input_limit}
	var trucks := [{"source": 1, "target": 2, "units": 4, "blocked": true}]
	var rows := Status.collect(w, {"2": base}, trucks)
	_check("整车交不下时标明发货地和目标区", rows.size() == 3
		and rows.back().place == "1区货车" and rows.back().action == "疏通2区入料")
	to.input.crushed_can -= 4
	_check("末步正好腾够一车，不能误报堵车", Status.collect(w, {"2": base}, trucks) == note.blockers)
	to.input.crushed_can += 4
	trucks[0].blocked = false
	_check("还在途的货车无需干预", Status.collect(w, {"2": base}, trucks) == note.blockers)
	to.blocked = true
	_check("异区处理场也能定位", Status.collect(w, {"2": base}, []).back().place == "2区处理场")


func _init() -> void:
	_production()
	_power()
	_regional()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == 15 else 1)
