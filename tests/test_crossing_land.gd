extends "res://tests/test_seed_journey.gd"

## 历史 v41 权益、首次岸内起步和远区取走一件是受控夹具。
## 新版读档、菜单、余下来回驾驶与保存仍走实际入口。
const Land := preload("res://systems/world/remote_land.gd")
const FOUR := Vector3i(SEED_A, 2, 3)
const FIVE := Vector3i(SEED_A, 2, 4)
const RETRY := Vector3i(790, 2, 11)
const CITY := Vector3i(0, 2, 15)


## 只制造属于独立测试槽的合法旧结构。由真实 continue 解码，不改 Simulation 权限。
func _reopen_legacy(slot: int, last: int) -> Dictionary:
	if not SaveManager.is_test_directory() or SaveManager.active_slot != slot:
		return {}
	var legacy := SaveManager._read(slot, SaveManager.SAVE)
	if legacy.is_empty() or (legacy.get("schema_version") != 41 and legacy.get("schema_version") != WorldState.SCHEMA_VERSION):
		return {}
	legacy.schema_version = 41
	legacy.unlocked_level = last
	legacy.erase("visited")
	legacy.erase("waypoints")
	legacy.water.erase("diving")
	var file := FileAccess.open(SaveManager.path(SaveManager.SAVE), FileAccess.WRITE)
	if file == null:
		return {}
	file.store_string(JSON.stringify(legacy, "", true))
	file.close()
	return SaveManager.start_slot(slot, "continue")


func _new(slot: int, seed_value: int, last: int) -> bool:
	var fresh := SaveManager.start_slot(slot, "new", seed_value)
	return fresh.ok and _activate_read(_reopen_legacy(slot, last))


func _activate_read(loaded: Dictionary) -> bool:
	if not loaded.get("ok", false):
		return false
	game._start_session(loaded.simulation)
	game._audio_enabled = false
	game._vibration_enabled = false
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	return true


func _request_fast_travel(id: int) -> void:
	game._open_region_select()
	game._on_travel_requested(id)


func _edge(target: int) -> Dictionary:
	for edge in game.sim.state.water.roads:
		if edge.target == target:
			return edge
	return {}


func _approach(target: int) -> bool:
	var edge := _edge(target)
	if edge.is_empty():
		return false
	var sim := game.sim
	var at: Vector2 = edge.center - Vector2(edge.dir)
	if not sim.state.water.can_stand(sim.map, at, sim.state.robot.radius):
		return false
	sim.state.robot.pos = at
	game._update_camera(true)
	return game._neighbor != null and game._neighbor_id == target


func _drive(target: int) -> bool:
	var road := _edge(target)
	if road.is_empty():
		return false
	for i in 32:
		_step(Vector2(road.dir))
		if game.sim.state.level_id == target:
			_step(Vector2.ZERO)
			return game._level_index == target - 1
	return false


func _cold(key: Vector3i) -> bool:
	return not ConfigLoader._levels.has(key)


func _source(sim: Simulation, key: Vector3i) -> bool:
	var water := sim.state.water
	var src = water._surface
	return _cold(key) and water._remote_key == key and src != null and not src._exposed \
		and src._raw.is_empty() and src._legacy.is_empty() and water._rows.is_empty() \
		and src._bands.size() == 1180 and src._wet.size() == 64 and src._sampler != null \
		and src._sampler._mask.size() == 1024 and src._sampler._cfg.is_empty()


func _current(key: Vector3i) -> bool:
	var sim := game.sim
	var view := game._world_view
	return _source(sim, key) and game._view_key == key and not view.paged_terrain \
		and not game._view_config.has("terrain_rows") and view._dense_rows.is_empty() \
		and is_same(view._surface, sim.state.water._surface) and is_same(view._world_config, game._view_config) \
		and not is_same(sim._session_land, game._view_config) and sim._session_land == game._view_config \
		and game._view_config.seed == sim.state.seed_value and not game._view_config.decorations.is_empty()


func _visited(key: Vector3i) -> bool:
	var view := game._neighbor
	return view != null and view.sim != null and not view.paged_terrain and view._virgin == null \
		and view.sim._preview_level == key.z + 1 and view.sim._session_land.is_empty() \
		and _source(view.sim, key) and not game._neighbor_config.has("terrain_rows") \
		and is_same(view._world_config, game._neighbor_config) and not view._scenery.is_empty()


## 保持原 v40 字节验收：只逆转确认过的 v42 字段和仓容随机器人变更，不重编码旧 JSON 浮点。
func _v40_disk_sha(path: String) -> String:
	var raw := FileAccess.get_file_as_string(path)
	var marker := "\"schema_version\":42,"
	var data: Variant = JSON.parse_string(raw)
	if not data is Dictionary or data.get("schema_version") != 42 or raw.count(marker) != 1 \
			or raw.sha256_text() != FileAccess.get_sha256(path) or data.get("unlocked_level") != 5 \
			or not is_same(data.water.get("diving"), false) \
			or data.get("base_capacity") != 12 or data.get("cargo_capacity") != 12:
		return ""
	for exact in ["\"visited\":[1,3,4],", "\"waypoints\":[1,2,3,4,5],", "\"diving\":false,"]:
		if raw.count(exact) != 1:
			return ""
		raw = raw.replace(exact, "")
	# 旧版进入第四区把容量重设到 15；正式 v42 要保留由首区携带过来的 12。
	for label in ["base_capacity", "cargo_capacity"]:
		var current := "\"%s\":12," % label
		if raw.count(current) != 1:
			return ""
		raw = raw.replace(current, "\"%s\":15," % label)
	return raw.replace(marker, "\"schema_version\":40,").sha256_text()


func _roundtrip() -> void:
	if not _check("独立一号槽从手绘第三岸靠近程序区", _new(1, SEED_A, 5)
			and game.sim.load_level(ConfigLoader.load_level_config(2, SEED_A)).ok):
		return
	var sim := game.sim
	game._start_session(sim)
	game._audio_enabled = false
	game._vibration_enabled = false
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	var water := sim.state.water
	var extra := Vector3i(2147483647, 2, 19)
	ConfigLoader.preview_land(extra.z, extra.x)
	if not _check("真实预览仍是 BC 投影，两份候选独立，活动区未提前生成", _approach(4)
			and game._neighbor.paged_terrain and _cold(FOUR) and not Land._records.has(FOUR)
			and ConfigLoader._pending_land.has(FOUR) and ConfigLoader._pending_land.has(extra)):
		return
	var kept: Dictionary = ConfigLoader._pending_land[extra]
	var preview := game._neighbor
	var cold_art := not game._neighbor_config.has("decorations")
	await process_frame
	await process_frame
	var art: Array = game._neighbor_config.get("decorations", []).duplicate(true)
	if not _check("实际邻景处理帧才填充装饰，不改变待过界条目",
			cold_art and game._neighbor == preview and not art.is_empty()
			and ConfigLoader._pending_land.has(FOUR) and is_same(kept, ConfigLoader._pending_land[extra])):
		return
	game._neighbor_config.decorations.clear()
	game._neighbor_config.wastes.clear()
	game._neighbor_config.seed = -9
	game._neighbor._virgin.terrain_plan._mask.fill(0)
	game._neighbor._virgin.terrain_plan._lattice._across.fill(-1)
	if not _check("真实摇杆 3→4 与公开投影隔离", _drive(4) and sim.state.seed_value == 1803844358
			and sim.state.initial_waste_count == 78 and sim.state.wastes.size() == 78
			and game._view_config.decorations == art and is_same(water, sim.state.water)):
		return
	_check("成功只消费目标待过界项，原小地图与首张材质页正确", ConfigLoader._pending_land.keys() == [extra]
			and is_same(kept, ConfigLoader._pending_land[extra]) and hash(game._hud._terrain_mini) == 3619794378
			and game._world_view._terrain_chunk(Vector2i(4, 7)).surfaces.size() == 64)
	_check("穿越后无需常驻原图，回看手绘区仍是已访模拟", _current(FOUR) and game._neighbor_id == 3
			and game._neighbor.sim != null and game._neighbor_config.terrain_rows.size() == 64)
	var prior := int(SaveManager._writes.get(1, 0))
	var timer := game._save_timer
	# 固定历史字节比较只走强制期限。新调度器允许空闲帧提前保存，
	# 那个依赖主机耗时的分支不属于这个确定性到期夹具。
	game._flexible_save = false
	# 固定原始帧增量，用真实强制期限验证历史保存。
	# 仍由真实逐帧逻辑切步和落盘，不直接改计时器或模拟时钟。
	game._on_joystick_changed(Vector2.ZERO)
	for i in 31:
		if game._save_timer <= 0.0:
			break
		game._process(1.0 / float(Simulation.STEPS_PER_SECOND))
	var data := SaveManager._read(1, SaveManager.SAVE)
	print("BTb2 auto tick=", data.get("tick"), " digest=", FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)))
	_check("过界自动保存一次，正式归属、种子和区域行不变", timer > 0.0 and SaveManager._writes[1] == prior + 1
			and data.level_id == 4 and data.seed == 1803844358 and data.regions.has("3") and data.waste.size() == 78
			and data.tick == 30 and data.schema_version == 42 and _v40_disk_sha(SaveManager.path(SaveManager.SAVE))
			== "1b82f1160fbb71dd252be3b118eb1209692fe70d6db56e03f9a933412eb8cb49")
	_check("定时写盘后仍未迫使四区生成整图", _current(FOUR))
	var old := WorldView.new()
	old.setup(sim, game._view_config.duplicate(true))
	if not _check("真实倒车 4→3，水域实例保持", _drive(3) and is_same(sim.state.water, water)
			and game._neighbor_id == 4 and game._neighbor.sim != null):
		old.free()
		return
	_check("同帧已访回望不重铺，旧视图首次迟读仍归原代", _visited(FOUR)
			and hash(old._terrain_rows) == 3447987579 and _cold(FOUR) and water._surface == null)
	old.free()
	if not _check("唤醒四区实际运行态", sim._remote.ensure("4", sim._regions)):
		return
	var live: WorldState = sim._remote.running["4"]
	var removed: String = live.wastes.keys()[0]
	var kept_id: String = live.wastes.keys()[1]
	live.take_one_waste(removed)
	game._clear_neighbor()
	game._update_camera(true)
	if not _check("回看读取实时已取原件而非旧区域行", game._neighbor != null and game._neighbor.sim != null
			and sim._regions["4"].waste.size() == 78 and not game._neighbor.sim.state.has_waste(removed)
			and game._neighbor.sim.state.wastes.size() == 77):
		return
	_check("真实回望与驻机均没有原图，绝不共用可变来源", _visited(FOUR) and live.water._surface != null
			and live.water._surface != game._neighbor.sim.state.water._surface)
	game._neighbor_config.seed = -12
	game._neighbor_config.map_id = "gen_-12"
	game._neighbor_config.wastes.clear()
	game._neighbor_config.decorations.clear()
	game._neighbor.sim.state.take_one_waste(kept_id)
	var old_rows := game._neighbor._terrain_rows
	_check("回望旧行显式读不提升正式整图，公开可改副本不污染驻机",
			hash(old_rows) == 3447987579 and _cold(FOUR) and live.has_waste(kept_id))
	if not _check("再过界 3→4 保留驻机真实进度", _drive(4) and sim.state.has_waste(kept_id)
			and not sim.state.has_waste(removed) and sim.state.wastes.size() == 77):
		return
	_check("再次正式装配拒绝被污染的已访副本，姿态与原生物资独立", _current(FOUR)
			and game._view_config.seed == 1803844358 and game._view_config.wastes.size() == 78
			and game._view_config.decorations == art and not sim._remote.running.has("4"))
	sim.state.add_cargo("crushed_can", 1)
	if not _check("装备不变，带一件货物穿过程序区 4→5", _approach(5)
			and _drive(5) and sim.state.cargo.get("crushed_can", 0) >= 1):
		return
	_check("程序区首帧、同帧反向回看均按静态核", _current(FIVE) and _visited(FOUR))
	if not _check("带货 5→4 真实回程", _drive(4) and sim.state.cargo.get("crushed_can", 0) >= 1
			and not sim.state.has_waste(removed)):
		return
	_check("回程没有给两张地图中的任一张提前升图", _current(FOUR) and _visited(FIVE))
	var legacy := game._world_view._terrain_rows
	_check("先从现场视图明确索取旧行，提升本人原图而非相邻区域", hash(legacy) == 3447987579
			and is_same(legacy, water.rows) and not _cold(FOUR) and _cold(FIVE))
	var official := game.world_config
	var reference := ConfigLoader.load_level_config(3, SEED_A)
	_check("完整接口含原键序、原始行与正式景物，未采信外部修改", var_to_bytes(official) == var_to_bytes(reference)
			and hash(official.terrain_rows) == 1565703628 and official.decorations == art)
	legacy.clear()
	_check("同代旧行清空不复活，正式原始地表独立", is_same(legacy, water.rows)
			and game._world_view._terrain_rows.is_empty() and official.terrain_rows.size() == 64)
	var plain := sim.query({"kind": "neighbor", "id": 5, "render_only": true})
	_check("单标记与普通查询仍返回完整正式配置", plain.has("simulation") and not _cold(FIVE)
			and plain.config.terrain_rows.size() == 64 and sim.query({"kind": "neighbor", "id": 5}).config == plain.config)


func _retried() -> void:
	if not _check("二号槽由真实菜单进入十一区", _new(2, 790, 12)):
		return
	_request_fast_travel(11)
	var before := Vector3i(790, 2, 10)
	if not _check("菜单选区保存十一区并用真实方向向十二靠近",
			game.sim.state.level_id == 11 and SaveManager._read(2, SaveManager.SAVE).level_id == 11 and _approach(12)):
		return
	_check("菜单入场不预热原图，重试盐只由正式候选选择", _current(before)
			and _cold(RETRY) and game._neighbor_config.generator_attempt == 4 and game._neighbor_config.seed == 933259215)
	if not _check("十一区与十二之间真实过界保留重试后的盐", _drive(12) and game.sim.state.seed_value == 933259215):
		return
	_check("同代读取的已访十一区不升图，首次只交付按需源", _current(RETRY) and _visited(before))
	var rows := game.sim.state.water.rows
	_check("先由水路明读时只有本区提升，准确保留重试叠边", hash(rows) == 4162774958
			and is_same(rows, game._world_view._terrain_rows) and not _cold(RETRY) and _cold(before))
	_check("重试后明读原地表与历史一致", hash(game.world_config.terrain_rows) == 1389381483)


func _reject_and_jump() -> void:
	if not _check("三号槽从手绘区检查失败回滚", _new(3, 0, 15)):
		return
	var sim := game.sim
	ConfigLoader.preview_land(CITY.z, CITY.x)
	var pristine := sim.snapshot()
	var locked := sim.submit({"type": &"fast_travel", "payload": {"id": 16}})
	_check("锁区拒绝不升图、不授予到访", locked.code == &"level_locked" and sim.snapshot() == pristine and _cold(CITY))
	# 下一场景从同种同源合法旧档恢复多一项历史权，仅重新布置测试前置条件。
	var permitted := _reopen_legacy(3, 16)
	if not _activate_read(permitted):
		_check("旧 v41 已授予第 16 点的快移权限", false)
		return
	sim = game.sim
	var water := sim.state.water
	var road: Dictionary = water.roads[0]
	water.path_to_edge(sim.map, sim.state.robot.pos, road)
	var nav := water._navigation
	var writes := int(SaveManager._writes[3])
	var pending := ConfigLoader._pending_land.duplicate(true)
	sim.state.add_cargo("crushed_can", 1)
	var loaded := sim.submit({"type": &"fast_travel", "payload": {"id": 16}})
	_check("有货拒绝不接管、写盘或消耗候选", loaded.code == &"cargo_not_empty"
			and _cold(CITY) and sim.state.level_id == 1
			and ConfigLoader._pending_land == pending and water._navigation == nav and SaveManager._writes[3] == writes)
	sim.state.cargo.clear()
	sim._regions["16"] = {"map_id": "invalid"}
	var damaged := sim.submit({"type": &"fast_travel", "payload": {"id": 16}})
	_check("损坏的离线区域行不能提前替换地表、水域或导航", damaged.code == &"invalid_save"
			and _cold(CITY) and sim.state.level_id == 1
			and ConfigLoader._pending_land == pending and water._navigation == nav and water.active and water == sim.state.water)
	sim._regions.erase("16")
	_request_fast_travel(16)
	if not _check("去掉损坏夹具后成功进入城市，消费本目标候选并写入一次", sim.state.level_id == 16
			and not ConfigLoader._pending_land.has(CITY) and water == sim.state.water and not water.active
			and SaveManager._writes[3] == writes + 1):
		return
	_check("成功菜单跳转不铺整图", _current(CITY))
	var reopened := SaveManager.start_slot(3, "continue")
	_check("正式继续同一张城市图，快照完全一致且地表独立", reopened.ok and _source(reopened.simulation, CITY)
			and reopened.simulation.snapshot() == sim.snapshot() and reopened.simulation.state.water._surface != water._surface)

	if not reopened.ok:
		return
	var active_world: Simulation = reopened.simulation
	var before := active_world.snapshot()
	var keys := ConfigLoader._levels.keys()
	var candidates := ConfigLoader._pending_land.duplicate(true)
	var active = active_world.state.water._surface
	var low := active_world.submit({"type": &"fast_travel", "payload": {"id": 0}})
	var high := active_world.submit({"type": &"fast_travel", "payload": {"id": 21}})
	_check("内部区号不得被加载器截断后进入首尾区或产生越界缓存键", low.code == &"invalid_payload"
			and high.code == &"invalid_payload" and active_world.snapshot() == before and active == active_world.state.water._surface
			and ConfigLoader._levels.keys() == keys and ConfigLoader._pending_land == candidates)


func _run() -> void:
	if _check("只操作测试目录", SaveManager.is_test_directory() and SaveManager.set_test_time(1700000000)):
		_boot()
		await _roundtrip()
		_retried()
		_reject_and_jump()
	if game != null:
		game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
