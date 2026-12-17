extends SceneTree

## 07.1：真实 Simulation、隔离三槽、可控整数时钟。通过相同起点对照在线自动事件。
const PATH := "res://systems/progress/offline_settlement.gd"
const START := 1700000000
const EXPECTED := 34
var service: Script
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _new() -> Simulation:
	SaveManager.use_test_directory()
	SaveManager.set_test_time(START)
	return SaveManager.start_slot(1, "new").simulation


func _finish(job, budget := 500) -> Dictionary:
	for _i in budget:
		if job.progress().phase != &"running":
			break
		job.pump()
	return job.progress()


func _finance() -> void:
	var sim := _new()
	sim.state.add_materials({"metal": 15})
	var rule := {"world_seed": sim.state.world_seed, "id": "metal", "enabled": true,
		"min_price": 4, "keep": 3, "priority": "salvage_union"}
	if not _check("真实自动销售规则保存到隔离槽", sim.submit({"type": "set_auto_sale", "payload": rule}).ok
			and SaveManager.save(sim)):
		return
	var before := sim.snapshot()
	_check("空闲直跳不能越过第一个自动销售窗口", sim._automation_idle_until(1800) <= 150
		and not sim._advance_idle(0, 151).ok and sim.snapshot() == before)
	var online := Simulation.new()
	if not _check("同一存档准备对照", online.restore(before).ok):
		return
	online.advance_to(150)
	SaveManager.set_test_time(START + 5)
	var job = service.new()
	var row: Dictionary = job.begin(1)
	if not _check("开始时不激活副本、不提前展示报告", row.phase == &"running" and row.simulation == null
			and row.report.is_empty() and row.total_ticks == 150 and sim.snapshot() == before):
		return
	row = _finish(job)
	if not _check("第 150 步交易完成后才移交报告与新会话", row.phase == &"done" and row.completed_ticks == 150
			and row.report.coin_delta == 40 and row.report.sold == 8 and row.simulation != sim):
		return
	var paid: Simulation = row.simulation
	_check("销售和币与在线相同，旧会话不能写回", paid.state.industry.coins == 40
		and paid.state.material_count("metal") == 7 and paid.snapshot().merchants == online.snapshot().merchants
		and paid.snapshot().trade == online.snapshot().trade and sim.snapshot() == before and not SaveManager.save(sim))
	var disk := Simulation.new()
	_check("重新读取主档恰为同一笔结果", SaveManager.load_into(disk) and disk.snapshot() == paid.snapshot())
	var reopened = service.new()
	row = reopened.begin(1)
	_check("同刻重开不重复结算、无二次报告", row.phase == &"done" and row.report.is_empty()
		and row.simulation.snapshot() == paid.snapshot())
	SaveManager.set_test_time(START - 10)
	var rollback = service.new()
	row = rollback.begin(1)
	_check("回拨不降水位、不补算", row.phase == &"done" and row.code == &"rollback"
		and row.report.is_empty() and row.simulation.state.tick == 150)


func _command(sim: Simulation, name: String, data: Dictionary) -> bool:
	return sim.submit({"type": name, "payload": data}).ok


func _line(sim: Simulation) -> bool:
	return _command(sim, "manufacture", {"amounts": [2, 1, 0]}) \
		and _command(sim, "blueprint", {"action": "save"}) \
		and _command(sim, "blueprint", {"action": "start", "id": "plan_1", "rev": 1})


## Build only historical fixtures; do not add transport permissions to a running world.
func _old(data: Dictionary, version: int, last: int) -> Dictionary:
	data.schema_version = version
	data.unlocked_level = last
	data.erase("visited")
	data.erase("waypoints")
	data.water.erase("diving")
	return data


func _entitled(last: int) -> Simulation:
	var sim := _new()
	var source := _old(sim.snapshot(),41,last)
	source.saved_at = START
	source.last_wall_time = START
	var file := FileAccess.open(SaveManager.path(SaveManager.SAVE),FileAccess.WRITE)
	if file == null:
		return null
	var written := file.store_string(JSON.stringify(source,"",true,true))
	file.close()
	if not written:
		return null
	return SaveManager.start_slot(1,"continue").get("simulation")


func _legacy() -> void:
	var sim := _new()
	# 隔离写入一个只有展示用 saved_at、没有离线水位的旧版主档。
	var old := _old(sim.snapshot(),18,1)
	old.erase("journal")
	old.saved_at = START - 86400
	var file := FileAccess.open(SaveManager.path(SaveManager.SAVE), FileAccess.WRITE)
	file.store_string(JSON.stringify(old, "", true, true))
	file.close()
	var job = service.new()
	var row: Dictionary = job.begin(1, START)
	_check("v18 初次打开只初始化水位，不用旧展示时间补产", row.phase == &"done"
		and row.code == &"initialize" and row.report.is_empty() and row.simulation.state.tick == 0)
	var retry = service.new()
	retry.begin(1, START + 1)
	row = _finish(retry)
	_check("旧档初始化之后只计算新增的一秒", row.phase == &"done"
		and row.report.credited_seconds == 1 and row.simulation.state.tick == 30)


func _plants() -> void:
	var sim := _new()
	for id in sim.state.wastes.keys():
		while sim.state.has_waste(id):
			sim.state.take_one_waste(id)
	sim.advance_to(1)
	sim.state.industry.coins = 100
	var stock := {"world_seed": sim.state.world_seed, "level_id": 1, "species": "fiber_grass", "quantity": 1}
	if not _check("真实购种引种并写盘", _command(sim, "buy_specimen", stock)
			and _command(sim, "introduce_species", stock) and SaveManager.save(sim)):
		return
	var before := sim.snapshot()
	_check("有种群的生境不走空白生境跳时", sim._automation_idle_until(901) == 1
		and not sim._advance_idle(1, 901).ok and sim.snapshot() == before)
	var online := Simulation.new()
	online.restore(before)
	online.advance_to(901)
	var job = service.new()
	job.begin(1, START + 30)
	var row := _finish(job)
	_check("第 900 个生长步真实繁殖，种群和计时与在线一致", row.phase == &"done"
		and row.simulation.query().populations == {"fiber_grass": 2}
		and row.simulation.snapshot().ecology == online.snapshot().ecology)


func _ordinary() -> void:
	var sim := _new()
	var bot: Vector2 = sim.state.wastes.values()[0].pos
	sim.state.robot.pos = bot
	sim.state.hp = 5
	var old_waste := sim.state.wastes.size()
	_command(sim, "set_move_input", {"direction": Vector2.RIGHT})
	_check("真实离线步不移动、不自动吸附", sim._advance_automation(0, 30).ok and sim.state.robot.pos == bot
		and sim.state.wastes.size() == old_waste and sim.state.cargo.is_empty() and sim.state.hp == 5)
	var f: Dictionary = sim.state.facilities.values()[0]
	sim.state.robot.pos = f.pos
	sim.state.active_buffs["yield"] = 1
	f.input = {"crushed_can": 1}
	var before := sim.snapshot()
	_check("在制物料不可快进，历史步和超大片拒绝", not sim._advance_idle(30, 60).ok
		and not sim._advance_automation(29, 30).ok and not sim._advance_automation(30, 63).ok
		and sim.snapshot() == before)
	_check("本步倍率先锁定后到期，不靠近修机", sim._advance_automation(30, 31).ok and f.job.mult == 3
		and not sim.state.active_buffs.has("yield") and sim.state.hp == 5)
	# Replace the obsolete level gate with a reproducible actual drive across the globe seam.
	# Same synthetic start and buffered steering for both: only the online path may move or arrive.
	var seed_value := 38157
	var gen := ConfigLoader.GLOBAL_GENERATOR_VERSION
	var size := ConfigLoader.DEFAULT_WORLD_SIZE
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0,seed_value,gen,size))
	sim.state.water.equipment = WorldState.Water.DEEP
	var geo := sim.state.water.geo
	var target := Simulation.new()
	target.setup(ConfigLoader.load_level_config(1,seed_value,gen,size))
	target.state.water.equipment = WorldState.Water.DEEP
	var start := Vector2.INF
	for y in range(2,62):
		var point := Vector2(63.99,y + 0.5)
		var landing := geo.locate(1,point + Vector2(0.1,0.0))
		if landing.get("id") == 2 and sim.state.water.can_stand(sim.map,point,sim.state.robot.radius) \
				and target.state.water.can_stand(target.map,landing.position,target.state.robot.radius):
			start = point
			break
	var online := Simulation.new()
	var ok := start.is_finite()
	if ok:
		sim.state.robot.pos = start
		ok = online.restore(sim.snapshot()).ok and _command(online,"set_move_input",{"direction":Vector2.RIGHT}) \
			and _command(sim,"set_move_input",{"direction":Vector2.RIGHT})
	if ok:
		online.advance_to(1)
	_check("相同待执行摇杆：在线越经线，离线不移动、不登记到访或快移权",
		ok and online.state.level_id == 2 and online.query({"kind":&"visited"}) == {1:true,2:true}
		and sim._advance_automation(0,1).ok and sim.state.robot.pos == start and sim.state.level_id == 1
		and sim.query({"kind":&"visited"}) == {1:true} and sim.query({"kind":&"waypoints"}) == {1:true})


## 对照时仅排除在线专属的道具刷新；工业 RNG、库存、机队、预约、远区和在途结构均逐项保留。
func _economy(sim: Simulation) -> Dictionary:
	var data := sim.snapshot()
	data.erase("buff_timer")
	data.erase("pickups")
	return data


func _freight() -> void:
	var sim := _entitled(3)
	if sim == null:
		_check("真实仓线和驻留设备就绪",false)
		return
	var ready: bool = sim.load_level(ConfigLoader.load_level_config(1)).ok \
		and sim.load_level(ConfigLoader.load_level_config(2)).ok and sim.load_level(ConfigLoader.load_level_config(0)).ok
	sim.state.robot.pos = Vector2(7.5, 27.5)
	sim.state.add_materials({"metal": 40, "plastic": 30})
	sim.state.industry.coins = 80
	ready = ready and _command(sim, "depot", {"position": Vector2(4.5, 28.5)}) \
		and _command(sim, "connect_depot", sim.query({"kind": "route", "index": 0})) \
		and _command(sim, "craft_device", {})
	if not _check("真实仓线和驻留设备就绪", ready):
		return
	var device: Dictionary = sim.state.devices.dev_0
	device.pos = Vector2(7.5, 26.5)
	for i in 4:
		sim.state.device_add_cargo(device, "crushed_can", 1)
	device.mode = "return"
	if not _check("跨区运输与自动制造合并保存", _command(sim, "device", {"action": "station", "id": "dev_0"})
			and _command(sim, "freight", {"target": 2}) and sim.load_level(ConfigLoader.load_level_config(2)).ok
			and _line(sim) and SaveManager.save(sim)):
		return
	var online := Simulation.new()
	online.restore(sim.snapshot())
	online.advance_to(120)
	var job = service.new()
	job.begin(1, START + 4)
	var row := _finish(job)
	_check("驻留卸货、跨区到货、原料加工和自动制造与在线逐字段一致", row.phase == &"done"
		and row.report.remote_deliveries == 1 and row.report.processed == 1 and row.report.produced == 1
		and _economy(row.simulation) == _economy(online))


func _power() -> void:
	var sim := _entitled(2)
	if sim == null:
		_check("本地、远区、水站、图纸共用一台太阳能机组",false)
		return
	sim.state.robot.pos = Vector2(7.5, 27.5)
	sim.state.add_materials({"metal": 40, "plastic": 24, "organic": 8})
	sim.state.add_device("dev_0", Vector2(7.5, 26.5), 4)
	sim.state.facilities.values()[0].input = {"crushed_can": 1}
	var water := sim.state.water
	water.equipment = 2
	for key in water.finds:
		if water.finds[key].item_id == "wet_drum":
			water.taken[key] = true
			water.station.input = {"wet_drum": 1}
			break
	var install := {"kind": "solar", "world_seed": sim.state.world_seed, "level_id": 1}
	if not _check("本地、远区、水站、图纸共用一台太阳能机组", _command(sim, "power_install", install)
			and _command(sim, "set_power", {"source_id": "starter", "enabled": false}) and _line(sim)
			and _command(sim, "device", {"action": "station", "id": "dev_0"})
			and _command(sim, "device", {"action": "pause", "id": "dev_0"})
			and sim.load_level(ConfigLoader.load_level_config(1)).ok):
		return
	sim.state.facilities.values()[0].input = {"crushed_can": 1}
	sim.advance_to(1)
	if not _check("四路在制有效工作量均从四分之一步开始", sim.snapshot().production.job.work_credit == 250000
			and SaveManager.save(sim)):
		return
	var online := Simulation.new()
	online.restore(sim.snapshot())
	online.advance_to(271)
	var job = service.new()
	job.begin(1, START + 9)
	var row := _finish(job)
	_check("分数工作量、跨区需求和真实产物与在线一致", row.phase == &"done" and row.report.processed == 3
		and row.report.produced == 1 and _economy(row.simulation) == _economy(online))


func _interruption() -> void:
	var sim := _new()
	sim.state.add_materials({"metal": 10, "plastic": 8})
	if not _check("准备会跨片的任务", _line(sim) and SaveManager.save(sim)):
		return
	var before := sim.snapshot()
	var revision := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	var job = service.new()
	job.begin(1, START + 6)
	var row: Dictionary = job.pump()
	_check("活跃首帧有限，未交付中间世界", row.phase == &"running" and row.completed_ticks == 32
		and row.report.is_empty() and row.simulation == null and sim.snapshot() == before)
	job.cancel()
	_check("取消不可继续派发，不修改原槽字节", job.pump().phase == &"cancelled"
		and revision == FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)))
	var stale = service.new()
	stale.begin(1, START + 6)
	stale.pump()
	sim.state.add_materials({"plastic": 1})
	var changed := SaveManager.save(sim)
	row = _finish(stale)
	var disk := Simulation.new()
	_check("同秒同槽同一步被另存后，不准旧候选覆盖", changed and row.phase == &"failed"
		and row.report.is_empty() and row.simulation == null and SaveManager.load_into(disk) and disk.snapshot() == sim.snapshot())
	var switched = service.new()
	switched.begin(1, START + 6)
	switched.pump()
	var other := SaveManager.start_slot(2, "new")
	row = switched.pump()
	_check("中断后切槽，旧任务作废且无报告", other.ok and row.phase == &"failed" and row.report.is_empty()
		and SaveManager.active_slot == 2)
	var next = service.new()
	next.begin(1, START + 6)
	row = _finish(next)
	_check("重新选择原槽从原基线完整结算一次", row.phase == &"done" and row.report.produced == 2
		and row.simulation.state.tick == 180 and SaveManager.active_slot == 1)


func _cap() -> void:
	var sim := _new()
	sim.state.add_materials({"metal": 4, "plastic": 2})
	if not _check("少量原料且生产规则保持启用", _line(sim) and SaveManager.save(sim)):
		return
	var job = service.new()
	var start := Time.get_ticks_usec()
	var row: Dictionary = job.begin(1, START + 86400)
	if not _check("24 小时按 12 小时截断而非丢掉真实水位", row.phase == &"running"
			and row.capped and row.total_ticks == 1296000):
		return
	row = _finish(job)
	print("CAP elapsed_usec=", Time.get_ticks_usec() - start, " ticks=", row.completed_ticks)
	if not _check("制造后缺原料才跳时，满额到 1296000 步", row.phase == &"done" and row.report.produced == 1
			and row.simulation.state.tick == 1296000 and row.simulation.snapshot().power.grid.last_tick == 1296000):
		return
	var same = service.new()
	row = same.begin(1, START + 86400)
	_check("超出部分不会在第二次开启再发一遍", row.phase == &"done" and row.report.is_empty()
		and row.simulation.state.tick == 1296000)


## 可选压力试验：用真实服务，分别记录读取、逐步工作和写盘移交耗时。
class Measured extends "res://systems/progress/offline_settlement.gd":
	var written_usec := 0
	var actual_steps := 0

	func _advance(first: int, last: int) -> Dictionary:
		actual_steps += last - first
		return super._advance(first, last)

	func _commit() -> Dictionary:
		var started := Time.get_ticks_usec()
		var result := super._commit()
		written_usec = Time.get_ticks_usec() - started
		return result


## 命令行附加 -- --active-cap；紧密连续派发，不代表真实显示帧率或 Android 耗时。
func _benchmark() -> void:
	var sim := _new()
	for id in sim.state.wastes.keys():
		while sim.state.has_waste(id):
			sim.state.take_one_waste(id)
	sim.advance_to(1)
	sim.state.industry.coins = 100
	sim.state.add_materials({"metal": 50000, "plastic": 25000})
	var stock := {"world_seed": sim.state.world_seed, "level_id": 1, "species": "fiber_grass", "quantity": 1}
	var ready := _command(sim, "buy_specimen", stock) and _command(sim, "introduce_species", stock) and _line(sim)
	for grade in 5:
		ready = ready and _command(sim, "set_auto_sale", {"world_seed": sim.state.world_seed, "id": "bearing/%d" % grade,
			"min_price": 1, "keep": 0, "priority": "salvage_union", "enabled": true})
	if not _check("长程真实三系统起点", ready and SaveManager.save(sim)):
		return
	var job := Measured.new()
	var start := Time.get_ticks_usec()
	var row: Dictionary = job.begin(1, START + 43200)
	var opened := Time.get_ticks_usec() - start
	var calls := 0
	var peak := 0
	for _frame in 40501:
		if row.phase != &"running":
			break
		var pump_start := Time.get_ticks_usec()
		row = job.pump()
		peak = maxi(peak, Time.get_ticks_usec() - pump_start - job.written_usec)
		calls += 1
	var elapsed := Time.get_ticks_usec() - start
	print("ACTIVE elapsed_usec=", elapsed, " read_usec=", opened, " pumping_usec=", elapsed - opened - job.written_usec,
		" write_usec=", job.written_usec, " pumps=", calls, " peak_active_usec=", peak, " kernel_steps=", job.actual_steps,
		" ticks=", row.completed_ticks, " result=", row.report)
	_check("12 小时活跃段完整结束", row.phase == &"done" and row.completed_ticks == 1296000 and job.actual_steps == 1296000 and not row.capped
		and row.simulation.state.tick == 1296001 and row.report.produced > 0 and row.report.sold > 0
		and row.simulation.query().populations.get("fiber_grass") == 12)


func _init() -> void:
	if ResourceLoader.exists(PATH):
		service = load(PATH)
		if OS.get_cmdline_user_args().has("--active-cap"):
			_benchmark()
		else:
			_finance()
			_legacy()
			_plants()
			_ordinary()
			_freight()
			_power()
			_interruption()
			_cap()
	else:
		_check("存在真实继续档离线结算入口", false)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	var expected := 2 if OS.get_cmdline_user_args().has("--active-cap") else EXPECTED
	quit(int(failed > 0 or passed != expected))
