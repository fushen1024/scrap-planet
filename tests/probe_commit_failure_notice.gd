extends SceneTree

## BI / 07.2，Windows 独立专项。只在一次性测试配置中持有自己的只读句柄，
## 不替换文件 API，不强杀进程。平台未复现 P 消失就失败，不能当作跨平台回归。
const Slots := preload("res://scenes/game/save_slots.gd")
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const START := 1700000000
const EXPECTED := 24
const RETRY := "保存失败，原进度可重试"
const RESELECT := "主档或备份未确认，请重新选档"
var menu: Slots
var passed := 0
var failed := 0
var selections := 0
var selected: Simulation


func _init() -> void:
	var profile := OS.get_environment("APPDATA").replace("\\", "/").simplify_path()
	if OS.get_name() != "Windows" or not profile.get_file().begins_with("bi-proof-") \
			or not ProjectSettings.globalize_path("user://").simplify_path().begins_with(profile + "/"):
		print("需要 Windows 独立的 bi-proof-* 测试配置")
		quit(2)
		return
	call_deferred("_run")


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _frame() -> void:
	await process_frame
	await process_frame


func _pump() -> void:
	for i in 64:
		if menu.offline.phase != &"running":
			return
		menu.pump_offline()


func _path(name: String) -> String:
	return SaveManager._file(1, name)


func _digests() -> Array:
	var out := []
	for name in [SaveManager.SAVE, SaveManager.BACKUP, SaveManager.PREVIOUS]:
		var path := _path(name)
		out.append(FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "-")
	return out


func _prepare(resume: bool) -> Dictionary:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory() or not SaveManager.set_test_time(START):
		return {}
	var original := SaveManager.start_slot(1, "new", 38157)
	if not original.ok:
		return {}
	original.simulation.advance_to(13)
	if not SaveManager.save(original.simulation):
		return {}
	var fresh := SaveManager.start_slot(1, "replace", 2024)
	if not fresh.ok:
		return {}
	var sim: Simulation = fresh.simulation
	sim.advance_to(27)
	if resume:
		var ticket := SaveManager.suspend(sim)
		return {"sim": sim, "lease": ticket.lease} if ticket.ok else {}
	if not SaveManager.save(sim):
		return {}
	# 从另一个活动槽打开 1 号槽，验证分支用的是来源槽而不是 active_slot。
	var other := SaveManager.start_slot(2, "new", 0)
	return {"sim": other.simulation} if other.ok else {}


func _case(resume: bool) -> void:
	var label := "热恢复 / 暂存目录阻写" if resume else "冷继续 / Windows 拒绝首换名"
	selections = 0
	selected = null
	var setup := _prepare(resume)
	if not _check(label + "：建立正式槽", not setup.is_empty() and SaveManager.set_test_time(START + 3)):
		return
	var prior := _digests()
	var revision := SaveManager._revision(1)
	var other := SaveManager._revision(2)
	var generation := SaveManager.current_generation()
	var current := SaveManager.active_slot
	var original: Dictionary = setup.sim.snapshot()
	var main := SaveManager._read(1, SaveManager.SAVE)
	var backup := SaveManager._read(1, SaveManager.BACKUP)
	var archive := SaveManager._read(1, SaveManager.PREVIOUS)
	if not _check(label + "：主档 27 步、备份 0 步、手动旧档另一种子 13 步",
			not revision.is_empty() and current == (1 if resume else 2)
			and main.world_seed == 2024 and main.tick == 27 and main.last_wall_time == START
			and backup.world_seed == 2024 and backup.tick == 0 and backup.last_wall_time == START
			and archive.world_seed == 38157 and archive.tick == 13 and not prior.has("-") and not prior.has("")):
		return
	menu.hide()
	if resume:
		menu.start_live_resume(setup.sim, setup.lease)
	else:
		menu.open()
		menu.tap(menu.slot_rect(1).get_center())
	await _frame()
	var job := menu._job
	if not _check(label + "：提交前已绘制，候选尚不可见", job != null and menu.offline.drawn
			and job.progress().phase == &"running" and job.progress().simulation == null):
		return
	var held: FileAccess
	var temp := _path(SaveManager.TEMP)
	if not resume:
		held = FileAccess.open(_path(SaveManager.SAVE), FileAccess.READ)
	var blocked := DirAccess.make_dir_absolute(temp) == OK if resume else held != null
	if not _check(label + "：只在本测试槽制造真实阻断", blocked and SaveManager._revision(1) == revision):
		return
	_pump()
	if held:
		held.close()
	var result := job.progress()
	var after := _digests()
	var temp_hash := ""
	var physical := false
	if resume:
		physical = DirAccess.dir_exists_absolute(temp) and after == prior and SaveManager._revision(1) == revision
	else:
		var staged := SaveManager._read(1, SaveManager.TEMP)
		temp_hash = FileAccess.get_sha256(temp) if FileAccess.file_exists(temp) else ""
		physical = after == [prior[0], "-", prior[2]] and not DirAccess.dir_exists_absolute(_path(SaveManager.BACKUP)) \
			and SaveManager._revision(1) != revision and not temp_hash.is_empty() and staged.get("tick") == 117 \
			and staged.get("last_wall_time") == START + 3
	print(label, " S/B/A before=", prior, " after=", after, " T=", temp_hash, " error=", result.error)
	_check(label + "：实盘布局与故障一致", physical)
	_check(label + "：失败不交付候选、收益或首达", not result.ok and result.phase == &"failed"
		and result.code == &"commit_failed" and result.simulation == null and result.report.is_empty()
		and result.archive.is_empty() and job.pump() == result and job.cancel() == result)
	_check(label + "：不切会话、不推进活跃世界、不动另一槽", generation == SaveManager.current_generation()
		and SaveManager.active_slot == current and SaveManager._revision(2) == other
		and setup.sim.snapshot() == original and selections == 0 and not SaveManager.recovered)
	var expected := RETRY if resume else RESELECT
	_check(label + "：选档页原样显示对应的短提示", result.error == expected and menu._notice == expected
		and menu.visible and not menu._busy and menu._job == null and menu.offline.report.is_empty()
		and menu.archive.is_empty() and menu._face.get_string_size(expected, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x <= 210)
	await _frame()
	menu.tap(menu.slot_rect(1).get_center())
	_check(label + "：首触只关闭提示", menu.visible and menu._notice.is_empty() and not menu._busy
		and menu._job == null and selections == 0 and after == _digests())
	if resume:
		# 只挪开本场景新建的空阻断目录，绝不删除存档。
		if DirAccess.open(SaveManager.directory).rename(SaveManager.TEMP, "closed-temp-test") != OK:
			return
	menu.tap(menu.slot_rect(1).get_center())
	await _frame()
	_pump()
	var saved := SaveManager._read(1, SaveManager.SAVE)
	var final := _digests()
	if not _check(label + "：主动重选仅结算 90 步一次", selections == 1 and selected != null
			and selected.state.tick == 117 and menu.offline.report.get("credited_seconds") == 3
			and saved.tick == 117 and saved.last_wall_time == START + 3 and SaveManager.active_slot == 1):
		return
	_check(label + "：主档提交后轮换 O，保留手动旧档", final[1] == prior[0] and final[2] == prior[2]
		and not FileAccess.file_exists(temp) and (resume or final[0] == temp_hash))
	var same := Settlement.new().begin(1, START + 3)
	_check(label + "：同钟继续不重发", same.ok and same.phase == &"done" and same.simulation.state.tick == 117
		and same.credited_seconds == 0 and same.report.is_empty() and same.archive.is_empty() and _digests() == final)


func _run() -> void:
	menu = Slots.new()
	root.add_child(menu)
	menu.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	menu.selected.connect(func(sim: Simulation):
		selections += 1
		selected = sim)
	await _case(true)
	await _case(false)
	menu.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed != 0 or passed != EXPECTED))
