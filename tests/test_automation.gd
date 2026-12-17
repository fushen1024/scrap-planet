extends SceneTree

const A := preload("res://data/automation_rules.gd")
const BASE := Vector2(7.5, 26.5)
const STORE := Vector2(4.5, 28.5)
var sim: Simulation
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	if ok:
		print("  [PASS] ", label)
		passed += 1
	else:
		print("  [FAIL] ", label)
		failed += 1


func _new() -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	sim.state.robot.pos = BASE + Vector2.DOWN
	sim.state.add_materials({"metal": 40, "plastic": 30, "organic": 12})
	sim.state.industry.coins = 100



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



func _do(kind: String, payload: Dictionary) -> Dictionary:
	return sim.submit({"type": kind, "payload": payload})


func _plan(action: String, rev := 1, id := "plan_1", label := "") -> bool:
	return _do("blueprint", {"action": action, "id": id, "rev": rev, "name": label}).ok


func _make(amounts := [2, 1, 0]) -> bool:
	return _do("manufacture", {"amounts": amounts}).ok


func _desks() -> void:
	_new()
	var b = sim.state.industry.production
	_check("不能凭空建图纸", not _plan("save") and b.plans.is_empty())
	_check("制造后新存实际配比", _make() and _plan("save") and b.plans.plan_1.versions[0].amounts == [2, 1, 0])
	_check("同品多份、复制与命名", _plan("copy") and _plan("rename", 1, "plan_2", "节材") and b.plans.plan_2.name == "节材")
	_check("空白名与非法版号拒绝", not _plan("rename", 1, "plan_1", "  ") and not _plan("start", 2))
	_check("首版开工", _plan("start"))
	sim.advance_to(20)
	_check("当前批次锁住用量和时间", b.job.cost == {"metal": 2, "plastic": 1} and b.job.remaining == 70)
	_check("不能删除在用图纸", not _plan("delete"))
	_check("更新另存为版本二", _make([4, 1, 0]) and _plan("update") and b.plans.plan_1.versions.size() == 2)
	_check("改用第二版不改变当前批次", _plan("start", 2) and b.job.rev == 1 and b.selected.rev == 2)
	var original := sim.snapshot()
	var clone := Simulation.new()
	_check("生产中写盘重开", SaveManager.save(sim) and SaveManager.load_into(clone))
	var events := sim.advance_to(90)
	_check("第一批只结算旧版", events.size() == 1 and events[0].type == &"auto_finished" and events[0].payload.rev == 1 and sim.state.material_count("metal") == 32)
	_check("重开后品质和消耗一致", events == clone.advance_to(90) and sim.snapshot() == clone.snapshot())
	sim.advance_to(91)
	_check("第二批采用新版", b.job.rev == 2 and b.job.cost.metal == 4)
	_check("预留原料不能被售出", not _do("trade", {"action": "sell", "id": "metal", "quantity": 29}).ok)
	_check("预留原料不能被手动生产抢占", not _make([30, 1, 0]))
	_check("缺料停机请求不丢当前批次", _plan("stop"))
	sim.advance_to(201)
	_check("停机无第三次扣料", b.job.is_empty() and sim.state.material_count("metal") == 28)
	_check("原版独立，删除副本不误删", _plan("delete", 1, "plan_2") and b.plans.plan_1.versions[0].amounts == [2, 1, 0])
	_check("不能覆盖为另一产品", _make([1, 2, 0]) and not _plan("update"))
	var before := sim.snapshot()
	original.production.job.cost.metal = 0
	_check("篡改预留拒绝还原", not sim.restore(original).ok and sim.snapshot() == before)
	var invalid_name := before.duplicate(true)
	invalid_name.production.plans.plan_1.name = "   "
	_check("非法图纸名称不能经存档绕过验证", not sim.restore(invalid_name).ok and sim.snapshot() == before)
	var view := sim.query({"kind": "industry"})
	view.production.plans.plan_1.versions.clear()
	_check("图纸视图独立", b.plans.plan_1.versions.size() == 2)
	_new()
	_make()
	_plan("save")
	_plan("start")
	sim.state.industry.products = {"bearing/0": 29}
	sim.advance_to(1)
	_check("已预留最后成品位", not _make())
	sim.advance_to(200)
	_check("满仓停止不再扣料", sim.state.industry.production.status == "成品仓满" and sim.state.material_count("metal") == 36)
	var key = sim.state.industry.products.keys()[0]
	_do("trade", {"action": "sell", "id": key})
	sim.advance_to(290)
	_check("腾出仓位继续生产", sim.state.material_count("metal") == 34)


func _freight() -> void:
	# 独立合成的仓路不应覆盖上一个生产世界的真实首制记录。
	SaveManager.use_test_directory()
	_new()
	var old := sim.snapshot()
	_check("占用与非法坐标不可建", not _do("depot", {"position": BASE}).ok and not _do("depot", {"position": Vector2.INF}).ok and old == sim.snapshot())
	var offer := sim.query({"kind": "placement", "position": STORE})
	_check("选址预览不扣材料", not offer.is_empty() and old == sim.snapshot())
	_check("建仓一次，重复放置拒绝", _do("depot", {"position": STORE}).ok and not _do("depot", {"position": STORE}).ok and sim.state.material_count("metal") == 37)
	var before := sim.snapshot()
	var q := sim.query({"kind": "route", "index": 0})
	_check("路线预览不收费且逐格计价", q == sim.query({"kind": "route", "index": 0}) and q.price == 5 and q.path.size() == 6 and sim.snapshot() == before)
	var forged := q.duplicate(true)
	forged.price = 0
	_check("过期或伪造报价拒绝", not _do("connect_depot", forged).ok and sim.snapshot() == before)
	sim.state.industry.coins = 4
	_check("余额不足不扣币", not _do("connect_depot", q).ok and sim.state.industry.coins == 4)
	sim.state.industry.coins = 100
	_check("连接只扣一次币", _do("connect_depot", q).ok and not _do("connect_depot", q).ok and sim.state.industry.coins == 95)
	var f: Dictionary = sim.state.facilities.facility_starter
	f.output = {"metal": 6}
	sim.advance_to(1)
	var d: Dictionary = sim.state.logistics.depots[0]
	_check("在途货物已离开出料仓", f.output.is_empty() and d.packet.metal == 6 and sim.state.material_count("metal") == 37)
	sim.state.materials.metal = 97
	sim.advance_to(32)
	_check("终点满时整包等待", d.blocked and d.packet.metal == 6 and sim.state.material_count("metal") == 97)
	var bad := sim.snapshot()
	bad.depots[0].packet.metal = 7
	_check("超载存档拒绝", not sim.restore(bad).ok)
	var crossed := _drive_edge(sim, 2)
	var reopened := SaveManager.start_slot(1, "continue") if crossed and SaveManager.save(sim) else {}
	var returned: Dictionary = {}
	if reopened.get("ok", false):
		sim = reopened.simulation
		returned = sim.submit({"type": &"fast_travel", "payload": {"id": 1}})
	var saved_depots: Array = sim.state.logistics.depots
	_check("货包堵塞时实驶离开，活动会话重开再回访保留原包", returned.get("ok", false)
			and sim.state.level_id == 1 and not saved_depots.is_empty() and saved_depots[0].blocked
			and saved_depots[0].packet == {"metal": 6} and sim.state.material_count("metal") == 97)
	_do("trade", {"action": "sell", "id": "metal", "quantity": 4})
	sim.advance_to(sim.state.tick + 3)
	_check("腾仓只到账一次", sim.state.material_count("metal") == 99
			and not sim.state.logistics.depots.is_empty() and sim.state.logistics.depots[0].packet.is_empty())
	var v5 := sim.snapshot()
	_project_legacy(v5, 5)
	v5.erase("journal")
	v5.erase("production")
	v5.erase("depots")
	_check("旧版迁移不生成免费设施", sim.restore(v5).ok and sim.state.logistics.depots.is_empty() and sim.state.industry.coins == 107)


func _fleet() -> void:
	# 机队夹具与上面的首卖进度是独立世界。
	SaveManager.use_test_directory()
	_new()
	var cfg := ConfigLoader.load_level_config(0)
	cfg.blocked_cells = []
	for y in 64:
		cfg.blocked_cells.append([15, y])
	cfg.wastes = [{"id": "island", "item_id": "crushed_can", "pos": Vector2(16.5, 27.5)}]
	sim.setup(cfg)
	sim.state.add_device("dev_0", Vector2(14.5, 27.5), 4)
	sim.advance_to(80)
	_check("陆地机从未预约孤岛", sim._reserved.is_empty() and sim.state.wastes.size() == 1 and sim.state.devices.dev_0.target_id.is_empty())
	_check("隔水指定中心拒绝", not _do("device", {"action": "zone", "id": "dev_0", "position": Vector2(16.5, 27.5)}).ok)
	_new()
	_do("craft_device", {})
	var device: Dictionary = sim.state.devices.dev_0
	_check("升级提升载荷与范围", _do("device", {"id": "dev_0", "action": "upgrade"}).ok and device.grade == 1 and device.capacity == 5 and sim.state.industry.coins == 90)
	_check("设置作业区", _do("device", {"id": "dev_0", "action": "zone", "position": BASE}).ok)
	sim.advance_to(1)
	_check("目标位于指定圆内", not device.target_id.is_empty() and sim.state.get_waste(device.target_id).pos.distance_to(BASE) <= A.RANGES[1])
	_check("召回即释放预约", _do("device", {"id": "dev_0", "action": "pause"}).ok and sim._reserved.is_empty() and device.paused)
	var clone := Simulation.new()
	_check("设备升级、区域和召回写盘", SaveManager.save(sim) and SaveManager.load_into(clone) and clone.state.devices.dev_0.paused
		and clone.state.devices.dev_0.zones.has("1") and clone.state.devices.dev_0.capacity == 5)


func _pipeline() -> void:
	_new()
	_make()
	_plan("save")
	_do("depot", {"position": STORE})
	_do("connect_depot", sim.query({"kind": "route", "index": 0}))
	_do("craft_device", {})
	_do("craft_device", {})
	sim.state.materials.clear()
	_plan("start")
	var counts := {}
	var cleared := {}
	var machines := {}
	var unique := true
	for event in sim.advance_to(9000):
		counts[event.type] = int(counts.get(event.type, 0)) + 1
		if event.type == &"device_collected":
			machines[event.payload.device_id] = true
			unique = unique and not event.payload.waste_id.is_empty() and not cleared.has(event.payload.waste_id)
			cleared[event.payload.waste_id] = true
	print("PIPELINE ", counts, " devices=", machines.keys())
	_check("两台机器均完成采集", machines.size() == 2)
	_check("两台清扫机无重复", unique and cleared.size() >= 8)
	_check("零原料启机后自动返航、拆解与运输", counts.get(&"device_deposit", 0) > 0 and counts.get(&"batch_completed", 0) > 0 and counts.get(&"freight_arrived", 0) > 0)
	_check("无人干预完成多批生产", counts.get(&"auto_finished", 0) >= 2)


func _continuity() -> void:
	_new()
	sim.state.materials.metal = 5
	_check("以有限原料启动", _make() and _plan("save") and _plan("start"))
	sim.advance_to(1)
	var before := sim.snapshot()
	_check("合法手动配方也不能侵占预留", not _make() and sim.snapshot() == before)
	_check("建仓不可抢占预留", not _do("depot", {"position": STORE}).ok and sim.snapshot() == before)
	_check("不存在的版本不影响正在生产的图纸", not _plan("start", 999) and sim.snapshot() == before)
	sim.state.add_materials({"metal": 35})
	var other := Simulation.new()
	_check("复制进行中的批次", other.restore(sim.snapshot()).ok)
	var all_events := sim.advance_to(270)
	var incremental := []
	for i in range(2, 271):
		incremental.append_array(other.advance_to(i))
	_check("逐步与整段推进一致", all_events == incremental and sim.snapshot() == other.snapshot())
	_check("三批物料守恒", all_events.size() == 3 and sim.state.material_count("metal") == 32)
	_check("同一时刻重复推进不重复结算", sim.advance_to(270).is_empty() and sim.snapshot() == other.snapshot())
	_new()
	_do("craft_device", {})
	var cmd := {"id": "dev_0", "action": "upgrade"}
	_do("device", cmd)
	_do("device", {"id": "dev_0", "action": "pause"})
	_check("暂停后恢复存档", other.restore(sim.snapshot()).ok)
	_check("暂停后不自行恢复采集", other.advance_to(900).is_empty() and other._reserved.is_empty())
	sim = other
	_check("保留升级进度与费用", _do("device", cmd).ok and sim.state.industry.coins == 70 and sim.state.devices.dev_0.grade == 2)
	_check("重新派出", _do("device", {"id": "dev_0", "action": "pause"}).ok and not sim.state.devices.dev_0.paused)
	sim.advance_to(901)
	_check("重新预约任务", not sim._reserved.is_empty())


func _run() -> void:
	_continuity()
	_desks()
	_freight()
	_fleet()
	_pipeline()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
