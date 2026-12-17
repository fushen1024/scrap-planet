extends SceneTree

const R := preload("res://data/industry_rules.gd")
const F := {"facility_id": "facility_starter"}
var passed := 0
var failed := 0
var sim: Simulation


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _new() -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	sim.state.robot.pos = sim.state.facilities.facility_starter.pos + Vector2.DOWN



## 夹具只设置踩线前的起点，不改到访账、货舱或目的地。
func _drive_edge(world: Simulation, target: int) -> bool:
	var source := world.state.level_id
	var cfg := ConfigLoader.load_level_config(target - 1, world.state.world_seed)
	for edge in world.state.water.roads:
		if edge.target != target:
			continue
		var normal := Vector2(edge.dir)
		for k in range(1, edge.kind.length() - 1):
			if edge.kind[k] != "L":
				continue
			var at: Vector2 = edge.center
			if normal.x != 0.0:
				at.y = k + 0.5
			else:
				at.x = k + 0.5
			var entry := at - normal * 63.0
			if not world.state.water.can_stand(world.map, at, world.state.robot.radius):
				continue
			# 本组只观察在制品和真实货包。避免普通吸附干扰空舱快移。
			if world.state.wastes.values().any(func(w): return at.distance_to(w.pos) < 2.0) \
					or cfg.wastes.any(func(w): return entry.distance_to(w.pos) < 2.0):
				continue
			world.state.robot.pos = at
			if not world.submit({"type": &"set_move_input", "payload": {"direction": normal}}).ok:
				return false
			for step in range(12):
				for event in world.advance_to(world.state.tick + 1):
					if event.type == &"road_crossed" and event.payload.from == source and event.payload.level_id == target:
						world.submit({"type": &"set_move_input", "payload": {"direction": Vector2.ZERO}})
						return world.state.level_id == target and world.state.cargo.is_empty()
	return false


## 只构建历史样例；训练数据仍保留当时确实存在的路网许可和离区记录。
func _project_legacy(data: Dictionary, schema: int) -> void:
	data.schema_version = schema
	data.unlocked_level = 1
	for key in data.regions:
		data.unlocked_level = maxi(data.unlocked_level, int(key))
	data.erase("visited")
	data.erase("waypoints")
	data.water.erase("diving")



func _cmd(kind: String, payload: Dictionary) -> Dictionary:
	return sim.submit({"type": kind, "payload": payload})


func _plan(amounts: Array, target := "") -> Dictionary:
	return sim.query({"kind": "industry", "amounts": amounts, "target": target}).preview


func _unchanged(kind: String, payload: Dictionary) -> bool:
	var before := sim.snapshot()
	var result := _cmd(kind, payload)
	return not result.ok and result.events.is_empty() and sim.snapshot() == before


func _run() -> void:
	_batches()
	_recipes()
	_economy()
	_migration()
	await _panel()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _batches() -> void:
	_new()
	var f: Dictionary = sim.state.facilities.facility_starter
	sim.state.add_cargo("crushed_can", 10)
	_check(_cmd("unload_cargo", F).ok and f.input.crushed_can == 10 and sim.state.materials.is_empty(), "卸货只入队")
	sim.advance_to(59)
	_check(f.job.items == {"crushed_can": 6} and f.job.remaining == 1 and f.output.is_empty(), "限量六格并等满两秒")
	var restored := Simulation.new()
	_check(SaveManager.save(sim) and SaveManager.load_into(restored), "加工跨帧写盘恢复")
	var events := restored.advance_to(60)
	var resumed: Dictionary = restored.state.facilities.facility_starter
	_check(resumed.input.crushed_can == 4 and resumed.output.metal == 6 and events.size() == 1
		and events[0].type == &"batch_completed" and restored.advance_to(60).is_empty(), "读档补完一次不重发")
	sim.advance_to(60)
	f.output.metal = 33
	sim.advance_to(200)
	_check(f.blocked and f.job.is_empty() and f.input.crushed_can == 4 and f.output.metal == 33, "出料空间不足整批等待")
	_check(_cmd("collect_output", F).ok and _unchanged("collect_output", F), "收取原子且不重复")
	sim.advance_to(260)
	_check(not f.blocked and f.input.is_empty() and f.output.metal == 4, "腾空后自动续作")
	_new()
	f = sim.state.facilities.facility_starter
	sim.state.active_buffs.yield = 2
	sim.state.add_cargo("tangled_net", 6)
	_cmd("unload_cargo", F)
	sim.advance_to(30)
	_check(sim.state.active_buffs.is_empty() and f.job.mult == 3, "开工锁定增益")
	_check(SaveManager.save(sim) and SaveManager.load_into(restored), "倍率与预留从磁盘恢复")
	restored.advance_to(60)
	_check(restored.state.facilities.facility_starter.output.organic == 36, "最大产出整批可入仓")
	var crossed := _drive_edge(sim, 2)
	var frozen: Dictionary = sim.snapshot().regions.get("1", {})
	var first_job: Dictionary = {} if frozen.is_empty() else frozen.facilities[0].job
	_check(crossed and first_job.get("remaining", 0) > 0, "真实驾驶离区且保留在制品")
	sim.advance_to(400)
	var reopened := SaveManager.start_slot(1, "continue") if SaveManager.save(sim) else {}
	var returned: Dictionary = {}
	if reopened.get("ok", false):
		restored = reopened.simulation
		returned = restored.submit({"type": &"fast_travel", "payload": {"id": 1}})
	var retained: Dictionary = restored.state.facilities.facility_starter.job
	_check(returned.get("ok", false) and restored.state.level_id == 1 and not first_job.is_empty()
			and retained == first_job, "活动会话冷重开后快移回原产线，在制品未多走一步")
	restored.advance_to(restored.state.tick + 30)
	_check(restored.state.facilities.facility_starter.output.organic == 36, "离区冻结且回访无损")


func _recipes() -> void:
	# 配方测试另起一局，不借用回收线已写有卸货记录的存档。
	SaveManager.use_test_directory()
	_new()
	sim.state.add_materials({"metal": 100, "plastic": 100, "organic": 100})
	var inputs_ok := true
	for amounts in [[], [0, 0, 0], [1, 1, 0], [1, -1, 3], [3.5, 2, 0], [true, 1, 0], [2, 1, "3"], [100, 1, 0]]:
		inputs_ok = inputs_ok and _unchanged("manufacture", {"amounts": amounts})
	_check(inputs_ok, "无效配方不扣料不推进随机")
	_check(_unchanged("manufacture", {"amounts": [2, 1, 0], "target": "bearing"}), "未发现不可定向")
	_check(_plan([2, 2, 0]).product == "bearing", "归一化等距按稳定编号")
	_check(_plan([1, 2, 0]).product == "casing" and _plan([0, 1, 2]).product == "filter", "不同材料比例匹配不同成品")
	_check(_plan([2, 1, 0]).chances == R.BASIC, "最低投入采用基础分布")
	var before := sim.snapshot()
	var probabilities_ok := true
	var last := 0.0
	for n in range(2, 100):
		var chances: Array = _plan([n, 1, 0]).chances
		var sum := 0.0
		for v in chances:
			sum += v
		var rare: float = chances[2] + chances[3] + chances[4]
		probabilities_ok = probabilities_ok and is_equal_approx(sum, 1.0) and chances.min() >= 0 and rare >= last
		last = rare
	_check(probabilities_ok and last < 1 and sim.snapshot() == before, "概率非负归一且强化不保底，预览无副作用")
	var result := _cmd("manufacture", {"amounts": [3, 1, 1]})
	_check(result.ok and sim.state.materials == {"metal": 97, "plastic": 99, "organic": 99}, "按实际投入扣料")
	_check(_plan([2, 6, 0], "bearing").product == "bearing" and _plan([2, 6, 0]).product == "casing", "定向不被更近配方覆盖")
	_check(_unchanged("manufacture", {"amounts": [1, 2, 0], "target": "bearing"}), "定向也校验最低量")
	var repeat := Simulation.new()
	_check(SaveManager.save(sim) and SaveManager.load_into(repeat), "成品品质和已发现配方落盘")
	var identical := true
	for i in 29:
		var cmd := {"type": "manufacture", "payload": {"amounts": [2, 1, 0]}}
		var a := sim.submit(cmd)
		var b := repeat.submit(cmd)
		identical = identical and a.ok and a == b
	_check(identical and sim.state.industry.products.size() > 1, "随机状态重载后连续29次品质一致且分仓")
	_check(_unchanged("manufacture", {"amounts": [2, 1, 0]}), "成品仓满不扣料")
	var view := sim.query({"kind": "industry"})
	view.products.clear()
	view.discovered.clear()
	_check(not sim.state.industry.products.is_empty() and sim.state.industry.discovered.has("bearing"), "工坊视图不泄露可写库存")


func _economy() -> void:
	_new()
	var valid := true
	for i in 3:
		valid = valid and R.BUY[i] > R.SELL[i] and R.SELL[i] > 0
	for row in R.RECIPES.values():
		var cost := 0
		for i in 3:
			cost += int(row.min[i]) * int(R.BUY[i])
		valid = valid and cost > R.PRODUCT_PRICE.max()
	_check(valid, "购入后直卖或制造最高品质再卖均不能套利")
	_check(_unchanged("trade", {"action": "buy", "id": "metal"}) and _unchanged("trade", {"action": "sell", "id": "bearing/0"})
		and _unchanged("upgrade", {"kind": "capacity", "payment": "coins"}), "缺钱缺货拒绝成交")
	_check(_unchanged("trade", {"action": "sell", "id": "plastic", "quantity": -1})
		and _unchanged("trade", {"action": "buy", "id": "metal", "quantity": 1.5}), "非法数量拒绝交易")
	# 固定小场地，仅布置废品，收入必须从吸附和加工获得。
	var cfg := ConfigLoader.load_level_config(0)
	cfg.wastes = []
	for i in 6:
		cfg.wastes.append({"id": str(i), "pos": cfg.robot_pos, "item_id": "crushed_can" if i < 4 else "glass_bottle"})
	sim.setup(cfg)
	sim.advance_to(1)
	_check(sim.state.used_capacity() == 6, "自动吸附六件")
	sim.state.robot.pos = sim.state.facilities.facility_starter.pos + Vector2.DOWN
	_cmd("unload_cargo", F)
	sim.advance_to(61)
	_check(_cmd("collect_output", F).ok and sim.state.materials == {"metal": 4, "plastic": 2}, "六件拆解收取精确")
	for i in 2:
		_cmd("manufacture", {"amounts": [2, 1, 0]})
	var stock := sim.state.industry.products.duplicate()
	for id in stock:
		_cmd("trade", {"action": "sell", "id": id, "quantity": stock[id]})
	var balance: int = sim.state.industry.coins
	_check(balance >= 20 and sim.state.industry.products.is_empty(), "出售成品换币")
	_check(_cmd("upgrade", {"kind": "capacity", "payment": "coins"}).ok and sim.state.cargo_capacity == 16
		and sim.state.industry.coins == balance - 20, "售出所得升级货舱")
	sim.state.add_materials({"metal": 4})
	_cmd("trade", {"action": "sell", "id": "metal", "quantity": 4})
	_check(_cmd("trade", {"action": "buy", "id": "plastic"}).ok and sim.state.material_count("plastic") == 1
		and sim.state.industry.coins == balance - 17, "卖出富余原料购回短缺资源")


func _migration() -> void:
	_new()
	var old := sim.snapshot()
	_project_legacy(old, 4)
	old.erase("industry")
	old.facilities[0].erase("job")
	old.facilities[0].erase("output")
	old.materials = [{"id": "metal", "quantity": 13}]
	_check(sim.restore(old).ok and sim.snapshot().schema_version == WorldState.SCHEMA_VERSION and sim.state.material_count("metal") == 13
		and sim.state.industry.coins == 0, "v4 无损迁移到当前版本")
	var original := sim.snapshot()
	var invalid := true
	for key in ["output", "job", "rng", "coins", "products"]:
		var broken := original.duplicate(true)
		match key:
			"output": broken.facilities[0].output = {"metal": 37}
			"job": broken.facilities[0].job = {"items": {"crushed_can": 1}, "mult": 1, "remaining": 1}
			"rng": broken.industry.rng = 0
			"coins": broken.industry.coins = -1
			"products": broken.industry.products = {"bearing/8": 1}
		invalid = invalid and not sim.restore(broken).ok and sim.snapshot() == original
	_check(invalid, "拒绝超仓、伪造预留、错误品质与负币，原状态不变")


func _panel() -> void:
	SaveManager.use_test_directory()
	var game: GameRoot = load("res://scenes/game/game.tscn").instantiate()
	root.add_child(game)
	game._audio_enabled = false
	game._press(game._hud.workshop_rect().get_center(), 1)
	await process_frame
	_check(game._workshop.visible and not game._joystick._active, "入口打开工坊不抢摇杆")
	game.sim.state.robot.pos = game.sim.state.facilities.facility_starter.pos + Vector2.DOWN
	game.sim.state.add_cargo("crushed_can", 4)
	game.sim.state.add_cargo("glass_bottle", 2)
	game._on_unload_requested()
	game.sim.advance_to(game.sim.state.tick + 60)
	game._refresh_workshop()
	await process_frame
	await _tap(game, Vector2(254, 117))
	_check(game.sim.state.material_count("metal") == 4, "点击收取按钮")
	await _tap(game, Vector2(62, 14))
	await _tap(game, Vector2(148, 48))
	await _tap(game, Vector2(148, 48))
	await _tap(game, Vector2(148, 76))
	_check(game._workshop.amounts == [2, 1, 0] and game._workshop.data.preview.ok, "点击制造页调整投入")
	await _tap(game, Vector2(224, 134))
	await _tap(game, Vector2(224, 134))
	_check(game._workshop.data.used == 2, "点击两次恰好两件成品")
	await _tap(game, Vector2(100, 14))
	await _tap(game, Vector2(247, 134))
	await _tap(game, Vector2(247, 134))
	_check(game._workshop.data.coins >= 20 and game._workshop.data.used == 0, "点击出售不同品质")
	await _tap(game, Vector2(150, 14))
	await _tap(game, Vector2(242, 50))
	var fresh := Simulation.new()
	_check(game.sim.state.cargo_capacity == 16 and SaveManager.load_into(fresh)
		and fresh.state.cargo_capacity == 16 and fresh.state.industry.coins == game.sim.state.industry.coins, "点击改装并重启核对货舱与余额")
	game.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	_check(not game._workshop.visible, "系统返回关闭工坊")
	game._press(Vector2(25, 12), 2)
	_check(game._workshop.visible and game._workshop.tab == 4, "货舱入口打开真实库存")
	game._cancel_overlay()
	var base: Vector2 = game.sim.state.facilities.facility_starter.pos * WorldView.TILE
	game._camera.reset_smoothing()
	game._camera.force_update_scroll()
	game._press(game.get_canvas_transform() * WorldView.bench_rect(base).get_center(), 2)
	_check(game._workshop.visible and game._workshop.tab == 1, "点击地图制造台打开制造")
	game._cancel_overlay()
	game._press(game.get_canvas_transform() * WorldView.plant_rect(base).get_center(), 2)
	_check(game._workshop.visible and game._workshop.tab == 0, "点击地图处理场打开回收")
	game.free()


func _tap(game: GameRoot, point: Vector2) -> void:
	var ev := InputEventScreenTouch.new()
	ev.index = 1
	ev.pressed = true
	ev.position = game._workshop._origin() + point
	game._input(ev)
	ev.pressed = false
	game._input(ev)
	await process_frame
