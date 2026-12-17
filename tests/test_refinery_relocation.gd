extends "res://tests/test_refinery_integration.gd"

## AN / 03.3。合成库存和套件，建造、供电、回收、接线、迁移全部走正式命令。
const DEST := Vector2(3.5, 31.5)
const A := preload("res://data/automation_rules.gd")


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_empty()
	_drain()
	_wire()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _bid(p: Variant = DEST) -> Dictionary:
	return sim.query({"kind": "refinery_move_quote", "position": p})


func _route() -> Dictionary:
	return sim.query({"kind": "refinery_route", "index": 0})


func _empty() -> void:
	sim = supplied()
	sim.advance_to(21)
	var built_at := locate(sim, KIT)
	if not _check("无站不可迁，真实造好一座后再操作", _bid().is_empty() and _cmd("build_refinery", built_at).ok
			and sim.state.industry.products.is_empty() and _configure(false, 9)):
		return
	var old := _view()
	var q := _bid()
	var original := sim.snapshot()
	if not _check("空站按原身份报价，不需第二件套件", q.get("from") == old.position and q.position == DEST
			and q.port == DEST + Vector2.DOWN and q.price == 0 and q.facility_id == "refiner_01_01"
			and q.kit == KIT and q.built_tick == 21 and q.keep == 9 and not q.enabled and sim.snapshot() == original):
		return
	var blocked := true
	for p in [old.position, old.port, old.position + Vector2.LEFT, DEST.floor(), Vector2.INF, Vector2(-2.5, 4.5),
			Vector2i(3, 31), sim.state.facilities.values()[0].pos, WorldState.Water.SHORE]:
		blocked = blocked and _bid(p).is_empty()
	_check("同址、压旧楼台口、非法地形或格心、主场均拒绝", blocked and sim.snapshot() == original)
	var strict := true
	for change in [{"from": DEST}, {"position": old.position}, {"price": 0.0}, {"kit": "factory_kit/2"},
			{"enabled": true}, {"keep": 10}, {"level_id": 2}, {"quote_id": ""}, {"extra": true}]:
		strict = strict and _refused("move_refinery", q.merged(change, true))
	_check("篡改字段、类型、区域和价格均无效", strict)
	var w := sim.state
	var old_player: Vector2 = w.robot.pos
	w.robot.pos = q.port
	_check("确认前机身占了新口，原单也不可提交", _bid().is_empty() and _refused("move_refinery", q))
	w.robot.pos = old_player
	_check("留量变化又改回，旧单不复活", _configure(false, 10) and _configure(false, 9)
		and _refused("move_refinery", q) and sim.snapshot() == original)
	q = _bid()
	if not _check("离区后不能从另一岸移动本站", not q.is_empty() and _visit(2) and _bid().is_empty()
			and _refused("move_refinery", q)):
		return
	var preview: Simulation = sim.query({"kind": "neighbor", "id": 1}).get("simulation")
	_check("邻区可见不可操作", preview != null and preview.query().refinery.position == old.position
		and preview.query({"kind": "refinery_move_quote", "position": DEST}).is_empty()
		and not preview.submit({"type": "move_refinery", "payload": q}).ok)
	if not _check("返回原区旧引用无权操作同一共享账本", _visit(1) and _refused("move_refinery", q)
			and w.refineries.call("move_quote", w, sim.map, DEST).is_empty()):
		return
	q = _bid()
	_check("旧协议原站重开保持，旧会话报价失效", _load(legacy_profile(original, 25))
		and _view().position == old.position and _refused("move_refinery", q))
	var contested := _bid()
	var f := sim.query({"kind": "field_station_quote", "request": {"action": "build", "position": DEST}})
	_check("后建集运站占地，不使用先前的空地单", not contested.is_empty() and _cmd("field_station", f).ok
		and _bid().is_empty() and _refused("move_refinery", contested))
	if not _check("同槽还原后可重新报价", _load(original) and not _bid().is_empty()):
		return
	q = _bid()
	var s: Dictionary = sim.state.refineries._sites["1"]
	var result := _cmd("move_refinery", q)
	if not _check("原对象仅移动一次，事件不含伪造建造收入", result.ok and result.events.size() == 1
			and result.events[0].type == &"refinery_moved" and result.events[0].payload.facility_id == q.facility_id
			and is_same(s, sim.state.refineries._sites["1"]) and _refused("move_refinery", q)):
		return
	var expected := original.duplicate(true)
	expected.refineries.sites["1"].x = floori(DEST.x)
	expected.refineries.sites["1"].y = floori(DEST.y)
	_check("仅旧坐标变更，口、开关、留量、建造步及其他全局字段无损", sim.snapshot() == expected
		and _view().port == q.port and sim.query().refinery.position == DEST and _load(expected) and sim.snapshot() == expected)
	var cycle := _bid(old.position)
	_check("搬回后旧报价仍失效", _cmd("move_refinery", cycle).ok and _refused("move_refinery", q))
	sim.state.tick += 1
	_check("全局已准备未结算阶段不能插入迁址", sim.state.refineries.prepare(sim.state) == 0 and _bid().is_empty())


func _drain() -> void:
	sim = built()
	if not _check("实扣第一批之前为空站", sim != null and _configure(true, 9) and not _bid().is_empty()):
		return
	var q := _bid()
	sim.advance_to(1)
	_check("实扣三份后进料腔非空，报价失效", _view().input == 3 and _view().job.remaining == 89
		and _bid().is_empty() and _refused("move_refinery", q))
	_check("关机仍占有在制，不能销毁或退款", _configure(false, 9) and _bid().is_empty()
		and sim.state.material_count("plant_fiber") == 9)
	sim.advance_to(91)
	if not _check("重新开机但断电，仍不能搬", _configure(true, 9)
			and _cmd("set_power", {"source_id": "starter", "enabled": false}).ok):
		return
	sim.advance_to(151)
	_check("断电余量不丢失", _view().job.remaining == 89 and _bid().is_empty()
		and _cmd("set_power", {"source_id": "starter", "enabled": true}).ok)
	sim.advance_to(240)
	_check("出料未领也不允许搬", _view().input == 0 and _view().output == 3 and _bid().is_empty())
	_check("留量阻止再开批，手领后空站保留启用与九份留量", _cmd("collect_refinery", _view().collect_quote).ok
		and _cmd("move_refinery", _bid()).ok and _view().enabled and _view().keep == 9
		and sim.state.material_count("bio_resin") == 3 and sim.state.material_count("plant_fiber") == 9)


func _wire() -> void:
	sim = built()
	if not _check("有独立精炼站和物流仓的世界", sim != null):
		return
	sim.state.add_materials({"metal": 4, "plastic": 2, "bio_resin": 99})
	if not _check("仓库不可压，距仓有独立报价", _cmd("depot", {"position": DEPOT}).ok
			and _bid(DEPOT).is_empty() and not _route().is_empty()):
		return
	var old := _route()
	var q := _bid()
	if not _check("接线后即使无包也不迁移", not q.is_empty() and _cmd("connect_refinery", old).ok
			and _bid().is_empty() and _refused("move_refinery", q) and _configure(true, 9)):
		return
	sim.advance_to(90)
	_check("在途三份不迁移、不准断线", _view().packet == 3 and _bid().is_empty() and _view().disconnect_quote.is_empty())
	sim.advance_to(90 + old.ticks)
	_check("到站零步但仓库满，停机也未清空", _configure(false, 9) and _view().blocked
		and _view().remaining == 0 and _bid().is_empty() and _view().disconnect_quote.is_empty())
	if not _check("实际制造腾三份树脂库位", _cmd("manufacture", {"amounts": [1, 0, 0],
			"substitutions": {"bio_resin": 3}}).ok and sim.state.material_count("bio_resin") == 96):
		return
	sim.advance_to(sim.state.tick + 1)
	var coins := sim.state.industry.coins
	if not _check("只收一包，必须手动解绑，旧费不退", _view().packet == 0 and _bid().is_empty()
			and sim.state.material_count("bio_resin") == 99 and _cmd("disconnect_refinery", _view().disconnect_quote).ok
			and _refused("move_refinery", q) and _cmd("move_refinery", _bid()).ok
			and sim.state.industry.coins == coins and _view().route.is_empty()):
		return
	var line := _route()
	_check("新口到仓按整条实路重算，旧路径、旧价均不可用", line.path.front() == DEST + Vector2.DOWN
		and line.path.back() == DEPOT and line.price == (line.path.size() - 1) * A.PRICE_PER_CELL
		and line.ticks == line.length * A.TICKS_PER_CELL and line.price != old.price
		and _refused("connect_refinery", old) and _cmd("connect_refinery", line).ok
		and sim.state.industry.coins == coins - line.price)
	_check("新线路跨区重开还在，普通仓与专线不混用", _visit(2) and _load(sim.snapshot()) and _visit(1)
		and _view().route.path == line.path and _view().position == DEST and not sim.state.logistics.depots[0].connected)
