extends RefCounted

## G08 / 05.3：保留原回收、制造任务的整步 remaining（向上取整）。
## 只有部分完成的步才含 work_credit；未完成工作量 = remaining × SCALE − work_credit。
const Grid := preload("res://core/power_grid.gd")
const SCALE := Grid.WORK_SCALE


## 只在本步参与供电的在制任务上调用一次。返回 -1 表示拒绝且不修改，0 表示刚刚完成。
## 调用方随后原子结算产物并清除任务；超出本批的配额不能给下一批复用。
static func advance(job: Dictionary, work_units: Variant) -> int:
	if job.is_read_only() or not work_units is int or work_units < 0 or work_units > SCALE:
		return -1
	var left := _units(job, Grid.LIMIT, true)
	if left < 1:
		return -1
	if work_units == 0:
		return int(job.remaining)
	return _store(job, Grid.remaining(left, work_units))


## 用于恢复非空任务。只返回规范的计时字段，空字典表示失败；
## 费用、预留和图纸另行校验。旧版本必须传 false，拒绝夹带新字段。
static func decode(job: Variant, duration: int, allow_partial: bool) -> Dictionary:
	if not job is Dictionary or duration < 1 or duration > Grid.LIMIT:
		return {}
	var left := _units(job, duration, allow_partial)
	if left < 1:
		return {}
	var result := {}
	_store(result, left)
	return result


static func _units(job: Dictionary, duration: int, allow_partial: bool) -> int:
	var steps = job.get("remaining")
	if not _integer(steps, duration):
		return -1
	var total := int(steps) * SCALE
	if not job.has("work_credit"):
		return total
	if not allow_partial or not _integer(job.work_credit, SCALE - 1):
		return -1
	return total - int(job.work_credit)


@warning_ignore("integer_division")
static func _store(job: Dictionary, left: int) -> int:
	var steps := (left + SCALE - 1) / SCALE
	var credit := steps * SCALE - left
	job.remaining = steps
	if credit == 0:
		job.erase("work_credit")
	else:
		job.work_credit = credit
	return steps


static func _integer(value: Variant, high: int) -> bool:
	return (value is int or value is float) and value >= 1 and value <= high and value == int(value)
