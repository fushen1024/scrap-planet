extends SceneTree

## 06.3 星球评估器。使用真实种子与命令；为边界测试提供已清场的隔离夹具，并非无辅助开局旅程。
const EXPECTED := 26
const FINISH := &"planet_restored"
const RULES := preload("res://data/biome_habitat_rules.gd")
const HistoryFixture := preload("res://tests/test_planet_integration.gd")
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _init() -> void:
	SaveManager.use_test_directory()
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	_check("正式世界建立星球评估器", sim.state.get("planet") != null)
	if not failed:
		_start(sim)
		_finish()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))


func _health(sim: Simulation) -> Dictionary:
	return sim.query({"kind": "planet"})


func _start(sim: Simulation) -> void:
	var before := sim.snapshot()
	var health := _health(sim)
	_check("真实面积及总量，未访地块也占完整权重", health.area == 84992 and health.total == 1335
			and health.remaining == 1335 and health.regions.size() == 21 and health.regions.west_water.area == 3072
			and health.regions.region_20.area == 4096 and not health.regions.region_20.visited)
	_check("初始未有首通；工业用地有治理义务而非草地目标", not health.complete and health.completed_tick == -1
			and health.archive.is_empty() and health.regions.region_3.goals.is_empty() and health.regions.region_3.industrial_load == 1)
	health.regions.region_1.goals.clear()
	health.archive.tick = 0
	_check("读视图不可写入目标、档案或发放奖励", _health(sim).regions.region_1.goals.fiber_grass == 6
			and _health(sim).archive.is_empty() and sim.snapshot() == before)
	var key = sim.state.wastes.keys()[0]
	sim.state.take_one_waste(key)
	_check("活动区真实垃圾数变更使旧缓存失效", _health(sim).remaining == 1334)
	var copy := Simulation.new()
	copy.setup(ConfigLoader.load_level_config(0))
	_check("同种子独立世界不共享进度", _health(copy).remaining == 1335)
	var factory := Simulation.new()
	factory.setup(ConfigLoader.load_level_config(2))
	var w := factory.state
	_check("工业区空转不虚构治理或首通，亦不触发全地图计算", w.remediation.load_for(w, w.level_id) == 1
			and w.ecology.can_idle_skip(w) and factory._automation_idle_until(900) == 900
			and factory._advance_idle(0, 900).ok and w.remediation.load_for(w, w.level_id) == 1
			and w.planet.completed_tick == -1 and w.planet._zones.is_empty())
	w = copy.state
	w.industry.discovered.factory_kit = true
	w.industry.products["factory_kit/0"] = 1
	var quote := copy.query({"kind": "workbench_quote", "kit": "factory_kit/0"})
	var cap := 12 * 3600 * Simulation.STEPS_PER_SECOND
	_check("未引种首区有 II 台但无工作，十二小时空转不虚构治理或种群", _cmd(copy, &"upgrade_workbench", quote).ok
			and w.ecology.can_idle_skip(w) and copy._automation_idle_until(cap) == cap and copy._advance_idle(0, cap).ok
			and w.ecology.view(w).industrial_load == 1 and w.ecology.plot_count() == 0 and w.planet.completed_tick == -1)
	w.materials = {"metal": 3, "plastic": 2}
	_check("增加生物质机组后的固定双负荷仍与空转采样一致", _cmd(copy, &"power_install", {
			"world_seed": w.world_seed, "level_id": 1, "kind": "biomass"}).ok and w.ecology.can_idle_skip(w)
			and w.ecology.view(w).industrial_load == 2 and copy._automation_idle_until(w.tick + 900) == w.tick + 900)
	w.ecology._active._load = 1
	_check("未引种但实际设备与上次负荷不符，必须重采样", not w.ecology.can_idle_skip(w)
			and copy._automation_idle_until(w.tick + 900) == w.tick)


func _cmd(sim: Simulation, op: StringName, body: Dictionary) -> Dictionary:
	return sim.submit({"type": op, "payload": body})


func _install(sim: Simulation) -> Dictionary:
	var quote := sim.query({"kind": "remediation_quote", "filter": "filter/0"})
	return _cmd(sim, &"install_filter", quote)


func _plant(sim: Simulation, water := false) -> bool:
	var w := sim.state
	var e := w.ecology.view(w)
	if water:
		e = e.west_water
	if not e.supported:
		return _install(sim).ok
	for row in e.rows:
		var count: int = row.goal
		if w.level_id == 20 and row.action == "release":
			count -= 1
		var payload := {"world_seed": w.world_seed, "level_id": w.level_id, "quantity": count, "species": row.species}
		if water:
			payload.zone = "west_water"
		if not _cmd(sim, &"buy_specimen", payload).ok or not _cmd(sim, &"introduce_species", payload).ok:
			return false
	return true


func _near() -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	if not HistoryFixture.legacy_fixture_access(sim, 20):
		return null
	sim.state.industry.coins = 20000
	sim.state.industry.discovered.filter = true
	sim.state.industry.products["filter/0"] = 6
	sim.state.materials = {"metal": 30, "plastic": 30, "organic": 30}
	for i in 20:
		if i and not sim.load_level(ConfigLoader.load_level_config(i)).ok:
			return null
		var w := sim.state
		for id in w.wastes.keys():
			w.take_one_waste(id)
		if not i:
			w.water.equipment = WorldState.Water.DEEP
			for id in w.water.finds:
				w.water.taken[id] = true
		if not w.ecology.advance(w, {}) or not _plant(sim) or (not i and not _plant(sim, true)):
			return null
	sim.advance_to(2699)
	return sim


func _finish() -> void:
	var sim := _near()
	_check("真实地块及水域全清，工业治理完成，但最后一只蝴蝶尚未繁殖", sim != null)
	if sim == null:
		return
	var before := _health(sim)
	_check("最后 1 株或 1 只未达标，不提前宣告", before.remaining == 0 and not before.complete
			and before.regions.region_20.populations.meadow_butterfly == 3 and before.display_basis_points < 10000
			and before.completed_tick == -1)
	_check("只差一步的种群与首达不可直接跳过", not sim.state.ecology.can_idle_skip(sim.state)
			and sim._automation_idle_until(2700) == 2699)
	var raw := sim.snapshot()
	var result := _cmd(sim, &"power_install", {"world_seed": sim.state.world_seed, "level_id": 20, "kind": "biomass"})
	_check("增设生物质机组立刻阻断未处理区的繁殖", result.ok and _health(sim).regions.region_20.industrial_load == 1
			and sim.state.ecology.view(sim.state).industrial_load == 1)
	sim.advance_to(2729)
	_check("有负荷的整秒不挪作可用时间", _health(sim).regions.region_20.populations.meadow_butterfly == 3
			and sim.state.ecology.view(sim.state).rows[2].elapsed == 2699)
	_check("同一步改造不补发过去的生长", _install(sim).ok and not _health(sim).complete)
	var events := sim.advance_to(2730)
	_check("恢复下一步首次达成，只有一个真实首通事件", events.filter(func(e): return e.type == FINISH).size() == 1
			and _health(sim).complete and _health(sim).completed_tick == 2730 and _health(sim).display_basis_points == 10000)
	var erased := sim.snapshot()
	erased.planet.archive = {}
	erased.planet.completed_tick = -1
	_check("已达成却缺档案不可开档重新领奖", not Simulation.new().restore(erased).ok)
	var archive: Dictionary = _health(sim).archive
	_check("档案保留完整 21 区及达成当时的种群", archive.tick == 2730 and archive.area == 84992
			and archive.regions.size() == 21 and archive.regions.region_20.populations.meadow_butterfly == 4)
	_check("切区后补建新受管设施，可回落但不撤销首通", sim.load_level(ConfigLoader.load_level_config(0)).ok
			and _cmd(sim, &"power_install", {"world_seed": sim.state.world_seed, "level_id": 1, "kind": "biomass"}).ok
			and not _health(sim).complete and _health(sim).archive == archive and _health(sim).completed_tick == 2730)
	var saved := sim.snapshot()
	var reopened := Simulation.new()
	_check("回落时 JSON 重开仍保留不可变档案", reopened.restore(JSON.parse_string(JSON.stringify(saved))).ok
			and _health(reopened).archive == archive and not _health(reopened).complete)
	reopened.state.industry.products["filter/0"] = 1
	var treated := _install(reopened)
	_check("再治理与继续经营不重复首通", treated.ok and not treated.events.any(func(e): return e.type == FINISH)
			and not reopened.advance_to(3000).any(func(e): return e.type == FINISH)
			and _health(reopened).complete and _health(reopened).archive == archive)
	var all_rejected := true
	for key in ["seed", "future", "missing", "clock", "plant", "load", "extra", "blank", "tick"]:
		var bad := saved.duplicate(true)
		var history: Dictionary = bad.planet.archive
		match key:
			"seed": bad.planet.world_seed += 1
			"future": bad.planet.completed_tick += 10
			"missing": history.regions.erase("region_1")
			"clock": history.tick += 1
			"plant": history.regions.region_20.populations.meadow_butterfly = 0
			"load": history.regions.region_20.industrial_load = 1
			"extra": history.free_money = 1
			"blank": bad.planet.archive = {}
			"tick": bad.planet.completed_tick = -1
		if Simulation.new().restore(bad).ok:
			print("未拒绝的失真档案：", key)
			all_rejected = false
	_check("不接纳混种、残缺、超前或畸形档案", all_rejected)
	var invalid := raw.duplicate(true)
	invalid.planet = saved.planet.duplicate(true)
	invalid.planet.completed_tick = 2600
	invalid.planet.archive.tick = 2600
	_check("真实种群未到保护线不能伪造历史首通", not Simulation.new().restore(invalid).ok)
	var alternate := Simulation.new()
	_check("相同种子另一份进度能独立触发", alternate.restore(raw).ok and _health(alternate).completed_tick == -1
			and alternate.advance_to(2700).any(func(e): return e.type == FINISH and e.tick == 2700))
	var first: Dictionary = _health(alternate).archive
	first.regions.clear()
	_check("只读历史副本不可擦除证据", _health(alternate).archive.regions.size() == 21)
