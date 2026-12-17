extends "res://tests/test_recovery_panel.gd"

## AG / 10.1、07.2。清空世界、装备和持仓均是边界夹具；UI 勘测仍走真实摇杆与双点触控。
## 无注资路线单列于 test_recovery_water_journey.gd。
const Fixture := preload("res://tests/test_recovery_integration.gd")
const W := WorldState.Water
var _shallow := []
var _deep := []


func _flow() -> void:
	SaveManager.use_test_directory()
	var source := Fixture.exhausted(2024)
	if not SaveManager.is_test_directory() or source == null:
		_check(false, "独立测试目录与清场夹具")
		return
	var water := source.state.water
	for id in water.finds:
		var layer := water.find_layer(id)
		if layer == W.SURFACE:
			_shallow.append(id)
		elif layer == W.DEEP:
			_deep.append(id)
	_check(_shallow.size() == 15 and _deep.size() == 8, "按西水真实原图区分浅水和深海")
	var surface := source.snapshot()
	surface.water.equipment = W.SURFACE
	surface.water.taken = _shallow.duplicate()
	var land := surface.duplicate(true)
	land.water.equipment = 0
	land.water.taken.clear()
	_boundaries(land, surface, source.snapshot())
	if failed or not source.restore(surface).ok or not SaveManager.save(source) or not await _reload():
		_check(false, "浮航已清浅水的夹具可重开")
		return
	_check(_order().module == "dive" and sim.query({"kind": "planet"}).remaining == 8,
		"浮航调查提示尚缺潜水，不假称深海已清")
	await _aim()
	if failed or not await _visit(0):
		return
	var first := sim.snapshot()
	_check(first.recovery.first_gear == 1 and not first.recovery.has("claimed_gear"),
		"首点重开后只存浮航凭据，尚无结单")
	if not await _visit(1):
		return
	var paid := sim.snapshot()
	_check(paid.recovery.claimed_gear == 1 and paid.ecology.stock == Fixture.GRANT
		and paid.water.taken.size() == 15 and not _order().available, "双点只领一次，不伪造深海清理")
	await _other_bank()
	_records(first, paid)


func _probe(raw: Dictionary) -> Dictionary:
	var copy := Simulation.new()
	if not copy.restore(raw).ok:
		return {"reason": &"invalid_save", "available": false}
	return copy.query({"kind": "recovery_order"})


func _boundaries(land: Dictionary, surface: Dictionary, full: Dictionary) -> void:
	var offer := _probe(land)
	_check(offer.available and offer.get("module") == "float", "无模块且 23 件全未取，可调查")
	var one := surface.duplicate(true)
	one.water.taken.pop_back()
	_check(_probe(one).reason == &"insufficient_cleanup", "尚有一份浅水货时拒绝")
	one = full.duplicate(true)
	one.water.taken.erase(_deep[0])
	_check(_probe(one).reason == &"insufficient_cleanup", "潜水后尚有一份深海货时拒绝")
	_check(_probe(full).available and not _probe(full).has("module"), "全清保留原有真实调查")
	var east := Simulation.new()
	_check(east.restore(surface).ok and east.load_level(ConfigLoader.load_level_config(1)).ok
		and not east.state.water.active and east.query({"kind": "recovery_order"}).available,
		"东岸使用西水原图深度而非当前地形")
	var skip := Simulation.new()
	_check(skip.restore(one).ok and skip.load_level(ConfigLoader.load_level_config(1)).ok
		and skip.query({"kind": "recovery_order"}).reason == &"insufficient_cleanup",
		"换岸不能漏算深海可取货")
	var budget := Simulation.new()
	if not budget.restore(land).ok:
		_check(false, "恢复陆地清场夹具")
		return
	var w := budget.state
	w.materials = W.FLOAT.duplicate()
	_check(budget.query({"kind": "recovery_order"}).reason == &"module_affordable", "有整套实料，不造浮航也不能领")
	w.materials.metal -= 1
	w.industry.coins = 10
	_check(budget.query({"kind": "recovery_order"}).reason == &"module_affordable", "差一份金属但可回购，不能领")
	w.industry.coins = 9
	_check(budget.query({"kind": "recovery_order"}).available, "仅差一币且无多余材料可卖，允许调查")
	w.materials.clear()
	w.industry.coins = 42
	_check(budget.query({"kind": "recovery_order"}).reason == &"sufficient_assets", "够购苗时拒绝")
	w.industry.coins = 0
	w.cargo = {"crushed_can": 1}
	_check(budget.query({"kind": "recovery_order"}).reason == &"pending_goods", "尚有随身原货时拒绝")
	w.cargo.clear()
	w.ecology._stock = Fixture.GRANT.duplicate()
	_check(budget.query({"kind": "recovery_order"}).reason == &"self_sufficient", "有繁育组合不能套领")
	if not budget.restore(surface).ok:
		_check(false, "恢复浅水清场夹具")
		return
	budget.state.materials = W.DIVE.duplicate()
	_check(budget.query({"kind": "recovery_order"}).reason == &"module_affordable", "浮航清完能装潜水，必须先去水下")


func _invalid(data: Dictionary, code := &"invalid_save") -> bool:
	var original := sim.snapshot()
	var denied := sim.restore(data)
	return not denied.ok and denied.code == code and denied.events.is_empty() and sim.snapshot() == original


func _records(first: Dictionary, paid: Dictionary) -> void:
	var during := first.duplicate(true)
	during.recovery.first_gear = 0
	during.water.taken.clear()
	_check(_probe(during).reason == &"insufficient_cleanup", "无装备首点后开浮航，重开须先取新开放的水货")
	during.water.taken = _shallow.duplicate()
	_check(_probe(during).available, "旧首点保留，浅水全清后可继续第二点")
	var prior := Fixture.historic_profile(paid, 36, 20)
	_check(_invalid(prior), "v36 不能夹带提前救助")
	prior.recovery.erase("first_gear")
	prior.recovery.erase("claimed_gear")
	_check(_invalid(prior), "旧式收据仍要求全部水货清完")
	prior.water.equipment = W.DEEP
	prior.water.taken.append_array(_deep)
	_check(_probe(prior).reason == &"claimed", "全清 v36 收据可迁移，不补发")
	var extra := first.duplicate(true)
	extra.recovery.claimed_gear = 1
	_check(_invalid(extra), "首点不可携带结单装备")
	var invalid := true
	for patch in [{"first_gear": -1}, {"first_gear": false}, {"first_gear": 2}, {"claimed_gear": 0},
			{"claimed_gear": 1.5}, {"claimed_gear": 2}, {"claimed_gear": 3}, {"claimed_gear": null},
			{"gear": 1}]:
		var corrupt := paid.duplicate(true)
		corrupt.recovery.merge(patch, true)
		invalid = invalid and _invalid(corrupt)
	_check(invalid, "拒绝错型、回退、越级、别名与额外字段")
	var aliased := paid.duplicate(true)
	aliased.first_gear = 1
	var bad := _invalid(aliased)
	aliased = paid.duplicate(true)
	aliased.water.claimed_gear = 1
	bad = bad and _invalid(aliased)
	aliased = paid.duplicate(true)
	aliased.regions["2"].first_gear = 1
	_check(bad and _invalid(aliased), "世界、水域及区域都不能另存签发装备")
	_check(_invalid(paid.merged({"schema_version": SaveManager.Migration.SWEEPER_SCHEMA + 1}, true), &"unsupported_save_version"),
		"未来版本拒绝回退")
	var missing := paid.duplicate(true)
	missing.water.taken.pop_back()
	_check(_invalid(missing), "浮航已签收，不能退回一件浅水货")
	# 同一步、同种子、同岸、同赠品但签发装备不同，单独解码均有可能，不能覆盖本槽旧收据。
	var changed := paid.duplicate(true)
	changed.recovery.first_gear = 0
	var other := Simulation.new()
	var path := SaveManager.path(SaveManager.SAVE)
	var digest := FileAccess.get_sha256(path)
	_check(other.restore(changed).ok and not SaveManager.save(other) and FileAccess.get_sha256(path) == digest,
		"独立解码可成立的异装首点亦不得覆盖已落盘凭据")

	# 另一隔离槽以无装备勘测、浮航时领取。在旧槽写入前连“领取时的深度”也必须一致。
	SaveManager.use_test_directory()
	if not SaveManager.save(other):
		_check(false, "落盘分阶段升级的合法记录")
		return
	path = SaveManager.path(SaveManager.SAVE)
	digest = FileAccess.get_sha256(path)
	changed.recovery.claimed_gear = 0
	var stale := Simulation.new()
	_check(stale.restore(changed).ok and not SaveManager.save(stale) and FileAccess.get_sha256(path) == digest,
		"异装结单虽可独立解码，不能覆盖同一首点的已领取记录")
	var continuing := SaveManager.start_slot(1, "continue")
	_check(continuing.ok and not SaveManager.recovered and continuing.simulation.snapshot().recovery == other.snapshot().recovery,
		"防覆盖后主档仍是无装备首点、浮航结单，无需回退")
