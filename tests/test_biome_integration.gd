extends SceneTree

## 只在隔离目录构造环境。清场、材料和余额为夹具；引种、换区、重开走实际模拟。
const Settlement  := preload("res://systems/progress/offline_settlement.gd")
const SEED := 38157
const Carry := preload("res://data/collection_rules.gd")
const WEST := "west_water"
const LEVELS := {4: "dune_grass", 9: "copper_pine", 12: "river_reed", 17: "coastal_kelp"}
const EXPECTED := 55
const START := 1700000000
var sim: Simulation
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


## 从合法旧记录恢复编号快移，保持生态夹具原定的钟表步数。
## 旧版没有探索、快移点或主动潜水字段。
func _historical_profile(source: Dictionary, schema: int, limit: int) -> Dictionary:
	var old := source.duplicate(true)
	old.schema_version = schema
	old.unlocked_level = limit
	old.erase("visited")
	old.erase("waypoints")
	old.water.erase("diving")
	return old


func _new() -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	sim.state.industry.coins = 3000
	var migrated := sim.restore(_historical_profile(sim.snapshot(), 41, 20))
	assert(migrated.ok)


func _visit(id: int) -> bool:
	return sim.load_level(ConfigLoader.load_level_config(id - 1, SEED)).ok


func _clear() -> bool:
	for id in sim.state.wastes.keys():
		while sim.state.has_waste(id):
			sim.state.take_one_waste(id)
	return sim.restore(sim.snapshot()).ok


func _cmd(action: String, id: String, water := false) -> bool:
	var payload := {"world_seed": SEED, "level_id": sim.state.level_id, "species": id, "quantity": 1}
	if water:
		payload["zone"] = WEST
	var result := sim.submit({"type": action, "payload": payload})
	return result.ok and result.events.size() == 1


func _seed(id: String, water := false) -> bool:
	return _cmd("buy_specimen", id, water) and _cmd("introduce_species", id, water)


func _step(count: int) -> bool:
	while count > 0:
		var batch := mini(count, Simulation.OFFLINE_SLICE)
		if not sim._advance_automation(sim.state.tick, sim.state.tick + batch).ok:
			return false
		count -= batch
	return true


func _reject(data: Dictionary, expected := &"invalid_save") -> bool:
	var original := sim.snapshot()
	var result := sim.restore(data)
	return not result.ok and result.code == expected and result.events.is_empty() and sim.snapshot() == original


func _fixture(name: String, data: Dictionary) -> bool:
	var fd := FileAccess.open(SaveManager.path(name), FileAccess.WRITE)
	if fd == null:
		return false
	var ok := fd.store_string(JSON.stringify(data, "", true, true))
	fd.close()
	return ok


func _versions() -> void:
	_new()
	var raw := sim.snapshot()
	_check("v20 生态主账 v2，未开垦无种群", raw.schema_version == WorldState.SCHEMA_VERSION and raw.schema_version >= 20
		and raw.ecology == {"version": 2, "plots": {}, "stock": {}} and sim.query().get("water_populations") == {})
	_check("没有水域模块时不能放养", not _cmd("introduce_species", "coastal_kelp", true) and sim.snapshot() == raw)
	if not _check("准备已购种、两岸实有种群的旧档样本", _clear() and _seed("fiber_grass") and _visit(2)
			and _clear() and _seed("starflower") and _cmd("buy_specimen", "fiber_grass") and _step(27)):
		return
	var actual := sim.snapshot()
	# 旧版只有种群事实；迁移不可凭这些种群倒推引种时间。
	actual.journal = raw.journal
	# v16–19 的基础舱由当时所在东岸决定。只把预期恢复快照投影成历史容量，
	# 不修改正在运行的 v42 随身舱，也不改物品、生态或时钟。
	var historic_base: int = ConfigLoader.load_level_config(1, SEED).cargo_capacity
	actual.base_capacity = historic_base
	actual.cargo_capacity = historic_base + Carry.CAPACITY_PER_LEVEL * int(actual.upgrades.get("capacity", 0))
	for version in range(16, 20):
		# 旧版只有双岸三种。直接使用旧版六字段记录而非把新版账本降版本。
		var old := _historical_profile(actual, version, 20)
		old.erase("journal")
		old.erase("planet")
		old.erase("remediation")
		old.ecology = {"version": 1, "stock": {"fiber_grass": 1}, "plots": {
			"1": {"version": 1, "region": "region_1", "tick": 27, "world_seed": SEED,
				"populations": {"fiber_grass": 1}, "elapsed": {"fiber_grass": 27}},
			"2": {"version": 1, "region": "region_2", "tick": 27, "world_seed": SEED,
				"populations": {"starflower": 1}, "elapsed": {"starflower": 27}}}}
		old.saved_at = 1
		if version < 17:
			old.erase("trade")
		if version < 18:
			old.industry.erase("bench_level")
		if version == 19:
			old.last_wall_time = START
		var copy := Simulation.new()
		_check("v%d 双岸原始种群、苗种与周期迁移不增发" % version,
			copy.restore(JSON.parse_string(JSON.stringify(old, "", true, true))).ok and copy.snapshot() == actual)
		var bad := old.duplicate(true)
		bad.ecology.stock["dune_grass"] = 1
		_check("v%d 不能夹带新版物种" % version, _reject(bad))
		if version == 19 and _fixture(SaveManager.SAVE, old):
			var opened := SaveManager.prepare_continue(1, START + 1)
			_check("v19 磁盘水位不重置，候选仍含原种群", opened.ok and opened.source.last_wall_time == START
				and opened.source.tick == 27 and opened.simulation.snapshot() == actual)
	var wrong := _historical_profile(actual, 19, 20)
	wrong.erase("journal")
	wrong.erase("planet")
	wrong.erase("remediation")
	_check("生态 v2 非空不可藏进 v19", _reject(wrong))
	wrong = sim.snapshot()
	wrong.ecology.version = 1
	_check("v20 拒绝旧格式账本", _reject(wrong))


func _profiles() -> void:
	_new()
	var dirty := {}
	for id in LEVELS:
		var species: String = LEVELS[id]
		if not _visit(id):
			_check("无法进入区域 %d" % id, false)
			return
		dirty[str(id)] = sim.state.region_save()
		var view := sim.query({"kind": "ecology"})
		var allowed: bool = view.supported and view.rows.any(func(row): return row.species == species)
		if not _check("真实区域 %d 投种 %s" % [id, species], allowed and _clear() and _seed(species)
				and sim.query().populations == {species: 1} and sim.query().water_populations.is_empty()):
			return
	if not _check("已开垦的远区跨越缓存并恢复，工业区不伪造自然种群", _visit(3)
			and not sim.query({"kind": "ecology"}).supported and _step(19) and not sim.state.ecology.can_idle_skip(sim.state)):
		return
	var raw := sim.snapshot()
	var decoded: Dictionary = JSON.parse_string(JSON.stringify(raw, "", true, true))
	var ok := true
	for id in LEVELS:
		var record: Dictionary = raw.ecology.plots[str(id)]
		ok = ok and record.tick == 19 and record.elapsed[LEVELS[id]] == 19
	_check("四个远区使用同一时钟，JSON 重开连续两次等价", ok and sim.restore(decoded).ok
		and sim.snapshot() == raw and sim.restore(raw).ok and sim.snapshot() == raw)
	var preview := sim.query({"kind": "neighbor", "id": 4})
	_check("非双岸邻区只复制当地种群，不复制苗库", preview.has("simulation")
		and preview.simulation.query().populations == {"dune_grass": 1}
		and preview.simulation.snapshot().ecology.plots.size() == 1 and preview.simulation.snapshot().ecology.stock == {})
	for id in LEVELS:
		var key := str(id)
		var bad := raw.duplicate(true)
		bad.regions[key] = dirty[key]
		_check("未清理的 %d 区不能借缓存恢复" % id, _reject(bad))
		bad = raw.duplicate(true)
		bad.ecology.plots[key].world_seed = 1
		_check("拒绝 %d 区跨世界种群" % id, _reject(bad))
	var wrong := raw.duplicate(true)
	wrong.regions.erase("9")
	_check("未访问森林不得夹带种群", _reject(wrong))
	wrong = raw.duplicate(true)
	wrong.ecology.plots["4"].populations = {"copper_pine": 1}
	wrong.ecology.plots["4"].elapsed = {"copper_pine": 19}
	_check("同量错种不接受", _reject(wrong))
	wrong = raw.duplicate(true)
	wrong.regions["9"].map_id = wrong.regions["4"].map_id
	_check("错误的真实地图归属不被缓存跳过", _reject(wrong))
	wrong = raw.duplicate(true)
	wrong.ecology.plots["4"].quality = 10000
	_check("不从存档采信质量规则", _reject(wrong))
	wrong = raw.duplicate(true)
	wrong.ecology.plots["3"] = wrong.ecology.plots["4"].duplicate(true)
	wrong.ecology.plots["3"].region = "region_3"
	_check("工业区不接受伪造种群", _reject(wrong))
	wrong = raw.duplicate(true)
	wrong.ecology.plots["04"] = wrong.ecology.plots["4"]
	wrong.ecology.plots.erase("4")
	_check("区域字符串必须规范", _reject(wrong))
	_check("回到森林保持半周期，持续自动生长", _visit(9) and _step(30)
		and sim.snapshot().ecology.plots["9"].elapsed.copper_pine == 49)
	_settlement(raw)
	_future(raw)


func _settlement(raw: Dictionary) -> void:
	SaveManager.use_test_directory()
	var disk := raw.duplicate(true)
	disk.last_wall_time = START
	if not _fixture(SaveManager.SAVE, disk):
		_check("无法准备结算夹具", false)
		return
	var job := Settlement.new()
	var result := job.begin(1, START + 30)
	for _i in range(100):
		if result.phase != &"running":
			break
		result = job.pump()
	if not _check("工业区离线结算三十秒只推进自动时钟", result.phase == &"done"
			and result.simulation.state.tick == 919 and result.simulation.state.industry.coins == sim.state.industry.coins):
		return
	var reopened := SaveManager.prepare_continue(1, START + 30)
	var once: bool = reopened.ok and reopened.source.last_wall_time == START + 30
	for id in LEVELS:
		var record: Dictionary = reopened.simulation.snapshot().ecology.plots[str(id)]
		once = once and record.tick == 919 and record.populations[LEVELS[id]] == 2 and record.elapsed[LEVELS[id]] == 19
	_check("所有异区只增长一次，余量与水位同步写盘", once)


func _future(raw: Dictionary) -> void:
	SaveManager.use_test_directory()
	var disk := raw.duplicate(true)
	disk.last_wall_time = START
	for name in [SaveManager.SAVE, SaveManager.BACKUP]:
		var newer := disk.duplicate(true)
		if name == SaveManager.SAVE:
			newer.ecology.version = 3
		else:
			newer.ecology.plots["9"].version = 2
		var prepared := _fixture(SaveManager.SAVE, disk) and _fixture(SaveManager.BACKUP, disk) and _fixture(name, newer)
		var original := FileAccess.get_sha256(SaveManager.path(name))
		_check("未来生态版本保护主备：" + name, prepared and _reject(newer, &"unsupported_save_version")
			and not SaveManager.prepare_continue(1, START + 1).ok and SaveManager.slots()[0].status == "future"
			and not SaveManager.save(sim) and FileAccess.get_sha256(SaveManager.path(name)) == original)


func _water() -> void:
	_new()
	sim.state.add_materials({"metal": 11, "plastic": 7, "organic": 4})
	var equipped: bool = sim.submit({"type": "water_module", "payload": {"module": "float"}}).ok \
		and sim.submit({"type": "water_module", "payload": {"module": "dive"}}).ok
	for id in sim.state.water.finds:
		sim.state.water.taken[id] = true
	# 后面的“仅西水”夹具保留真实首种地；不能删掉首种陆地却留着它的历史。
	if not _check("西水与首区陆地分别投种，各占独立账户", equipped and _clear() and _seed("coastal_kelp", true)
			and _seed("fiber_grass") and sim.query().populations == {"fiber_grass": 1}
			and sim.query().water_populations == {"coastal_kelp": 1}
			and sim.query({"kind": "journal"}).entries.species_introduced.level_id == 21):
		return
	var raw := sim.snapshot()
	var sites := sim.query({"kind": "habitat_sites"})
	if _check("一次查询同时取真实河岸与西水绘制点", sites.get("land", {}).get("profile") == "meadow"
			and sites.get("water", {}).get("profile") == WEST and not sites.water.anchors.coastal_kelp.is_empty()):
		sites.land.anchors.fiber_grass.clear()
		sites.water.anchors.coastal_kelp.clear()
		var again := sim.query({"kind": "habitat_sites"})
		_check("绘图点深拷贝，不随帧塞入 collection", not again.land.anchors.fiber_grass.is_empty()
			and not again.water.anchors.coastal_kelp.is_empty() and not sim.query().has("anchors") and sim.snapshot() == raw)
	var water: Dictionary = sim.query().water_populations
	water.clear()
	_check("西水种群与查询副本不共享", sim.snapshot() == raw and sim.query().water_populations == {"coastal_kelp": 1})
	if not _check("西水离区仍走全局时钟，不在东岸复制海域", _visit(2) and _step(11)
			and sim.query().water_populations == {} and sim.query({"kind": "ecology"}).west_water == {}
			and sim.snapshot().ecology.plots[WEST].tick == 11):
		return
	var away := sim.snapshot()
	_check("从东岸读档恢复真实水域，不重复扣币", sim.restore(away).ok and sim.snapshot() == away)
	var preview := sim.query({"kind": "neighbor", "id": 1})
	if _check("邻区西岸携带原水况与独立陆地种群", preview.has("simulation")
			and preview.simulation.query().populations == {"fiber_grass": 1}
			and preview.simulation.query().water_populations == {"coastal_kelp": 1}):
		preview.simulation.state.water.taken.clear()
		_check("邻区预览修改不改变真实水域", sim.snapshot() == away)
	var west_only := away.duplicate(true)
	west_only.ecology.plots.erase("1")
	var isolated := Simulation.new()
	var wet_only: bool = isolated.restore(west_only).ok and isolated.query({"kind": "habitat_sites"}).get("water") == {}
	if wet_only:
		var neighbor := isolated.query({"kind": "neighbor", "id": 1})
		wet_only = neighbor.has("simulation") and neighbor.simulation.query().populations == {} \
			and neighbor.simulation.query().water_populations == {"coastal_kelp": 1}
	_check("只有西水有种群时仍重建首区，东岸不显示西水锚点", wet_only)
	var bad := away.duplicate(true)
	bad.regions["1"].water = away.water
	_check("禁止在远区行夹带第二套水域清理状态", _reject(bad))
	bad = away.duplicate(true)
	bad.regions.erase("1")
	bad.ecology.plots.erase("1")
	_check("未访问首区不得仅凭全局海图还原西水", _reject(bad))
	bad = away.duplicate(true)
	bad.water.taken = []
	_check("污水未清不能伪造种群", _reject(bad))
	bad.water.equipment = 0
	_check("无模块不可带入海洋种群", _reject(bad))
	_check("返回首区不丢失水生种群与半周期", _visit(1) and sim.query().water_populations == {"coastal_kelp": 1}
		and sim.snapshot().ecology.plots[WEST].elapsed.coastal_kelp == 11
		and sim.query({"kind": "habitat_sites"}).get("water", {}).get("profile") == WEST)


func _false_water() -> void:
	var fake := Simulation.new()
	fake.setup(ConfigLoader.load_test_map())
	var dry := fake.snapshot()
	var real := WorldState.new()
	real.setup(ConfigLoader.load_level_config(0))
	real.water.equipment = 2
	dry.water = real.water.snapshot()
	dry.water.diving = false
	var restored := fake.restore(dry)
	var snapshot := fake.snapshot()
	var with_plot := dry.duplicate(true)
	with_plot.ecology.plots[WEST] = {"version": 1, "world_seed": dry.world_seed, "region": WEST,
		"tick": 0, "populations": {"coastal_kelp": 1}, "elapsed": {"coastal_kelp": 0}}
	# v42 可保留玩家装备，但实际西水收取必须有已核验的真首岸来源。
	var no_origin := dry.duplicate(true)
	no_origin.water.taken = real.water.finds.keys()
	_check("测试地图的装备有效，但不能冒充真实西岸或凭空承认收取",
		restored.ok and fake.state.water.equipment == 2 and not fake.state.water.active
		and fake.query({"kind": "habitat_sites"}).get("water", {}) == {}
		and not fake.restore(no_origin).ok and not fake.restore(with_plot).ok and fake.snapshot() == snapshot)


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_versions()
	_profiles()
	_water()
	_false_water()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == EXPECTED else 1)
