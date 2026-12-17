extends SceneTree

const A := preload("res://data/automation_rules.gd")
const OLD := Vector2(7.5, 30.5)
const NEW := Vector2(7.5, 31.5)
var sim: Simulation
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	print("  [PASS] " if ok else "  [FAIL] ", label)
	if ok:
		passed += 1
	else:
		failed += 1


func _command(kind: String, payload: Dictionary) -> Dictionary:
	return sim.submit({"type": kind, "payload": payload})


func _quote(pos := NEW, index := 0) -> Dictionary:
	return sim.query({"kind": "relocation", "target": "depot", "index": index, "position": pos})


func _refused(p: Dictionary, code := "") -> bool:
	var before := sim.snapshot()
	var rows: Array = sim.query({"kind": "industry"}).depots.duplicate(true)
	var result := _command("move_depot", p)
	return not result.ok and (code.is_empty() or result.code == code) and result.events.is_empty() \
		and sim.snapshot() == before and sim.query({"kind": "industry"}).depots == rows


func _start(linked := false) -> void:
	# 新址距场 5 格，垂直中间有一石块，实际路线应绕行至 7 格。
	var cfg := ConfigLoader.load_level_config(0).duplicate(true)
	cfg.blocked_cells = [[7, 29], [14, 34], [16, 34], [15, 33], [15, 35]]
	cfg.wastes = []
	sim = Simulation.new()
	sim.setup(cfg)
	sim.state.robot.pos = Vector2(7.5, 27.5)
	sim.state.add_materials({"metal": 40, "plastic": 30})
	sim.state.industry.coins = 100
	_check("准备旧仓", _command("depot", {"position": OLD}).ok)
	if linked:
		_check("接通旧线", _command("connect_depot", sim.query({"kind": "route", "index": 0})).ok)


func _siting() -> void:
	_start()
	var before := sim.snapshot()
	var q := _quote()
	_check("未接线移仓报价有效，挪位免费且不扣料", not q.is_empty() and q.price == 0 \
		and q.route_price == 7 * A.PRICE_PER_CELL and not q.connected and sim.snapshot() == before)
	if q.is_empty():
		return
	_check("报价绑定仓号、区域、起终点", q.target == "depot" and q.index == 0 and q.level_id == 1 \
		and q.from == OLD and q.position == NEW and q.path.back() == NEW)
	_check("不接收仓号越界或类型错误", _quote(NEW, -1).is_empty() and _quote(NEW, 1).is_empty() \
		and sim.query({"kind": "relocation", "target": "depot", "index": "0", "position": NEW}).is_empty())
	_check("非法坐标、原址、石块、孤岛不可选", [OLD, NEW + Vector2(0.2, 0), Vector2.INF, Vector2(-0.5, 0.5),
		Vector2(7.5, 29.5), Vector2(15.5, 34.5)].all(func(pos): return _quote(pos).is_empty()))
	_check("普通处理场、闸口、水域站、机器人不可选", [Vector2(7.5, 26.5), Vector2(10.5, 26.5),
		Vector2(2.5, 26.5), sim.state.robot.pos].all(func(pos): return _quote(pos).is_empty()))
	sim.state.add_device("dev_0", NEW, 6)
	_check("报价后设备抢占位置，复核不放行", _quote().is_empty() and _refused(q))
	sim.state.devices.dev_0.pos = Vector2(19.5, 30.5)
	sim.state.add_waste("w_0", "can", NEW, 1)
	_check("废品占位也不放行", _quote().is_empty() and _refused(q))
	sim.state.take_one_waste("w_0")
	var original_route := sim.query({"kind": "route", "index": 0})
	sim.state.industry.coins = 0
	var moved := _command("move_depot", q)
	var d: Dictionary = sim.state.logistics.depots[0]
	_check("零余额免费移仓，保留建材和未接线状态", moved.ok and d.pos == NEW and not d.connected \
		and d.path.is_empty() and sim.snapshot().materials == before.materials and sim.state.industry.coins == 0)
	_check("只发一次自动化事件", moved.events.size() == 1 and moved.events[0].type == &"automation_changed" \
		and moved.events[0].payload.kind == &"move_depot")
	_check("重复移仓报价不能再用", _refused(q))
	sim.state.industry.coins = 10
	_check("旧接线报价失效，新接线按新路径扣币", not _command("connect_depot", original_route).ok \
		and _command("connect_depot", sim.query({"kind": "route", "index": 0})).ok \
		and d.path == q.path and sim.state.industry.coins == 10 - q.route_price)


func _full() -> void:
	_start()
	var filled := true
	for i in range(1, A.MAX_DEPOTS):
		filled = filled and _command("depot", {"position": Vector2(13.5 + 3 * i, 30.5)}).ok
	var rows: Array = sim.query({"kind": "industry"}).depots
	_check("仓位已满不能新建", filled and rows.size() == A.MAX_DEPOTS and not _command("depot", {"position": NEW}).ok)
	if not filled:
		return
	_check("不能挤占其他仓位", _quote(rows[1].pos + Vector2.RIGHT).is_empty())
	_check("满仓位可以平移一格且不改变其他仓号", _command("move_depot", _quote()).ok \
		and sim.state.logistics.depots.size() == A.MAX_DEPOTS and sim.state.logistics.depots[0].pos == NEW \
		and sim.state.logistics.depots.slice(1) == rows.slice(1))


func _linked() -> void:
	_start(true)
	var q := _quote()
	_check("已接线按新全程而非增量报价", not q.is_empty() and q.connected and q.price == 7 * A.PRICE_PER_CELL \
		and q.price == q.route_price and q.path.size() == 8)
	if q.is_empty():
		return
	var invalid := q.duplicate(true)
	invalid.path[1] = Vector2.ZERO
	_check("路径被改或额外字段均拒绝", _refused(invalid) and _refused(q.merged({"extra": "x"})))
	_check("仓位、区域、来源、费率与状态必须一致", _refused(q.merged({"index": 1}, true)) \
		and _refused(q.merged({"world_seed": 99}, true)) and _refused(q.merged({"level_id": 2}, true)) and _refused(q.merged({"from": NEW}, true)) \
		and _refused(q.merged({"price": 0}, true)) and _refused(q.merged({"connected": false}, true)))
	_check("拒绝无效或不完整载荷", _refused({}) and _refused(q.merged({"position": 3}, true)) \
		and _refused(q.merged({"price": float(q.price)}, true)) and _refused(q.merged({"path": 3}, true)))
	sim.state.industry.coins = q.price - 1
	_check("余额不足零副作用", _refused(q, "insufficient_coins"))
	sim.state.industry.coins = q.price
	var before := sim.state.materials.duplicate()
	_check("恰好支付，全额扣一次，不重收建材", _command("move_depot", q).ok and sim.state.industry.coins == 0 \
		and sim.state.materials == before and _refused(q))
	var d: Dictionary = sim.state.logistics.depots[0]
	_check("保留仓位、接通标志及新路径", d.pos == NEW and d.connected and d.path == q.path)
	q.path.clear()
	_check("提交后修改报价不能改变运行中的路径", d.path.size() == 8)
	if d.path.size() != 8:
		return
	var back := _quote(OLD)
	sim.state.facilities.values()[0].output = {"metal": 6}
	sim.advance_to(1)
	_check("按新线路计算在途步数", d.packet == {"metal": 6} and d.remaining == 7 * A.TICKS_PER_CELL)
	_check("在途包不能搬走，旧报价亦拒绝", _quote(OLD).is_empty() and _refused(back, "depot_busy"))
	sim.state.materials.metal = 97
	sim.advance_to(1 + 7 * A.TICKS_PER_CELL)
	_check("到达堵仓仍不能移仓", d.remaining == 0 and d.blocked and d.packet == {"metal": 6} \
		and _quote(OLD).is_empty() and _refused(back, "depot_busy"))
	sim.state.materials.metal = 93
	sim.advance_to(3 + 7 * A.TICKS_PER_CELL)
	_check("清空后只到账一次，可再选址", sim.state.materials.metal == 99 and d.packet.is_empty() \
		and not d.blocked and not _quote(OLD).is_empty())


func _retarget() -> void:
	# 已清图但驻留机载货返航：迁场必须同时改闸口、接线、返航终点，不重发货物。
	var cfg := ConfigLoader.load_level_config(0).duplicate(true)
	var start := Vector2(7.5, 26.5)
	var site := Vector2(10.5, 32.5)
	cfg.wastes = [{"id": "last_can", "item_id": "crushed_can", "pos": start}]
	cfg.robot_pos = start
	sim = Simulation.new()
	sim.setup(cfg)
	sim.state.add_materials({"metal": 3, "plastic": 2})
	sim.state.industry.coins = 100
	var ready: bool = _command("depot", {"position": Vector2(4.5, 28.5)}).ok \
		and _command("connect_depot", sim.query({"kind": "route", "index": 0})).ok
	sim.state.add_device("dev_0", Vector2(7.5, 34.5), 6)
	var robot: Dictionary = sim.state.devices.dev_0
	robot.stationed = true
	robot.mode = "return"
	sim.state.device_add_cargo(robot, "crushed_can", 1)
	sim.advance_to(1)
	_check("清场后旧闸口已开启，驻留机正带货返航", ready and sim.is_gate_active() \
		and sim.gate_position() == start + Vector2(3, 0) and not robot.path.is_empty() and robot.path.back() == Vector2i(start))
	var q := sim.query({"kind": "relocation", "target": "facility", "index": 0, "position": site})
	_check("移场同步替换该仓线路和已开闸口", ready and not q.is_empty() and _command("move_facility", q).ok \
		and sim.gate_position() == site + Vector2(3, 0) and sim.state.logistics.depots[0].path.front() == site)
	_check("移场清除旧路径而非载货或任务", robot.path.is_empty() and robot.cargo_used == 1 \
		and robot.cargo == {"crushed_can": 1} and robot.mode == "return" and robot.stationed)
	sim.advance_to(2)
	_check("下一模拟步驶向新场", not robot.path.is_empty() and robot.path.back() == Vector2i(site))
	var events := sim.advance_to(360)
	_check("驻留机只交一件，经新线送达一次", events.filter(func(e): return e.type == &"device_deposit").size() == 1 \
		and events.filter(func(e): return e.type == &"freight_arrived").size() == 1 \
		and robot.cargo.is_empty() and sim.state.material_count("metal") == 1)


func _run() -> void:
	_retarget()
	_siting()
	_full()
	_linked()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
