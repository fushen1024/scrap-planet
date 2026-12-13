extends SceneTree

const Slots := preload("res://scenes/game/save_slots.gd")
var passed := 0
var failed := 0
var picked: Simulation
var cancelled := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _write(file: String, content: String) -> void:
	var f := FileAccess.open(file, FileAccess.WRITE)
	f.store_string(content)
	f.close()


func _legacy() -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	sim.unlocked_level = 11
	sim.load_level(ConfigLoader.load_level_config(9))
	sim.state.add_materials({"metal": 17})
	var original := sim.snapshot()
	original.schema_version = 8
	original.saved_at = 1797114578
	_write(SaveManager.directory.path_join(SaveManager.SAVE), JSON.stringify(original, "", true, true))
	return sim


func _storage() -> void:
	_check("测试存档隔离", SaveManager.is_test_directory() and not SaveManager.has_save())
	_check("初始三个空档", SaveManager.slots().all(func(row): return row.status == "empty"))
	var old := _legacy()
	var old_path := SaveManager.path(SaveManager.SAVE)
	var old_text := FileAccess.get_file_as_string(old_path)
	var globals := SaveManager.path("settings.cfg")
	var log_dir := SaveManager.path("telemetry")
	var row: Dictionary = SaveManager.slots()[0]
	_check("旧主档按原目录显示", row.status == "ready" and row.level_id == 10 and row.unlocked == 11 and row.name == "林间深处")
	_check("不允许直接在已占用档位新开", not SaveManager.start_slot(1, "new").ok and FileAccess.get_file_as_string(old_path) == old_text)
	var restored := SaveManager.start_slot(1, "continue")
	_check("旧进度原样继续", restored.ok and restored.simulation.state.materials == old.state.materials and restored.simulation.unlocked_level == 11)
	_check("无效编号和操作拒绝", not SaveManager.start_slot(4, "new").ok and not SaveManager.start_slot(-1, "new").ok and not SaveManager.start_slot(1, "delete").ok)
	_check("空档无继续和恢复", not SaveManager.start_slot(2, "continue").ok and not SaveManager.start_slot(2, "restore").ok)
	var second := SaveManager.start_slot(2, "new")
	_check("新档落盘且没有旧进度", second.ok and SaveManager.active_slot == 2 and SaveManager.has_save() and second.simulation.unlocked_level == 1 and second.simulation.state.materials.is_empty())
	_check("设置共享，记录按槽分开", SaveManager.path("settings.cfg") == globals and SaveManager.path("telemetry") != log_dir)
	_check("拒绝前一模拟迟到的写入", not SaveManager.save(restored.simulation))
	second.simulation.state.add_materials({"plastic": 12})
	_check("第二档可写", SaveManager.save(second.simulation))
	var second_path := SaveManager.path(SaveManager.SAVE)
	var second_text := FileAccess.get_file_as_string(second_path)
	var third := SaveManager.start_slot(3, "new")
	_check("第三档与前两档互不覆盖", third.ok and SaveManager.active_slot == 3 and FileAccess.get_file_as_string(second_path) == second_text and FileAccess.get_file_as_string(old_path) == old_text)
	var full := SaveManager.slots()
	_check("满档读取不改变当前槽", full.size() == 3 and full.all(func(r): return r.status == "ready") and SaveManager.active_slot == 3)
	_check("普通保存不会被当作换档归档", not SaveManager.start_slot(2, "restore").ok)
	var fresh := SaveManager.start_slot(2, "replace")
	_check("重新开始保留前代", fresh.ok and fresh.simulation.state.materials.is_empty() and not SaveManager.slots()[1].previous.is_empty())
	fresh.simulation.state.add_materials({"metal": 9})
	_check("两次自动保存不覆盖前代", SaveManager.save(fresh.simulation) and SaveManager.save(fresh.simulation) and SaveManager.start_slot(2, "restore").simulation.state.materials == {"plastic": 12})
	_check("恢复后可以撤销", SaveManager.start_slot(2, "restore").simulation.state.materials == {"metal": 9})
	_check("切回第一档仍有原进度", SaveManager.start_slot(1, "continue").simulation.state.materials.metal == 17 and SaveManager.path(SaveManager.SAVE) == old_path)
	_write(second_path, "{")
	_check("截断自动识别备份", SaveManager.slots()[1].status == "backup" and SaveManager.active_slot == 1)
	var recovered := SaveManager.start_slot(2, "continue")
	_check("仅回退本档的备份", recovered.ok and SaveManager.recovered and recovered.simulation.state.materials == {"plastic": 12})
	SaveManager.start_slot(3, "continue")
	_write(second_path, '{"schema_version":999}')
	_write(old_path, "{")
	_check("未来版本禁止覆盖和回退", SaveManager.slots()[1].status == "future" and not SaveManager.start_slot(2, "replace").ok and not SaveManager.start_slot(2, "continue").ok)
	_check("损坏档保护，仍可操作其它档位", SaveManager.slots()[0].status == "damaged" and not SaveManager.start_slot(1, "replace").ok and SaveManager.active_slot == 3 and SaveManager.start_slot(3, "continue").ok)
	SaveManager.use_test_directory()
	_legacy()
	var root_dir := DirAccess.open(SaveManager.directory)
	root_dir.make_dir("slot_2")
	root_dir.make_dir("slot_2/" + SaveManager.TEMP)
	_check("无法创建临时文件时保留当前存档", not SaveManager.start_slot(2, "new").ok and SaveManager.active_slot == 1 and SaveManager.load_into(Simulation.new()))
	root_dir.make_dir(SaveManager.PREVIOUS + ".tmp")
	_check("无法归档时拒绝重新开始", not SaveManager.start_slot(1, "replace").ok and SaveManager.start_slot(1, "continue").simulation.state.materials.metal == 17)


func _guards() -> void:
	SaveManager.use_test_directory()
	var sim: Simulation = SaveManager.start_slot(1, "new").simulation
	sim.state.add_materials({"metal": 8})
	var written := SaveManager.save(sim)
	var main := SaveManager.path(SaveManager.SAVE)
	var backup := SaveManager.path(SaveManager.BACKUP)
	var primary_data := FileAccess.get_file_as_string(main)
	var backup_data := FileAccess.get_file_as_string(backup)
	_check("已校验主档和备份可复用", written and SaveManager._verified(1, SaveManager.SAVE) and SaveManager._verified(1, SaveManager.BACKUP))
	var future := '{"schema_version":999}'
	_write(backup, future)
	_check("外部替换备份后重新校验", not SaveManager.save(sim) and FileAccess.get_file_as_string(main) == primary_data and FileAccess.get_file_as_string(backup) == future)
	_write(backup, backup_data)
	_write(main, future)
	_check("外部替换主档后拒绝写入", not SaveManager.save(sim) and FileAccess.get_file_as_string(main) == future)
	_write(main, primary_data)
	_check("恢复校验通过的文件可再次写入", SaveManager.save(sim))
	var reset := SaveManager.start_slot(1, "replace")
	var previous := SaveManager.path(SaveManager.PREVIOUS)
	var archived := FileAccess.get_file_as_string(previous)
	var dir := DirAccess.open(SaveManager.directory)
	dir.remove(SaveManager.BACKUP)
	dir.make_dir(SaveManager.BACKUP)
	_check("恢复提交遇到故障仍保留现有主档和旧档", reset.ok and not SaveManager.start_slot(1, "restore").ok
		and FileAccess.get_file_as_string(previous) == archived and SaveManager.start_slot(1, "continue").simulation.state.materials.is_empty())
	dir.remove(SaveManager.BACKUP)
	_check("故障解除后可重试恢复", SaveManager.start_slot(1, "restore").simulation.state.materials.metal == 8)
	_write(previous, future)
	_check("旧档未来版本拒绝覆盖", not SaveManager.start_slot(1, "replace").ok and FileAccess.get_file_as_string(previous) == future)


func _capture(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/slots-" + key + ".png")


func _interface() -> void:
	SaveManager.use_test_directory()
	var menu := Slots.new()
	menu.selected.connect(func(sim: Simulation): picked = sim)
	menu.cancelled.connect(func(): cancelled += 1)
	root.add_child(menu)
	menu.size = root.get_visible_rect().size
	menu.open()
	await _capture("empty")
	_check("标题界面根返回可交给系统", not menu.back())
	_legacy()
	menu.open()
	await _capture("start")
	var viewport := menu.size
	var fits := true
	for shape in [Vector2(320, 180), Vector2(320, 192), Vector2(424, 192), Vector2(532, 240)]:
		menu.size = shape
		var bounds := Rect2(Vector2.ZERO, shape)
		for id in [1, 2, 3]:
			fits = fits and bounds.encloses(menu.slot_rect(id)) and menu.slot_rect(id).encloses(menu.manage_rect(id))
			if id < 3:
				fits = fits and not menu.slot_rect(id).intersects(menu.slot_rect(id + 1))
		fits = fits and bounds.encloses(menu.confirm_rect()) and not menu.confirm_rect().intersects(menu.restore_rect())
	_check("窄屏与长屏触区可达且独立", fits)
	menu.size = viewport
	menu.tap(menu.slot_rect(1).get_center())
	_check("点继续进入旧档", not menu.visible and picked != null and picked.state.level_id == 10)
	menu.open(true)
	menu.tap(menu.return_rect().get_center())
	_check("局内返回不切档", not menu.visible and cancelled == 1 and SaveManager.active_slot == 1)
	menu.open(true)
	menu.tap(menu.slot_rect(3).get_center())
	_check("点新建进入全新进度", not menu.visible and picked.state.level_id == 1 and SaveManager.active_slot == 3)
	menu.open(true)
	menu.tap(menu.manage_rect(1).get_center())
	_check("管理不会直接进入或重置", menu.visible and SaveManager.active_slot == 3)
	await _capture("manage")
	menu.tap(menu.replace_rect().get_center())
	await _capture("confirm")
	_check("确认前无改写，可逐层返回", menu.back() and menu.back() and menu.visible and SaveManager.slots()[0].level_id == 10 and SaveManager.active_slot == 3)
	menu.tap(menu.manage_rect(1).get_center())
	menu.tap(menu.replace_rect().get_center())
	menu.tap(menu.confirm_rect().get_center())
	_check("确认重新开始只重置选定槽", not menu.visible and SaveManager.active_slot == 1 and picked.unlocked_level == 1 and SaveManager.slots()[2].status == "ready")
	menu.open(true)
	menu.tap(menu.manage_rect(1).get_center())
	menu.tap(menu.restore_rect().get_center())
	menu.tap(menu.confirm_rect().get_center())
	_check("通过菜单恢复原进度", not menu.visible and picked.state.level_id == 10 and picked.state.materials == {"metal": 17})
	menu.queue_free()
	await process_frame


func _run() -> void:
	_storage()
	_guards()
	await _interface()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
