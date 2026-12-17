extends SceneTree

## 只在隔离槽位用注入时钟。恢复原会话和冷启动继续必须共享同一结算内核。
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const START := 1700000000
const SEED := 38157
const LEGACY := "res://tests/fixtures/kelp_fuel_v27.json"
const DIGEST := "61aa0d4d94ff20dd6220e7ee76dab49c399019a5933d7278d3990dbc30821927"
const EXPECTED := 41
var passed := 0
var failed := 0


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
	_skip()
	_warm()
	_cap()
	_retry("取消")
	_retry("提交失败")
	for name in [SaveManager.SAVE, SaveManager.BACKUP]:
		_conflict(name, false)
		_conflict(name, true)
	_switch()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == EXPECTED else 1)


func _new() -> Simulation:
	SaveManager.use_test_directory()
	return SaveManager.start_slot(1, "new", SEED).simulation


func _finish(job) -> Dictionary:
	var record: Dictionary = job.progress()
	for frame in 200:
		if record.phase != &"running":
			break
		record = job.pump()
	return record


func _blocked(row: Dictionary, code := &"stale_source") -> bool:
	return not row.ok and row.phase == &"failed" and row.code == code and row.simulation == null \
		and row.report.is_empty() and row.archive.is_empty()


func _skip() -> void:
	var sim := _new()
	var invalid := true
	for token in [null, 0, true, 1.0, {}, -1]:
		invalid = invalid and _blocked(Settlement.new().begin_resume(sim, token, START))
	_check("无凭证、错类型或空凭证不可激活", invalid)
	for elapsed in [0, -60]:
		var suspended := SaveManager.suspend(sim)
		if not _check("暂停登记正整凭证 %d 秒" % elapsed, suspended.ok and suspended.lease is int and suspended.lease > 0):
			return
		var generation := SaveManager.current_generation()
		var revision := SaveManager._revision(1)
		var before := sim.snapshot()
		var job := Settlement.new()
		var row := job.begin_resume(sim, suspended.lease, START + elapsed)
		_check("原会话跳过 %d 秒，不激活候选、不写盘" % elapsed, row.ok and row.phase == &"skipped"
			and row.code == (&"ok" if elapsed == 0 else &"rollback") and row.simulation == sim
			and row.report.is_empty() and row.archive.is_empty() and row.completed_ticks == 0
			and row.total_ticks == 0 and row.credited_seconds == 0 and not row.capped
			and job.pump() == row and job.cancel() == row and job.begin(1, START + 10) == row
			and sim.snapshot() == before and generation == SaveManager.current_generation()
			and revision == SaveManager._revision(1))
		_check("旧凭证不能再用，原会话仍可保存 %d 秒" % elapsed, _blocked(
			Settlement.new().begin_resume(sim, suspended.lease, START + 10)) and SaveManager.save(sim))


## 使用 O 版无注资旅程的隔离样档；在当前版本切换下炉海藻并恢复自动轴承。
func _paid() -> Simulation:
	SaveManager.use_test_directory()
	var path := SaveManager.path(SaveManager.SAVE)
	if FileAccess.get_sha256(LEGACY) != DIGEST or DirAccess.copy_absolute(ProjectSettings.globalize_path(LEGACY),
			ProjectSettings.globalize_path(path)) != OK or FileAccess.get_sha256(path) != DIGEST:
		return null
	var loaded := SaveManager.start_slot(1, "continue")
	if not loaded.ok:
		return null
	var sim: Simulation = loaded.simulation
	var setting := {"world_seed": SEED, "level_id": 1, "source_id": "region_01", "fuel_id": "kelp_biomass"}
	if not sim.submit({"type": "set_biomass_fuel", "payload": setting}).ok or not sim.submit({"type": "set_power",
			"payload": {"source_id": "region_01", "enabled": true}}).ok:
		return null
	return sim


func _warm() -> void:
	var sim := _paid()
	if not _check("旧档继续，下一炉选海藻", sim != null):
		return
	var hold := SaveManager.suspend(sim)
	if not _check("暂停保存激活版本与旧炉余时", hold.ok and SaveManager._read(1, SaveManager.SAVE).power.grid.fuel.region_01 == 299):
		return
	var generation := SaveManager.current_generation()
	var revision := SaveManager._revision(1)
	var before := sim.snapshot()
	SaveManager.set_test_time(START + 10)
	var job := Settlement.new()
	var row := job.begin_resume(sim, hold.lease)
	if not _check("正十秒只开独立候选，不换代、不出报告", row.ok and row.phase == &"running"
			and row.simulation == null and row.report.is_empty() and row.archive.is_empty()
			and row.total_ticks == 300 and row.completed_ticks == 0 and row.credited_seconds == 10
			and job.begin_resume(sim, hold.lease, START + 99) == row and generation == SaveManager.current_generation()):
		return
	var first := job.pump()
	_check("第一片有界，正向恢复不许重复启动或中途自动保存", first.phase == &"running" and first.completed_ticks > 0
		and first.completed_ticks <= Simulation.OFFLINE_SLICE and first.simulation == null
		and _blocked(Settlement.new().begin_resume(sim, hold.lease)) and not SaveManager.save(sim)
		and revision == SaveManager._revision(1) and before == sim.snapshot())
	row = _finish(job)
	if not _check("写盘后仅一次激活，三枚轴承和一份藻材", row.ok and row.phase == &"done"
			and row.simulation != sim and row.simulation.state != sim.state and row.completed_ticks == 300
			and row.report.produced == 3 and row.report.fuel_used == {"kelp_biomass": 1}
			and row.report.sold == 0 and row.archive.is_empty() and SaveManager.current_generation() == generation + 1):
		return
	var settled: Simulation = row.simulation
	var active := settled.snapshot()
	_check("原会话不前进，机器人坐标与钱包保持不变", before == sim.snapshot() and active.tick == 28049
		and before.robot == active.robot and before.industry.coins == active.industry.coins
		and not SaveManager.save(sim) and active.power.grid.fuel == {"region_01": 299}
		and active.power.grid.kelp_paid == {"region_01": true})
	var receipt := SaveManager._revision(1)
	var expected: Dictionary = row.report.duplicate(true)
	row.report.fuel_used.clear()
	_check("重复进度只读，原票和当前墙钟均无二次入账", job.pump().report == expected
		and _blocked(Settlement.new().begin_resume(sim, hold.lease, START + 20))
		and SaveManager._revision(1) == receipt and SaveManager.current_generation() == generation + 1)
	var reopened := Settlement.new().begin(1)
	_check("同刻冷继续走旧激活路径，不返回 skipped", reopened.phase == &"done" and reopened.report.is_empty()
		and reopened.simulation.snapshot() == active)
	var same := _paid()
	if not _check("从相同真实起点冷继续", same != null and SaveManager.save(same)):
		return
	var cold := Settlement.new()
	cold.begin(1, START + 10)
	var actual := _finish(cold)
	_check("同进程恢复与冷继续完全同态，包括计费、水域和各报告字段", actual.phase == &"done"
		and actual.simulation.snapshot() == active and actual.report == expected)


func _cap() -> void:
	var sim := _new()
	sim.state.add_materials({"metal": 4, "plastic": 2})
	if not _check("隔离夹具先保存一份实际可自动制造的图纸", sim.submit({"type": "manufacture",
			"payload": {"amounts": [2, 1, 0]}}).ok and sim.submit({"type": "blueprint",
			"payload": {"action": "save"}}).ok and sim.submit({"type": "blueprint",
			"payload": {"action": "start", "id": "plan_1", "rev": 1}}).ok):
		return
	var hold := SaveManager.suspend(sim)
	var job := Settlement.new()
	var start := job.begin_resume(sim, hold.lease, START + 86400)
	if not _check("二十四小时仍限十二小时屏幕进度", start.ok and start.phase == &"running"
			and start.credited_seconds == 43200 and start.capped and start.total_ticks == 1296000):
		return
	var done := _finish(job)
	var raw := SaveManager._read(1, SaveManager.SAVE)
	_check("耗尽原料后保守跳时，精确一件，水位不留超限尾款", done.phase == &"done"
		and done.report.produced == 1 and done.report.capped and done.report.elapsed_seconds == 86400
		and done.simulation.state.tick == 1296000 and raw.last_wall_time == START + 86400
		and raw.tick == raw.power.grid.last_tick and sim.state.tick == 0)
	var empty := Settlement.new().begin(1, START + 86400)
	_check("封顶后同刻重开不补算余下十二小时", empty.phase == &"done" and empty.report.is_empty()
		and empty.simulation.state.tick == 1296000)


func _retry(interrupt: String) -> void:
	var sim := _paid()
	if not _check(interrupt + "：就绪", sim != null):
		return
	var hold := SaveManager.suspend(sim)
	var job := Settlement.new()
	var generation := SaveManager.current_generation()
	var revision := SaveManager._revision(1)
	var before := sim.snapshot()
	if not _check(interrupt + "：真实产线已分片，候选不可见", hold.ok
			and job.begin_resume(sim, hold.lease, START + 10).phase == &"running"
			and job.pump().phase == &"running" and job.progress().completed_ticks > 0):
		return
	if interrupt == "取消":
		var stopped := job.cancel()
		_check("中止窗口不给报告或候选，再调用仍保持终态", stopped.phase == &"cancelled" and not stopped.ok
			and stopped.simulation == null and stopped.report.is_empty() and stopped.archive.is_empty()
			and job.pump() == stopped and job.begin(1, START + 20) == stopped)
	else:
		var directory := DirAccess.open(SaveManager.directory)
		if not SaveManager.is_test_directory() or directory.make_dir(SaveManager.TEMP) != OK:
			_check("仅阻断隔离槽的临时路径", false)
			return
		var failed_write := _finish(job)
		_check("末端写盘失败不泄露报告/候选", _blocked(failed_write, &"commit_failed")
			and directory.remove(SaveManager.TEMP) == OK)
	_check(interrupt + "：原内存未推进、原槽未写且不可绕过锁", before == sim.snapshot()
		and generation == SaveManager.current_generation() and not SaveManager.cancel_suspend(sim, hold.lease)
		and not SaveManager.save(sim) and _blocked(Settlement.new().begin_resume(sim, hold.lease, START + 10))
		and SaveManager._revision(1) == revision)
	var retry := Settlement.new()
	retry.begin(1, START + 10)
	var resumed := _finish(retry)
	_check(interrupt + "：从原槽冷继续只能领取一次", resumed.phase == &"done" and resumed.report.produced == 3
		and resumed.report.fuel_used == {"kelp_biomass": 1} and resumed.simulation.state.tick == 28049
		and Settlement.new().begin(1, START + 10).report.is_empty())


## 同刻、同一步更换任一份文件，即使只追加一个合法的 JSON 尾空白，也必须失去原凭证。
func _external_change(name: String) -> bool:
	if not SaveManager.is_test_directory():
		return false
	var path := SaveManager.path(name)
	var before := FileAccess.get_sha256(path)
	if before.is_empty():
		return false
	var f := FileAccess.open(path, FileAccess.READ_WRITE)
	if f == null:
		return false
	f.seek_end()
	var ok := f.store_string("\n")
	f.close()
	return ok and before != FileAccess.get_sha256(path)


func _conflict(name: String, during: bool) -> void:
	var sim := _new()
	sim.state.facilities.values()[0].input = {"crushed_can": 1}
	var hold := SaveManager.suspend(sim)
	var generation := SaveManager.current_generation()
	var job := Settlement.new()
	var started: bool = not during or (job.begin_resume(sim, hold.lease, START + 2).phase == &"running"
		and job.pump().phase == &"running")
	if not _check("同代改档 " + name + (" 结算中" if during else " 启动前"), hold.ok and started and _external_change(name)):
		return
	var changed := SaveManager._revision(1)
	var denied := _finish(job) if during else job.begin_resume(sim, hold.lease, START + 2)
	_check("不可借同代回退或覆盖 " + name, _blocked(denied) and not SaveManager.save(sim)
		and generation == SaveManager.current_generation() and changed == SaveManager._revision(1)
		and sim.state.tick == 0)


func _switch() -> void:
	var sim := _new()
	sim.state.facilities.values()[0].input = {"crushed_can": 1}
	var hold := SaveManager.suspend(sim)
	var job := Settlement.new()
	var file := SaveManager.path(SaveManager.SAVE)
	var digest := FileAccess.get_sha256(file)
	if not _check("第一片后激活同种子的另一槽", hold.ok and job.begin_resume(sim, hold.lease, START + 2).ok
			and job.pump().phase == &"running" and SaveManager.start_slot(2, "new", SEED).ok):
		return
	var other := SaveManager._revision(2)
	_check("代次更替使进行中窗口失效，前后槽均不受污染", _blocked(job.pump()) and SaveManager.active_slot == 2
		and digest == FileAccess.get_sha256(file) and other == SaveManager._revision(2))
