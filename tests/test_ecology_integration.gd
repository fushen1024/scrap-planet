extends SceneTree

## 双岸存档、时钟与模拟入口。仅使用内存夹具及隔离槽，购买和放归均走正式指令。
const EMPTY := {"version": 2, "stock": {}, "plots": {}}
const GRASS := "fiber_grass"
const Carry := preload("res://data/collection_rules.gd")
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


func _new(seed_value := 2024) -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, seed_value))
	sim.state.industry.coins = 300
	var migrated := sim.restore(_historical_profile(sim.snapshot(), 41, 3))
	assert(migrated.ok)


func _clear() -> void:
	for id in sim.state.wastes.keys():
		while sim.state.has_waste(id):
			sim.state.take_one_waste(id)
	# 模拟已经清理完毕的已存地表；同一步重开后按新地表采样，不赠生长时间。
	var loaded := sim.restore(sim.snapshot())
	assert(loaded.ok)


func _cmd(kind: String, species: String, quantity: int, event: StringName) -> bool:
	var payload := {"world_seed": sim.state.world_seed, "level_id": sim.state.level_id,
		"species": species, "quantity": quantity}
	var result := sim.submit({"type": kind, "payload": payload})
	return result.ok and result.events.size() == 1 and result.events[0].type == event and result.events[0].tick == sim.state.tick


func _buy(species: String, quantity: int) -> bool:
	return _cmd("buy_specimen", species, quantity, &"specimen_bought")


func _plant(species: String, quantity: int) -> bool:
	return _cmd("introduce_species", species, quantity, &"species_introduced")


func _reject(data: Dictionary, code := &"invalid_save") -> bool:
	var before := sim.snapshot()
	var res := sim.restore(data)
	return not res.ok and res.code == code and res.events.is_empty() and sim.snapshot() == before


func _versions() -> void:
	_new()
	var before := sim.snapshot()
	var view := sim.query({"kind": "ecology"})
	if not _check("v16 只存空苗库和空地块；查询和工坊不得赠种", before.schema_version >= 16
			and before.get("ecology") == EMPTY and not view.is_empty() and sim.query({"kind": "industry"}).get("ecology") == view
			and sim.query().get("populations") == {} and sim.snapshot() == before):
		return
	var missing := before.duplicate(true)
	missing.erase("ecology")
	_check("v16 缺生态账及显式 null 均拒绝", _reject(missing) and _reject(before.merged({"ecology": null}, true)))
	var ok := true
	for version in range(3, 16):
		var old := _historical_profile(missing, version, 3)
		old.erase("trade")
		if version < 15:
			old.erase("power")
		if version < 14:
			old.erase("merchants")
		if version < 11:
			old.erase("world_seed")
		if version < 10:
			old.erase("freight")
		if version < 7:
			old.erase("water")
		if version < 6:
			old.erase("production")
			old.erase("depots")
		if version < 5:
			old.erase("industry")
		if version == 3:
			old.pollution = sim.state.pollution.to_array()
			for field in ["regions", "generator_version", "unlocked_level", "gate_inside", "base_capacity", "buff_timer"]:
				old.erase(field)
		var fresh := Simulation.new()
		ok = ok and fresh.restore(old).ok and fresh.snapshot().ecology == EMPTY and fresh.query().populations == {}
	_check("v3–15 无生态字段的真实旧格式迁移一律不赠送", ok)
	sim.state.add_materials({"metal": 10, "plastic": 10})
	var q := sim.query({"kind": "merchant_quote", "merchant_id": "salvage_union", "id": "metal", "quantity": 1})
	var solar := {"kind": "solar", "world_seed": sim.state.world_seed, "level_id": 1}
	_check("准备已交易且装太阳能的存档", sim.submit({"type": "merchant_sale", "payload": q}).ok
		and sim.submit({"type": "power_install", "payload": solar}).ok)
	sim.advance_to(25)
	var v15 := _historical_profile(sim.snapshot(), 15, 3)
	v15.erase("journal")
	v15.erase("ecology")
	_check("v15 维持时钟、商会、电网和真实余额", sim.restore(v15).ok and sim.snapshot().ecology == EMPTY
		and sim.state.tick == 25 and sim.state.industry.coins == 306 and sim.snapshot().merchants == v15.merchants
		and sim.snapshot().power == v15.power)
	_check("显式 null 不能冒充省略", _reject(v15.merged({"ecology": null})))
	var blank := v15.merged({"ecology": {"version": 1, "stock": {}, "plots": {}}})
	_check("旧版明确空账经 JSON 整数浮点化仍可读", sim.restore(JSON.parse_string(JSON.stringify(blank, "", true, true))).ok
		and sim.snapshot().ecology == EMPTY)
	_clear()
	_check("购买两枚真实草种，不自动引种", _buy(GRASS, 2) and sim.state.industry.coins == 290
		and sim.snapshot().ecology.stock == {GRASS: 2} and sim.query().populations.is_empty())
	var paid := sim.snapshot()
	var invalid_old := _historical_profile(paid, 15, 3)
	invalid_old.erase("journal")
	_check("旧版本偷带非空苗库被拒，正常存读不再扣币", _reject(invalid_old)
		and sim.restore(paid).ok and sim.snapshot() == paid)


func _growth() -> void:
	_new(0)
	var dirty := sim.snapshot()
	_clear()
	if not _check("世界种子 0 的西岸种一株，余量随人携带", _buy(GRASS, 6) and _plant(GRASS, 1)
			and sim.query().get("populations") == {GRASS: 1} and sim.load_level(ConfigLoader.load_level_config(1, 0)).ok
			and sim.snapshot().ecology.stock == {GRASS: 5} and sim.query().populations.is_empty()):
		return
	_clear()
	if not _check("东岸另种两株，共用库存，区域行没有第二份生态", _plant(GRASS, 2)
			and sim.query().populations == {GRASS: 2} and sim.snapshot().ecology.stock == {GRASS: 3}
			and not sim.snapshot().regions["1"].has("ecology")):
		return
	sim.advance_to(899)
	var raw := sim.snapshot()
	var plots: Dictionary = raw.ecology.plots
	_check("冻结西岸与东岸距离首轮生长均差一步", plots.size() == 2 and plots["1"].tick == 899
		and plots["2"].tick == 899 and plots["1"].elapsed[GRASS] == 899 and plots["2"].elapsed[GRASS] == 899)
	var preview := sim.query({"kind": "neighbor", "id": 1})
	if _check("邻区预览只带当地真实种群，不带主库存", preview.has("simulation")
			and preview.simulation.query().populations == {GRASS: 1} and preview.simulation.snapshot().ecology.stock.is_empty()):
		preview.simulation.setup(ConfigLoader.load_level_config(0, 0))
	var leaked := sim.query()
	leaked.populations.clear()
	_check("邻区预览与种群视图均隔离，重复读取、同一步不重入", sim.advance_to(899).is_empty()
		and sim.snapshot() == raw and sim.query().populations == {GRASS: 2})
	var copy := Simulation.new()
	if not _check("双岸种群 JSON 重开，重走缓存仍保留未满周期", copy.restore(JSON.parse_string(JSON.stringify(raw, "", true, true))).ok
			and copy.snapshot() == raw and copy.restore(raw).ok and copy.snapshot() == raw):
		return
	_bad_plots(raw, dirty)
	_slots(raw)
	_check("第 900 步连续与重开结果相同，两个区域各长一株", sim.advance_to(900) == copy.advance_to(900)
		and sim.snapshot() == copy.snapshot() and sim.snapshot().ecology.plots["1"].populations[GRASS] == 2
		and sim.query().populations[GRASS] == 3)
	sim.state.robot.pos = Vector2(0.03, 32.5)
	sim.submit({"type": "set_move_input", "payload": {"direction": Vector2.LEFT}})
	var crossed := sim.advance_to(901)
	sim.reset_move_input()
	var after := sim.snapshot()
	_check("公路跨岸时同一模拟步只结算一次", crossed.any(func(e): return e.type == &"road_crossed")
		and sim.state.level_id == 1 and after.ecology.plots["1"].elapsed[GRASS] == 1
		and after.ecology.plots["2"].elapsed[GRASS] == 1 and sim.query().populations == {GRASS: 2}
		and copy.restore(after).ok)
	if _check("离开双岸去第三区，只保留已访问两岸的种群", sim.load_level(ConfigLoader.load_level_config(2, 0)).ok
			and sim.query().populations.is_empty() and sim.snapshot().ecology.plots.size() == 2):
		sim.advance_to(1800)
		var away := sim.snapshot()
		_check("两岸均在远区也按同一时钟生长；异地可重开返回", copy.restore(away).ok and copy.snapshot() == away
			and away.ecology.plots["1"].populations[GRASS] == 3 and away.ecology.plots["2"].populations[GRASS] == 4
			and copy.load_level(ConfigLoader.load_level_config(0, 0)).ok and copy.query().populations == {GRASS: 3})
	sim.setup(ConfigLoader.load_level_config(0, 0))
	_check("同种新档不继承旧种群及苗库", sim.snapshot().ecology == EMPTY and sim.query().populations == {})


func _fixture(path: String, data: Dictionary) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	var disk := data.duplicate(true)
	disk.last_wall_time = 1700000000
	var written := file.store_string(JSON.stringify(disk, "", true, true))
	file.close()
	return written


func _slots(raw: Dictionary) -> void:
	var copy := Simulation.new()
	if not _check("双岸种群与半周期可在隔离槽中落盘和覆盖", SaveManager.is_test_directory()
			and SaveManager.save(sim) and SaveManager.save(sim) and SaveManager.load_into(copy) and copy.snapshot() == raw):
		return
	var main := SaveManager.path(SaveManager.SAVE)
	var backup := SaveManager.path(SaveManager.BACKUP)
	for path in [main, backup]:
		var data := raw.duplicate(true)
		if path == main:
			data.ecology.plots["1"].version += 1
		else:
			data.ecology.version += 1
		var ready := _fixture(main, raw) and _fixture(backup, raw) and _fixture(path, data)
		var original := [FileAccess.get_sha256(main), FileAccess.get_sha256(backup)]
		_check("未来生态版本不回退、不覆盖：" + path.get_file(), ready and SaveManager.slots()[0].status == "future"
			and not SaveManager.load_into(copy) and not SaveManager.start_slot(1, "replace").ok and not SaveManager.save(sim)
			and [FileAccess.get_sha256(main), FileAccess.get_sha256(backup)] == original)
	var broken := raw.duplicate(true)
	broken.erase("ecology")
	_check("缺少必需生态账属于损坏，仍可使用有效备份", _fixture(main, broken) and _fixture(backup, raw)
		and SaveManager.slots()[0].status == "backup" and SaveManager.load_into(copy)
		and SaveManager.recovered and copy.snapshot() == raw)


func _bad_plots(raw: Dictionary, dirty: Dictionary) -> void:
	for key in ["1", "2"]:
		for field in ["tick", "world_seed", "region"]:
			var bad := raw.duplicate(true)
			bad.ecology.plots[key][field] = {"tick": 898, "world_seed": 2024, "region": "region_3"}[field]
			_check("拒绝岸区 %s 的伪造字段 %s" % [key, field], _reject(bad))
	var wrong := raw.duplicate(true)
	wrong.regions["1"].ecology = EMPTY
	_check("拒绝远区夹带第二份生态账", _reject(wrong))
	wrong = raw.duplicate(true)
	wrong.regions.erase("1")
	_check("没有已访问岸区就不能恢复当地种群", _reject(wrong))
	wrong = raw.duplicate(true)
	wrong.regions["1"].waste = dirty.waste
	wrong.regions["1"].pollution = dirty.pollution
	_check("真实远区仍脏，不采信已投种的伪造记录", _reject(wrong))
	wrong = _historical_profile(raw, 15, 3)
	wrong.erase("journal")
	wrong.ecology.stock = {}
	var historic_base: int = ConfigLoader.load_level_config(1, sim.state.world_seed).cargo_capacity
	wrong.base_capacity = historic_base
	wrong.cargo_capacity = historic_base + Carry.CAPACITY_PER_LEVEL * int(wrong.upgrades.get("capacity", 0))
	_check("非空地块即使没有剩余种子也不能降级", _reject(wrong))
	for key in ["", "1", "2"]:
		var future := raw.duplicate(true)
		var row: Dictionary = future.ecology if key.is_empty() else future.ecology.plots[key]
		row.version += 1
		_check("较新的生态版本保护整档：" + ("总账" if key.is_empty() else key), _reject(future, &"unsupported_save_version"))


func _products() -> void:
	_new()
	_clear()
	if not _check("按草、花、蝶顺序购买并放归", _buy(GRASS, 9) and _plant(GRASS, 9)
			and _buy("starflower", 4) and _plant("starflower", 4)
			and _buy("meadow_butterfly", 4) and _plant("meadow_butterfly", 4)):
		return
	_check("采余三留六，真实材料进库", _cmd("harvest_fiber", GRASS, 3, &"fiber_harvested")
		and sim.state.material_count("plant_fiber") == 3 and sim.query().populations[GRASS] == 6)
	var result := sim.submit({"type": "refine_fiber", "payload": {"batches": 1}})
	var raw := sim.snapshot()
	_check("加工单次三换三；读档不补领、不重复精制", result.ok and result.events.size() == 1
		and result.events[0].type == &"fiber_refined" and sim.restore(raw).ok
		and sim.state.material_count("plant_fiber") == 0 and sim.state.material_count("bio_resin") == 3
		and not sim.submit({"type": "refine_fiber", "payload": {"batches": 1}}).ok and sim.snapshot() == raw)


func _limit() -> void:
	_new()
	var near := sim.snapshot()
	near.tick = 2147483646
	near.power.grid.last_tick = near.tick
	near.merchants = sim.state.merchants.snapshot(near.tick)
	near.trade = sim.state.merchants.trade_snapshot(near.tick)
	if not _check("边界前一步允许恢复", sim.restore(near).ok):
		return
	_clear()
	if not _check("边界前一步引种", _buy(GRASS, 1) and _plant(GRASS, 1)):
		return
	sim.advance_to(2147483649)
	var last := sim.snapshot()
	_check("世界、电网和生态时钟停在可存档上限，无负数或额外生长", last.tick == 2147483647
		and last.power.grid.last_tick == last.tick and last.ecology.plots["1"].tick == last.tick
		and last.ecology.plots["1"].elapsed[GRASS] == 1 and Simulation.new().restore(last).ok)


func _init() -> void:
	SaveManager.use_test_directory()
	_versions()
	_growth()
	_products()
	_limit()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
