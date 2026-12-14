extends SceneTree

## H2 首通回执只随真实存档事务交付。临界态复用核心集成测试的清场、种群和治理夹具。
const Fixture := preload("res://tests/test_planet_integration.gd")
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const START := 1700000000
const EXPECTED := 39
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
	_legacy()
	_online()
	_offline()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == EXPECTED else 1)


func _digest(name := SaveManager.SAVE) -> String:
	return FileAccess.get_sha256(SaveManager.path(name))


func _event(events: Array) -> Dictionary:
	for item in events:
		if item.type == &"planet_restored":
			return item
	return {}


func _restore(data: Dictionary) -> Simulation:
	SaveManager.use_test_directory()
	var source := Simulation.new()
	if not source.restore(data).ok or not SaveManager.save(source):
		return null
	var opened := SaveManager.start_slot(1, "continue")
	return opened.get("simulation")


func _install(sim: Simulation) -> Dictionary:
	var quote := sim.query({"kind": "remediation_quote", "filter": "filter/0"})
	return _event(sim.submit({"type": "install_filter", "payload": quote}).events)


func _deny(sim: Simulation, event: Dictionary) -> bool:
	var original := _digest()
	var result := SaveManager.confirm_ending(sim, event)
	return not result.ok and result.archive.is_empty() and _digest() == original


func _legacy() -> void:
	var started := SaveManager.start_slot(1, "new")
	if not _check("创建旧版迁移夹具", started.ok):
		return
	var raw := SaveManager._read(1, SaveManager.SAVE)
	raw.erase("planet")
	raw.erase("remediation")
	raw.erase("journal")
	raw.schema_version = 20
	var fd := FileAccess.open(SaveManager.path(SaveManager.SAVE), FileAccess.WRITE)
	fd.store_string(JSON.stringify(raw, "", true, true))
	fd.close()
	var job := Settlement.new()
	var result := job.begin(1, START + 1)
	if result.phase == &"running":
		result = _finish(job)
	_check("旧版迁移无补赠首通、无历史重播", result.phase == &"done" and result.archive.is_empty()
		and result.simulation.snapshot().planet.completed_tick == -1)


func _online() -> void:
	var source := Fixture.near_end("filter")
	if not _check("真实二十区和水域仅差第十六区治理", source != null):
		return
	var before := source.snapshot()
	var sim := _restore(before)
	if not _check("落盘临界档以同一会话开启", sim != null):
		return
	var stale := Simulation.new()
	if not _check("同一槽同一代额外读取但不替换世界", SaveManager.load_into(stale)):
		return
	var original := _digest()
	var event := _install(sim)
	if not _check("真实安装触发首达但尚未保存", not event.is_empty() and original == _digest()):
		return
	var copy := Simulation.new()
	_check("复制同一临界档和事件不取得持久化签名", copy.restore(sim.snapshot()).ok and _deny(copy, event))
	var bad := event.duplicate(true)
	bad.tick += 1
	_check("拒绝时间不一致事件", _deny(sim, bad))
	bad = event.duplicate(true)
	bad.payload.world_seed += 1
	_check("拒绝别的种子及空事件", _deny(sim, bad) and _deny(sim, {}))
	var dir := DirAccess.open(SaveManager.directory)
	_check("阻断写入不签发回执", dir.make_dir(SaveManager.TEMP) == OK and _deny(sim, event))
	_check("恢复原世界并重新绑定会话", SaveManager.rollback_unwritten(sim, before)
		and sim.snapshot().planet.completed_tick == -1 and dir.remove(SaveManager.TEMP) == OK)
	event = _install(sim)
	var result := SaveManager.confirm_ending(sim, event)
	if not _check("真实重新安装且落盘后才交付首通", result.ok and not result.archive.is_empty()
			and result.archive == sim.query({"kind": "planet"}).archive and original != _digest()):
		return
	var tick: int = result.archive.tick
	result.archive.clear()
	_check("回执是深拷贝，同一事件不可重放", not sim.snapshot().planet.archive.is_empty()
		and _deny(sim, event) and not SaveManager.rollback_unwritten(sim, before))
	_check("主备文件同为已确认的同一个首通", _digest() == _digest(SaveManager.BACKUP))
	var committed := _digest()
	_check("先前读取的同代未达档不能用普通保存抹掉首通", not SaveManager.save(stale) and _digest() == committed)
	var reload := SaveManager.start_slot(1, "continue")
	_check("同一槽重开只读档案，旧对象和重放均作废", reload.ok and _deny(sim, event)
		and _deny(reload.simulation, event) and reload.simulation.snapshot().planet.completed_tick == tick)
	SaveManager._checked.clear()
	_check("清空进程缓存后，合法已达世界仍可保存", reload.ok and SaveManager.save(reload.simulation)
		and SaveManager._read(1, SaveManager.SAVE).planet.completed_tick == tick)
	# 另一个世界同种子、同一步达成，但先额外播一株。纯粹比较 tick 和种子挡不住这个冲突。
	var other := Simulation.new()
	var extra := {"world_seed": sim.state.world_seed, "level_id": 1, "species": "fiber_grass", "quantity": 1}
	var variant: bool = other.restore(before).ok and other.load_level(ConfigLoader.load_level_config(0, extra.world_seed)).ok
	variant = variant and other.submit({"type": "buy_specimen", "payload": extra}).ok
	variant = variant and other.submit({"type": "introduce_species", "payload": extra}).ok
	variant = variant and other.load_level(ConfigLoader.load_level_config(15, extra.world_seed)).ok
	_check("同种子同一步不同的真实首达档案不能替换", variant and not _install(other).is_empty()
		and other.snapshot().planet.completed_tick == tick and other.snapshot().planet != reload.simulation.snapshot().planet
		and not SaveManager.save(other))
	var backup := _digest(SaveManager.BACKUP)
	_save_broken_main()
	SaveManager._checked.clear()
	_check("损坏主档时未达副本也不能覆盖唯一完成备份", not SaveManager.save(source)
		and _digest(SaveManager.BACKUP) == backup)
	var replacement := SaveManager.start_slot(1, "replace", sim.state.world_seed)
	_check("主动替换可另起同种子新局", replacement.ok and replacement.simulation.snapshot().planet.completed_tick == -1)
	var old := SaveManager.start_slot(1, "restore")
	_check("主动恢复旧局保留历史而不重播", old.ok and old.simulation.snapshot().planet.completed_tick == tick
		and _deny(old.simulation, event))
	var vacant := SaveManager.start_slot(2, "new", sim.state.world_seed)
	_check("其他同种子槽可以独立保存，不复用旧历史", vacant.ok and SaveManager.save(vacant.simulation)
		and vacant.simulation.query({"kind": "planet_archive"}).is_empty())
	sim = _restore(before)
	event = _install(sim)
	var spare := SaveManager.start_slot(2, "new", sim.state.world_seed)
	_check("即使种子相同，切槽后旧事件不得写入新槽", spare.ok and _deny(sim, event))
	sim = _restore(before)
	event = _install(sim)
	_check("普通保存先成功，原会话允许确认一次", SaveManager.save(sim)
		and SaveManager.confirm_ending(sim, event).ok and _deny(sim, event))
	sim = _restore(before)
	event = _install(sim)
	var competing := Simulation.new()
	_check("同槽同秒被另一世界重写，旧事件失效", SaveManager.load_into(competing)
		and SaveManager.save(competing) and _deny(sim, event))


func _finish(job: RefCounted) -> Dictionary:
	var result: Dictionary = job.progress()
	for index in 100:
		if result.phase != &"running":
			break
		result = job.pump()
	return result


func _offline() -> void:
	var source := Fixture.near_end("growth")
	if not _check("真实西部水域鱼群缺一条", source != null):
		return
	source.advance_to(2699)
	var sim := _restore(source.snapshot())
	if not _check("临界生长存档有效", sim != null and sim.snapshot().planet.completed_tick == -1):
		return
	var original := _digest()
	var job := Settlement.new()
	var result := job.begin(1, START + 3)
	_check("预备候选不交付", result.phase == &"running" and result.archive.is_empty())
	result = job.pump()
	_check("第一片已经真实达成但未落盘不交付", result.phase == &"running" and result.archive.is_empty()
		and job._candidate.snapshot().planet.completed_tick == 2700 and _digest() == original)
	_check("取消废弃候选与回执", job.cancel().archive.is_empty() and job.pump().archive.is_empty()
		and _digest() == original and sim.snapshot().planet.completed_tick == -1)
	job = Settlement.new()
	job.begin(1, START + 3)
	job.pump()
	var dir := DirAccess.open(SaveManager.directory)
	dir.make_dir(SaveManager.TEMP)
	result = _finish(job)
	_check("最后一步落盘失败，没有报告或档案", result.phase == &"failed" and result.archive.is_empty()
		and result.report.is_empty() and _digest() == original and dir.remove(SaveManager.TEMP) == OK)
	job = Settlement.new()
	job.begin(1, START + 3)
	job.pump()
	SaveManager.save(sim)
	result = _finish(job)
	_check("源档已变化，旧候选不交付", result.phase == &"failed" and result.archive.is_empty())
	job = Settlement.new()
	job.begin(1, START + 3)
	result = _finish(job)
	if not _check("首个成功终态包含首次达成步而非结算目标步", result.phase == &"done"
			and result.archive.get("tick") == 2700 and result.simulation.state.tick == 2789
			and result.report.credited_seconds == 3):
		return
	_check("首个终态以外没有重复领取入口", job.progress().archive.is_empty()
		and job.pump().archive.is_empty() and job.cancel().archive.is_empty())
	var disk := SaveManager._read(1, SaveManager.SAVE)
	_check("档案和离线水位同份写盘，主备一致", disk.last_wall_time == START + 3
		and disk.planet.completed_tick == 2700 and _digest() == _digest(SaveManager.BACKUP))
	result.archive.clear()
	_check("清空回执不改首达记录", result.simulation.snapshot().planet.archive.tick == 2700)
	job = Settlement.new()
	_check("同时重开无二次弹出", job.begin(1, START + 3).archive.is_empty())
	job = Settlement.new()
	job.begin(1, START + 4)
	result = _finish(job)
	_check("下次有离线进度也只读档案", result.phase == &"done" and result.archive.is_empty()
		and result.simulation.snapshot().planet.completed_tick == 2700)
	_save_broken_main()
	job = Settlement.new()
	result = job.begin(1, START + 3)
	_check("主档损坏后从受保护备份恢复，不二次首通", result.phase == &"done" and SaveManager.recovered
		and result.archive.is_empty() and result.simulation.snapshot().planet.completed_tick == 2700)


func _save_broken_main() -> void:
	var file := FileAccess.open(SaveManager.path(SaveManager.SAVE), FileAccess.WRITE)
	file.store_string("{}")
	file.close()
