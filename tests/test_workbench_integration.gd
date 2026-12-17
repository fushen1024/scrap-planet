extends SceneTree

## 用内存套件夹具覆盖报价、迁场、跨区和跨档；实际预留和分数进度来自模拟调度。
const EXPECTED := 34
const PowerFixture := preload("res://tests/test_power_integration.gd")
const LegacyFixture := preload("res://tests/test_planet_integration.gd")
const KIT := "factory_kit/2"
const SPARE := "factory_kit/3"
const MOVED := Vector2(10.5, 32.5)
var sim: Simulation
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)
	return ok


func _new() -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	sim.state.robot.pos = sim.state.facilities.values()[0].pos + Vector2.DOWN
	sim.state.add_materials({"metal": 40, "plastic": 24, "organic": 8})
	sim.state.industry.discovered = {"alloy_blank": true, "precision_rotor": true, "factory_kit": true}
	sim.state.industry.products = {KIT: 2, SPARE: 1}


func _cmd(kind: String, payload: Dictionary) -> Dictionary:
	return sim.submit({"type": kind, "payload": payload})


func _quote(id := KIT) -> Dictionary:
	return sim.query({"kind": "workbench_quote", "kit": id})


func _deny(q: Dictionary) -> bool:
	var before := sim.snapshot()
	var result := _cmd("upgrade_workbench", q)
	return not result.ok and result.events.is_empty() and result.data.is_empty() and sim.snapshot() == before


func _bad(raw: Dictionary) -> bool:
	var before := sim.snapshot()
	var result := sim.restore(raw)
	return not result.ok and result.events.is_empty() and sim.snapshot() == before


func _json(raw: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(raw, "", true, true))


func _session() -> void:
	_new()
	var travel_ready := LegacyFixture.legacy_fixture_access(sim, 2)
	var before := sim.snapshot()
	var q := _quote()
	var view := sim.query({"kind": "industry"})
	if not _check("真实西岸工坊与专用报价同源，初始一级，预览不改变存档", travel_ready and not q.is_empty()
			and view.get("bench_quotes", {}).get(KIT) == q and view.get("bench_level") == 1
			and view.get("bench_ticks") == 90 and view.get("next_bench_ticks") == 90
			and sim.query().get("bench_here") == true and sim.query().get("bench_level") == 1 and sim.snapshot() == before):
		return
	var good := _deny(q.merged({"extra": true}))
	for key in q:
		var changed := q.duplicate(true)
		changed.erase(key)
		good = good and _deny(changed)
		changed = q.duplicate(true)
		changed[key] = true
		good = good and _deny(changed)
	_check("报价不可增删字段或借布尔类型伪造", good)
	var clone := Simulation.new()
	_check("同种同库存另一会话不能使用旧确认", clone.restore(before).ok
		and not clone.submit({"type": "upgrade_workbench", "payload": q}).ok and clone.snapshot() == before)
	_check("重读同档需重新确认", sim.restore(before).ok and _deny(q) and not _quote().is_empty())
	q = _quote()
	var sale := sim.query({"kind": "merchant_quote", "merchant_id": "growers_guild", "id": KIT, "quantity": 1})
	_check("普通商会抢先出售一件，剩一件也必须重核库存", _cmd("merchant_sale", sale).ok
		and _deny(q) and sim.state.industry.products[KIT] == 1 and not _quote().is_empty())
	q = _quote()
	var move := sim.query({"kind": "relocation", "target": "facility", "position": MOVED})
	_check("普通处理场迁址后旧报价作废", _cmd("move_facility", move).ok and _deny(q) and not _quote().is_empty())
	q = _quote()
	if not _check("同一座工作台仅在首区允许升级", PowerFixture.same_tick_travel(sim, 2)
			and not sim.query().bench_here and sim.query().bench_level == 1 and _quote().is_empty() and _deny(q)):
		return
	_check("回到原址也不复活过期报价", PowerFixture.same_tick_travel(sim, 1)
		and sim.state.facilities.values()[0].pos == MOVED and _deny(q))
	q = _quote()
	var previous := sim.snapshot()
	var upgraded := _cmd("upgrade_workbench", q)
	if not _check("精确扣一指定档套件，仅一次升级事件", upgraded.ok and upgraded.events.size() == 1
			and upgraded.events[0].type == &"workbench_upgraded" and upgraded.events[0].tick == sim.state.tick
			and sim.state.industry.products == {SPARE: 1} and sim.query().bench_level == 2 and _deny(q)
			and _quote(SPARE).is_empty()):
		return
	var saved := sim.snapshot()
	_check("升级不改变场址、材料、币、需求、供电与生态", saved.facilities == previous.facilities
		and saved.materials == previous.materials and saved.industry.coins == previous.industry.coins
		and saved.merchants == previous.merchants and saved.trade == previous.trade
		and saved.power == previous.power and saved.ecology == previous.ecology)
	if not _check("切到邻区，全局工业产线享受二级时长", PowerFixture.same_tick_travel(sim, 2)
			and not sim.query().bench_here and sim.query().bench_level == 2 and sim.query({"kind": "industry"}).bench_ticks == 75):
		return
	var preview := sim.query({"kind": "neighbor", "id": 1})
	if _check("邻区渲染可见迁址后二级工作台，不借走工业库存", preview.has("simulation")
			and preview.simulation.query().bench_here and preview.simulation.query().bench_level == 2
			and preview.simulation.state.industry.products.is_empty()):
		preview.simulation.setup(ConfigLoader.load_level_config(0))
	var away := sim.snapshot()
	var saved_away := SaveManager.is_test_directory() and SaveManager.save(sim)
	var reopened := SaveManager.start_slot(1, "continue") if saved_away else {}
	var home: Simulation = reopened.get("simulation")
	_check("预览与主档隔离，跨区落盘可恢复", away.industry.bench_level == 2 and not away.regions["1"].has("industry")
		and home != null and not SaveManager.recovered and SaveManager.owns_active_session(home)
		and home.snapshot() == away and PowerFixture.same_tick_travel(home, 1)
		and home.query().bench_level == 2 and home.state.facilities.values()[0].pos == MOVED)
	var wrong := away.duplicate(true)
	wrong.regions.erase("1")
	_check("非首区持有二级台必须存在有效的首区记录", _bad(wrong))
	wrong = away.duplicate(true)
	wrong.regions["1"].industry = {"bench_level": 2}
	_check("不允许在远区藏第二份工作台", _bad(wrong))
	sim.setup(ConfigLoader.load_test_map())
	_check("测试地图不冒充首区实体", not sim.query().bench_here and sim.query().bench_level == 1 and _quote().is_empty())
	sim.setup(ConfigLoader.load_level_config(0))
	_check("同种新档清空工作台进度", sim.query().bench_here and sim.query().bench_level == 1 and _quote().is_empty())


func _legacy() -> void:
	_new()
	var fresh := sim.snapshot()
	if not _check("新格式强制在全局工业账保存一级", fresh.schema_version >= 18 and fresh.industry.get("bench_level") == 1):
		return
	var ok := true
	var guard := true
	for version in range(3, 18):
		var raw := PowerFixture.early_power_frame(fresh, version)
		if version < 15:
			raw.erase("power")
		if version < 14:
			raw.erase("merchants")
		if version < 11:
			raw.erase("world_seed")
		if version < 10:
			raw.erase("freight")
		if version < 7:
			raw.erase("water")
		if version < 6:
			raw.erase("production")
			raw.erase("depots")
		if version < 5:
			raw.erase("industry")
		if version == 3:
			raw.pollution = sim.state.pollution.to_array()
			for field in ["regions", "generator_version", "unlocked_level", "gate_inside", "base_capacity", "buff_timer"]:
				raw.erase(field)
		var loaded := Simulation.new()
		var migrated: bool = loaded.restore(_json(raw)).ok and loaded.snapshot().industry.bench_level == 1
		if not migrated:
			print("真实历史形状迁移失败：v", version)
		ok = ok and migrated
		var forged := raw.duplicate(true)
		forged.industry = fresh.industry.duplicate(true)
		forged.industry.bench_level = 2
		guard = guard and _bad(forged)
		if version < 6:
			raw.production = {"job": {"pre_upgrade": true}}
			guard = guard and _bad(raw)
	_check("v3–17 缺省等级的 JSON 档各自迁移为一级", ok)
	_check("旧版本不能夹带二级账或跳过的旧任务标识", guard)
	var missing := fresh.duplicate(true)
	missing.industry.erase("bench_level")
	ok = _bad(missing)
	for value in [true, false, 0, 3, 1.5, "1", null]:
		var broken := fresh.duplicate(true)
		broken.industry.bench_level = value
		ok = ok and _bad(broken)
	_check("新版本缺级、越级、小数或伪类型均拒绝", ok)
	_check("顶层伪造第二个等级不能覆盖工业账", _bad(fresh.merged({"bench_level": 2})))


func _powered() -> void:
	_new()
	var solar := {"kind": "solar", "world_seed": sim.state.world_seed, "level_id": 1}
	if not _check("一座太阳能站带动回收与图纸两条线", _cmd("power_install", solar).ok
			and _cmd("set_power", {"source_id": "starter", "enabled": false}).ok
			and _cmd("manufacture", {"amounts": [2, 1, 0]}).ok and _cmd("blueprint", {"action": "save"}).ok
			and _cmd("blueprint", {"action": "start", "id": "plan_1", "rev": 1}).ok):
		return
	sim.state.facilities.values()[0].input = {"crushed_can": 1}
	sim.advance_to(1)
	var old := PowerFixture.early_power_frame(sim.snapshot(), 17)
	if not _check("v17 在制任务携半步进度迁入", sim.restore(_json(old)).ok
			and sim.snapshot().production.job.get("work_credit") == 500000 and sim.query().get("bench_level") == 1):
		return
	var bad := old.duplicate(true)
	bad.production.job.pre_upgrade = true
	_check("一级存档不能挟带升级前任务标志", _bad(bad))
	var upgraded := _cmd("upgrade_workbench", _quote())
	var mid := sim.snapshot()
	if not _check("升级不重置旧批 90 步或电力余数，二级新批才是 75 步", upgraded.ok
			and mid.production.job.get("pre_upgrade") == true and mid.production.job.remaining == 90
			and mid.production.job.work_credit == 500000 and mid.power == old.power
			and mid.production.job.cost == old.production.job.cost and sim.query({"kind": "industry"}).bench_ticks == 90
			and sim.query({"kind": "industry"}).next_bench_ticks == 75):
		return
	var clone := Simulation.new()
	if not _check("半电旧批在二级档中完整重开", clone.restore(_json(mid)).ok and clone.snapshot() == mid):
		return
	var missing := mid.duplicate(true)
	missing.production.job.erase("pre_upgrade")
	_check("新批上限 75，不能拿没有标记的 90 步任务", _bad(missing))
	var ok := true
	for value in [1, false, "true", null]:
		bad = mid.duplicate(true)
		bad.production.job.pre_upgrade = value
		ok = ok and _bad(bad)
	_check("只有真布尔值才表示旧在制批", ok)
	ok = true
	for value in [0, true, 0.5, 1000000]:
		bad = mid.duplicate(true)
		bad.production.job.work_credit = value
		ok = ok and _bad(bad)
	_check("错误分数不能混入已升级产线", ok)
	var events := sim.advance_to(150)
	_check("回收 120 步完成，旧批 150 步完成，重开结果一致", events == clone.advance_to(150)
		and sim.snapshot() == clone.snapshot() and events.any(func(e): return e.type == &"batch_completed" and e.tick == 120)
		and events.any(func(e): return e.type == &"auto_finished" and e.tick == 150))
	sim.advance_to(151)
	var second := sim.snapshot()
	_check("下一批按新时长启动，不继承旧批标记", second.production.job.remaining == 74
		and not second.production.job.has("pre_upgrade") and clone.restore(_json(second)).ok)
	bad = second.duplicate(true)
	bad.production.job.remaining = 76
	_check("升级后的新批不接受超时伪造", _bad(bad))
	events = sim.advance_to(225)
	_check("二级产线第 225 步产出，无提前、无重复", events == clone.advance_to(225)
		and sim.snapshot() == clone.snapshot() and events.filter(func(e): return e.type == &"auto_finished").size() == 1
		and events.any(func(e): return e.type == &"auto_finished" and e.tick == 225))


func _init() -> void:
	SaveManager.use_test_directory()
	_session()
	_legacy()
	_powered()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == EXPECTED else 1)
