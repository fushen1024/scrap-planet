extends SceneTree

## 07.1：仅检验离线时间窗口和提交前置条件，不操作存档或运行模拟。
const Policy := preload("res://systems/progress/offline_policy.gd")
const START := 1700000000
var passed := 0
var failed := 0


func _init() -> void:
	_windows()
	_monotonic()
	_bounds()
	_commit_guard()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)


func _windows() -> void:
	# 固定步长 30 Hz；用手算的绝对目标步检查上限和偏移。
	for row in [
		[0, 0, 19, false],
		[1, 1, 49, false],
		[43199, 43199, 1295989, false],
		[43200, 43200, 1296019, false],
		[43201, 43200, 1296019, true],
		[86400, 43200, 1296019, true],
	]:
		var next := Policy.plan(START, START + row[0], 19)
		_check("离开 %d 秒：时长、上限与绝对目标步" % row[0], next.ok
			and next.elapsed_seconds == row[0] and next.credited_seconds == row[1]
			and next.base_tick == 19 and next.target_tick == row[2] and next.capped == row[3]
			and next.last_wall_time == START and next.checkpoint == START + row[0])
	var parsed := Policy.plan(1700000000.0, 1700000001.0, 19.0)
	_check("JSON 整数浮点值不丢步", parsed.ok and parsed.target_tick == 49
		and parsed.target_tick is int and parsed.checkpoint is int)
	var first := Policy.plan(START, START + 7, 19)
	var second := Policy.plan(START + 7, START + 119, 229)
	var whole := Policy.plan(START, START + 119, 19)
	_check("上限内分段与整段目标步相同", first.ok and second.ok and whole.ok
		and first.target_tick == 229 and second.target_tick == 3589 and whole.target_tick == 3589)


func _monotonic() -> void:
	var initial := Policy.plan(null, START, 19)
	_check("无旧时间只初始化，不补产", initial.ok and initial.code == &"initialize"
		and initial.credited_seconds == 0 and initial.target_tick == 19
		and initial.checkpoint == START and Policy.can_commit(initial, null, 19, 19))
	var rewind := Policy.plan(START, START - 600, 19)
	_check("回拨不倒扣、不降低已有时间", rewind.ok and rewind.code == &"rollback"
		and rewind.elapsed_seconds == 0 and rewind.credited_seconds == 0
		and rewind.checkpoint == START and rewind.target_tick == 19)
	_check("回拨不可提交", not Policy.can_commit(rewind, START, 19, 19))
	var same := Policy.plan(START, START, 19)
	_check("回到原时刻没有第二份收益", same.ok and same.credited_seconds == 0
		and not Policy.can_commit(same, START, 19, 19))
	var capped := Policy.plan(START, START + 86400, 19)
	_check("超限时间随本次提交耗尽", capped.ok and capped.checkpoint == START + 86400
		and Policy.can_commit(capped, START, 19, 1296019))
	if capped.ok:
		var reopened := Policy.plan(capped.checkpoint, START + 86400, capped.target_tick)
		var later := Policy.plan(capped.checkpoint, START + 86401, capped.target_tick)
		_check("重复打开不补第二个 12 小时", reopened.ok and reopened.target_tick == 1296019
			and not Policy.can_commit(reopened, capped.checkpoint, capped.target_tick, 1296019))
		_check("超限后只计新经过的一秒", later.ok and later.credited_seconds == 1
			and later.target_tick == 1296049)


func _bounds() -> void:
	var bad_times := [false, true, "1700000000", {}, [], -1, 0, 1.5, NAN, INF, -INF,
		253402300800, 9223372036854775807]
	var bad_now := false
	var bad_previous := false
	for value in bad_times:
		var now := Policy.plan(START, value, 19)
		var previous := Policy.plan(value, START, 19)
		bad_now = bad_now or now.ok or now.code != &"invalid_now"
		bad_previous = bad_previous or previous.ok or previous.code != &"invalid_last_wall_time"
	_check("非法当前时刻不形成计划", not bad_now and not Policy.plan(START, null, 19).ok)
	_check("损坏的时间不能当成缺失时间初始化", not bad_previous)
	var span := Policy.plan(1, 253402300799, 0)
	_check("最大合法跨度先截断再换算", span.ok and span.elapsed_seconds == 253402300798
		and span.target_tick == 1296000 and span.checkpoint == 253402300799)
	var bad_tick := false
	for value in [null, true, "1", {}, [], -1, 1.5, NAN, INF, -INF, 2147483648, 9223372036854775807]:
		var invalid := Policy.plan(START, START + 1, value)
		bad_tick = bad_tick or invalid.ok or invalid.code != &"invalid_tick"
	_check("非法源步数不可推进", not bad_tick)
	var exact := Policy.plan(START, START + 1, 2147483617)
	_check("恰好落在存档步数上限", exact.ok and exact.target_tick == 2147483647)
	var overflow := Policy.plan(START, START + 1, 2147483618)
	_check("越过存档上限不截短、不回绕", not overflow.ok and overflow.code == &"tick_overflow")


func _commit_guard() -> void:
	var claim := Policy.plan(START, START + 1, 19)
	_check("候选恰好完成可提交", Policy.can_commit(claim, START, 19, 49))
	_check("未落盘可从同一基线重试", claim.ok and Policy.plan(START, START + 1, 19) == claim)
	_check("已提交结果不可重放", not Policy.can_commit(claim, START + 1, 49, 49))
	_check("仅墙钟变更也使旧计划失效", not Policy.can_commit(claim, START + 1, 19, 49))
	_check("仅模拟步变更也使旧计划失效", not Policy.can_commit(claim, START, 20, 49))
	_check("少跑与多跑一步均拒绝", not Policy.can_commit(claim, START, 19, 48)
		and not Policy.can_commit(claim, START, 19, 50))
	_check("非法候选步拒绝", not Policy.can_commit(claim, START, 19, 49.5)
		and not Policy.can_commit(claim, START, 19, NAN)
		and not Policy.can_commit(claim, START, 19, "49"))
	var tampered := claim.duplicate()
	tampered.credited_seconds = 100
	_check("篡改计时时长、缺项与损坏计划均拒绝", not Policy.can_commit(tampered, START, 19, 49)
		and not Policy.can_commit({}, START, 19, 49) and not Policy.can_commit(null, START, 19, 49))
