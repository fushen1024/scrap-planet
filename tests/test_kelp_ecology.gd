extends SceneTree

## N：材料、清洁、机器人站位为独立测试前置；非玩家开局旅程。采收必须经实际报价。
const Fixture := preload("res://tests/test_planet_integration.gd")
const WEST := "west_water"
const KELP := "coastal_kelp"
const MATERIAL := "kelp_biomass"
const MAX := 2147483647
const EXPECTED := 39
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _init() -> void:
	SaveManager.use_test_directory()
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, 38157))
	_check("西水报价只读入口", sim.state.ecology.has_method("kelp_view"))
	_check("逐株核销入口", sim.state.ecology.has_method("harvest_kelp"))
	_check("恢复时可查西水生境凭证", sim.state.ecology.has_method("kelp_evidence"))
	if not failed:
		_thresholds(sim)
		_receipts()
		_growth()
		_replay_and_reef()
		_archive()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))


func _seed(sim: Simulation, id: String, n: int, sea := true) -> bool:
	var args := {"world_seed": sim.state.world_seed, "level_id": sim.state.level_id, "species": id, "quantity": n}
	if sea:
		args.zone = WEST
	return sim.submit({"type": "buy_specimen", "payload": args}).ok \
		and sim.submit({"type": "introduce_species", "payload": args}).ok


func _clean(sim: Simulation, count := 23) -> bool:
	var w := sim.state
	w.industry.coins = 2000
	w.water.equipment = WorldState.Water.DEEP
	for id in w.water.finds:
		if w.water.taken.size() < count:
			w.water.taken[id] = true
	return w.ecology.advance(w, {})


func _ripe(code := 38157, kelp := 12) -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, code))
	if not _clean(sim) or not _seed(sim, KELP, kelp) or not _seed(sim, "floating_leaf", 4) or not _seed(sim, "reef_fish", 4):
		return null
	return sim


func _view(sim: Simulation) -> Dictionary:
	return sim.state.ecology.kelp_view(sim.state, sim.map)


func _quote(sim: Simulation) -> Dictionary:
	var v := _view(sim)
	if not v.get("available", false):
		return {}
	sim.state.robot.pos = v.target
	return _view(sim).quote


func _cut(sim: Simulation, q: Dictionary) -> Dictionary:
	return sim.state.ecology.harvest_kelp(sim.state, sim.map, q)


func _denied(sim: Simulation, q: Dictionary, reason := &"") -> bool:
	var before := sim.snapshot()
	var stamp := sim.state.ecology.revision
	var r := _cut(sim, q)
	return not r.ok and r.events.is_empty() and (reason == &"" or r.code == reason) \
			and sim.state.ecology.revision == stamp and sim.snapshot() == before


func _blocked(sim: Simulation, reason: StringName) -> bool:
	var v := _view(sim)
	return v.get("reason") == reason and not v.available and not v.ready and v.target == Vector2.ZERO and v.quote.is_empty()


func _thresholds(sim: Simulation) -> void:
	var w := sim.state
	_check("无潜水不能采", _blocked(sim, &"equipment_required"))
	_check("22/23已超95%且群落齐全，仍不能采", _clean(sim, 22) and _seed(sim, KELP, 7)
			and _seed(sim, "floating_leaf", 4) and _seed(sim, "reef_fish", 4)
			and _blocked(sim, &"cleanup_required") and not w.ecology.kelp_evidence(w))
	w.water.taken[w.water.finds.keys().back()] = true
	_check("水域本步未重新采样不取旧样", _blocked(sim, &"unsuitable_habitat"))
	if not _check("取样后有目标但不在海上不能起采", w.ecology.advance(w, {}) and _view(sim).get("reason") == &"out_of_range"
			and _view(sim).available and not _view(sim).ready and _view(sim).quote.is_empty()):
		return
	var q := _quote(sim)
	w.water.equipment = 1
	_check("浮航不足，实际凭证也失效", _blocked(sim, &"equipment_required")
			and not w.ecology.kelp_evidence(w) and _denied(sim, q))
	w.water.equipment = 2
	var real: String = w.water.taken.keys().back()
	w.water.taken.erase(real)
	w.water.taken["not-a-native-find"] = true
	_check("等量伪造废品 ID 不能冒充清洁", _blocked(sim, &"cleanup_required") and not w.ecology.kelp_evidence(w))
	var less := Simulation.new()
	less.setup(ConfigLoader.load_level_config(0, 38157))
	_check("藻床已满但浮叶3或礁鱼3均不开放", _clean(less) and _seed(less, KELP, 12) and _seed(less, "floating_leaf", 3)
			and _seed(less, "reef_fish", 3) and _blocked(less, &"ecology_incomplete")
			and _seed(less, "floating_leaf", 1) and _blocked(less, &"ecology_incomplete"))
	var coast := Simulation.new()
	coast.setup(ConfigLoader.load_level_config(16, 38157))
	coast.state.industry.coins = 2000
	for waste in coast.state.wastes.keys():
		while coast.state.has_waste(waste):
			coast.state.take_one_waste(waste)
	_check("17区已种同名海藻不能冒充首区西水", coast.state.ecology.advance(coast.state, {}) and _seed(coast, KELP, 12, false)
			and _seed(coast, "shore_crab", 4, false) and _blocked(coast, &"habitat_mismatch") and _denied(coast, q))


func _receipts() -> void:
	var sim := _ripe()
	if not _check("实地选择最后一株，恰好位于可见锚点", sim != null and _view(sim).get("available", false)
			and _view(sim).target == Vector2(sim.query({"kind": "habitat_sites"}).water.anchors.coastal_kelp[11]) + Vector2.ONE * 0.5):
		return
	var w := sim.state
	var q := _quote(sim)
	var target: Vector2 = q.target
	var untouched := sim.snapshot()
	var probe := _view(sim)
	probe.quote.clear()
	_check("查询无副作用且报价不共享", _view(sim).quote == q and sim.snapshot() == untouched)
	var rejected := true
	for item in [{"quantity": 1.0}, {"quantity": true}, {"quantity": 2}, {"target": Vector2.INF},
			{"target": target + Vector2.RIGHT}, {"species": "reef_fish"}, {"zone": "coast"},
			{"level_id": 17}, {"world_seed": 1}, {"population": 11}, {"id": 0}, {"quote_id": "old"}]:
		rejected = rejected and _denied(sim, q.merged(item, true))
	_check("拒绝伪造数量、目标、种群、区、种子及凭证", rejected and _denied(sim, {}))
	var other := _ripe()
	_check("同种子同站位不同会话不能转用报价", not _quote(other).is_empty() and _denied(other, q, &"quote_changed"))
	w.robot.pos = target + Vector2(1.001, 0)
	_check("越出一格即失效", _denied(sim, q, &"out_of_range"))
	w.robot.pos = target + Vector2.RIGHT
	var cell := Vector2i(w.robot.pos.floor())
	var at := cell.y * (w.water.WIDTH + 1) - cell.x
	var initial := w.water.tiles[at]
	w.water.tiles[at] = w.water.DEEP
	_check("相距一格但潜水层不可采水面", _denied(sim, q, &"out_of_range"))
	w.water.tiles[at] = w.water.SURFACE
	_check("同层一格边界可达", _view(sim).ready)
	w.water.tiles[at] = initial
	w.robot.pos = target
	w.materials[MATERIAL] = MAX
	_check("材料满额不割株不发事件", _blocked(sim, &"output_full") and _denied(sim, q))
	w.materials[MATERIAL] = MAX - 1
	_check("库存变化不能复用旧报价", _denied(sim, q, &"quote_changed"))
	var fresh := _quote(sim)
	var before := w.ecology.revision
	var result := _cut(sim, fresh)
	_check("唯一一次精确扣1藻入1料，满额停、单回执、标脏1次", result.ok and w.material_count(MATERIAL) == MAX
			and w.ecology.water_populations(w) == {KELP: 11, "floating_leaf": 4, "reef_fish": 4}
			and w.ecology.revision == before + 1 and result.events.size() == 1 and result.events[0].type == &"kelp_harvested"
			and result.events[0].payload == {"level_id": 1, "zone": WEST, "species": KELP, "quantity": 1,
				"target": target, "materials": {MATERIAL: 1}} and _denied(sim, fresh))
	w.materials.erase(MATERIAL)
	w.tick += 900
	_check("恢复相同站位、库存、种群后也不能重放", w.ecology.advance(w, {}) and _view(sim).ready and _denied(sim, q, &"quote_changed"))


func _growth() -> void:
	for code in [0, 2024, 38157, MAX]:
		var sim := _ripe(code)
		var good := sim != null
		for i in 6:
			var q := _quote(sim)
			good = good and not q.is_empty() and q.population == 12 - i and _cut(sim, q).ok
		_check("种子%d 六株可收余量，留6/4/4，严禁第七株" % code, good and _blocked(sim, &"no_surplus")
				and sim.state.material_count(MATERIAL) == 6 and sim.state.ecology.kelp_evidence(sim.state))
	var sim := _ripe(38157, 8)
	var w := sim.state
	w.tick = 899
	_check("未满周期收两株后仍保留899步", w.ecology.advance(w, {}) and _cut(sim, _quote(sim)).ok
			and _cut(sim, _quote(sim)).ok and _blocked(sim, &"no_surplus"))
	w.tick += 1
	_check("周期最后1步恰生一株，不追补额外产物", w.ecology.advance(w, {}) and w.material_count(MATERIAL) == 2
			and _view(sim).get("surplus") == 1 and _cut(sim, _quote(sim)).ok)
	w.tick += 1296000
	_check("12小时仅生长至上限，手动采收不会离线发货", w.ecology.advance(w, {}) and _view(sim).get("surplus") == 6
			and w.material_count(MATERIAL) == 3 and not w.ecology.can_idle_skip(w))


func _replay_and_reef() -> void:
	var sim := _ripe()
	var q := _quote(sim)
	var old := sim.snapshot()
	if not _check("同档重开，原世界报价不再接受", not q.is_empty() and sim.restore(old).ok
			and _denied(sim, q, &"quote_changed") and not _quote(sim).is_empty()):
		return
	var w := sim.state
	var fresh := _quote(sim)
	var target: Vector2 = fresh.target
	# 构造两端均为浅海、距离不足1格但中间夹深沟的场景。潜水能经过，不代表可跨层收割。
	w.robot.pos = target + Vector2(0.65, 0.65)
	var a := Vector2i(target.floor())
	var between := a + Vector2i.RIGHT
	for cell in [a + Vector2i.ONE, a + Vector2i.DOWN, between]:
		w.water.tiles[cell.y * (w.water.WIDTH + 1) - cell.x] = w.water.SURFACE
	var open: bool = _view(sim).ready
	w.water.tiles[between.y * (w.water.WIDTH + 1) - between.x] = w.water.DEEP
	var across: bool = w.water.can_stand(sim.map, w.robot.pos, w.robot.radius) and _denied(sim, fresh, &"out_of_range")
	w.water.tiles[between.y * (w.water.WIDTH + 1) - between.x] = w.water.REEF
	_check("浅海末株不能穿过深浅分界或礁石斜采", open and across and _denied(sim, fresh, &"out_of_range"))


## 合成旧地理夹具只转换存档形状，保留实物、种群和首通记录，不投放或补发。
func _legacy_shape(data: Dictionary, version: int, access: int) -> Dictionary:
	var old := data.duplicate(true)
	old.schema_version = version
	old.unlocked_level = access
	old.erase("visited")
	old.erase("waypoints")
	old.water.erase("diving")
	return old


func _archive() -> void:
	var sim := Fixture.near_end()
	if not _check("首通前补足12藻，最后1鱼触发真实历史", sim != null
			and sim.load_level(ConfigLoader.load_level_config(0, 38157)).ok and _seed(sim, KELP, 6)
			and _seed(sim, "reef_fish", 1) and sim.state.planet.completed_tick >= 0):
		return
	var old := _legacy_shape(sim.snapshot(), 25, 20)
	if not _check("迁移v25首通且无藻原料", sim.restore(old).ok and sim.state.material_count(MATERIAL) == 0
			and sim.snapshot().planet == old.planet and sim.state.planet.completed_tick == old.planet.completed_tick):
		return
	var history: Dictionary = sim.snapshot().planet
	var total := 0
	for i in 6:
		var q := _quote(sim)
		var r := sim.submit({"type": "harvest_kelp", "payload": q})
		if r.ok and r.events.size() == 1 and r.events[0].type == &"kelp_harvested":
			total += 1
	if not _check("12藻首通后真收6份，同步保留首通快照", total == 6 and sim.snapshot().planet == history
			and sim.query({"kind": "planet"}).regions.west_water.populations.coastal_kelp == 6):
		return
	var raw := sim.snapshot()
	var v26 := _legacy_shape(raw, 26, 20)
	_check("v26恢复历史12藻实存6藻，首通不重复", sim.restore(JSON.parse_string(JSON.stringify(v26, "", true, true))).ok
			and sim.snapshot().planet == history and sim.query({"kind": "planet"}).complete and sim.state.material_count(MATERIAL) == 6)
	var bad := _legacy_shape(raw, 25, 20)
	bad.materials = old.materials
	var before := sim.snapshot()
	_check("旧v25仅历史高于现存仍拒绝", not sim.restore(bad).ok and sim.snapshot() == before)
	var valid := true
	for id in ["region_17", WEST]:
		var altered := raw.duplicate(true)
		altered.planet.archive.regions[id].populations.coastal_kelp = 13 if id == WEST else 7
		valid = valid and not sim.restore(altered).ok
	for id in ["reef_fish", "floating_leaf"]:
		var altered := raw.duplicate(true)
		altered.planet.archive.regions.west_water.populations[id] = 5
		valid = valid and not sim.restore(altered).ok
	_check("不放宽陆地海藻、鱼、浮叶或超过12的历史", valid and sim.snapshot().planet == history)
	var away := sim.load_level(ConfigLoader.load_level_config(1, 38157))
	_check("离区实物仍有凭证但不能远程采收", away.ok and sim.state.ecology.kelp_evidence(sim.state)
			and _blocked(sim, &"habitat_mismatch") and sim.restore(sim.snapshot()).ok)
	var preview := sim.query({"kind": "neighbor", "id": 1})
	_check("预览副本只看种群，不给独立采收报价", preview.has("simulation")
			and preview.simulation.query({"kind": "kelp"}).is_empty()
			and not preview.simulation.submit({"type": "harvest_kelp", "payload": {}}).ok)
