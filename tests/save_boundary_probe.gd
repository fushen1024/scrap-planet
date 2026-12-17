extends SceneTree

## AY 专用。仅父脚本构造的全新隔离副本可进入，不在真实游戏、旧存档或普通测试目录运行。
const Fixture := preload("res://tests/test_planet_integration.gd")
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const START := 1700000000
const FILES := [SaveManager.SAVE, SaveManager.BACKUP, SaveManager.TEMP, SaveManager.PREVIOUS]
var profile := ""
var mode := ""
var locks: Array[FileAccess] = []
var valid := true


func _init() -> void:
	mode = OS.get_environment("AY_MODE")
	profile = OS.get_environment("APPDATA").replace("\\", "/").simplify_path()
	var project := ProjectSettings.globalize_path("res://").simplify_path().trim_suffix("/")
	var data := ProjectSettings.globalize_path("user://").simplify_path()
	if not profile.get_file().begins_with("run-") or not data.begins_with(profile + "/") \
			or not profile.get_base_dir().get_file().begins_with("ay-replay-") \
			or profile.get_base_dir() != project.get_base_dir() or OS.get_name() != "Windows" \
			or mode not in ["control", "trace", "fallback", "deny-first", "deny-swap", "deny-rollback", "retry", "readonly"]:
		quit(1)
		return
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory() or not _prepare() or not _capture("before") or not _verify() or not valid:
		quit(2)
		return
	print("AY OK ", mode)
	quit(0)


func _prepare() -> bool:
	if mode != "control":
		for name in FILES:
			var src := profile.path_join("input").path_join(name)
			if FileAccess.file_exists(src) and DirAccess.copy_absolute(src, ProjectSettings.globalize_path(SaveManager.path(name))) != OK:
				return false
		return SaveManager.has_save()
	# 已清场、少一条鱼的合成临界档。前代 P 早一秒；O 多两罐待回收，下一步才达成。
	var sim := Fixture.near_end("growth")
	if not sim:
		return false
	sim.advance_to(2690)
	if not SaveManager.set_test_time(START - 1) or not SaveManager.save(sim):
		return false
	sim.advance_to(2699)
	sim.state.facilities.values()[0].input = {"crushed_can": 2}
	if not SaveManager.set_test_time(START) or not SaveManager.save(sim):
		return false
	return DirAccess.copy_absolute(ProjectSettings.globalize_path(SaveManager.path(SaveManager.BACKUP)),
		ProjectSettings.globalize_path(SaveManager.path(SaveManager.PREVIOUS))) == OK


func _capture(label: String) -> bool:
	var folder := profile.path_join(label)
	if DirAccess.make_dir_absolute(folder) != OK:
		return false
	for name in FILES:
		var src := ProjectSettings.globalize_path(SaveManager.path(name))
		if FileAccess.file_exists(src) and DirAccess.copy_absolute(src, folder.path_join(name)) != OK:
			return false
	return true


func _hold(name: String) -> void:
	var file := FileAccess.open(SaveManager.path(name), FileAccess.READ)
	if file == null:
		valid = false
	else:
		locks.append(file)


func _hook(label: String) -> void:
	# 仅临时跟踪副本含调用点。读句柄只在本进程持有，禁止替换，不改返回码。
	if not _capture(label):
		valid = false
	if label == "verified" and mode == "deny-first":
		_hold(SaveManager.SAVE)
	if label == "rotated" and mode in ["deny-swap", "deny-rollback"]:
		_hold(SaveManager.TEMP)
		if mode == "deny-rollback":
			_hold(SaveManager.BACKUP)


func _settle(now: int) -> Dictionary:
	if not SaveManager.set_test_time(now):
		return {}
	var job := Settlement.new()
	var result := job.begin(1, now)
	for step in 64:
		if result.phase != &"running":
			break
		if not result.report.is_empty() or not result.archive.is_empty() or result.simulation != null:
			return {}
		result = job.pump()
	if not job.progress().archive.is_empty() or not job.pump().archive.is_empty():
		return {}
	return result


func _digests() -> Array:
	var result := []
	for name in FILES:
		var path := SaveManager.path(name)
		result.append(FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "-")
	return result


func _verify() -> bool:
	var armed := mode not in ["control", "retry", "readonly"]
	if armed:
		Engine.set_meta(&"ay_hook", Callable(self, "_hook"))
	var initial := _settle(START + 3)
	for file in locks:
		file.close()
	if armed:
		Engine.remove_meta(&"ay_hook")
	if mode.begins_with("deny-"):
		return initial.get("phase") == &"failed" and initial.code == &"commit_failed" \
			and initial.report.is_empty() and initial.archive.is_empty() and initial.simulation == null \
			and locks.size() == (2 if mode == "deny-rollback" else 1) and _capture("failed")
	if initial.get("phase") != &"done" or not _capture("settled"):
		return false
	if mode == "readonly":
		if not initial.archive.is_empty() or not initial.report.is_empty() or initial.credited_seconds != 0:
			return false
	elif initial.archive.get("tick") != 2700 or initial.report.get("processed") != 1 \
			or initial.credited_seconds != 3 or initial.completed_ticks != 90:
		return false
	var world: Dictionary = initial.simulation.snapshot()
	if world.tick != 2789 or world.planet.archive.get("tick") != 2700 or world.facilities[0].output.get("metal") != 2:
		return false
	var digest := _digests()
	for now in [START + 3, START - 10]:
		var reopened := _settle(now)
		if reopened.get("phase") != &"done" or not reopened.archive.is_empty() or not reopened.report.is_empty() \
				or reopened.simulation.snapshot() != world or _digests() != digest:
			return false
	var later := _settle(START + 4)
	if later.get("phase") != &"done" or later.credited_seconds != 1 or later.completed_ticks != 30 \
			or not later.archive.is_empty() or later.simulation.snapshot().planet.archive != world.planet.archive \
			or not _capture("later"):
		return false
	var out := FileAccess.open(profile.path_join("summary.json"), FileAccess.WRITE)
	if out == null:
		return false
	var summary := {"world": JSON.stringify(world, "", true, true).sha256_text(),
		"archive": initial.archive, "report": initial.report}
	return out.store_string(JSON.stringify(summary, "", true, true))
