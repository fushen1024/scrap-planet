extends SceneTree

## 只在隔离目录造耗尽世界；全图清场、定位是测试条件，不是玩家自然旅程。
## 设备、调查、跨区及苗种均使用真实的模拟命令。此夹具也供离线交易测试使用。
const SEED := 38157
const EMPTY := {"version": 1, "world_seed": SEED, "level_id": 0, "stage": 0, "first_tick": -1, "claimed_tick": -1, "grant": {}}
const GRANT := {"fiber_grass": 1, "starflower": 1, "meadow_butterfly": 2}
const EXPECTED := 37
var passed := 0
var failed := 0
var sim: Simulation


## 纯夹具格式投影：旧档没有独立到访、快移列表或主动潜航字段。
static func historic_profile(data: Dictionary, version: int, unlocked: int) -> Dictionary:
	var prior := data.duplicate(true)
	prior.schema_version = version
	prior.unlocked_level = unlocked
	prior.erase("visited")
	prior.erase("waypoints")
	if prior.get("water") is Dictionary:
		prior.water.erase("diving")
	return prior


static func exhausted(world_seed: int = SEED) -> Simulation:
	if not SaveManager.is_test_directory():
		return null
	var game := Simulation.new()
	game.setup(ConfigLoader.load_level_config(0, world_seed))
	if not preload("res://tests/test_planet_integration.gd").legacy_fixture_access(game, 20):
		return null
	game.state.add_materials({"metal": 11, "plastic": 7, "organic": 4})
	for module in ["float", "dive"]:
		if not game.submit({"type": "water_module", "payload": {"module": module}}).ok:
			return null
	for key in game.state.water.finds:
		game.state.water.taken[key] = true
	for id in range(1, 21):
		if id > 1 and not game.load_level(ConfigLoader.load_level_config(id - 1, world_seed)).ok:
			return null
		for waste in game.state.wastes.keys():
			while game.state.has_waste(waste):
				game.state.take_one_waste(waste)
	if not game.load_level(ConfigLoader.load_level_config(0, world_seed)).ok:
		return null
	return game


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _view() -> Dictionary:
	return sim.query({"kind": "recovery_order"})


func _survey(data: Dictionary) -> Dictionary:
	return sim.submit({"type": "survey_recovery", "payload": data})


func _refused(data: Dictionary) -> bool:
	var original := sim.snapshot()
	var result := _survey(data)
	return not result.ok and result.events.is_empty() and sim.snapshot() == original


func _reject(data: Dictionary, expected := &"invalid_save") -> bool:
	var original := sim.snapshot()
	var result := sim.restore(data)
	return not result.ok and result.code == expected and not result.events and sim.snapshot() == original


func _load(raw: Dictionary) -> bool:
	return sim.restore(JSON.parse_string(JSON.stringify(raw, "", true, true))).ok


func _visit(id: int) -> bool:
	return sim.load_level(ConfigLoader.load_level_config(id - 1, SEED)).ok


func _versions() -> void:
	var fresh := Simulation.new()
	fresh.setup(ConfigLoader.load_level_config(0, SEED))
	var raw := fresh.snapshot()
	var missing := raw.duplicate(true)
	missing.erase("recovery")
	_check("v23 不接受漏账、空值或错误世界", _reject(missing) and _reject(raw.merged({"recovery": null}, true))
		and _reject(raw.merged({"recovery": EMPTY.merged({"world_seed": 1}, true)}, true)))
	var future := raw.duplicate(true)
	future.recovery.version = 2
	_check("委托子版本与主版本均须防止按损坏档回退", _reject(future, &"unsupported_save_version")
		and _reject(raw.merged({"schema_version": SaveManager.Migration.SWEEPER_SCHEMA + 1}, true), &"unsupported_save_version"))
	missing = historic_profile(missing, 22, 1)
	var canonical := raw.merged({"unlocked_level": 1}, true)
	_check("v22 原格式不赠送、不补发委托、不改历史", _load(missing) and sim.snapshot() == canonical
		and _load(missing.merged({"recovery": EMPTY})) and sim.snapshot() == canonical
		and _reject(missing.merged({"recovery": null})))
	_check("普通未清理河岸即使没钱也不能启动", not _view().get("available", true)
		and _view().get("quote", {}).is_empty() and _refused({}))


func _legacy() -> void:
	var fresh := Simulation.new()
	fresh.setup(ConfigLoader.load_level_config(0))
	var first := {"industry": 5, "depots": 6, "production": 6, "water": 7, "freight": 10, "world_seed": 11,
		"merchants": 14, "power": 15, "ecology": 16, "trade": 17, "remediation": 21, "planet": 21, "journal": 22}
	for version in range(3, 23):
		var raw := historic_profile(fresh.snapshot(), version, 1)
		raw.erase("recovery")
		for field in first:
			if version < first[field]:
				raw.erase(field)
		if version == 3:
			raw.pollution = fresh.state.pollution.to_array()
			for field in ["regions", "generator_version", "unlocked_level", "gate_inside", "base_capacity", "buff_timer"]:
				raw.erase(field)
		if raw.has("industry") and version < 18:
			raw.industry.erase("bench_level")
		if raw.has("ecology") and version < 20:
			raw.ecology.version = 1
		if version >= 19:
			raw.last_wall_time = 1700000000
		raw.saved_at = 1700000000
		if not _load(raw) or sim.snapshot().recovery != EMPTY.merged({"world_seed": fresh.state.world_seed}, true) \
				or sim.snapshot().ecology.stock != {} or sim.state.industry.coins != 0:
			_check("旧档初始化失败 v%d" % version, false)
			return
	_check("v3–22 省略委托，均迁为空账，不送苗或币", true)


func _eligibility(clean: Dictionary) -> void:
	if not _check("重开二十区清场世界，非领取即不发奖", _load(clean) and sim.snapshot() == clean):
		return
	var before := sim.snapshot()
	var view := _view()
	if not _check("无可售资产时真实缺口为一草一花两蝶", view.get("available", false) and view.get("stage") == 0
			and view.get("grant") == GRANT and view.get("cost") == 42 and view.get("assets") == 0):
		return
	_check("生态园显式可见，普通和非布尔工坊请求不附详细委托", sim.query({"kind": "industry",
		"recovery_order": true}).get("recovery_order") == view and not sim.query({"kind": "industry"}).has("recovery_order")
		and not sim.query({"kind": "industry", "recovery_order": 1}).has("recovery_order"))
	var a: Vector2 = view.points[0]
	var b: Vector2 = view.points[1]
	_check("两点可站、可连通、范围不重叠", view.points.size() == 2 and a.distance_to(b) > 2.0 * view.range
		and sim.map.can_stand(a, sim.state.robot.radius) and sim.map.can_stand(b, sim.state.robot.radius)
		and not sim.map.find_path(Vector2i(a), Vector2i(b)).is_empty())
	view.points.clear()
	view.grant.clear()
	_check("视图可丢弃且不会写入真实库存或调查账", sim.snapshot() == before and _view().points == [a, b]
		and _view().grant == GRANT)
	var wet := clean.duplicate(true)
	wet.water.taken.pop_back()
	_check("尚有一件西水废品不能领取", sim.restore(wet).ok and not _view().available)
	var last := WorldState.new()
	last.setup(ConfigLoader.load_level_config(19, SEED))
	var land := clean.duplicate(true)
	land.regions["20"] = last.region_save()
	_check("远区仍有陆地废品不能领取", sim.restore(land).ok and not _view().available)
	sim.restore(clean)
	sim.state.industry.coins = 42
	_check("正好够购买启动物种时不可领", not _view().available)
	sim.state.industry.coins = 0
	sim.state.add_materials({"metal": 20})
	_check("零余额但可售库存足够时不可领", not _view().available)
	sim.restore(clean)
	_check("不能在工业区领或由邻区副本代领", _visit(3) and not _view().available and _visit(2))
	var neighbor := sim.query({"kind": "neighbor", "id": 1})
	if _check("东岸预览仅作展示", neighbor.has("simulation")):
		var preview: Simulation = neighbor.simulation
		_check("预览无报价且无提交权限", preview.query({"kind": "recovery_order"}).is_empty()
			and not preview.query({"kind": "industry", "recovery_order": true}).has("recovery_order")
			and not preview.submit({"type": "survey_recovery", "payload": {}}).ok)


func _route(clean: Dictionary) -> void:
	sim.restore(clean)
	var desk := _view()
	if not _check("耗尽世界能分配两处调查点", desk.get("points", []).size() == 2):
		return
	sim.state.robot.pos = desk.points[0]
	var q: Dictionary = _view().quote
	if not _check("第一点当步生成有效凭据", _view().ready and not q.is_empty()):
		return
	var peer := Simulation.new()
	_check("同种同进度的另一个档无法用本档调查凭据", peer.restore(sim.snapshot()).ok
		and not peer.submit({"type": "survey_recovery", "payload": q}).ok and peer.snapshot() == sim.snapshot())
	var guarded := _refused(q.merged({"bogus": 1}))
	for field in q:
		guarded = guarded and _refused(q.merged({field: true}, true))
	_check("全部凭据字段严格类型，不能插入私货", guarded)
	sim.state.robot.pos = desk.points[1]
	_check("跨点不能提交，未完成第一点不跳步", _refused(q) and not _view().ready)
	sim.state.robot.pos = desk.points[0]
	sim.advance_to(1)
	_check("过期凭据不能沿用", _refused(q))
	q = _view().quote
	var before := sim.snapshot()
	var started := _survey(q)
	var first := sim.snapshot()
	var expected := before.duplicate(true)
	expected.recovery = EMPTY.merged({"stage": 1, "level_id": 1, "first_tick": 1}, true)
	if not _check("首点只记调查时间与河岸，不给钱或苗种", started.ok and started.events.size() == 1
			and started.events[0].type == &"survey_started" and first == expected and _refused(q)):
		return
	sim.state.robot.pos = desk.points[1]
	_check("同一步不能在第二点领奖", not _view().ready and _refused(_view().quote))
	var ledger: Object = sim.state.get("recovery")
	_check("切区共用进度，不在另一岸换点兑奖", _visit(2) and sim.state.get("recovery") == ledger
		and sim.snapshot().recovery == first.recovery and not _view().ready and _visit(1))
	var wrong := sim.snapshot()
	wrong.regions["2"].recovery = EMPTY
	_check("区域不能夹带第二套委托，v22 不可带非空委托", _reject(wrong)
		and _reject(historic_profile(first, 22, 20)))
	if not _check("首点可从旧步 JSON 恢复并继续，不继承运行时凭据", _load(first) and sim.snapshot() == first
			and sim.state.get("recovery") != ledger and _refused(q)):
		return
	sim.state.robot.pos = desk.points[1]
	sim.advance_to(2)
	var receipt: Dictionary = _view().quote
	sim.state.industry.coins = 42
	_check("到达后经济能力恢复立即阻止原单，但存档并不损坏", _refused(receipt) and _load(sim.snapshot()))
	sim.state.industry.coins = 0
	_check("重开后相同位置与时钟仍拒旧单", _refused(receipt) and _view().ready)
	receipt = _view().quote
	before = sim.snapshot()
	var done := _survey(receipt)
	var complete := sim.snapshot()
	expected = before.duplicate(true)
	expected.recovery = first.recovery.merged({"stage": 2, "claimed_tick": 2, "grant": GRANT}, true)
	expected.ecology.stock = GRANT
	if not _check("仅增苗种与一次记账，工业、商会、历史和其它资产逐项不变", done.ok and done.events.size() == 1
			and done.events[0].type == &"survey_completed" and complete == expected):
		return
	_check("完整领过后读档、跨区都不重发", _refused(receipt) and _load(complete) and sim.snapshot() == complete
		and _refused(receipt) and _visit(2) and not _view().available and _visit(1) and not _view().available)
	var ok := true
	for invalid in [{"stage": true}, {"stage": 3}, {"first_tick": -1}, {"first_tick": 2}, {"claimed_tick": 3},
			{"level_id": 3}, {"grant": {}}, {"grant": {"fiber_grass": 4}}, {"grant": {"starflower": true}}]:
		ok = ok and _reject(complete.merged({"recovery": complete.recovery.merged(invalid, true)}, true))
	var removed := complete.duplicate(true)
	removed.ecology.stock.clear()
	_check("完成凭据必须有合法时序、地块、赠品和存量证据", ok and _reject(removed))
	_check("获得启动苗后仍可正常种下和读档", sim.submit({"type": "introduce_species", "payload": {
		"world_seed": SEED, "level_id": 1, "species": "fiber_grass", "quantity": 1}}).ok and _load(sim.snapshot())
		and sim.query().populations.get("fiber_grass") == 1 and not _view().available)


func _partial(clean: Dictionary) -> void:
	sim.restore(clean)
	sim.state.industry.coins = 18
	var bought := true
	for id in ["fiber_grass", "starflower"]:
		var payload := {"world_seed": SEED, "level_id": 1, "species": id, "quantity": 1}
		bought = bought and sim.submit({"type": "buy_specimen", "payload": payload}).ok
		if id == "fiber_grass":
			bought = bought and sim.submit({"type": "introduce_species", "payload": payload}).ok
	var missing := {"meadow_butterfly": 2}
	if not _check("现有种群和已有苗库分别抵扣，精确只缺两蝶", bought and _view().available
			and _view().grant == missing and _view().cost == 24):
		return
	sim.state.robot.pos = _view().target
	var started := _survey(_view().quote)
	sim.advance_to(1)
	sim.state.robot.pos = _view().target
	var done := _survey(_view().quote)
	_check("只补两蝶，不赠额外种子、币或产物", started.ok and done.ok
		and sim.snapshot().recovery.grant == missing and sim.snapshot().ecology.stock == {"starflower": 1, "meadow_butterfly": 2}
		and sim.state.industry.coins == 0 and sim.query().populations == {"fiber_grass": 1} and _load(sim.snapshot()))


func _init() -> void:
	SaveManager.use_test_directory()
	sim = exhausted()
	if _check("v23 耗尽世界初始没有已领记录", sim != null and sim.snapshot().schema_version >= 23
			and sim.snapshot().get("recovery") == EMPTY):
		var clean := sim.snapshot()
		_versions()
		_legacy()
		_eligibility(clean)
		_route(clean)
		_partial(clean)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if passed == EXPECTED and failed == 0 else 1)
