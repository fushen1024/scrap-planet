extends "res://tests/test_regions.gd"

## 05.2 / 06.2 / 10.1 真实耗尽后重建两轮生产。只发模拟命令，既不直接清废也不改库存。
## 每个种群和原料都从有成本的交易、行动或生长获得。只证明一个世界中的经济路径。
const Water := preload("res://systems/world/waterways.gd")
const IndustryRules := preload("res://data/industry_rules.gd")
const Factory := preload("res://data/automation_rules.gd")
const SAMPLE := {"amounts": [1, 0, 0], "substitutions": {"bio_resin": 3}}
const DEBIT := {"metal": 1, "bio_resin": 3}
const ROOTS := 6
var _arrived_pickups := 0
var passed := 0
var failed := 0


func _check(ok: bool, label: String) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _command(kind: String, payload: Dictionary) -> Dictionary:
	return sim.submit({"type": kind, "payload": payload})


func _reject(kind: String, payload: Dictionary) -> bool:
	var before := sim.snapshot()
	var result := _command(kind, payload)
	return not result.ok and result.events.is_empty() and before == sim.snapshot()


func _steer(goal: Vector2) -> bool:
	for i in 100:
		var offset: Vector2 = goal - sim.state.robot.pos
		if offset.length() < 0.065:
			_step(Vector2.ZERO)
			return true
		_step((offset * 4.0).limit_length())
	return false


func _drain_water() -> bool:
	if not _run_region(false, true) or not _walk(Water.SHORE, 0.12):
		return false
	_step(Vector2.ZERO)
	for gear in ["float", "dive"]:
		if not _command("water_module", {"module": gear}).ok:
			return false
	var w := sim.state
	var wet := {"facility_id": Water.WET}
	for id in w.water.finds:
		if w.water.taken.has(id):
			continue
		var point: Vector2 = w.water.finds[id].position
		var route: Dictionary = w.water.route_to_station(sim.map, point, w.robot.radius)
		if route.is_empty():
			return false
		var outbound: Array = route.path.duplicate()
		outbound.reverse()
		outbound.append(point)
		for next in outbound:
			if not _steer(next):
				return false
		# 装模块仍在水面。由真实行驶抵达目标后主动切层，等一步拾取再上浮返航。
		if w.water.find_layer(id) == Water.DEEP:
			if not _command("water_layer", {"diving": true}).ok:
				return false
			_step(Vector2.ZERO)
			if not _command("water_layer", {"diving": false}).ok:
				return false
		for next in route.path:
			if not _steer(next):
				return false
		if not w.water.taken.has(id):
			return false
		while not w.cargo.is_empty():
			if not _command("unload_cargo", wet).ok:
				return false
			sim.advance_to(w.tick + 60)
			if not _command("collect_output", wet).ok:
				return false
	return w.water.finds.size() > 0 and w.water.taken.size() == w.water.finds.size() and w.cargo.is_empty() \
		and w.water.station.input.is_empty() and w.water.station.output.is_empty()


func _depleted() -> bool:
	var snapshot := sim.snapshot()
	if snapshot.regions.size() != 19 or not snapshot.waste.is_empty() or not snapshot.cargo.is_empty():
		return false
	for region in snapshot.regions.values():
		if not region.waste.is_empty():
			return false
		for f in region.facilities:
			if not f.stacks.is_empty() or not f.output.is_empty() or not f.job.is_empty():
				return false
	var station: Dictionary = sim.state.water.station
	return sim.state.water.taken.size() == sim.state.water.finds.size() and station.input.is_empty() \
		and station.output.is_empty() and station.job.is_empty()


## 真摇杆从旧世界唯一共享接边越界；不读取、写入或模拟已经取消的清场闸门权限。
func _settle_on_bank() -> bool:
	var nav: TestMap = sim.state.water.navigation_map(sim.map)
	var arrived: Vector2 = sim.state.robot.pos
	var cell := Vector2i(arrived.floor())
	var goal := Vector2i(Vector2(sim._first_facility().pos).floor())
	var path := nav.find_path(cell, goal, false)
	path.push_front(cell)
	# 从接边覆盖带到原区内地形，沿真实四邻路拐弯，不假定能径直朝里穿岩。
	for upcoming in path:
		var pos := Vector2(upcoming) + Vector2.ONE * 0.5
		if not _steer(pos):
			print("接边已进入 ", sim.state.level_id, " 但有阻挡 ", sim.state.robot.pos, " -> ", pos, " ", sim.state.water.hint)
			return false
		if sim.map.can_stand(sim.state.robot.pos, sim.state.robot.radius):
			return true
	print("接边后找不到进入原区的道路 ", sim.state.level_id, " ", arrived)
	return false


func _drive_to_adjacent(id: int) -> bool:
	var road := {}
	for candidate in sim.state.water.roads:
		if candidate.target == id:
			road = candidate
			break
	if road.is_empty():
		print("无地理接边 ", sim.state.level_id, " -> ", id)
		return false
	var fwd: Vector2 = Vector2(road.dir)
	var edge: Vector2 = road.center
	var aim := edge - fwd * 2.0
	if not sim.state.water.can_stand(sim.map, aim, sim.state.robot.radius) or not _walk(aim, 0.08):
		print("无法驾至真实接边入口 ", sim.state.level_id, " -> ", id, " ", aim)
		return false
	for i in 100:
		var before := items
		_step(fwd)
		if sim.state.level_id == id:
			var settled := sim.state.visited.has(id) and _settle_on_bank()
			# 正式过界当步及落脚后可吸附邻近原生件；下一次区域计数器重置前纳入新地区。
			_arrived_pickups = items - before
			return settled
	print("真实越界失败 ", sim.state.level_id, " -> ", id, " ", sim.state.robot.pos, " ", sim.state.water.hint)
	return false


func _exhaust() -> bool:
	var levels := ConfigLoader.load_level_list()
	sim.setup(ConfigLoader.load_level_config(0))
	if not _check(sim.state.industry.coins == 0 and sim.state.materials.is_empty() and sim.state.industry.products.is_empty(),
			"空档开始，不改位置、资源、解锁或种群"):
		return false
	var total := 0
	_arrived_pickups = 0
	for i in levels.size():
		if sim.state.level_id != i + 1 or not _run_region(false, true) or clears != 1 \
				or items + _arrived_pickups != sim.state.initial_waste_count or not sim._first_facility().input.is_empty() \
				or not sim._first_facility().output.is_empty():
			print("未完成实际清理 ", i + 1, " ", sim.state.robot.pos, " items=", items, " arrived=", _arrived_pickups,
				" initial=", sim.state.initial_waste_count, " clears=", clears)
			return false
		total += items + _arrived_pickups
		if i + 1 < levels.size() and not _drive_to_adjacent(i + 2):
			return false
	if not _check(levels.size() == 20 and sim.state.visited.size() == 20 and total == 1312
			and sim.load_level(ConfigLoader.load_level_config(0)).ok,
			"实际驾驶连续接边并回收20区全部1312件陆地废品，再用已访权返回首区"):
		return false
	if not _check(_drain_water() and _depleted(), "自制浮航和潜水模块，清空河湖、近海、侧湾和深海"):
		print("剩余水域 ", sim.state.water.finds.size() - sim.state.water.taken.size(), " 位置 ", sim.state.robot.pos)
		return false
	var w := sim.state
	print("DEPLETED land=", total, " water=", w.water.taken.size(), " tick=", w.tick, " raw=", w.materials)
	for id in IndustryRules.MATERIALS:
		while w.material_count(id) > 0:
			var qty := mini(999, w.material_count(id))
			if not _command("trade", {"action": "sell", "id": id, "quantity": qty}).ok:
				return false
	return _check(w.materials.is_empty() and w.industry.coins > 0 and w.industry.products.is_empty(),
		"变卖所有原始材料，剩余金属、塑料、有机均为零")


func _species(id: String, qty: int) -> Dictionary:
	return {"world_seed": sim.state.world_seed, "level_id": 1, "species": id, "quantity": qty}


func _introduce() -> bool:
	var e := sim.query({"kind": "ecology"})
	if not _check(e.get("supported", false) and e.get("cleanliness") == 10000 and e.get("quality", 0) >= 9000,
			"清空后生境真实达标"):
		return false
	var before: int = sim.state.industry.coins
	var goals := {"fiber_grass": ROOTS, "starflower": 4, "meadow_butterfly": 4}
	var costs := 0
	for row in e.rows:
		var request := _species(row.species, goals[row.species])
		costs += int(row.price) * int(request.quantity)
		if not _command("buy_specimen", request).ok or not _command("introduce_species", request).ok:
			return false
	return _check(before - sim.state.industry.coins == costs and costs > 0 and _grass() == ROOTS,
		"使用卖废所得购苗种、种植和放归，留下六株母草")


func _grass() -> int:
	for row in sim.query({"kind": "ecology"}).rows:
		if row.species == "fiber_grass":
			return int(row.quantity)
	return -1


func _renew(round_id: int) -> bool:
	var title := "第%d轮 " % round_id
	var harvest := _species("fiber_grass", 3)
	var refine := {"batches": 1}
	var buy := {"action": "buy", "id": "metal", "quantity": 1}
	var w := sim.state
	var start: int = w.industry.coins
	if not _check(_grass() == ROOTS and _reject("harvest_fiber", harvest) and _reject("refine_fiber", refine)
			and _reject("trade", {"action": "buy", "id": "bio_resin"}) and _reject("trade", {"action": "buy", "id": "plant_fiber"}),
			title + "无剩余时不能采收、加工或直接购树脂"):
		return false
	var eco := sim.query({"kind": "ecology"})
	var growth: int = eco.rows[0].period_ticks * 3 - eco.rows[0].elapsed
	sim.advance_to(w.tick + growth - 1)
	if not _check(_grass() == ROOTS + 2 and _reject("harvest_fiber", harvest), title + "未满周期不能透支母草"):
		return false
	sim.advance_to(w.tick + 1)
	if not _check(_grass() == ROOTS + 3 and _command("harvest_fiber", harvest).ok and _grass() == ROOTS
			and w.material_count("plant_fiber") == 3 and _reject("harvest_fiber", harvest), title + "收三留六，不能重复领取"):
		return false
	if not _check(_command("refine_fiber", refine).ok and w.material_count("plant_fiber") == 0
			and w.material_count("bio_resin") == 3 and _reject("refine_fiber", refine), title + "消耗真实纤维获得三份树脂"):
		return false
	if not _check(_command("trade", buy).ok and start - w.industry.coins == IndustryRules.BUY[0]
			and _reject("manufacture", {"amounts": [1, 2, 0]}) and w.material_count("plastic") == 0,
			title + "只回购一份金属；未选择替代时不能扣不存在的塑料"):
		return false
	var preview: Dictionary = sim.query({"kind": "industry"}.merged(SAMPLE)).preview
	if not _check(preview.ok and preview.product == "casing" and preview.cost == DEBIT and preview.effective == [1, 2, 0],
			title + "真实扣料与等效配比分开"):
		return false
	var result := {}
	if round_id == 1:
		var made := _command("manufacture", SAMPLE)
		if not made.ok or not _command("blueprint", {"action": "save"}).ok:
			return false
		result = made.data
	else:
		if not _command("blueprint", {"action": "start", "id": "plan_1", "rev": 1}).ok:
			return false
		var events := sim.advance_to(w.tick + Factory.PRODUCTION_TICKS)
		for event in events:
			if event.type == &"auto_finished":
				result = event.payload
		if not _command("blueprint", {"action": "stop"}).ok:
			return false
	if not _check(result.get("product") == "casing" and result.cost == DEBIT and w.material_count("metal") == 0
			and w.material_count("plastic") == 0 and w.material_count("bio_resin") == 0,
			title + ("手动配方仅耗金属和树脂" if round_id == 1 else "读档后自动图纸按原样重放")):
		return false
	var key := "casing/%d" % result.grade
	var sale := {"action": "sell", "id": key}
	var expected := IndustryRules.product_price("casing", result.grade)
	var sold := _command("trade", sale)
	if not _check(sold.ok and sold.data.price == expected and _reject("trade", sale) and _reject("manufacture", SAMPLE)
			and w.industry.coins == start - IndustryRules.BUY[0] + expected and w.industry.coins >= start,
			title + "按实际品质到账一次，收入可支付下一份金属"):
		return false
	var after := sim.query({"kind": "ecology"})
	print("RENEWAL ", round_id, " sold=", key, " price=", expected, " before=", start, " after=", w.industry.coins)
	var healthy := true
	for row in after.rows:
		healthy = healthy and row.quantity >= row.goal
	return _check(healthy and _grass() == ROOTS and after.quality >= 9000 and after.industrial_load == 0
		and w.industry.products.is_empty() and _depleted(), title + "保持健康，原生垃圾与旧料均未回流")


## 旁路检验：若直接买三株草投放并立即收割，不等待生长，不能低买高卖。
func _instant_trade() -> bool:
	var w := sim.state
	var start: int = w.industry.coins
	var offer := sim.query({"kind": "ecology"})
	var input := _species("fiber_grass", 3)
	var valid: bool = _command("buy_specimen", input).ok and _command("introduce_species", input).ok \
		and _command("harvest_fiber", input).ok and _command("refine_fiber", {"batches": 1}).ok \
		and _command("trade", {"action": "buy", "id": "metal"}).ok and _command("manufacture", SAMPLE).ok
	var paid: int = start - w.industry.coins
	if not _check(valid and paid == int(offer.rows[0].price) * 3 + IndustryRules.BUY[0] and _grass() == ROOTS,
			"即时买苗补种再采收时，实际支付三株草和金属"):
		return false
	var maximum := 0
	for grade in IndustryRules.GRADES.size():
		maximum = maxi(maximum, IndustryRules.product_price("casing", grade))
	var offers := 0
	for merchant in sim.query({"kind": "merchants"}).merchants:
		for item in merchant.offers:
			if item.id.begins_with("casing/"):
				offers += 1
				maximum = maxi(maximum, item.unit_price)
	var item_id: String = w.industry.products.keys()[0]
	var sale := {"action": "sell", "id": item_id}
	print("RESIN_DIRECT_COST ", paid, " highest_quote=", maximum)
	return _check(offers == 10 and maximum < paid and _command("trade", sale).ok and w.industry.coins < start
		and _reject("trade", sale), "全五档常驻与两商会报价均低于即时投入，实际成交无套利")


func _journey() -> bool:
	if not _exhaust() or not _introduce() or not _renew(1):
		return false
	var old := sim.snapshot()
	var clone := Simulation.new()
	if not _check(clone.restore(JSON.parse_string(JSON.stringify(old))).ok and clone.state.industry.coins == sim.state.industry.coins,
			"重开后种群、图纸、收款无须重新购买或领取"):
		return false
	sim = clone
	return _renew(2) and _instant_trade()


func _init() -> void:
	var ok := _journey()
	_check(ok, "原生废品耗尽后，可连续两轮再生制造")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
