extends "res://tests/test_bearing_purchase.gd"

## 原图才带来源，不能用同名、样本或历史档案推定已购。损坏档与未来版的保护不同。
func _bad(raw: Dictionary, code := &"invalid_save") -> bool:
	var before := sim.snapshot()
	var reply := sim.restore(raw)
	return not reply.ok and reply.code == code and sim.snapshot() == before


func _write(file: String, row: Dictionary) -> bool:
	if not SaveManager.is_test_directory():
		return false
	var stream := FileAccess.open(SaveManager.path(file), FileAccess.WRITE)
	if stream == null:
		return false
	stream.store_string(JSON.stringify(row, "", true, true))
	stream.close()
	return true


func _protected(file: String) -> bool:
	var raw := sim.snapshot()
	raw.saved_at = 1700000000
	raw.last_wall_time = raw.saved_at
	var future := raw.merged({"schema_version": SaveManager.Migration.SWEEPER_SCHEMA + 1}, true)
	if not _write(SaveManager.SAVE, future if file == SaveManager.SAVE else raw) \
			or not _write(SaveManager.BACKUP, future if file == SaveManager.BACKUP else raw):
		return false
	var a := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	var b := FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP))
	return _bad(future, &"unsupported_save_version") and SaveManager.slots()[0].status == "future" \
		and not SaveManager.load_into(Simulation.new()) and not SaveManager.save(sim) \
		and FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) == a \
		and FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP)) == b


## Represent old roots without v42-only footprint, keeping the exact plan and history.
func _historical(data: Dictionary, version: int) -> Dictionary:
	var legacy := data.duplicate(true)
	legacy.schema_version = version
	legacy.unlocked_level = 1
	legacy.erase("visited")
	legacy.erase("waypoints")
	legacy.water.erase("diving")
	return legacy


func _migrations() -> void:
	if not _check(_prototype() and _command("manufacture", {"amounts": [3, 1, 0]}).ok
			and _command("blueprint", {"action": "save", "name": "同盟轴承"}).ok,
			"自制同名同配方作为旧档样本"):
		return
	var hand := sim.snapshot()
	# v37/v38 explicitly granted level one; preserve that history without granting another waypoint.
	var expected := hand.duplicate(true)
	expected.unlocked_level = 1
	for version in [37, 38]:
		var legacy := _historical(hand,version)
		var restored: bool = sim.restore(legacy).ok
		_check(restored and sim.snapshot() == expected
			and not sim.snapshot().production.plans.plan_1.has("source")
			and _price().is_empty(), "v%d 旧图照常使用，不补来源也不收重复购买费" % version)
	if not _check(_prototype() and _command("merchant_buy", _price()).ok, "正规交易生成首版"):
		return
	var plan := {"id": "plan_1", "rev": 1}
	_command("blueprint", plan.merged({"action": "start"}))
	sim.advance_to(13)
	var manual := _command("manufacture", {"target": "bearing", "amounts": [4, 1, 0]})
	if not _check(manual.ok and _command("blueprint", plan.merged({"action": "update"})).ok
			and _command("blueprint", {"action": "start", "id": "plan_1", "rev": 2}).ok
			and _command("blueprint", plan.merged({"action": "rename", "name": "重工"})).ok,
			"在制 V1 时实做、改名并预约 V2"):
		return
	var original := sim.snapshot()
	var clone := Simulation.new()
	if not _check(SaveManager.save(sim) and SaveManager.load_into(clone) and not SaveManager.recovered
			and clone.snapshot() == original and original.schema_version >= 39
			and original.production.plans.plan_1.source == {"sku": SKU, "tick": 0}
			and original.trade.version == 1, "v39 只存原图来源，零步购买、改名、预留、下一批与随机数可重开"):
		return
	var invalid := true
	for version in range(3, 39):
		invalid = invalid and _bad(_historical(original,version))
	_check(invalid, "v3 至 v38 不能夹带购买来源")
	var base: Dictionary = original.production.plans.plan_1.source
	invalid = true
	for shape in [null, true, 1, {}, [], {"sku": SKU}, {"tick": 0}, {"sku": "bearing", "tick": 0},
			{"sku": SKU, "tick": 1, "price": 1}, {"tick": 0, "sku": &"union_bearing"}]:
		var tampered := original.duplicate(true)
		tampered.production.plans.plan_1.source = shape
		invalid = invalid and _bad(tampered)
	for value in [null, -1, 14, true, 1.5, INF, NAN, [], {}, "1"]:
		var tampered := original.duplicate(true)
		tampered.production.plans.plan_1.source.tick = value
		invalid = invalid and _bad(tampered)
	_check(invalid, "来源须精确两键、合法货号与非未来整数时间")
	var alias := original.duplicate(true)
	invalid = true
	for row in [alias, alias.water, alias.production, alias.industry, alias.production.last, alias.production.job,
			alias.production.selected, alias.production.plans.plan_1.versions[1]]:
		row["source"] = base
		invalid = invalid and _bad(alias)
		row.erase("source")
	_check(invalid, "不能从根、水域、工业账、样本、队列与版本夹带来源")
	var local := original.duplicate(true)
	local.industry.production = original.production.duplicate(true)
	_check(_bad(local), "不能在工业账藏整套购图来源")
	local = original.duplicate(true)
	local.production.plans.plan_1.erase("source")
	local.production.plans.plan_1["purchase_source"] = base
	_check(_bad(local), "错误别名不能被静默丢弃")
	var fake := original.duplicate(true)
	fake.production.plans.plan_1.versions[0].amounts[0] = 4
	fake.production.job.cost.metal = 4
	_check(_bad(fake), "即使同步伪造了在制扣料，也不能更改商定原配方")
	fake = original.duplicate(true)
	fake.production.serial = 2
	fake.production.plans["plan_2"] = fake.production.plans.plan_1.duplicate(true)
	_check(_bad(fake), "同一配方不能同时拥有两张购买原图")
	var settled := sim.advance_to(180)
	_check(clone.advance_to(180) == settled and clone.snapshot() == sim.snapshot()
		and settled.filter(func(e): return e.type == &"auto_finished").size() == 2,
		"磁盘两侧同样品质和消耗，恰好两批")
	_check(_protected(SaveManager.SAVE) and _protected(SaveManager.BACKUP), "未来主档或备份均锁槽，不降级或覆盖")


func _init() -> void:
	SaveManager.use_test_directory()
	_migrations()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
