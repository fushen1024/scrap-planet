extends SceneTree

## 机队必须自行带回每一整件陆地废品。玩家停在处理场，只在出料受阻时收取成品。
var passed := 0
var failed := 0
var collected := 0


func _init() -> void:
	SaveManager.use_test_directory()
	_test_near_base()
	_test_assignment()
	_test_turns()
	_test_backpressure()
	_test_live_regions()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _fixture(wastes: Array, blockers: Array = []) -> Simulation:
	var cfg := ConfigLoader.load_level_config(0)
	cfg.wastes = wastes
	cfg.blocked_cells = blockers
	cfg.buff_defs = {}
	var sim := Simulation.new()
	sim.setup(cfg)
	sim.state.robot.pos = sim.state.facilities.facility_starter.pos
	return sim


func _spawn(sim: Simulation, count: int) -> void:
	for i in count:
		sim.state.add_device("dev_%d" % i, sim.state.facilities.facility_starter.pos, 4)


func _load(sim: Simulation) -> int:
	var amount := 0
	for device in sim.state.devices.values():
		amount += int(device.cargo_used)
	return amount


func _device(sim: Simulation, action: String, position := Vector2.ZERO) -> bool:
	return sim.submit({"type": "device", "payload": {"id": "dev_0", "action": action, "position": position}}).ok


func _collect(sim: Simulation) -> bool:
	return sim.submit({"type": "collect_output", "payload": {"facility_id": "facility_starter"}}).ok


func _test_near_base() -> void:
	# 取正式第 11 区的两件末尾目标，保留原地形和 17 台初级机的负载条件。
	var cfg := ConfigLoader.load_level_config(10)
	cfg.wastes = cfg.wastes.filter(func(w): return w.id in ["w048", "w051"])
	cfg.buff_defs = {}
	var sim := Simulation.new()
	sim.setup(cfg)
	var f: Dictionary = sim.state.facilities.facility_starter
	sim.state.robot.pos = f.pos
	_spawn(sim, 17)
	_check("两件均位于原盲区", sim.state.wastes.size() == 2 and sim.state.wastes.values().all(
		func(w): return f.pos.distance_to(w.pos) < Simulation.DEVICE_IGNORE_NEAR_BASE))
	f.output = {"organic": 19, "metal": 9, "plastic": 4}
	f.input = {"crushed_can": 6}
	var events := sim.advance_to(1200)
	var pickups := events.filter(func(e): return e.type == &"device_collected")
	_check("17 台清扫机自动收尾且没有重复", pickups.size() == 2 and pickups[0].payload.waste_id != pickups[1].payload.waste_id
		and sim.state.wastes.is_empty() and sim.is_gate_active() and sim._reserved.is_empty())
	_check("两件均已送入受阻处理场", f.blocked and _load(sim) == 0 and f.input.get("broken_pail") == 1
		and f.input.get("broken_planter") == 1 and sim.state.facility_input_used(f) == 9)


func _test_assignment() -> void:
	var sim := _fixture([
		{"id": "near", "item_id": "crushed_can", "pos": Vector2(10.5, 27.5)},
		{"id": "far", "item_id": "crushed_can", "pos": Vector2(22.5, 27.5)}])
	_spawn(sim, 1)
	sim.advance_to(1)
	_check("默认先远征", sim.state.devices.dev_0.target_id == "far")
	_check("作业区设置", _device(sim, "zone", sim.state.robot.pos))
	sim.advance_to(600)
	_check("只收指定区域，不能擅自扩大作业半径", sim.state.has_waste("far") and not sim.state.has_waste("near") and sim._reserved.is_empty())
	_check("清除指定区后重新出发", _device(sim, "clear_zone"))
	sim.advance_to(1300)
	_check("撤销分区后全清并返航", sim.state.wastes.is_empty() and _load(sim) == 0)


func _test_turns() -> void:
	# 仅一格宽的折返路，隔岸目标的直线距离小于吸附半径。
	var walls := []
	for y in 64:
		if y != 34:
			walls.append([9, y])
		if y != 22:
			walls.append([11, y])
	var sim := _fixture([
		{"id": "turns", "item_id": "crushed_can", "pos": Vector2(12.25, 27.5)},
		{"id": "bank", "item_id": "crushed_can", "pos": Vector2(10.05, 27.5)}], walls)
	_spawn(sim, 1)
	var dev: Dictionary = sim.state.devices.dev_0
	dev.pos = Vector2(8.59, 27.5)
	var safe := true
	var outbound := false
	var across_wall := false
	for i in 1800:
		sim.advance_to(i + 1)
		if not sim.map.can_stand(dev.pos, 0.4):
			safe = false
		if not outbound and not sim.state.has_waste("bank"):
			across_wall = true
		if dev.pos.y > 34:
			outbound = true
	_check("绕过水道，不切墙角或隔岸吸附", safe and outbound and not across_wall and sim.state.wastes.is_empty())
	_check("折返路交货无滞留", dev.cargo_used == 0 and dev.mode == "idle" and sim.state.facilities.facility_starter.output.get("metal") == 2)


func _test_backpressure() -> void:
	var sim := _fixture([{"id": "last", "item_id": "crushed_can", "pos": Vector2(11.5, 27.5)}])
	_spawn(sim, 1)
	var f: Dictionary = sim.state.facilities.facility_starter
	f.output = {"metal": 36}
	f.input = {"crushed_can": f.input_limit}
	sim.advance_to(300)
	_check("处理场堵塞时整件等待", sim.state.wastes.is_empty() and _load(sim) == 1 and f.input.crushed_can == f.input_limit and f.output.metal == 36)
	_check("正常收取出料解除堵塞", _collect(sim))
	sim.advance_to(361)
	_check("处理场腾出格子后自动补交", _load(sim) == 0 and f.input.crushed_can == f.input_limit - 5 and f.output.metal == 6)


func _test_live_regions() -> void:
	var sim := Simulation.new()
	for index in 20:
		var cfg := ConfigLoader.load_level_config(index)
		cfg.buff_defs = {}
		sim.setup(cfg)
		var f: Dictionary = sim.state.facilities.facility_starter
		sim.state.robot.pos = f.pos
		_spawn(sim, 1 if index == 0 else 5)
		var expected := {}
		var remaining := {}
		for w in sim.state.wastes.values():
			remaining[w.id] = int(w.remaining)
			var yields: Dictionary = sim.state.item_materials[w.item_id]
			for key in yields:
				expected[key] = int(expected.get(key, 0)) + int(yields[key]) * int(w.remaining)
		var ok := true
		for cycle in 600:
			var events := sim.advance_to(sim.state.tick + 60)
			for event in events:
				if event.type == &"waste_collected":
					ok = false
				if event.type == &"device_collected":
					var id: String = event.payload.waste_id
					remaining[id] = int(remaining.get(id, 0)) - 1
					collected += 1
			var done: bool = sim.state.wastes.is_empty() and _load(sim) == 0 and f.input.is_empty()
			if f.blocked or (done and not f.output.is_empty()):
				if not _collect(sim):
					ok = false
					break
			if done:
				break
		ok = ok and sim.is_gate_active() and sim._reserved.is_empty() and _load(sim) == 0
		ok = ok and remaining.values().all(func(n): return n == 0) and expected == sim.state.materials
		if not ok:
			print("区 ", index+1, " 剩余 ", sim.state.wastes.size(), " 携带 ", _load(sim), " 应得 ", expected, " 实得 ", sim.state.materials, " tick ", sim.state.tick)
		_check("第 %02d 区自动全清并回收等量材料" % (index + 1), ok)
	_check("20 区共由设备回收 1312 件", collected == 1312)
