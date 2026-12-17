extends "res://tests/test_recovery_economy.gd"

## AG / 10.1。无夹具、无注资，故意在造浮航前浪费全部现有资产。
## 回岸后只使用两点调查、自然生长与真实逐件销售，不预置装备或水域标记。
func _init() -> void:
	SaveManager.use_test_directory()
	_check(SaveManager.is_test_directory() and _land_only() and _broke() and _walk_survey()
		and _reload(0) and _grow() and _earn() and _upgrade() and _water_witness(),
		"未造浮航即破产仍能自行挣齐装备、实走下潜并返岸")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _land_only() -> bool:
	var fresh := SaveManager.start_slot(1, "new")
	if not fresh.ok:
		return false
	sim = fresh.simulation
	if not _check(sim.state.tick == 0 and sim.state.materials.is_empty() and sim.state.industry.coins == 0
			and sim.query({"kind": "waypoints"}) == {1: true} and sim.state.water.equipment == 0, "从未装备的新档起步"):
		return false
	var total := 0
	for i in 20:
		if i > 0 and not _drive_center(i + 1):
			return false
		var already: int = sim.state.initial_waste_count - sim.state.wastes.size()
		if not _run_region(false, true):
			return false
		total += already + items
	if not _check(total == 1312 and sim.load_level(ConfigLoader.load_level_config(0)).ok
			and _run_region(false, true) and sim.state.visited.size() == 20,
			"实际开过接边、正常收货加工，清完 20 区 1312 件陆地废品"):
		return false
	var w := sim.state
	# 旧快移的 6565 币指纹不适用于连续驾驶。过界步消耗增益，
	# 实际收入按陆地真实入库，不按旧乘数发料或从快照拨库存。
	var received := w.materials.duplicate()
	var expected := w.industry.coins
	for i in IndustryRules.MATERIALS.size():
		var id: String = IndustryRules.MATERIALS[i]
		expected += int(received.get(id, 0)) * IndustryRules.SELL[i]
		while w.material_count(id) > 0:
			var qty := mini(999, w.material_count(id))
			var sale := _command("trade", {"action": "sell", "id": id, "quantity": qty})
			if not sale.ok or sale.data.price != qty * IndustryRules.SELL[i]:
				return false
	print("AG LAND tick=", w.tick, " proceeds=", w.industry.coins, " gear=", w.water.equipment, " stock=", received)
	return _check(w.industry.coins == expected and expected >= 112 and w.materials.is_empty() and not _survey().available,
		"逐批按冻结卖价对账，够买装备时不能领救助")


## 沿地图提供的相邻路线真实驾驶。路上可能先到另一个中心，
## 但既不预授权限，也不靠移动坐标至失败位置兜底。
func _drive_center(goal: int) -> bool:
	if sim.state.level_id == goal:
		return true
	if sim.state.visited.has(goal) and sim.state.cargo.is_empty():
		return sim.load_level(ConfigLoader.load_level_config(goal - 1)).ok
	for hop in 20:
		var hint := sim.query({"kind": "directions", "id": goal})
		var path: Array = hint.get("path", [])
		var hops: Array = hint.get("hops", [])
		if path.is_empty() or hops.is_empty():
			print("AG NO ROUTE ", sim.state.level_id, " -> ", goal, " ", sim.state.robot.pos)
			return false
		var target: int = hops.front()
		var outward := Vector2.ZERO
		for road in sim.state.water.roads:
			if road.target == target:
				outward = Vector2(road.dir)
				break
		if outward == Vector2.ZERO:
			return false
		for point: Vector2 in path:
			if not _steer(point):
				print("AG STEER STOP ", sim.state.level_id, " ", sim.state.robot.pos, " -> ", point)
				return false
		for step in 25:
			_step(outward)
			if sim.state.level_id == target:
				# 将机器人从旧边界覆盖层驶入一个原始格，才能让城区回收
				# 测试继续用实际 TestMap 寻路。
				for inside in 17:
					_step(outward)
					if sim.map.can_stand(sim.state.robot.pos, sim.state.robot.radius):
						break
				_step(Vector2.ZERO)
				break
		if sim.state.level_id != target:
			print("AG CROSS STOP ", sim.state.level_id, " ", sim.state.robot.pos, " -> ", target)
			return false
		if target == goal:
			return true
	return false


func _broke() -> bool:
	var w := sim.state
	var available := w.industry.coins
	# 先消去模 7 余数，再按钱包可负担的整批金属买卖，始终保留末尾八币。
	var organic := posmod((available - 8) * 6, 7)
	if organic > 0 and not _round_trip("organic", organic, 6):
		return false
	var lost := 6 * organic
	while w.industry.coins > 8:
		var n := mini(floori(w.industry.coins / 10.0), floori((w.industry.coins - 8) / 7.0))
		if n < 1 or not _round_trip("metal", n, 7):
			return false
		lost += 7 * n
	if not _check(w.industry.coins == 8 and lost + 8 == available
			and _command("buy_specimen", _species(GRASS, 1)).ok and w.industry.coins == 0
			and w.industry.products.is_empty() and w.materials.is_empty() and w.cargo.is_empty()
			and _reject("water_module", {"module": "float"}), "低卖高买耗尽，再买一株草，无钱无料无法造船"):
		return false
	var p := sim.query({"kind": "planet"})
	var survey := _survey()
	print("AG STRANDED tick=", w.tick, " water=", p.remaining, " cash=", w.industry.coins,
		" stock=", sim.query({"kind": "ecology"}).stock, " reason=", survey.reason, " aid=", survey.available)
	return _check(p.remaining == 23 and not p.complete and p.completed_tick == -1 and w.water.taken.is_empty()
		and survey.available and survey.cost == 34, "西水 23 件仍在但全部不可达，允许亲自勘测补足一花两蝶")


func _reload(gear: int) -> bool:
	if not SaveManager.save(sim):
		return false
	var before := sim.snapshot()
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok:
		return false
	sim = opened.simulation
	var p := sim.query({"kind": "planet"})
	return _check(not SaveManager.recovered and sim.snapshot() == before and _survey().stage == 2
		and not _survey().available and sim.state.water.equipment == gear and sim.state.water.taken.is_empty()
		and p.remaining == 23 and not p.complete and p.completed_tick == -1 and p.archive.is_empty(),
		"装备等级 %d 重开不重发、不清水货、不误通关" % gear)


func _earn() -> bool:
	var w := sim.state
	var amount := 0
	while amount < 103:
		var count := mini(6, 103 - amount)
		sim.advance_to(w.tick + 5400)
		if not _command("harvest_fiber", _species(GRASS, count)).ok or _grass() < ROOTS:
			return false
		for i in count:
			var offer := sim.query({"kind": "industry"}).fiber_offer as Dictionary
			if not _command("trade", offer.quote).ok:
				return false
			amount += 1
	return _check(w.industry.coins == 206 and w.materials.is_empty() and w.water.equipment == 0,
		"留足六株，分批生长、采收并逐笔卖出 103 份纤维，共 206 币")


func _purchase(cost: Dictionary, module: String) -> bool:
	for id in cost:
		if not _command("trade", {"action": "buy", "id": id, "quantity": cost[id]}).ok:
			return false
	return _command("water_module", {"module": module}).ok and sim.state.materials.values().all(func(n): return n == 0)


func _upgrade() -> bool:
	if not _check(_purchase(Water.FLOAT, "float") and sim.state.industry.coins == 94 and _reload(Water.SURFACE),
			"实付 112 币购料造浮航，首次可达 15 件浅水货"):
		return false
	return _check(_purchase(Water.DIVE, "dive") and sim.state.industry.coins == 1 and _reload(Water.DEEP),
		"再付 93 币购料造潜水作业能力，仍保留原调查记录")


func _water_round_trip(target: Vector2, wreck := "") -> bool:
	var water := sim.state.water
	var route := water.route_to_station(sim.map, target, sim.state.robot.radius)
	var path: Array = route.get("path", [])
	if path.is_empty():
		return false
	var outbound := path.duplicate()
	outbound.reverse()
	outbound.append(target)
	for point: Vector2 in outbound:
		if not _steer(point):
			return false
	if not wreck.is_empty():
		if not _check(water.terrain(Vector2i(target.floor())) == Water.DEEP and water.form(sim.state.robot.pos) == Water.SURFACE
				and not water.taken.has(wreck) and not sim.state.cargo.has("wet_wreck"),
				"实际浮航穿深水，抵达沉船仍未领取"):
			return false
		if not _command("water_layer", {"diving": true}).ok:
			return false
		_step(Vector2.ZERO)
		_step(Vector2.ZERO)
		if not _check(water.taken.has(wreck) and sim.state.cargo.get("wet_wreck", 0) == 1 and SaveManager.save(sim),
				"主动下潜实取原生沉船一次，冷档保存潜航层及舱货"):
			return false
		var cold := SaveManager.start_slot(1, "continue")
		if not cold.ok:
			return false
		var taken := water.taken.duplicate()
		var cargo := sim.state.cargo.duplicate()
		var at: Vector2 = sim.state.robot.pos
		sim = cold.simulation
		water = sim.state.water
		if not _check(water.diving and water.form(sim.state.robot.pos) == Water.DEEP
				and sim.state.robot.pos.is_equal_approx(at) and water.taken == taken and sim.state.cargo == cargo,
				"冷重开仍在原潜航作业层，已拾身份与货舱准确"):
			return false
	for point: Vector2 in path:
		if not _steer(point):
			return false
	if not _check(water.station_access(sim.state.robot.pos) and not water.diving,
			"返航须真实回到干岸并自动上浮"):
		return false
	while not sim.state.cargo.is_empty():
		if not _command("unload_cargo", {"facility_id": Water.WET}).ok:
			return false
		sim.advance_to(sim.state.tick + 60)
		if not _command("collect_output", {"facility_id": Water.WET}).ok:
			return false
	return true


func _water_witness() -> bool:
	if not _walk(Water.SHORE, 0.12):
		return false
	_step(Vector2.ZERO)
	if not _water_round_trip(Vector2(-9.5, 26.5)):
		return false
	if not _check(sim.state.water.taken.has("water_-3_26") and not sim.state.water.taken.has("water_-35_26")
			and _reject("collect_output", {"facility_id": Water.WET}),
			"靠实际浅水浮航带回原生桶，同一出料不能再领"):
		return false
	if not _water_round_trip(Vector2(-34.5, 26.5), "water_-35_26"):
		return false
	return _check(sim.state.water.taken.has("water_-35_26") and sim.state.cargo.is_empty()
			and sim.state.water.station.input.is_empty() and _reject("collect_output", {"facility_id": Water.WET}),
			"原生沉船已对账，只加工入库一次")
