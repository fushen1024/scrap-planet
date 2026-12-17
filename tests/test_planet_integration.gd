extends SceneTree

## 只在隔离测试中使用。造币、成品与已清场地表是前置夹具，不计为玩家旅程；
## 投种、装备、治理、跨区及首达判定均使用真实模拟，不直接写首通标记。
const SEED := 38157
const FACTORIES := [3, 13, 14, 15, 16]
const EXPECTED := 47
const START := 1700000000
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


static func _introduce(sim: Simulation, view: Dictionary, wet: bool, short_fish: bool) -> bool:
	if not view.get("supported", false):
		return false
	for row in view.rows:
		var amount := int(row.goal) - int(short_fish and row.species == "reef_fish")
		var data := {"world_seed": sim.state.world_seed, "level_id": sim.state.level_id,
			"species": row.species, "quantity": amount}
		if wet:
			data["zone"] = "west_water"
		for action in ["buy_specimen", "introduce_species"]:
			if not sim.submit({"type": action, "payload": data}).ok:
				return false
	return true


static func _install(sim: Simulation) -> Dictionary:
	var quote := sim.query({"kind": "remediation_quote", "filter": "filter/0"})
	return sim.submit({"type": "install_filter", "payload": quote})


## 只在隔离夹具里构造历史 v41 通行资格。由正式 codec 迁移，未到访中心仍无访问证据。
static func legacy_fixture_access(sim: Simulation, unlocked: int) -> bool:
	if not SaveManager.is_test_directory() or sim.state.world_size != Vector2i.ZERO:
		return false
	var history := sim.snapshot()
	history.schema_version = 41
	history.unlocked_level = unlocked
	history.erase("visited")
	history.erase("waypoints")
	history.water.erase("diving")
	return sim.restore(history).ok and sim.query({"kind": &"visited"}) == {1: true} \
		and sim.query({"kind": &"waypoints"}).size() == unlocked


## 两种可重用的合成临界夹具；治理与达标的事件仍来自正式命令，不是自然玩家旅程。
static func near_end(mode: String = "growth", world_seed: int = SEED) -> Simulation:
	if mode not in ["growth", "filter"] or not SaveManager.is_test_directory():
		return null
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, world_seed))
	if not legacy_fixture_access(sim, 20):
		return null
	sim.state.industry.coins = 20000
	sim.state.industry.discovered = {"filter": true}
	sim.state.industry.products = {"filter/0": 7}
	sim.state.add_materials({"metal": 17, "plastic": 11, "organic": 4})
	for module in ["float", "dive"]:
		if not sim.submit({"type": "water_module", "payload": {"module": module}}).ok:
			return null
	for key in sim.state.water.finds:
		sim.state.water.taken[key] = true
	for id in range(1, 21):
		if id > 1 and not sim.load_level(ConfigLoader.load_level_config(id - 1, world_seed)).ok:
			return null
		for waste in sim.state.wastes.keys():
			while sim.state.has_waste(waste):
				sim.state.take_one_waste(waste)
		if not sim.state.ecology.advance(sim.state, {}):
			return null
		if id in FACTORIES:
			if not (mode == "filter" and id == 16) and not _install(sim).ok:
				return null
			continue
		var view := sim.query({"kind": "ecology"})
		if not _introduce(sim, view, false, false):
			return null
		if id == 1 and not _introduce(sim, view.west_water, true, mode == "growth"):
			return null
	if mode == "filter" and not sim.load_level(ConfigLoader.load_level_config(15, world_seed)).ok:
		return null
	return sim


func _reject(sim: Simulation, raw: Dictionary, expected := &"invalid_save") -> bool:
	var original := sim.snapshot()
	var result := sim.restore(raw)
	return not result.ok and result.code == expected and not result.events and sim.snapshot() == original


func _ending(events: Array) -> Array:
	return events.filter(func(e): return e.type == &"planet_restored")


## 首区的 v20 夹具没有首达、探索账或主动下潜，还使用原编号通行格式。
static func legacy_v20_before_ending(raw: Dictionary) -> Dictionary:
	var old := raw.duplicate(true)
	old.schema_version = 20
	old.unlocked_level = 1
	for field in ["journal", "planet", "remediation", "recovery", "visited", "waypoints"]:
		old.erase(field)
	old.water.erase("diving")
	return old


func _guards(sim: Simulation) -> void:
	var raw := sim.snapshot()
	var old := legacy_v20_before_ending(raw)
	old.last_wall_time = START
	old.saved_at = START
	_check("v20 完整世界迁移不赠滤芯、不补历史", sim.restore(JSON.parse_string(JSON.stringify(old, "", true, true))).ok
		and sim.snapshot() == raw and sim.query({"kind": "planet_archive"}) == {})
	for field in ["planet", "remediation"]:
		var bad := raw.duplicate(true)
		bad.erase(field)
		_check("v21 缺账或 null 不得恢复：" + field, _reject(sim, bad)
			and _reject(sim, raw.merged({field: null}, true)) and _reject(sim, old.merged({field: null}, true)))
		bad = raw.duplicate(true)
		bad[field].version += 1
		_check("未知版本保护：" + field, _reject(sim, bad, &"unsupported_save_version"))
		_future(sim, bad, SaveManager.SAVE if field == "planet" else SaveManager.BACKUP)
	var wrong := raw.duplicate(true)
	wrong.planet.world_seed = 0
	_check("全星历史绑定原世界", _reject(sim, wrong))
	wrong = raw.duplicate(true)
	wrong.planet.completed_tick = 0
	_check("清理和首通凭证缺失不能写死 100%", _reject(sim, wrong))
	wrong = raw.duplicate(true)
	wrong.remediation.sites["3"] = "filter/0"
	_check("未到访地区不接受预装滤芯", _reject(sim, wrong))


func _write(name: String, data: Dictionary) -> bool:
	var file := FileAccess.open(SaveManager.path(name), FileAccess.WRITE)
	if file == null:
		return false
	var disk := data.duplicate(true)
	disk.last_wall_time = START
	var ok := file.store_string(JSON.stringify(disk, "", true, true))
	file.close()
	return ok


func _future(sim: Simulation, newer: Dictionary, file: String) -> void:
	SaveManager.use_test_directory()
	var made := _write(SaveManager.SAVE, sim.snapshot()) and _write(SaveManager.BACKUP, sim.snapshot()) and _write(file, newer)
	var before := FileAccess.get_sha256(SaveManager.path(file))
	_check("主备任一未来版本不回退、不覆盖：" + file, made and SaveManager.slots()[0].status == "future"
		and not SaveManager.prepare_continue(1, START + 1).ok and not SaveManager.save(sim)
		and FileAccess.get_sha256(SaveManager.path(file)) == before)
	SaveManager.use_test_directory()


func _load_changes() -> void:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	if not legacy_fixture_access(sim, 2):
		return
	sim.state.industry.coins = 8
	sim.state.industry.products = {"factory_kit/0": 1, "filter/4": 1}
	sim.state.industry.discovered = {"factory_kit": true, "filter": true}
	sim.state.add_materials({"metal": 3, "plastic": 2})
	for key in sim.state.wastes.keys():
		while sim.state.has_waste(key):
			sim.state.take_one_waste(key)
	sim.state.ecology.advance(sim.state, {})
	var plant := {"world_seed": SEED, "level_id": 1, "species": "fiber_grass", "quantity": 1}
	if not _check("已付费草地种群建立半周期", sim.submit({"type": "buy_specimen", "payload": plant}).ok
			and sim.submit({"type": "introduce_species", "payload": plant}).ok and sim._advance_automation(0, 20).ok
			and sim.snapshot().ecology.plots["1"].elapsed.fiber_grass == 20):
		return
	var before := sim.query({"kind": "planet"})
	var upgrade := sim.query({"kind": "workbench_quote", "kit": "factory_kit/0"})
	var result := sim.submit({"type": "upgrade_workbench", "payload": upgrade})
	_check("工作台升级同一步使缓存报告和生境变为有负荷", result.ok and before.regions.region_1.industrial_load == 0
		and sim.query({"kind": "planet"}).regions.region_1.industrial_load == 1
		and sim.query({"kind": "ecology"}).industrial_load == 1)
	var old := sim.query({"kind": "remediation_quote", "filter": "filter/4"})
	var added := sim.submit({"type": "power_install", "payload": {"world_seed": SEED, "level_id": 1, "kind": "biomass"}})
	var off := sim.submit({"type": "set_power", "payload": {"source_id": "region_01", "enabled": false}})
	_check("机组停机不消除设备治理义务，旧报价不再适用", added.ok and off.ok and not old.is_empty()
		and not sim.submit({"type": "install_filter", "payload": old}).ok
		and sim.query({"kind": "remediation"}).industrial_load == 2 and sim.state.industry.products.get("filter/4") == 1)
	if not _check("离开并重开不能让有负荷的种群偷长", sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok
			and sim.restore(sim.snapshot()).ok and sim._advance_automation(20, 45).ok
			and sim.snapshot().ecology.plots["1"].elapsed.fiber_grass == 20
			and sim.load_level(ConfigLoader.load_level_config(0, SEED)).ok):
		return
	var quote := sim.query({"kind": "remediation_quote", "filter": "filter/4"})
	var fixed := sim.submit({"type": "install_filter", "payload": quote})
	_check("一件精确滤芯覆盖本场两源，已暂停时间不补算", fixed.ok and fixed.events.size() == 1
		and sim.state.industry.products.is_empty() and sim.query({"kind": "ecology"}).industrial_load == 0
		and sim.query({"kind": "planet"}).regions.region_1.industrial_load == 0
		and sim._advance_automation(45, 50).ok and sim.snapshot().ecology.plots["1"].elapsed.fiber_grass == 25)


func _commands() -> void:
	var sim := near_end("filter")
	if not _check("真实 20 区和西水清完仍差 16 区治理", sim != null):
		return
	var before := sim.snapshot()
	var current := sim.query({"kind": "planet"})
	if not _check("全清不等于通关，仍有一个未治理工业区", current.remaining == 0 and not current.complete
			and current.regions.region_16.industrial_load == 1 and current.completed_tick == -1
			and current.display_basis_points < 10000 and current.display_percent < 100 and current.archive == {}):
		return
	var view := sim.query({"kind": "remediation"})
	var quote := sim.query({"kind": "remediation_quote", "filter": "filter/0"})
	_check("治理和工坊报价完全一致，查询不改档", not quote.is_empty() and view.quotes["filter/0"] == quote
		and sim.query({"kind": "ecology"}).remediation == view
		and sim.query({"kind": "industry"}).ecology.remediation == view and sim.snapshot() == before)
	var forged := quote.duplicate()
	forged.level_id = true
	var result := sim.submit({"type": "install_filter", "payload": forged})
	_check("伪造报价无扣款、无事件、无首通", not result.ok and result.events == [] and sim.snapshot() == before)
	if not _check("四地滤芯与未通关世界重开", sim.restore(JSON.parse_string(JSON.stringify(before, "", true, true))).ok
			and sim.snapshot() == before):
		return
	result = sim.submit({"type": "install_filter", "payload": quote})
	_check("重开后同种同档旧报价不可重放", not result.ok and result.events == [] and sim.snapshot() == before)
	var after := _install(sim)
	if not _check("成功治理仅扣一件，当步追加一次真实首通事件", after.ok and after.events.size() == 2
			and after.events[0].type == &"filter_installed" and after.events[1].type == &"planet_restored"
			and after.events[1].tick == 0 and after.events[1].payload.world_seed == SEED
			and sim.state.industry.products["filter/0"] == 2):
		return
	var completed := sim.snapshot()
	var report := sim.query({"kind": "planet"})
	var archive := sim.query({"kind": "planet_archive"})
	if not _check("首通历史 21 行与瞬时报告独立", report.complete and report.display_basis_points == 10000
			and report.completed_tick == 0 and report.archive == archive and archive.get("regions", {}).size() == 21):
		return
	archive.regions.clear()
	report.regions.clear()
	_check("归档和报告均为深拷贝，重复安装无效", sim.query({"kind": "planet_archive"}).regions.size() == 21
		and sim.query({"kind": "planet"}).regions.size() == 21 and not _install(sim).ok and sim.snapshot() == completed)
	for field in ["planet", "remediation"]:
		var bad := completed.duplicate(true)
		bad.regions["1"][field] = completed[field]
		_check("禁止分区夹带全局账：" + field, _reject(sim, bad))
		bad = completed.duplicate(true)
		bad.erase("planet" if field == "remediation" else "remediation")
		bad.schema_version = 20
		bad.erase("journal")
		_check("不得降版带入治理或首通：" + field, _reject(sim, bad))
	var removed := completed.duplicate(true)
	removed.planet.completed_tick = -1
	removed.planet.archive = {}
	_check("已真实达标的 v21 不可删除历史后再次领取", _reject(sim, removed))
	var impossible := completed.duplicate(true)
	impossible.planet.archive.regions.west_water.populations.reef_fish = 0
	_check("历史鱼群保护线不能伪造", _reject(sim, impossible))
	_check("已通关重开不重发", sim.restore(JSON.parse_string(JSON.stringify(completed, "", true, true))).ok
		and _ending(sim.advance_to(1)).is_empty() and sim.snapshot().planet == completed.planet)
	var planet: Object = sim.state.planet
	var treatment: Object = sim.state.remediation
	if not _check("跨区共享同一份治理和星球历史", sim.load_level(ConfigLoader.load_level_config(0, SEED)).ok
			and sim.state.planet == planet and sim.state.remediation == treatment):
		return
	var power := sim.submit({"type": "power_install", "payload": {"world_seed": SEED, "level_id": 1, "kind": "biomass"}})
	var lost := sim.query({"kind": "planet"})
	_check("通关后新增生物质机组，当步负荷变动且不撤销原首达", power.ok and power.events.size() == 1
		and sim.query({"kind": "ecology"}).industrial_load == 1 and not lost.complete
		and lost.completed_tick == 0 and lost.archive == completed.planet.archive)
	var degraded := sim.snapshot()
	_check("现状回落的世界仍可恢复真实历史", sim.restore(degraded).ok and sim.snapshot() == degraded
		and not sim.query({"kind": "planet"}).complete)
	var healed := _install(sim)
	_check("再次达标只发治理事件，不二次通关", healed.ok and healed.events.size() == 1
		and sim.query({"kind": "planet"}).complete and sim.snapshot().planet == completed.planet)
	if not _check("可从东岸回望已治理首区", sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok):
		return
	var adjacent := sim.query({"kind": "neighbor", "id": 1})
	var seen := sim.snapshot()
	if _check("邻区只读安装状态", adjacent.has("simulation") and adjacent.simulation.query().get("filter_installed") == true):
		var preview: Simulation = adjacent.simulation
		_check("邻区不持有全局历史、报价或物品", preview.query({"kind": "planet"}) == {}
			and preview.query({"kind": "planet_archive"}) == {} and preview.query({"kind": "remediation"}) == {}
			and not _install(preview).ok and preview.state.industry.products.is_empty() and sim.snapshot() == seen)


func _growth() -> void:
	var sim := near_end("growth")
	if not _check("西水礁鱼唯差一条，其余地区均满足", sim != null):
		return
	var raw := sim.snapshot()
	var view := sim.query({"kind": "planet"})
	if not _check("最后一区已清且西水未达标，不提前四舍五入", view.remaining == 0 and not view.complete
			and view.completed_tick == -1 and view.display_percent == 99 and view.display_basis_points < 10000
			and view.regions.west_water.populations.reef_fish == 3 and sim.snapshot() == raw):
		return
	var events := sim.advance_to(2699)
	_check("区域解锁事件保留，最后一轮生长前仍未通关", events.any(func(e): return e.type == &"level_cleared")
		and _ending(events).is_empty() and sim.query({"kind": "planet_archive"}).is_empty())
	var copy := Simulation.new()
	if not _check("离线切片可从临界世界继续", copy.restore(sim.snapshot()).ok):
		return
	var offline := copy._advance_automation(2699, 2703)
	var timing := _ending(offline.events)
	_check("离线首达落在 2700 而非切片尾，不重复派发", timing.size() == 1 and timing[0].tick == 2700
		and copy.snapshot().planet.completed_tick == 2700)
	var pulse := _ending(sim.advance_to(2703))
	_check("在线同一步达成，历史与离线相同", pulse.size() == 1 and pulse[0].tick == 2700
		and copy.snapshot().planet == sim.snapshot().planet and sim.query({"kind": "planet"}).complete)
	_check("跨步及同一步继续均不重发", sim.advance_to(2703).is_empty() and _ending(sim.advance_to(2710)).is_empty())


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	# 对照对象通过同一历史许可解码，避免把 v20 的编号 1 和新档空编号 0 当成玩法变化。
	var comparable := legacy_fixture_access(sim, 1)
	var raw := sim.snapshot()
	_check("v21 单份治理与首通账", comparable and raw.schema_version == WorldState.SCHEMA_VERSION
		and raw.schema_version >= 21 and raw.has("remediation") and raw.has("planet"))
	var report := sim.query({"kind": "planet"})
	_check("开局 20 个陆区与西水合计 84,992 格，全星球未完成", report.get("area") == 84992
		and report.regions.size() == 21 and report.total == report.remaining and not report.complete)
	_guards(sim)
	_load_changes()
	_commands()
	_growth()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == EXPECTED else 1)
