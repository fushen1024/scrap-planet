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
	# Exact old shape: legal native capacity of the current center plus one real saved region.
	var home := Simulation.new()
	home.setup(ConfigLoader.load_level_config(0))
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(9))
	sim.state.add_materials({"metal": 17})
	var original := sim.snapshot()
	original.schema_version = 8
	original.regions = {"1": home.state.region_save()}
	original.unlocked_level = 11
	original.erase("visited")
	original.erase("waypoints")
	original.water.erase("diving")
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
	_check("旧主档按原目录显示", row.status == "ready" and row.level_id == 10 and row.unlocked == 11 and row.visited_count == 2 and row.name == "林间深处")
	_check("不允许直接在已占用档位新开", not SaveManager.start_slot(1, "new").ok and FileAccess.get_file_as_string(old_path) == old_text)
	var restored := SaveManager.start_slot(1, "continue")
	_check("旧进度原样继续", restored.ok and restored.simulation.state.materials == old.state.materials and restored.simulation.snapshot().unlocked_level == 11
		and restored.simulation.query({"kind":&"visited"}) == {1:true,10:true}
		and restored.simulation.query({"kind":&"waypoints"}).size() == 11)
	_check("无效编号和操作拒绝", not SaveManager.start_slot(4, "new").ok and not SaveManager.start_slot(-1, "new").ok and not SaveManager.start_slot(1, "delete").ok)
	_check("空档无继续和恢复", not SaveManager.start_slot(2, "continue").ok and not SaveManager.start_slot(2, "restore").ok)
	var second := SaveManager.start_slot(2, "new")
	_check("新档落盘且没有旧进度", second.ok and SaveManager.active_slot == 2 and SaveManager.has_save() and second.simulation.query({"kind":&"waypoints"}) == {1:true} and second.simulation.state.materials.is_empty())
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
	var kept_main := SaveManager.path(SaveManager.SAVE)
	var kept_backup := SaveManager.path(SaveManager.BACKUP)
	var kept_previous := SaveManager.path(SaveManager.PREVIOUS)
	var before := [FileAccess.get_sha256(kept_main), FileAccess.file_exists(kept_backup), FileAccess.file_exists(kept_previous)]
	_check("点新建前目标槽确实为空", SaveManager.slots()[2].status == "empty")
	menu.open(true)
	menu.tap(menu.slot_rect(3).get_center())
	_check("点新建进入全新进度", not menu.visible and picked != null and SaveManager.active_slot == 3
		and picked.state.level_id == 1 and picked.state.tick == 0
		and picked.state.generator_version == ConfigLoader.CONTINUITY_GENERATOR_VERSION
		and picked.state.world_size == ConfigLoader.DEFAULT_WORLD_SIZE and picked.state.water.geo != null
		and picked.state.cargo.is_empty() and picked.state.materials.is_empty()
		and picked.state.field_taken.is_empty() and picked.query({"kind": &"visited"}) == {1: true})
	var fresh_data = JSON.parse_string(FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE)))
	_check("新槽以原存档协议写入新大陆，不迁移旧槽", fresh_data is Dictionary
		and fresh_data.get("schema_version") == 42
		and fresh_data.get("generator_version") == ConfigLoader.CONTINUITY_GENERATOR_VERSION
		and fresh_data.get("world_size") is Array and fresh_data.world_size.size() == 2
		and fresh_data.world_size[0] == ConfigLoader.DEFAULT_WORLD_SIZE.x
		and fresh_data.world_size[1] == ConfigLoader.DEFAULT_WORLD_SIZE.y
		and fresh_data.get("field_taken") == [] and fresh_data.get("level_id") == 1)
	_check("点新建不改写旧槽或生成额外存档", FileAccess.get_sha256(kept_main) == before[0]
		and FileAccess.file_exists(kept_backup) == before[1]
		and FileAccess.file_exists(kept_previous) == before[2] and SaveManager.slots()[1].status == "empty")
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
	_check("确认重新开始只重置选定槽", not menu.visible and SaveManager.active_slot == 1 and picked.query({"kind":&"waypoints"}) == {1:true} and SaveManager.slots()[2].status == "ready")
	menu.open(true)
	menu.tap(menu.manage_rect(1).get_center())
	menu.tap(menu.restore_rect().get_center())
	menu.tap(menu.confirm_rect().get_center())
	_check("通过菜单恢复原进度", not menu.visible and picked.state.level_id == 10 and picked.state.materials == {"metal": 17})
	menu.queue_free()
	await process_frame


## 选档摘要可合法读取第四个世界的归档，但不能迫使仍在玩的世界另建
## Geo。归档夹具取自另一隔离目录的真实存档；不直接操作加载器缓存。
func _active_geography_archive() -> void:
	const VERSION := ConfigLoader.CONTINUITY_GENERATOR_VERSION
	const SIZE := ConfigLoader.DEFAULT_WORLD_SIZE
	const SEEDS := [20261217, 20261218, 20261219]
	const Land := preload("res://systems/world/remote_land.gd")
	SaveManager.use_test_directory()
	var fourth := SaveManager.start_slot(1, "new", 271828, VERSION, SIZE)
	var archive := FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE))
	SaveManager.use_test_directory()
	var valid: bool = fourth.ok and not archive.is_empty()
	for i in SEEDS.size():
		valid = SaveManager.start_slot(i + 1, "new", SEEDS[i], VERSION, SIZE).ok and valid
	var first := SaveManager.start_slot(1, "continue")
	if not valid or not first.ok:
		_check("可构成三个主档和第四个合法归档的夹具", false)
		return
	var sim: Simulation = first.simulation
	var geo := sim.state.water.geo
	var baseline := SaveManager.slots()
	var key := Vector4i(SEEDS[0], SIZE.x, SIZE.y, VERSION)
	_check("普通三档摘要不替换正式会话的地理对象", baseline.size() == 3
		and baseline[2].previous.is_empty() and ConfigLoader._geographies.get(key) == geo)
	var archive_path := SaveManager.directory.path_join("slot_3").path_join(SaveManager.PREVIOUS)
	_write(archive_path, archive)
	var digest := FileAccess.get_sha256(archive_path)
	var actual := SaveManager.slots()
	_check("真实选档校验第四身份的历史，同时保持活动地理和三项缓存上限",
		actual[2].previous.get("world_seed") == 271828 and not digest.is_empty()
		and ConfigLoader._geographies.size() == 3 and ConfigLoader._geographies.get(key) == geo
		and SaveManager.owns_active_session(sim) and sim.state.water.geo == geo)

	# 夹具仅把出发点放在相邻、可通行的实际经线格，之后只提交方向、时钟。
	var coast := -1
	for y in range(geo.anchor(2).y + 3, geo.anchor(2).y + 61):
		if geo.owner(Vector2i(SIZE.x - 1, y)) != 1 or geo.owner(Vector2i(0, y)) != 2:
			continue
		var dry := true
		for x in [SIZE.x - 2, SIZE.x - 1, 0, 1]:
			dry = dry and geo.world_depth(Vector2i(x, y)) == WorldState.Water.LAND
		if dry:
			coast = y
			break
	if coast < 0:
		_check("固定种子的真实经线可驾车", false)
		return
	sim.state.robot.pos = Vector2(geo.relative(1, Vector2i(SIZE.x - 1, coast))) + Vector2.ONE * 0.5
	var before := sim.snapshot()
	var bounds := Rect2(sim.state.robot.pos - Vector2(13, 8), Vector2(26, 16))
	var ready: WorldState
	var deadline := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < deadline:
		sim.query({"kind": &"arrival_prepare", "region": bounds, "motion": Vector2.RIGHT, "budget_usec": 2000})
		var stage: Dictionary = sim._arrivals._slots.get(2, {})
		if stage.has("world") and Land._has_profile(stage.config):
			ready = stage.world
			break
		await process_frame
	_check("选档后预取以同一地理组装，且不改变世界动态账", ready != null and ready.water.geo == geo
		and sim.snapshot() == before)
	sim.query({"kind": &"arrival_metrics", "enabled": true})
	var events: Array = []
	for i in 14:
		if sim.state.level_id == 2:
			break
		if not sim.submit({"type": &"set_move_input", "payload": {"direction": Vector2.RIGHT}}).ok:
			break
		events.append_array(sim.advance_to(sim.state.tick + 1))
	var metrics := sim.query({"kind": &"arrival_metrics"})
	_check("实际行驶只换区一次，并一次命中、消费备好世界；归档字节不变",
		events.filter(func(row): return row.type == &"road_crossed").size() == 1
		and sim.state.level_id == 2 and sim.state == ready and sim.state.water.geo == geo
		and metrics.hits == 1 and metrics.misses == 0 and not sim._arrivals._slots.has(2)
		and FileAccess.get_sha256(archive_path) == digest)


func _run() -> void:
	_storage()
	_guards()
	await _interface()
	await _active_geography_archive()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
