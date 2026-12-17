extends "res://tests/test_fleet_field.gd"

## 04.3 · 预置许可、建站资金和机舱货物。专线、调度、回访和存档走正式入口。
const NETWORK_EXPECTED := 49


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_remote_control()
	_loaded_regions()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == NETWORK_EXPECTED else 1)


func _rows(sim: Simulation) -> Array:
	return sim.query({"kind": "industry", "station_network": true}).station_network


func _control(sim: Simulation, q: Dictionary) -> Dictionary:
	return sim.submit({"type": "station_dispatch", "payload": q})


func _remote_control() -> void:
	var sim := _setup_station()
	var device := _en_route(sim)
	device.stationed = true
	var local: Dictionary = _rows(sim)[0].toggle
	if not _check("驻留机送站时换到二区", _move(sim, 2)):
		return
	var row: Dictionary = _rows(sim)[0]
	_check("只列已建站，远区送站、驻留和站内货物分开计", _rows(sim).size() == 1 and row.id == 1
		and row.stationed == 1 and row.inbound == 1 and row.used == 0 and row.packet == 0)
	_check("常规工坊不构造站网", not sim.query({"kind":"industry"}).has("station_network"))
	var snapshot := sim.snapshot()
	var q: Dictionary = row.toggle
	for fake in [local, q.merged({"level_id": 2}, true), q.merged({"action": "remove"}, true),
			q.merged({"source": 1}, true), q.merged({"action": "unload"}, true), q.merged({"price": 0})]:
		_check("跨区旧票、改址和越权命令不改变世界", not _control(sim, fake).ok and sim.snapshot() == snapshot)
	row.toggle.action = "resume"
	_check("篡改视图不影响实际开关", _rows(sim)[0].toggle.action == "pause")
	q = _rows(sim)[0].toggle
	var result := _control(sim, q)
	_check("异区停发回执标明目标，重复点击无效", result.ok and result.events.size() == 1
		and result.events[0].payload.level_id == 1 and not _control(sim, q).ok)
	var after := sim.snapshot()
	var saved: Dictionary = after.regions["1"].residents[0]
	_check("只撤销目标站路径，四件货仍在机舱", not _rows(sim)[0].enabled and _rows(sim)[0].inbound == 0
		and saved.cargo_used == 4 and saved.task.target == "@home" and saved.task.steps.is_empty())
	var resume: Dictionary = _rows(sim)[0].toggle
	var fork := Simulation.new()
	if not _check("异区暂停后立即 JSON 重开", fork.restore(JSON.parse_string(JSON.stringify(after, "", true, true))).ok):
		return
	_check("重新载入须重取操作票", not _control(fork, resume).ok and not _rows(fork)[0].enabled)
	var events := _deposits(fork.advance_to(400))
	_check("停发期间原机改交普通场", events.size() == 1 and events[0].payload.level_id == 1
		and events[0].payload.facility_id == "facility_starter")
	_check("恢复后回访目标区，现场与总览一致", _control(fork, _rows(fork)[0].toggle).ok
		and _move(fork, 1) and _station(fork).enabled)
	var panel: Dictionary = _station(fork)
	_check("本地总览操作同时让原面板旧票失效", _control(fork, _rows(fork)[0].toggle).ok
		and not _submit_station(fork, panel.toggle_quote) and not _station(fork).enabled)


## 20 区压力夹具只预置历史快移许可。由真实档槽解码激活，未跳过到访。
func _new_network_world() -> Simulation:
	SaveManager.use_test_directory()
	var fresh := SaveManager.start_slot(1, "new", SEED)
	if not fresh.ok:
		return null
	var prior := _legacy_profile(fresh.simulation.snapshot(), 41)
	prior.unlocked_level = 20
	prior.last_wall_time = START
	if not _write(SaveManager.SAVE, prior):
		return null
	var loaded := SaveManager.start_slot(1, "continue")
	var sim: Simulation = loaded.get("simulation")
	if not loaded.ok or not SaveManager.owns_active_session(sim) \
			or sim.query({"kind": &"visited"}) != {1: true} \
			or sim.query({"kind": &"waypoints"}).size() != 20:
		return null
	return sim


func _fill_region(sim: Simulation, level: int) -> bool:
	if level != 1 and not _move(sim, level):
		return false
	var w := sim.state
	var offer := _build(sim, _at(sim))
	if offer.is_empty() or not _submit_station(sim, offer):
		return false
	if level % 2 == 1 and not _fill_main(sim, sim._first_facility().input_limit):
		return false
	w.robot.pos = offer.port
	for i in 2:
		w.add_cargo("crushed_can", 12)
		if not _submit_station(sim, _station(sim).unload_quote):
			return false
	w.robot.pos = sim._first_facility().pos
	for i in 17:
		var d := _load_bot(sim, "dev_%02d_%02d" % [level, i], offer.port)
		d.stationed = true
	return true


func _loaded_regions() -> void:
	var sim := _new_network_world()
	if sim == null:
		_check("隔离 v41 档成功恢复完整许可和唯一到访", false)
		return
	sim.state.industry.coins = 10000
	for level in range(1, 21):
		if not _check("%02d 区实建站，暂存 24 格，17 台驻留满舱" % level, _fill_region(sim, level)):
			return
	var rows := _rows(sim)
	_check("20 区有序且互不覆盖", rows.size() == 20 and rows[0].id == 1 and rows.back().id == 20
		and rows.all(func(r): return r.used == 24 and r.stationed == 17))
	var stale: Dictionary = rows[0].toggle
	var dispatch_tick := sim.state.tick + 1
	sim.advance_to(dispatch_tick)
	_check("首步全部发车，每区仍有十八格", _rows(sim).all(func(r): return r.used == 18 and r.packet == 6))
	_check("发车后的旧票无效", not _control(sim, stale).ok)
	var ok := true
	for row in _rows(sim):
		if row.id % 2 == 0:
			ok = ok and _control(sim, row.toggle).ok
	_check("暂停十区，未波及其余站点", ok and _rows(sim).all(func(r): return r.enabled == (r.id % 2 == 1) and r.packet == 6))
	var snap := sim.snapshot()
	var fork := Simulation.new()
	if not _check("340 台设备与 20 包在途可重开", fork.restore(JSON.parse_string(JSON.stringify(snap, "", true, true))).ok):
		return
	var target := dispatch_tick + 30 * Simulation.STEPS_PER_SECOND
	var events := sim.advance_to(target)
	var replay := fork.advance_to(target)
	_check("30 秒满载重放事件、在途与各区库存一致", sim.state.tick == target and fork.state.tick == target and events == replay
		and sim.snapshot().regions == fork.snapshot().regions and sim.snapshot().field_stations == fork.snapshot().field_stations
		and sim.snapshot().devices == fork.snapshot().devices)
	var packets := {}
	for e in events:
		if e.type == &"field_station_delivery":
			var id: int = e.payload.level_id
			packets[id] = int(packets.get(id, 0)) + 1
	ok = true
	for row in _rows(sim):
		if row.id % 2 == 0:
			ok = ok and row.used == 18 and int(packets.get(row.id, 0)) + int(row.packet > 0) == 1
	_check("停发十区仅允许末班车送达或等待，不再扣站内存货", ok)
	_check("主场堵塞只保留整包", _rows(sim).any(func(r): return r.blocked and r.packet == 6))
	var station_stock := 0
	for row in _rows(sim):
		station_stock += row.used + row.packet
	var delivered := 0
	var received := 0
	for e in events:
		if e.type == &"field_station_delivery":
			delivered += int(e.payload.items.crushed_can)
		if e.type == &"device_deposit" and e.payload.facility_id.begins_with("field_station_"):
			for item in e.payload.moved:
				received += item.quantity
	_check("全站库存与在途等于初始 480 件加实收减实发", station_stock == 480 + received - delivered)
	_check("堵塞时全部可保存并重载", Simulation.new().restore(sim.snapshot()).ok)
