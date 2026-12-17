extends RefCounted

## 一次继续或前台恢复对应一个结算实例。SaveManager 准备独立世界；只有完成受保护的写盘/激活后
## 才把该世界移交给场景。UI 只看进度，取消、切档或任何失败均丢弃整个候选。
const Policy := preload("res://systems/progress/offline_policy.gd")
const Executor := preload("res://systems/progress/offline_executor.gd")
const Report := preload("res://systems/progress/offline_report.gd")
const FRAME_USEC := 4500
const MAX_SLICES := 64

var _executor := Executor.new()
var _ledger := Report.new()
var _candidate: Simulation
var _source := {}
var _plan := {}
var _phase := &"new"
var _code := &"ok"
var _error := ""
var _report := {}
var _resuming := false


func progress() -> Dictionary:
	var done := _phase == &"done" or _phase == &"skipped"
	var work := _executor.progress()
	return {"ok": _phase == &"running" or done, "phase": _phase, "code": _code, "error": _error,
		"completed_ticks": work.completed_ticks, "total_ticks": work.total_ticks,
		"credited_seconds": _plan.get("credited_seconds", 0), "capped": _plan.get("capped", false),
		"simulation": _candidate if done else null, "report": _report.duplicate(true) if done else {},
		"archive": {}}


func _stop(code: StringName, message: String) -> Dictionary:
	_executor.cancel()
	_candidate = null
	_ledger = null
	_phase = &"cancelled" if code == &"cancelled" else &"failed"
	_code = code
	_error = message
	return progress()


func cancel() -> Dictionary:
	if _phase != &"running":
		return progress()
	return _stop(&"cancelled", "")


func begin(slot: int, now: Variant = null) -> Dictionary:
	if _phase != &"new":
		return progress()
	var opened := SaveManager.prepare_continue(slot, now)
	if not opened.ok:
		return _stop(&"open_failed", opened.error)
	return _begin(opened)


## 同进程只认暂停时签发的一次性凭证。零秒与回拨已由存储层释放原会话，
## 不重新激活槽位、不增加代次、不发报告。正秒只把受保护的独立候选交给共用内核。
func begin_resume(sim: Simulation, lease: Variant, now: Variant = null) -> Dictionary:
	if _phase != &"new":
		return progress()
	_resuming = true
	var opened := SaveManager.prepare_resume(sim, lease, now)
	if not opened.ok:
		return _stop(opened.get("code", &"stale_source"), opened.error)
	if opened.skip:
		_candidate = sim
		_ledger = null
		_phase = &"skipped"
		_code = opened.code
		return progress()
	if opened.simulation == sim or opened.simulation.state == sim.state:
		return _stop(&"stale_source", "无法安全恢复，请重新选择")
	return _begin(opened)


func _begin(opened: Dictionary) -> Dictionary:
	_source = opened.source.duplicate()
	_candidate = opened.simulation
	_plan = Policy.plan(_source.last_wall_time, opened.now, _source.tick)
	if not _plan.ok:
		return _stop(_plan.code, "时间异常，已保留原档")
	if _resuming and _plan.credited_seconds <= 0:
		return _stop(&"stale_source", "无有效恢复时段，请重新选择")
	_code = _plan.code
	var work := _executor.begin(_plan, _source, _advance, Simulation.OFFLINE_SLICE)
	if not work.ok:
		return _stop(work.code, "离线时间校验失败，已保留原档")
	if work.phase == &"skipped":
		return _publish(SaveManager.activate_continue(_source, _candidate))
	if work.phase == &"ready":
		return _commit()
	_phase = &"running"
	_ledger.begin(_candidate, _plan)
	return progress()


func _record(result: Dictionary) -> Dictionary:
	if result.ok and not result.events.is_empty():
		_ledger.record(result.events)
	return result


func _advance(first: int, last: int) -> Dictionary:
	return _record(_candidate._advance_automation(first, last))


func _idle(first: int, last: int) -> Dictionary:
	return _record(_candidate._advance_idle(first, last))


## 单调计时仅限调度本帧的计算量，不参与产出。最大超出预算的工作是一片，
## 常规片不超过 32 步；空闲片由模拟内核复核资格，不能跨越任何待执行交易。
func pump() -> Dictionary:
	if _phase != &"running":
		return progress()
	if SaveManager.current_generation() != _source.generation:
		return _stop(&"stale_source", "存档已切换，请重新选择")
	var started := Time.get_ticks_usec()
	# 第一个活动帧仅发一片，给进度提示与取消操作留出一帧。
	var slices := 1 if _candidate.state.tick == _plan.base_tick else MAX_SLICES
	for _i in slices:
		var horizon := _candidate._automation_idle_until(_plan.target_tick)
		var work: Dictionary
		if horizon > _candidate.state.tick:
			work = _executor.jump_idle(_source, horizon, _idle)
		else:
			work = _executor.pump(_source)
		if not work.ok:
			return _stop(work.code, "离线推进中止，已保留原档")
		if work.phase == &"ready":
			return _commit()
		if Time.get_ticks_usec() - started >= FRAME_USEC:
			break
	return progress()


func _commit() -> Dictionary:
	var ticket := _executor.take_candidate(_source, _candidate.state.tick)
	if not ticket.ok:
		return _stop(ticket.code, "进度不一致，已保留原档")
	return _publish(SaveManager.commit_continue(ticket, _candidate, _ledger.ending_event()))


func _publish(result: Dictionary) -> Dictionary:
	if not result.ok:
		var code: StringName = result.get("code", &"commit_failed") if _resuming else &"commit_failed"
		return _stop(code, result.error)
	_candidate = result.simulation
	if _plan.credited_seconds > 0:
		_report = _ledger.finish(_candidate)
	_ledger = null
	_phase = &"done"
	# 首通档案仅由成功提交的这一帧交付；轮询历史进度、取消和重复 pump 均不会重播。
	var published := progress()
	published.archive = result.get("archive", {})
	return published
