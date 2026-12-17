extends "res://tests/test_kelp_fuel_storage.gd"

## X / 06.2。沿用 v27 的成熟西水、旧炉和轴承订单。只预置 40 币及一枚精密转子。
## 回岸、解锁、跨区、点火、购买、安装和开停都走正式输入或命令。
const ROTOR := "precision_rotor/4"
const PERIOD := 600
const TARGET := 3


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	var sim := _commission()
	if sim:
		_fuel_cycle(sim.snapshot())
		_away(sim)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _farm(sim: Simulation) -> Dictionary:
	return sim.query({"kind": "kelp_farm"})


func _send(sim: Simulation, kind: String, payload: Dictionary) -> bool:
	return sim.submit({"type": kind, "payload": payload}).ok


func _configure(sim: Simulation, run: bool, keep := 6, quota := TARGET) -> bool:
	return _send(sim, "set_kelp_farm", {"world_seed": SEED, "level_id": 1, "enabled": run, "keep": keep, "quota": quota})


func _commission() -> Simulation:
	var dest := SaveManager.path(SaveManager.SAVE)
	if not _check("只复制校验过的 v27 藻床实档", FileAccess.get_sha256(LEGACY) == DIGEST
			and DirAccess.copy_absolute(ProjectSettings.globalize_path(LEGACY), ProjectSettings.globalize_path(dest)) == OK):
		return null
	var entry := _settle(0)
	if not _check("旧档原时继续，无额外离线收益", entry.phase == &"done" and entry.report.is_empty()):
		return null
	var sim: Simulation = entry.simulation
	var w := sim.state
	var bed := sim.query({"kind": "kelp"})
	if not _check("西水原有八株一份库存，未建采藻机", bed.population == 8 and bed.stored == 1
			and bed.get("farm") == _farm(sim) and not _farm(sim).installed and not _farm(sim).blueprint.owned):
		return null
	w.industry.coins = 40
	w.industry.discovered["precision_rotor"] = true
	w.industry.products[ROTOR] = 1
	var q: Dictionary = _farm(sim).blueprint.quote
	if not _check("买图纸一次扣四十币，不赠机组", _send(sim, "merchant_buy", q)
			and not _send(sim, "merchant_buy", q) and w.industry.coins == 0
			and _farm(sim).blueprint.owned and not _farm(sim).installed):
		return null
	var order: Dictionary = _farm(sim).quotes.get(ROTOR, {})
	if not _check("核销真实转子，默认停机且周期为六百步", _send(sim, "install_kelp_farm", order)
			and not _send(sim, "install_kelp_farm", order) and not w.industry.products.has(ROTOR)
			and not _farm(sim).enabled and _farm(sim).period_ticks == PERIOD and _farm(sim).remaining == PERIOD):
		return null
	_check("拒低于生态底线或非标准配额", not _configure(sim, true, 5) and not _configure(sim, true, 6, 2)
		and not _farm(sim).enabled and _farm(sim).keep == 6)
	if not _check("旧制造排程只做完预留批次，不重置已付有机炉时", _send(sim, "blueprint", {"action": "stop"})
			and sim.snapshot().power.grid.fuel == {"region_01": 299}):
		return null
	return sim


func _fuel_cycle(origin: Dictionary) -> void:
	var sim := Simulation.new()
	if not _check("读档分支保留转子及许可，启动单一采藻任务", sim.restore(origin).ok and _configure(sim, true)):
		return
	var w := sim.state
	var base := w.tick
	sim.advance_to(base + 10)
	_check("两路电源均关时无免费工时", _farm(sim).remaining == PERIOD and _farm(sim).stored == 1)
	var choice := {"world_seed": SEED, "level_id": 1, "source_id": "region_01", "fuel_id": KELP}
	if not _check("只启用生物质炉，旧炉烧完后才切海藻", _send(sim, "set_biomass_fuel", choice)
			and _send(sim, "set_power", {"source_id": "region_01", "enabled": true})):
		return
	base = w.tick
	sim.advance_to(base + 299)
	_check("原炉供电二百九十九步，未提前吃藻", _farm(sim).remaining == 301 and w.material_count(KELP) == 1)
	sim.advance_to(base + 599)
	_check("下一炉三百步后库存用尽，距采收还差一步", _farm(sim).remaining == 1 and w.material_count(KELP) == 0
		and w.power.fuel_totals()[KELP] == 1)
	sim.advance_to(base + 600)
	_check("禁止以未收获的海藻自供电", _farm(sim).remaining == 1 and _farm(sim).harvested == 0)
	if not _check("仅补一步基地供电", _send(sim, "set_power", {"source_id": "starter", "enabled": true})):
		return
	sim.advance_to(base + 601)
	_check("实际收获第一份，落库前不能参与同一步点火", _farm(sim).harvested == 1
		and w.material_count(KELP) == 1 and w.power.fuel_totals()[KELP] == 1)
	if not _check("关基地电源，改由新产物供下一炉", _start(sim)):
		return
	sim.advance_to(base + 602)
	_check("下一步仅扣刚采的一份，第二批实获一步", w.material_count(KELP) == 0
		and w.power.fuel_totals()[KELP] == 2 and _farm(sim).remaining == PERIOD - 1 and _farm(sim).quota == 2)


func _drive(sim: Simulation, goal: Vector2) -> bool:
	for i in 100:
		var offset: Vector2 = goal - sim.state.robot.pos
		if offset.length() < 0.065:
			sim.reset_move_input()
			return true
		if not _send(sim, "set_move_input", {"direction": (offset * 4.0).limit_length()}):
			return false
		sim.advance_to(sim.state.tick + 1)
	return false


func _gate(sim: Simulation) -> bool:
	var w := sim.state
	var route := w.water.route_to_station(sim.map, w.robot.pos, w.robot.radius)
	if route.is_empty():
		return false
	for point in route.path:
		if not _drive(sim, point):
			return false
	if not w.water.station_access(w.robot.pos) or not w.cargo.is_empty():
		return false
	var hint := sim.query({"kind": "directions", "id": 2})
	if hint.get("hops", []) != [2] or hint.get("path", []).is_empty():
		return false
	var outward := Vector2.ZERO
	for road in w.water.roads:
		if road.target == 2:
			outward = Vector2(road.dir)
			break
	if outward == Vector2.ZERO:
		return false
	for point: Vector2 in hint.path:
		if not _drive(sim, point):
			return false
	for step in 25:
		if not _send(sim, "set_move_input", {"direction": outward}):
			return false
		sim.advance_to(sim.state.tick + 1)
		if sim.state.level_id == 2:
			sim.reset_move_input()
			# 亲自过界才有新区访问权。回来再开机，保留精确的离区剩余工时。
			return sim.query({"kind": "visited"}) == {1: true, 2: true} \
				and sim.load_level(ConfigLoader.load_level_config(0, SEED)).ok 				and sim.state.level_id == 1 and sim.state.cargo.is_empty()
	return false


func _away(sim: Simulation) -> void:
	if not _check("待命时沿真实航线返岸，开过边界后回首区，未采藻", _gate(sim) and _farm(sim).harvested == 0):
		print("GATE ", sim.state.robot.pos, " ", sim.query({"kind": "visited"}))
		return
	if not _check("恢复电源，启用三份配额", _send(sim, "set_power", {"source_id": "starter", "enabled": true})
			and _configure(sim, true)):
		return
	sim.advance_to(sim.state.tick + 100)
	if not _check("作业一百步后离区，保留五百步", sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok
			and _farm(sim).remaining == PERIOD - 100 and not _configure(sim, false)
			and SaveManager.save(sim)):
		return
	var start := sim.snapshot()
	var start_pop: int = _farm(sim).population
	_check("唯一全局机组，原区域不持有影子设备", start.schema_version >= 33 and start.has("kelp_farm")
		and not start.regions["1"].has("kelp_farm"))
	var online := Simulation.new()
	if not _check("异区在制可独立恢复", online.restore(start).ok):
		return
	var ticks := 90 * 30
	var events := online.advance_to(int(start.tick) + ticks)
	var cuts := events.filter(func(e): return e.type == &"kelp_harvested")
	if not _check("跨区三次收获，首批只补余下五百步", cuts.size() == TARGET
			and cuts[0].tick == start.tick + 500 and cuts[2].tick == start.tick + 1700
			and cuts.all(func(e): return e.payload.automatic and e.payload.quantity == 1 and e.payload.level_id == 1)):
		return
	var row := _farm(online)
	_check("九十秒自然长三株、采三株，库存由一变四且配额归零自动停机",
		row.population == start_pop and row.stored == 4 and row.harvested == TARGET
		and row.quota == 0 and not row.enabled and row.remaining == PERIOD)
	var cold := _settle(90)
	if not _check("离线按实收报告三份，未混入纤维、销售或耗材", cold.phase == &"done"
			and cold.report.get("kelp_harvested") == TARGET and cold.report.harvested == 0
			and cold.report.sold == 0 and cold.report.material_delta.get(KELP) == 3 and not cold.report.has("fuel_used")):
		print("COLD ", cold.code, " ", cold.report)
		return
	var after: Simulation = cold.simulation
	var actual := after.snapshot()
	var expected := online.snapshot()
	for field in ["tick", "kelp_farm", "ecology", "power", "materials", "industry", "production"]:
		_check("真实冷启动与在线一致 · " + field, actual[field] == expected[field])
	var again := _settle(90)
	if not _check("同钟重开无重复结算", again.phase == &"done" and again.report.is_empty()
			and _farm(again.simulation).stored == 4 and _farm(again.simulation).harvested == TARGET):
		return
	after = again.simulation
	if not _check("回到原区后调高留量并恢复连续作业", after.load_level(ConfigLoader.load_level_config(0, SEED)).ok
			and _configure(after, true, 11, -1)):
		return
	after.advance_to(after.state.tick + 30)
	_check("保护线以内不倒计时，原料不变", _farm(after).reason == &"no_surplus" and _farm(after).remaining == PERIOD
		and _farm(after).stored == 4)
	after.advance_to(after.state.tick + 4500)
	_check("生长到十二株后才继续采，手动暂停能保住新收成", _farm(after).population >= 11 and _farm(after).stored > 4
		and _configure(after, false, 11, -1))
	var paused: Dictionary = after.snapshot().kelp_farm
	after.advance_to(after.state.tick + PERIOD)
	_check("停机不累计工时、原件未改写", paused == after.snapshot().kelp_farm and FileAccess.get_sha256(LEGACY) == DIGEST)
