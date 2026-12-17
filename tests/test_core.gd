extends SceneTree

## V0.1 核心逻辑的自测。用无头模式运行：
##   godot --headless --path <项目> --script res://tests/test_core.gd
## 覆盖 INTERFACES.md 里 V0.1 的验收点：移动、吸附、满载、卸载、存档、错误码。

var _passed := 0
var _failed := 0


func _init() -> void:
	print("==== V0.1 核心自测 ====")
	_test_setup_and_view()
	_test_movement()
	_test_collisions()
	_test_pickup()
	_test_capacity_block()
	_test_unload()
	_test_save_restore()
	_test_error_codes()
	_test_pollution_and_materials()
	_test_craft()
	_test_device_works()
	_test_device_targets_far_waste()
	_test_full_restore()
	_test_buffs()
	_test_level_advance()
	_test_upgrades()
	_test_device_permanent()
	_test_fast_travel_requires_empty_cargo()
	_test_devices_do_not_clump()
	_test_devices_cross_water()
	_test_devices_deliver_home()
	_test_capacity_buff_and_damage()
	_test_advance_into_generated_region()

	print("")
	print("通过 %d 项，失败 %d 项" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


# ---------------------------------------------------------------- 用例

func _test_setup_and_view() -> void:
	var sim := _make_sim()
	var view := sim.query({"kind": &"collection"})
	_check("视图含 tick", view.has("tick"))
	_check("视图含 robot", view.has("robot"))
	_check("垃圾数 > 0", view["waste"].size() > 0)
	_check("处理场数 = 1", view["facilities"].size() == 1)
	_check("初始货舱为空", int(view["cargo"]["used_capacity"]) == 0)
	_check("容量为 12", int(view["cargo"]["capacity"]) == 12)


func _test_collisions() -> void:
	var cfg := ConfigLoader.load_test_map()
	cfg.blocked_cells = [[9, 10]]
	cfg.robot_pos = Vector2(7.5, 10.5)
	var sim := Simulation.new()
	sim.setup(cfg)
	sim.submit({"type": &"set_move_input", "payload": {"direction": Vector2.RIGHT}})
	sim.advance_to(90)
	var pos: Vector2 = sim.state.robot.pos
	_check("障碍阻挡机器人", pos.x > 8 and pos.x < 9 and sim.map.can_stand(pos, sim.state.robot.radius))
	sim.submit({"type": &"set_move_input", "payload": {"direction": Vector2.LEFT}})
	sim.advance_to(240)
	pos = sim.state.robot.pos
	_check("地图边缘不能穿出", pos.x >= sim.state.robot.radius and pos.x < 0.6)


func _test_movement() -> void:
	var sim := _make_sim()
	var start: Vector2 = sim.state.robot["pos"]

	# 朝右移动 1 秒
	sim.submit({"type": &"set_move_input", "payload": {"direction": Vector2.RIGHT}})
	sim.advance_to(sim.state.tick + 30)
	var after: Vector2 = sim.state.robot["pos"]
	_check("向右移动后 x 增大", after.x > start.x)
	_check("移动速度约 3.2 格/秒", absf((after.x - start.x) - 3.2) < 0.35)

	# 松开摇杆后不再移动
	sim.submit({"type": &"set_move_input", "payload": {"direction": Vector2.ZERO}})
	var before_idle: Vector2 = sim.state.robot["pos"]
	sim.advance_to(sim.state.tick + 30)
	_check("零输入后停止", sim.state.robot["pos"].is_equal_approx(before_idle))


func _test_pickup() -> void:
	var sim := _make_sim()
	# 找一个离机器人最近的垃圾，朝它走
	var view := sim.query({"kind": &"collection"})
	var robot_pos: Vector2 = sim.state.robot["pos"]
	var target := Vector2.ZERO
	var best := 1e9
	for row in view["waste"]:
		var d: float = robot_pos.distance_to(row["position"])
		if d < best:
			best = d
			target = row["position"]

	var dir: Vector2 = (target - robot_pos).normalized()
	sim.submit({"type": &"set_move_input", "payload": {"direction": dir}})
	var events: Array = sim.advance_to(sim.state.tick + 180)

	var collected := 0
	for e in events:
		if e["type"] == &"waste_collected":
			collected += 1
	_check("走近后触发吸附", collected > 0)
	_check("货舱有货", int(sim.query({})["cargo"]["used_capacity"]) > 0)
	_check("地面垃圾减少", sim.query({})["waste"].size() < view["waste"].size())


func _test_capacity_block() -> void:
	var sim := _make_sim()
	# 手动塞满货舱
	sim.state.add_cargo("scrap_metal", 6)  # 6 x 2 = 12，正好满
	_check("货舱已满", sim.state.remaining_capacity() == 0)

	var view := sim.query({})
	var robot_pos: Vector2 = sim.state.robot["pos"]
	var target := Vector2.ZERO
	var best := 1e9
	for row in view["waste"]:
		var d: float = robot_pos.distance_to(row["position"])
		if d < best:
			best = d
			target = row["position"]

	sim.submit({"type": &"set_move_input", "payload": {"direction": (target - robot_pos).normalized()}})
	var events: Array = sim.advance_to(sim.state.tick + 120)

	var collected := 0
	for e in events:
		if e["type"] == &"waste_collected":
			collected += 1
	_check("满载不吸附", collected == 0)
	_check("满载仍能移动", not sim.state.robot["pos"].is_equal_approx(robot_pos))


func _test_unload() -> void:
	var sim := _make_sim()
	sim.state.add_cargo("crushed_can", 3)

	# 远处卸载应当被拒
	var far := sim.submit({"type": &"unload_cargo", "payload": {"facility_id": "facility_starter"}})
	_check("距离不足返回 out_of_range", far["code"] == Simulation.ERR_OUT_OF_RANGE and not far["ok"])

	# 移到处理场旁边再卸载
	sim.state.robot["pos"] = Vector2(7.5, 27.4)
	var res := sim.submit({"type": &"unload_cargo", "payload": {"facility_id": "facility_starter"}})
	_check("近距离卸载成功", res["ok"])
	_check("返回 cargo_unloaded 事件", res["events"].size() == 1 and res["events"][0]["type"] == &"cargo_unloaded")
	_check("货舱清空", int(sim.query({})["cargo"]["used_capacity"]) == 0)

	var facility := sim.state.get_facility("facility_starter")
	_collect_batch(sim)
	_check("处理场拆解后释放空间", facility.input.is_empty() and sim.state.material_count("metal") == 3)


func _test_save_restore() -> void:
	var sim := _make_sim()
	sim.state.robot["pos"] = Vector2(12.3, 33.7)
	sim.state.add_cargo("glass_bottle", 2)
	# 清掉一件地面垃圾，验证恢复后不会重新出现
	var first_id: String = sim.query({})["waste"][0]["id"]
	sim.state.take_one_waste(first_id)

	var save: Dictionary = sim.snapshot()
	_check("存档含 schema_version", save.has("schema_version"))
	_check("存档含 tick", save.has("tick"))
	_check("存档含 waste", save.has("waste"))

	var other := Simulation.new()
	var cfg := ConfigLoader.load_test_map()
	other.setup(cfg)
	var res := other.restore(save)
	_check("恢复成功", res["ok"])
	_check("恢复后位置一致", other.state.robot["pos"].is_equal_approx(Vector2(12.3, 33.7)))
	_check("恢复后货舱一致", int(other.query({})["cargo"]["used_capacity"]) == 2)
	_check("已清理的垃圾未重生", not other.state.has_waste(first_id))
	_check("恢复后恢复度不为 0", float(other.query({})["restoration"]) > 0.0)


func _test_error_codes() -> void:
	var sim := _make_sim()

	var bad := sim.submit({"type": &"no_such_command", "payload": {}})
	_check("未知命令返回 invalid_command", bad["code"] == Simulation.ERR_INVALID_COMMAND)

	var bad_payload := sim.submit({"type": &"set_move_input", "payload": {"direction": "右边"}})
	_check("非法 payload 返回 invalid_payload", bad_payload["code"] == Simulation.ERR_INVALID_PAYLOAD)

	sim.state.robot["pos"] = Vector2(7.5, 27.4)
	var no_entity := sim.submit({"type": &"unload_cargo", "payload": {"facility_id": "nope"}})
	_check("未知处理场返回 unknown_entity", no_entity["code"] == Simulation.ERR_UNKNOWN_ENTITY)

	var empty := sim.submit({"type": &"unload_cargo", "payload": {"facility_id": "facility_starter"}})
	_check("空货舱返回 empty_cargo", empty["code"] == Simulation.ERR_EMPTY_CARGO)


# ---------------------------------------------------------------- 新机制

func _test_pollution_and_materials() -> void:
	var sim := _make_sim()
	var view_before: Dictionary = sim.query({"kind": &"collection"})
	var restoration_before := float(view_before["restoration"])

	# 清掉一件垃圾，地面污染必须下降
	var first_id := str(view_before["waste"][0]["id"])
	sim.state.take_one_waste(first_id)
	var restoration_after := float(sim.query({})["restoration"])
	_check("清理后恢复度上升", restoration_after > restoration_before)
	_check("恢复度不超过 1", restoration_after <= 1.0)

	# 卸货要把垃圾换成材料
	sim.state.robot["pos"] = Vector2(7.5, 27.4)
	sim.state.add_cargo("scrap_metal", 2)
	var res := sim.submit({"type": &"unload_cargo", "payload": {"facility_id": "facility_starter"}})
	_check("卸货成功", res["ok"])
	_collect_batch(sim)
	_check("废铁片换成金属", sim.state.material_count("metal") == 4)


func _test_craft() -> void:
	var sim := _make_sim()
	sim.state.robot["pos"] = Vector2(7.5, 27.4)

	var poor := sim.submit({"type": &"craft_device", "payload": {}})
	_check("材料不足时拒绝制造",
		poor["code"] == Simulation.ERR_INSUFFICIENT_MATERIALS && not poor["ok"])

	sim.state.add_materials({"metal": 10, "plastic": 10})
	var ok := sim.submit({"type": &"craft_device", "payload": {}})
	_check("材料足够时制造成功", ok["ok"])
	_check("设备已生成", sim.state.devices.size() == 1)
	_check("按配方扣了材料", sim.state.material_count("metal") == 4 && sim.state.material_count("plastic") == 6)
	_check("制造发了事件", ok["events"].size() == 1 && ok["events"][0]["type"] == &"device_crafted")

	# 远离处理场不能造
	sim.state.robot["pos"] = Vector2(30.0, 40.0)
	var far := sim.submit({"type": &"craft_device", "payload": {}})
	_check("远离处理场不能制造", far["code"] == Simulation.ERR_OUT_OF_RANGE)


func _test_device_works() -> void:
	var sim := _make_sim()
	sim.state.robot["pos"] = Vector2(7.5, 27.4)
	sim.state.add_materials({"metal": 10, "plastic": 10})
	sim.submit({"type": &"craft_device", "payload": {}})

	var waste_before := sim.state.wastes.size()
	var metal_before := sim.state.material_count("metal")

	# 机器人不动，让设备自己干活 60 秒模拟时间
	var events := sim.advance_to(sim.state.tick + 1800)

	var picked := 0
	var deposits := 0
	for e in events:
		var ev: Dictionary = e
		if ev["type"] == &"device_collected":
			picked += 1
		elif ev["type"] == &"device_deposit":
			deposits += 1

	_check("设备自己清了垃圾", sim.state.wastes.size() < waste_before)
	_check("设备把材料送回处理场", deposits > 0)
	_collect_batch(sim)
	_check("材料的确认到账", sim.state.material_count("metal") > metal_before)
	print("    设备共采集 %d 件，交料 %d 次，剩余垃圾 %d 件" %
		[picked, deposits, sim.state.wastes.size()])


# ---------------------------------------------------------------- 清理到底

func _test_full_restore() -> void:
	var sim := _make_sim()
	var ids: Array = sim.state.wastes.keys()
	for waste_id in ids:
		while sim.state.has_waste(waste_id):
			sim.state.take_one_waste(waste_id)

	var view: Dictionary = sim.query({"kind": &"collection"})
	var restoration := float(view["restoration"])
	var remaining := int(view["waste_remaining"])
	_check("全部清空后场上无垃圾", remaining == 0)
	_check("全部清空后恢复度接近满值", restoration > 0.9)
	print("    清空后恢复度 %d%%" % int(round(restoration * 100.0)))


# ---------------------------------------------------------------- 增益与地块

func _test_buffs() -> void:
	var sim := _make_level_sim(0)
	_check("增益定义已加载", not sim.state.buff_defs.is_empty())

	# 刷出上限：跑足够久应当出现拾取物
	sim.advance_to(sim.state.tick + 400)
	_check("场上刷出了增益拾取物", sim.state.pickups.size() > 0)

	# 直接施加一个磁铁增益，吸附半径应当变大
	var base_radius := Simulation.PICKUP_RADIUS * sim.state.buff_mult("radius")
	sim.state.apply_buff("magnet")
	var boosted := Simulation.PICKUP_RADIUS * sim.state.buff_mult("radius")
	_check("磁铁放大吸附半径", boosted > base_radius)
	_check("增益能在视图里读出", sim.query({})["active_buffs"].size() > 0)

	# 收益增益让材料翻倍（倍数以配置为准）
	sim.state.active_buffs.clear()
	sim.state.apply_buff("yield")
	sim.state.robot["pos"] = Vector2(7.5, 27.4)
	sim.state.add_cargo("scrap_metal", 1)
	var metal_before := sim.state.material_count("metal")
	sim.submit({"type": &"unload_cargo", "payload": {"facility_id": "facility_starter"}})
	_collect_batch(sim)
	var yield_mult := float(sim.state.buff_defs["yield"].get("mult_yield", 1.0))
	var gained := sim.state.material_count("metal") - metal_before
	_check("收益增益按配置提升材料", gained == int(round(2.0 * yield_mult)))


func _test_level_advance() -> void:
	var sim := _make_level_sim(0)
	_check("初始地块是 1", sim.state.level_id == 1)

	# 清空夹具只验证旧清场反馈，不授予新地名的快移权。
	for waste_id in sim.state.wastes.keys():
		while sim.state.has_waste(waste_id):
			sim.state.take_one_waste(waste_id)
	var events := sim.advance_to(sim.state.tick + 5)
	var cleared := false
	for e in events:
		if e["type"] == &"level_cleared":
			cleared = true
	_check("清空后发出 level_cleared", cleared)
	_check("清除本地废品仍保留原清场标志", sim.is_gate_active())

	var routes := sim.query({"kind": &"directions", "id": 2})
	var unvisited := sim.submit({"type": &"fast_travel", "payload": {"id": 2}})
	_check("清场只通知；未访邻地可引路但拒绝快移", unvisited.code == &"level_locked"
			and not routes.get("path", []).is_empty() and not sim.query({"kind": &"visited"}).has(2))

	# 用确定的旧版合法接边点布置夹具，跨边仍只提交方向、走逐步模拟。
	sim.state.add_materials({"metal": 7})
	sim.state.add_device("dev_keep", Vector2(8.0, 27.0), 4)
	_check("实际驶入第 2 块地并登记到访和快移点", _drive_test_edge(sim, 2)
			and sim.query({"kind": &"visited"}).has(2) and sim.query({"kind": &"waypoints"}).has(2))
	_check("材料被带过去", sim.state.material_count("metal") == 7)
	_check("清扫机被带过去", sim.state.devices.has("dev_keep"))
	_check("新地块垃圾更多", sim.state.wastes.size() > 36)


# ---------------------------------------------------------------- 清扫机行为

func _test_device_targets_far_waste() -> void:
	var sim := _make_level_sim(0)
	sim.state.robot["pos"] = Vector2(7.5, 27.4)
	sim.state.add_materials({"metal": 10, "plastic": 10})
	sim.submit({"type": &"craft_device", "payload": {}})

	var facility: Dictionary = sim.state.get_facility("facility_starter")
	var base: Vector2 = facility["pos"]

	# 记下离基地最近的 3 件，以及 20 格以外的垃圾
	var by_distance: Array = []
	for waste_id in sim.state.wastes.keys():
		var w: Dictionary = sim.state.wastes[waste_id]
		by_distance.append({"id": waste_id, "d": base.distance_to(w["pos"])})
	by_distance.sort_custom(func(a, b): return float(a["d"]) < float(b["d"]))

	var near_ids: Array = []
	for i in range(mini(3, by_distance.size())):
		near_ids.append(str(by_distance[i]["id"]))
	_check("最近的三件都在 9 格内",
		float(by_distance[2]["d"]) < Simulation.DEVICE_IGNORE_NEAR_BASE)

	var far_count_before := 0
	for row in by_distance:
		if float(row["d"]) > 20.0:
			far_count_before += 1
	_check("远处（>20 格）确有垃圾", far_count_before > 0)

	# 跑 90 秒
	sim.advance_to(sim.state.tick + 2700)

	var near_survived := 0
	for waste_id in near_ids:
		if sim.state.has_waste(waste_id):
			near_survived += 1
	_check("清扫机没有碰基地最近的 3 件", near_survived == 3)

	var far_left := 0
	for row in by_distance:
		if float(row["d"]) > 20.0 && sim.state.has_waste(str(row["id"])):
			far_left += 1
	_check("远处的垃圾被清扫机收走了", far_left < far_count_before)
	print("    远处垃圾 %d → %d，近处 3 件保留 %d 件" %
		[far_count_before, far_left, near_survived])

	# 持续作业：不能停在原地
	var device: Dictionary = sim.state.devices.values()[0]
	var waste_before := sim.state.wastes.size()
	sim.advance_to(sim.state.tick + 1800)
	_check("清扫机持续作业（垃圾继续减少）", sim.state.wastes.size() < waste_before)
	_check("清扫机会移动", device["pos"].distance_to(facility["pos"]) > 1.0)


# ---------------------------------------------------------------- 升级

func _test_upgrades() -> void:
	var sim := _make_level_sim(0)
	sim.state.robot["pos"] = Vector2(7.5, 27.4)

	# 材料不足
	var poor := sim.submit({"type": &"upgrade", "payload": {"kind": "capacity"}})
	_check("材料不足时拒绝升级", poor["code"] == Simulation.ERR_INSUFFICIENT_MATERIALS)

	# 远离处理场不能升级
	sim.state.robot["pos"] = Vector2(40.0, 45.0)
	var far := sim.submit({"type": &"upgrade", "payload": {"kind": "capacity"}})
	_check("远离处理场不能升级", far["code"] == Simulation.ERR_OUT_OF_RANGE)
	sim.state.robot["pos"] = Vector2(7.5, 27.4)

	# 货舱升级
	sim.state.add_materials({"metal": 100, "plastic": 100, "organic": 100})
	var cap_before := sim.state.cargo_capacity
	var ok := sim.submit({"type": &"upgrade", "payload": {"kind": "capacity"}})
	_check("升级货舱成功", ok["ok"])
	_check("货舱容量 +4", sim.state.cargo_capacity == cap_before + 4)
	_check("等级记为 1", int(sim.state.upgrades.get("capacity", 0)) == 1)
	_check("升级发了事件", ok["events"].size() == 1 && ok["events"][0]["type"] == &"upgraded")

	# 未知升级项
	var bad := sim.submit({"type": &"upgrade", "payload": {"kind": "laser"}})
	_check("未知升级项返回 invalid_payload", bad["code"] == Simulation.ERR_INVALID_PAYLOAD)

	# 速度升级：同样时长跑得更远
	var sim2 := _make_level_sim(0)
	sim2.state.robot["pos"] = Vector2(7.5, 27.4)
	sim2.state.add_materials({"metal": 100, "plastic": 100, "organic": 100})
	var base_start: Vector2 = sim2.state.robot["pos"]
	sim2.submit({"type": &"set_move_input", "payload": {"direction": Vector2.RIGHT}})
	sim2.advance_to(sim2.state.tick + 30)
	var base_dist: float = sim2.state.robot["pos"].distance_to(base_start)

	var sim3 := _make_level_sim(0)
	sim3.state.robot["pos"] = Vector2(7.5, 27.4)
	sim3.state.add_materials({"metal": 100, "plastic": 100, "organic": 100})
	sim3.submit({"type": &"upgrade", "payload": {"kind": "speed"}})
	var up_start: Vector2 = sim3.state.robot["pos"]
	sim3.submit({"type": &"set_move_input", "payload": {"direction": Vector2.RIGHT}})
	sim3.advance_to(sim3.state.tick + 30)
	var up_dist: float = sim3.state.robot["pos"].distance_to(up_start)
	_check("速度升级后跑得更远", up_dist > base_dist + 0.2)

	# 升到满级后拒绝
	var sim4 := _make_level_sim(0)
	sim4.state.robot["pos"] = Vector2(7.5, 27.4)
	sim4.state.add_materials({"metal": 1000, "plastic": 1000, "organic": 1000})
	for i in range(Simulation.UPGRADE_MAX_LEVEL):
		sim4.submit({"type": &"upgrade", "payload": {"kind": "magnet"}})
	_check("磁力升到满级", int(sim4.state.upgrades.get("magnet", 0)) == Simulation.UPGRADE_MAX_LEVEL)
	var maxed := sim4.submit({"type": &"upgrade", "payload": {"kind": "magnet"}})
	_check("满级后拒绝继续升级", maxed["code"] == Simulation.ERR_UPGRADE_MAXED)

	# 升级信息进视图，UI 不用自己算
	var view: Dictionary = sim4.query({})
	_check("视图带升级等级", view.has("upgrades"))
	_check("视图带下一级成本", view.has("upgrade_costs"))


# ---------------------------------------------------------------- 永久清扫机与闸口

func _test_device_permanent() -> void:
	var sim := _make_level_sim(0)
	sim.state.robot["pos"] = Vector2(7.5, 27.4)
	sim.state.add_materials({"metal": 100, "plastic": 100})
	sim.submit({"type": &"craft_device", "payload": {}})

	var device: Dictionary = sim.state.devices.values()[0]
	var collected := 0
	for i in range(260):
		for e in sim.advance_to(sim.state.tick + 60):
			if e.type == &"device_collected":
				collected += 1
		if collected > 6:
			break
	_check("超过旧寿命仍可采集", collected > 6)
	_check("清扫机保留原编号", sim.state.devices.has(device.id) and not device.has("charges"))


func _test_fast_travel_requires_empty_cargo() -> void:
	var sim := _make_level_sim(0)
	for waste_id in sim.state.wastes.keys():
		while sim.state.has_waste(waste_id):
			sim.state.take_one_waste(waste_id)
	sim.advance_to(sim.state.tick + 5)
	var unvisited := sim.submit({"type": &"fast_travel", "payload": {"id": 2}})
	_check("空舱仍不允许快移到未访地", unvisited.code == &"level_locked" and sim.state.level_id == 1)

	sim.state.add_cargo("scrap_metal", 1)
	var crossed := _drive_test_edge(sim, 2)
	var prior := sim.snapshot()
	var refused := sim.submit({"type": &"fast_travel", "payload": {"id": 1}})
	_check("带货能驾驶过界，却不能快移或改写状态", crossed and sim.state.cargo.get("scrap_metal", 0) >= 1
			and refused.code == &"cargo_not_empty" and sim.snapshot() == prior)

	# 站点旁夹具；真实卸载后才能快移至已经来过的地点。
	var facility: Dictionary = sim.state.facilities.values()[0]
	sim.state.robot.pos = facility.pos
	var unload := sim.submit({"type": &"unload_cargo", "payload": {"facility_id": facility.id}})
	var returned := sim.submit({"type": &"fast_travel", "payload": {"id": 1}})
	_check("卸空后成功快移回已访地", unload.ok and sim.state.cargo.is_empty()
			and returned.ok and not returned.events.is_empty() and returned.events[0].type == &"fast_traveled"
			and sim.state.level_id == 1)


# ---------------------------------------------------------------- 多机协作

func _test_devices_do_not_clump() -> void:
	var sim := _make_level_sim(0)
	sim.state.robot["pos"] = Vector2(7.5, 27.4)
	sim.state.add_materials({"metal": 200, "plastic": 200, "organic": 200})
	for i in range(5):
		sim.submit({"type": &"craft_device", "payload": {}})
	_check("造出 5 台清扫机", sim.state.devices.size() == 5)

	var observed := false
	var valid := true
	var collected := 0
	for i in range(120):
		var events := sim.advance_to(sim.state.tick + 30)
		for e in events:
			if e.type == &"device_collected":
				collected += 1
		var owners := {}
		for d in sim.state.devices.values():
			if d.target_id == "":
				continue
			valid = valid and not owners.has(d.target_id) and sim.state.has_waste(d.target_id)
			owners[d.target_id] = d.id
		observed = observed or owners.size() >= 2
		valid = valid and owners == sim._reserved
	_check("多机实际有预约且目标与归属双向一致", observed and valid)

	# 打转的话一分钟也就能捡几件；正常工作应该远高于这个数
	_check("五台机器能持续推进", collected >= 12)
	print("    5 台机器 2 分钟采集 %d 件，场上剩 %d 件" %
		[collected, sim.state.wastes.size()])


# ---------------------------------------------------------------- 新增益

func _test_capacity_buff_and_damage() -> void:
	var sim := _make_level_sim(0)
	sim.state.robot["pos"] = Vector2(7.5, 27.4)

	# 临时扩容：拾取后容量变大，卸货后消失
	var base_cap := sim.state.capacity_effective()
	sim.state.apply_buff("capacity")
	sim.state.temp_capacity += 8
	_check("扩容后容量 +8", sim.state.capacity_effective() == base_cap + 8)

	sim.state.add_cargo("crushed_can", 2)
	sim.submit({"type": &"unload_cargo", "payload": {"facility_id": "facility_starter"}})
	_check("卸货后临时容量清除", sim.state.temp_capacity == 0)
	_check("容量回到基础值", sim.state.capacity_effective() == base_cap)

	# 腐蚀掉血
	var hp_before := sim.state.hp
	sim.state.apply_buff("corrode")
	sim._apply_buff_effect("corrode")
	_check("腐蚀扣血", sim.state.hp == hp_before - 25)

	# 打到 0 会被强制送回处理场，并恢复四成血量
	sim.state.hp = 10
	sim.state.robot["pos"] = Vector2(40.0, 45.0)
	sim._apply_buff_effect("corrode")
	var facility: Dictionary = sim.state.get_facility("facility_starter")
	_check("血量归零后被送回处理场",
		sim.state.robot["pos"].distance_to(facility["pos"]) < 3.0)
	_check("强制返航后回血到四成",
		sim.state.hp == int(float(sim.state.hp_max) * 0.4))


# ---------------------------------------------------------------- 跨区推进

func _test_advance_into_generated_region() -> void:
	var list := ConfigLoader.load_level_list()
	_check("区域列表至少 4 块", list.size() >= 4)

	var sim := _make_level_sim(2)
	for waste_id in sim.state.wastes.keys():
		while sim.state.has_waste(waste_id):
			sim.state.take_one_waste(waste_id)
	sim.state.cargo.clear()
	sim.advance_to(sim.state.tick + 5)
	_check("第三块清空有反馈但第四块仍未访", sim.is_gate_active() and not sim.query({"kind": &"visited"}).has(4))

	var route := sim.query({"kind": &"directions", "id": 4})
	_check("有真实陆地接边路线", route.get("hops", []) == [4] and not route.get("path", []).is_empty())
	var crossed := _drive_test_edge(sim, 4)
	_check("实际驶入第 4 块地", crossed and sim.state.level_id == 4)
	_check("第 4 块是生成区域", sim.state.map_id.begins_with("gen_"))
	_check("生成区域有垃圾", sim.state.wastes.size() > 0)
	var loaded := sim.session_land_view()
	_check("实际进入后生成区域地形非空", loaded.get("level_id") == 4
			and sim.state.water.surface_line(2).length() == sim.map.width)
	print("    第 4 块：%s，%d 件垃圾，地图 %dx%d" % [
		sim.state.level_name, sim.state.wastes.size(), sim.map.width, sim.map.height])


## 水域多的地块：机器不能卡在水边不动
func _test_devices_cross_water() -> void:
	# 林间深处：水道把地图切开，专门用来验证寻路与卡死检测
	var index := -1
	var list := ConfigLoader.load_level_list()
	for i in range(list.size()):
		if str(list[i].get("name", "")) == "林间深处":
			index = i
			break
	if index < 0:
		_check("找到林间深处", false)
		return
	_check("找到林间深处", true)

	var sim := _make_level_sim(index)
	sim.state.robot["pos"] = Vector2(7.5, 27.4)
	sim.state.add_materials({"metal": 300, "plastic": 300, "organic": 300})
	for i in range(4):
		sim.submit({"type": &"craft_device", "payload": {}})
	var before := sim.state.wastes.size()

	var collected := 0
	for i in range(160):
		var events := sim.advance_to(sim.state.tick + 30)
		for e in events:
			if e["type"] == &"device_collected":
				collected += 1

	_check("水域地形上机器仍能推进", collected >= 10)
	print("    林间深处：4 台机器 160 秒采集 %d 件，场上 %d→%d" %
		[collected, before, sim.state.wastes.size()])


## 隔水也要能回家交货：机器采集后必须把货送回处理场
func _test_devices_deliver_home() -> void:
	var index := -1
	var list := ConfigLoader.load_level_list()
	for i in range(list.size()):
		if str(list[i].get("name", "")) == "林间深处":
			index = i
			break
	if index < 0:
		_check("找到林间深处（交货测试）", false)
		return

	var sim := _make_level_sim(index)
	sim.state.robot["pos"] = Vector2(7.5, 27.4)
	sim.state.add_materials({"metal": 200, "plastic": 200, "organic": 200})
	for i in range(3):
		sim.submit({"type": &"craft_device", "payload": {}})

	var before := float(sim.state.material_count("metal") + sim.state.material_count("plastic")
		+ sim.state.material_count("organic"))
	var deposits := 0
	for i in range(120):
		var events := sim.advance_to(sim.state.tick + 30)
		for e in events:
			if e["type"] == &"device_deposit":
				deposits += 1
	_collect_batch(sim)
	var after := float(sim.state.material_count("metal") + sim.state.material_count("plastic")
		+ sim.state.material_count("organic"))

	_check("机器能回家交货", deposits >= 3)
	_check("材料总量确实增加", after > before)
	print("    交货 %d 次，材料总量 %.0f → %.0f" % [deposits, before, after])


# ---------------------------------------------------------------- 工具

## 只布置起步位置；不手写目的地、到访表或接缝事件。
func _drive_test_edge(sim: Simulation, target: int) -> bool:
	var source := sim.state.level_id
	for edge in sim.state.water.roads:
		if edge.target != target:
			continue
		var normal := Vector2(edge.dir)
		for i in range(1, edge.kind.length() - 1):
			if edge.kind[i] != "L":
				continue
			var at: Vector2 = edge.center
			if normal.x != 0.0:
				at.y = i + 0.5
			else:
				at.x = i + 0.5
			if not sim.state.water.can_stand(sim.map, at, sim.state.robot.radius):
				continue
			sim.state.robot.pos = at
			if not sim.submit({"type": &"set_move_input", "payload": {"direction": normal}}).ok:
				return false
			for step in range(12):
				for event in sim.advance_to(sim.state.tick + 1):
					if event.type == &"road_crossed" and event.payload.from == source and event.payload.level_id == target:
						sim.submit({"type": &"set_move_input", "payload": {"direction": Vector2.ZERO}})
						return sim.state.level_id == target
	return false


func _make_sim() -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_test_map())
	return sim


func _make_level_sim(level_index: int) -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(level_index))
	return sim


func _check(label: String, ok: bool) -> void:
	if ok:
		_passed += 1
		print("  [PASS] ", label)
	else:
		_failed += 1
		print("  [FAIL] ", label)


func _collect_batch(sim: Simulation) -> void:
	sim.advance_to(sim.state.tick + Simulation.Recycling.DURATION)
	sim.submit({"type": &"collect_output", "payload": {"facility_id": "facility_starter"}})
