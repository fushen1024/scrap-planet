extends SceneTree

## 07.1 只验证候选世界的生态和驻地资格。时间计划用真实策略；清场与周转金使用隔离夹具。
const Policy := preload("res://systems/progress/offline_policy.gd")
const Meadow := preload("res://systems/eco/meadow_habitat.gd")
const CAP := Policy.MAX_SECONDS * Meadow.TICKS
const EXPECTED := 28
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
	var sim := _fresh()
	_check("生态和远区分开提供空转证明", sim.state.ecology.has_method("can_idle_skip")
			and sim.state.ecology.has_method("skip_idle") and sim._remote.has_method("can_idle_skip"))
	if not failed:
		_empty(sim)
		_stale()
		_growing()
		_remotes()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))


func _fresh(index := 0) -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(index))
	return sim


func _grass(sim: Simulation, op: StringName) -> bool:
	return sim.submit({"type": op, "payload": {"species": "fiber_grass", "quantity": 1,
			"level_id": sim.state.level_id, "world_seed": sim.state.world_seed}}).ok


func _empty(sim: Simulation) -> void:
	var w := sim.state
	var e := w.ecology
	w.industry.coins = 8
	_check("已付款未播种不算活种群", _grass(sim, &"buy_specimen") and e.can_idle_skip(w))
	var source := sim.snapshot()
	var sample := e._active.view()
	_check("重复探测不改世界、样本或开辟远区", e.can_idle_skip(w) and e.can_idle_skip(w)
			and sim._remote.can_idle_skip(sim._regions) and source == sim.snapshot() and sample == e._active.view())
	var initial := Policy.plan(100, 100 + 13 * 3600, w.tick)
	_check("13 小时只计划 12 小时", initial.ok and initial.capped and initial.target_tick == CAP)
	w.tick = CAP + 1
	_check("旁路越过上限不改样本", not e.skip_idle(w, CAP + 1) and sample == e._active.view())
	w.tick = initial.target_tick
	_check("非整型、空窗均不跳步", not e.skip_idle(w, float(CAP)) and not e.skip_idle(w, true)
			and not e.skip_idle(w, 0) and sample == e._active.view())
	_check("时差不足或为负不改样本", not e.skip_idle(w, CAP - 1) and not e.skip_idle(w, -1)
			and sample == e._active.view())
	_check("空生境随已更新主钟只跳一次", e.skip_idle(w, CAP) and e._active.view().tick == CAP
			and e.can_idle_skip(w) and not e.skip_idle(w, CAP))
	_check("快进不扣种、不生长、不自动采收", e.snapshot() == source.ecology
			and e.view(w).stock == {"fiber_grass": 1} and w.materials.is_empty())
	var again := Policy.plan(initial.checkpoint, initial.checkpoint, w.tick)
	_check("同窗口重复计划不补算被截断的一小时", again.target_tick == CAP and again.credited_seconds == 0
			and not Policy.can_commit(again, initial.checkpoint, CAP, CAP))
	for key in w.wastes.keys():
		w.take_one_waste(key)
	_check("在线真实清理和播种后仍从零计时", e.advance(w, {}) and _grass(sim, &"introduce_species")
			and e.snapshot().plots["1"].elapsed.fiber_grass == 0 and not e.can_idle_skip(w))
	var inland := _fresh(2).state
	inland.tick = CAP
	_check("非试点空区域不会凭空创建栖地", inland.ecology.skip_idle(inland, CAP)
			and inland.ecology.can_idle_skip(inland) and not inland.ecology.view(inland).supported)


func _stale() -> void:
	var w := _fresh(1).state
	var e := w.ecology
	_check("样本不能拿给另一个世界快进", not e.can_idle_skip(_fresh(1).state))
	e._active._load = 1
	_check("上次采样有工业负荷即使尚无种群也走精确路径", not e.can_idle_skip(w))
	e._active._load = 0
	var cached := w.pollution._cached_version
	w.pollution.stamp(Vector2(2, 2), 0.1, 1)
	_check("污染变动未采样时不更新共享污染缓存", not e.can_idle_skip(w)
			and w.pollution._cached_version == cached and e.advance(w, {}) and e.can_idle_skip(w))
	w.take_one_waste(w.wastes.keys()[0])
	_check("地表改变未重采不允许快进", not e.can_idle_skip(w) and e.advance(w, {}) and e.can_idle_skip(w))
	w.tick += 1
	_check("采样钟滞后不能用探测补时", not e.can_idle_skip(w) and e._active.view().tick == 0)
	w.tick = Policy.MAX_TICK + 1
	_check("拒绝溢出的模拟钟", not e.can_idle_skip(w) and not e.skip_idle(w, 1))


func _growing() -> void:
	var sim := _fresh()
	# 周期前一步换地不能多推进一拍。使用真实迁移承认的 v41 快移记录，
	# 恢复后只有真实首岸到访；历史编号本身不补造区域行或种群。
	var old := sim.snapshot()
	old.schema_version = 41
	old.unlocked_level = 2
	old.erase("visited")
	old.erase("waypoints")
	old.water.erase("diving")
	var migrated := sim.restore(old)
	if not migrated.ok or sim.query({"kind": &"visited"}) != {1: true} \
			or sim.query({"kind": &"waypoints"}) != {1: true, 2: true}:
		_check("历史换地夹具必须保留快移而不伪造到访", false)
		return
	var w := sim.state
	var e := w.ecology
	for key in w.wastes.keys():
		w.take_one_waste(key)
	w.industry.coins = 8
	_check("首区真实清理达到生长阈值并购买引种", e.advance(w, {}) and e.view(w).quality == 10000
			and _grass(sim, &"buy_specimen") and _grass(sim, &"introduce_species"))
	_check("活跃种群拒绝长跳", not e.can_idle_skip(w))
	sim.advance_to(Meadow.TYPES.fiber_grass.period - 1)
	_check("生长周期前一步换区", sim.load_level(ConfigLoader.load_level_config(1)).ok
			and sim._remote.running.is_empty() and sim._remote.can_idle_skip(sim._regions))
	var before := sim.snapshot()
	var reopened := Simulation.new()
	var cold := reopened.restore(JSON.parse_string(JSON.stringify(before, "", true, true)))
	_check("冻结区种群不能被当前空区或重开漏掉", not e.can_idle_skip(sim.state) and before == sim.snapshot()
		and cold.ok and reopened.snapshot() == before and not reopened.state.ecology.can_idle_skip(reopened.state))
	sim.state.tick += 1
	_check("强行调用快进不丢失最后一步", not e.skip_idle(sim.state, 1) and before.ecology == e.snapshot())
	_check("精确路径按冻结区末次真实样本生长", e.advance(sim.state, {})
			and e.snapshot().plots["1"].populations.fiber_grass == 2 and e.populations(sim.state).is_empty())
	var remote := sim._remote
	_check("同一远区一旦被调度唤醒也不能快进", remote.ensure("1", sim._regions)
			and not remote.can_idle_skip(sim._regions) and not e.can_idle_skip(sim.state))
	sim.state.tick += Meadow.TYPES.fiber_grass.period
	_check("运行中远区用全局时钟精确再长一株", e.advance(sim.state, remote.running)
			and e.snapshot().plots["1"].populations.fiber_grass == 3)


func _remotes() -> void:
	var sim := _fresh()
	var row := sim.state.region_save()
	_check("无驻留无待处理的正规快照可休眠", sim._remote.can_idle_skip({"1": row}))
	var safe := true
	for key in ["residents", "packet", "depot", "input", "job", "output", "blocked", "missing", "seed"]:
		var bad := row.duplicate(true)
		var plant: Dictionary = bad.facilities[0]
		match key:
			"residents": bad.residents = [{"mode": "idle"}]
			"packet": bad.depots = [{"packet": {"metal": 1}, "connected": true}]
			"depot": bad.depots = [{"packet": {}, "connected": false}]
			"input": plant.stacks = [{"item_id": "can", "quantity": 1}]
			"job": plant.job = {"remaining": 1}
			"output": plant.output = {"metal": 1}
			"blocked": plant.waiting_space = true
			"missing": plant.erase("job")
			"seed": bad.world_seed += 1
		var copy := bad.duplicate(true)
		if sim._remote.can_idle_skip({"1": bad}) or bad != copy:
			print("  失败快照: ", key)
			safe = false
	_check("驻留、仓、在途、加工、待取或未知状态全部只读拒绝", safe and sim._remote.running.is_empty())
