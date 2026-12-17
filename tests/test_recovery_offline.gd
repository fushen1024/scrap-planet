extends "res://tests/test_regions.gd"

## 耗尽是全图测试夹具；调查只使用真实摇杆输入和显式收据。离线结算必须不动、不领。
const Fixture := preload("res://tests/test_recovery_integration.gd")
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const Policy := preload("res://systems/progress/offline_policy.gd")
const START := 1700000000
const EXPECTED := 20
var passed := 0
var failed := 0
var waiting := {}


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	sim = Fixture.exhausted()
	if _check("真实耗尽世界开启手动调查", sim != null and _view().get("available", false)
			and sim.state.industry.coins == 0 and sim.snapshot().ecology.stock.is_empty()):
		grid.region = Rect2i(0, 0, sim.map.width, sim.map.height)
		grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
		grid.update()
		for y in sim.map.height:
			for x in sim.map.width:
				var pos := Vector2i(x, y)
				grid.set_point_solid(pos, sim.map.is_cell_blocked(pos))
		if _first() and _second():
			_unsafe_candidate(false)
			_unsafe_candidate(true)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if not failed and passed == EXPECTED else 1)


func _view() -> Dictionary:
	return sim.query({"kind": "recovery_order"})


func _visit(model: Simulation, quote: Dictionary) -> bool:
	return model.submit({"type": "survey_recovery", "payload": quote}).ok


func _reach() -> bool:
	var target := _view()
	if not _walk(target.target, target.range * 0.75):
		return false
	_step(Vector2.ZERO)
	return _view().ready and SaveManager.save(sim)


func _finish(job) -> Dictionary:
	for i in 200:
		if job.progress().phase != &"running":
			break
		job.pump()
	return job.progress()


func _digest() -> String:
	return FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))


func _first() -> bool:
	if not _check("只走到第一点不自动记账", _reach() and _view().stage == 0):
		return false
	var digest := _digest()
	var stopped := Settlement.new()
	_check("取消离线不签收、不写盘", stopped.begin(1, START + 10).phase == &"running"
		and stopped.cancel().phase == &"cancelled" and digest == _digest())
	var stale := Simulation.new()
	var competing := Settlement.new()
	var tick := sim.state.tick
	if not _check("同槽同一步内玩家先完成首点并保存", SaveManager.load_into(stale)
			and competing.begin(1, START + 1).phase == &"running" and _visit(sim, _view().quote)
			and sim.state.tick == tick and _view().stage == 1 and SaveManager.save(sim)):
		return false
	digest = _digest()
	var result := _finish(competing)
	_check("旧离线候选同槽同 tick 也不得覆盖新调查", result.phase == &"failed"
		and result.report.is_empty() and result.simulation == null and digest == _digest())
	if not _check("更早的普通存档也不能撤回首点", not SaveManager.save(stale) and digest == _digest()):
		return false
	var again := SaveManager.start_slot(1, "continue")
	if not _check("首点冷读仅恢复委托，不给现金或苗种", again.ok and again.simulation.state.industry.coins == 0
			and again.simulation.snapshot().recovery.first_tick == tick and again.simulation.snapshot().ecology.stock.is_empty()):
		return false
	sim = again.simulation
	return true


func _second() -> bool:
	if not _check("到达第二点仍须确认", _reach() and _view().stage == 1 and _view().ready):
		return false
	var quote: Dictionary = _view().quote
	_step(Vector2.ZERO)
	if not _check("同一地点跨步的旧确认无效", not _visit(sim, quote) and _view().ready and SaveManager.save(sim)):
		return false
	waiting = sim.snapshot()
	var at: Vector2 = sim.state.robot.pos
	quote = _view().quote
	var job := Settlement.new()
	job.begin(1, START + 60)
	var row := _finish(job)
	if not _check("次点原地离线一分钟，位置、调查、库存与币全部保持", row.phase == &"done"
			and row.report.coin_delta == 0 and row.simulation.state.industry.coins == 0
			and row.simulation.state.robot.pos == at and row.simulation.state.tick == waiting.tick + 1800
			and row.simulation.snapshot().recovery == waiting.recovery and row.simulation.snapshot().ecology.stock.is_empty()):
		return false
	sim = row.simulation
	var stale := Simulation.new()
	_check("重新激活世界不能重放离线前确认", not _visit(sim, quote) and _view().ready and SaveManager.load_into(stale))
	var q: Dictionary = _view().quote
	if not _check("仅玩家确认后发缺额苗种，无币无材料", _visit(sim, q) and not _visit(sim, q)
			and sim.snapshot().ecology.stock == Fixture.GRANT and sim.state.industry.coins == 0
			and sim.state.materials == stale.state.materials and SaveManager.save(sim)):
		return false
	var digest := _digest()
	stale.advance_to(stale.state.tick + 1)
	SaveManager._checked.clear()
	if not _check("号称步号更晚的旧世界也不得重置已领取", not SaveManager.save(stale) and digest == _digest()):
		return false
	if not _check("同一首点的另一结算时刻不得覆盖首次实领凭据",
			_visit(stale, stale.query({"kind": "recovery_order"}).quote) and not SaveManager.save(stale) and digest == _digest()):
		return false
	var reopened := Settlement.new().begin(1, START + 60)
	_check("同刻重开不重复发放", reopened.phase == &"done" and reopened.report.is_empty()
		and reopened.simulation.snapshot().recovery.stage == 2 and reopened.simulation.snapshot().ecology.stock == Fixture.GRANT)
	var after := Settlement.new()
	after.begin(1, START + 61)
	row = _finish(after)
	_check("已领取后离线仍无额外收入", row.phase == &"done" and row.report.coin_delta == 0
		and row.simulation.snapshot().ecology.stock == Fixture.GRANT and row.simulation.snapshot().recovery == sim.snapshot().recovery)
	var fresh := SaveManager.start_slot(1, "replace", sim.state.world_seed)
	_check("主动替换允许同一种子开新局", fresh.ok and fresh.simulation.snapshot().recovery == Fixture.EMPTY)
	var restored := SaveManager.start_slot(1, "restore")
	_check("撤销替换取回已领取的苗与原凭据", restored.ok and restored.simulation.snapshot().recovery == sim.snapshot().recovery
		and restored.simulation.snapshot().ecology.stock == Fixture.GRANT)
	return true


## 边界层回归：隔离候选若被错误地当成在线世界，即便步数正确也不能结算玩家操作。
func _unsafe_candidate(movement: bool) -> void:
	SaveManager.use_test_directory()
	var source := Simulation.new()
	if not source.restore(waiting).ok or not SaveManager.save(source):
		_check("恢复待确认的次点夹具", false)
		return
	var before := _digest()
	var opened := SaveManager.prepare_continue(1, START + 1)
	var model: Simulation = opened.simulation
	var plan := Policy.plan(START, START + 1, source.state.tick)
	var ticket := {"ok": true, "source": opened.source, "plan": plan, "tick": plan.target_tick}
	if movement:
		var move := {"type": "set_move_input", "payload": {"direction": Vector2.RIGHT}}
		var denied := model.submit(move)
		var unchanged: bool = model.state.robot.pos == source.state.robot.pos and model.state.tick == source.state.tick
		model.advance_to(plan.target_tick)
		unchanged = unchanged and model.state.robot.pos == source.state.robot.pos and model.state.tick == source.state.tick
		# A separate online model proves the input really can move at this exact location.
		var player := Simulation.new()
		var online: bool = player.restore(waiting).ok and player.submit(move).ok
		if online:
			player.advance_to(plan.target_tick)
		if denied.ok or not unchanged or not online or player.state.robot.pos == source.state.robot.pos \
				or not model._advance_automation(source.state.tick, plan.target_tick).ok:
			_check("离线候选拒绝真实可行的驾驶，自动钟仍可推进", false)
			return
		# Inject only the observed coordinate into this test-private candidate to test the write guard.
		model.state.robot.pos = player.state.robot.pos
	else:
		if not model._advance_automation(source.state.tick, plan.target_tick).ok:
			_check("隔离候选推进失败", false)
			return
		_visit(model, model.query({"kind": "recovery_order"}).quote)
	var changed: bool = model.state.robot.pos != source.state.robot.pos if movement else model.snapshot().recovery != waiting.recovery
	var committed: bool = SaveManager.commit_continue(ticket, model).ok
	if not changed or committed:
		print("候选：移动=", movement, " 状态确实改变=", changed, " 提交成功=", committed)
	_check("不得借离线票提交" + ("玩家位移" if movement else "手动调查"),
		changed and not committed and before == _digest())
