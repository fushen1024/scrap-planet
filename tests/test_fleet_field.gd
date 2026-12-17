extends "res://tests/test_field_station_journey.gd"

## 03.2 / 04.3。用固定种子建站，货物只预置在机舱，验证真实返航和结算。
func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_near()
	_race()
	_detour()
	_sweep_station()
	_away()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _setup_station() -> Simulation:
	var sim := _new_world()
	sim.state.industry.coins = 100
	sim.state.robot.pos = sim._first_facility().pos
	var q := _build(sim, Vector2(12.5, 31.5))
	_check("首岸真实选址", not q.is_empty() and _submit_station(sim, q))
	return sim


func _load_bot(sim: Simulation, id: String, pos: Vector2) -> Dictionary:
	var w := sim.state
	w.add_device(id, pos, 4)
	var d := w.get_device(id)
	for i in 4:
		w.device_add_cargo(d, "crushed_can", 1)
	d.mode = "return"
	d.paused = true
	return d


func _deposits(events: Array) -> Array:
	return events.filter(func(e): return e.type == &"device_deposit")


func _near() -> void:
	var sim := _setup_station()
	var row := _station(sim)
	var old := _legacy_profile(sim.snapshot(), 34)
	var clone := Simulation.new()
	_check("旧版已建站存档可载入", clone.restore(old).ok and clone.snapshot().field_stations == old.field_stations)
	var d := _load_bot(sim, "dev_1", row.port)
	var other := _load_bot(sim, "dev_2", sim._first_facility().pos)
	var events := _deposits(sim.advance_to(1))
	_check("站口与主场同时卸货", events.size() == 2 and d.cargo_used == 0 and other.cargo_used == 0)
	_check("事件各自指向实际收货方", events.size() == 2 and events[0].payload.facility_id == row.toggle_quote.facility_id
		and events[1].payload.facility_id == sim._first_facility().id)
	_check("专线当步装货且不重复记账", _station(sim).count == 4 and _station(sim).used == 0 and sim.state.materials.is_empty())
	_check("机队交货使空站旧报价失效", not _submit_station(sim, row.remove_quote))
	var arrival := sim.advance_to(1 + row.ticks)
	_check("到站仅一批四件", arrival.filter(func(e): return e.type == &"field_station_delivery" and e.payload.items == {"crushed_can": 4}).size() == 1)
	_check("清空后旧拆站报价仍无效", not _submit_station(sim, row.remove_quote))


func _race() -> void:
	var sim := _setup_station()
	var w := sim.state
	var port: Vector2 = _station(sim).port
	w.robot.pos = port
	for n in [12, 10]:
		w.add_cargo("crushed_can", n)
		_check("玩家交货", _submit_station(sim, _station(sim).unload_quote))
	var b := _load_bot(sim, "dev_b", port)
	var a := _load_bot(sim, "dev_a", port)
	var events := _deposits(sim.advance_to(1))
	_check("两机争最后两格按编号整件交接", events.size() == 1 and events[0].payload.device_id == a.id
		and a.cargo_used == 2 and b.cargo_used == 4 and _station(sim).used == 18 and _station(sim).count == 6)
	_check("满仓后另一台改回普通场", b.path_target == "@home")
	_check("停发保留在途", _submit_station(sim, _station(sim).toggle_quote))
	var rest := _deposits(sim.advance_to(400))
	_check("余货均回主场且无重复", a.cargo_used == 0 and b.cargo_used == 0 and rest.size() == 2
		and rest.all(func(e): return e.payload.facility_id == sim._first_facility().id) and _station(sim).used == 18)


func _en_route(sim: Simulation) -> Dictionary:
	var row := _station(sim)
	var pos: Vector2 = row.path[3]
	var d := _load_bot(sim, "dev_1", pos)
	sim.advance_to(1)
	_check("在途清扫机选择较短线路", d.path_target == "@field" and d.path.size() >= 2)
	return d


func _detour() -> void:
	var sim := _setup_station()
	var d := _en_route(sim)
	var snap := sim.snapshot()
	var fork := Simulation.new()
	_check("运动中读档保留剩余路径", fork.restore(JSON.parse_string(JSON.stringify(snap, "", true, true))).ok
		and fork.snapshot().devices == snap.devices)
	_check("v34 不接收新任务", _reject(snap.merged({"schema_version": 34}, true)))
	_check("孤立站点任务拒绝", _reject(_without_station(snap)))
	var stopped := snap.duplicate(true)
	stopped.field_stations.sites["1"].enabled = false
	_check("停运站不得保留送站路径", _reject(stopped))
	_check("机队视图区分送站与普通返航", sim.query({"kind": "industry"}).fleet[0].to_field)
	var bad := snap.duplicate(true)
	bad.devices[0].task.steps.pop_back()
	_check("截断路径不能伪造站口", _reject(bad))
	_check("暂停后立即保存也能重开", _submit_station(sim, _station(sim).toggle_quote)
		and Simulation.new().restore(sim.snapshot()).ok)
	var home := _deposits(sim.advance_to(400))
	_check("途中停发改道，普通场收到四件", home.size() == 1 and d.cargo_used == 0
		and home[0].payload.facility_id == sim._first_facility().id and _station(sim).count == 0)
	_check("拆站不丢机舱货物", _submit_station(fork, _station(fork).remove_quote)
		and fork.state.devices.dev_1.cargo_used == 4 and Simulation.new().restore(fork.snapshot()).ok)
	_check("拆站后不再向旧址交货", _deposits(fork.advance_to(400)) == home)


func _without_station(data: Dictionary) -> Dictionary:
	var copy := data.duplicate(true)
	copy.erase("field_stations")
	return copy


func _sweep_station() -> void:
	var sim := _setup_station()
	var w := sim.state
	var port: Vector2 = _station(sim).port
	w.add_materials(sim.current_craft_cost(Simulation.RECIPE_SWEEPER))
	_check("正常制造清扫机", sim.submit({"type": "craft_device", "payload": {"position": port}}).ok)
	if w.devices.is_empty():
		return
	var d: Dictionary = w.devices.values()[0]
	_check("围绕站口划区", sim.submit({"type": "device", "payload": {"id": d.id, "action": "zone", "position": port}}).ok)
	var events := sim.advance_to(2100)
	var collected := events.filter(func(e): return e.type == &"device_collected")
	var drops := _deposits(events)
	_check("无预装货也能采集并送站", not collected.is_empty()
		and drops.any(func(e): return e.payload.facility_id == "field_station_01_01"))
	var count := 0
	for e in drops:
		for row in e.payload.moved:
			count += row.quantity
	for n in d.cargo.values():
		count += n
	_check("所有采集件只在交接事件或机舱计一次", count == collected.size() and count > 0)
	_check("自动清运后可重开", Simulation.new().restore(sim.snapshot()).ok)


func _away() -> void:
	var sim := _setup_station()
	var d := _en_route(sim)
	_check("驻留后离区", sim.submit({"type": "device", "payload": {"id": d.id, "action": "station"}}).ok and _move(sim, 2))
	var snap := sim.snapshot()
	_check("移除远区站点也不能留下在途任务", _reject(_without_station(snap)))
	var fork := Simulation.new()
	if not _check("远区途中重开", fork.restore(snap).ok and SaveManager.save(sim)):
		return
	var events := fork.advance_to(301)
	var deposits := _deposits(events)
	_check("远区驻留机走所属区专线", deposits.size() == 1 and deposits[0].payload.level_id == 1
		and deposits[0].payload.facility_id == "field_station_01_01" and events.any(func(e): return e.type == &"field_station_delivery"))
	var cold := _cold(10)
	var expected := fork.snapshot()
	_check("离线十秒与在线 300 步驻留机、主场和集运站一致", cold.phase == &"done"
		and cold.simulation.snapshot().regions["1"] == expected.regions["1"]
		and cold.simulation.snapshot().field_stations == expected.field_stations)
	_check("同刻重开不重复发货", _cold(10).report.is_empty())
