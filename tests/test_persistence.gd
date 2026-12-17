extends SceneTree

const UNLOAD := {"type": &"unload_cargo", "payload": {"facility_id": "facility_starter"}}
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	_test_transactions()
	_test_reservations()
	_test_legacy()
	_test_invalid()
	_test_disk()
	_test_round_trip()
	_test_devices()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)


func _new(index := 0) -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(index))
	sim.state.robot.pos = sim.state.facilities.values()[0].pos
	return sim


func _test_transactions() -> void:
	var sim := _new()
	var f: Dictionary = sim.state.facilities.values()[0]
	f.input = {"crushed_can": 118}
	sim.state.add_cargo("crushed_can", 3)
	var result := sim.submit(UNLOAD)
	_check("部分卸货明细一致", result.ok and result.events.size() == 1 and result.data == result.events[0].payload
		and result.data.moved == [{"item_id": "crushed_can", "quantity": 2}])
	_check("入队后占满空间且未发料", sim.state.cargo == {"crushed_can": 1} and f.input.crushed_can == 120 and sim.state.materials.is_empty())
	f.input.crushed_can = 120
	var before := sim.snapshot()
	result = sim.submit(UNLOAD)
	_check("满仓拒绝无副作用", result.code == &"output_full" and result.events.is_empty() and sim.snapshot() == before)
	f.input = {}
	f.accepted_items = {"glass_bottle": true}
	before = sim.snapshot()
	result = sim.submit(UNLOAD)
	_check("不接收物品不消失", result.code == &"no_accepted_items" and sim.snapshot() == before and result.events.is_empty())
	f.accepted_items.clear()
	for id in sim.state.wastes.keys():
		sim.state.take_one_waste(id)
	sim.state.add_device("dev_1", f.pos, 4)
	var d: Dictionary = sim.state.devices.dev_1
	d.cargo = {"crushed_can": 3}
	d.cargo_used = 3
	f.input = {"crushed_can": 119}
	sim.advance_to(1)
	_check("设备部分交货保留余货", d.cargo_used == 2 and d.cargo.crushed_can == 2 and f.input.crushed_can == 120 and sim.state.materials.is_empty())
	f.input.crushed_can = 120
	var events := sim.advance_to(2)
	_check("设备满仓等待无入库事件", events.is_empty() and d.cargo_used == 2)
	sim.advance_to(60)
	var ready: bool = f.output.get("metal") == 6 and f.input.crushed_can == 114
	sim.advance_to(61)
	_check("设备恢复交货", ready and d.cargo_used == 0 and f.input.crushed_can == 116)
	_check("视图范围过滤", sim.query({"region": Rect2(60, 60, 1, 1)}).facilities.is_empty())


func _test_reservations() -> void:
	var world := _new().state
	var f: Dictionary = world.facilities.facility_starter
	f.input = {"crushed_can": 118}
	var a := {"crushed_can": 2}
	var b := {"crushed_can": 2}
	var first := world.reserve_batch(a, f)
	var blocked := world.reserve_batch(b, f)
	_check("最后两格不可重复预留", first.ticket > 0 and blocked.ticket == 0 and b.crushed_can == 2)
	world.cancel_batch(first.ticket)
	_check("取消后不扣货且旧票失效", a.crushed_can == 2 and world.commit_batch(first.ticket).is_empty())
	var next := world.reserve_batch(b, f)
	_check("释放后另一方可提交一次", world.commit_batch(next.ticket).size() == 1
		and b.is_empty() and world.commit_batch(next.ticket).is_empty())
	f.input.clear()
	var held := world.reserve_batch(a, f)
	_check("同一货物不能重复预留", world.reserve_batch(a, f).ticket == 0)
	f.input = {"crushed_can": 120}
	_check("提交前容量变化整批回滚", world.commit_batch(held.ticket).is_empty() and a.crushed_can == 2)
	f.input.clear()
	_check("回滚后来源和目标可复用", world.transfer_batch(a, f).moved.size() == 1 and a.is_empty())


func _test_legacy() -> void:
	var sim := _new(2)
	sim.state.upgrades.capacity = 1
	sim.state.cargo_capacity += 4
	sim.state.add_cargo("crushed_can", 1)
	sim.state.add_device("dev_1", sim.state.robot.pos, 4)
	sim.state.device_add_cargo(sim.state.devices.dev_1, "crushed_can", 1)
	var data := sim.snapshot()
	data.schema_version = 3
	data.pollution = sim.state.pollution.to_array()
	for key in ["regions", "generator_version", "unlocked_level", "gate_inside", "base_capacity", "buff_timer",
			"visited", "waypoints"]:
		data.erase(key)
	data.water.erase("diving")
	data.facilities[0].stacks = [{"item_id": "crushed_can", "quantity": 120}]
	data.devices[0].charges = 0
	var other := _new()
	var legacy_ok: bool = other.restore(data).ok
	_check("v3 跨区配置恢复", legacy_ok and other.state.level_id == 3 and other.state.cargo_capacity == 24
		and other.state.upgrades.capacity == 1 and other.query({"kind":&"visited"}) == {3:true}
		and other.query({"kind":&"waypoints"}) == {3:true})
	var device := other.state.get_device("dev_1")
	_check("旧设备与载货保留", not device.is_empty() and device.cargo_used == 1 and not device.has("charges"))
	if not legacy_ok:
		return
	_check("旧累计输入不再发料", other.state.facilities.facility_starter.input.is_empty() and other.state.materials.is_empty())
	_check("读档前后压扁罐各产一份金属", _process_one(sim) == 1 and _process_one(other) == 1)
	other.state.add_cargo("crushed_can", 1)
	other.state.apply_buff("yield")
	other.state.add_materials({"metal": 100, "plastic": 100})
	var fresh := Simulation.new()
	_check("新档恢复增益", fresh.restore(other.snapshot()).ok and fresh.state.buff_mult("yield") == 3.0)
	_check("增益收益一致", _process_one(fresh) == 3 and _process_one(other) == 3)
	var craft := fresh.submit({"type": &"craft_device"})
	_check("稀疏编号重载不覆盖", craft.ok and fresh.state.devices.size() == 2 and fresh.state.devices.dev_1.cargo.crushed_can == 1)


func _test_invalid() -> void:
	var sim := _new()
	var before := sim.snapshot()
	var old_world := sim.state
	for key in ["version", "map", "id", "quantity", "cargo", "capacity", "position", "facility", "region", "pollution", "upgrade", "type"]:
		var invalid := before.duplicate(true)
		match key:
			"version": invalid.schema_version = 99
			"map": invalid.map_id = "gen_999"
			"id": invalid.waste.append(invalid.waste[0])
			"quantity": invalid.waste[0].remaining = -1
			"cargo": invalid.cargo = [{"item_id": "crushed_can", "quantity": 13}]
			"capacity": invalid.cargo_capacity += 4
			"position": invalid.robot.x = -1
			"facility": invalid.facilities[0].input_limit = 0
			"region": invalid.regions["2"] = {"level_id": 2}
			"pollution": invalid.pollution["0"] = 8
			"upgrade": invalid.upgrades.magnet = 5
			"type": invalid.cargo = [false]
		_check("拒绝损坏字段 " + key, not sim.restore(invalid).ok and sim.state == old_world and sim.snapshot() == before)


func _write(name: String, value: String) -> void:
	var file := FileAccess.open(SaveManager.path(name), FileAccess.WRITE)
	file.store_string(value)
	file.close()


func _test_disk() -> void:
	var sim := _new()
	_check("初次写盘", SaveManager.save(sim))
	sim.state.add_materials({"metal": 5})
	_check("备份轮换", SaveManager.save(sim))
	var bad := sim.snapshot()
	bad.robot.x = -100
	_write(SaveManager.SAVE, JSON.stringify(bad))
	var other := _new(2)
	_check("语义损坏回退上一份", SaveManager.load_into(other) and SaveManager.recovered and other.state.level_id == 1 and other.state.materials.is_empty())
	_check("回退后可写新档", SaveManager.save(other))
	_write(SaveManager.SAVE, "{")
	_check("截断档仍可回退", SaveManager.load_into(other) and SaveManager.recovered)
	var future := '{"schema_version":99}'
	_write(SaveManager.SAVE, future)
	_check("未知版本保留原文", not SaveManager.load_into(other) and not SaveManager.save(other)
		and FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE)) == future)
	SaveManager.use_test_directory()
	_check("隔离目录写入", SaveManager.save(sim))
	var dir := DirAccess.open(SaveManager.directory)
	dir.make_dir(SaveManager.TEMP)
	_check("临时文件无法创建时保留好档", not SaveManager.save(sim) and SaveManager.load_into(other) and other.state.materials.metal == 5)
	dir.remove(SaveManager.TEMP)
	dir.make_dir(SaveManager.BACKUP)
	_check("重命名失败不误报", not SaveManager.save(sim) and SaveManager.load_into(other) and other.state.materials.metal == 5)


func _test_round_trip() -> void:
	var sim := _new()
	var start := sim.snapshot()
	sim.state.add_materials({"metal": 8, "plastic": 4})
	sim.submit({"type": &"upgrade", "payload": {"kind": "capacity"}})
	sim.state.add_cargo("crushed_can", 1)
	var before := sim.snapshot()
	var a := ConfigLoader.load_level_config(0)
	var b := ConfigLoader.load_level_config(1)
	_check("带货换区拒绝且状态不变", not sim.load_level(b).ok and before == sim.snapshot())
	_process_one(sim)
	var id: String = sim.state.wastes.keys()[0]
	sim.state.take_one_waste(id)
	var pollution := sim.state.pollution.to_array()
	_check("模拟阻止未解锁跳区", sim.load_level(b).code == &"level_locked")
	# Construct an explicit version-41 compatibility fixture. An old entitlement is not evidence of arrival.
	var old := sim.snapshot()
	old.schema_version = 41
	old.unlocked_level = 2
	old.erase("visited")
	old.erase("waypoints")
	old.water.erase("diving")
	var migrated: bool = sim.restore(old).ok
	_check("迁移旧快移权但不补造到访", migrated and sim.query({"kind":&"visited"}) == {1:true}
		and sim.query({"kind":&"waypoints"}) == {1:true,2:true})
	var consistent := migrated
	for i in range(10):
		consistent = consistent and sim.load_level(b).ok and sim.state.cargo_capacity == 16
		consistent = consistent and sim.load_level(a).ok and sim.state.cargo_capacity == 16
	_check("十轮往返无容量叠加", consistent)
	_check("回访污染、地面和材料守恒", sim.state.pollution.to_array() == pollution and not sim.state.has_waste(id) and sim.state.materials.metal == 1)
	SaveManager.use_test_directory()
	var written: bool = sim.load_level(b).ok and SaveManager.save(sim)
	var reopened := SaveManager.start_slot(1, "continue") if written else {}
	var restarted: Simulation = reopened.get("simulation")
	_check("跨区磁盘重启保留局部进度", reopened.get("ok", false) and restarted.load_level(a).ok
		and restarted.state.pollution.to_array() == pollution and not restarted.state.has_waste(id)
		and restarted.state.materials == sim.state.materials)
	var clone := Simulation.new()
	var twin := Simulation.new()
	clone.restore(start)
	twin.restore(start)
	for run in [clone, twin]:
		run.submit({"type": &"set_move_input", "payload": {"direction": Vector2.RIGHT}})
		run.advance_to(420)
	_check("等输入与步数得到一致世界", clone.snapshot() == twin.snapshot())


func _test_devices() -> void:
	var sim := _new()
	for id in sim.state.wastes.keys():
		sim.state.take_one_waste(id)
	sim.state.add_waste("only", "crushed_can", Vector2(32, 32), 1)
	for i in range(2):
		sim.state.add_device("dev_%d" % i, Vector2(32, 32), 4)
	var events := sim.advance_to(15)
	var count := 0
	for e in events:
		if e.type == &"device_collected":
			count += 1
	_check("双机争抢只结算一次", count == 1 and sim.state.devices.dev_0.cargo_used + sim.state.devices.dev_1.cargo_used == 1)


func _process_one(sim: Simulation) -> int:
	if not sim.submit(UNLOAD).ok:
		return -1
	sim.advance_to(sim.state.tick + 60)
	var result := sim.submit({"type": &"collect_output", "payload": {"facility_id": "facility_starter"}})
	return result.data.get("materials", {}).get("metal", 0)
