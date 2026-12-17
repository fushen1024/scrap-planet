extends SceneTree

## 只在隔离目录模拟同进程前后台往返和主备冲突；不接触设备、真实存档或系统时钟。
const START := 1700000000
const SEED := 38157
const EXPECTED := 38
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _fresh(slot := 1) -> Simulation:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		return null
	var created := SaveManager.start_slot(slot, "new", SEED)
	return created.simulation if created.ok else null


func _digest(name := SaveManager.SAVE) -> String:
	var path := SaveManager.path(name)
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""


func _disk() -> Array:
	return [_digest(), _digest(SaveManager.BACKUP), _digest(SaveManager.PREVIOUS)]


func _read(name := SaveManager.SAVE) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(SaveManager.path(name)))


func _replace(name: String, data: Dictionary) -> bool:
	if not SaveManager.is_test_directory():
		return false
	var file := FileAccess.open(SaveManager.path(name), FileAccess.WRITE)
	if file == null:
		return false
	var saved := file.store_string(JSON.stringify(data, "", true, true))
	file.close()
	return saved


func _stale(result: Dictionary) -> bool:
	return not result.ok and result.get("code") == &"stale_source" and result.get("simulation") == null \
		and result.get("lease", 0) == 0 and not result.get("error", "").is_empty()


func _pause() -> void:
	var sim := _fresh(2)
	sim.advance_to(5)
	var original := _digest()
	var generation := SaveManager.current_generation()
	if not _check("真实激活的二号槽，先有前台进度", sim != null and not original.is_empty()
			and SaveManager.active_slot == 2 and SaveManager.set_test_time(START + 7)):
		return
	var paused := SaveManager.suspend(sim)
	if not _check("暂停 CAS 落盘一次，签发正整型一次票", paused.ok and paused.lease is int and paused.lease > 0
			and paused.code == &"ok" and paused.error.is_empty()):
		return
	var saved := _disk()
	var record := _read()
	_check("主档写入当前步和真实水位，备份恰为旧主档，不持久化临时票", saved[0] != original
		and saved[1] == original and record.tick == 5 and record.last_wall_time == START + 7
		and record.saved_at == START + 7 and not record.has("lease") and SaveManager.current_generation() == generation)
	_check("重复挂起、滚动写、回滚接口都不能绕过锁", not SaveManager.suspend(sim).ok
		and not SaveManager.save(sim) and not SaveManager.rollback_unwritten(sim, sim.snapshot()) and _disk() == saved)
	var forged := true
	for token in [true, float(paused.lease), str(paused.lease), null, 0, -1, paused.lease + 1, {}, []]:
		forged = forged and _stale(SaveManager.prepare_resume(sim, token, START + 8)) \
			and not SaveManager.cancel_suspend(sim, token)
	_check("票据严格为本次正整型，伪造既不能交付也不消耗真票", forged and _disk() == saved)
	var other := Simulation.new()
	_check("同代同槽同内容的另一实例不能接管", SaveManager.load_into(other)
		and _stale(SaveManager.prepare_resume(other, paused.lease, START + 10))
		and not SaveManager.cancel_suspend(other, paused.lease))
	_check("纯失焦返回前核验解锁，不结算间隔、不更换代次", SaveManager.set_test_time(START + 11)
		and SaveManager.cancel_suspend(sim, paused.lease) and SaveManager.current_generation() == generation
		and sim.state.tick == 5 and saved == _disk())
	_check("撤销凭据不能重放，原界面可继续保存", not SaveManager.cancel_suspend(sim, paused.lease)
		and _stale(SaveManager.prepare_resume(sim, paused.lease)) and SaveManager.save(sim)
		and _read().last_wall_time == START + 11)


func _no_time() -> void:
	var sim := _fresh()
	var generation := SaveManager.current_generation()
	var owner := sim.state
	var previous := 0
	for elapsed in [0, -17]:
		var paused := SaveManager.suspend(sim)
		if not _check("新票递增，不复用旧票 " + str(elapsed), paused.ok and paused.lease > previous):
			return
		previous = paused.lease
		var saved := _disk()
		var result := SaveManager.prepare_resume(sim, paused.lease, START + elapsed)
		_check("零秒或回拨只解锁原世界，不重载不保存 " + str(elapsed), result.ok and result.skip
			and result.code == (&"rollback" if elapsed < 0 else &"ok") and result.now == START + elapsed
			and result.simulation == sim and result.simulation.state == owner and result.source.last_wall_time == START
			and result.source.tick == 0 and generation == SaveManager.current_generation() and _disk() == saved)
		_check("消费后不可复用，随后普通保存不降水位 " + str(elapsed), _stale(SaveManager.prepare_resume(sim, previous))
			and not SaveManager.cancel_suspend(sim, previous) and SaveManager.set_test_time(START + elapsed)
			and SaveManager.save(sim) and _read().last_wall_time == START)


func _ticket(opened: Dictionary) -> Dictionary:
	var source: Dictionary = opened.source
	var plan := SaveManager.Policy.plan(source.last_wall_time, opened.now, source.tick)
	return {"ok": true, "phase": &"taken", "source": source, "plan": plan, "tick": plan.target_tick}


func _positive() -> void:
	var sim := _fresh(3)
	sim.state.facilities.values()[0].input = {"crushed_can": 2}
	var paused := SaveManager.suspend(sim)
	var saved := _disk()
	var before := sim.snapshot()
	var generation := SaveManager.current_generation()
	var opened := SaveManager.prepare_resume(sim, paused.lease, START + 2)
	if not _check("正秒只开独立合法候选，普通五键来源固定在三号槽", opened.ok and not opened.skip
			and opened.simulation != sim and opened.simulation.state != sim.state and opened.simulation.snapshot() == before
			and opened.source.size() == 5 and opened.source.slot == 3 and opened.source.tick == 0
			and opened.source.generation == generation and opened.source.last_wall_time == START
			and opened.simulation.get_meta(&"pending_continue").name == SaveManager.SAVE):
		return
	var target: Simulation = opened.simulation
	_check("原世界和候选均不可先写，消费后的票也不能释放旧锁", not SaveManager.save(sim)
		and not SaveManager.save(target) and not SaveManager.cancel_suspend(sim, paused.lease)
		and _stale(SaveManager.prepare_resume(sim, paused.lease, START + 2)) and _disk() == saved)
	_check("真实产线只在候选推进，不移动玩家、不提前换档", target._advance_automation(0, 30).ok
		and target._advance_automation(30, 60).ok
		and target.state.tick == 60 and target.state.facilities.values()[0].output.metal == 2
		and target.state.robot.pos == sim.state.robot.pos and sim.snapshot() == before and _disk() == saved
		and SaveManager.current_generation() == generation)
	var ticket := _ticket(opened)
	var accepted := SaveManager.commit_continue(ticket, target)
	_check("正常提交后才换代，主档含新进度和水位，备份是暂停档", accepted.ok and accepted.simulation == target
		and SaveManager.current_generation() == generation + 1 and _read().last_wall_time == START + 2
		and _read().tick == 60 and _digest(SaveManager.BACKUP) == saved[0])
	saved = _disk()
	_check("过期旧会话不可覆盖、旧票不可重发；普通继续读取同一进度", not SaveManager.save(sim)
		and not SaveManager.commit_continue(ticket, target).ok and _disk() == saved
		and SaveManager.prepare_continue(3, START + 2).source.tick == 60)


func _conflicts() -> void:
	var sim := _fresh()
	var other := Simulation.new()
	_check("同代只读副本不能代替当前会话签票", SaveManager.load_into(other) and _stale(SaveManager.suspend(other)))
	var external := _read()
	external.saved_at += 1
	var edited := _replace(SaveManager.SAVE, external)
	var after := _disk()
	_check("签发前已有竞争写入，拒绝轮换并锁住旧世界", edited and _stale(SaveManager.suspend(sim))
		and not SaveManager.save(sim) and _disk() == after)
	sim = _fresh()
	var paused := SaveManager.suspend(sim)
	external = _read()
	external.industry.coins += 1
	edited = _replace(SaveManager.SAVE, external)
	after = _disk()
	_check("同槽同种同秒同步数的新交易也不能被当成恢复来源", edited and paused.ok
		and SaveManager.prepare_continue(1, START + 1).ok and _stale(SaveManager.prepare_resume(sim, paused.lease, START + 1))
		and not SaveManager.cancel_suspend(sim, paused.lease) and not SaveManager.save(sim) and after == _disk())
	sim = _fresh()
	paused = SaveManager.suspend(sim)
	external = _read(SaveManager.BACKUP)
	external.saved_at -= 1
	edited = _replace(SaveManager.BACKUP, external)
	after = _disk()
	_check("仅备份改变也阻止纯失焦解锁，原票不可重用", edited and not SaveManager.cancel_suspend(sim, paused.lease)
		and _stale(SaveManager.prepare_resume(sim, paused.lease)) and not SaveManager.save(sim) and after == _disk())
	sim = _fresh()
	paused = SaveManager.suspend(sim)
	edited = _replace(SaveManager.SAVE, {})
	after = _disk()
	var fallback := SaveManager.prepare_continue(1, START + 2)
	_check("主档损坏只允许显式选档回退，后台票不得落到旧备份", edited and fallback.ok
		and fallback.simulation.get_meta(&"pending_continue").name == SaveManager.BACKUP
		and _stale(SaveManager.prepare_resume(sim, paused.lease, START + 2))
		and not SaveManager.save(sim) and after == _disk())
	sim = _fresh()
	paused = SaveManager.suspend(sim)
	edited = _replace(SaveManager.BACKUP, {"schema_version": SaveManager.Migration.SWEEPER_SCHEMA + 1})
	after = _disk()
	_check("未来备份锁槽，零秒返回也不解锁或改写", edited and _stale(SaveManager.prepare_resume(sim, paused.lease))
		and not SaveManager.prepare_continue(1).ok and not SaveManager.save(sim) and after == _disk())
	sim = _fresh()
	paused = SaveManager.suspend(sim)
	other = Simulation.new()
	var duplicate := _disk()
	edited = SaveManager.load_into(other) and SaveManager.save(other)
	_check("同进程恰好相同的主备字节也能识别竞争保存", edited and duplicate == _disk()
		and _stale(SaveManager.prepare_resume(sim, paused.lease, START + 5)) and not SaveManager.save(sim))
	sim = _fresh()
	paused = SaveManager.suspend(sim)
	var switched := SaveManager.start_slot(2, "new", SEED)
	after = _disk()
	_check("切到同种子另一档不能被旧票切回", switched.ok and _stale(SaveManager.prepare_resume(sim, paused.lease))
		and SaveManager.active_slot == 2 and not SaveManager.save(sim) and after == _disk())
	sim = _fresh()
	paused = SaveManager.suspend(sim)
	switched = SaveManager.start_slot(1, "replace", SEED)
	after = _disk()
	_check("同槽同种子替换也须认代次，不能操作新局或归档", switched.ok and not after[2].is_empty()
		and _stale(SaveManager.prepare_resume(sim, paused.lease, START + 1))
		and not SaveManager.cancel_suspend(sim, paused.lease) and not SaveManager.save(sim) and after == _disk())
	sim = _fresh()
	paused = SaveManager.suspend(sim)
	after = _disk()
	sim.state.industry.coins += 1
	_check("旧对象同一帧发生内存变更不可直接解锁", not SaveManager.cancel_suspend(sim, paused.lease)
		and not SaveManager.save(sim) and after == _disk())
	sim = _fresh()
	paused = SaveManager.suspend(sim)
	after = _disk()
	_check("同一对象重载相同内容也是不同世界", sim.restore(sim.snapshot()).ok
		and _stale(SaveManager.prepare_resume(sim, paused.lease)) and not SaveManager.save(sim) and after == _disk())


func _faults() -> void:
	var sim := _fresh()
	var dir := DirAccess.open(SaveManager.directory)
	var blocked := dir.make_dir(SaveManager.TEMP) == OK
	var before := _disk()
	sim.state.industry.coins += 3
	var rejected := SaveManager.suspend(sim)
	_check("暂停暂存受阻不签票，保留玩家未保存的内存进度", blocked and not rejected.ok
		and rejected.code == &"write_failed" and rejected.lease == 0 and not rejected.error.is_empty()
		and _disk() == before and sim.state.industry.coins == 3)
	_check("故障解除后同一实例可再保存", dir.remove(SaveManager.TEMP) == OK
		and SaveManager.save(sim) and _read().industry.coins == 3)
	var paused := SaveManager.suspend(sim)
	var opened := SaveManager.prepare_resume(sim, paused.lease, START + 1)
	before = _disk()
	_check("暂停重试后可正常推进", paused.ok and opened.ok and opened.simulation._advance_automation(0, 30).ok)
	blocked = dir.make_dir(SaveManager.TEMP) == OK
	_check("候选提交受阻不提前给报告，旧实例仍锁住；显式继续可重试", blocked
		and not SaveManager.commit_continue(_ticket(opened), opened.simulation).ok and _disk() == before
		and dir.remove(SaveManager.TEMP) == OK and not SaveManager.save(sim)
		and SaveManager.prepare_continue(1, START + 1).ok and SaveManager.start_slot(1, "continue").ok)
	sim = _fresh()
	paused = SaveManager.suspend(sim)
	opened = SaveManager.prepare_resume(sim, paused.lease, START + 1)
	var edited := _read()
	edited.saved_at -= 1
	var advanced: bool = opened.simulation._advance_automation(0, 30).ok and _replace(SaveManager.SAVE, edited)
	before = _disk()
	_check("候选已经启动后主档又变，提交端仍复核来源", advanced
		and _stale(SaveManager.commit_continue(_ticket(opened), opened.simulation)) and _disk() == before
		and not SaveManager.save(sim) and not SaveManager.save(opened.simulation))
	sim = _fresh()
	paused = SaveManager.suspend(sim)
	before = _disk()
	_check("无效时钟不能跳过暂停校验、旧票不得再试", _stale(SaveManager.prepare_resume(sim, paused.lease, true))
		and _stale(SaveManager.prepare_resume(sim, paused.lease)) and not SaveManager.save(sim) and _disk() == before)
	sim = _fresh()
	paused = SaveManager.suspend(sim)
	opened = SaveManager.prepare_resume(sim, paused.lease, START + 13 * 3600)
	var long_plan := _ticket(opened)
	_check("长暂停沿用十二小时上限，完整消费至当前水位", long_plan.plan.credited_seconds == 43200
		and long_plan.plan.capped and long_plan.plan.checkpoint == START + 13 * 3600 and long_plan.tick == 1296000)
	SaveManager.use_test_directory()
	var plain := Simulation.new()
	plain.setup(ConfigLoader.load_level_config(0, SEED))
	var no_session := SaveManager.suspend(plain)
	_check("仅隔离测试的未绑定快捷档退回旧流程，不给后台收益", not no_session.ok
		and no_session.lease == 0 and no_session.code == &"unbound" and not SaveManager.has_save() and SaveManager.save(plain))


func _init() -> void:
	_pause()
	_no_time()
	_positive()
	_conflicts()
	_faults()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if passed == EXPECTED and failed == 0 else 1)
