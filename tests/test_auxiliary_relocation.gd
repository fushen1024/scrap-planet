extends "res://tests/test_auxiliary_storage.gd"

## AJ / 03.3：合成建造、原料及星币，走正式交领、运输、迁址和重开。
const A := preload("res://data/automation_rules.gd")


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_empty_site()
	_drain()
	_lines()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _view(sim: Simulation) -> Dictionary:
	return sim.query({"kind": "auxiliary"})


func _send(sim: Simulation, payload: Dictionary) -> bool:
	return sim.submit({"type": "auxiliary", "payload": payload}).ok


func _quote(sim: Simulation, p: Vector2) -> Dictionary:
	return sim.query({"kind": "auxiliary_quote", "request": {"action": "move", "position": p}})


func _other(sim: Simulation) -> Vector2:
	var s := _view(sim)
	for y in range(8, 60):
		for x in range(4, 60):
			var p := Vector2(x + 0.5, y + 0.5)
			if not Sites._clear_peer(p, s.position) or not Sites.validate_auxiliary(sim.state, sim.map, p):
				continue
			var path := sim.state.logistics.route_from(Sites.terrain(sim.state), s.link.path.front(), Sites.port(p))
			if path.size() > 1 and path.size() != s.link.path.size():
				return p
	return Vector2.INF


func _empty_site() -> void:
	var sim := _built(1, true)
	if not _check("辅台、仓库、精炼站共存，已交一件", sim != null):
		return
	var w := sim.state
	sim.advance_to(60)
	var p := _other(sim)
	var old := _view(sim)
	if not _check("不足一批也正常出料，能就地排空", old.used == 2 and p.is_finite() and _send(sim, old.collect_quote)):
		return
	var s: Dictionary = w.auxiliary._sites["1"]
	var before := sim.snapshot()
	var q := _quote(sim, p)
	if not _check("空台不需额外套件或迁移费，报价明确指向旧址和新台口", q.get("from") == old.position
			and q.position == p and q.port == Sites.port(p) and q.price == 0 and q.facility_id == old.id
			and q.kit == old.kit and q.built_tick == s.built_tick and w.industry.products.is_empty()):
		return
	var locked := true
	for cell in [old.position, old.port, old.position + Vector2.RIGHT, Vector2.INF, p.floor(), Vector2(0.5, 0.5),
			w.facilities.values()[0].pos, w.logistics.depots[0].pos, w.refineries.position_for(1)]:
		locked = locked and _quote(sim, cell).is_empty()
	_check("同址、压旧台口或旧楼、越界、非格心、主场、仓库和精炼站不可选", locked and before == sim.snapshot())
	var spoofed := false
	for change in [{"from": p}, {"position": old.position}, {"price": 1}, {"price": 0.0}, {"level_id": 2},
			{"kit": "factory_kit/3"}, {"built_tick": 100}, {"skip": true}, {"quote_id": "old"}]:
		spoofed = spoofed or _send(sim, q.merged(change, true))
	_check("篡改拒绝且无副作用", not spoofed and before == sim.snapshot())
	var more := {"action": "move", "position": p, "level_id": 1}
	_check("多余字段、错类型与缺坐标不能申请单据", sim.query({"kind": "auxiliary_quote", "request": more}).is_empty()
		and sim.query({"kind": "auxiliary_quote", "request": {"action": "move", "position": Vector2i(p)}}).is_empty()
		and sim.query({"kind": "auxiliary_quote", "request": {"action": "move"}}).is_empty())
	var held := w.reserve_batch({"tangled_net": 1}, s)
	_check("真实整件转移票据仍预留台位时拒绝迁址", held.ticket > 0 and _quote(sim, p).is_empty()
		and not _send(sim, q) and w._reservations.has(held.ticket))
	w.cancel_batch(held.ticket)
	w.robot.pos = Sites.port(p)
	_check("报价后新台口被占时复查、拒绝执行", _quote(sim, p).is_empty() and not _send(sim, q)
		and s.pos == old.position)
	w.robot.pos = old.port
	var next := Simulation.new()
	_check("同种同位置同库存，跨会话旧单仍失效", next.restore(before).ok and not _send(next, q))
	var local := _quote(next, p)
	_check("跨区空地无本台权限，返回时也不能复用旧单", not local.is_empty() and _move(next, 2)
		and _quote(next, p).is_empty() and not _send(next, local) and _move(next, 1) and not _send(next, local))
	var contested := Simulation.new()
	var old_format := before.duplicate(true)
	old_format.schema_version = 31
	old_format.erase("visited")
	old_format.erase("waypoints")
	old_format.water.erase("diving")
	if not _check("旧 v31 无线台沿用原台，不重新建造", contested.restore(old_format).ok
			and _view(contested).position == old.position and _view(contested).kit == old.kit):
		return
	var pending := _quote(contested, p)
	var f := contested.query({"kind": "field_station_quote", "request": {"action": "build", "position": p}})
	_check("报价后同地建集运站，旧单与新选址均拒绝", not pending.is_empty() and not f.is_empty()
		and contested.submit({"type": "field_station", "payload": f}).ok and not _send(contested, pending)
		and _quote(contested, p).is_empty() and _view(contested).position == old.position)
	var ghost: Simulation = next.query({"kind": "neighbor", "id": 2}).get("simulation")
	_check("邻区预览不发迁址单，不接受其他会话的操作", ghost != null and _quote(ghost, p).is_empty()
		and not _send(ghost, q) and sim.snapshot() == before)
	var result := sim.submit({"type": "auxiliary", "payload": q})
	if not _check("一次迁址只发一个事件，并保持同一对象", result.ok and result.events.size() == 1
			and result.events[0].type == &"auxiliary_moved" and is_same(w.auxiliary._sites["1"], s)):
		return
	var expected := before.duplicate(true)
	expected.auxiliaries.sites["1"].x = floori(p.x)
	expected.auxiliaries.sites["1"].y = floori(p.y)
	var current := _view(sim)
	_check("仅位置改变，原台口不再授权，不买件、不退款、不自动接线", expected == sim.snapshot()
		and current.position == p and not current.within_range and not current.link.connected and not _send(sim, q))
	_check("原线路缓存失效，新线路按全长报价", current.link.path.back() == Sites.port(p)
		and current.link.price == (current.link.path.size() - 1) * A.PRICE_PER_CELL
		and current.link.price != old.link.price and current.link.ticks == current.link.cells * A.TICKS_PER_CELL
		and not _send(sim, old.link.quote))
	var loaded := Simulation.new()
	_check("当前版本存盘重开，同址同物，旧单无效", SaveManager.save(sim) and SaveManager.load_into(loaded)
		and loaded.snapshot() == expected and not _send(loaded, current.link.quote))
	w.robot.pos = Sites.port(p)
	_check("新址台口恢复授权，回迁旧址后历史报价仍失效", _view(sim).within_range
		and _send(sim, _quote(sim, old.position)) and not _send(sim, q) and not _send(sim, old.link.quote))
	w.robot.pos = old.port
	var coins := w.industry.coins
	if not _check("再次迁移并按新价接线，不复用旧路线", _send(sim, _quote(sim, p)) and _send(sim, _view(sim).link.quote)
			and _view(sim).link.path == current.link.path and w.industry.coins == coins - current.link.price):
		return
	var resumed := Simulation.new()
	_check("带新线跨区重开可回访，线路及站点归属不变", _move(sim, 2) and resumed.restore(sim.snapshot()).ok
		and _move(resumed, 1) and _view(resumed).link.path == current.link.path and _view(resumed).position == p)


func _drain() -> void:
	var sim := _built(24)
	if not _check("两趟实交满24格", sim != null):
		return
	var p := _other(sim)
	_check("输入未开工不迁移", p.is_finite() and _quote(sim, p).is_empty())
	sim.advance_to(1)
	_check("在制品有预留，不可迁", _view(sim).remaining == 59 and _quote(sim, p).is_empty())
	sim.advance_to(181)
	var row := _view(sim)
	if not _check("满箱堵塞不迁移，靠近领取36份后可继续", row.used == 36 and row.input == 6 and row.blocked
			and _quote(sim, p).is_empty() and _send(sim, row.collect_quote)):
		return
	sim.advance_to(241)
	_check("仅出料未领也不能迁", _view(sim).input == 0 and _view(sim).used == 12 and _quote(sim, p).is_empty())
	_check("全领后可搬，48份全部到账", _send(sim, _view(sim).collect_quote) and _send(sim, _quote(sim, p))
		and sim.state.material_count("organic") == 48 and not sim.state.auxiliary.has_buffered())


func _lines() -> void:
	var sim := _built(12)
	if not _check("预置两端各12件的专线夹具", sim != null):
		return
	var w := sim.state
	var main: Dictionary = w.facilities.values()[0]
	w.industry.coins = 500
	w.robot.pos = main.pos + Vector2.DOWN
	w.add_cargo("tangled_net", 12)
	var p := _other(sim)
	if not _check("真实付费接线", sim.submit({"type": "unload_cargo", "payload": {"facility_id": main.id}}).ok
			and _send(sim, _view(sim).link.quote)):
		return
	sim.advance_to(1)
	_check("发货途中不可迁、不可拆", _view(sim).link.feed.count > 0 and _view(sim).link.remove_quote.is_empty()
		and _quote(sim, p).is_empty())
	sim.advance_to(1800)
	var row := _view(sim)
	if not _check("主场满仓，回包到站零步也不能迁、不能拆", row.link.back.blocked and row.link.back.remaining == 0
			and _quote(sim, p).is_empty() and row.link.remove_quote.is_empty() and _send(sim, row.link.quote)):
		return
	_check("停发不丢包，先领主场出料", not _view(sim).link.enabled and _view(sim).link.back.count == 6
		and sim.submit({"type": "collect_output", "payload": {"facility_id": main.id}}).ok)
	sim.advance_to(1801)
	_check("停发包已到，须明示拆线并领完辅助箱", _view(sim).link.back.count == 0
		and _send(sim, _view(sim).link.remove_quote) and _quote(sim, p).is_empty())
	w.robot.pos = _view(sim).port
	_check("拆线后领完全部48份，再迁移", _send(sim, _view(sim).collect_quote)
		and w.material_count("organic") + main.output.organic == 48 and _send(sim, _quote(sim, p)))
