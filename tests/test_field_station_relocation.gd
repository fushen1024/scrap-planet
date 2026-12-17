extends "res://tests/test_fleet_field.gd"

## AF。沿用 Y/Z 隔离测试槽、初始资金、起送位置和载货夹具，其他操作均经正式命令。
func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_contract()
	_cargo_lock()
	_fleet_and_away()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _destination(sim: Simulation) -> Vector2:
	var old: Vector2 = _station(sim).position
	for y in range(26, 39):
		for x in range(4, 20):
			var p := Vector2(x + 0.5, y + 0.5)
			if p.distance_to(old) > 5.0 and Sites.validate_field(sim.state, sim.map, p):
				return p
	return Vector2.INF


func _offer(sim: Simulation, point: Vector2) -> Dictionary:
	return sim.query({"kind": "field_station_quote", "request": {"action": "move", "position": point}})


func _denied(sim: Simulation, offer: Dictionary, reason := &"quote_changed") -> bool:
	var before := sim.snapshot()
	var result := sim.submit({"type": "field_station", "payload": offer})
	return not result.ok and result.code == reason and result.events.is_empty() \
		and result.data.is_empty() and sim.snapshot() == before


func _contract() -> void:
	var sim := _setup_station()
	var w := sim.state
	var old := _station(sim)
	var dest := _destination(sim)
	var before := sim.snapshot()
	var q := _offer(sim, dest)
	if not _check("空站有迁址报价，查看不写状态", dest.is_finite() and not q.is_empty() and before == sim.snapshot()):
		return
	var main: Vector2 = sim._first_facility().pos
	var path := w.logistics.route_from(Sites.terrain(w), Sites.port(dest), main)
	_check("重算当前站号和新址全程，按格扣费，免第二笔站费", q.from == old.position and q.position == dest
		and q.facility_id == old.toggle_quote.facility_id and q.path == path and q.cells == path.size() - 1
		and q.price == q.cells and q.ticks == 6 * q.cells and q.price != old.cells + q.cells)
	_check("原址、重叠站口、出界、非格心和普通场禁止落位", _offer(sim, old.position).is_empty()
		and _offer(sim, old.position + Vector2.DOWN).is_empty() and _offer(sim, Vector2(-0.5, -0.5)).is_empty()
		and _offer(sim, dest + Vector2(0.1, 0)).is_empty() and _offer(sim, main).is_empty())
	_check("拒绝伪造站号、区域、来源和世界", _denied(sim, q.merged({"facility_id": "fake"}, true))
		and _denied(sim, q.merged({"level_id": 2}, true)) and _denied(sim, q.merged({"from": main}, true))
		and _denied(sim, q.merged({"world_seed": 1}, true)))
	_check("拒绝错价、错时、越权附加字段、路径和类型篡改", _denied(sim, q.merged({"price": 0}, true))
		and _denied(sim, q.merged({"ticks": 0}, true)) and _denied(sim, q.merged({"refund": true}))
		and _denied(sim, q.merged({"path": [Sites.port(dest), main]}, true))
		and _denied(sim, q.merged({"price": float(q.price)}, true)))
	var robot: Vector2 = w.robot.pos
	w.robot.pos = Sites.port(dest)
	_check("报完价新站口被占，即时复核拒绝", _offer(sim, dest).is_empty() and _denied(sim, q))
	w.robot.pos = robot
	w.industry.coins = q.price - 1
	_check("差一币仍可看新线，不可成交", _offer(sim, dest).price == q.price and _denied(sim, q, &"insufficient_coins"))
	w.industry.coins = q.price
	_check("旧版已建站可读，新会话拒绝旧票", _legacy_station(before, q))
	if not _check("现地暂停后原报价失效", _submit_station(sim, old.toggle_quote) and _denied(sim, q)):
		return
	q = _offer(sim, dest)
	var pause := _station(sim)
	var event := sim.submit({"type": "field_station", "payload": q})
	if not _check("恰好支付一次，旧票和旧拆站凭据失效", event.ok and w.industry.coins == 0
			and _denied(sim, q) and _denied(sim, pause.remove_quote) and _denied(sim, pause.toggle_quote)):
		return
	_check("回执原址、新址、站号、路费一致", event.events.size() == 1 and event.events[0].type == &"field_station_moved"
		and event.data.position == dest and event.data.from == old.position and event.data.facility_id == q.facility_id
		and event.data.price == q.price and event.data.cells == q.cells)
	q.path.clear()
	var moved := _station(sim)
	_check("保留停发、建成步、容量和自有路线，无借用参数", not moved.enabled and moved.position == dest
		and moved.path == path and moved.capacity == old.capacity and moved.ticks == 6 * (path.size() - 1)
		and sim.snapshot().field_stations.sites["1"].built_tick == before.field_stations.sites["1"].built_tick)
	var fork := Simulation.new()
	_check("迁后原结构 JSON 重开同一站址和新路线", fork.restore(JSON.parse_string(JSON.stringify(sim.snapshot(), "", true, true))).ok
		and fork.snapshot().field_stations == sim.snapshot().field_stations and _station(fork).path == path
		and _station(fork).toggle_quote.facility_id == old.toggle_quote.facility_id)
	var corrupt := sim.snapshot()
	corrupt.field_stations.sites["1"].cells += 1
	_check("新址与存储长度不符，整档拒绝", _reject(corrupt))


func _legacy_station(data: Dictionary, q: Dictionary) -> bool:
	var clone := Simulation.new()
	return clone.restore(_legacy_profile(data, 34)).ok \
		and _denied(clone, q) and _submit_station(clone, _offer(clone, q.position))


func _cargo_lock() -> void:
	var sim := _setup_station()
	var dest := _destination(sim)
	var q := _offer(sim, dest)
	if not _check("待发夹具有旧报价", not q.is_empty()):
		return
	var w := sim.state
	var main: Dictionary = sim._first_facility()
	main.input = {"crushed_can": main.input_limit}
	main.output = {"organic": 36}
	w.robot.pos = _station(sim).port
	w.add_cargo("crushed_can", 6)
	_check("站内有货即锁定", _submit_station(sim, _station(sim).unload_quote)
		and _offer(sim, dest).is_empty() and _denied(sim, q) and _station(sim).used == 6)
	sim.advance_to(1)
	_check("站空仅在途也不可迁", _station(sim).used == 0 and _station(sim).count == 6
		and _offer(sim, dest).is_empty() and _denied(sim, q))
	sim.advance_to(1 + _station(sim).ticks)
	_check("零步待卸的堵仓包不能搬走", _station(sim).blocked and _station(sim).remaining == 0
		and _offer(sim, dest).is_empty() and _denied(sim, q) and _station(sim).count == 6)
	_check("领取主场产物解堵", sim.submit({"type": "collect_output", "payload": {"facility_id": main.id}}).ok)
	sim.advance_to(sim.state.tick + 61)
	_check("清空后必须重新报价，不能用送货前旧票", _station(sim).count == 0
		and _denied(sim, q) and _submit_station(sim, _offer(sim, dest)))


func _fleet_and_away() -> void:
	var sim := _setup_station()
	var d := _en_route(sim)
	d.stationed = true
	var dest := _destination(sim)
	var q := _offer(sim, dest)
	if not _check("机舱尚未入站，允许空站迁址", not q.is_empty() and _submit_station(sim, q)):
		return
	_check("只撤回本站路径，不清设备舱货与驻留", d.path.is_empty() and d.path_target == "" and d.stationed
		and d.cargo_used == 4 and d.cargo == {"crushed_can": 4} and _station(sim).enabled)
	var w := sim.state
	w.robot.pos = Sites.port(dest)
	w.add_cargo("crushed_can", 6)
	if not _check("新址玩家卸货且发车按新程", _submit_station(sim, _station(sim).unload_quote)):
		return
	sim.advance_to(w.tick + 1)
	_check("新线首包行程正确，旧站不接货", _station(sim).remaining == q.ticks and _station(sim).count == 6
		and _station(sim).path == q.path and _station(sim).position == dest)
	var other := _move(sim, 2)
	_check("换区不能携原票或远程搬空站", other and not _station(sim).installed
		and _offer(sim, dest).is_empty() and _denied(sim, q))
	var online := Simulation.new()
	if not _check("异区独立测试档与在线分支就绪", SaveManager.save(sim) and online.restore(sim.snapshot()).ok):
		return
	online.advance_to(online.state.tick + 1800)
	var cold := _cold(60)
	var expected := online.snapshot()
	if not _check("异区离线 60 秒等于在线 1800 步", cold.phase == &"done"
			and cold.simulation.snapshot().field_stations == expected.field_stations
			and cold.simulation.snapshot().regions["1"].facilities == expected.regions["1"].facilities
			and cold.simulation.snapshot().regions["1"].residents == expected.regions["1"].residents):
		return
	var again := _cold(60)
	_check("同刻再开不重交，玩家六件加机舱四件仅十份金属", again.report.is_empty() and _move(again.simulation, 1)
		and _station(again.simulation).position == dest and again.simulation._first_facility().output == {"metal": 10})
