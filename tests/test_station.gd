extends SceneTree

## 在正式地形上做跨区收集、重启、重复回访和材料核对。
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	_ownership()
	_sweep()
	_waiting()
	_solo_and_freeze()
	_multi()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


## 合成历史快移权，由正式读端分开恢复许可与实际到访。
func _legacy(data: Dictionary, version := 41) -> Dictionary:
	data.schema_version = version
	data.unlocked_level = 3
	data.erase("visited")
	data.erase("waypoints")
	data.water.erase("diving")
	return data


func _new(count: int) -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	if not sim.restore(_legacy(sim.snapshot())).ok:
		push_error("驻留旧档夹具未能恢复")
		return sim
	sim.state.robot.pos = sim._first_facility().pos
	for i in count:
		sim.state.add_device("dev_%d" % i, sim.state.robot.pos, 4)
	return sim


func _travel(sim: Simulation, id: int) -> bool:
	var result := sim.load_level(ConfigLoader.load_level_config(id - 1))
	sim.state.robot.pos = sim._first_facility().pos
	return result.ok


func _order_device(sim: Simulation, index: int, action := "station") -> bool:
	return sim.submit({"type": "device", "payload": {"id": "dev_%d" % index, "action": action}}).ok


func _view(sim: Simulation) -> Dictionary:
	return sim.query({"kind": "industry"})


func _ownership() -> void:
	var sim := _new(2)
	var legacy := _legacy(sim.snapshot(), 9)
	for d in legacy.devices:
		d.erase("stationed")
	var clone := Simulation.new()
	_check("v9 设备默认随行", clone.restore(legacy).ok and _view(clone).fleet.all(func(d): return not d.stationed))
	var price := sim.current_craft_cost(Simulation.RECIPE_SWEEPER)
	_check("不存在的清扫机无法驻留", not _order_device(sim, 40))
	sim.advance_to(1)
	var target: String = sim.state.devices.dev_0.target_id
	_check("变更驻留不丢当前预约", _order_device(sim, 0) and not target.is_empty() and sim.state.devices.dev_0.target_id == target)
	var home := _view(sim)
	_check("仅列已造访区域", home.current_region == 1 and home.outposts.size() == 1 and home.outposts[0].stationed == 1)
	_check("本区驻留不重复入档", not sim.snapshot().has("residents") and clone.restore(sim.snapshot()).ok and clone.state.devices.dev_0.stationed)
	_check("仅随行机过区", _travel(sim, 2) and sim.state.devices.keys() == ["dev_1"])
	var snap := sim.snapshot()
	_check("驻留只保存在来源区", snap.devices.size() == 1 and snap.regions["1"].residents.size() == 1 and snap.regions["1"].residents[0].id == "dev_0")
	_check("远程设备不能按本地设备操作", not _order_device(sim, 0))
	_check("远区设备计入制造费用", sim.current_craft_cost(Simulation.RECIPE_SWEEPER) == price)
	_check("读档重建远区编号", clone.restore(snap).ok and clone.current_craft_cost(Simulation.RECIPE_SWEEPER) == price)
	clone.state.add_materials(price)
	_check("制造不会复用驻留编号", clone.submit({"type": "craft_device"}).ok and clone.state.devices.has("dev_2"))
	_check("回访合并随行和驻留", _travel(clone, 1) and clone.state.devices.size() == 3 and clone.state.devices.dev_0.stationed)
	_check("取消驻留可再次随行", _order_device(clone, 0) and _travel(clone, 2) and clone.state.devices.size() == 3)
	var bad := snap.duplicate(true)
	bad.regions["1"].residents[0].id = "dev_1"
	var before := clone.snapshot()
	_check("全局同名设备读档失败且不改现有进度", not clone.restore(bad).ok and before == clone.snapshot())
	bad = snap.duplicate(true)
	bad.regions["1"].residents[0].stationed = false
	_check("远区不能留下随行机", not clone.restore(bad).ok)
	_check("切换整个存档清除编号索引", clone.restore(legacy).ok and clone.current_craft_cost(Simulation.RECIPE_SWEEPER) == price)


func _sweep() -> void:
	var sim := _new(4)
	for i in 4:
		_order_device(sim, i)
	var expected := {}
	for w in sim.state.wastes.values():
		var yields: Dictionary = sim.state.item_materials[w.item_id]
		for key in yields:
			expected[key] = int(expected.get(key, 0)) + int(yields[key]) * int(w.remaining)
	sim.state.add_materials({"metal": 3, "plastic": 2})
	sim.state.industry.coins = 10
	_check("建立自动入库线路", sim.submit({"type": "depot", "payload": {"position": Vector2(4.5, 28.5)}}).ok
		and sim.submit({"type": "connect_depot", "payload": sim.query({"kind": "route", "index": 0})}).ok)
	_check("离开后由驻留机群作业", _travel(sim, 2) and sim.state.devices.is_empty() and _view(sim).remote == ["1"])
	var events := []
	for i in 60:
		events.append_array(sim.advance_to(sim.state.tick + 30))
		if _view(sim).outposts[0].remaining < 36:
			break
	var info := _view(sim)
	_check("远区摘要实时更新", info.current_region == 2 and info.outposts.size() == 2 and info.outposts[0].remaining < 36 and info.outposts[0].stationed == 4)
	info.outposts[0].stationed = 0
	_check("工坊摘要与权威状态隔离", _view(sim).outposts[0].stationed == 4)
	# load_into 是同代只读观察者，正式继续槽位才获得手动快移许可。
	var observer := Simulation.new()
	var readable := SaveManager.save(sim) and SaveManager.load_into(observer)
	var observed := observer.snapshot() if readable else {}
	var denied: bool = readable and not observer.load_level(ConfigLoader.load_level_config(0)).ok \
		and observer.snapshot() == observed
	var reopened := SaveManager.start_slot(1, "continue") if denied else {}
	var active: bool = reopened.get("ok", false)
	var clone: Simulation = reopened.get("simulation")
	_check("远区清扫中途写盘恢复，观察者不能冒用快移权限", active
		and _view(clone).outposts == _view(sim).outposts and observed == clone.snapshot())
	if not active:
		return
	for i in 300:
		events.append_array(clone.advance_to(clone.state.tick + 60))
		if clone._remote.order.is_empty():
			break
	var ids := {}
	var valid := true
	var deposits := 0
	for event in events:
		if event.type in [&"device_collected", &"device_deposit", &"freight_arrived", &"batch_completed"]:
			valid = valid and event.payload.get("level_id") == 1
		if event.type == &"device_collected":
			ids[event.payload.waste_id] = true
		if event.type == &"device_deposit":
			deposits += 1
	_check("远区收集和交料事件带区号", valid and deposits > 0 and ids.size() == 36)
	_check("远区入库与应产一致", clone.state.materials == expected)
	_check("任务结束冻结远区", _view(clone).remote.is_empty() and _view(clone).outposts[0].remaining == 0)
	_check("回到清空区域立即开闸", _travel(clone, 1) and clone.is_gate_active() and clone.state.devices.size() == 4)
	_check("反复回访不重复入库", _travel(clone, 2) and _travel(clone, 1) and clone.state.materials == expected and clone.state.devices.size() == 4)


func _waiting() -> void:
	var sim := _new(1)
	_order_device(sim, 0)
	_order_device(sim, 0, "pause")
	sim.state.device_add_cargo(sim.state.devices.dev_0, "crushed_can", 1)
	_travel(sim, 2)
	sim.advance_to(100)
	var info := _view(sim)
	_check("暂停机送回余货后待命", info.remote.is_empty() and info.outposts[0].remaining == 36)
	_check("未接线时本区保留出料", _travel(sim, 1) and sim._first_facility().output == {"metal": 1} and sim.state.devices.dev_0.cargo_used == 0)
	var base := sim._first_facility()
	base.output = {"metal": 36}
	base.input = {"crushed_can": base.input_limit}
	sim.state.device_add_cargo(sim.state.devices.dev_0, "crushed_can", 1)
	_travel(sim, 2)
	sim.advance_to(200)
	_check("仓满提示并保留设备货物", _view(sim).outposts[0].blocked and sim.snapshot().regions["1"].residents[0].cargo_used == 1)
	_check("满仓回访后可收料", _travel(sim, 1) and sim.submit({"type": "collect_output", "payload": {"facility_id": "facility_starter"}}).ok)
	sim.advance_to(280)
	_check("解除堵塞后补交一次", sim.state.devices.dev_0.cargo_used == 0 and sim.state.material_count("metal") == 36)


func _multi() -> void:
	var sim := _new(3)
	_order_device(sim, 0)
	_travel(sim, 2)
	_order_device(sim, 1)
	_travel(sim, 3)
	var cards: Array = _view(sim).outposts
	_check("多区域按编号排列", cards.map(func(row): return row.id) == [1, 2, 3] and cards.map(func(row): return row.stationed) == [1, 1, 0])
	sim.advance_to(1800)
	var clone := Simulation.new()
	_check("两区并行清扫可重载", clone.restore(sim.snapshot()).ok and clone.state.devices.keys() == ["dev_2"])
	_check("回访第二区仅恢复当地设备", _travel(clone, 2) and clone.state.devices.has("dev_1") and not clone.state.devices.has("dev_0"))
	_check("回访第一区不串区", _travel(clone, 1) and clone.state.devices.has("dev_0") and not clone.state.devices.has("dev_1"))


func _solo_and_freeze() -> void:
	var sim := _new(1)
	_order_device(sim, 0)
	_travel(sim, 2)
	for cycle in 600:
		sim.advance_to(sim.state.tick + 60)
		if sim._remote.order.is_empty():
			break
	var info := _view(sim)
	_check("单机每次交料后继续出发直到收齐", info.outposts[0].remaining == 0 and info.remote.is_empty())
	_check("未接物流的驻留场加工至堵塞后停止", info.outposts[0].blocked and _travel(sim, 1) and sim.is_gate_active())
	var ordinary := _new(0)
	_travel(ordinary, 2)
	_check("仅能唤醒已访问区", not ordinary._remote.ensure("3", ordinary._regions)
		and ordinary._remote.ensure("1", ordinary._regions))
	var base: WorldState = ordinary._remote.running["1"]
	var f: Dictionary = base.facilities.facility_starter
	f.input = {"crushed_can": 2}
	ordinary._remote.step(ordinary.state, ordinary._regions, [], ["1"])
	_check("接货区作为端点时推进加工", f.job.remaining == 59)
	ordinary.advance_to(100)
	var snap := ordinary.snapshot()
	var clone := Simulation.new()
	_check("撤销端点后无驻留无接线场立即冻结", ordinary._remote.order.is_empty()
		and snap.regions["1"].facilities[0].job.remaining == 59 and clone.restore(snap).ok)
	clone.advance_to(300)
	_check("冻结后读档与持续运行状态相同", snap.regions["1"] == clone.snapshot().regions["1"])

	# 35/36 也可能放不下下一批产物，冻结后不能仅凭库存总数推断状态。
	f = ordinary._regions["1"].facilities[0]
	f.job = {}
	f.output = {"metal": 35}
	f.waiting_space = true
	var constrained := ordinary.snapshot()
	_check("冻结区重启保留下一批放不下的提示", clone.restore(constrained).ok and _view(clone).outposts[0].blocked)
