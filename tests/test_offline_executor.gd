extends SceneTree

## 只证明切片边界和单次候选交接。Probe 记录算术序列，不模拟产出、不打开存档。
const Policy := preload("res://systems/progress/offline_policy.gd")
const PATH := "res://systems/progress/offline_executor.gd"
const EXPECTED := 27
const START := 1700000000
var runner: Script
var passed := 0
var failed := 0


class Probe extends RefCounted:
	var tick := 19
	var checksum := 0
	var calls := 0
	var largest := 0

	func run(first: int, last: int) -> Dictionary:
		if tick != first or first >= last:
			return {"ok": false, "code": &"discontinuity"}
		calls += 1
		largest = maxi(largest, last - first)
		# 绝对步号 (first, last] 的等差和，可验证分片无重叠或间隙。
		checksum += ((first + last + 1) * (last - first)) >> 1
		tick = last
		return {"ok": true, "tick": tick}


class Disposable extends Object:
	func run(_first: int, last: int) -> Dictionary:
		return {"ok": true, "tick": last}


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)


func _source() -> Dictionary:
	return {"slot": 1, "generation": 2, "revision": "world-A", "last_wall_time": START, "tick": 19}


func _plan() -> Dictionary:
	return Policy.plan(START, START + 1, 19)


func _zero() -> void:
	var probe := Probe.new()
	for offset in [0, -180]:
		var job = runner.new()
		var window := Policy.plan(START, START + offset, 19)
		var status: Dictionary = job.begin(window, _source(), probe.run)
		_check("同刻或回拨 %d 秒不运行、没有候选" % offset, status.ok and status.phase == &"skipped"
			and status.checkpoint == START and not job.take_candidate(_source(), 19).ok and probe.calls == 0)
	var first = runner.new()
	var old := _source().merged({"last_wall_time": null}, true)
	var initial := Policy.plan(null, START, 19)
	var phase: Dictionary = first.begin(initial, old, Callable())
	var ticket: Dictionary = first.take_candidate(old, 19)
	_check("首次仅初始化时间，不调用内核", phase.phase == &"ready" and ticket.ok
		and ticket.plan == initial and ticket.tick == 19 and probe.calls == 0)
	_check("初始化候选也只能交接一次", not first.take_candidate(old, 19).ok)


func _bounds() -> void:
	var probe := Probe.new()
	var refused := true
	for budget in [null, true, 0, -1, 1.5, 121, INF, NAN, 9223372036854775807]:
		var job = runner.new()
		refused = refused and not job.begin(_plan(), _source(), probe.run, budget).ok
	_check("非法预算不会绕过 120 步硬上限", refused and probe.calls == 0)
	refused = true
	for window in [null, {}, Policy.plan(START, START + 1, 2147483618),
			_plan().merged({"target_tick": 80}, true), _plan().merged({"credited_seconds": 30}, true),
			_plan().merged({"capped": true}, true), _plan().merged({"checkpoint": START + 2}, true)]:
		var job = runner.new()
		refused = refused and not job.begin(window, _source(), probe.run).ok
	_check("计划损坏、改算步数和越界均不启动", refused and probe.calls == 0)
	refused = true
	for bad in [{"slot": 0}, {"slot": 4}, {"generation": false}, {"revision": ""}, {"tick": 18},
			{"last_wall_time": START + 1}, {"extra": 1}]:
		var job = runner.new()
		refused = refused and not job.begin(_plan(), _source().merged(bad, true), probe.run).ok
	_check("身份缺失、非法、源时刻或源步不符拒绝", refused and probe.calls == 0)
	var missing = runner.new()
	var wrong = runner.new()
	var one_argument := func(_target): return []
	_check("有工作量时拒绝空内核和单参推进器", not missing.begin(_plan(), _source(), Callable()).ok
		and not wrong.begin(_plan(), _source(), one_argument).ok)
	var expired = runner.new()
	var worker := Disposable.new()
	expired.begin(_plan(), _source(), worker.run)
	worker.free()
	_check("候选已释放，不调用失效回调", expired.pump(_source()).code == &"invalid_kernel"
		and not expired.take_candidate(_source(), 49).ok)


func _parity() -> void:
	var window := Policy.plan(START, START + 37, 19)
	for budget in [1, 7, 120]:
		var job = runner.new()
		var probe := Probe.new()
		var result: Dictionary = job.begin(window, _source(), probe.run, budget)
		for _i in ceili(1110.0 / budget):
			result = job.pump(_source())
		var ticket: Dictionary = job.take_candidate(_source(), probe.tick)
		_check("%d 步分片和整段完全一致，尾片不超发" % budget, ticket.ok and ticket.plan == window
			and result.completed_ticks == 1110 and result.total_ticks == 1110 and result.phase == &"ready"
			and probe.calls == ceili(1110.0 / budget) and probe.largest == budget and probe.tick == 1129
			and probe.checksum == (20 + 1129) * 555)
	var job = runner.new()
	var probe := Probe.new()
	probe.tick = Policy.MAX_TICK - 1296000
	var source := _source().merged({"last_wall_time": 1, "tick": probe.tick}, true)
	var capped := Policy.plan(1, Policy.MAX_WALL_TIME, probe.tick)
	job.begin(capped, source, probe.run, 120)
	for _i in 10800:
		job.pump(source)
	var ticket: Dictionary = job.take_candidate(source, probe.tick)
	_check("最大合法跨度只计 12 小时，目标恰好到 32 位上界", ticket.ok and ticket.plan.capped
		and ticket.plan.checkpoint == Policy.MAX_WALL_TIME and ticket.tick == Policy.MAX_TICK
		and probe.calls == 10800 and probe.checksum == (source.tick + Policy.MAX_TICK + 1) * 648000)
	var reopened := Policy.plan(ticket.plan.checkpoint, Policy.MAX_WALL_TIME, ticket.tick)
	_check("持久层若已经提交同一基线，重开无第二份候选", reopened.target_tick == ticket.tick
		and not Policy.can_commit(ticket.plan, reopened.last_wall_time, reopened.base_tick, ticket.tick))


func _failures() -> void:
	var ok := true
	for answer in [null, 27, {}, {"ok": 1, "tick": 27}, {"ok": true, "tick": 26},
			{"ok": true, "tick": 28}, {"ok": true, "tick": 27.0}, {"ok": true, "tick": NAN}]:
		var job = runner.new()
		job.begin(_plan(), _source(), func(_a, _b): return answer)
		var result: Dictionary = job.pump(_source())
		ok = ok and not result.ok and result.phase == &"failed" and result.completed_ticks == 0 \
			and not job.take_candidate(_source(), 49).ok
	_check("错误回执、非整数、少步和越界不产生候选", ok)
	var failed_job = runner.new()
	var callback := func(a, b):
		return {"ok": true, "tick": b} if a == 19 else {"ok": false, "code": &"blocked_kernel"}
	failed_job.begin(_plan(), _source(), callback)
	failed_job.pump(_source())
	var failure: Dictionary = failed_job.pump(_source())
	_check("中途失败保留故障位置，绝不重复派发", not failure.ok and failure.code == &"blocked_kernel"
		and failure.completed_ticks == 8 and not failed_job.pump(_source()).ok
		and not failed_job.take_candidate(_source(), 49).ok)
	var probe := Probe.new()
	var job = runner.new()
	job.begin(_plan(), _source(), probe.run)
	job.pump(_source())
	job.cancel()
	_check("取消后不再调用内核，丢弃未交接候选", job.progress().phase == &"cancelled"
		and not job.pump(_source()).ok and probe.calls == 1 and not job.take_candidate(_source(), 49).ok)
	var final_job = runner.new()
	var other := Probe.new()
	final_job.begin(_plan(), _source(), other.run, 30)
	final_job.pump(_source())
	_check("切片已跑完但尚未交接时仍可取消", final_job.cancel().phase == &"cancelled"
		and not final_job.take_candidate(_source(), 49).ok)
	var during = runner.new()
	var cancel_step := func(_a, b):
		during.cancel()
		return {"ok": true, "tick": b}
	during.begin(_plan(), _source(), cancel_step, 30)
	_check("回调中取消不会被成功回执覆盖", during.pump(_source()).phase == &"cancelled"
		and not during.take_candidate(_source(), 49).ok)
	var reentry = runner.new()
	var source := _source()
	var nested := func(_a, b):
		reentry.pump(source)
		return {"ok": true, "tick": b}
	reentry.begin(_plan(), source, nested, 30)
	_check("禁止嵌套派发同一片", reentry.pump(source).phase == &"failed"
		and not reentry.take_candidate(source, 49).ok)


func _identity() -> void:
	var ok := true
	for changed in [{"slot": 2}, {"generation": 3}, {"revision": "world-B"}, {"tick": 20}, {"last_wall_time": START + 1}]:
		var probe := Probe.new()
		var job = runner.new()
		job.begin(_plan(), _source(), probe.run)
		job.pump(_source())
		var stale := _source().merged(changed, true)
		ok = ok and not job.pump(stale).ok and probe.calls == 1 and not job.pump(_source()).ok
		var ready = runner.new()
		var copy := Probe.new()
		ready.begin(_plan(), _source(), copy.run, 30)
		ready.pump(_source())
		ok = ok and not ready.take_candidate(stale, 49).ok and not ready.take_candidate(_source(), 49).ok
	_check("槽位、代次、同刻修订、时钟或步数变化均使候选永久作废", ok)
	var job = runner.new()
	var probe := Probe.new()
	var plan := _plan()
	var source := _source()
	var status: Dictionary = job.begin(plan, source, probe.run, 30)
	plan.target_tick = 999
	source.revision = "other"
	status.completed_ticks = 999
	_check("计划、基线与进度副本不可篡改内部计数", job.progress().total_ticks == 30
		and job.progress().completed_ticks == 0 and job.pump(_source()).tick == 49)
	_check("二次启动、候选步不符和失败后重试均拒绝", not job.begin(_plan(), _source(), probe.run).ok
		and not job.take_candidate(_source(), 48).ok and not job.take_candidate(_source(), 49).ok)
	var single = runner.new()
	var once := Probe.new()
	single.begin(_plan(), _source(), once.run, 30)
	_check("中途不能提前取出", not single.take_candidate(_source(), 49).ok)
	single.pump(_source())
	_check("只交接一次，不把已交接结果变成第二份", single.take_candidate(_source(), 49).ok
		and not single.take_candidate(_source(), 49).ok and not single.pump(_source()).ok and once.calls == 1)


func _frames() -> void:
	var probe := Probe.new()
	var job = runner.new()
	job.begin(_plan(), _source(), probe.run)
	await process_frame
	_check("没有主动派发时，经过一帧也不偷偷推进", probe.calls == 0)
	var ok := true
	for i in 4:
		var before := Engine.get_process_frames()
		await process_frame
		var progress: Dictionary = job.pump(_source())
		ok = ok and probe.calls == i + 1 and Engine.get_process_frames() > before \
			and progress.completed_ticks == mini(30, (i + 1) * 8)
	_check("每帧只派发一片，默认 8 步，尾片 6 步", ok and probe.tick == 49)


func _run() -> void:
	if ResourceLoader.exists(PATH):
		runner = load(PATH)
		_zero()
		_bounds()
		_parity()
		_failures()
		_identity()
		await _frames()
	else:
		_check("存在可独立调度的离线执行器", false)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))


func _init() -> void:
	call_deferred("_run")
