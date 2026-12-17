extends SceneTree

## 10.1 领域边界使用隔离清场、定位夹具。无注资旅程和手柄路径另测。
const FILE := "res://systems/economy/recovery_order.gd"
const START := {"fiber_grass": 1, "starflower": 1, "meadow_butterfly": 2}
const EXPECTED := 34
var passed := 0
var failed := 0


static func exhausted(seed_id: int = 2024) -> Simulation:
	if not SaveManager.is_test_directory():
		return null
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, seed_id))
	# Test-only historical permission uses the production v41 decoder.
	if not preload("res://tests/test_planet_integration.gd").legacy_fixture_access(sim, 20):
		return null
	sim.state.water.equipment = WorldState.Water.DEEP
	for id in sim.state.water.finds:
		sim.state.water.taken[id] = true
	for index in 20:
		if index > 0 and not sim.load_level(ConfigLoader.load_level_config(index, seed_id)).ok:
			return null
		var w := sim.state
		for id in w.wastes.keys():
			while w.has_waste(id):
				w.take_one_waste(id)
		if not w.ecology.advance(w, {}):
			return null
	if not sim.load_level(ConfigLoader.load_level_config(0, seed_id)).ok:
		return null
	return sim


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _init() -> void:
	SaveManager.use_test_directory()
	_check("恢复订单已接入", ResourceLoader.exists(FILE))
	if not failed:
		_run()
		_edges()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))


func _view(sim: Simulation) -> Dictionary:
	return sim.query({"kind": "recovery_order"})


func _visit(sim: Simulation, quote: Dictionary) -> Dictionary:
	return sim.submit({"type": "survey_recovery", "payload": quote})


func _run() -> void:
	var fresh := Simulation.new()
	fresh.setup(ConfigLoader.load_level_config(0))
	_check("无需生成全星地形就拒绝仍有原生物件的世界", _view(fresh).reason == &"insufficient_cleanup"
			and fresh.state.planet._zones.is_empty())
	var sim := exhausted()
	var status := _view(sim)
	_check("真清场零币无苗，缺一草一花二蝶", status.available and status.grant == START and status.cost == 42)
	_check("两个测点相隔且地面可达", status.points.size() == 2 and status.points[0].distance_to(status.points[1]) > 4.0
			and not sim.map.find_path(Vector2i(sim.state.robot.pos), Vector2i(status.points[0])).is_empty()
			and not sim.map.find_path(Vector2i(status.points[0]), Vector2i(status.points[1])).is_empty())
	var before := sim.snapshot()
	_check("查询没有发放，未抵达不出报价", not status.ready and status.quote.is_empty()
			and status.reason == &"out_of_range" and before == sim.snapshot())
	sim.state.industry.coins = 42
	_check("足额现金不得领取", _view(sim).reason == &"sufficient_assets")
	sim.state.industry.coins = 0
	sim.state.materials = {"metal": 14}
	_check("可变卖材料够买不得领取", _view(sim).reason == &"sufficient_assets")
	sim.state.materials = {"plant_fiber": 21}
	_check("已有可出售纤维也按真实市价计", _view(sim).reason == &"sufficient_assets")
	sim.state.materials.clear()
	sim.state.industry.discovered.bearing = true
	sim.state.industry.products = {"bearing/4": 2}
	_check("识别真实品质成品的价值", _view(sim).reason == &"sufficient_assets")
	sim.state.industry.products.clear()
	sim.state.ecology._stock = START.duplicate()
	_check("手头已有苗种可以完成起步，不再赠送", _view(sim).reason == &"self_sufficient")
	sim.state.ecology._stock = {"fiber_grass": 1}
	_check("只补实际差额而非整包", _view(sim).grant == {"starflower": 1, "meadow_butterfly": 2}
			and _view(sim).cost == 34)
	sim.state.robot.pos = status.target
	var quote: Dictionary = _view(sim).quote
	var other := Simulation.new()
	_check("同种子同状态重开不能转用会话报价", other.restore(sim.snapshot()).ok and not _visit(other, quote).ok)
	sim.advance_to(1)
	_check("时间前进使旧报价失效，不暗中代办", not _visit(sim, quote).ok and _view(sim).stage == 0)
	quote = _view(sim).quote
	var start := sim.snapshot()
	_check("键、类型、地点篡改均不写入", not _visit(sim, quote.merged({"fake": true})).ok
			and not _visit(sim, quote.merged({"stage": 0.0}, true)).ok
			and not _visit(sim, quote.merged({"target": Vector2.ZERO}, true)).ok and sim.snapshot() == start)
	var first := _visit(sim, quote)
	_check("首点只记进度，重复无效", first.ok and first.events[0].type == &"survey_started"
			and _view(sim).stage == 1 and not _visit(sim, quote).ok and sim.snapshot().ecology == start.ecology)
	var waiting := sim.snapshot()
	_check("重启后点位不变，不直接发放", sim.restore(JSON.parse_string(JSON.stringify(waiting))).ok
			and _view(sim).target == status.points[1] and _view(sim).quote.is_empty())
	sim.state.robot.pos = status.points[1]
	_check("同一步不能在两端提交", not _view(sim).ready)
	sim.advance_to(2)
	quote = _view(sim).quote
	sim.state.industry.coins = 34
	_check("已接单后来有钱，暂停而不销毁存档", not _visit(sim, quote).ok and sim.restore(sim.snapshot()).ok
			and _view(sim).stage == 1 and not _view(sim).available)
	sim.state.industry.coins = 0
	quote = _view(sim).quote
	var end := _visit(sim, quote)
	var after := sim.snapshot()
	_check("第二点显式确认仅把差额加入非交易种苗", end.ok and end.events[0].type == &"survey_completed"
			and after.ecology.stock == START and after.industry.coins == 0 and after.materials.is_empty()
			and after.ecology.plots.is_empty() and after.journal.entries.is_empty() and after.planet.completed_tick == -1)
	_check("读档还是结单，不能重复领取", not _visit(sim, quote).ok and sim.restore(after).ok
			and _view(sim).reason == &"claimed" and not _visit(sim, quote).ok and sim.snapshot() == after)
	var denied := true
	for key in ["seed", "clock", "quantity", "erase", "ungranted", "zone", "oversize"]:
		var bad := after.duplicate(true)
		match key:
			"seed": bad.recovery.world_seed += 1
			"clock": bad.recovery.claimed_tick = bad.recovery.first_tick
			"quantity": bad.recovery.grant.starflower = 2
			"erase": bad.ecology.stock.erase("starflower")
			"ungranted": bad.ecology.stock.erase("fiber_grass")
			"zone": bad.recovery.level_id = 20
			"oversize": bad.recovery.cost = 99
		if sim.restore(bad).ok or sim.snapshot() != after:
			print("未拒绝的样本：", key)
			denied = false
	_check("订单越权、虚增、遗失、时序或世界错误均拒绝", denied)
	_split(after)


func _edges() -> void:
	var all_paths := true
	for seed_id in [0, 38157, 2147483647]:
		var sim := exhausted(seed_id)
		for index in 2:
			if index == 1 and not sim.load_level(ConfigLoader.load_level_config(index, seed_id)).ok:
				all_paths = false
				continue
			var desk := _view(sim)
			if not desk.available or desk.points.size() != 2:
				all_paths = false
				continue
			var a: Vector2 = desk.points[0]
			var b: Vector2 = desk.points[1]
			var origin := Vector2i(sim.state.robot.pos)
			all_paths = all_paths and sim.map.can_stand(a, sim.state.robot.radius) and sim.map.can_stand(b, sim.state.robot.radius) \
					and sim.state.water.form(a) == WorldState.Water.LAND and sim.state.water.form(b) == WorldState.Water.LAND \
					and a.distance_to(b) > 2.0 * desk.range and not sim.map.find_path(origin, Vector2i(a)).is_empty() \
					and not sim.map.find_path(Vector2i(a), Vector2i(b)).is_empty()
	_check("三组非默认种子的两岸都有独立可达的实测点", all_paths)
	var sim := exhausted(38157)
	var w := sim.state
	var start := sim.snapshot()
	var target: Vector2 = _view(sim).target
	var no_stock := true
	w.cargo = {"crushed_can": 1}
	no_stock = no_stock and _view(sim).reason == &"pending_goods"
	w.cargo.clear()
	w.water.station.output = {"metal": 1}
	no_stock = no_stock and _view(sim).reason == &"pending_goods"
	w.water.station.output.clear()
	sim._regions["2"].facilities[0].output = {"metal": 1}
	no_stock = no_stock and _view(sim).reason == &"pending_goods"
	sim._regions["2"].facilities[0].output.clear()
	var moving := [{"trip": {"cargo": {"crushed_can": 1}}}]
	_check("在途、异地待领、水站或随身尚有货物时不发订单", no_stock and sim.snapshot() == start
			and w.recovery.view(w, sim._regions, {}, sim.map, moving).reason == &"pending_goods")
	w.materials = {"metal": 3, "plastic": 2}
	var built := sim.submit({"type": "power_install", "payload": {"world_seed": w.world_seed,
			"level_id": w.level_id, "kind": "biomass"}})
	_check("西岸有未治理设备时只有适宜的东岸能领", built.ok and _view(sim).reason == &"unsuitable_habitat"
			and sim.load_level(ConfigLoader.load_level_config(1, w.world_seed)).ok and _view(sim).available)
	_check("恢复原始副本后锚点不漂移", sim.restore(start).ok and _view(sim).target == target)
	w = sim.state
	w.ecology._stock = {"fiber_grass": 1, "starflower": 1}
	for key in ["fiber_grass", "starflower"]:
		var payload := {"world_seed": w.world_seed, "level_id": 1, "species": key, "quantity": 1}
		if not sim.submit({"type": "introduce_species", "payload": payload}).ok:
			all_paths = false
	_check("已有草花仅缺蝴蝶，不按原价重复计", all_paths and _view(sim).grant == {"meadow_butterfly": 2}
			and _view(sim).cost == 24)
	w.industry.coins = 24
	_check("另一岸可用已有种群和余额启动，不换区骗全套", sim.load_level(ConfigLoader.load_level_config(1, w.world_seed)).ok
			and _view(sim).reason == &"sufficient_assets" and _view(sim).minimum_cost == 24)
	sim.state.industry.coins = 0
	sim.state.ecology._stock = {"meadow_butterfly": 2}
	_check("另一岸已有完整繁育潜力时不赠送", _view(sim).reason == &"self_sufficient")


func _founder(sim: Simulation, key: String, n := 1, action := "introduce_species") -> Dictionary:
	return sim.submit({"type": action, "payload": {"world_seed": sim.state.world_seed,
			"level_id": sim.state.level_id, "species": key, "quantity": n}})


func _split(after: Dictionary) -> void:
	var sim := Simulation.new()
	if not sim.restore(after).ok or not sim.load_level(ConfigLoader.load_level_config(1)).ok:
		_check("可跨区的已领取世界", false)
		return
	var before := sim.snapshot()
	var rows: Array = sim.query({"kind": "ecology"}).rows
	_check("只缺的两类发放后，三类首岸创始种均不可拆分", _view(sim).get("reserved") == START
			and rows[0].get("reserved_founders") == 1 and rows[2].get("reserved_founders") == 2
			and not rows[0].can_introduce and rows[0].reason == &"reserved_founders")
	_check("异区直接调用不能拆走首岸创始种", _founder(sim, "fiber_grass").code == &"reserved_founders"
			and _founder(sim, "starflower").code == &"reserved_founders" and sim.snapshot() == before)
	sim.state.add_materials({"metal": 3})
	var trade := sim.submit({"type": "trade", "payload": {"action": "sell", "id": "metal", "quantity": 3}})
	_check("另外购买一份，跨区仅能使用真正的盈余", trade.ok and _founder(sim, "fiber_grass", 1, "buy_specimen").ok
			and _founder(sim, "fiber_grass", 2).code == &"reserved_founders" and _founder(sim, "fiber_grass").ok
			and _founder(sim, "fiber_grass").code == &"reserved_founders")
	var intact := sim.snapshot()
	var lost := intact.duplicate(true)
	lost.ecology.stock.erase("fiber_grass")
	_check("异区额外种群不能伪作首岸已投放的证据", not sim.restore(lost).ok and sim.snapshot() == intact
			and sim.restore(intact).ok)
	_check("首岸可用保留种苗，逐类解除保留", sim.load_level(ConfigLoader.load_level_config(0)).ok
			and _founder(sim, "fiber_grass").ok and _founder(sim, "starflower").ok
			and _view(sim).get("reserved") == {"meadow_butterfly": 2})
	sim.advance_to(sim.state.tick + 3600)
	_check("已建立最小繁育组合，重开后不再限制或补发", _founder(sim, "meadow_butterfly", 2).ok
			and sim.restore(sim.snapshot()).ok and _view(sim).get("reserved") == {}
			and sim.query({"kind": "ecology"}).stock.is_empty() and _view(sim).reason == &"claimed")
