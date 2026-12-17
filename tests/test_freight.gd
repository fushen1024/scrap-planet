extends SceneTree

const Freight := preload("res://systems/world/freight.gd")
const Recycling := preload("res://core/recycling.gd")
var passed := 0
var failed := 0
var freight := Freight.new()
var a: WorldState
var b: WorldState
var c: WorldState
var running := {}
var input: Dictionary
var output: Dictionary
var events := []


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)
	return ok


func _world(id: int) -> WorldState:
	var world := WorldState.new()
	world.setup(ConfigLoader.load_level_config(id - 1))
	return world


func _setup() -> void:
	freight = Freight.new()
	a = _world(1)
	b = _world(2)
	c = _world(3)
	running = {"2": b, "3": c}
	input = a.facilities.values()[0]
	output = b.facilities.values()[0]
	events.clear()
	var cfg := ConfigLoader.load_level_config(0)
	var map := TestMap.new()
	map.setup(cfg.map_width, cfg.map_height, cfg.blocked_cells)
	a.add_materials({"metal": 3, "plastic": 2})
	a.industry.coins = 100
	var pos := Vector2(4.5, 28.5)
	var error := a.logistics.build(a, map, pos)
	if error == &"":
		error = a.logistics.connect_depot(a, map, a.logistics.quote(a, map, 0))
	if error != &"":
		push_error(error)


func _advance(count: int) -> void:
	for i in count:
		a.tick += 1
		freight.step(a, running, events)


func _routes() -> void:
	_setup()
	_check("未接线不能发货", freight.configure(b, {"1": a}, 1) == &"freight_depot")
	_check("拒绝同区和未拜访的目标", freight.configure(a, running, 1) == &"freight_target"
		and freight.configure(a, running, 4, 5) == &"freight_target")
	_check("拒绝已锁定目的地", freight.configure(a, running, 3, 2) == &"freight_target")
	_check("空闲线路可开启", freight.configure(a, running, 2) == &"" and freight.view(a, running).connected)
	b.logistics.depots = a.logistics.depots.duplicate(true)
	c.logistics.depots = a.logistics.depots.duplicate(true)
	_check("拒绝中转、回环、向发货区投递", freight.configure(b, {"3": c}, 3) == &"freight_conflict"
		and freight.configure(b, {"1": a}, 1) == &"freight_conflict"
		and freight.configure(c, {"1": a}, 1) == &"freight_conflict")
	_check("拒绝后线路不变", freight.view(a, running).target == 2 and freight.needed() == ["1", "2"])
	_check("空车停运释放调度", freight.configure(a, running, 0) == &"" and freight.needed().is_empty())
	running["10"] = _world(10)
	freight.configure(a, running, 10, 10)
	input.input = {"old_tire": 1}
	_advance(1)
	_check("首区绕过西侧水域，途经三个区域", freight.view(a, running).lines[0].duration == 180)
	_advance(179)
	var dest: Dictionary = running["10"].facilities.values()[0]
	_check("未到点不入库", dest.input.is_empty() and freight.view(a, running).lines[0].remaining == 1)
	_advance(1)
	_check("精确送达一次", dest.input == {"old_tire": 1} and events.size() == 2 and events[1].payload.level_id == 10)


func _cargo() -> void:
	_setup()
	freight.configure(a, running, 2)
	input.input = {"crushed_can": 9}
	Recycling.step(a, input)
	var job: Dictionary = input.job.duplicate(true)
	_advance(1)
	_check("在制品不外运", input.input == job.items and job == input.job and events[0].payload.units == 3)
	_advance(59)
	var result := {}
	for i in 59:
		result = Recycling.step(a, input)
	_check("原场不重复拆解", input.input.is_empty() and result == {"metal": 6})
	_advance(1)
	_check("剩余三件入邻区输入", output.input == {"crushed_can": 3} and events.size() == 2)
	for i in 60:
		result = Recycling.step(b, output)
	_check("目的地加工守恒", result == {"metal": 3} and output.input.is_empty())
	input.input = {"crushed_can": 1, "old_tire": 3, "wet_net": 1}
	_advance(1)
	_check("整件装载，排除水域专属件", freight.view(a, running).lines[0].units == 5
		and input.input == {"old_tire": 1, "wet_net": 1})
	freight.configure(a, running, 0)
	_check("停运保留在途", freight.view(a, running).target == 0 and freight.view(a, running).lines[0].stopping)
	output.input = {"crushed_can": output.input_limit}
	_advance(100)
	var blocked: Dictionary = freight.view(a, running).lines[0]
	_check("目的地满仓保留整车", blocked.blocked and blocked.remaining == 0 and blocked.units == 5)
	var reload := Freight.new()
	_check("重读堵塞中已停运的车", reload.restore(JSON.parse_string(JSON.stringify(freight.snapshot())),
		b, {"1": a.region_save()}, 3) and reload.view(b, {}).lines[0].blocked)
	output.input.clear()
	reload.step(b, {"1": a}, events)
	reload.step(b, {"1": a}, events)
	_check("腾空后一次入库，关闭线路", output.input == {"crushed_can": 1, "old_tire": 2}
		and reload.needed().is_empty() and events.size() == 4)


func _switch() -> void:
	_setup()
	freight.configure(a, running, 2)
	input.input = {"circuit_board": 3}
	_advance(5)
	freight.configure(a, running, 3)
	var line: Dictionary = freight.view(a, running).lines[0]
	_check("改线先送原车，再启新线", line.stopping and line.planned == 3 and line.target == 2 and freight.needed().size() == 3)
	b.logistics.depots = a.logistics.depots.duplicate(true)
	_check("原目的地收完货前禁止中转", freight.configure(b, {"3": c}, 3) == &"freight_conflict")
	var clone := Freight.new()
	var saved := freight.snapshot()
	_check("解锁新区不改写旧车行程", clone.restore(JSON.parse_string(JSON.stringify(saved)), a,
		{"2": b.region_save(), "3": c.region_save()}, 20) and clone.snapshot() == saved)
	freight = clone
	for i in 56:
		freight.step(c, {"1": a, "2": b}, events)
	_check("两端均在远区时完成原单并派新车", output.input == {"circuit_board": 2}
		and input.input.is_empty() and freight.view(c, {}).lines[0].remaining == 120 and events.size() == 3)
	_advance(125)
	_check("新线只投递剩余货物", c.facilities.values()[0].input == {"circuit_board": 1}
		and output.input == {"circuit_board": 2} and events.size() == 4)


func _invalid() -> void:
	_setup()
	freight.configure(a, running, 2)
	input.input = {"crushed_can": 2}
	_advance(1)
	var saved := freight.snapshot()
	var regions := {"2": b.region_save(), "3": c.region_save()}
	var row: Dictionary = saved[0].duplicate(true)
	row.trip.cargo.clear()
	_check("快照完全脱离运行库存", freight.snapshot() == saved)
	for pair in [["target", 1], ["target", 2.5], ["network", 1], ["remaining", -1], ["remaining", 61],
			["cargo", {}], ["cargo", {"wet_net": 1}], ["cargo", {"old_tire": 4}],
			["cargo", {"unknown": 1}], ["cargo", {"crushed_can": 1.5}]]:
		var invalid := saved.duplicate(true)
		invalid[0].trip[pair[0]] = pair[1]
		_check("拒绝非法在途数据 %s %s" % pair, not freight.restore(invalid, a, regions, 3) and freight.snapshot() == saved)
	_check("拒绝重复发车区", not freight.restore(saved + saved, a, regions, 3))
	_check("拒绝无目的地存档", not freight.restore(saved, a, {}, 3))
	regions["2"].depots = a.logistics.snapshot()
	_check("拒绝中转存档", not freight.restore(saved + [{"source": 2, "target": 3, "network": 3, "trip": {}}], a, regions, 3))
	a.logistics.depots.clear()
	_check("拒绝无发车设施存档", not freight.restore(saved, a, regions, 3) and freight.snapshot() == saved)


func _visit(sim: Simulation, id: int) -> bool:
	if not sim.load_level(ConfigLoader.load_level_config(id - 1)).ok:
		return false
	sim.state.robot.pos = sim._first_facility().pos
	return true


## 合成旧档快移许可，不伪造到访。用正式恢复入口把历史正网与新路线分开。
func _legacy_data(simulation: Simulation) -> Dictionary:
	var data := simulation.snapshot()
	data.schema_version = 41
	data.unlocked_level = 3
	data.erase("visited")
	data.erase("waypoints")
	data.water.erase("diving")
	return data


func _integrate() -> void:
	_setup()
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	sim.state.logistics = a.logistics
	var command := {"type": "freight", "payload": {"target": 2}}
	if not _check("恢复旧快移权不假造到访，仍不能收货", sim.restore(_legacy_data(sim)).ok
			and not sim.submit(command).ok and sim.snapshot().freight.is_empty()):
		return
	# 今日免费调度使用 network=0。把已访问两端制成历史 v41 同线，实迁后验证正网末车。
	var planned: bool = _visit(sim, 2) and _visit(sim, 1) and sim.submit(command).ok
	var old := _legacy_data(sim)
	if planned:
		old.freight[0]["network"] = 3
	if not _check("实际造访后可发车，旧版正网仍可恢复", planned and sim.restore(old).ok
			and sim.snapshot().freight[0].network == 3):
		return
	sim._first_facility().input = {"crushed_can": 4}
	var sent := sim.advance_to(1)
	_check("发车先于原场加工", sent.size() == 1 and sent[0].type == &"dispatch_sent" and sim._first_facility().input.is_empty())
	_check("停运后驾驶至第三区", sim.submit({"type": "freight", "payload": {"target": 0}}).ok and _visit(sim, 3))
	sim.advance_to(19)
	var resumed := Simulation.new()
	_check("双远区末车实际落盘恢复", SaveManager.save(sim) and SaveManager.load_into(resumed)
		and resumed.query({"kind": "industry"}).freight.lines[0].remaining == 42
		and resumed.snapshot().freight[0].trip.network == 3)
	var invalid := resumed.snapshot()
	invalid.freight[0].trip.cargo = {"crushed_can": 7}
	_check("无效货单不会覆盖当前会话", not resumed.restore(invalid).ok and resumed.snapshot() == sim.snapshot())
	var delivered := sim.advance_to(70)
	_check("重启前后末车交付事件一致", delivered == resumed.advance_to(70) and delivered.size() == 1
		and delivered[0].type == &"dispatch_arrived" and delivered[0].payload.level_id == 2 and sim.snapshot().freight.is_empty())
	var after := Simulation.new()
	_check("末车交货后重启不改变冻结状态", after.restore(sim.snapshot()).ok and sim.advance_to(170) == after.advance_to(170)
		and sim.snapshot().regions == after.snapshot().regions)
	_check("回访接收场", _visit(after, 2))
	after.advance_to(260)
	_check("回访完成拆解且不重复到账", after._first_facility().output == {"metal": 4}
		and after._first_facility().input.is_empty() and after.state.material_count("metal") == 0)


func _init() -> void:
	SaveManager.use_test_directory()
	_routes()
	_cargo()
	_switch()
	_invalid()
	_integrate()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
