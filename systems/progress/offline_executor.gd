extends RefCounted

## G11 / 07.1：单次窗口的协作式调度器。无系统时钟、游戏对象、磁盘访问或奖励发放。
## 调用方独占隔离的候选世界；每帧主动调用一次 pump，失败或取消须丢弃整个候选。
## 内核 advance(first, last) 只处理 (first, last] 的自动事件，返回 {ok: true, tick: last}
## 或 {ok: false, code: ...}。回调本身须有界，不得绑定在线的 Simulation.advance_to。
const Policy := preload("res://systems/progress/offline_policy.gd")
const DEFAULT_SLICE_TICKS := 8
const MAX_SLICE_TICKS := 120

var _phase := &"new"
var _code := &"ok"
var _window := {}
var _source := {}
var _advance := Callable()
var _budget := 0
var _tick := 0
var _calling := false


## 由存储层提供已核验的槽位身份。revision 标识源档内容（如经核验的文件摘要），
## 因为在同一秒、同一步内也可能发生交易。不能单凭世界种子或时间判定来源。
static func _valid_source(value: Variant) -> bool:
	return value is Dictionary and value.size() == 5 \
		and value.get("slot") is int and value.slot > 0 and value.slot <= SaveManager.SLOT_COUNT \
		and value.get("generation") is int and value.generation >= 0 \
		and value.get("revision") is String and value.revision.length() <= 128 and not value.revision.strip_edges().is_empty() \
		and value.has("last_wall_time") and (value.last_wall_time == null or value.last_wall_time is int) \
		and value.get("tick") is int


func progress() -> Dictionary:
	return {"ok": _phase in [&"running", &"skipped", &"ready", &"taken"], "phase": _phase, "code": _code,
		"tick": _tick, "checkpoint": _window.get("checkpoint"), "completed_ticks": _tick - _window.get("base_tick", 0),
		"total_ticks": _window.get("target_tick", 0) - _window.get("base_tick", 0)}


func _stop(phase: StringName, code: StringName) -> Dictionary:
	_phase = phase
	_code = code
	_advance = Callable()
	return progress()


func _deny(code: StringName) -> Dictionary:
	return {"ok": false, "phase": _phase, "code": code}


func begin(plan: Variant, source: Variant, advance: Variant, budget: Variant = DEFAULT_SLICE_TICKS) -> Dictionary:
	if _phase != &"new":
		return _deny(&"already_started")
	if not _valid_source(source):
		return _stop(&"failed", &"invalid_source")
	if not budget is int or budget < 1 or budget > MAX_SLICE_TICKS:
		return _stop(&"failed", &"invalid_budget")
	if not plan is Dictionary:
		return _stop(&"failed", &"invalid_plan")
	# 只接收 Policy 生成的完整规范化窗口。回拨的原始 now 不保存；其唯一合法结果是零工作、不可提交。
	var expected := Policy.plan(source.last_wall_time, plan.get("checkpoint"), source.tick)
	if expected.ok and is_same(plan.get("code"), &"rollback") and expected.last_wall_time != null \
			and expected.last_wall_time > 1 and expected.checkpoint == expected.last_wall_time:
		expected.code = &"rollback"
	if not expected.ok or expected != plan:
		return _stop(&"failed", &"invalid_plan")
	_window = expected
	_source = source.duplicate()
	_tick = _window.base_tick
	if _window.checkpoint == _window.last_wall_time:
		return _stop(&"skipped", _window.code)
	if _tick == _window.target_tick:
		return _stop(&"ready", _window.code)
	if not advance is Callable or not advance.is_valid() or advance.get_argument_count() != 2:
		return _stop(&"failed", &"invalid_kernel")
	_budget = budget
	_advance = advance
	_phase = &"running"
	return progress()


## 一次调用只发出一片，不递归、不自行排队。上限是模拟步数，不是设备耗时保证。
func pump(source: Variant) -> Dictionary:
	return _dispatch(source, mini(_tick + _budget, _window.get("target_tick", _tick)), _advance)


## 只用于内核已证明没有逐步工作的一段时间。回调仍须复核每条空闲条件与下个事件边界，
## 直接跳钟一次，绝不能用这个入口扩大普通逐步模拟的预算。
func jump_idle(source: Variant, target: Variant, jump: Callable) -> Dictionary:
	if _phase != &"running":
		return _deny(&"not_running")
	if not target is int or target <= _tick or target > _window.target_tick \
			or not jump.is_valid() or jump.get_argument_count() != 2:
		return _stop(&"failed", &"invalid_jump")
	return _dispatch(source, target, jump)


func _dispatch(source: Variant, target: int, step: Callable) -> Dictionary:
	if _phase != &"running":
		return _deny(&"not_running")
	if _calling:
		return _stop(&"failed", &"reentrant")
	if not _valid_source(source) or source != _source:
		return _stop(&"failed", &"stale_source")
	if not step.is_valid():
		return _stop(&"failed", &"invalid_kernel")
	_calling = true
	var result: Variant = step.call(_tick, target)
	_calling = false
	if _phase != &"running":
		return progress()
	if not result is Dictionary or not result.get("ok") is bool:
		return _stop(&"failed", &"invalid_receipt")
	if not result.ok:
		var reason = result.get("code")
		if reason is StringName and reason != &"" and reason != &"ok":
			return _stop(&"failed", reason)
		return _stop(&"failed", &"kernel_failed")
	if not result.get("tick") is int or result.tick != target:
		return _stop(&"failed", &"invalid_receipt")
	_tick = target
	if _tick == _window.target_tick:
		return _stop(&"ready", &"ok")
	return progress()


func cancel() -> Dictionary:
	if _phase != &"running" and _phase != &"ready":
		return _deny(&"not_cancellable")
	return _stop(&"cancelled", &"cancelled")


## 仅一次性移交校验过的候选元数据，并非入账。调用方仍须在同槽位事务锁内重读核对
## source，原子写入候选世界与 checkpoint，成功后才能显示报告。失败须从原档重新开始。
func take_candidate(source: Variant, candidate_tick: Variant) -> Dictionary:
	if _phase != &"ready":
		return _deny(&"not_ready")
	if not _valid_source(source) or source != _source:
		return _stop(&"failed", &"stale_source")
	if not candidate_tick is int or candidate_tick != _tick \
			or not Policy.can_commit(_window, _source.last_wall_time, _source.tick, candidate_tick):
		return _stop(&"failed", &"invalid_candidate")
	_phase = &"taken"
	return {"ok": true, "phase": _phase, "code": _code, "tick": _tick,
		"source": _source.duplicate(), "plan": _window.duplicate()}
