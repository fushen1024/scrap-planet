extends SceneTree

## 验证真实模拟中的两种货物：本地仓搬材料，跨区车搬未进入加工批次的废品。
const STORE := Vector2(4.5, 28.5)
const NEW_STORE := Vector2(4.5, 31.5)
const NEW_BASE := Vector2(10.5, 32.5)
var sim: Simulation
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	_packet()
	_cross_region()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)
	return ok


func _submit(kind: String, payload: Dictionary) -> Dictionary:
	return sim.submit({"type": kind, "payload": payload})


func _visit(region: int) -> bool:
	return sim.load_level(ConfigLoader.load_level_config(region - 1)).ok


func _new() -> bool:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	# 合成旧版三地快移权。恢复只授予到访能力；_visit 实际进入后才能开免费车。
	var historical := sim.snapshot()
	historical.schema_version = 41
	historical.unlocked_level = 3
	historical.erase("visited")
	historical.erase("waypoints")
	historical.water.erase("diving")
	if not sim.restore(historical).ok:
		return false
	sim.state.industry.coins = 200
	sim.state.add_materials({"metal": 13, "plastic": 10})
	return _submit("depot", {"position": STORE}).ok \
		and _submit("connect_depot", sim.query({"kind": "route", "index": 0})).ok


func _quote(target: String, pos: Vector2) -> Dictionary:
	return sim.query({"kind": "relocation", "target": target, "index": 0, "position": pos})


func _rejected(kind: String, offer: Dictionary) -> bool:
	var before := sim.snapshot()
	var lines: Array = sim.state.logistics.depots.duplicate(true)
	var result := _submit(kind, offer)
	return not result.ok and result.events.is_empty() and result.data.is_empty() and sim.snapshot() == before \
		and sim.state.logistics.depots == lines


func _packet() -> void:
	if not _check("普通场接通首仓，原线五格", _new() and sim.state.industry.coins == 195):
		return
	var before := sim.snapshot()
	var warehouse := _quote("depot", NEW_STORE)
	var base := _quote("facility", NEW_BASE)
	if not _check("两份合法报价不改变状态", warehouse.get("price") == 8 and base.get("price") == 10
			and before == sim.snapshot()):
		return
	sim.state.materials.metal = 97
	sim.state.facilities.facility_starter.output = {"metal": 6}
	sim.advance_to(1)
	var depot: Dictionary = sim.state.logistics.depots[0]
	_check("已出仓的六份金属正在运输", depot.remaining == 30 and depot.packet == {"metal": 6}
		and sim.state.facilities.facility_starter.output.is_empty())
	_check("装货前的迁仓和移场报价失效，不扣款不退货", _rejected("move_depot", warehouse)
		and _rejected("move_facility", base))
	sim.advance_to(31)
	_check("即使剩余零步，满仓的整包仍阻止迁址", depot.remaining == 0 and depot.blocked
		and depot.packet == {"metal": 6} and _quote("depot", NEW_STORE).is_empty()
		and _quote("facility", NEW_BASE).is_empty() and _rejected("move_depot", warehouse)
		and _rejected("move_facility", base))
	_check("腾出四份空间", _submit("trade", {"action": "sell", "id": "metal", "quantity": 4}).ok)
	var arrived := sim.advance_to(35)
	_check("六份只入账一次，接线、售价与余额无损", arrived.size() == 1
		and arrived[0].type == &"freight_arrived" and depot.packet.is_empty()
		and sim.state.material_count("metal") == 99 and sim.state.industry.coins == 207)
	_check("堵仓解除后可迁仓并按新线收费", _submit("move_depot", _quote("depot", NEW_STORE)).ok
		and sim.state.industry.coins == 199)


func _orders() -> bool:
	# 第二条线长 5，第三仓未接线，不应计入处理场迁址报价。
	if not _new() or not _visit(2) or not _visit(1):
		return false
	if not _submit("depot", {"position": Vector2(4.5, 24.5)}).ok \
			or not _submit("connect_depot", sim.query({"kind": "route", "index": 1})).ok \
			or not _submit("depot", {"position": Vector2(17.5, 31.5)}).ok:
		return false
	if not _submit("manufacture", {"amounts": [2, 1, 0]}).ok \
			or not _submit("blueprint", {"action": "save"}).ok \
			or not _submit("blueprint", {"action": "start", "id": "plan_1", "rev": 1}).ok:
		return false
	sim.state.facilities.facility_starter.input = {"crushed_can": 9}
	sim.advance_to(1)
	if not _submit("blueprint", {"action": "stop"}).ok or not _submit("freight", {"target": 2}).ok:
		return false
	var sent := sim.advance_to(2)
	return sent.size() == 1 and sent[0].type == &"dispatch_sent" and sent[0].payload.units == 3


func _paid_once(kind: String, offer: Dictionary, price: int) -> bool:
	if offer.get("price") != price:
		return false
	var industry = sim.state.industry
	var balance: int = industry.coins
	var forged := offer.duplicate(true)
	forged.price -= 1
	if not _rejected(kind, forged):
		return false
	industry.coins = price - 1
	var refused := _rejected(kind, offer)
	industry.coins = balance
	if not refused:
		return false
	var moved := _submit(kind, offer)
	return moved.ok and moved.events.size() == 1 and industry.coins == balance - price \
		and _rejected(kind, offer)


func _cross_region() -> void:
	if not _check("九件废品：先预留六件，次步只发车三件", _orders()):
		return
	var f: Dictionary = sim.state.facilities.facility_starter
	f.output = {"organic": 2}
	var before := sim.snapshot()
	_check("两种预留同时生效，图纸尚未结算", f.input == {"crushed_can": 6}
		and f.job.items == f.input and f.job.remaining == 58 and before.production.job.remaining == 88
		and before.production.job.cost == {"metal": 2, "plastic": 1} and before.industry.coins == 190)
	if not _check("发车中迁首仓：伪价、欠款、重复确认均无效，仅付八币",
			_paid_once("move_depot", _quote("depot", NEW_STORE), 8)):
		return
	_check("迁仓不改变出发时的货物与目的地", sim.snapshot().freight == before.freight)
	if not _check("已停运仍保留末班车", _submit("freight", {"target": 0}).ok):
		return
	var last: Array = sim.snapshot().freight
	_check("只撤销后续计划，不取消刚发出的三件", last.size() == 1 and last[0].target == 0
		and last[0].trip == before.freight[0].trip and last[0].trip.cargo == {"crushed_can": 3})
	if not _check("末车在途时移场：只结算两条新线七加十四格，拒绝重复扣款",
			_paid_once("move_facility", _quote("facility", NEW_BASE), 21)):
		return
	var after := sim.snapshot()
	var expected: Dictionary = before.facilities[0].duplicate(true)
	expected.x = NEW_BASE.x
	expected.y = NEW_BASE.y
	_check("移场保留处理场编号、容量、输入、加工进度、出料", after.facilities == [expected])
	_check("末车、图纸预留、全局材料、成品及品质序列不变", after.freight == last
		and after.production == before.production and after.materials == before.materials
		and after.industry.products == before.industry.products and after.industry.rng == before.industry.rng)
	var lines: Array = sim.state.logistics.depots
	_check("两条新线从新场出发，保留第三仓未接线状态", lines.size() == 3
		and lines[0].connected and lines[0].path.size() == 8 and lines[0].path.front() == NEW_BASE
		and lines[0].path.back() == NEW_STORE and lines[1].connected and lines[1].path.size() == 15
		and lines[1].path.front() == NEW_BASE and lines[1].path.back() == Vector2(4.5, 24.5)
		and not lines[2].connected and lines[2].path.is_empty())
	sim.advance_to(3)
	_check("下一包按新线七格运输，不沿用旧线五格或中间线八格",
		lines[0].packet == {"organic": 2} and lines[0].remaining == 42)
	if not _check("收货区未接线，末车途中移场免费", _visit(2)
			and _submit("move_facility", _quote("facility", NEW_BASE)).ok
			and sim.snapshot().freight[0].trip.remaining == 59 and sim.state.industry.coins == 161):
		return
	if not _check("离开发货区和收货区，第三地区继续计时", _visit(3)):
		return
	sim.advance_to(10)
	_replay_last_trip()


func _replay_last_trip() -> void:
	var clone := Simulation.new()
	var saved := sim.snapshot()
	var parsed: Dictionary = JSON.parse_string(JSON.stringify(saved, "", true, true))
	if not _check("双远区、跨区末车、本地材料包和在制订单同时重开",
			clone.restore(parsed).ok and clone.snapshot().freight == saved.freight):
		return
	var expected := sim.advance_to(150)
	sim = clone
	var events := sim.advance_to(150)
	_check("重开与连续运行事件完全一致", events == expected)
	var timeline := []
	for event in events:
		timeline.append([str(event.type), event.tick])
	_check("按原批次结算，跨区只到一次，远区生产不重发订单", timeline == [
		["freight_arrived", 45], ["batch_completed", 60], ["dispatch_arrived", 62],
		["auto_finished", 90], ["freight_arrived", 102]])
	_check("移场后的两份有机和六份金属均在原区出货", events.size() == 5
		and events[0].payload.level_id == 1 and events[0].payload.materials == {"organic": 2}
		and events[4].payload.level_id == 1 and events[4].payload.materials == {"metal": 6})
	_check("三件送到第二区后移除末车，保留原目的地", events.size() == 5
		and events[2].payload.target == 2 and events[2].payload.units == 3 and sim.snapshot().freight.is_empty())
	var inventory := sim.query({"kind": "industry"})
	_check("材料收支守恒，手制和自动各一件，未重收线路费用",
		inventory.materials == {"metal": 6, "plastic": 2, "organic": 2}
		and inventory.used == 2 and inventory.production.job.is_empty() and inventory.coins == 161)
	if not _check("回到已经迁址的收货场", _visit(2) and sim.state.facilities.facility_starter.pos == NEW_BASE):
		return
	var f: Dictionary = sim.state.facilities.facility_starter
	_check("待处理输入仍为三件，未被远区重复拆解", f.input == {"crushed_can": 3} and f.output.is_empty())
	sim.advance_to(210)
	var collect := {"facility_id": f.id}
	_check("回访后只收取三份，九件原料全部对账", f.output == {"metal": 3} and f.input.is_empty()
		and _submit("collect_output", collect).ok and _rejected("collect_output", collect)
		and sim.state.material_count("metal") == 9)
	_check("重访源区仓与场均保留新坐标，无多余货物", _visit(1)
		and sim.state.facilities.facility_starter.pos == NEW_BASE and sim.state.logistics.depots[0].pos == NEW_STORE
		and sim.state.facilities.facility_starter.input.is_empty() and sim.state.facilities.facility_starter.output.is_empty()
		and sim.advance_to(300).is_empty() and sim.state.material_count("metal") == 9)
