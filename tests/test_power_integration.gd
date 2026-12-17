extends SceneTree

## 真实模拟的供电边界：同一时钟、同一电网，区域切换和 JSON 重开都不得补发时间。
const Historical := preload("res://tests/test_recovery_integration.gd")
const LegacyFixture := preload("res://tests/test_planet_integration.gd")
var passed := 0
var failed := 0
var sim: Simulation


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)
	return ok


func _new() -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	sim.state.robot.pos = sim.state.facilities.values()[0].pos + Vector2.DOWN
	sim.state.add_materials({"metal": 40, "plastic": 24, "organic": 8})
	sim.state.industry.coins = 20


## 只投影旧存档格式，保留各测试刻意检查的电网/工作进度字段。
static func early_power_frame(data: Dictionary, version: int, unlocked := 1) -> Dictionary:
	var raw := Historical.historic_profile(data, version, unlocked)
	raw.industry.erase("bench_level")
	for key in ["remediation", "planet", "journal", "recovery", "harvester_license", "harvesters", "refineries"]:
		raw.erase(key)
	if version < 17:
		raw.erase("trade")
	if version < 16:
		raw.erase("ecology")
	else:
		raw.ecology.version = 1
	return raw


static func same_tick_travel(world: Simulation, id: int) -> bool:
	var tick := world.state.tick
	var result := world.submit({"type": &"fast_travel", "payload": {"id": id}})
	return result.ok and world.state.level_id == id and world.state.visited.has(id) and world.state.tick == tick


func _submit(kind: String, payload: Dictionary) -> Dictionary:
	return sim.submit({"type": kind, "payload": payload})


func _starter(enabled: bool) -> bool:
	return _submit("set_power", {"source_id": "starter", "enabled": enabled}).ok


func _install(kind: String) -> bool:
	var cmd := {"world_seed": sim.state.world_seed, "level_id": sim.state.level_id, "kind": kind}
	var result := _submit("power_install", cmd)
	return result.ok and result.events.size() == 1 and result.events[0].type == &"power_changed"


func _auto() -> bool:
	return _submit("manufacture", {"amounts": [2, 1, 0]}).ok and _submit("blueprint", {"action": "save"}).ok \
		and _submit("blueprint", {"action": "start", "id": "plan_1", "rev": 1}).ok


func _reject(data: Dictionary) -> bool:
	var before := sim.snapshot()
	return not sim.restore(data).ok and sim.snapshot() == before


func _idle() -> void:
	_new()
	var before := sim.snapshot()
	var grid := sim.query({"kind": "power"})
	if not _check("工坊与独立查询同源，默认基地供电 96 且查询不改账", grid.get("starter_enabled") == true
			and grid.get("base_supply") == 96 and sim.query({"kind": "industry"}).power == grid and sim.snapshot() == before):
		return
	sim.advance_to(5)
	var now := sim.snapshot()
	_check("无载时全局电网每步只推进一次", now.schema_version >= 15 and now.power.grid.last_tick == 5
		and sim.query({"kind": "power"}).demand == 0 and sim.advance_to(5).is_empty() and sim.snapshot() == now)
	_check("开关只接受布尔值", not _submit("set_power", {"source_id": "starter", "enabled": 0}).ok and sim.snapshot() == now)
	var fake := {"kind": "solar", "world_seed": sim.state.world_seed, "level_id": 2}
	_check("不允许隔区伪造发电站", not _submit("power_install", fake).ok and sim.snapshot() == now)
	_check("一次安装只扣一次材料", _install("solar") and not _install("solar")
		and sim.state.material_count("metal") == 37 and sim.state.material_count("plastic") == 22)


func _late_receipt() -> void:
	_new()
	if not _check("断开基地电源后连接物流仓与自动轴承产线", _starter(false)
			and _submit("depot", {"position": Vector2(4.5, 28.5)}).ok
			and _submit("connect_depot", sim.query({"kind": "route", "index": 0})).ok and _auto()):
		return
	var f: Dictionary = sim.state.facilities.values()[0]
	f.input = {"crushed_can": 1}
	f.output = {"metal": 2}
	sim.state.materials.metal = 0
	var pos: Vector2 = sim.state.robot.pos
	_submit("set_move_input", {"direction": Vector2.DOWN})
	sim.advance_to(1)
	sim.reset_move_input()
	_check("零供电不阻止玩家移动或仓库发货，处理任务保持原时长", sim.state.robot.pos != pos
		and sim.query({"kind": "power"}).supply == 0 and sim.state.logistics.depots[0].remaining == 30 and f.job.get("remaining") == 60)
	var events := sim.advance_to(31)
	var line := sim.state.industry.production
	_check("运输仍准点到账；到货步不白送生产进度", sim.state.tick == 31 and f.job.remaining == 60 and line.job.is_empty()
		and events.any(func(e): return e.type == &"freight_arrived" and e.tick == 31) and sim.state.material_count("metal") == 2)
	sim.advance_to(32)
	_check("下一步新产线计入需求，断电期间保留整批预留", sim.query({"kind": "power"}).demand == 48
		and line.job.get("remaining") == 90 and not _submit("trade", {"action": "sell", "id": "metal"}).ok)
	_check("恢复基地电源", _starter(true))
	events = sim.advance_to(122)
	_check("恢复后只用余量，两个批次按时完成一次", events.filter(func(e): return e.type == &"auto_finished").size() == 1
		and events.any(func(e): return e.type == &"batch_completed" and e.tick == 92)
		and events.any(func(e): return e.type == &"auto_finished" and e.tick == 122))


func _wet_input() -> bool:
	var water := sim.state.water
	water.equipment = 2
	for key in water.finds:
		if water.finds[key].item_id == "wet_drum":
			water.taken[key] = true
			water.station.input = {"wet_drum": 1}
			return true
	return false


func _four_lines() -> void:
	_new()
	var travel_ready := LegacyFixture.legacy_fixture_access(sim, 2)
	var f: Dictionary = sim.state.facilities.values()[0]
	sim.state.add_device("dev_0", f.pos, 4)
	f.input = {"crushed_can": 1}
	if not _check("首区供电带到第二区，首区普通线驻留、水站和自动线全局共享",
			travel_ready and _install("solar") and _starter(false) and _auto() and _wet_input()
			and _submit("device", {"action": "station", "id": "dev_0"}).ok
			and _submit("device", {"action": "pause", "id": "dev_0"}).ok
			and same_tick_travel(sim, 2) and sim.state.tick == 0):
		return
	sim.state.facilities.values()[0].input = {"crushed_can": 1}
	sim.advance_to(1)
	var raw := sim.snapshot()
	var grid := sim.query({"kind": "power"})
	var local: Dictionary = raw.facilities[0].job
	var remote: Dictionary = raw.regions["1"].facilities[0].job
	var auto: Dictionary = raw.production.job
	var wet: Dictionary = raw.water.job
	_check("一份供给 24，四条在制线合计 96，电网仅保存于全局", grid.demand == 96 and grid.supply == 24
		and grid.efficiency == 0.25 and raw.power.grid.last_tick == 1 and not raw.regions["1"].has("power"))
	_check("本区、远区、水站、图纸同享 1/4 步，不因区数重复结算",
		[local, remote, wet, auto].all(func(job): return job.get("work_credit") == 250000)
		and local.remaining == 60 and remote.remaining == 60 and wet.remaining == 60 and auto.remaining == 90)
	var copy := Simulation.new()
	if not _check("分数工作量经 JSON 重开恢复", copy.restore(JSON.parse_string(JSON.stringify(raw, "", true, true))).ok
			and copy.snapshot() == raw):
		return
	var bad_power := raw.duplicate(true)
	bad_power.power.grid.last_tick = 0
	var missing := raw.duplicate(true)
	missing.erase("power")
	_check("电网错步或缺失时整档拒绝", _reject(bad_power) and _reject(missing))
	var old := early_power_frame(missing, 14, 2)
	# v42 驾驶后保留出生区容量；历史 v14/v15 的空舱快照必须用当前区原生容量。
	var legacy_base := ConfigLoader.road_capacity(ConfigLoader.load_level_list()[1])
	old.cargo_capacity += legacy_base - int(old.base_capacity)
	old.base_capacity = legacy_base
	var jobs := [old.facilities[0].job, old.regions["1"].facilities[0].job, old.water.job, old.production.job]
	for job in jobs:
		job.erase("work_credit")
	var valid_v14: bool = Simulation.new().restore(old).ok
	old.schema_version = 15
	old.power = raw.power.duplicate(true)
	var valid_v15: bool = Simulation.new().restore(old).ok
	for index in 4:
		old.schema_version = 14
		old.erase("power")
		jobs[index].work_credit = 250000
		_check("v14 不得偷带分数工作量：%s" % ["本区", "远区", "水站", "图纸"][index], valid_v14 and _reject(old))
		old.schema_version = 15
		old.power = raw.power.duplicate(true)
		jobs[index].work_credit = 1000000
		_check("v15 拒绝伪造一整步：%s" % ["本区", "远区", "水站", "图纸"][index], valid_v15 and _reject(old))
		jobs[index].erase("work_credit")
	var expected := sim.advance_to(239)
	var actual := copy.advance_to(239)
	_check("连续与读档推进到第 239 步完全一致，不能提前发料", expected == actual and sim.snapshot() == copy.snapshot()
		and expected.all(func(e): return e.type not in [&"batch_completed", &"auto_finished"]))
	expected = sim.advance_to(240)
	actual = copy.advance_to(240)
	_check("第 240 步本地、远区和水站同时完成，自动产线剩 30 步",
		expected == actual and sim.snapshot() == copy.snapshot() and sim.state.industry.production.job.remaining == 30
		and sim.state.facilities.values()[0].output == {"metal": 1}
		and sim.snapshot().regions["1"].facilities[0].output == {"metal": 1}
		and sim.state.water.station.output == {"metal": 1, "plastic": 2})
	_check("卸载三条产线后最后一条恢复全速", sim.advance_to(270).any(func(e): return e.type == &"auto_finished" and e.tick == 270))


func _migration() -> void:
	_new()
	var q := sim.query({"kind": "merchant_quote", "merchant_id": "salvage_union", "id": "metal", "quantity": 1})
	if not _check("准备已成交的 v14 商会档", _submit("merchant_sale", q).ok):
		return
	sim.advance_to(25)
	var old := early_power_frame(sim.snapshot(), 14)
	old.erase("power")
	if not _check("v14 迁移按存档步号初始化电网并保留商会库存", sim.restore(old).ok and sim.snapshot().get("power", {}).has("grid")
			and sim.snapshot().power.grid.last_tick == 25 and sim.snapshot().power.starter_enabled
			and sim.snapshot().power.sites.is_empty() and sim.snapshot().merchants == old.merchants):
		return
	sim.advance_to(26)
	_check("接续步不报错，不追发历史电量", sim.snapshot().power.grid.last_tick == 26 and sim.state.industry.coins == 26)
	_check("旧档显式空值不视为省略", _reject(old.merged({"power": null})))
	var built := _install("solar")
	var changed := early_power_frame(sim.snapshot(), 14)
	var control := changed.duplicate(true)
	control.erase("power")
	_check("带发电站的 v15 不能降级", built and Simulation.new().restore(control).ok and _reject(changed))


func _init() -> void:
	SaveManager.use_test_directory()
	_idle()
	_late_receipt()
	_four_lines()
	_migration()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == 32 else 1)
