extends SceneTree

## W10/W15。合成起始资金及原料，建造、跨缝、运料、改线、驻留和恢复走正式模拟。
const VERSION := 3
const SEED := 2024
const SIZE := Vector2i(2048, 1024)
const CLOCK := 1700000000
const A := preload("res://data/automation_rules.gd")
const Offline := preload("res://systems/progress/offline_settlement.gd")
const ReceiptReport := preload("res://systems/progress/offline_report.gd")
const ReportPolicy := preload("res://systems/progress/offline_policy.gd")
const DIRS := [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]

var sim: Simulation
var yes := 0
var no := 0
var crossed := 0

func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	SaveManager.use_test_directory()
	SaveManager.set_test_time(CLOCK)
	var opened := SaveManager.start_slot(1, "new", SEED, VERSION, SIZE)
	var ok := _check("新建隔离 v3 槽", opened.ok and SaveManager.is_test_directory())
	if ok:
		sim = opened.simulation
		ok = _fixture()
	print("通过 %d 项，失败 %d 项" % [yes, no])
	quit(0 if ok and yes == 20 and no == 0 else 1)


func _check(label: String, ok: bool) -> bool:
	if ok:
		yes += 1
	else:
		no += 1
	print("[PASS] " if ok else "[FAIL] ", label)
	return ok


func _cmd(kind: String, payload: Dictionary = {}) -> Dictionary:
	var result := sim.submit({"type": kind, "payload": payload})
	if not result.ok and kind not in ["water_module", "survey_recovery", "move_depot", "freight_link", "connect_depot"]:
		print("command rejected ", kind, ": ", result.get("code"), " ", payload)
	return result


func _base() -> Dictionary:
	return sim.state.facilities.values()[0]


func _go(target: Vector2, radius := 0.08) -> bool:
	for i in 70:
		var delta: Vector2 = target - sim.state.robot.pos
		if delta.length() <= radius:
			return true
		if not _cmd("set_move_input", {"direction": (delta * 5.0).limit_length()}).ok:
			return false
		sim.advance_to(sim.state.tick + 1)
	return false


func _walk(target: Vector2) -> bool:
	var geo := sim.state.water.geo
	if not geo.in_center(sim.state.level_id, sim.state.robot.pos):
		if not _global_walk(geo.absolute(sim.state.level_id, Vector2i(target.floor()))):
			return false
		return _go(target)
	var cfg := ConfigLoader.load_level_config(sim.state.level_id - 1, SEED, VERSION, SIZE)
	var dry := TestMap.new()
	dry.setup(cfg.map_width, cfg.map_height, cfg.blocked_cells)
	var from := Vector2i(sim.state.robot.pos.floor())
	var dest := Vector2i(target.floor())
	if from != dest:
		var path := dry.find_path(from, dest, false)
		if path.is_empty():
			return false
		for c in path:
			if not _go(Vector2(c) + Vector2.ONE * 0.5):
				return false
	return _go(target)


func _wait(ticks: int) -> Array:
	_cmd("set_move_input", {"direction": Vector2.ZERO})
	return sim.advance_to(sim.state.tick + ticks)


func _close_open() -> bool:
	if not SaveManager.save(sim):
		return false
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok or SaveManager.recovered:
		return false
	sim = opened.simulation
	return true


func _visits() -> int:
	return sim.state.visited.size()


func _global_walk(goal: Vector2i) -> bool:
	var geo := sim.state.water.geo
	var from: Vector2i = geo.absolute(sim.state.level_id, Vector2i(sim.state.robot.pos.floor()))
	var path := geo.path(from, goal, false, true)
	if from != goal and path.is_empty():
		print("unreachable field cell ", from, " -> ", goal)
		return false
	for world_cell in path:
		var ok := false
		for i in 70:
			var local: Vector2i = geo.relative(sim.state.level_id, world_cell)
			var delta: Vector2 = Vector2(local) + Vector2.ONE * 0.5 - sim.state.robot.pos
			if delta.length() < 0.09:
				ok = true
				break
			if not _cmd("set_move_input", {"direction": (delta * 5.0).limit_length()}).ok:
				return false
			var prior := sim.state.level_id
			sim.advance_to(sim.state.tick + 1)
			if prior != sim.state.level_id:
				crossed += 1
		if not ok:
			print("stalled actual movement towards ", world_cell, " at ", sim.state.level_id, " ", sim.state.robot.pos)
			return false
	return true


func _eligible_at(base: WorldState, map: TestMap, p: Vector2) -> bool:
	return not base.logistics.preview(base, map, p).is_empty()


func _open_depot(p: Vector2, expected: int) -> bool:
	if not _cmd("depot", {"position": p}).ok:
		print("refused depot ", sim.state.level_id, " ", p)
		return false
	var offer := sim.query({"kind": "route", "index": expected})
	return not offer.is_empty() and _cmd("connect_depot", offer).ok


func _paid_offer(index: int) -> Dictionary:
	return sim.query({"kind": "freight_quote", "target": 2, "from_depot": index, "to_depot": index})


func _distance(a: Vector2i, b: Vector2i) -> int:
	var dx := absi(a.x - b.x)
	return mini(dx, SIZE.x - dx) + absi(a.y - b.y)


func _shortest(a: Vector2i, b: Vector2i, upper: int) -> int:
	var geo := sim.state.water.geo
	var queue: Array[Vector2i] = [a]
	var depth := {a: 0}
	var front := 0
	while front < queue.size():
		var c := queue[front]
		front += 1
		if c == b:
			return depth[c]
		var n: int = depth[c] + 1
		if n > upper:
			continue
		for d in DIRS:
			var p: Vector2i = c + d
			p.x = posmod(p.x, SIZE.x)
			if n + _distance(p, b) > upper or depth.has(p) or geo.world_depth(p) != WorldState.Water.LAND:
				continue
			queue.append(p)
			depth[p] = n
	return -1


func _fixture_cross(to: int, site: Vector2i) -> bool:
	# Explicit fixture positioning, then actual wrapped route and movement/crossing by direction and ticks.
	var geo := sim.state.water.geo
	var here: int = sim.state.level_id
	var from := geo.absolute(to, site) + (Vector2i.LEFT if here == 1 else Vector2i.RIGHT)
	from.x = posmod(from.x, SIZE.x)
	if geo.owner(from) != here or geo.world_depth(from) != WorldState.Water.LAND:
		return false
	sim.state.robot.pos = Vector2(geo.relative(here, from)) + Vector2.ONE * 0.5
	return _global_walk(geo.absolute(to, site)) and sim.state.level_id == to and sim.state.visited.has(to)


func _select_ports() -> Array:
	# 按固定种子的原地形选两对仓口，不为找商业路线扫描地图、改地表或移除阻碍。
	var direct := [Vector2(63.5, 5.5), Vector2(0.5, 5.5)]
	var around := [Vector2(61.5, 46.5), Vector2(2.5, 46.5)]
	var geo := sim.state.water.geo
	var cfg := ConfigLoader.load_level_config(1, SEED, VERSION, SIZE)
	var other := WorldState.new()
	other.setup(cfg)
	var map := TestMap.new()
	map.setup(cfg.map_width, cfg.map_height, cfg.blocked_cells)
	for pair in [direct, around]:
		if not _eligible_at(sim.state, sim.map, pair[0]) or not _eligible_at(other, map, pair[1]):
			return []
	var start: Vector2i = geo.absolute(1, Vector2i(61, 46))
	var end: Vector2i = geo.absolute(2, Vector2i(2, 46))
	var linear := _distance(start, end)
	var dry := _shortest(start, end, linear + 18)
	if dry < 1 or dry <= linear:
		return []
	around.append_array([dry, linear])
	return [direct, around]


func _receipt_events(rows: Array, code: StringName) -> Array:
	return rows.filter(func(e): return e.get("type") == code)


func _econ(subject: Simulation) -> Dictionary:
	var s := subject.snapshot()
	var out := {}
	for key in ["tick", "level_id", "materials", "industry", "freight", "regions", "depots", "facilities",
			"devices", "ecology", "power", "production", "water", "cargo", "visited", "field_taken"]:
		out[key] = s.get(key)
	return out


func _fixture() -> bool:
	var ports := _select_ports()
	if not _check("真实仓口可建，独立经线 BFS 确认可绕开阻碍",
			ports.size() == 2 and not ports[0].is_empty() and not ports[1].is_empty()):
		print("ports ", ports)
		return false
	var direct: Array = ports[0]
	var around: Array = ports[1]
	print("F FIXTURE ports=", direct, " detour=", around)
	sim.state.materials = {"metal": 40, "plastic": 40, "organic": 20}
	sim.state.industry.coins = 1500
	if not _open_depot(direct[0], 0) or not _open_depot(around[0], 1):
		return _check("源仓按建造、付费接线正式命令建立", false)
	var dst := Vector2i((direct[1] as Vector2).floor())
	if not _fixture_cross(2, dst):
		return _check("合成起点后的真实向东通行", false)
	# Move away from the target footprint so build does not stand inside the warehouse.
	if not _walk(_base().pos) or not _open_depot(direct[1], 0) or not _open_depot(around[1], 1):
		return _check("目标仓按建造、付费接线正式命令建立", false)
	if not _fixture_cross(1, Vector2i((direct[0] as Vector2).floor())):
		return _check("合成起点后的真实向西通行", false)
	if not _check("东西向两次通行，获得两个真实到访权", crossed == 2 and _visits() == 2):
		return false
	var prior := sim.snapshot()
	var offer := _paid_offer(0)
	var detour := _paid_offer(1)
	if not _check("询价不扣费，同纬度环绕相邻仅一币六步",
			not offer.is_empty() and offer.from_cell.x == SIZE.x - 1 and offer.to_cell.x == 0
			and offer.from_cell.y == offer.to_cell.y and offer.cells == 1 and offer.price == 1
			and offer.ticks == 6 and prior == sim.snapshot()):
		return false
	if not _check("绕障价等于独立 BFS 最短步数",
			not detour.is_empty() and detour.cells == around[2] and detour.cells > around[3]
			and detour.price == detour.cells and detour.ticks == 6 * detour.cells and prior == sim.snapshot()):
		return false
	var bad := offer.duplicate(true)
	bad.price = 0
	if not _check("篡改单据拒绝且不会改账",
			not _cmd("freight_link", bad).ok and prior == sim.snapshot()):
		return false
	var cash := sim.state.industry.coins
	var first := _cmd("freight_link", offer)
	var actual := sim.state.industry.coins
	var repeat := _cmd("freight_link", offer)
	var stale := _cmd("freight_link", detour)
	if not _check("按一格准确扣费，同票重放和旧布局票拒绝",
			first.ok and actual == cash - 1 and not repeat.ok and not stale.ok):
		return false
	var lock: Dictionary = sim.query({"kind": "industry"}).freight
	if not _check("仅占住源端实仓，不锁无关物流仓",
			lock.bound_depots == [0] and not lock.bound_facility
			and not _cmd("move_depot", {"index": 0, "position": Vector2(57.5, 55.5)}).ok):
		return false
	var baseline_metal := sim.state.material_count("metal")
	_base().output = {"metal": 2} # sole seeded test packet, local logistics itself transports it to the mouth
	var events := []
	for i in 600:
		events.append_array(_wait(1))
		if not _receipt_events(events, &"dispatch_sent").is_empty():
			break
	var sent := _receipt_events(events, &"dispatch_sent")
	if not _check("真实本地线只供一个跨区包，发车前未增库存",
			sent.size() == 1 and sent[0].payload.units == 2 and sim.state.material_count("metal") == baseline_metal):
		print("F FIXTURE Send events=", sent, " materials=", sim.state.materials, " freight=", sim.snapshot().freight)
		return false
	detour = _paid_offer(1)
	if not _check("允许改计划但保留原车目标与货包",
			not detour.is_empty() and _cmd("freight_link", detour).ok
			and sim.state.industry.coins == cash - 1 - detour.price
			and sim.snapshot().freight[0].trip.network.from_depot == 0
			and sim.snapshot().freight[0].network.from_depot == 1):
		return false
	if not _cmd("trade", {"action": "buy", "id": "metal", "quantity": A.AUTO_STOCK - baseline_metal}).ok:
		return _check("发车后合法买料填至自动入库上限", false)
	if not _cmd("freight", {"target": 0}).ok:
		return _check("停发新车，不取消在途原车", false)
	_wait(9)
	var freight: Dictionary = sim.query({"kind": "industry"}).freight
	if not _check("总库已满，保留原包与目标仓；可读回",
			freight.lines.size() == 1 and freight.lines[0].blocked_reason == &"stock_full"
			and freight.lines[0].planned == 0 and freight.lines[0].to_depot == 0 and freight.lines[0].units == 2
			and freight.bound_depots == [0] and sim.state.material_count("metal") == A.AUTO_STOCK
			and _close_open()):
		return false
	var here: Vector2 = _base().pos
	# Park a real fabricated sweeper. Let it continue from the same source after switch.
	if not _walk(here):
		return _check("走回实体处理场旁再造机", false)
	var built := _cmd("craft_device")
	if not built.ok or not _cmd("device", {"id": built.events[0].payload.device_id, "action": "station"}).ok:
		return _check("用正确原料造机并登记驻留", false)
	var cap := sim.state.material_count("metal")
	if cap < A.AUTO_STOCK and not _cmd("trade", {"action": "buy", "id": "metal", "quantity": A.AUTO_STOCK - cap}).ok:
		return _check("制造实扣后再买回上限材料", false)
	# No empty remote transfer allowed until save includes the blocked packet. The rig can now leave its source.
	if not _fixture_cross(2, dst) or not SaveManager.save(sim):
		return _check("切走后保存驻留源区与阻塞目标", false)
	var before := sim.snapshot()
	if not _check("源区留驻机，目标留原包及接收仓互锁", before.regions["1"].residents.size() == 1
			and sim.query({"kind": "industry"}).freight.bound_depots == [0]
			and before.freight[0].trip.cargo == {"metal": 2}):
		return false
	var bytes := FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE))
	var clone := Simulation.new()
	var stored = JSON.parse_string(bytes)
	var origin: Vector2 = sim.state.robot.pos
	var duration := 1200
	if not _check("磁盘 JSON 独立解码并作为在线对照", stored is Dictionary and clone.restore(stored).ok):
		return false
	clone.advance_to(clone.state.tick + duration)
	var job := Offline.new()
	SaveManager.set_test_time(CLOCK + 40)
	var row := job.begin(1, CLOCK + 40)
	for i in 64:
		if row.phase != &"running":
			break
		job.pump()
		row = job.progress()
	if not _check("实际离线40秒与在线1200步逐字段一致",
			row.phase == &"done" and row.completed_ticks == duration
			and _econ(row.simulation) == _econ(clone) and row.simulation.state.robot.pos == origin):
		print("F OFFLINE row=", row.get("phase"), "/", row.get("code"), " completed=", row.get("completed_ticks"))
		if row.simulation != null:
			for field in _econ(clone):
				if _econ(row.simulation)[field] != _econ(clone)[field]:
					print("DIFF ", field, " ", str(_econ(row.simulation)[field]).left(220), " | ", str(_econ(clone)[field]).left(220))
		return false
	sim = row.simulation
	var rec := sim.snapshot()
	var remaining_before: Array = before.regions["1"].waste
	var remaining_after: Array = rec.regions["1"].waste
	var units_before := _remaining_units(remaining_before)
	var units_after := _remaining_units(remaining_after)
	print("F RESIDENT CLEANUP ", units_before, " -> ", units_after, " duration=", duration, " ore=", sim.state.material_count("metal"))
	if not _check("离线驻留实际清理且原车不改、不越库存上限",
			units_after < units_before and rec.freight[0].trip.cargo == {"metal": 2}
			and rec.freight[0].trip.remaining == 0):
		return false
	if not _cmd("trade", {"action": "sell", "id": "metal", "quantity": 20}).ok:
		return _check("实卖材料使自动库存腾出空间", false)
	_receipt_report(false)
	_receipt_report(true)
	var after := _wait(1)
	var arrival := _receipt_events(after, &"dispatch_arrived")
	var deposit := _receipt_events(after, &"freight_arrived").filter(func(e): return e.payload.get("level_id", 2) == 2 and e.payload.get("index") == 0)
	if not _check("原车下步送旧目的仓且仅一次入账",
			arrival.size() == 1 and arrival[0].payload.target == 2 and arrival[0].payload.units == 2
			and deposit.size() == 1 and deposit[0].payload.materials == {"metal": 2}
			and sim.snapshot().freight.is_empty() and _receipt_events(_wait(2), &"dispatch_arrived").is_empty()
			and _close_open() and sim.snapshot().freight.is_empty()):
		return false
	return _check("停发状态重开保持，原目标仓解锁",
			sim.query({"kind": "industry"}).freight.bound_depots.is_empty())

## 另起只读克隆：同一批真实模拟回执给报表，不改下面原封不动的货运旅程。
func _receipt_report(add_local_packet: bool) -> void:
	var copy := Simulation.new()
	var name := "同一步的付费包与普通仓包各入总库一次" if add_local_packet else "一笔付费包从接仓到总库只计一次"
	if not copy.restore(sim.snapshot()).ok:
		_check(name, false)
		if add_local_packet:
			_check("只到仓不认入库", false)
		return
	if add_local_packet:
		# 隔离夹具仅在第二个已真实建好并接线的仓布置原包，不造事件、不直接加库存。
		var other: Dictionary = copy.state.logistics.depots[1]
		other.packet = {"metal": 2}
		other.remaining = 1
	var plan := ReportPolicy.plan(CLOCK, CLOCK + 1, copy.state.tick)
	var report := ReceiptReport.new()
	var staged_only := ReceiptReport.new()
	report.begin(copy, plan)
	staged_only.begin(copy, plan)
	var events: Array = copy._advance_automation(copy.state.tick, plan.target_tick).events
	var dispatch := _receipt_events(events, &"dispatch_arrived")
	var deposits := _receipt_events(events, &"freight_arrived")
	var wanted := 2 if add_local_packet else 1
	var expected_ports := [0, 1] if add_local_packet else [0]
	var ports := deposits.map(func(e): return e.payload.index)
	var exact := dispatch.size() == 1 and deposits.size() == wanted and ports == expected_ports
	if exact:
		exact = deposits.all(func(e): return e.tick == dispatch[0].tick and e.payload.materials == {"metal": 2})
	# 同一片重复入口仍不重复累计；两批数量相同，不能用 tick 或货种去重。
	report.record(events)
	report.record(events)
	staged_only.record(dispatch)
	var view := report.finish(copy)
	_check(name, exact and view.get("shipped") == wanted and view.get("local_deliveries") == wanted
		and view.get("remote_deliveries") == 0 and view.get("material_delta") == {"metal": 2 * wanted}
		and view.get("coin_delta") == 0)
	if add_local_packet:
		var stage_view := staged_only.finish(copy)
		_check("截取真实跨区交接回执而无总库签收时不报入库", stage_view.get("shipped") == 0
			and stage_view.get("local_deliveries") == 0 and stage_view.get("remote_deliveries") == 0)


func _remaining_units(rows: Array) -> int:
	var n := 0
	for row in rows:
		n += int(row.remaining)
	return n
