extends SceneTree

## L: 只注入测试库存；选址、扣件、按格计价、接线、分电与跨区均走模拟入口。
const SEED := 38157
const EXPECTED := 56
const KIT := "factory_kit/4"
const DEPOT := Vector2(4.5, 28.5)
const EMPTY := {"version": 1, "world_seed": SEED, "sites": {}}
var sim: Simulation
var passed := 0
var failed := 0


static func supplied(grade := 4, seed_id := SEED) -> Simulation:
	var source := Simulation.new()
	source.setup(ConfigLoader.load_level_config(0, seed_id))
	# 历史夹具的许可证允许在固定步立即离开；不再直接赋运行态属性。
	var saved := legacy_profile(source.snapshot(), 41)
	saved.unlocked_level = 3
	if not source.restore(saved).ok:
		return null
	source.state.industry.coins = 1000
	source.state.industry.discovered = {"factory_kit": true}
	source.state.industry.products = {"factory_kit/%d" % grade: 1}
	source.state.add_materials({"plant_fiber": 12})
	return source


static func legacy_profile(data: Dictionary, version: int) -> Dictionary:
	var raw := data.duplicate(true)
	raw.schema_version = version
	raw.erase("visited")
	raw.erase("waypoints")
	if raw.get("water") is Dictionary:
		raw.water.erase("diving")
	return raw


static func locate(source: Simulation, kit: String) -> Dictionary:
	for y in range(31, 51):
		for x in range(8, 41):
			var request := {"kind": "refinery_build_quote", "position": Vector2(x + 0.5, y + 0.5), "kit": kit}
			var quote := source.query(request)
			if not quote.is_empty():
				return quote
	return {}


static func built(grade := 4, seed_id := SEED) -> Simulation:
	var source := supplied(grade, seed_id)
	if source == null:
		return null
	var q := locate(source, "factory_kit/%d" % grade)
	if q.is_empty() or not source.submit({"type": "build_refinery", "payload": q}).ok:
		return null
	return source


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


func _view() -> Dictionary:
	return sim.query({"kind": "refinery"})


func _legacy() -> void:
	var fresh := Simulation.new()
	fresh.setup(ConfigLoader.load_level_config(0))
	var first := {"industry": 5, "depots": 6, "production": 6, "water": 7, "freight": 10, "world_seed": 11,
		"merchants": 14, "power": 15, "ecology": 16, "trade": 17, "remediation": 21, "planet": 21, "journal": 22, "recovery": 23,
		"harvester_license": 24, "harvesters": 24}
	for version in range(3, 25):
		var raw := legacy_profile(fresh.snapshot(), version)
		raw.erase("refineries")
		raw.unlocked_level = 1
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
		if not _load(raw) or sim.snapshot().refineries.sites != {} or not sim.state.materials.is_empty() or sim.state.industry.coins != 0:
			_check("旧档初始化失败 v%d" % version, false)
			return
	_check("v3–24 省略新字段均不赠厂房、材料和收入", true)


func _configure(enabled: bool, keep: int) -> bool:
	var args := {"world_seed": SEED, "level_id": sim.state.level_id, "enabled": enabled, "keep": keep}
	var result := _cmd("set_refinery", args)
	return result.ok and result.events.size() == 1 and result.events[0].type == &"refinery_changed"


func _visit(id: int) -> bool:
	return sim.load_level(ConfigLoader.load_level_config(id - 1, SEED)).ok


func _versions() -> void:
	sim = supplied()
	var raw := sim.snapshot()
	var missing := raw.duplicate(true)
	missing.erase("refineries")
	_check("新格式不可省略或伪造成空值", _reject(missing) and _reject(raw.merged({"refineries": null}, true)))
	var future := raw.duplicate(true)
	future.refineries.version = 2
	_check("未知子版本锁档不覆盖", _reject(future, &"unsupported_save_version"))
	var old := legacy_profile(raw, 24)
	_check("上一版同世界空账可迁移，空值或世界不符拒绝", _load(old) and sim.snapshot() == raw
		and _reject(old.merged({"refineries": null}, true))
		and _reject(old.merged({"refineries": EMPTY.merged({"world_seed": SEED + 1}, true)}, true)))


func _manual() -> void:
	sim = supplied()
	var before := sim.snapshot()
	var offer := locate(sim, KIT)
	if not _check("真实地图上按库存套件询价，不改玩家状态", not offer.is_empty() and sim.snapshot() == before):
		return
	var menu := sim.query({"kind": "industry", "refinery": true, "position": offer.position, "kit": KIT})
	_check("工坊按需询价，与独立预览相同", menu.get("refinery") == _view() and menu.get("refinery_quote") == offer
		and menu.get("refinery_index") == -1 and not sim.query({"kind": "industry", "refinery": 1}).has("refinery"))
	_check("拒绝非格心、区域外和普通厂房重叠坐标", sim.query({"kind": "refinery_build_quote", "position": Vector2.ZERO, "kit": KIT}).is_empty()
		and sim.query({"kind": "refinery_build_quote", "position": Vector2(-1.5, 28.5), "kit": KIT}).is_empty()
		and sim.query({"kind": "refinery_build_quote", "position": sim.state.facilities.values()[0].pos, "kit": KIT}).is_empty())
	_check("同种重开使之前报价作废，类型错也不扣费", _load(before) and _refused("build_refinery", offer)
		and _refused("build_refinery", locate(sim, KIT).merged({"level_id": true}, true)))
	var fresh := locate(sim, KIT)
	var result := _cmd("build_refinery", fresh)
	var installed := sim.snapshot()
	if not _check("建造只扣确切套件，不改变普通处理场、工作台、生态或币", result.ok
			and result.events.size() == 1 and result.events[0].type == &"refinery_built"
			and installed.industry.products.is_empty() and installed.industry.coins == before.industry.coins
			and installed.industry.bench_level == before.industry.bench_level and installed.ecology == before.ecology
			and installed.facilities == before.facilities and installed.depots == before.depots and installed.materials == before.materials):
		return
	_check("每区一个，默认停机，已建不可空领、不能复用旧报价", _view().installed and not _view().enabled
		and _view().output == 0 and _view().job.is_empty() and _refused("collect_refinery", {})
		and _refused("build_refinery", fresh))
	_check("厂址拒绝藏进旧格式、空历史或缺少真实套件发现记录", _reject(installed.merged({"schema_version": 24}, true))
		and _reject(installed.merged({"industry": installed.industry.merged({"discovered": {}}, true)}, true)))
	var marker: Dictionary = sim.query().refinery
	marker.clear()
	_check("厂址视图副本不持锁，不能在精炼厂上造普通仓", sim.query().refinery.get("position") == fresh.position
		and sim.query({"kind": "placement", "position": fresh.position}).is_empty()
		and _refused("depot", {"position": fresh.position}))
	sim.advance_to(2)
	_check("关闭不预扣、不耗电，有厂禁空转快进", sim.state.material_count("plant_fiber") == 12
		and sim.query({"kind": "power"}).demand == 0 and sim._automation_idle_until(20) == 2)
	_check("开关必须为布尔值，保留量必须为整数", _refused("set_refinery", {"world_seed": SEED, "level_id": 1, "enabled": 1, "keep": 0})
		and _refused("set_refinery", {"world_seed": SEED, "level_id": 1, "enabled": true, "keep": false}))
	if not _check("保留十份后仅余两份，无法启动", _configure(true, 10) and sim.advance_to(3).is_empty()
			and _view().job.is_empty() and sim.state.material_count("plant_fiber") == 12):
		return
	var start := _configure(true, 9)
	sim.advance_to(4)
	_check("恰好三份才开工，在制从总库存一次性扣除", start and _view().input == 3 and _view().job.get("remaining") == 89
		and sim.state.material_count("plant_fiber") == 9 and sim.state.material_count("bio_resin") == 0)
	sim.advance_to(92)
	_check("第 89 步不能提前提货", _view().job.get("remaining") == 1 and _view().collect_quote.is_empty() and _refused("collect_refinery", {}))
	var events := sim.advance_to(93)
	if not _check("第 90 步只完成本地三份，不自动进入总仓", events.any(func(e): return e.type == &"refinery_finished" and e.tick == 93)
			and _view().output == 3 and _view().input == 0 and sim.state.material_count("bio_resin") == 0):
		return
	var pick: Dictionary = _view().collect_quote
	_check("重开保留本地产出但旧提货单作废", _load(sim.snapshot()) and _refused("collect_refinery", pick))
	pick = _view().collect_quote
	result = _cmd("collect_refinery", pick)
	_check("手提只到账一次，保留纤维不变", result.ok and result.events.size() == 1 and result.events[0].type == &"refinery_collected"
		and sim.state.material_count("bio_resin") == 3 and sim.state.material_count("plant_fiber") == 9
		and _view().output == 0 and _refused("collect_refinery", pick))
	_configure(true, 0)
	sim.advance_to(275)
	_check("本地仅容六份树脂，仓满不再消耗余下三份纤维", _view().output == 6 and _view().input == 0
		and sim.state.material_count("plant_fiber") == 3 and sim.query({"kind": "power"}).demand == 0)


func _move_offer() -> Dictionary:
	for x in range(5, 23):
		var q := sim.query({"kind": "relocation", "target": "depot", "position": Vector2(x + 0.5, 30.5), "index": 0})
		if not q.is_empty():
			return q
	return {}


func _transport() -> void:
	sim = built()
	if not _check("停机新厂可独立复用真实首区", sim != null):
		return
	sim.state.add_materials({"metal": 3, "plastic": 2})
	if not _check("没有真实仓就没有路线，实际建仓后才可接线", sim.query({"kind": "refinery_route", "index": 0}).is_empty()
			and _cmd("depot", {"position": DEPOT}).ok):
		return
	var before := sim.snapshot()
	var move := _move_offer()
	var route := sim.query({"kind": "refinery_route", "index": 0})
	var menu := sim.query({"kind": "industry", "refinery": true, "index": 0})
	if not _check("仓链按格报价，预览不扣费，不需要先买普通厂货线", not route.is_empty() and not move.is_empty()
			and menu.get("refinery_route") == route and not menu.depots[0].connected and sim.snapshot() == before):
		return
	_check("错仓、零价和重载前报价一律不可成交", _refused("connect_refinery", route.merged({"index": false}, true))
		and _refused("connect_refinery", route.merged({"price": 0}, true)) and _load(before) and _refused("connect_refinery", route))
	route = sim.query({"kind": "refinery_route", "index": 0})
	var linked := _cmd("connect_refinery", route)
	var line: Dictionary = _view().route
	if not _check("独立货线扣完一次路线费用，仍未改变普通仓和普通厂", linked.ok and linked.events.size() == 1
			and linked.events[0].type == &"refinery_connected" and line.price > 0 and line.to == DEPOT
			and line.from == _view().port and line.path.size() == line.length + 1 and line.ticks == line.length * 6
			and sim.state.industry.coins == 1000 - line.price and sim.snapshot().depots == before.depots
			and sim.snapshot().facilities == before.facilities and _refused("connect_refinery", route)):
		return
	var disconnect: Dictionary = _view().disconnect_quote
	_check("同仓被占后，旧搬迁单与新搬迁请求全部拒绝", not disconnect.is_empty() and sim.query({"kind": "industry"}).refinery_index == 0
		and _move_offer().is_empty() and _refused("move_depot", move))
	var marker: Dictionary = sim.query().refinery
	marker.route.path.clear()
	_check("画面副本不持有权威路线", sim.query().refinery.route == line and _view().route == line)
	if not _check("普通厂也接同仓，独立线路可以共用目的地", _cmd("connect_depot", sim.query({"kind": "route", "index": 0})).ok
			and _configure(true, 9)):
		return
	sim.advance_to(89)
	sim.state.facilities.values()[0].output = {"metal": 2}
	var events := sim.advance_to(90)
	var sent := sim.snapshot()
	if not _check("精炼完成同一步装车，旧仓仍独立运两份金属；两路线均未入总仓", _view().packet == 3 and _view().remaining == line.ticks
			and _view().output == 0 and _view().collect_quote.is_empty() and _refused("collect_refinery", {})
			and sim.state.material_count("bio_resin") == 0 and sim.state.material_count("metal") == 0
			and sent.depots[0].packet == {"metal": 2} and sent.depots[0].remaining == 30
			and events.any(func(e): return e.type == &"refinery_sent" and e.tick == 90)):
		return
	_check("货在途中不能用之前的安全断线单，停电不改发车数据", _view().disconnect_quote.is_empty()
		and _refused("disconnect_refinery", disconnect) and _cmd("set_power", {"source_id": "starter", "enabled": false}).ok
		and sim.snapshot().refineries == sent.refineries)
	var active := sim.snapshot()
	if not _check("双线并行在途记录可经 JSON 重开", _load(active) and sim.snapshot() == active):
		return
	var shared: Object = sim.state.get("refineries")
	if not _check("切岸后只有一份全局精炼账，不与区域设施、运货车账混存", _visit(2) and sim.state.get("refineries") == shared
			and sim.query().refinery.is_empty() and not _view().installed and not sim.snapshot().regions["1"].has("refineries")
			and sim.snapshot().refineries == sent.refineries and sim.snapshot().freight == sent.freight):
		return
	var remote := sim.snapshot()
	if not _check("离开建造区也能重建地形并核对线路", _load(remote) and sim.snapshot() == remote):
		return
	var bad := remote.duplicate(true)
	bad.regions["1"]["refineries"] = bad.refineries
	_check("区域账夹带全局厂房拒绝", _reject(bad))
	bad = remote.duplicate(true)
	bad.refineries.sites["1"].x = -1
	_check("已热缓存区域也要复验地形", _reject(bad))
	bad = remote.duplicate(true)
	bad.refineries.sites["1"].link.x += 1
	_check("相同仓号但端点错位不能读档", _reject(bad))
	bad = remote.duplicate(true)
	bad.refineries.sites["3"] = bad.refineries.sites["1"]
	_check("仅解锁未访问的区域不能冒领第二车", _reject(bad))
	var preview := sim.query({"kind": "neighbor", "id": 1})
	if _check("东岸预览显示西岸在途车", preview.has("simulation")):
		var copy: Simulation = preview.simulation
		var m: Dictionary = copy.query().refinery
		_check("预览只有当地标记，不输出厂单和消费指令", m.get("packet") == 3 and m.route == line
			and copy.query({"kind": "refinery"}).is_empty() and copy.snapshot().refineries == EMPTY
			and not copy.submit({"type": "set_refinery", "payload": {"world_seed": SEED, "level_id": 1, "enabled": false, "keep": 0}}).ok)
		m.route.path.clear()
		_check("修改预览路径不改变预览与权威行程", copy.query().refinery.route == line and sim.snapshot() == remote)
	var eta: int = 90 + line.ticks
	sim.advance_to(eta - 1)
	var edge := sim.snapshot()
	if not _check("断电远端运输到最后一步仍不提前领料", sim.state.material_count("bio_resin") == 0
			and sim._automation_idle_until(eta + 1) == eta - 1 and edge.refineries == sent.refineries):
		return
	var away := Simulation.new()
	if not _check("临界步可在另一隔离模拟重建在途单据", away.restore(edge).ok):
		return
	var offline := away._advance_automation(eta - 1, eta + 1)
	events = sim.advance_to(eta + 1)
	var arrivals := events.filter(func(e): return e.type == &"refinery_arrived")
	_check("到达步仅发一次三份，离线同刻同量", arrivals.size() == 1 and arrivals[0].tick == eta
		and offline.ok and offline.events.filter(func(e): return e.type == &"refinery_arrived") == arrivals
		and sim.state.material_count("bio_resin") == 3 and away.snapshot().materials == sim.snapshot().materials
		and away.snapshot().refineries == sim.snapshot().refineries)
	if not _check("返回原区保留精炼送达，不重复发货", _load(sim.snapshot()) and _visit(1) and _view().packet == 0
			and _view().output == 0 and not _view().disconnect_quote.is_empty() and sim.state.material_count("bio_resin") == 3):
		return
	sim.advance_to(eta + 35)
	_check("普通货线收完原金属包，不能把在途树脂算两次", sim.state.material_count("metal") == 2
		and sim.state.material_count("bio_resin") == 3 and sim.snapshot().depots[0].packet.is_empty())
	var old := sim.snapshot()
	var off := _cmd("disconnect_refinery", _view().disconnect_quote)
	_check("安全断开才可迁仓，既不退费也不改旧线", off.ok and off.events.size() == 1 and off.events[0].type == &"refinery_disconnected"
		and sim.snapshot().depots == old.depots and sim.state.industry.coins == old.industry.coins
		and sim.query({"kind": "industry"}).refinery_index == -1 and not _move_offer().is_empty())


func _shared_queue() -> void:
	sim = built()
	if not _check("首区启用并保留六份纤维后可前往东岸", sim != null and _configure(true, 6) and _visit(2)):
		return
	sim.state.industry.products[KIT] = 1
	var second := locate(sim, KIT)
	if not _check("东岸另付一套件，两个场址按本地区分", not second.is_empty() and _cmd("build_refinery", second).ok
			and _configure(true, 6) and sim.snapshot().refineries.sites.size() == 2):
		return
	sim.state.add_materials({"metal": 3, "plastic": 2})
	if not _check("切为全局单太阳能板 24", _cmd("power_install", {"world_seed": SEED, "level_id": 2, "kind": "solar"}).ok
			and _cmd("set_power", {"source_id": "starter", "enabled": false}).ok):
		return
	sim.advance_to(1)
	var raw := sim.snapshot()
	var rows: Dictionary = raw.refineries.sites
	var job := {"remaining": 90, "work_credit": 500000}
	if not _check("两岸只扣两批，共享 24 电力，各分到半步", sim.state.material_count("plant_fiber") == 6
			and rows["1"].job == job and rows["2"].job == job and raw.power.grid.last_tick == 1
			and sim.query({"kind": "power"}).demand == 48):
		return
	var bad := raw.duplicate(true)
	bad.refineries.sites["1"].job.work_credit = 1000000
	_check("异区伪造整个工作步拒绝，两区合法半步可恢复", _reject(bad) and _load(raw) and sim.snapshot() == raw)
	sim.advance_to(179)
	var away := Simulation.new()
	if not _check("远区无旧仓、无驻留机仍逐步加工，在制不能快进", sim._automation_idle_until(184) == 179
			and _view().job.get("remaining") == 1 and _view().output == 0 and away.restore(sim.snapshot()).ok):
		return
	var offline := away._advance_automation(179, 181)
	var online := sim.advance_to(181)
	var done := online.filter(func(e): return e.type == &"refinery_finished")
	_check("第 180 步按区域顺序各完成一次，在线离线相同", done.size() == 2 and done[0].payload.level_id == 1
		and done[1].payload.level_id == 2 and done.all(func(e): return e.tick == 180)
		and offline.ok and offline.events.filter(func(e): return e.type == &"refinery_finished") == done
		and away.snapshot().refineries == sim.snapshot().refineries and away.snapshot().materials == sim.snapshot().materials)
	var pick: Dictionary = _view().collect_quote
	_check("本地仅能领取自己的三份，不可跨岸挪用提货报价", not pick.is_empty() and _visit(1)
		and _refused("collect_refinery", pick) and _view().output == 3 and _cmd("collect_refinery", _view().collect_quote).ok
		and sim.state.material_count("bio_resin") == 3 and sim.state.material_count("plant_fiber") == 6
		and _visit(2) and _view().output == 3 and sim.query({"kind": "industry"}).refinery_index == -1)


func _init() -> void:
	SaveManager.use_test_directory()
	sim = supplied()
	if _check("v25 顶层只存唯一空厂账", sim.snapshot().schema_version >= 25 and sim.snapshot().get("refineries") == EMPTY):
		_legacy()
		_versions()
		_manual()
		_transport()
		_shared_queue()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if passed == EXPECTED and failed == 0 else 1)
