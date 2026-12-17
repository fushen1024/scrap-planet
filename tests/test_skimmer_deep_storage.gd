extends SceneTree

## T（534a2e4）隔离实走：二区 t8861，首艇仍有第四桶，本步恢复供电。
## Q 的旧炉取既有同字节夹具。测试永远复制到隔离目录，不修改原件。
const LEGACY := "res://tests/fixtures/skimmer_v30.json"
const DIGEST := "85e106c450e28b94ccd1cba2c1518b9a8b75839db553c28523c31c8e78bf8863"
const STOVE := "res://tests/fixtures/auxiliary_v28.json"
const STOVE_DIGEST := "6533838d6da8e9a6a31bbc8bd9824945169fc12739dcf98ac85769e4ce8dce80"
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const SEED := 38157
const START := 1700000000
const ROTOR := "precision_rotor/4"
const FIRST := "water_-35_26"
const WRECK := {"wet_wreck": 1}
const PARTS := {"metal": 4, "plastic": 1}
const EXPECTED := 17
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
	_stove()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == EXPECTED else 1)


func _reject(data: Dictionary, expected := &"invalid_save") -> bool:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	var before := sim.snapshot()
	var result := sim.restore(data)
	return not result.ok and result.code == expected and result.events.is_empty() and sim.snapshot() == before


func _finish(job) -> Dictionary:
	var result: Dictionary = job.progress()
	for frame in 420:
		if result.phase != &"running":
			break
		result = job.pump()
	return result


func _cold(seconds: int) -> Dictionary:
	var job := Settlement.new()
	job.begin(1, START + seconds)
	return _finish(job)


func _write(name: String, row: Dictionary) -> bool:
	if not SaveManager.is_test_directory() or name not in [SaveManager.SAVE, SaveManager.BACKUP]:
		return false
	var f := FileAccess.open(SaveManager.path(name), FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(row, "", true, true))
	f.close()
	return true


func _isolate(legacy: String, pin: String) -> bool:
	SaveManager.use_test_directory()
	var path := SaveManager.path(SaveManager.SAVE)
	return SaveManager.is_test_directory() and FileAccess.get_sha256(legacy) == pin \
		and DirAccess.copy_absolute(ProjectSettings.globalize_path(legacy), ProjectSettings.globalize_path(path)) == OK \
		and FileAccess.get_sha256(path) == pin


func _ship(raw: Dictionary, change: Dictionary) -> Dictionary:
	var other := raw.duplicate(true)
	other.skimmer.merge(change, true)
	return other


func _deep(raw: Dictionary, value: Variant) -> Dictionary:
	return _ship(raw, {"deep": value})


func _legacy() -> void:
	if not _check("只复制已核的 T 原版水站和艇货", _isolate(LEGACY, DIGEST)):
		return
	var before := SaveManager._read(1, SaveManager.SAVE)
	var entry := _cold(0)
	if not _check("同秒回访二区原船，水站三桶余59步，第四桶等泊", before.schema_version == 30
			and entry.phase == &"done" and entry.report.is_empty() and not SaveManager.recovered
			and before.level_id == 2 and before.tick == 8861 and before.last_wall_time == START
			and before.water.input.wet_drum == 3 and before.water.job.remaining == 59
			and before.skimmer.phase == "blocked" and before.skimmer.cargo.wet_drum == 1):
		return
	var raw: Dictionary = entry.simulation.snapshot()
	_check("升版保留完整浅水艇，不暗赠潜航装备或重开任务", raw.schema_version == WorldState.SCHEMA_VERSION
		and raw.schema_version >= 31 and not raw.skimmer.has("deep") and raw.water.equipment == WorldState.Water.SURFACE
		and JSON.parse_string(JSON.stringify(raw.skimmer)) == before.skimmer and entry.simulation._automation_idle_until(9000) == 8861)
	var receipt := {"rotor": ROTOR, "upgraded_tick": 7057}
	_check("旧 v30 拒深水改造，连空键也不接受", _reject(_deep(before, receipt))
		and _reject(_deep(before, null)) and _reject(_deep(before, {})))
	var first := raw.duplicate(true)
	first.regions["1"]["deep"] = receipt
	var water := raw.duplicate(true)
	water.water["deep"] = receipt
	_check("顶层和全局水域不能另托管转子", _reject(before.merged({"deep": null}))
		and _reject(raw.merged({"deep": receipt})) and _reject(water))
	_check("已核验首区行也不能夹带改造", _reject(first))
	_check("非法扩展字段为损坏，未来整数版本保护原件", _reject(_deep(raw, receipt.merged({"version": 1})))
		and _reject(_deep(raw, receipt.merged({"version": 2.5})))
		and _reject(_deep(raw, receipt.merged({"version": true})))
		and _reject(_deep(raw, receipt.merged({"version": 2})), &"unsupported_save_version"))
	var after := _cold(238)
	if not _check("原版真实二百三十八秒只清完浅水目标，精确十一拾十二卸十批", after.phase == &"done"
			and after.report.get("skimmer_collected") == 11 and after.report.get("skimmer_unloaded") == 12
			and after.report.processed == 10 and after.report.shipped == 0 and after.report.material_delta.is_empty()):
		return
	var actual: Dictionary = after.simulation.snapshot()
	_check("T 站产物36、待拆三件，未改造无深货，不改总库", actual.tick == 16001 and actual.water.taken.size() == 15
		and actual.water.output == {"metal": 6, "plastic": 18, "organic": 12}
		and actual.water.input == {"wet_drum": 1, "wet_net": 2} and actual.water.job.is_empty()
		and actual.skimmer.cargo.is_empty() and not actual.skimmer.has("deep")
		and actual.materials == raw.materials and FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP)) == DIGEST)
	var jump := _cold(238 + 43201)
	if not _check("真满站获准跳时，仍只记实际十二小时和最新检查点", jump.phase == &"done" and jump.capped
			and jump.completed_ticks == 1296000 and jump.report.processed == 0 and jump.report.material_delta.is_empty()
			and not jump.report.has("skimmer_collected") and not jump.report.has("skimmer_unloaded")
			and SaveManager._read(1, SaveManager.SAVE).last_wall_time == START + 238 + 43201):
		return
	var done: Dictionary = jump.simulation.snapshot()
	_check("等待期原件不变，艇与电网同钟且下一帧正常", done.tick == 1312001
		and done.power.grid.last_tick == done.tick and done.water == actual.water and done.skimmer == actual.skimmer
		and jump.simulation._advance_automation(done.tick, done.tick + 1).ok and _cold(238 + 43201).report.is_empty()
		and FileAccess.get_sha256(LEGACY) == DIGEST)
	var disk := SaveManager._read(1, SaveManager.SAVE)
	var future := _deep(disk, {"version": 2})
	_check("备份含未来子协议也保护整槽", _write(SaveManager.BACKUP, future) and SaveManager.slots()[0].status == "future"
		and not SaveManager.start_slot(1, "replace").ok)
	_check("主档含未来子协议拒退回真备份", _write(SaveManager.BACKUP, before) and _write(SaveManager.SAVE, future)
		and SaveManager.slots()[0].status == "future" and not _cold(0).ok)
	_check("仅已知改造字段损坏时才可恢复原版有效备份", _write(SaveManager.SAVE, _deep(disk, null))
		and SaveManager.slots()[0].status == "backup" and _cold(0).ok and SaveManager.recovered)


func _stove() -> void:
	if not _check("旧藻炉真实 v28 夹具逐字复制", _isolate(STOVE, STOVE_DIGEST)):
		return
	var row := _cold(10)
	if not _check("旧炉余299不重扣，末尾一份有机续炉", row.phase == &"done" and row.report.produced == 3
			and row.report.get("fuel_used") == {"organic": 1} and row.report.material_delta == {"metal": -6, "plastic": -3, "organic": -1}):
		return
	var raw: Dictionary = row.simulation.snapshot()
	_check("旧炉未改水域、未建船，精确余量和续存", raw.tick == 29049 and raw.power.grid.fuel.region_01 == 299
		and raw.production.job.remaining == 50 and not raw.has("skimmer") and _cold(10).report.is_empty()
		and FileAccess.get_sha256(STOVE) == STOVE_DIGEST)
