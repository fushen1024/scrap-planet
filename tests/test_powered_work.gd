extends SceneTree

## 05.3 / 07.1：单独检查作业计时，不装配正式游戏或结算任何物品。
const Work := preload("res://core/powered_work.gd")
const Grid := preload("res://core/power_grid.gd")
const Policy := preload("res://systems/progress/offline_policy.gd")
const Recycling := preload("res://core/recycling.gd")
const Rules := preload("res://data/automation_rules.gd")
const START := 1700000000
var passed := 0
var failed := 0


func _init() -> void:
	_full_speed()
	_fractional()
	_validation()
	_window()
	_cap()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)


func _full_speed() -> void:
	var world := WorldState.new()
	world.setup(ConfigLoader.load_level_config(0))
	var facility: Dictionary = world.facilities.values()[0]
	facility.input = {"crushed_can": 6}
	var job := Recycling.plan(world, facility)
	var before := job.duplicate(true)
	var progress := Work.decode(job, Recycling.DURATION, false)
	_check("旧回收任务只还原整步计时，不回传物料字段", progress == {"remaining": 60})
	for i in 59:
		Work.advance(job, 1000000)
	before.remaining = 1
	_check("满供 59 步与旧计时完全相同，预留和倍率不变", job == before)
	_check("第 60 步才完成", Work.advance(job, 1000000) == 0 and not job.has("work_credit"))
	_check("已完成任务不能再次触发完成", Work.advance(job, 1000000) == -1)
	var batch := {"remaining": Rules.PRODUCTION_TICKS, "id": "plan_1", "rev": 2, "cost": {"metal": 2}}
	var expected := batch.duplicate(true)
	for i in 89:
		Work.advance(batch, 1000000)
	expected.remaining = 1
	_check("满供图纸生产仍需 90 步，无额外计时字段", batch == expected and Work.advance(batch, 1000000) == 0)


func _fractional() -> void:
	var job := {"remaining": 2}
	_check("未满整步不提前减一", Work.advance(job, 333333) == 2 and job.get("work_credit") == 333333)
	var before := job.duplicate()
	_check("断电不重置已完成的部分", Work.advance(job, 0) == 2 and job == before)
	_check("恢复满供仍保留已付进度", Work.advance(job, 1000000) == 1 and job.get("work_credit") == 333333)
	_check("还差一个工作单位时不能判完成", Work.advance(job, 666666) == 1 and job.get("work_credit") == 999999)
	_check("最后一个单位只完成一次，超额不转下批", Work.advance(job, 3) == 0 and job == {"remaining": 0})
	var grid := Grid.new()
	var world := WorldState.new()
	job = {"remaining": 2}
	var first := grid.step(world, 6, 1, [])
	Work.advance(job, first.work_units)
	world.tick += 1
	var second := grid.step(world, 3, 1, [])
	Work.advance(job, second.work_units)
	_check("六分之一转三分之一，两个层级的余数合起来正好半步", job == {"remaining": 2, "work_credit": 500000})
	world.tick += 1
	Work.advance(job, grid.step(world, 2, 1, []).work_units)
	_check("半步补齐后恢复旧档整数形状", job == {"remaining": 1})


func _validation() -> void:
	var partial := {"remaining": 60.0, "work_credit": 1.0, "other": 5}
	var normalized := Work.decode(partial, 60, true)
	_check("JSON 部分进度按整数归一", normalized == {"remaining": 60, "work_credit": 1}
		and normalized.remaining is int and normalized.work_credit is int)
	_check("旧版本拒绝夹带部分进度", Work.decode(partial, 60, false).is_empty())
	var bad_rows := [null, [], {}, {"remaining": 0}, {"remaining": 61}, {"remaining": false},
		{"remaining": 5.2}, {"remaining": NAN}, {"remaining": INF}, {"remaining": 9223372036854775807}]
	for value in [null, 0, -1, 1000000, 0.1, true, "20", INF, NAN, 9223372036854775807]:
		bad_rows.append({"remaining": 1, "work_credit": value})
	var errors := 0
	for row in bad_rows:
		if not Work.decode(row, 60, true).is_empty():
			errors += 1
	_check("损坏、越界与非规范字段全部拒绝", errors == 0)
	var job := {"remaining": 60, "work_credit": 1}
	for grant in [null, false, "10", -1, 1000001, 0.5, NAN, INF]:
		if Work.advance(job, grant) != -1:
			errors += 1
	_check("非法功率配额不改变原任务", errors == 0 and job == {"remaining": 60, "work_credit": 1})
	var broken := {"remaining": 1, "work_credit": 1000000}
	_check("异常余额不能通过推进洗成合法任务", Work.advance(broken, 1) == -1
		and broken == {"remaining": 1, "work_credit": 1000000})


## 用不同切分方式消费同一供需序列，跨断电、恢复、余数与 JSON 重开。
func _run(end_tick: int, cuts: Array) -> Dictionary:
	var world := WorldState.new()
	var grid := Grid.new()
	var jobs := [{"remaining": 60}, {"remaining": 90}]
	var completed := []
	while world.tick < end_tick:
		world.tick += 1
		var t := world.tick
		var demand := 3 if t <= 60 else (2 if t <= 150 else 1)
		var base := 0 if t > 60 and t <= 90 else 1
		var grant := grid.step(world, demand, base, [])
		if not grant.ok:
			return {}
		for i in jobs.size():
			if jobs[i].is_empty():
				continue
			var ticks := Work.advance(jobs[i], grant.work_units)
			if ticks < 0:
				return {}
			if ticks == 0:
				completed.append([i, t])
				jobs[i] = {}
		if t in cuts:
			var checkpoint: Dictionary = JSON.parse_string(JSON.stringify({"grid": grid.snapshot(), "jobs": jobs}))
			grid = Grid.new()
			if not grid.restore(checkpoint.grid, t, []):
				return {}
			for i in jobs.size():
				if jobs[i].is_empty():
					continue
				jobs[i] = Work.decode(checkpoint.jobs[i], 60 if i == 0 else 90, true)
				if jobs[i].is_empty():
					return {}
	return {"grid": grid.snapshot(), "jobs": jobs, "completed": completed}


func _window() -> void:
	var window := Policy.plan(START, START + 6, 0)
	var continuous := _run(180, [])
	var segmented := _run(window.target_tick, [5, 64, 101, 159, 165])
	_check("同一能源序列连续运行与五次重开一致", not continuous.is_empty() and segmented == continuous)
	_check("断电期间不追补，回收第 160 步完成，制造仍差 10 步", not segmented.is_empty()
		and segmented.completed == [[0, 160]] and segmented.jobs == [{}, {"remaining": 10}])
	var final := _run(190, [179, 189])
	_check("恢复后制造只在第 190 步完成", not final.is_empty() and final.completed == [[0, 160], [1, 190]])


func _cap() -> void:
	var window := Policy.plan(START, START + 86400, 0)
	var twelve := Policy.plan(START, START + 43200, 0)
	_check("一天和 12 小时的可用步数均为 1296000", window.capped and not twelve.capped
		and window.target_tick == 1296000 and twelve.target_tick == window.target_tick)
	var world := WorldState.new()
	var grid := Grid.new()
	var job := {"remaining": 90}
	var done := 0
	var on_time := true
	# 真正逐步消耗合成配额，不调用玩家模拟或把产量乘以离线时间。
	while world.tick < window.target_tick:
		world.tick += 1
		var grant := grid.step(world, 3, 1, [])
		if not grant.ok:
			on_time = false
			break
		var left := Work.advance(job, grant.work_units)
		if left < 0:
			on_time = false
			break
		if left == 0:
			done += 1
			on_time = on_time and world.tick == done * 270
			job = {"remaining": 90}
	_check("三分之一功率跑满上限，4800 批无一早到或晚到", on_time and done == 4800 and job == {"remaining": 90})
	_check("上限只推进一次，超额时间不留给下一次打开", Policy.can_commit(window, START, 0, world.tick)
		and Policy.plan(window.checkpoint, START + 86400, world.tick).target_tick == 1296000)
