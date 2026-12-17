extends "res://tests/test_second_seed.gd"

## AR / 10.1 与 03.2。01–03 的陆地图固定，故比较首个随种子生成的 04 区。
## 指标是格心四邻域返场距离，不是跨区跳数、实际耗时或全世界最坏情况。
const Orders := preload("res://data/collection_rules.gd")
const CANDIDATES := [1, 7, 17, 42, 99, 137, 233, 997, 2025, 4096, 65535, 104729]
# 历史 04 区四邻格心 oracle，不以当前运行产生的行替换。
const HISTORIC_RADII := [Vector2i(16, 83), Vector2i(14, 79), Vector2i(24, 76), Vector2i(12, 88),
	Vector2i(13, 82), Vector2i(18, 75), Vector2i(16, 79), Vector2i(15, 74),
	Vector2i(10, 80), Vector2i(25, 78), Vector2i(15, 82), Vector2i(16, 77)]
const BILL := {"metal": 6, "plastic": 4}
const PRESSURE_DEBIT := {"metal": 8, "plastic": 2, "organic": 6}
# docs/PRESSURE_SEED.md：旧到达方式，三次三倍是这条历史输入，不是 v2 原生资源。
const OLD_ROLLED_BATCHES := 3
const OLD_EXTRA := {"metal": 6, "plastic": 6, "organic": 26}
const OLD_SALE := 6227
# 十九次实驾改变刷取步号；按工作清单、真实三倍出料、分区库存复算本路线。
const ROAD_BATCHES := {5: 2, 8: 2, 11: 2, 16: 3, 17: 2, 18: 2}
const ROAD_EXTRA := {"metal": 68, "plastic": 38, "organic": 50}
const RECOVERY_DEBIT := 3201
const REGION := 4
const PARTS := ["metal", "plastic", "organic"]
const Recycling := preload("res://core/recycling.gd")
var _base := {}
var _extra := {}
var _bonus_by_zone := {}
var _phase := {}
var _sale_value := 0


func _record_materials(ledger: Dictionary, id: String, qty: int) -> void:
	var output: Dictionary = sim.state.item_materials[id]
	for key in output:
		ledger[key] = ledger.get(key, 0) + int(output[key]) * qty


func _add_totals(target: Dictionary, values: Dictionary, mult := 1) -> void:
	for id in values:
		target[id] = int(target.get(id, 0)) + int(values[id]) * mult


func _sale(stock: Dictionary) -> int:
	var result := 0
	for i in PARTS.size():
		result += int(stock.get(PARTS[i], 0)) * IndustryRules.SELL[i]
	return result


func _begin_phase(id: Variant, native: Dictionary) -> void:
	_add_totals(_base, native)
	_phase = {"id": id, "native": native, "opening": sim.state.materials.duplicate(),
		"produced": {}, "extra": {}, "pending": {}, "verified": true}


## 逐区独立按 v2 原生名册算底账。吸附先于工作，本次刚过界的一件不会漏出名册。
func _observe_source() -> bool:
	var w := sim.state
	var source := ConfigLoader.load_level_config(w.level_id - 1, audit_seed)
	if source.generator_version != 2 or source.wastes.size() != w.initial_waste_count \
			or source.wastes.size() != w.wastes.size() + _arrived_pickups:
		return false
	var native := {}
	for waste in source.wastes:
		_record_materials(native, waste.item_id, waste.remaining)
	_begin_phase(w.level_id, native)
	return true


## 锁定在制任务配方，只有真实完成事件与独立原料表算出的三倍产物完全相符才入增益账。
func _observe_bonus_job() -> void:
	if _phase.is_empty() or is_same(_phase.id, "west"):
		return
	var job: Dictionary = sim._first_facility().job
	if job.get("mult", 1) <= 1 or job.remaining != Recycling.DURATION - 1:
		return
	if job.mult != 3 or not _phase.pending.is_empty():
		_phase.verified = false
		return
	var base := {}
	for id in job.items:
		_record_materials(base, id, job.items[id])
	_phase.pending = {"start": sim.state.tick, "base": base, "items": job.items.duplicate()}


func _observe_batches(events: Array) -> void:
	if _phase.is_empty() or is_same(_phase.id, "west"):
		return
	for e in events:
		if e.type != &"batch_completed" or e.payload.facility_id != sim._first_facility().id:
			continue
		var materials: Dictionary = e.payload.materials
		_add_totals(_phase.produced, materials)
		if _phase.pending.is_empty():
			continue
		var due: Dictionary = _phase.pending
		var expected := {}
		_add_totals(expected, due.base, 3)
		if materials != expected:
			_phase.verified = false
			continue
		_add_totals(_phase.extra, due.base, 2)
		_bonus_by_zone[_phase.id] = _bonus_by_zone.get(_phase.id, 0) + 1
		print("AR BONUS zone=", _phase.id, " start=", due.start, " finish=", e.tick, " items=", due.items,
			" rate=3 base=", due.base, " output=", materials)
		_phase.pending.clear()


func _advance_audited(steps: int) -> Array:
	var events := sim.advance_to(sim.state.tick + steps)
	_observe_batches(events)
	_observe_bonus_job()
	return events


## 沿用父脚本同样的摇杆与计数。截取真实出料事件作独立账，不改游戏状态或返回值。
func _step(direction: Vector2) -> void:
	if direction != last_dir:
		sim.submit({"type": &"set_move_input", "payload": {"direction": direction}})
		last_dir = direction
	var previous: Vector2 = sim.state.robot.pos
	for e in _advance_audited(1):
		match e.type:
			&"waste_collected":
				items += 1
				units += sim.state.unit_of(e.payload.item_id)
			&"level_cleared":
				clears += 1
			&"level_gate_reached":
				gates += 1
				final_gate = e.payload.final
	velocity = sim.state.robot.pos - previous


func _command(kind: String, payload: Dictionary) -> Dictionary:
	var r := super(kind, payload)
	# 水站保留父旅程原处理动线（60 步一领），独立核对实际领取事件与前后库存。
	if not _phase.is_empty() and is_same(_phase.id, "west") and r.ok and kind == "collect_output" \
			and payload.get("facility_id") == Water.WET:
		if r.events.size() != 1 or r.events[0].type != &"output_collected" or r.events[0].payload.facility_id != Water.WET:
			_phase.verified = false
		else:
			_add_totals(_phase.produced, r.events[0].payload.materials)
	return r


func _end_phase(debit: Dictionary = {}) -> bool:
	var expected: Dictionary = _phase.native.duplicate()
	_add_totals(expected, _phase.extra)
	var ok: bool = _phase.verified and _phase.pending.is_empty() and expected == _phase.produced
	var delta := _earned(_phase.opening)
	for id in PARTS:
		ok = ok and delta[id] == int(expected.get(id, 0)) - int(debit.get(id, 0))
	print("AR PHASE ", _phase.id, " native=", _phase.native, " bonus=", _phase.extra, " out=", _phase.produced,
		" debit=", debit, " delta=", delta, " ", "PASS" if ok else "FAIL")
	_add_totals(_extra, _phase.extra)
	_phase = {}
	return ok


func _finish_west() -> bool:
	if not _move(1):
		return false
	var native := {}
	for item in sim.state.water.finds.values():
		_record_materials(native, item.item_id, 1)
	_begin_phase("west", native)
	var debit := {}
	_add_totals(debit, Water.FLOAT)
	_add_totals(debit, Water.DIVE)
	return _drain_water() and _depleted() and sim.state.water.taken.size() == 23 and _end_phase(debit)


func _audit_materials() -> bool:
	var settled := _base.duplicate()
	for debit in [PRESSURE_DEBIT, Water.FLOAT, Water.DIVE]:
		_add_totals(settled, debit, -1)
	var floor_value := _sale(settled)
	var bonus := _sale(_extra)
	_sale_value = floor_value + bonus
	for id in PARTS:
		if sim.state.material_count(id) != settled[id] + int(_extra.get(id, 0)):
			print("AR discrepancy ", id, " net=", settled, " extra=", _extra, " actual=", sim.state.material_count(id))
			return false
	print("AR LEDGER gross=", _base, " road bonus batches=", _bonus_by_zone, " bonus=", _extra,
		" conservative=", floor_value, " road extra coins=", bonus, " sale=", _sale_value,
		" former bonus batches=", OLD_ROLLED_BATCHES, " former extra=", OLD_EXTRA, " former sale=", OLD_SALE)
	return _base == {"metal": 1068, "plastic": 759, "organic": 759} and floor_value == 6145 \
		and floor_value >= RECOVERY_DEBIT and _bonus_by_zone == ROAD_BATCHES and _extra == ROAD_EXTRA \
		and _sale(OLD_EXTRA) == 82 and floor_value + _sale(OLD_EXTRA) == OLD_SALE

## 保留能直接装机的实料。只按常驻价格变现多余部分，不把商会、订单和跨区结余记入。
func _balance(stock: Dictionary) -> int:
	var amount := 0
	for i in PARTS.size():
		var id: String = PARTS[i]
		var extra := int(stock.get(id, 0)) - int(BILL.get(id, 0))
		amount += extra * int(IndustryRules.SELL[i] if extra > 0 else IndustryRules.BUY[i])
	return amount


## 同一处理场只做一次反向洪泛；再用正式 TestMap.find_path 的未平滑路径交叉核对。
func _distances(board: TestMap, origin: Vector2i) -> Dictionary:
	var result := {origin: 0}
	var queue: Array[Vector2i] = [origin]
	var n := 0
	while n < queue.size():
		var cell := queue[n]
		n += 1
		for direction: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.UP]:
			var next := cell + direction
			if result.has(next) or next.x < 0 or next.y < 0 or next.x >= board.width or next.y >= board.height:
				continue
			if not board.is_cell_blocked(next):
				result[next] = result[cell] + 1
				queue.append(next)
	return result


func _measure(world_seed: int) -> Dictionary:
	var cfg := ConfigLoader.load_level_config(REGION - 1, world_seed)
	if cfg.is_empty() or cfg.level_id != REGION or cfg.world_seed != world_seed or cfg.generator_version != 2:
		return {}
	var board := TestMap.new()
	board.setup(cfg.map_width, cfg.map_height, cfg.blocked_cells)
	var station: Dictionary = cfg.facilities[0]
	var origin := Vector2i(station.pos)
	var dist := _distances(board, origin)
	if not dist.has(Vector2i(cfg.robot_pos)) or cfg.wastes.size() != 78:
		return {}
	var shells := {}
	var witness := {}
	for w in cfg.wastes:
		var cell := Vector2i(w.pos)
		if not dist.has(cell) or cfg.item_units[w.item_id] > cfg.cargo_capacity \
				or (not station.accepted_items.is_empty() and not station.accepted_items.has(w.item_id)):
			return {}
		var radius: int = dist[cell]
		var items_at: Dictionary = shells.get(radius, {})
		var gains: Dictionary = cfg.item_materials[w.item_id]
		for id in gains:
			items_at[id] = items_at.get(id, 0) + int(gains[id]) * int(w.remaining)
		shells[radius] = items_at
		witness[radius] = cell
	var rings := shells.keys()
	rings.sort()
	var stock := {}
	var cutoff := -1
	var prior := 0
	var net := 0
	var nearby := {}
	for radius in rings:
		var old := _balance(stock)
		for id in shells[radius]:
			stock[id] = stock.get(id, 0) + shells[radius][id]
		if cutoff < 0 and _balance(stock) >= 0:
			cutoff = radius
			prior = old
			net = _balance(stock)
			nearby = stock.duplicate()
	if cutoff < 1 or prior >= 0 or net < 0:
		return {}
	var far: int = rings.back()
	for radius in [cutoff, far]:
		if board.find_path(witness[radius], origin, false).size() != radius:
			return {}
	return {"world": world_seed, "radius": cutoff, "far": far, "nearby": nearby,
		"prior": prior, "net": net, "total": stock, "endpoint": witness[far]}


func _choose() -> Dictionary:
	var best := {}
	for i in CANDIDATES.size():
		var row := _measure(CANDIDATES[i])
		if row.is_empty() or row.total != {"metal": 101, "plastic": 33, "organic": 44} \
				or Vector2i(row.radius, row.far) != HISTORIC_RADII[i]:
			return {}
		print("AR LOCAL ", row)
		# 候选表升序；半径和最远返程都相同则保留较小种子。
		if best.is_empty() or row.radius > best.radius or (row.radius == best.radius and row.far > best.far):
			best = row
	return best


func _trade(id: String, count: int, action: String) -> bool:
	return _command("trade", {"action": action, "id": id, "quantity": count}).ok


func _earned(arrival: Dictionary) -> Dictionary:
	var delta := {}
	for id in PARTS:
		delta[id] = sim.state.material_count(id) - int(arrival.get(id, 0))
	return delta


func _enough(held: Dictionary, target: Dictionary) -> bool:
	for id in target:
		if held.get(id, 0) < target[id]:
			return false
	return true


func _return_load(station: Dictionary) -> bool:
	if not _walk(station.pos, 1.5):
		return false
	_step(Vector2.ZERO)
	var request := {"facility_id": station.id}
	if not _command("unload_cargo", request).ok:
		return false
	for i in 90:
		_advance_audited(60)
		if not station.output.is_empty() and not _command("collect_output", request).ok:
			return false
		if station.input.is_empty() and station.output.is_empty() and station.job.is_empty():
			return sim.state.cargo.is_empty()
	return false


## 接边后沿不吸附的可行路线驱动到 04 原生起点。在压力圈测试前不预收废品：
## 细边避让只用于选路径，游戏地图/吸附范围和车辆坐标都未改。
func _reach_pressure_start() -> bool:
	var w := sim.state
	var spawn: Vector2 = ConfigLoader.load_level_config(REGION - 1, audit_seed).robot_pos
	var origin := Vector2i(w.robot.pos.floor())
	var goal := Vector2i(spawn.floor())
	var parents := {origin: origin}
	var queue: Array[Vector2i] = [origin]
	var margin: float = sim._pickup_radius() + 0.2
	var count := 0
	while count < queue.size() and not parents.has(goal):
		var cell := queue[count]
		count += 1
		for dir: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.UP]:
			var next := cell + dir
			if not grid.region.has_point(next) or grid.is_point_solid(next) or parents.has(next):
				continue
			var a := Vector2(cell) + Vector2.ONE * 0.5
			var b := Vector2(next) + Vector2.ONE * 0.5
			var safe := true
			for waste in w.wastes.values():
				if waste.pos.distance_to(Geometry2D.get_closest_point_to_segment(waste.pos, a, b)) <= margin:
					safe = false
					break
			if safe:
				parents[next] = cell
				queue.append(next)
	if not parents.has(goal):
		print("AR FOURTH 无无吸附的步行路线 ", origin, " -> ", goal)
		return false
	var path: Array[Vector2i] = [goal]
	while path[0] != origin:
		path.push_front(parents[path[0]])
	var before := w.wastes.size()
	for cell in path:
		if not _steer(Vector2(cell) + Vector2.ONE * 0.5) or w.wastes.size() != before or not w.cargo.is_empty():
			print("AR FOURTH 入场失败 ", cell, " ", w.robot.pos, " ", w.cargo)
			return false
	# 最后一段以原生浮点起点为目标，不直接改坐标。
	for i in 100:
		var offset: Vector2 = spawn - w.robot.pos
		if offset.length() < 0.004:
			_step(Vector2.ZERO)
			print("AR FOURTH NORMAL SPAWN ", origin, " -> ", w.robot.pos, " steps=", path.size())
			return w.wastes.size() == before and w.cargo.is_empty()
		_step((offset * 4.0).limit_length())
	return false


## 与普通区同样只用摇杆。只主动以半径内的废品为目标；沿途自动吸到的额外物品单独计入。
func _local_run(row: Dictionary, arrival: Dictionary) -> bool:
	var w := sim.state
	var station: Dictionary = w.facilities.values()[0]
	var dist := _distances(sim.map, Vector2i(station.pos))
	grid.region = Rect2i(0, 0, sim.map.width, sim.map.height)
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	grid.update()
	for y in sim.map.height:
		for x in sim.map.width:
			grid.set_point_solid(Vector2i(x, y), sim.map.is_cell_blocked(Vector2i(x, y)))
	if not _reach_pressure_start():
		return false
	items = 0
	gates = 0
	last_dir = Vector2.ZERO
	for attempt in 100:
		if _enough(_earned(arrival), row.nearby):
			break
		var nearest := INF
		var target := Vector2.ZERO
		for waste in w.wastes.values():
			if w.unit_of(waste.item_id) > w.remaining_capacity() or dist[Vector2i(waste.pos)] > row.radius:
				continue
			var d: float = w.robot.pos.distance_to(waste.pos)
			if d < nearest:
				nearest = d
				target = waste.pos
		if nearest == INF:
			if w.cargo.is_empty() or not _return_load(station):
				return false
		else:
			if not _walk(target, 0.95):
				return false
			_step(Vector2.ZERO)
	var earned := _earned(arrival)
	print("AR LOCAL EARNED tick=", w.tick, " count=", items, " arrival=", arrival, " delta=", earned)
	return items == 8 and earned == row.nearby and w.cargo.is_empty() and w.industry.coins == 0


func _finance(arrival: Dictionary) -> bool:
	var w := sim.state
	if not _check(_trade("metal", 2, "sell") and _trade("organic", 6, "sell") and w.industry.coins == 18
			and _trade("plastic", 2, "buy") and w.industry.coins == 0 and _enough(_earned(arrival), BILL),
			"仅卖 04 区新增的两金六有机实得 18，买两塑，未动跨区底仓"):
		return false
	var action := _command("craft_device", {"recipe_id": Orders.RECIPE_SWEEPER})
	return _check(action.ok and action.events.size() == 1 and action.events[0].type == &"device_crafted"
		and action.events[0].payload.cost == BILL and w.devices.size() == 1 and _enough(w.materials, arrival)
		and w.industry.coins == 0, "站旁实付六金四塑造首机，前三地物料仍足额保留")


func _automatic(row: Dictionary, arrival: Dictionary) -> bool:
	var w := sim.state
	var dev: Dictionary = w.devices.values()[0]
	var station: Dictionary = w.facilities.values()[0]
	var endpoint := Vector2(row.endpoint) + Vector2.ONE * 0.5
	var left := w.wastes.size()
	if not _check(_command("device", {"id": dev.id, "action": "station"}).ok and dev.stationed
			and _command("device", {"id": dev.id, "action": "zone", "position": endpoint}).ok,
			"清扫机驻留第四区，首趟作业区选中最远返程地带"):
		return false
	var start := w.tick
	var picked := {}
	var far := false
	var received := 0
	var trips := 0
	var open := false
	for part in 1500:
		for e in _advance_audited(120):
			if e.type == &"waste_collected":
				return false
			if e.type == &"device_collected":
				if e.payload.device_id != dev.id or e.payload.level_id != REGION or picked.has(e.payload.waste_id):
					return false
				picked[e.payload.waste_id] = true
				far = far or Vector2i(e.payload.position) == row.endpoint
			if e.type == &"device_deposit":
				if e.payload.device_id != dev.id or e.payload.facility_id != station.id or e.payload.level_id != REGION:
					return false
				for line in e.payload.moved:
					received += int(line.quantity)
				trips += 1
		if not open and trips > 0:
			if not _command("device", {"id": dev.id, "action": "clear_zone"}).ok:
				return false
			open = true
		if not station.output.is_empty() and not _command("collect_output", {"facility_id": station.id}).ok:
			return false
		if w.wastes.is_empty() and dev.cargo.is_empty() and station.input.is_empty() and station.job.is_empty():
			break
	print("AR AUTO tick=", w.tick, " duration=", w.tick - start, " manual=", items, " picked=", picked.size(),
		" deposit=", received, " trips=", trips, " far=", far, " stock_delta=", _earned(arrival))
	if not _check(left == 70 and picked.size() == left and far and open and received == left and items + received == 78
			and trips == 46 and dev.cargo_used == 0 and w.wastes.is_empty() and station.output.is_empty()
			and station.input.is_empty() and station.job.is_empty(), "首机实际收运最远件及全区余货，逐件核对入场"):
		return false
	if not _check(_earned(arrival) == {"metal": 93, "plastic": 31, "organic": 38} and w.industry.coins == 0,
			"全区实产扣除自筹机组的净支出，核对三种原料与余额"):
		return false
	return sim.is_gate_active() and gates == 0 and not sim.state.visited.has(REGION + 1)


func _fourth(row: Dictionary) -> bool:
	var arrival := sim.state.materials.duplicate()
	return _check(_local_run(row, arrival), "第四区按实地格距选目标，只用正常移动、卸料与领取凑齐启动材料") \
		and _finance(arrival) and _automatic(row, arrival)


func _sweep(row: Dictionary) -> bool:
	audit_seed = row.world
	var fresh := SaveManager.start_slot(1, "new", audit_seed)
	if not fresh.ok:
		return false
	sim = fresh.simulation
	if not _check(sim.state.world_seed == audit_seed and sim.state.generator_version == 2 and sim.state.visited == {1: true} and sim.query({"kind": "waypoints"}) == {1: true}
			and sim.state.tick == 0 and sim.state.materials.is_empty() and sim.state.industry.coins == 0
			and sim.state.devices.is_empty(), "真实选种空槽开局，无注资、跳关或预置设备"):
		return false
	var total := 0
	var crossed := 0
	_arrived_pickups = 0
	for level in range(1, 21):
		if sim.state.level_id != level or not _observe_source():
			return false
		if level == REGION:
			if _arrived_pickups != 0 or not _fourth(row):
				print("AR FOURTH BLOCK arrived_pickups=", _arrived_pickups, " tick=", sim.state.tick)
				return false
			total += 78
		else:
			if not _clear_native_region(level):
				print("AR BLOCK level=", level, " robot=", sim.state.robot.pos, " remaining=", sim.state.wastes.size())
				return false
			total += items + _arrived_pickups
		if not _end_phase(PRESSURE_DEBIT if level == REGION else {}):
			return false
		if level < 20:
			if not _first_visit(level + 1):
				return false
			crossed += 1
	if not _check(total == 1312 and crossed == 19 and sim.state.visited.size() == 20
			and _finish_west() and _unfinished(_planet()),
			"十九次实际接边，二十陆区 1312 件与西水 23 件实清，耗尽不是通关"):
		return false
	var w := sim.state
	print("AR CLEARED seed=", audit_seed, " tick=", w.tick, " raw=", w.materials)
	if not _check(_audit_materials(), "原生总产出与增益批次逐项守恒，去掉全部增益仍覆盖 3201 币恢复成本"):
		return false
	for id in PARTS:
		while w.material_count(id) > 0:
			if not _trade(id, mini(999, w.material_count(id)), "sell"):
				return false
	return _check(w.industry.coins == _sale_value and _sale_value == OLD_SALE + 298 and w.materials.is_empty() and _planet().remaining == 0,
		"付过水域装配与首机成本，实售严格等于独立结账（新路线 6525，历史 6227）")


func _finish() -> bool:
	if not _make_filters(5) or not _cultivate(BUTTERFLY):
		return false
	for zone in ZONES:
		if not _move(zone) or not _install_command():
			return false
	var w := sim.state
	var start := w.tick
	if not _check(w.industry.coins == _sale_value - RECOVERY_DEBIT and _filters() == 0 and sim.snapshot().ecology.stock.is_empty(),
			"实付 125 币制造五枚滤芯治理五地，3076 币培育十六处种群"):
		return false
	var waiting := sim.advance_to(start + 2699)
	var near := _planet()
	if not _check(not waiting.any(func(e): return e.type == &"planet_restored") and _unfinished(near)
			and near.regions.region_20.populations[BUTTERFLY] == 3 and SaveManager.save(sim),
			"末区尚缺一蝶，差一步落盘不触发首达"):
		return false
	var reopened := SaveManager.start_slot(1, "continue")
	if not reopened.ok or SaveManager.recovered:
		return false
	sim = reopened.simulation
	var events := sim.advance_to(start + 2700).filter(func(e): return e.type == &"planet_restored")
	var report := _planet()
	if not _check(events.size() == 1 and report.complete and report.display_basis_points == 10000
			and report.completed_tick == start + 2700 and report.archive.regions.size() == 21
			and SaveManager.confirm_ending(sim, events[0]).ok and not SaveManager.confirm_ending(sim, events[0]).ok,
			"重开后再长一步，真实达标，仅签发一次 21 地首达档案"):
		return false
	reopened = SaveManager.start_slot(1, "continue")
	if not reopened.ok or SaveManager.recovered:
		return false
	sim = reopened.simulation
	print("AR END seed=", audit_seed, " tick=", sim.state.tick, " paid=", _sale_value - sim.state.industry.coins,
		" left=", sim.state.industry.coins, " exact=", report.display_basis_points)
	if not _check(sim.state.world_seed == audit_seed and _planet().archive == report.archive and _move(REGION)
			and sim.state.devices.size() == 1 and sim.state.devices.values()[0].stationed
			and sim.state.devices.values()[0].cargo.is_empty() and _move(1)
			and not sim.advance_to(sim.state.tick + 30).any(func(e): return e.type == &"planet_restored"),
			"冷重开仍有驻留机、无重复结算或补货，首达档案不变"):
		return false
	return _check(_command("harvest_fiber", _species("fiber_grass", 3)).ok
		and _grass() == ROOTS and _command("refine_fiber", {"batches": 1}).ok
		and sim.state.material_count("bio_resin") == 3
		and _depleted() and _planet().complete and _planet().archive == report.archive,
		"继续经营：采三留六并炼出三份树脂，不消耗原生资源")


func _init() -> void:
	SaveManager.use_test_directory()
	var winner := _choose()
	print("AR SELECTED ", winner)
	var rules := _check(SaveManager.is_test_directory() and Orders.RECIPES[Orders.RECIPE_SWEEPER].cost == BILL
		and IndustryRules.MATERIALS == PARTS and IndustryRules.BUY == [10, 9, 8] and IndustryRules.SELL == [3, 2, 2],
		"采用真实首机成本与常驻商店买卖价")
	var pressure := _check(winner.get("world") == 4096 and winner.radius == 25 and winner.far == 78
		and winner.prior == -6 and winner.net == 0 and winner.nearby == {"metal": 8, "plastic": 2, "organic": 6}
		and winner.total == {"metal": 101, "plastic": 33, "organic": 44},
		"12 个预选种子的第四区：4096 需达 25 格才可局地自筹，最远 78 格")
	_check(rules and pressure and _sweep(winner) and _finish(), "局地供给压力下，真实开槽、自筹自动化、完整恢复与续产")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
