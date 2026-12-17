extends SceneTree

## 只在隔离环境设置资金、转子和清场前提；育种、购买、安装、供电、跨区都用真实模拟。
const SEED := 38157
const LICENSE := {"version": 1, "purchased_tick": -1}
const GUILD := "growers_guild"
const ITEM := "riparian_harvester"
const ROTOR := "precision_rotor/4"
const EXPECTED := 42
var passed := 0
var failed := 0
var sim: Simulation


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _cmd(action: String, payload: Dictionary) -> Dictionary:
	return sim.submit({"type": action, "payload": payload})


func _refused(action: String, payload: Dictionary) -> bool:
	var original := sim.snapshot()
	var result := _cmd(action, payload)
	return not result.ok and result.events.is_empty() and sim.snapshot() == original


func _reject(data: Dictionary, expected := &"invalid_save") -> bool:
	var original := sim.snapshot()
	var result := sim.restore(data)
	return not result.ok and result.code == expected and not result.events and sim.snapshot() == original


func _load(raw: Dictionary) -> bool:
	return sim.restore(JSON.parse_string(JSON.stringify(raw, "", true, true))).ok


func _visit(id: int) -> bool:
	return sim.load_level(ConfigLoader.load_level_config(id - 1, SEED)).ok


func _view() -> Dictionary:
	return sim.query({"kind": "harvesters"})


func _quote() -> Dictionary:
	return sim.query({"kind": "merchant_buy_quote", "merchant_id": GUILD, "id": ITEM})


func _historical(data: Dictionary, version: int, limit: int) -> Dictionary:
	data.schema_version = version
	data.unlocked_level = limit
	data.erase("visited")
	data.erase("waypoints")
	if data.get("water") is Dictionary:
		data.water.erase("diving")
	return data


func _new() -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	if not sim.restore(_historical(sim.snapshot(),41,3)).ok:
		_check("预备旧快移权，但不造到访", false)
		return
	sim.state.industry.coins = 900
	sim.state.industry.discovered = {"precision_rotor": true}
	sim.state.industry.products = {ROTOR: 2, "precision_rotor/0": 1}


func _plant() -> bool:
	for id in sim.state.wastes.keys():
		while sim.state.has_waste(id):
			sim.state.take_one_waste(id)
	if not sim.state.ecology.advance(sim.state, {}):
		return false
	var counts := {"fiber_grass": 12, "starflower": 4, "meadow_butterfly": 4}
	for species in counts:
		var payload := {"world_seed": SEED, "level_id": sim.state.level_id, "species": species, "quantity": counts[species]}
		if not _cmd("buy_specimen", payload).ok or not _cmd("introduce_species", payload).ok:
			return false
	return true


func _configure(enabled: bool, keep := 6, quota := -1) -> Dictionary:
	return _cmd("set_harvester", {"world_seed": SEED, "level_id": sim.state.level_id,
		"enabled": enabled, "keep": keep, "quota": quota})


func _legacy() -> void:
	var fresh := Simulation.new()
	fresh.setup(ConfigLoader.load_level_config(0))
	var first := {"industry": 5, "depots": 6, "production": 6, "water": 7, "freight": 10, "world_seed": 11,
		"merchants": 14, "power": 15, "ecology": 16, "trade": 17, "remediation": 21, "planet": 21, "journal": 22, "recovery": 23}
	for version in range(3, 24):
		var raw := fresh.snapshot()
		raw.erase("harvester_license")
		raw.erase("harvesters")
		_historical(raw,version,1)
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
		if not _load(raw) or sim.snapshot().harvester_license != LICENSE \
				or sim.snapshot().harvesters.sites != {} or sim.state.industry.coins != 0:
			_check("旧档初始化失败 v%d" % version, false)
			return
	_check("v3–23 省略新字段均不赠机组、图纸和收入", true)


func _versions() -> void:
	_new()
	var raw := sim.snapshot()
	_check("空账只保存世界归属和空场址", raw.harvesters == {"version": 1, "world_seed": SEED, "sites": {}})
	for field in ["harvester_license", "harvesters"]:
		var missing := raw.duplicate(true)
		missing.erase(field)
		_check("新格式不可省略、不能用空值：" + field, _reject(missing) and _reject(raw.merged({field: null}, true)))
		var future := raw.duplicate(true)
		future[field].version = 2
		_check("子版本未知须锁档：" + field, _reject(future, &"unsupported_save_version"))
	var old := _historical(raw.duplicate(true),23,3)
	_check("上版显式空账经 JSON 仍可读，但不能是空值", _load(old) and sim.snapshot() == raw
		and _reject(old.merged({"harvesters": null}, true)) and _reject(old.merged({"harvester_license": null}, true)))


func _license() -> bool:
	_new()
	var before := sim.snapshot()
	var quote := _quote()
	var offer := sim.query({"kind": "industry", "harvester": true})
	if not _check("园艺商会、工坊和专用询价均为同一张 50 币单据", quote.get("price") == 50
			and offer.get("harvester_offer", {}).get("quote") == quote
			and sim.query({"kind": "merchants", "trade_quotes": true}).merchants[1].blueprint.quote == quote):
		return false
	_check("询价不解锁，普通和非布尔工坊选项不泄露临时报价", not sim.query({"kind": "industry"}).has("harvester_offer")
		and not sim.query({"kind": "industry", "harvester": 1}).has("harvester_offer")
		and not _view().blueprint and sim.snapshot() == before)
	_check("同种重开使之前报价作废", _load(before) and _refused("merchant_buy", quote))
	var fresh := _quote()
	var result := _cmd("merchant_buy", fresh)
	var bought := sim.snapshot()
	var expected := before.duplicate(true)
	expected.industry.coins -= 50
	expected.harvester_license.purchased_tick = 0
	if not _check("购买只扣一次 50 币并登记图纸，绝不产生销售成就或机组", result.ok and result.events.size() == 1
			and result.events[0].type == &"traded" and result.events[0].payload.action == "buy" and bought == expected
			and _view().blueprint and _refused("merchant_buy", fresh)):
		return false
	_check("有图纸也须有实际达标地块", _view().quotes.is_empty() and _refused("install_harvester", {}))
	_check("未到购买步和降版后夹带图纸均拒绝", _reject(_historical(bought.duplicate(true),23,3))
		and _reject(bought.merged({"harvester_license": {"version": 1, "purchased_tick": 1}}, true)))
	return _check("买后可重开，不能再次购买同一许可", _load(bought) and _quote().is_empty() and sim.snapshot() == bought)


func _install() -> bool:
	if not _check("首岸实种十二草四花四蝶", _plant() and _view().quotes.has(ROTOR)):
		return false
	var view := _view()
	var quote: Dictionary = view.quotes[ROTOR]
	_check("独立、生态园和工坊状态相同，不修改种群", sim.query({"kind": "ecology"}).harvesters == view
		and sim.query({"kind": "industry"}).ecology.harvesters == view and sim.query().harvester == {})
	var stale := sim.snapshot()
	_check("原料只认精确等级；读档、位置或类型变化不能用旧单", _load(stale) and _refused("install_harvester", quote)
		and _refused("install_harvester", _view().quotes[ROTOR].merged({"level_id": true}, true)))
	quote = _view().quotes[ROTOR]
	var result := _cmd("install_harvester", quote)
	var row: Dictionary = sim.snapshot().harvesters.sites.get("1", {})
	if not _check("安装一台仅扣传说转子，默认不启用，重复安装不生效", result.ok and result.events.size() == 1
			and result.events[0].type == &"harvester_installed" and sim.state.industry.products == {ROTOR: 1, "precision_rotor/0": 1}
			and row == {"rotor": ROTOR, "enabled": false, "keep": 6, "quota": -1, "installed_tick": 0, "job": {"remaining": 900}}
			and _refused("install_harvester", quote)):
		return false
	var marker: Dictionary = sim.query().harvester
	_check("绘制只拿真实场址与等级，不能修改权威数据", marker == {"grade": 4, "site": _view().site}
		and marker.site.is_finite() and sim.map.can_stand(marker.site, sim.state.robot.radius))
	marker.clear()
	_check("改动标志副本后仍可见机组，错误开关不改存档", sim.query().harvester.get("grade") == 4
		and _refused("set_harvester", {"world_seed": SEED, "level_id": 1, "enabled": 1, "keep": 6, "quota": -1}))
	var before := sim.snapshot()
	var no_license := before.duplicate(true)
	no_license.harvester_license = LICENSE
	var too_early := before.duplicate(true)
	too_early.harvesters.sites["1"].installed_tick = 1
	_check("不从设备反推图纸，拒绝无许可和未来安装记录", _reject(no_license) and _reject(too_early))
	var configured := _configure(true, 6, 3)
	if not _check("明确启用且设置三份配额才会工作", configured.ok and configured.events.size() == 1
			and configured.events[0].type == &"harvester_changed" and sim.state.material_count("plant_fiber") == 0):
		return false
	var shared: Object = sim.state.get("harvesters")
	if not _check("切岸保留同一全局机组和购买记录，地区不重复存", _visit(2) and sim.state.get("harvesters") == shared
			and _view().blueprint and sim.query().harvester.is_empty() and not sim.snapshot().regions["1"].has("harvesters")):
		return false
	for field in ["harvesters", "harvester_license"]:
		var bad := sim.snapshot()
		bad.regions["1"][field] = bad[field]
		_check("远区重复账拒绝：" + field, _reject(bad))
	var adjacent := sim.query({"kind": "neighbor", "id": 1})
	if _check("可从东岸预览首岸机组", adjacent.has("simulation")):
		var preview: Simulation = adjacent.simulation
		var copy: Dictionary = preview.query().harvester
		_check("预览只复制装机标志，不持有报价、库存或命令权限", copy.get("grade") == 4
			and preview.query({"kind": "harvesters"}).is_empty() and preview.snapshot().harvesters.sites.is_empty()
			and preview.snapshot().harvester_license == LICENSE and not preview.submit({"type": "install_harvester", "payload": quote}).ok)
	return _check("同一张图纸允许另一达标河岸再花一件，不重复扣图纸钱", _plant()
		and _cmd("install_harvester", _view().quotes.get(ROTOR, {})).ok and _configure(true, 6, 3).ok
		and sim.snapshot().harvesters.sites.size() == 2 and sim.state.industry.products == {"precision_rotor/0": 1}
		and sim.state.industry.coins == 482)


func _cuts(events: Array) -> Array:
	return events.filter(func(e): return e.type == &"fiber_harvested" and e.payload.get("automatic", false))


func _dispatch() -> void:
	var start := sim.snapshot()
	if not _check("两岸都按传说品级显示九百步，状态可重开", _load(start) and sim.snapshot() == start
			and _view().installed.period_ticks == 900 and _view().sites.size() == 2):
		return
	sim.state.add_materials({"metal": 3, "plastic": 2})
	if not _check("东岸太阳能替代基地电源", _cmd("power_install", {"world_seed": SEED, "level_id": 2, "kind": "solar"}).ok
			and _cmd("set_power", {"source_id": "starter", "enabled": false}).ok):
		return
	sim.state.facilities.values()[0].input = {"crushed_can": 1}
	sim.advance_to(1)
	var raw := sim.snapshot()
	var grid := sim.query({"kind": "power"})
	var sites: Dictionary = raw.harvesters.sites
	var job := {"remaining": 900, "work_credit": 333333}
	if not _check("普通线和两岸采收共用一张电网，三条产线各得三分之一", grid.get("supply") == 24 and grid.demand == 72
			and raw.power.grid.last_tick == 1 and raw.facilities[0].job.get("work_credit") == 333333
			and sites["1"].job == job and sites["2"].job == job):
		return
	var bad := raw.duplicate(true)
	bad.harvesters.sites["1"].job.work_credit = 1000000
	var foreign := raw.duplicate(true)
	foreign.harvesters.world_seed += 1
	_check("拒绝伪造整步电量、错世界和越级额外字段", _reject(bad) and _reject(foreign)
		and _reject(raw.merged({"harvesters": raw.harvesters.merged({"period_ticks": 1})}, true)))
	var paused := Simulation.new()
	if _check("三分之一工作量存盘可复读", paused.restore(JSON.parse_string(JSON.stringify(raw, "", true, true))).ok
			and paused.snapshot() == raw):
		var lost := paused.submit({"type": "set_power", "payload": {"source_id": "region_02", "enabled": false}})
		_check("全断电不推进任一岸进度，生态时钟仍继续", lost.ok and _cuts(paused.advance_to(60)).is_empty()
			and paused.snapshot().harvesters == raw.harvesters and paused.state.tick == 60
			and paused.snapshot().ecology.plots["1"].tick == 60)
	var batches := sim.advance_to(180)
	_check("首批满六十工作步后两岸各剩八百四十步", batches.any(func(e): return e.type == &"batch_completed" and e.tick == 180)
		and _cuts(batches).is_empty() and _view().sites.all(func(site): return site.remaining == 840))
	var not_yet := sim.advance_to(1859)
	var edge := sim.snapshot()
	if not _check("普通线结束后两岸按半速推进，临界步仍无收益", _cuts(not_yet).is_empty() and sim.state.material_count("plant_fiber") == 0
			and _view().sites.all(func(site): return site.remaining == 1) and edge.power.grid.last_tick == 1859):
		return
	var remote := Simulation.new()
	if not _check("跨区在制离线副本可从同一步恢复", remote.restore(edge).ok and remote._automation_idle_until(1862) == 1859):
		return
	var offline := remote._advance_automation(1859, 1862)
	var online := sim.advance_to(1862)
	var cuts := _cuts(online)
	if not _check("第 1860 步同付两岸，各一份、各扣一草，按区域稳定交付", cuts.size() == 2
			and cuts[0].payload.level_id == 1 and cuts[1].payload.level_id == 2
			and cuts.all(func(e): return e.tick == 1860 and e.payload.quantity == 1)
			and sim.state.material_count("plant_fiber") == 2 and sim.query().populations.fiber_grass == 11):
		return
	var after := sim.snapshot()
	_check("同一离线候选逐项对齐，不因重复推进、重读而再发", offline.ok and _cuts(offline.events) == cuts
		and remote.snapshot().harvesters == after.harvesters and remote.snapshot().power == after.power
		and remote.snapshot().ecology == after.ecology and remote.snapshot().materials == after.materials
		and sim.advance_to(1862).is_empty() and _load(after) and sim.snapshot() == after)
	_check("换区后原远端成为本地，库存和两岸各剩配额不变", _visit(1) and sim.query().populations.fiber_grass == 11
		and sim.state.material_count("plant_fiber") == 2 and _view().sites.all(func(site): return site.quota == 2)
		and sim.snapshot().harvesters == after.harvesters)
	var old := _historical(after.duplicate(true),23,3)
	old.erase("harvester_license")
	_check("不能卸掉许可再降版偷带整套设备", _reject(old))


func _init() -> void:
	SaveManager.use_test_directory()
	_new()
	var raw := sim.snapshot()
	if _check("v24 未买图纸也无采收机", raw.schema_version >= 24 and raw.get("harvester_license") == LICENSE
			and raw.has("harvesters")):
		_legacy()
		_versions()
		if _license() and _install():
			_dispatch()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if passed == EXPECTED and failed == 0 else 1)
