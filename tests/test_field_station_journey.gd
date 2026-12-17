extends "res://tests/test_auxiliary_storage.gd"

## Y / 03.3、04.3。只在测试槽预置资金、货物与第二区许可。
## 选址、计价、装卸、加工、换区和离线入账均经正式接口。
const Construction := preload("res://core/base_construction.gd")


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_journey()
	_backpressure()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _station(sim: Simulation) -> Dictionary:
	return sim.query({"kind": "field_station"})


func _build(sim: Simulation, point: Vector2) -> Dictionary:
	return sim.query({"kind": "field_station_quote", "request": {"action": "build", "position": point}})


func _submit_station(sim: Simulation, q: Dictionary) -> bool:
	return sim.submit({"type": "field_station", "payload": q}).ok


func _new_world() -> Simulation:
	SaveManager.use_test_directory()
	var fresh := SaveManager.start_slot(1, "new", SEED)
	if not fresh.ok:
		return null
	var saved := _legacy_profile(fresh.simulation.snapshot(), 41)
	saved.unlocked_level = 2
	saved.last_wall_time = START
	if not _write(SaveManager.SAVE, saved):
		return null
	var continued := SaveManager.start_slot(1, "continue")
	return continued.get("simulation") if continued.ok and SaveManager.owns_active_session(continued.simulation) else null


func _legacy_profile(data: Dictionary, version: int) -> Dictionary:
	var raw := data.duplicate(true)
	raw.schema_version = version
	raw.erase("visited")
	raw.erase("waypoints")
	raw.water.erase("diving")
	return raw


func _journey() -> void:
	var sim := _new_world()
	var w := sim.state
	var main: Dictionary = w.facilities.values()[0]
	var old := _legacy_profile(sim.snapshot(), 33)
	var migrated := Simulation.new()
	_check("旧档读取后未免费建站", migrated.restore(old).ok and not _station(migrated).installed
		and not migrated.snapshot().has("field_stations"))
	var p := _at(sim)
	var q := _build(sim, p)
	if not _check("可预览合法地块，主场占地与非格心无报价", not q.is_empty() and _build(sim, main.pos).is_empty()
			and _build(sim, p + Vector2(0.25, 0)).is_empty()):
		return
	var cost: int = q.price
	var duration: int = q.ticks
	_check("从交接点到本区普通场，每格一币六步，另付二十币", q.path.front() == Sites.port(p)
		and q.path.back() == main.pos and q.cells == q.path.size() - 1
		and cost == 20 + q.cells and duration == 6 * q.cells and q.cells > 0)
	_check("资金不足不扣款不占地", not _submit_station(sim, q) and w.industry.coins == 0 and not _station(sim).installed)
	w.industry.coins = 500
	q = _build(sim, p)
	var before := sim.snapshot()
	_check("拒绝错价、篡改路径或夹带字段", not _submit_station(sim, q.merged({"price": 0}, true))
		and not _submit_station(sim, q.merged({"path": [Sites.port(p), main.pos]}, true))
		and not _submit_station(sim, q.merged({"free": true})) and sim.snapshot() == before)
	if not _check("同一报价只能落地一次，扣费后主场不能迁址", _submit_station(sim, q)
			and not _submit_station(sim, q) and w.industry.coins == 500 - cost and Construction._busy(w)):
		return
	var installed := _station(sim)
	_check("站址排斥精炼站、辅助台和第二座集运站", not Sites.validate(w, sim.map, p)
		and not Sites.validate_auxiliary(w, sim.map, p) and _build(sim, _at(sim)).is_empty())
	var stale: Dictionary = installed.remove_quote
	var picture: Dictionary = sim.query().field_station
	picture.path.clear()
	_check("地图视图和工坊查询不泄漏可写路径", sim.query().field_station.path == q.path
		and sim.query({"kind": "industry", "field_station": true}).field_station.path == q.path)
	w.add_cargo("tangled_net", 12)
	_check("远离交接点不能交货", not _station(sim).within_range and _station(sim).unload_quote.is_empty())
	w.robot.pos = Sites.port(p)
	var unload: Dictionary = _station(sim).unload_quote
	if not _check("十二件交入站内，双触不重复装货", _submit_station(sim, unload) and not _submit_station(sim, unload)
			and _station(sim).used == 12 and w.cargo.is_empty() and main.input.is_empty()):
		return
	_check("装货后不能用空站报价拆除", not stale.is_empty() and not _submit_station(sim, stale)
		and _station(sim).remove_quote.is_empty())
	w.robot.pos = main.pos + Vector2.DOWN
	sim.advance_to(1)
	var row := _station(sim)
	if not _check("首步只派六件，保留完整行程", row.used == 6 and row.count == 6 and row.remaining == duration):
		return
	var start := sim.snapshot()
	_corruption(start, duration)
	var fork := Simulation.new()
	if not _check("在途 JSON 重开，货物只在单一账本", fork.restore(JSON.parse_string(JSON.stringify(start, "", true, true))).ok
			and fork.snapshot().field_stations == start.field_stations):
		return
	_check("暂停仅禁止新包", _submit_station(fork, _station(fork).toggle_quote) and not _station(fork).enabled)
	fork.advance_to(duration)
	var dest: Dictionary = fork.state.facilities.values()[0]
	_check("抵达前一刻尚未入场", _station(fork).remaining == 1 and dest.input.is_empty())
	var delivery := fork.advance_to(duration + 1).filter(func(e): return e.type == &"field_station_delivery")
	_check("暂停期间按时交货，仅有一包入场", delivery.size() == 1 and dest.input == {"tangled_net": 6}
		and _station(fork).count == 0 and _station(fork).used == 6)
	_check("恢复后站内尾货可再次发运", _submit_station(fork, _station(fork).toggle_quote) and _station(fork).enabled)
	fork.advance_to(duration + 2)
	_check("仅余在途货也不能拆", _station(fork).used == 0 and _station(fork).count == 6
		and _station(fork).remove_quote.is_empty())
	_away_station(sim, cost)


func _corruption(start: Dictionary, ticks: int) -> void:
	_check("旧协议不接收新站", _reject(start.merged({"schema_version": 33}, true)))
	for change in [{"x": -1}, {"cells": 0}, {"enabled": 1}, {"built_tick": start.tick + 1},
			{"remaining": ticks + 1}, {"packet": {"wet_drum": 1}}, {"packet": {"tangled_net": 7}},
			{"input": {"tangled_net": 25}}, {"unknown": true}]:
		var bad := start.duplicate(true)
		bad.field_stations.sites["1"].merge(change, true)
		_check("坏站点拒绝且不覆盖原世界 %s" % str(change), _reject(bad))


func _away_station(sim: Simulation, cost: int) -> void:
	if not _check("二区独立未建，首区无机队仍保留在途", _move(sim, 2) and not _station(sim).installed
			and sim._remote.running.has("1") and SaveManager.save(sim)):
		return
	var away := sim.snapshot()
	var bad := away.duplicate(true)
	bad.regions["1"].field_stations = away.field_stations.duplicate(true)
	_check("区域快照不得夹带第二份站点", not away.regions["1"].has("field_stations") and _reject(bad))
	var online := Simulation.new()
	if not _check("异区重开恢复原站路线", online.restore(away).ok and online.snapshot().field_stations == away.field_stations):
		return
	var events := online.advance_to(1801)
	var expected := online.snapshot()
	_check("远区只交两包", events.filter(func(e): return e.type == &"field_station_delivery").size() == 2)
	var cold := _cold(60)
	if not _check("离线一分钟与在线一千八百步的运输、加工及库存相同", cold.phase == &"done"
			and cold.simulation.state.tick == 1801 and cold.simulation.snapshot().field_stations == expected.field_stations
			and cold.simulation.snapshot().regions["1"].facilities == expected.regions["1"].facilities
			and cold.simulation.snapshot().materials == expected.materials):
		return
	var again := _cold(60)
	if not _check("同刻重开不重复，回到首区仍只有二十四份待领", again.phase == &"done" and again.report.is_empty()
			and _move(again.simulation, 1) and again.simulation.state.facilities.values()[0].output == {"organic": 24}
			and again.simulation.state.materials.is_empty()):
		return
	var home: Simulation = again.simulation
	var remove: Dictionary = _station(home).remove_quote
	_check("空站可拆，不退款、不影响成品，主场可恢复迁址", _submit_station(home, remove)
		and not _submit_station(home, remove) and not _station(home).installed and not Construction._busy(home.state)
		and not home.snapshot().has("field_stations") and home.state.industry.coins == 500 - cost
		and home.state.facilities.values()[0].output == {"organic": 24})


func _fill_main(sim: Simulation, amount: int) -> bool:
	var w := sim.state
	var main: Dictionary = w.facilities.values()[0]
	w.robot.pos = main.pos + Vector2.DOWN
	while amount > 0:
		var n := mini(12, amount)
		w.add_cargo("tangled_net", n)
		if not sim.submit({"type": "unload_cargo", "payload": {"facility_id": main.id}}).ok or not w.cargo.is_empty():
			return false
		amount -= n
	return true


func _backpressure() -> void:
	var sim := _new_world()
	var w := sim.state
	var main: Dictionary = w.facilities.values()[0]
	var p := _at(sim)
	w.industry.coins = 500
	if not _check("压力场景先投十八件，让主场实际产满三十六份", _submit_station(sim, _build(sim, p)) and _fill_main(sim, 18)):
		return
	sim.advance_to(180)
	if not _check("主场仅留两格，不能接收整包", main.output == {"organic": 36} and _fill_main(sim, main.input_limit - 2)):
		return
	w.robot.pos = Sites.port(p)
	# 预置混装时同步海图来源，读档会核对水件数量与已打捞清单。
	w.water.equipment = WorldState.Water.DEEP
	for id in w.water.finds:
		if w.water.finds[id].item_id == "wet_drum":
			w.water.taken[id] = true
			w.add_cargo("wet_drum", 1)
			break
	_check("水域专属货不得进入陆地集运站", _station(sim).unload_quote.is_empty())
	w.add_cargo("tangled_net", 6)
	if not _check("混载只送普通件，整桶保留", _submit_station(sim, _station(sim).unload_quote)
			and w.cargo == {"wet_drum": 1} and _station(sim).used == 6):
		return
	w.robot.pos = main.pos + Vector2.DOWN
	sim.advance_to(181 + int(_station(sim).ticks))
	var row := _station(sim)
	if not _check("两格空位不拆六件包，堵塞时不丢货", row.blocked and row.remaining == 0 and row.count == 6
			and w.facility_input_used(main) == main.input_limit - 2):
		return
	var fork := Simulation.new()
	if not _check("待卸货重开仍保留整包", fork.restore(sim.snapshot()).ok and _station(fork).blocked):
		return
	var tick := fork.state.tick
	fork.advance_to(tick + 30)
	_check("堵塞等待未重复投放，现场领料释放产能", _station(fork).count == 6
		and fork.submit({"type": "collect_output", "payload": {"facility_id": main.id}}).ok)
	fork.advance_to(tick + 91)
	var after: Dictionary = fork.state.facilities.values()[0]
	_check("加工一批后货包完整补入，湿桶仍在原舱", _station(fork).count == 0 and _station(fork).used == 0
		and fork.state.facility_input_used(after) == main.input_limit - 2 and after.output == {"organic": 12}
		and fork.state.cargo == {"wet_drum": 1})
