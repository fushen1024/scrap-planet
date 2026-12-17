extends SceneTree

## 仅合成存档。先切换到每次启动独立的测试目录，再调用任何磁盘入口。
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_migration()
	_future_versions()
	_slots()
	_generated_region()
	_invalid_identity()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _write(path: String, data: Dictionary) -> String:
	var disk := data.duplicate(true)
	if disk.schema_version >= 19:
		disk.last_wall_time = 1700000000
	var text := JSON.stringify(disk, "", true, true)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()
	return text


## Build explicit legacy evidence, not a live level-unlock override. Both center rows use their native seed and capacity.
func _old(snapshot: Dictionary, last := 2) -> Dictionary:
	snapshot.schema_version = 41
	snapshot.unlocked_level = last
	snapshot.erase("visited")
	snapshot.erase("waypoints")
	snapshot.water.erase("diving")
	return snapshot


func _two_regions(seed_value := ConfigLoader.DEFAULT_WORLD_SEED) -> Simulation:
	var home := Simulation.new()
	home.setup(ConfigLoader.load_level_config(0,seed_value))
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(1,seed_value))
	sim.state.add_materials({"metal": 17})
	var data := _old(sim.snapshot())
	data.regions = {"1":home.state.region_save()}
	_check("历史两区原生记录可经正式恢复 " + str(seed_value), sim.restore(data).ok)
	return sim


func _migration() -> void:
	var base := _two_regions()
	for version in range(3, 11):
		var data := _old(base.snapshot())
		data.schema_version = version
		data.erase("world_seed")
		data.regions["1"].erase("world_seed")
		if version < 10:
			data.erase("freight")
		if version < 7:
			data.erase("water")
		if version < 6:
			data.erase("production")
			data.erase("depots")
			data.regions["1"].erase("depots")
		if version < 5:
			data.erase("industry")
		if version == 3:
			data.pollution = base.state.pollution.to_array()
			for field in ["regions", "generator_version", "unlocked_level", "gate_inside", "base_capacity", "buff_timer"]:
				data.erase(field)
		var sim := Simulation.new()
		var ok: bool = sim.restore(JSON.parse_string(JSON.stringify(data, "", true, true))).ok
		var current := sim.snapshot() if ok else {}
		var remote: Dictionary = current.get("regions", {}).get("1", {})
		_check("v%d 非首区旧档迁移：世界 2024，第二区仍为 7777" % version,
			ok and current.schema_version == WorldState.SCHEMA_VERSION and current.get("world_seed") == 2024
			and current.generator_version == 1 and current.seed == 7777 and current.water.seed == 2024
			and (version == 3 or (remote.get("world_seed") == 2024 and remote.generator_version == 1))
			and sim.state.material_count("metal") == 17 and Simulation.new().restore(current).ok)


func _future_versions() -> void:
	SaveManager.use_test_directory()
	var sim := _two_regions()
	var main := SaveManager.path(SaveManager.SAVE)
	var backup := SaveManager.path(SaveManager.BACKUP)
	var original := _write(main, sim.snapshot())
	_write(backup, sim.snapshot())
	for change in ["generator", "remote", "water", "schema"]:
		var data := sim.snapshot()
		match change:
			"generator": data.generator_version = 99
			"remote": data.regions["1"].generator_version = 99
			"water": data.water.version = 99
			"schema": data.schema_version = 99
		var future := _write(main, data)
		_check("未知 %s 不回退、不能覆盖主档" % change,
			SaveManager.slots()[0].status == "future" and not SaveManager.load_into(Simulation.new())
			and not SaveManager.start_slot(1, "continue").ok and not SaveManager.start_slot(1, "replace").ok
			and not SaveManager.save(sim) and FileAccess.get_file_as_string(main) == future
			and FileAccess.get_file_as_string(backup) == original)
	var newer := sim.snapshot()
	newer.generator_version = 99
	_write(main, sim.snapshot())
	var future_backup := _write(backup, newer)
	_check("备份生成器较新时同样保护整槽",
		SaveManager.slots()[0].status == "future" and not SaveManager.load_into(Simulation.new())
		and not SaveManager.save(sim) and FileAccess.get_file_as_string(backup) == future_backup)
	_write(backup, sim.snapshot())
	var previous := SaveManager.path(SaveManager.PREVIOUS)
	var future_archive := _write(previous, newer)
	_check("未知归档只锁替换和恢复，现有主档可继续",
		SaveManager.start_slot(1, "continue").ok and not SaveManager.start_slot(1, "restore").ok
		and not SaveManager.start_slot(1, "replace").ok and FileAccess.get_file_as_string(previous) == future_archive)


func _slots() -> void:
	SaveManager.use_test_directory()
	_check("越界种子不创建存档",
		not SaveManager.start_slot(1, "new", -1).ok and not SaveManager.start_slot(1, "new", 2147483648).ok
		and SaveManager.slots()[0].status == "empty")
	var first := SaveManager.start_slot(1, "new", 0)
	_check("零种子可用，首区地图种子与世界种子分开",
		first.ok and first.simulation.snapshot().world_seed == 0 and first.simulation.snapshot().seed == 2024
		and first.simulation.snapshot().water.seed == 0 and first.simulation.snapshot().generator_version == 2)
	if not first.ok:
		return
	var path := SaveManager.path(SaveManager.SAVE)
	var content := FileAccess.get_file_as_string(path)
	var loaded := Simulation.new()
	var read_ok := SaveManager.load_into(loaded)
	var second := SaveManager.start_slot(2, "new", 2147483647)
	var third := SaveManager.start_slot(3, "new")
	var rows := SaveManager.slots()
	_check("三档摘要隔离且区分默认与边界种子",
		second.ok and third.ok and rows[0].get("world_seed") == 0 and rows[1].get("world_seed") == 2147483647
		and rows[2].get("world_seed") == 2024 and SaveManager.active_slot == 3)
	_check("旧会话及直接读取的旧模拟不能串档",
		read_ok and not SaveManager.save(first.simulation) and not SaveManager.save(loaded)
		and FileAccess.get_file_as_string(path) == content)
	var resumed := SaveManager.start_slot(1, "continue", 5)
	_check("继续存档忽略新种子", resumed.ok and resumed.simulation.snapshot().world_seed == 0)
	var reset := SaveManager.start_slot(2, "replace")
	var entry: Dictionary = SaveManager.slots()[1]
	_check("重开后的摘要保留上个世界的种子",
		reset.ok and entry.world_seed == 2024 and entry.previous.get("world_seed") == 2147483647)
	var prior := SaveManager.start_slot(2, "restore")
	_check("恢复旧档种子不污染另外两档",
		prior.ok and prior.simulation.snapshot().world_seed == 2147483647 and SaveManager.slots()[1].previous.world_seed == 2024
		and FileAccess.get_file_as_string(path) == content and SaveManager.slots()[2].world_seed == 2024)


func _generated_region() -> void:
	SaveManager.use_test_directory()
	var result := SaveManager.start_slot(1, "new", 97)
	if not result.ok:
		_check("选种建档", false)
		return
	var sim: Simulation = result.simulation
	sim.state.water.equipment = 2
	var wet_id := "water_-3_26"
	_check("水道种子的原生水废可登记", sim.state.water.take_find(wet_id,sim.state.water.find_layer(wet_id)))
	_write(SaveManager.path(SaveManager.SAVE), _old(sim.snapshot(),4))
	var entitled := SaveManager.start_slot(1,"continue")
	if not entitled.ok:
		_check("载入旧远区交通授权",false)
		return
	sim = entitled.simulation
	var generated := ConfigLoader.load_level_config(3, 97)
	var written: bool = sim.load_level(generated).ok and SaveManager.save(sim)
	var reopened := SaveManager.start_slot(1,"continue") if written else {}
	if not reopened.get("ok",false):
		_check("生成区作为当前区可重载",false)
		return
	sim = reopened.simulation
	_check("生成区作为当前区可重载", reopened.ok
		and sim.state.level_id == 4 and sim.state.seed_value == generated.seed and sim.snapshot().world_seed == 97)
	var removed: String = sim.state.wastes.keys()[0]
	for i in int(sim.state.wastes[removed].remaining):
		sim.state.take_one_waste(removed)
	sim.state.add_device("dev_1", sim.state.facilities.values()[0].pos, 4)
	sim.state.devices.dev_1.stationed = true
	var old_pollution := sim.state.pollution.sparse_values()
	written = sim.load_level(ConfigLoader.load_level_config(1, 97)).ok and SaveManager.save(sim)
	reopened = SaveManager.start_slot(1,"continue") if written else {}
	var ok: bool = reopened.get("ok",false)
	var clone: Simulation = reopened.get("simulation")
	_check("非首区读档恢复水道和远区种子",
		ok and clone.state.water.taken.has("water_-3_26") and clone.snapshot().regions["4"].world_seed == 97
		and clone.snapshot().regions["4"].seed == generated.seed)
	_check("回访生成区保留清理、污染和驻留设备",
		ok and clone.load_level(generated).ok and not clone.state.has_waste(removed)
		and clone.state.pollution.sparse_values() == old_pollution and clone.state.devices.size() == 1
		and clone.state.devices.dev_1.stationed)


func _invalid_identity() -> void:
	var sim := _two_regions()
	var other := _two_regions(97)
	var current := other.snapshot()
	var alien := sim.snapshot()
	# 让异种子、同区号的旧数据先进入校验缓存，再尝试拼接。
	var warmed: bool = Simulation.new().restore(alien).ok
	for field in ["cached", "missing", "negative", "fraction", "overflow", "string", "version",
			"region_missing", "region_seed", "region_version", "retry", "water", "downgrade"]:
		var bad := current.duplicate(true)
		match field:
			"cached": bad.regions["1"] = alien.regions["1"]
			"missing": bad.erase("world_seed")
			"negative": bad.world_seed = -1
			"fraction": bad.world_seed = 97.1
			"overflow": bad.world_seed = 2147483648
			"string": bad.world_seed = "97"
			"version": bad.generator_version = 1
			"region_missing": bad.regions["1"].erase("world_seed")
			"region_seed": bad.regions["1"].world_seed = 98
			"region_version": bad.regions["1"].generator_version = 1
			"retry": bad.regions["1"].seed += 1
			"water": bad.water.seed = 2024
			"downgrade":
				bad = _old(bad)
				bad.schema_version = 10
		_check("拒绝错配，原世界不变：" + field,
			warmed and not other.restore(bad).ok and other.snapshot() == current)
