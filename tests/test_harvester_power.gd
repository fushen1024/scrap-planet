extends SceneTree

## 真实种群、机组与收获的授权入口；另用独立收据夹具核对重复、手动与错型过滤。
const Report := preload("res://systems/progress/offline_report.gd")
const Policy := preload("res://systems/progress/offline_policy.gd")
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const START := 1700000000
const EXPECTED := 23
var passed := 0
var failed := 0
var sim := Simulation.new()


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	sim.setup(ConfigLoader.load_level_config(0, 38157))
	_filter()
	_loads()
	if _setup():
		_dispatch()
		_settle()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if not failed and passed == EXPECTED else 1)


func _filter() -> void:
	var report := Report.new()
	report.begin(sim, Policy.plan(START, START + 1, 0))
	var payload := {"species": "fiber_grass", "quantity": 1, "level_id": 1, "automatic": true,
		"materials": {"plant_fiber": 1}}
	var receipt := {"type": &"fiber_harvested", "tick": 1, "payload": payload}
	var wrong := []
	for change in [{"automatic": false}, {"automatic": 1}, {"quantity": true}, {"level_id": 21},
			{"species": "starflower"}, {"materials": {"plant_fiber": true}}, {"materials": {}}]:
		wrong.append(receipt.merged({"payload": payload.merged(change, true), "tick": 2}, true))
	var east := receipt.merged({"payload": payload.merged({"level_id": 2}, true)}, true)
	var events := [receipt, receipt, east] + wrong
	report.record(events)
	report.record(events)
	sim.advance_to(30)
	var r := report.finish(sim)
	_check("同一机器同一步只记一次，双区可并列，排除手动、错型与重叠片",
		r.get("harvested") == 2 and r.material_delta.is_empty() and report.finish(sim).is_empty())


func _loads() -> void:
	var w := sim.state
	if not _check("普通线和采纤线可分别核对", w.power.view(w).get("harvester_lines") == 0):
		return
	w.tick += 1
	var before := w.power.snapshot()
	var valid := true
	for n in [false, true, -1, 1, 20, 21, 0.0, INF, "0", null]:
		var result: Dictionary = w.power.step(w, 1, n)
		valid = valid and not result.ok and result.code == &"invalid_load" and result.work_units == 0
	_check("未登记的机器与伪负载不占用调度步", valid and w.power.snapshot() == before)
	_check("普通线仍限 22，不得借新增额度接入第 23 条", not w.power.step(w, 23).ok
		and w.power.step(w, 22).demand == 528 and w.power.view(w).harvester_lines == 0)


func _submit(kind: String, data: Dictionary) -> bool:
	return sim.submit({"type": kind, "payload": data}).ok


func _bank(id: int) -> bool:
	if id > 1 and not sim.load_level(ConfigLoader.load_level_config(id - 1, 38157)).ok:
		return false
	for key in sim.state.wastes.keys():
		while sim.state.has_waste(key):
			sim.state.take_one_waste(key)
	sim.advance_to(sim.state.tick + 1)
	for pair in [["fiber_grass", 11], ["starflower", 4], ["meadow_butterfly", 4]]:
		var payload := {"world_seed": 38157, "level_id": id, "species": pair[0], "quantity": pair[1]}
		if not _submit("buy_specimen", payload) or not _submit("introduce_species", payload):
			return false
	var board := sim.query({"kind": "harvesters"})
	return _submit("install_harvester", board.quotes.get("precision_rotor/4", {}))


## 只预置清场条件、币和工料，许可、投种、装机和电网均走真实命令。
func _setup() -> bool:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, 38157))
	# Explicit historical entitlement for the isolated two-bank power fixture.
	var old := sim.snapshot()
	old.schema_version = 41
	old.unlocked_level = 2
	old.erase("visited")
	old.erase("waypoints")
	old.water.erase("diving")
	if not sim.restore(old).ok:
		_check("历史两岸交通样本可按原协议载入",false)
		return false
	sim.state.industry.coins = 900
	sim.state.industry.products = {"precision_rotor/4": 2}
	sim.state.industry.discovered = {"precision_rotor": true}
	sim.state.add_materials({"metal": 7, "plastic": 4})
	var quote := sim.query({"kind": "merchant_buy_quote", "merchant_id": "growers_guild", "id": "riparian_harvester"})
	if not _check("正式购买许可并在两岸各安装一台", _submit("merchant_buy", quote) and _bank(1) and _bank(2)):
		return false
	var power := {"world_seed": 38157, "level_id": 2, "kind": "solar"}
	if not _check("仅建一站，关闭基站与太阳能", _submit("power_install", power)
			and _submit("set_power", {"source_id": "starter", "enabled": false})
			and _submit("set_power", {"source_id": "region_02", "enabled": false})):
		return false
	sim.advance_to(sim.state.tick + 1)
	var view := sim.query({"kind": "power"})
	_check("真实装机待命不吃电", view.lines == 0 and view.harvester_lines == 0 and view.demand == 0)
	_manual()
	for id in [2, 1]:
		if id == 1 and not sim.load_level(ConfigLoader.load_level_config(0, 38157)).ok:
			return false
		if not _submit("set_harvester", {"world_seed": 38157, "level_id": id, "enabled": true, "keep": 6, "quota": 3}):
			return false
	return true


func _manual() -> void:
	var model := Simulation.new()
	if not model.restore(sim.snapshot()).ok:
		_check("回读待命机组", false)
		return
	var report := Report.new()
	var base := model.state.tick
	report.begin(model, Policy.plan(START, START + 1, base))
	model.advance_to(base + 1)
	var paid := model.submit({"type": "harvest_fiber", "payload": {"species": "fiber_grass",
		"quantity": 1, "level_id": model.state.level_id, "world_seed": 38157}})
	report.record(paid.events)
	model.advance_to(base + 30)
	var r := report.finish(model)
	_check("真实手采只改变库存，不能冒充自动收获", paid.ok and r.harvested == 0
		and r.material_delta == {"plant_fiber": 1})


func _dispatch() -> void:
	var probe := Simulation.new()
	if not _check("独立电网断言从真实双岸存档准备", probe.restore(sim.snapshot()).ok):
		return
	var w := probe.state
	w.tick += 1
	var before := w.power.snapshot()
	if not _check("本步仅两台已准备，拒少报、多报及超限普通线", w.ecology.advance(w, {}) and w.harvesters.prepare(w) == 2
			and not w.power.step(w, 0).ok and not w.power.step(w, 1, 1).ok and not w.power.step(w, 22, 3).ok
			and not w.power.step(w, 23, 2).ok and w.power.snapshot() == before):
		return
	var stranger := preload("res://core/power_system.gd").new()
	_check("同一准备清单不能交给另一电网重复调度", not stranger.step(w, 0, 2).ok)
	_check("带已准备任务不能绕过调度空跳", not w.power.advance_idle(w, w.tick - 1) and w.power.snapshot() == before)
	var max_load := w.power.step(w, 22, 2)
	_check("22 普通线加两台有效机器只调度一次", max_load.ok and max_load.lines == 24
		and max_load.harvester_lines == 2 and max_load.demand == 576 and not w.power.step(w, 22, 2).ok)
	var grid: Variant = w.power
	max_load.work_units = 1000000
	_check("已调度的零供电凭据不受返回值篡改，步号、台数和工作量严格核对",
		grid.has_method("harvester_grant") and grid.harvester_grant(w.tick, 2, 0)
		and not grid.harvester_grant(w.tick - 1, 2, 0) and not grid.harvester_grant(w.tick, 1, 0)
		and not grid.harvester_grant(w.tick, 2, false) and not grid.harvester_grant(w.tick, 2, 1000000))


func _settle() -> void:
	if not _check("双岸启用，另启动一条真实制造线", _submit("manufacture", {"amounts": [2, 1, 0]})
			and _submit("blueprint", {"action": "save"})
			and _submit("blueprint", {"action": "start", "id": "plan_1", "rev": 1})):
		return
	sim.advance_to(sim.state.tick + 1)
	var initial := sim.snapshot()
	sim.advance_to(sim.state.tick + 10)
	var view := sim.query({"kind": "power"})
	var dark := sim.snapshot()
	_check("两岸和制造一起停电，时钟走但无免费工作量", view.demand == 72 and view.harvester_lines == 2
		and view.efficiency == 0 and dark.harvesters == initial.harvesters and dark.production.job == initial.production.job)
	if not _check("恢复 24 点太阳能，采纤与制造共用同一电网", _submit("set_power",
			{"source_id": "region_02", "enabled": true}) and sim.query({"kind": "power"}).supply == 24):
		return
	sim.advance_to(sim.state.tick + 1)
	view = sim.query({"kind": "power"})
	var before := sim.snapshot()
	var active: bool = view.lines == 3 and view.demand == 72 and is_equal_approx(view.efficiency, 1.0 / 3.0)
	if not _check("三线首步皆精确保留三分之一进度", active and before.production.job.work_credit == 333333
			and before.harvesters.sites["1"].job.get("work_credit") == 333333
			and before.harvesters.sites["2"].job.get("work_credit") == 333333):
		return
	var online := Simulation.new()
	var until := sim.state.tick + 2100
	if not _check("真实在制余数可存盘，不得空跳采纤", sim._automation_idle_until(until) == sim.state.tick
			and SaveManager.save(sim) and online.restore(before).ok):
		return
	var events := online.advance_to(until)
	var harvested := events.filter(func(e): return e.type == &"fiber_harvested")
	_check("制造先完工，两岸同一步各收一次", harvested.size() == 2 and harvested[0].tick == harvested[1].tick
		and harvested[0].payload.level_id != harvested[1].payload.level_id and harvested[0].payload.automatic)
	var job := Settlement.new()
	var row := job.begin(1, START + 70)
	for i in 500:
		if row.phase != &"running":
			break
		row = job.pump()
	if not _check("离线 70 秒只统计两次自动收获与一次真实制造", row.phase == &"done" and row.report.harvested == 2
			and row.report.produced == 1 and row.report.coin_delta == 0
			and row.report.material_delta == {"metal": -2, "plastic": -1, "plant_fiber": 2}):
		return
	var after: Dictionary = row.simulation.snapshot()
	var expected := online.snapshot()
	var same: bool = sim.snapshot() == before and after.tick == until
	for key in ["power", "production", "harvesters", "ecology", "materials", "industry", "planet", "journal", "harvester_license"]:
		same = same and after[key] == expected[key]
	_check("线上与离线电网、双岸、制造、库存和历史逐项相同，原候选不串写", same)
	var again := Settlement.new().begin(1, START + 70)
	_check("同一墙钟重开无重复收获、无报告", again.phase == &"done" and again.report.is_empty()
		and again.simulation.snapshot() == after)
