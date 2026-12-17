extends "res://tests/test_regions.gd"

## 仅显式新建和替换开启指引。真实首区清扫产生里程碑，普通保存不得倒退该槽的首达记录。
const EXPECTED := 21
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
	_slots()
	for version in [19, 21]:
		_legacy(version)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if not failed and passed == EXPECTED else 1)


func _journal() -> Dictionary:
	return sim.query({"kind": "journal"})


func _guide(enable: bool) -> bool:
	return sim.submit({"type": "set_guide", "payload": {"world_seed": sim.state.world_seed,
		"enabled": enable}}).ok


func _digest() -> String:
	return FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))


func _slots() -> void:
	sim.setup(ConfigLoader.load_level_config(0))
	_check("普通构造或独立预览不自动弹指引", _journal().get("guide_enabled") == false)
	sim = SaveManager.start_slot(1, "new").simulation
	var raw := SaveManager._read(1, SaveManager.SAVE)
	if not _check("显式新建在首次落盘即开启指引", raw.has("journal") and raw.journal.guide_enabled
			and raw.journal.entries.is_empty() and _journal().guide_enabled):
		return
	var stale := Simulation.new()
	_check("设置变更只写当前槽", SaveManager.load_into(stale) and _guide(false) and SaveManager.save(sim))
	var before := _digest()
	_check("旧会话不能把已关闭的指引改回", not SaveManager.save(stale) and before == _digest())
	sim = SaveManager.start_slot(1, "continue").simulation
	_check("重开保留关闭状态", not _journal().guide_enabled and _journal().entries.is_empty())
	if not _check("保留写档前的同代世界副本", SaveManager.load_into(stale)):
		return
	if not _check("真实摇杆与卸货加工产生可追溯的首次事件", _run_region(false, true)
			and _journal().entries.has("waste_collected") and SaveManager.save(sim)):
		return
	var earned: Dictionary = _journal().entries
	before = _digest()
	_check("同代并发保存不能抹去里程碑", not SaveManager.save(stale) and _digest() == before)
	var current := sim
	# A load_into shadow is intentionally read-only for steering. Replay real actions on an independent
	# valid simulation of the pre-award snapshot, then test the persistent-history guard itself.
	var older_backup := FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP))
	sim = Simulation.new()
	var replayed: bool = sim.restore(stale.snapshot()).ok
	sim.advance_to(7)
	_check("重新游玩同一地区的另一个首次时间不可覆盖", replayed and _run_region(false, true)
		and _journal().entries.waste_collected.tick != earned.waste_collected.tick
		and Simulation.new().restore(sim.snapshot()).ok
		and not SaveManager.save(sim) and _digest() == before
		and FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP)) == older_backup)
	sim = current
	SaveManager._checked.clear()
	_check("清空缓存后可继续存原历史并修改指引", _guide(true) and SaveManager.save(sim)
		and _guide(false) and SaveManager.save(sim) and _journal().entries == earned)
	var fd := FileAccess.open(SaveManager.path(SaveManager.SAVE), FileAccess.WRITE)
	fd.store_string("{}")
	fd.close()
	var backup := FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP))
	_check("主档损坏时保护唯一有效备份的记录", not SaveManager.save(stale)
		and FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP)) == backup)
	var again := SaveManager.start_slot(1, "continue")
	if not _check("备份恢复保留真实指引和历史", again.ok and SaveManager.recovered
			and again.simulation.snapshot().journal.guide_enabled and again.simulation.snapshot().journal.entries == earned):
		return
	sim = again.simulation
	_check("备份恢复后正常存盘", _guide(false) and SaveManager.save(sim))
	var new_slot := SaveManager.start_slot(1, "replace", sim.state.world_seed)
	_check("主动替换可另起同种子新局并开启指引", new_slot.ok
		and new_slot.simulation.snapshot().journal.guide_enabled and new_slot.simulation.snapshot().journal.entries.is_empty())
	var old := SaveManager.start_slot(1, "restore")
	_check("主动撤销替换取回原指引开关与原里程碑", old.ok
		and not old.simulation.snapshot().journal.guide_enabled and old.simulation.snapshot().journal.entries == earned)


func _legacy(version: int) -> void:
	SaveManager.use_test_directory()
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	var raw := sim.snapshot()
	raw.erase("journal")
	raw.schema_version = version
	raw.unlocked_level = 1
	raw.erase("visited")
	raw.erase("waypoints")
	raw.water.erase("diving")
	raw.last_wall_time = START
	raw.saved_at = START
	if version < 21:
		raw.erase("remediation")
		raw.erase("planet")
		raw.ecology = {"version": 1, "plots": {}, "stock": {}}
	var fd := FileAccess.open(SaveManager.path(SaveManager.SAVE), FileAccess.WRITE)
	fd.store_string(JSON.stringify(raw, "", true, true))
	fd.close()
	var loaded := SaveManager.start_slot(1, "continue")
	if not _check("v%d 原版结构可加载，不假冒新建" % version, loaded.ok):
		return
	sim = loaded.simulation
	_check("v%d 不倒填历史、不默认打开引导" % version, not _journal().get("guide_enabled", true)
		and _journal().get("entries", {"invalid": true}).is_empty())
	var original := _digest()
	_check("v%d 主动开启后重读仍生效" % version, _guide(true) and SaveManager.save(sim)
		and SaveManager.start_slot(1, "continue").simulation.query({"kind": "journal"}).guide_enabled
		and FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP)) == original
		and FileAccess.get_sha256(SaveManager.path("pre_migration/" + original + ".json")) == original)
