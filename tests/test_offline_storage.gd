extends SceneTree

const Policy := preload("res://systems/progress/offline_policy.gd")
const EXPECTED := 61
const START := 1700000000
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
	_clock_and_schema()
	_continue()
	_faults()
	_identity_and_interruptions()
	_legacy()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == EXPECTED else 1)


func _raw() -> Dictionary:
	return SaveManager._read(1, SaveManager.SAVE)


func _fixture(file: String, data: Dictionary) -> bool:
	var fd := FileAccess.open(SaveManager.path(file), FileAccess.WRITE)
	if fd == null:
		return false
	var ok := fd.store_string(JSON.stringify(data, "", true, true))
	fd.close()
	return ok


func _main_digest() -> String:
	return FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))


func _clock_and_schema() -> void:
	var sim: Simulation = SaveManager.start_slot(1, "new").simulation
	var raw := _raw()
	_check("新档同次提交 v19 和整数秒基线", raw.schema_version == WorldState.SCHEMA_VERSION and raw.schema_version >= 19 and raw.get("last_wall_time") == START)
	_check("确定性世界快照不携带磁盘墙钟", not sim.snapshot().has("last_wall_time"))
	for value in [null, 0, -1, 0.5, 253402300800, true, "1700000000"]:
		var bad := raw.duplicate(true)
		bad.last_wall_time = value
		_check("拒绝非法水位 " + str(value), _fixture(SaveManager.SAVE, bad)
			and not Simulation.new().restore(bad).ok and SaveManager.slots()[0].status == "damaged"
			and not SaveManager.prepare_continue(1, START).ok and not SaveManager.load_into(Simulation.new())
			and not SaveManager.save(sim))
	var missing := sim.snapshot()
	_check("v19 磁盘缺水位不可按首次初始化", _fixture(SaveManager.SAVE, missing)
		and not SaveManager.prepare_continue(1, START).ok and not SaveManager.start_slot(1, "continue").ok)
	var old := raw.duplicate(true)
	old.schema_version = 18
	old.erase("journal")
	_check("v18 不得夹带自定义领奖起点", _fixture(SaveManager.SAVE, old) and not SaveManager.load_into(Simulation.new()))
	_check("测试时钟受限", _fixture(SaveManager.SAVE, raw) and not SaveManager.set_test_time(0)
		and not SaveManager.set_test_time(253402300800) and not SaveManager.prepare_continue(1, true).ok)
	_check("无效槽位与空槽不进入事务", not SaveManager.prepare_continue(4, START).ok
		and not SaveManager.prepare_continue(0, START).ok and not SaveManager.prepare_continue(2, START).ok)


func _ticket(job: Dictionary) -> Dictionary:
	var source: Dictionary = job.source
	var plan := Policy.plan(source.last_wall_time, job.now, source.tick)
	return {"ok": true, "source": source, "plan": plan, "tick": plan.target_tick}


func _continue() -> void:
	SaveManager.use_test_directory()
	var sim: Simulation = SaveManager.start_slot(1, "new").simulation
	sim.state.facilities.facility_starter.input = {"crushed_can": 2}
	_check("原档真实处理队列落盘", SaveManager.save(sim))
	var original := _main_digest()
	var generation := SaveManager.current_generation()
	var job := SaveManager.prepare_continue(1, START + 2)
	if not _check("准备仅隔离候选，不换档、不改主档", job.ok and job.simulation != sim
			and job.source.last_wall_time == START and job.source.tick == 0
			and generation == SaveManager.current_generation() and original == _main_digest()):
		return
	var candidate: Simulation = job.simulation
	var ticket := _ticket(job)
	_check("待提交候选不能绕道普通自动保存或只读激活", not SaveManager.save(candidate)
		and not SaveManager.activate_continue(job.source, candidate).ok and original == _main_digest())
	_check("提前领取无效", not SaveManager.commit_continue(ticket, candidate).ok and original == _main_digest())
	candidate._advance_automation(0, 30)
	candidate._advance_automation(30, ticket.tick)
	var other := Simulation.new()
	other.restore(candidate.snapshot())
	_check("相同种子和步号的别档实例不能冒领", not SaveManager.commit_continue(ticket, other).ok)
	var forged := ticket.duplicate(true)
	forged.plan.credited_seconds = 22
	_check("拒绝伪造汇总", not SaveManager.commit_continue(forged, candidate).ok and original == _main_digest())
	var receipt := SaveManager.commit_continue(ticket, candidate)
	if not _check("保存成功才切换世界并返回回执", receipt.ok and receipt.simulation == candidate
			and SaveManager.current_generation() == generation + 1 and not SaveManager.save(sim)):
		return
	var raw := _raw()
	_check("队列完成与水位同份写入", raw.tick == 60 and raw.last_wall_time == START + 2
		and raw.facilities[0].output.metal == 2 and FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP)) == original)
	var now := _main_digest()
	_check("旧票不可二次领取", not SaveManager.commit_continue(ticket, candidate).ok and now == _main_digest())
	for time in [START + 2, START - 10]:
		var same := SaveManager.prepare_continue(1, time)
		var zero := _ticket(same)
		var blocked: bool = not SaveManager.commit_continue(zero, same.simulation).ok
		var loaded := SaveManager.activate_continue(same.source, same.simulation)
		_check("同时或回拨只读激活 " + str(time), blocked and loaded.ok and now == _main_digest()
			and loaded.simulation.state.tick == 60 and zero.plan.credited_seconds == 0)
		candidate = loaded.simulation
	_check("回拨后正常保存不降水位", SaveManager.set_test_time(START - 100) and SaveManager.save(candidate)
		and _raw().saved_at == START - 100 and _raw().last_wall_time == START + 2)
	var later := SaveManager.prepare_continue(1, START + 3)
	_check("恢复正常时间只新增一秒", later.ok and _ticket(later).plan.credited_seconds == 1)


func _faults() -> void:
	SaveManager.use_test_directory()
	var first: Simulation = SaveManager.start_slot(1, "new").simulation
	var job := SaveManager.prepare_continue(1, START + 1)
	if not _check("可启动故障用候选", job.ok):
		return
	job.simulation._advance_automation(0, 30)
	var dir := DirAccess.open(SaveManager.directory)
	var before := _main_digest()
	dir.make_dir(SaveManager.TEMP)
	_check("暂存文件受阻：原档原样可重试", not SaveManager.commit_continue(_ticket(job), job.simulation).ok
		and before == _main_digest() and SaveManager.prepare_continue(1, START + 1).ok)
	dir.remove(SaveManager.TEMP)
	dir.make_dir(SaveManager.BACKUP)
	_check("备份名冲突：保留原档、无回执", not SaveManager.commit_continue(_ticket(job), job.simulation).ok
		and before == _main_digest())
	dir.remove(SaveManager.BACKUP)
	first.state.materials = {"metal": 1}
	_check("同秒同步数下交易改变主档，旧票失效", SaveManager.save(first)
		and not SaveManager.commit_continue(_ticket(job), job.simulation).ok and _raw().tick == 0)
	job = SaveManager.prepare_continue(1, START + 1)
	job.simulation._advance_automation(0, 30)
	before = _main_digest()
	var edited := _raw()
	edited.saved_at = 1999999900
	_check("只改备份字节亦作废", _fixture(SaveManager.BACKUP, edited)
		and not SaveManager.commit_continue(_ticket(job), job.simulation).ok and before == _main_digest())
	job = SaveManager.prepare_continue(1, START + 1)
	job.simulation._advance_automation(0, 30)
	_check("切到另一槽后旧票作废", SaveManager.start_slot(2, "new").ok
		and not SaveManager.commit_continue(_ticket(job), job.simulation).ok and SaveManager.active_slot == 2)
	SaveManager.start_slot(1, "continue")
	job = SaveManager.prepare_continue(1, START + 1)
	job.simulation._advance_automation(0, 30)
	_check("未知版本备份全槽保护", _fixture(SaveManager.BACKUP, {"schema_version": 999})
		and not SaveManager.commit_continue(_ticket(job), job.simulation).ok and not SaveManager.prepare_continue(1, START + 1).ok
		and before == _main_digest())
	_check("未知主档不回退", _fixture(SaveManager.BACKUP, edited) and _fixture(SaveManager.SAVE, {"schema_version": 999})
		and not SaveManager.prepare_continue(1, START + 1).ok)
	_fixture(SaveManager.SAVE, {})
	job = SaveManager.prepare_continue(1, START + 1)
	if not _check("主档损坏使用已验证备份及其水位，不采用 saved_at", job.ok and job.source.last_wall_time == START
			and not SaveManager.recovered):
		return
	job.simulation._advance_automation(0, 30)
	var backup := FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP))
	_check("备份回退成功后才标记；原备份保留", SaveManager.commit_continue(_ticket(job), job.simulation).ok
		and SaveManager.recovered and _raw().tick == 30 and _raw().last_wall_time == START + 1
		and FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP)) == backup)


func _identity_and_interruptions() -> void:
	SaveManager.use_test_directory()
	var sim: Simulation = SaveManager.start_slot(1, "new").simulation
	SaveManager.save(sim)
	var job := SaveManager.prepare_continue(1, START + 1)
	if not job.ok:
		_check("无法准备身份用例", false)
		return
	var before := _main_digest()
	var generation := SaveManager.current_generation()
	job.simulation._advance_automation(0, 30)
	var cancelled := _ticket(job)
	cancelled.phase = &"cancelled"
	_check("回执带取消状态不得入账", not SaveManager.commit_continue(cancelled, job.simulation).ok
		and before == _main_digest() and SaveManager.current_generation() == generation)
	var premature := _ticket(job)
	premature.source = premature.source.duplicate()
	premature.source.slot = 3
	_check("候选源槽伪造被拦截", not SaveManager.commit_continue(premature, job.simulation).ok)
	var identical := SaveManager.save(sim) and before == _main_digest()
	_check("同进程字节相同的竞争写入仍令旧票作废", identical and not SaveManager.commit_continue(_ticket(job), job.simulation).ok)
	job = SaveManager.prepare_continue(1, START)
	job.simulation.state.add_materials({"metal": 1})
	_check("零时长候选若被篡改不直接激活", not SaveManager.activate_continue(job.source, job.simulation).ok)
	job = SaveManager.prepare_continue(1, START + 1)
	job.simulation._advance_automation(0, 30)
	var copy: Dictionary = job.simulation.snapshot()
	_check("同一对象换成完全相同的世界也需重新领取", job.simulation.restore(copy).ok
		and not SaveManager.commit_continue(_ticket(job), job.simulation).ok)
	job = SaveManager.prepare_continue(1, START + 1)
	job.simulation._advance_automation(0, 30)
	job.simulation.state.robot.pos = Vector2(-1, -1)
	_check("语义损坏的候选未过暂存校验，不换档", not SaveManager.commit_continue(_ticket(job), job.simulation).ok
		and before == _main_digest() and SaveManager.current_generation() == generation)
	# 模拟主档已改名为备份、正式提交尚未发生时的文件布局，不冒充实际进程断电测试。
	var dir := DirAccess.open(SaveManager.directory)
	var pending := _raw()
	pending.last_wall_time = START + 120
	var setup := _fixture(SaveManager.TEMP, pending) and dir.rename(SaveManager.SAVE, SaveManager.BACKUP) == OK
	job = SaveManager.prepare_continue(1, START + 1)
	if not _check("只剩备份和未提交 TEMP 时取原水位重算", setup and job.ok
			and job.source.last_wall_time == START and _ticket(job).plan.credited_seconds == 1):
		return
	job.simulation._advance_automation(0, 30)
	var receipt := SaveManager.commit_continue(_ticket(job), job.simulation)
	var reopened := SaveManager.prepare_continue(1, START + 1)
	_check("恢复成功后重开无第二次入账", receipt.ok and reopened.ok and reopened.source.tick == 30
		and reopened.source.last_wall_time == START + 1 and _ticket(reopened).plan.credited_seconds == 0)
	_check("普通归档恢复不追发收益、不降低原高水位", SaveManager.set_test_time(START - 10)
		and SaveManager.start_slot(1, "replace").ok and SaveManager.start_slot(1, "restore").ok
		and _raw().last_wall_time == START + 1 and _raw().tick == 30)


func _legacy() -> void:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	sim.state.add_materials({"metal": 2})
	for version in range(3, 19):
		SaveManager.use_test_directory()
		var old := sim.snapshot()
		old.schema_version = version
		old.saved_at = 5
		# Missing last_wall_time is intentional; old versions have numbered access, not the v42 footprint.
		old.unlocked_level = 1
		old.erase("visited")
		old.erase("waypoints")
		old.water.erase("diving")
		var first := {"industry": 5, "depots": 6, "production": 6, "water": 7, "freight": 10, "world_seed": 11,
				"merchants": 14, "power": 15, "ecology": 16, "trade": 17, "remediation": 21, "planet": 21, "journal": 22}
		for key in first:
			if version < first[key]:
				old.erase(key)
		if version >= 16:
			old.ecology = {"version": 1, "stock": {}, "plots": {}}
		if version < 18 and old.has("industry"):
			old.industry.erase("bench_level")
		if version == 3:
			old.pollution = sim.state.pollution.to_array()
			for key in ["regions", "generator_version", "unlocked_level", "gate_inside", "base_capacity", "buff_timer"]:
				old.erase(key)
		_fixture(SaveManager.SAVE, old)
		var original_sha := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
		var job := SaveManager.prepare_continue(1, START)
		if not job.ok:
			_check("无法准备旧档 v%d" % version, false)
			continue
		var ticket := _ticket(job)
		var ready := SaveManager.commit_continue(ticket, job.simulation)
		_check("v%d 首开只初始化，旧 saved_at 不产生收益" % version,
			ready.ok and job.source.last_wall_time == null and ticket.plan.code == &"initialize"
			and _raw().last_wall_time == START and _raw().tick == 0 and ready.simulation.state.materials == {"metal": 2}
			and SaveManager._read(1, SaveManager.BACKUP).schema_version == version
			and original_sha == FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP))
			and original_sha == FileAccess.get_sha256(SaveManager.path("pre_migration/" + original_sha + ".json")))
