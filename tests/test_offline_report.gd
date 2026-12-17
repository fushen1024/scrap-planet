extends SceneTree

## G11 / 07.1：报告只核算，不授予任何收益；电网快进必须等价于同样步数的零负载。
const Policy := preload("res://systems/progress/offline_policy.gd")
const History := preload("res://tests/test_planet_integration.gd")
const PATH := "res://systems/progress/offline_report.gd"
var report_script: Variant
var passed := 0
var failed := 0


func _check(ok: bool, label: String) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _new() -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	return sim


func _fuel(w: WorldState) -> bool:
	w.add_materials({"metal": 3, "plastic": 2, "organic": 2})
	var req := {"world_seed": w.world_seed, "level_id": w.level_id, "kind": "biomass"}
	return w.power.install(w, req).ok and w.power.set_enabled(w, {"source_id": "starter", "enabled": false}).ok


func _idle() -> void:
	var w := _new().state
	var power: Variant = w.power
	var before := w.power.snapshot()
	w.tick = 120
	_check(not power.advance_idle(w, 1) and before == power.snapshot()
		and power.advance_idle(w, 0) and power.snapshot().grid.last_tick == 120,
		"初始电网仅从 0 开始快进，无历史调度也能同步到绝对步")
	before = power.snapshot()
	var valid: bool = not power.advance_idle(w, 120)
	w.tick = 121
	for bad in [119, 122, 120.0, null, false, "120", -1, 2147483648]:
		valid = valid and not power.advance_idle(w, bad)
	w.tick = 2147483648
	_check(valid and not power.advance_idle(w, 120) and power.snapshot() == before,
		"相同、倒退、断档、伪类型和越界步号全部拒绝")
	w.tick = 121
	w.materials = {"organic": -1}
	_check(not power.advance_idle(w, 120) and power.snapshot() == before, "非法燃料不推进步号")
	w.materials.clear()
	w.facilities.values()[0].job = {"remaining": 1}
	_check(not power.advance_idle(w, 120), "普通场在制不能跳过")
	w.facilities.values()[0].job = {}
	w.water.station.job = {"remaining": 1}
	_check(not power.advance_idle(w, 120) and power.snapshot() == before, "水站在制也不跳过")
	w.water.station.job = {}
	_check(power.advance_idle(w, 120) and not power.step(w, 1).ok, "闲置快进不返回工作量，同一步不再供电")
	var slow := _new().state
	var fast := _new().state
	for state in [slow, fast]:
		if not _fuel(state):
			_check(false, "安装生物质机组")
			return
		state.tick = 1
		state.power.step(state, 3)
	var grid: Dictionary = fast.power.snapshot().grid
	_check(grid.fuel.get("region_01") == 299 and grid.remainder == 2 and grid.divisor == 3,
		"低供电首步真实扣料，保留付费炉时与三分之二工作单位")
	power = fast.power
	fast.tick = 5001
	var jumped: bool = power.advance_idle(fast, 1)
	for i in 5000:
		slow.tick += 1
		slow.power.step(slow, 0)
	_check(jumped and fast.power.snapshot() == slow.power.snapshot() and fast.materials == slow.materials
		and fast.power.view(fast) == slow.power.view(slow), "快进与逐步空转五千步的存档、视图及库存相同")
	fast.tick += 1
	slow.tick += 1
	_check(fast.power.step(fast, 3) == slow.power.step(slow, 3) and fast.power.snapshot() == slow.power.snapshot(),
		"重启供电后发电量、燃料库存与分数完全相同")


func _factory() -> void:
	var w := _new().state
	var p: Variant = w.industry.production
	_check(p.can_idle_skip(w), "未启用产线可跳过")
	w.add_materials({"metal": 2, "plastic": 1})
	w.industry.manufacture(w, {"amounts": [2, 1, 0]})
	p.edit({"action": "save"})
	p.edit({"action": "start", "id": "plan_1", "rev": 1})
	_check(not p.can_idle_skip(w) and not p.prepare(w) and p.can_idle_skip(w),
		"无料时先让正式步骤更新状态，稳定等待才可跳过")
	var before := w.to_save()
	var stable := true
	for i in 100:
		stable = stable and p.can_idle_skip(w)
	_check(stable and before == w.to_save() and p.status == "等待原料", "一百次资格查询不改随机序列、队列及状态")
	w.add_materials({"metal": 2, "plastic": 1})
	_check(not p.can_idle_skip(w), "补料使下一批可启动，须恢复逐步处理")
	w.industry.products = {"bearing/0": 30}
	_check(not p.can_idle_skip(w) and not p.prepare(w) and p.can_idle_skip(w)
		and p.status == "成品仓满", "仓满状态必须先刷新后稳定")
	_check(w.industry.trade(w, {"action": "sell", "id": "bearing/0"}).ok and not p.can_idle_skip(w)
		and p.prepare(w), "出售腾出仓位后立刻失去快进资格")
	p.edit({"action": "stop"})
	w.tick = 150
	var power: Variant = w.power
	_check(not p.can_idle_skip(w) and not power.advance_idle(w, 0) and p.job.remaining == 90,
		"即使请求本批后停机，也不能越过在制任务")


func _windows() -> void:
	var sim := _new()
	var blank = report_script.new()
	_check(blank.finish(sim).is_empty(), "未开始不能得到报告")
	var no_credit := true
	for plan in [Policy.plan(null, 100, 0), Policy.plan(100, 100, 0), Policy.plan(101, 100, 0),
			Policy.plan(100, 101, 9), {"ok": true, "credited_seconds": 99}]:
		var probe = report_script.new()
		probe.begin(sim, plan)
		no_credit = no_credit and probe.finish(sim).is_empty()
	_check(no_credit, "初始化、零秒、回拨、错步及不完整窗口都不报收益")
	var plan := Policy.plan(10, 11, 0)
	var partial = report_script.new()
	partial.begin(sim, plan)
	sim.advance_to(29)
	_check(partial.finish(sim).is_empty(), "未完成计划时不出报告")
	sim = _new()
	var canceled = report_script.new()
	var other = report_script.new()
	canceled.begin(sim, plan)
	other.begin(sim, plan)
	canceled.cancel()
	sim.advance_to(30)
	var clone := _new()
	clone.advance_to(30)
	_check(canceled.finish(sim).is_empty() and other.finish(clone).is_empty() and partial.finish(sim).is_empty(),
		"取消、已结束或非同一候选都不出报告")
	sim = _new()
	plan = Policy.plan(1, 50001, 0)
	var idle = report_script.new()
	idle.begin(sim, plan)
	var skipped := sim._advance_idle(0, plan.target_tick)
	var report: Dictionary = idle.finish(sim)
	_check(skipped.ok and report.get("capped") == true and report.elapsed_seconds == 50000 and report.credited_seconds == 43200
		and report.sold == 0 and report.coin_delta == 0 and report.material_delta == {}, "按十二小时封顶，空转不创造收益")


func _depot(sim: Simulation) -> bool:
	var w := sim.state
	w.add_materials({"metal": 3, "plastic": 2})
	w.industry.coins = 100
	return w.logistics.build(w, sim.map, Vector2(4.5, 28.5)) == &"" \
		and w.logistics.connect_depot(w, sim.map, w.logistics.quote(w, sim.map, 0)) == &""


func _report() -> void:
	var sim := _new()
	var w := sim.state
	var p := w.industry.production
	w.add_materials({"metal": 4, "plastic": 2})
	if not _check(_depot(sim) and _fuel(w) and w.industry.manufacture(w, {"amounts": [2, 1, 0]}).ok
			and p.edit({"action": "save"}) == &"" and p.edit({"action": "start", "id": "plan_1", "rev": 1}) == &""
			and sim.submit({"type": "set_auto_sale", "payload": {"world_seed": w.world_seed,
			"id": "organic", "priority": "growers_guild", "keep": 0, "min_price": 1, "enabled": true}}).ok,
			"连接物流、启用生物质机组，采样制造并设置自动售卖"):
		return
	w.facilities.values()[0].input = {"crushed_can": 1}
	var note = report_script.new()
	var window := Policy.plan(10, 15, 0)
	note.begin(sim, window)
	window.credited_seconds = 500
	var grade := ""
	for i in 5:
		var events: Array = sim._advance_automation(w.tick, w.tick + 30).events
		for event in events:
			if event.type == &"auto_finished":
				grade = "bearing/%d" % event.payload.grade
		note.record(events)
		events.clear()
	var before := sim.snapshot()
	var summary: Dictionary = note.finish(sim)
	if not _check(summary.get("credited_seconds") == 5 and not summary.capped and summary.processed == 1
			and summary.shipped == 1 and summary.local_deliveries == 1 and summary.remote_deliveries == 0
			and summary.produced == 1, "复用五个真实事件片，按回收批、到货和自动成品分开计数"):
		print(summary)
		return
	_check(summary.sold == 1 and summary.sold_value == 3 and summary.coin_delta == 3,
		"自动售出件数、实际收款和钱包净变化一致")
	_check(summary.material_delta == {"metal": -1, "plastic": -1, "organic": -2}
		and not grade.is_empty() and summary.product_delta == {grade: 1}, "净库存包含真实到货、原料扣除、耗燃料及销售，成品保留品质")
	summary.material_delta.organic = 99
	_check(note.finish(sim).is_empty() and sim.snapshot() == before, "报告只读、不能重复领取或反向污染世界")
	sim = _new()
	if not _check(History.legacy_fixture_access(sim, 2) and sim.load_level(ConfigLoader.load_level_config(1)).ok
			and sim.load_level(ConfigLoader.load_level_config(0)).ok and _depot(sim)
			and sim.submit({"type": "freight", "payload": {"target": 2}}).ok, "实际开通首区至第二区货运"):
		return
	sim.state.facilities.values()[0].input = {"crushed_can": 1}
	var trip = report_script.new()
	trip.begin(sim, Policy.plan(1, 4, sim.state.tick))
	for i in 3:
		trip.record(sim._advance_automation(sim.state.tick, sim.state.tick + 30).events)
	summary = trip.finish(sim)
	_check(summary.get("shipped") == 1 and summary.remote_deliveries == 1 and summary.local_deliveries == 0
		and summary.processed == 0 and summary.material_delta == {}, "跨区发车不算送达，不将货车交废等同原料入库")
	## 免费车来自上述真实旅程。混合视图另加分拣到箱与入库计数，不伪装成新的实走。
	var model := preload("res://scenes/game/offline_report_panel.gd").new()
	model.show_report(summary)
	var free_visible := model._shipment() == "总库入账 0 趟" and model._caption().contains("到普通场1")
	var mixed := summary.merged({"sorted_deliveries": 1, "local_deliveries": 2, "shipped": 3}, true)
	model.show_report(mixed)
	var mixed_visible := model._shipment() == "总库入账 2 趟" \
		and model._caption().contains("到普通场1") and model._caption().contains("到箱1待领")
	var sparse := {"credited_seconds": 3, "capped": false, "shipped": 3, "sorted_deliveries": 1,
		"material_delta": {}, "product_delta": {}}
	model.show_report(sparse)
	_check(free_visible and mixed_visible and model._shipment() == "到货 3 趟",
		"免费车抵场、分拣到箱与实际入总库分别显示；未知明细只标到货")
	model.show_report(mixed.merged({"capped": true, "credited_seconds": 43200,
		"remote_deliveries": 25920000, "sorted_deliveries": 7776000}, true))
	var face: FontFile = preload("res://assets/fonts/fusion-pixel-12px-zh_hans.ttf")
	var caption: String = model._caption()
	_check(caption.contains("封顶12:00:00") and caption.contains("到普通场25920000")
		and caption.contains("到箱7776000待领") and face.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x <= 282,
		"最宽混合计数仍在窄面板原概览行内")


func _slices() -> void:
	var sim := _new()
	var w := sim.state
	w.add_materials({"metal": 15})
	var rule := {"world_seed": w.world_seed, "id": "metal", "priority": "salvage_union",
		"keep": 0, "min_price": 1, "enabled": true}
	if not _check(sim.submit({"type": "set_auto_sale", "payload": rule}).ok
			and sim._automation_idle_until(300) == 150, "闲置不能跨过自动交易边界"):
		return
	var note = report_script.new()
	note.begin(sim, Policy.plan(1, 6, 0))
	var first := sim._advance_idle(0, 150)
	if not _check(first.ok and first.events.size() == 2 and w.material_count("metal") == 0,
			"首选需求用尽，同一步的次选商会也实际成交"):
		return
	var both: Array = first.events
	# 误混入的手动交易、制造、窗口外事件和旧片都不属于本次自动化统计。
	var manual: Dictionary = first.events[0].duplicate(true)
	manual.payload.erase("automatic")
	both.append(manual)
	both.append({"type": &"manufactured", "tick": 150, "payload": {"product": "bearing", "grade": 1}})
	both.append(first.events[0].merged({"tick": 151}, true))
	note.record(both)
	note.record(both)
	var report: Dictionary = note.finish(sim)
	_check(report.get("sold") == 15 and report.product_delta.is_empty() and report.produced == 0
		and report.material_delta == {"metal": -15} and report.sold_value == w.industry.coins
		and report.coin_delta == report.sold_value, "同一步多笔全计；旧片、手动事件和未来事件不重复累计")


func _init() -> void:
	SaveManager.use_test_directory()
	var w := _new().state
	if _check(w.power.has_method("advance_idle"), "电网可接受经核验的闲置时段"):
		_idle()
	if _check(w.industry.production.has_method("can_idle_skip"), "制造产线有纯只读资格检查"):
		_factory()
	if _check(ResourceLoader.exists(PATH), "离线报告可用"):
		report_script = load(PATH)
		_windows()
		_report()
		_slices()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
