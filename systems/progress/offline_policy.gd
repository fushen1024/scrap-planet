extends RefCounted

## G11 / 07.1：只规划一次离线窗口，不读系统时钟、不运行模拟、不发放资源。
const Rules := preload("res://data/collection_rules.gd")
## 用户的新离线结算窗口；冷读档与前台恢复共用同一份计划。
const CREDIT_SECONDS := 2 * 60 * 60
## 独立于用户上限的内部模拟边界，维持大跨度内核的兼容与校验。
const MAX_SECONDS := 12 * 60 * 60
# 与 SaveManager._summary 的 Unix 秒范围、SaveCodec._player 的 tick 上限一致。
const MAX_WALL_TIME := 253402300799
const MAX_TICK := 2147483647


## 时间由调用方以整数秒传入。仅 null 表示旧档缺少基准；损坏字段不能冒充首次打开。
## 成功时 target_tick 是绝对步号。未来只推进自动系统，沿用在线事件顺序与随机状态；
## 不能直接调用含玩家移动、吸附和过闸的 advance_to，也不能将各系统产量直接乘时长。
static func plan(last_wall_time: Variant, now: Variant, sim_tick: Variant) -> Dictionary:
	if not _integer(now, 1, MAX_WALL_TIME):
		return {"ok": false, "code": &"invalid_now"}
	if last_wall_time != null and not _integer(last_wall_time, 1, MAX_WALL_TIME):
		return {"ok": false, "code": &"invalid_last_wall_time"}
	if not _integer(sim_tick, 0, MAX_TICK):
		return {"ok": false, "code": &"invalid_tick"}

	var current := int(now)
	var previous := current if last_wall_time == null else int(last_wall_time)
	var elapsed := maxi(0, current - previous)
	var credited := mini(CREDIT_SECONDS, elapsed)
	var target := int(sim_tick) + credited * Rules.STEPS_PER_SECOND
	if target > MAX_TICK:
		return {"ok": false, "code": &"tick_overflow"}

	var code := &"ok"
	if last_wall_time == null:
		code = &"initialize"
	elif current < previous:
		code = &"rollback"
	return {
		"ok": true, "code": code,
		"last_wall_time": null if last_wall_time == null else previous,
		# 只截断可计入的时长，不截断时间戳；超出的时间不可在下一次打开时补算。
		"checkpoint": maxi(current, previous),
		"base_tick": int(sim_tick), "target_tick": target,
		"elapsed_seconds": elapsed, "credited_seconds": credited, "capped": elapsed > credited,
	}


## 仅检查前置条件，不代替事务。调用方须锁定同一槽位与代次，从权威存档复核基线，
## 原子写入候选世界与 checkpoint，成功后才能显示报告。写入失败则丢弃候选，原档可重试。
static func can_commit(claim: Variant, current_wall_time: Variant, current_tick: Variant,
		candidate_tick: Variant) -> bool:
	if not claim is Dictionary or not _integer(candidate_tick, 0, MAX_TICK):
		return false
	var expected := plan(current_wall_time, claim.get("checkpoint"), current_tick)
	return expected.ok and expected.checkpoint != expected.last_wall_time \
		and expected.target_tick == int(candidate_tick) and claim == expected


## JSON 会将整数读作浮点值。先检查范围，再转换，避免非有限值与大整数溢出。
static func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and is_finite(float(value)) \
		and value >= low and value <= high and value == int(value)
