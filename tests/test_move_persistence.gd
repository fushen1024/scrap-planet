extends SceneTree

## 合成读档，不触碰玩家目录。设施坐标是格心；仓位存格索引。
const START := Vector2(7.5, 26.5)
const MOVED := Vector2(10.5, 32.5)
const DEPOT := Vector2(4.5, 28.5)
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_active()
	_migration()
	_invalid()
	_custom_slot()
	_industrial_schema()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)


func _new(world_seed := 2024) -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, world_seed))
	return sim


## Synthetic historical root only; preserve native region and plant coordinates.
func _old(data: Dictionary, version: int, limit := 4) -> Dictionary:
	data.schema_version = version
	data.unlocked_level = limit
	data.erase("visited")
	data.erase("waypoints")
	data.water.erase("diving")
	return data


func _site(row: Dictionary, pos: Vector2) -> void:
	row.facilities[0].x = pos.x
	row.facilities[0].y = pos.y


func _active() -> void:
	var original := _new()
	var f: Dictionary = original.state.facilities.facility_starter
	f.input = {"crushed_can": 6}
	f.output = {"plastic": 3}
	original.advance_to(1)
	original.state.robot.pos = MOVED
	original.state.add_device("dev_1", MOVED, 4)
	original.state.add_device("dev_2", MOVED + Vector2.DOWN, 4)
	var returning: Dictionary = original.state.devices.dev_2
	returning.mode = "return"
	returning.path_target = "@home"
	returning.path = [Vector2i(MOVED)]
	var data := original.snapshot()
	_check("新档按当前版本写入", data.schema_version == WorldState.SCHEMA_VERSION)
	_old(data, 12)
	_site(data, MOVED)
	# 新线 10 格，旧线只有 5 格。若先读仓再移场，60 步在途包会被误判为超时。
	data.depots = [{"x": 4, "y": 28, "connected": true, "remaining": 60, "packet": {"metal": 6}}]
	var sim := Simulation.new()
	var ok: bool = sim.restore(JSON.parse_string(JSON.stringify(data, "", true, true))).ok
	_check("先还原场址，再校验仓路、返航任务和临时重叠", ok)
	if not ok:
		return
	var base: Dictionary = sim.state.facilities.facility_starter
	var d: Dictionary = sim.state.logistics.depots[0]
	_check("处理场身份、输入、在制、出料和坐标一致", base.pos == MOVED and base.id == f.id
		and base.input == f.input and base.job == f.job and base.output == f.output and base.input_limit == f.input_limit)
	_check("新场四邻路线和未到货倒计时不丢失", d.path.size() == 11 and d.path.front() == MOVED
		and d.path.back() == DEPOT and d.remaining == 60 and d.packet == {"metal": 6})
	_check("重存保留机器人和返航路径", sim.state.robot.pos == MOVED and sim.state.devices.dev_1.pos == MOVED
		and sim.state.devices.dev_2.path == [Vector2i(MOVED)] and sim.snapshot().facilities == data.facilities)


func _migration() -> void:
	for world_seed in [2024, 97]:
		var home := _new(world_seed)
		var source := Simulation.new()
		source.setup(ConfigLoader.load_level_config(1,world_seed))
		var old := _old(source.snapshot(),11)
		old.regions = {"1": home.state.region_save()}
		var sim := Simulation.new()
		var ok: bool = sim.restore(old).ok
		_check("v11 原址升级且保留种子 %d" % world_seed, ok and sim.snapshot().schema_version == WorldState.SCHEMA_VERSION
			and sim.state.world_seed == world_seed and sim.snapshot().regions["1"].facilities == old.regions["1"].facilities
			and Vector2(old.regions["1"].facilities[0].x, old.regions["1"].facilities[0].y) == START)
		var moved := old.duplicate(true)
		moved.schema_version = 12
		_site(moved.regions["1"], MOVED)
		var warmed: bool = sim.restore(moved).ok
		_check("v12 冻结远区载入 %d" % world_seed, warmed and sim.snapshot().regions["1"].facilities == moved.regions["1"].facilities)
		var before := sim.snapshot()
		moved.schema_version = 11
		_check("热缓存也不能让 v11 远区携带新场址 %d" % world_seed,
			not sim.restore(moved).ok and sim.snapshot() == before)
		var forged := _old(_new(world_seed).snapshot(),11)
		_site(forged, MOVED)
		_check("v11 活动区也必须匹配旧址 %d" % world_seed, not sim.restore(forged).ok and sim.snapshot() == before)
		_check("回访冻结区从新场址启动 %d" % world_seed, warmed and sim.load_level(ConfigLoader.load_level_config(0, world_seed)).ok
			and sim.state.facilities.facility_starter.pos == MOVED)


func _invalid() -> void:
	var sim := _new()
	var before := sim.snapshot()
	for pos in [Vector2(-0.5, 25.5), Vector2(8.25, 26.5), Vector2(10.5, 22.5), Vector2(2.5, 26.5)]:
		var bad := before.duplicate(true)
		_site(bad, pos)
		_check("无效场址不改变模拟 %s" % pos, not sim.restore(bad).ok and sim.snapshot() == before)
	var duplicate := before.duplicate(true)
	duplicate.facilities.append(duplicate.facilities[0].duplicate(true))
	_check("重复设施拒绝", not sim.restore(duplicate).ok and sim.snapshot() == before)
	var conflict := before.duplicate(true)
	_site(conflict, MOVED)
	# 向北两格符合旧仓距，但会覆盖场房。原址的老仓必须能继续、重存，迁场后不可再这样放。
	conflict.depots = [{"x": 10, "y": 30, "connected": false, "remaining": 0, "packet": {}}]
	var old := _old(before.duplicate(true),11)
	old.depots = [{"x": 7, "y": 24, "connected": false, "remaining": 0, "packet": {}}]
	var legacy := Simulation.new()
	_check("原址老仓可重存，迁场与仓重叠拒绝", legacy.restore(old).ok and legacy.restore(legacy.snapshot()).ok
		and legacy.snapshot().depots == old.depots and not sim.restore(conflict).ok and sim.snapshot() == before)
	var newer := before.duplicate(true)
	newer.schema_version = SaveManager.Migration.SWEEPER_SCHEMA + 1
	_check("未来版本不降级", sim.restore(newer).code == &"unsupported_save_version" and sim.snapshot() == before)


## 只通过公开预览接口找候选格，生成区不依赖某一块地图的硬编码坐标。
func _offer(sim: Simulation, target: String) -> Dictionary:
	for y in range(18, 43):
		for x in range(3, 30):
			var point := Vector2(x + 0.5, y + 0.5)
			var offer := sim.query({"kind": "placement" if target == "build" else "relocation",
				"position": point, "target": target, "index": 0})
			if not offer.is_empty():
				return offer
	return {}


func _custom_slot() -> void:
	var first := SaveManager.start_slot(1, "new")
	var first_path := SaveManager.path(SaveManager.SAVE)
	var first_hash := FileAccess.get_sha256(first_path)
	var custom := SaveManager.start_slot(2, "new", 97)
	_check("自选种子与默认槽分离", first.ok and custom.ok and not SaveManager.save(first.simulation))
	if not custom.ok:
		return
	var raw := _old(custom.simulation.snapshot(),41)
	raw.saved_at = 1700000000
	raw.last_wall_time = raw.saved_at
	var fixture := FileAccess.open(SaveManager.path(SaveManager.SAVE),FileAccess.WRITE)
	fixture.store_string(JSON.stringify(raw,"",true,true))
	fixture.close()
	var entitled := SaveManager.start_slot(2,"continue")
	if not entitled.ok:
		_check("自选生成区实际迁场", false)
		return
	var sim: Simulation = entitled.simulation
	var cfg := ConfigLoader.load_level_config(3, 97)
	var entered: bool = sim.load_level(cfg).ok
	var site := _offer(sim, "facility")
	var moved: bool = entered and not site.is_empty() and sim.submit({"type": "move_facility", "payload": site}).ok
	_check("自选生成区实际迁场", moved)
	if not moved:
		return
	sim.state.industry.coins = 500
	sim.state.add_materials({"metal": 12, "plastic": 8})
	for i in 2:
		var plot := _offer(sim, "build")
		if plot.is_empty() or not sim.submit({"type": "depot", "payload": {"position": plot.position}}).ok:
			_check("建两座区内仓", false)
			return
	var route := sim.query({"kind": "route", "index": 0})
	var linked: bool = sim.submit({"type": "connect_depot", "payload": route}).ok
	var relocation := _offer(sim, "depot")
	var ready: bool = linked and not relocation.is_empty() and sim.submit({"type": "move_depot", "payload": relocation}).ok
	_check("接线迁仓保留未接线邻仓", ready)
	if not ready:
		return
	var second: Vector2 = sim.state.logistics.depots[1].pos
	var duration: int = (relocation.path.size() - 1) * 6
	sim.state.facilities.facility_starter.output = {"metal": 6}
	sim.advance_to(1)
	var stored: bool = sim.load_level(ConfigLoader.load_level_config(0, 97)).ok and SaveManager.save(sim)
	var replaced := SaveManager.start_slot(2, "replace", 0)
	var recovered := SaveManager.start_slot(2, "restore")
	_check("异种子重开再恢复，保留另一槽原字节", stored and replaced.ok and recovered.ok
		and FileAccess.get_sha256(first_path) == first_hash)
	if not stored or not recovered.ok:
		return
	var clone: Simulation = recovered.simulation
	var saved := clone.snapshot()
	var remote: Dictionary = saved.regions["4"]
	_check("生成区带在途包重启后继续运行", saved.world_seed == 97 and remote.seed == cfg.seed
		and remote.world_seed == 97 and remote.depots[0].remaining == duration
		and remote.depots[0].packet == {"metal": 6} and "4" in clone.query({"kind": "industry"}).remote)
	var bad := saved.duplicate(true)
	bad.regions["4"].facilities[0].x += 0.25
	_check("已缓存远区非法场址不覆盖当前世界", not clone.restore(bad).ok and clone.snapshot() == saved)
	clone.advance_to(duration)
	var early := clone.state.material_count("metal")
	var events := clone.advance_to(duration + 1)
	var arrived := events.filter(func(e): return e.type == &"freight_arrived")
	_check("后台按新线路准时交付一次", early == 6 and clone.state.material_count("metal") == 12
		and arrived.size() == 1 and arrived[0].payload.level_id == 4 and arrived[0].payload.index == 0)
	var returned: bool = clone.load_level(cfg).ok
	var depots: Array = clone.state.logistics.depots
	_check("冻结后回访：场址、仓序、已接线和未接线状态正确", returned and depots.size() == 2
		and clone.state.facilities.facility_starter.pos == site.position and depots[0].pos == relocation.position
		and depots[0].connected and depots[0].path == relocation.path and depots[0].packet.is_empty()
		and depots[1].pos == second and not depots[1].connected and depots[1].path.is_empty())
	var path := SaveManager.path(SaveManager.SAVE)
	var main_hash := FileAccess.get_sha256(path)
	var backup := SaveManager.path(SaveManager.BACKUP)
	saved.schema_version = SaveManager.Migration.SWEEPER_SCHEMA + 1
	var file := FileAccess.open(backup, FileAccess.WRITE)
	file.store_string(JSON.stringify(saved, "", true, true))
	file.close()
	var backup_hash := FileAccess.get_sha256(backup)
	_check("新版备份锁槽且主备字节不变", SaveManager.slots()[1].status == "future"
		and not SaveManager.start_slot(2, "continue").ok and not SaveManager.save(clone)
		and FileAccess.get_sha256(path) == main_hash and FileAccess.get_sha256(backup) == backup_hash)


## 先模拟旧版存档，再通过实际制造命令和写盘轮换留下可用的 v12 备份。
func _industrial_schema() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	var main := SaveManager.path(SaveManager.SAVE)
	var backup := SaveManager.path(SaveManager.BACKUP)
	var old := _old(_new().snapshot(),12)
	var file := FileAccess.open(main, FileAccess.WRITE)
	file.store_string(JSON.stringify(old, "", true, true))
	file.close()
	var old_hash := FileAccess.get_sha256(main)
	var opened := SaveManager.start_slot(1,"continue")
	_check("允许读取 v12 原档", opened.ok and not SaveManager.recovered)
	if not opened.ok:
		return
	var sim: Simulation = opened.simulation
	sim.state.robot.pos = START + Vector2.DOWN
	sim.state.add_materials({"metal": 5, "plastic": 1})
	var blank := sim.submit({"type": "manufacture", "payload": {"line": "industrial", "amounts": [3, 0, 0]}})
	var parts := {"alloy_blank/%d" % int(blank.data.get("grade", -1)): 1}
	var made: bool = blank.ok and sim.submit({"type": "manufacture", "payload": {
		"line": "industrial", "amounts": [2, 1, 0], "parts": parts}}).ok
	var stored: bool = made and sim.submit({"type": "blueprint", "payload": {"action": "save"}}).ok and SaveManager.save(sim)
	_check("工业图纸写盘并保留完整 v12 备份", stored and FileAccess.get_sha256(backup) == old_hash)
	if not stored:
		return
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(main))
	_check("工业档使用高于 v12 的当前格式，旧版可识别为未来版本",
		data.schema_version == WorldState.SCHEMA_VERSION and data.schema_version > 12)
	var loaded := Simulation.new()
	_check("新档重启保留工业产品与 model 2 图纸的确切品质", SaveManager.load_into(loaded)
		and not SaveManager.recovered and loaded.snapshot().industry == sim.snapshot().industry
		and loaded.snapshot().production == sim.snapshot().production
		and loaded.snapshot().production.plans.plan_1.versions[0].model == 2
		and loaded.snapshot().production.last.parts == parts)
	data.schema_version = SaveManager.Migration.SWEEPER_SCHEMA + 1
	file = FileAccess.open(main, FileAccess.WRITE)
	file.store_string(JSON.stringify(data, "", true, true))
	file.close()
	var newer_hash := FileAccess.get_sha256(main)
	var before := loaded.snapshot()
	_check("未来主档拒绝回退至 v12 备份，禁止自动保存且主备不变",
		not SaveManager.load_into(loaded) and not SaveManager.recovered and loaded.snapshot() == before
		and SaveManager.slots()[0].status == "future" and not SaveManager.start_slot(1, "continue").ok
		and not SaveManager.save(loaded) and FileAccess.get_sha256(main) == newer_hash
		and FileAccess.get_sha256(backup) == old_hash)
