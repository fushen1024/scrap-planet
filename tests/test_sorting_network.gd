extends SceneTree

## 单独检查分拣域的容量、守恒、恢复与故障边界。装机资源和产出为隔离测试输入。
const SEED := 38157
const A := Vector2(4.5, 28.5)
const B := Vector2(6.5, 28.5)
const EXPECTED := 59
var passed := 0
var failed := 0
var sim: Simulation


## 合成 v41 快移许可或 v37 兼容帧，只从历史读端赋权，不把许可当作已到访。
static func legacy_fixture_frame(data: Dictionary, version := 41) -> Dictionary:
	data.schema_version = version
	data.unlocked_level = 2
	data.erase("visited")
	data.erase("waypoints")
	data.water.erase("diving")
	return data


static func fixture(seeded := true) -> Simulation:
	if not SaveManager.is_test_directory():
		return null
	var game := Simulation.new()
	game.setup(ConfigLoader.load_level_config(0, SEED))
	if not game.restore(legacy_fixture_frame(game.snapshot())).ok:
		return null
	var w := game.state
	w.add_materials({"metal": 12, "plastic": 8, "organic": 2})
	for pos in [A, B]:
		if not game.submit({"type": "depot", "payload": {"position": pos}}).ok:
			return null
	if not game.submit({"type": "water_module", "payload": {"module": "float"}}).ok:
		return null
	w.industry.coins = 100
	if seeded:
		w.facilities.values()[0].output = {"metal": 8}
		w.water.station.output = {"plastic": 4}
	return game


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


static func _connect(source: String, index: int, id: String, priority := 1, keep := 0) -> Dictionary:
	return {"action": "connect", "source": source, "index": index, "id": id, "priority": priority, "keep": keep}


func _price(request: Dictionary) -> Dictionary:
	return sim.query({"kind": "sorting_quote", "request": request})


func _view() -> Dictionary:
	return sim.query({"kind": "sorting"})


func _cmd(payload: Dictionary) -> Dictionary:
	return sim.submit({"type": "sorting", "payload": payload})


func _reject(payload: Dictionary) -> bool:
	var original := sim.snapshot()
	var out := _cmd(payload)
	return not out.ok and out.events.is_empty() and out.data.is_empty() and original == sim.snapshot()


func _row(source: String, index: int) -> Dictionary:
	for line in _view().lines:
		if line.source == source and line.index == index:
			return line
	return {}


static func _config(source: String, index: int, enabled: bool, priority := 1, keep := 0) -> Dictionary:
	return {"action": "configure", "source": source, "index": index, "enabled": enabled, "priority": priority, "keep": keep}


func _run() -> void:
	sim = fixture()
	if not _check("实建两仓和浮航成功", sim != null):
		return
	var before := sim.snapshot()
	var q := _price(_connect("normal", 0, "metal"))
	if not _check("真实五格预览，报价不扣款", q.get("price") == 5 and q.ticks == 30 and sim.snapshot() == before):
		return
	_check("改费率与多余字段均拒绝", _reject(q.merged({"price": 0}, true)) and _reject(q.merged({"override": true})))
	if not _check("收费一次，重复确认无效", _cmd(q).ok and sim.state.industry.coins == 95 and _reject(q)):
		return
	if not _check("双源两出四条独立实线", _cmd(_price(_connect("normal", 1, "metal", 2))).ok
			and _cmd(_price(_connect("wet", 0, "plastic", 2))).ok and _cmd(_price(_connect("wet", 1, "plastic"))).ok
			and _view().lines.size() == 4 and sim.state.industry.coins == 82):
		return
	var events := sim.advance_to(1)
	if not _check("按优先级普6+2、水0+4，实扣两场，未记作玩家材料", _row("normal", 0).packet == 6
			and _row("normal", 1).packet == 2 and _row("wet", 0).packet == 0 and _row("wet", 1).packet == 4
			and sim.state.facilities.values()[0].output.is_empty() and sim.state.water.station.output.is_empty()
			and _view().bins["1"].reserved == 6 and sim.state.material_count("metal") == 0
			and events.filter(func(e): return e.type == &"sorting_sent").size() == 3):
		return
	_check("途中停发不注销旧包", _cmd(_price(_config("normal", 0, false))).ok and _row("normal", 0).packet == 6
		and _price({"action": "disconnect", "source": "normal", "index": 0}).is_empty())
	sim.advance_to(18)
	_check("尚差一步不会提前收货", _view().bins["1"].stock.is_empty() and _row("normal", 1).remaining == 1)
	sim.advance_to(19)
	_check("抵达时只落物理箱，未到预约仍占位", _view().bins["1"].stock == {"metal": 2}
		and _view().bins["1"].reserved == 4 and sim.state.material_count("metal") == 0)
	sim.advance_to(37)
	_check("停发旧包和第二物料独立到达", _view().bins["0"].stock == {"metal": 6}
		and _view().bins["1"].stock == {"metal": 2, "plastic": 4} and sim.state.material_count("plastic") == 0)
	var request := {"action": "collect", "index": 0}
	_check("异地不能提货", _price(request).is_empty())
	sim.state.robot.pos = A
	var collect := _price(request)
	_check("现场整箱只入账一次", _cmd(collect).ok and sim.state.material_count("metal") == 6
		and _view().bins["0"].stock.is_empty() and _reject(collect))


func _load(raw: Dictionary) -> bool:
	return sim.restore(JSON.parse_string(JSON.stringify(raw, "", true, true))).ok


func _corrupt(raw: Dictionary) -> bool:
	var original := sim.snapshot()
	var out := sim.restore(raw)
	return not out.ok and out.events.is_empty() and original == sim.snapshot()


func _persistence() -> void:
	sim = fixture()
	if not _check("接线送货启动", _cmd(_price(_connect("normal", 0, "metal", 1, 2))).ok):
		return
	sim.advance_to(1)
	var raw := sim.snapshot()
	if not _check("在途首步重开保持唯一包与两份保留", _load(raw) and sim.snapshot() == raw and _row("normal", 0).packet == 6
		and sim.state.facilities.values()[0].output == {"metal": 2}):
		return
	var bad := raw.duplicate(true)
	bad.ports.lines[0].packet.n = 7
	_check("拒绝超量包", _corrupt(bad))
	bad = raw.duplicate(true)
	bad.ports.bins["0"].stock["metal"] = 1
	_check("最早到达前不得伪造箱货", _corrupt(bad))
	sim.advance_to(31)
	var arrived := sim.snapshot()
	_check("到达步读档不再派送", _load(arrived) and sim.advance_to(32).is_empty()
		and _view().bins["0"].stock == {"metal": 6} and _row("normal", 0).packet == 0)


func _rules() -> void:
	sim = fixture(false)
	var request := _connect("normal", 0, "metal")
	var old := _price(request)
	var invalid := true
	for item in [{"source": &"normal"}, {"source": "other"}, {"index": 1.0}, {"index": false},
			{"index": -1}, {"index": 2}, {"priority": 0}, {"priority": 5}, {"priority": true}, {"id": "plant_fiber"},
			{"id": "metal/0"}, {"id": "bio_resin"}, {"id": "kelp_biomass"}, {"keep": -1}, {"keep": 37}, {"keep": 0.0}]:
		invalid = invalid and _price(request.merged(item, true)).is_empty()
	_check("严格拒绝错源、错仓、非三原料及越界优先保留", invalid)
	var forged := old.duplicate(true)
	forged.path[1] = A
	invalid = _reject(forged) and _reject(old.merged({"index": false}, true))
	for k in old:
		var missing := old.duplicate(true)
		missing.erase(k)
		invalid = invalid and _reject(missing) and _reject(old.merged({k: null}, true))
	_check("逐项验改价、路径和所有字段，拒绝无单空扣款", invalid and old == _price(request))
	sim.state.industry.coins = 4
	_check("不足五币可预览，不得支付", _price(request).price == 5 and _reject(old)
		and _cmd(_price(request)).code == &"insufficient_coins" and not sim.snapshot().has("ports"))
	sim.state.industry.coins = 5
	var fresh := _price(request)
	if not _check("同种同库存重开仍要重签，恰好够款只扣五币", _load(sim.snapshot()) and _reject(fresh)
			and _cmd(_price(request)).ok and sim.state.industry.coins == 0):
		return
	var before := sim.snapshot()
	var view := _view()
	view.lines[0].path.clear()
	view.bins["0"].stock["metal"] = 10
	view.keeps.normal.metal = 3
	view.managed.clear()
	var marker: Dictionary = sim.query().sorting
	marker.bins.clear()
	marker.lines[0].path.clear()
	_check("分拣视图和绘图标记没有可写入权威账的别名", sim.snapshot() == before and _row("normal", 0).path.size() == 6
		and sim.state.ports.managed(1).has("metal") and sim.state.ports.managed(2).is_empty())
	var off := _price(_config("normal", 0, false))
	_check("不能用整数冒充开关；同状态不生成空操作报价", not off.is_empty()
		and _price(_config("normal", 0, true)).is_empty() and _reject(off.merged({"enabled": 0}, true)))
	var drop := {"action": "disconnect", "source": "normal", "index": 0}
	var stale := _price(drop)
	_check("同仓同料禁止重复；配置更改废止旧拆线凭据", _price(request).is_empty() and _cmd(off).ok and _reject(stale))
	_check("停发仍锁定两端，拆空线无退款，末线后无存档负担", sim.state.ports.bound_depot(1, 0)
		and sim.state.ports.bound_normal(1) and not sim.state.ports.bound_depot(2, 0)
		and _cmd(_price(drop)).ok and not sim.state.ports.bound_normal(1) and not sim.state.ports.needs_home()
		and not sim.snapshot().has("ports") and sim.state.industry.coins == 0 and _load(sim.snapshot()))


func _capacity() -> void:
	sim = fixture(false)
	var w := sim.state
	var f: Dictionary = w.facilities.values()[0]
	f.output = {"metal": 18, "organic": 3}
	w.water.station.output = {"plastic": 12}
	var old := sim.query({"kind": "route", "index": 0})
	if not _check("旧直入与两种物理入箱使用同仓三种端口", sim.submit({"type": "connect_depot", "payload": old}).ok
			and _cmd(_price(_connect("normal", 0, "metal", 1, 2))).ok and _cmd(_price(_connect("wet", 0, "plastic"))).ok):
		return
	sim.advance_to(1)
	var d: Dictionary = w.logistics.depots[0]
	_check("首发预约已满，普通直达只装非托管有机料", _view().bins["0"].reserved == 12
		and _view().bins["0"].free == 0 and d.packet == {"organic": 3} and f.output == {"metal": 12}
		and w.water.station.output == {"plastic": 6})
	var original := sim.snapshot()
	_check("相同 tick 不可二次推进", not w.ports.step(w, {}, []) and sim.snapshot() == original)
	sim.advance_to(25)
	var partial := _view().bins["0"] as Dictionary
	_check("先到的六份不能夺取另一包已预约的格子", partial.used == 6 and partial.reserved == 6 and partial.free == 0
		and _row("wet", 0).reason == &"full" and w.water.station.output == {"plastic": 6})
	sim.advance_to(61)
	if not _check("满仓不溢给旧线，整箱十二与源端余量守恒", d.packet.is_empty() and w.material_count("organic") == 3
			and w.material_count("metal") == 0 and w.material_count("plastic") == 0 and f.output == {"metal": 12}
			and _view().bins["0"].stock == {"metal": 6, "plastic": 6} and w.water.station.output == {"plastic": 6}):
		return
	_check("两路同仓有实物不得拆线", _price({"action": "disconnect", "source": "normal", "index": 0}).is_empty()
		and _price({"action": "disconnect", "source": "wet", "index": 0}).is_empty())
	var pickup := {"action": "collect", "index": 0}
	w.robot.pos = A
	var full := _price(pickup)
	w.robot.pos = Vector2(7.5, 28.5)
	_check("签单后离开实仓范围不能隔空领取", _reject(full))
	w.robot.pos = A
	w.materials["plastic"] = 2147483642
	_check("一种材料将溢出时不得部分提货", _price(pickup).is_empty() and _reject(full)
		and w.material_count("metal") == 0 and _view().bins["0"].used == 12)
	w.materials["plastic"] = 2147483641
	var allowed := _price(pickup)
	_check("到上限整箱结算，不得调换材料或删减", _reject(allowed.merged({"materials": {"metal": 6}}, true))
		and _cmd(allowed).ok and w.material_count("metal") == 6 and w.material_count("plastic") == 2147483647)
	sim.advance_to(62)
	_check("空出箱位后两线下一步自动续发", _view().bins["0"].reserved == 12
		and f.output == {"metal": 6} and w.water.station.output.is_empty())
	sim.advance_to(92)
	w.materials["plastic"] = 2147483641
	w.materials["metal"] = 0
	_check("相同箱货再填满不能重复使用前次提货单", _view().bins["0"].used == 12
		and _reject(allowed) and _price(pickup).get("quote_id", "") != allowed.quote_id and _load(sim.snapshot()))


func _shared() -> void:
	sim = fixture(false)
	var w := sim.state
	w.add_materials({"metal": 3, "plastic": 2})
	var third := sim.submit({"type": "depot", "payload": {"position": Vector2(9.5, 29.5)}})
	if not _check("可从三座实仓中自由选择两座", third.ok and _cmd(_price(_connect("normal", 2, "metal", 1, 2))).ok
			and _cmd(_price(_connect("normal", 0, "metal", 2, 9))).ok):
		return
	_check("第二条沿用已有保留，第三实仓即使换源也不得加入", _row("normal", 0).keep == 2
		and _price(_connect("wet", 1, "organic")).is_empty())
	var old := sim.query({"kind": "route", "index": 1})
	var f: Dictionary = w.facilities.values()[0]
	f.output = {"metal": 10}
	_check("任一线改保留同步另一线", _cmd(_price(_config("normal", 0, true, 2, 3))).ok
		and _row("normal", 2).keep == 3 and sim.submit({"type": "connect_depot", "payload": old}).ok)
	sim.advance_to(1)
	_check("高优先实仓先装六，另一仓只装一，留三不被直达拿走", _row("normal", 2).packet == 6
		and _row("normal", 0).packet == 1 and f.output == {"metal": 3} and w.logistics.depots[1].packet.is_empty())
	_check("只停一条仍接管保留", _cmd(_price(_config("normal", 2, false, 1, 3))).ok
		and w.ports.managed(1).has("metal"))
	sim.advance_to(2)
	_check("再停最后一条才释放原线", w.logistics.depots[1].packet.is_empty()
		and _cmd(_price(_config("normal", 0, false, 2, 3))).ok and w.ports.managed(1).is_empty())
	sim.advance_to(3)
	_check("全部停发时新旧在途并存，读档不丢", w.logistics.depots[1].packet == {"metal": 3}
		and f.output.is_empty() and _view().bins["2"].reserved == 6 and _load(sim.snapshot()))
	sim.advance_to(33)
	_check("七实箱、三全局，无复发与复制", sim.state.material_count("metal") == 3
		and _view().bins["2"].stock == {"metal": 6} and _view().bins["0"].stock == {"metal": 1})


func _guard_cases() -> void:
	sim = fixture()
	var attach := _connect("normal", 0, "metal", 1, 2)
	if not _check("两条同仓异料用于还原边界", _cmd(_price(attach)).ok
			and _cmd(_price(_connect("wet", 0, "plastic"))).ok):
		return
	sim.advance_to(25)
	var raw := sim.snapshot()
	var bad_rows := true
	for item in [{"id": "organic"}, {"priority": true}, {"enabled": 1}, {"index": 1.1}, {"source": "other"},
			{"from_x": 2}, {"from_y": 27}, {"linked_tick": 1}, {"packet": {"sent_tick": 26, "n": 6}},
			{"packet": {"sent_tick": 1, "n": false}}, {"packet": {"sent_tick": 1, "n": 6, "remaining": 1}}]:
		var broken := raw.duplicate(true)
		broken.ports.lines[0].merge(item, true)
		bad_rows = bad_rows and _corrupt(broken)
	_check("货号、端点、状态、接线日期、在途件数和伪剩余步均严格复核", bad_rows)
	var bad_bins := true
	for item in [{"x": 5}, {"stock": {"organic": 1}}, {"stock": {"metal": 1}},
			{"stock": {"plastic": 7}}, {"stock": {"plastic": 0}}, {"stock": {"plastic": 2.5}},
			{"stock": {"plastic": true}}, {"stock": {"plastic": 1, "bio_resin": 1}}]:
		var broken := raw.duplicate(true)
		broken.ports.bins["0"].merge(item, true)
		bad_bins = bad_bins and _corrupt(broken)
	_check("同仓只有水货可达，库存需有实际已到线路且不得挤占普通在途", bad_bins)
	var strict := true
	for values in [{"metal": 37}, {"metal": -1}, {"metal": false}, {"metal": 0.1}, {}, {"organic": 1}, {"metal": 2, "organic": 0}]:
		var broken := raw.duplicate(true)
		broken.ports.keeps.normal = values
		strict = strict and _corrupt(broken)
	_check("保留账必须与已连的来源和料号一一对应", strict)
	var reversed := raw.duplicate(true)
	reversed.ports.lines.reverse()
	var fake := raw.duplicate(true)
	fake.ports.bins["00"] = fake.ports.bins["0"]
	fake.ports.bins.erase("0")
	_check("拒绝非规范线序与仓号", _corrupt(fake) and _corrupt(reversed))
	var no_gear := raw.duplicate(true)
	no_gear.water.equipment = 0
	_check("水域装备缺失不能承认已付湿线", _corrupt(no_gear))
	sim.advance_to(31)
	var replay := sim.snapshot()
	replay.ports.lines[0].packet = {"sent_tick": 1, "n": 1}
	_check("抵达步不得伪装成尚未完成的在途包", _corrupt(replay))
	var entered := sim.snapshot()
	entered.ports.lines[0].packet = {"sent_tick": 31, "n": 1}
	entered.ports.bins["0"].stock["metal"] = 8
	entered.ports.bins["0"].stock.erase("plastic")
	_check("首次到货一车只能解释六件，不能伪造八件实物", _corrupt(entered))


func _live() -> void:
	sim = fixture()
	if not _check("双源连接并停主电", _cmd(_price(_connect("wet", 1, "plastic"))).ok
			and _cmd(_price(_connect("normal", 0, "metal", 2, 2))).ok
			and sim.submit({"type": "set_power", "payload": {"source_id": "starter", "enabled": false}}).ok):
		return
	var prior := sim.state
	var cfg := _config("normal", 0, false, 1, 2)
	var old := _price(cfg)
	if not _check("没有普通直入和驻留也能保活真实首区", sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok
			and not _view().supported and not _view().sources.is_empty() and _reject(old)):
		return
	var preview := sim.query({"kind": "neighbor", "id": 1})
	if not _check("邻区只读副本不能修改分拣", preview.has("simulation")
			and preview.simulation.query({"kind": "sorting"}).is_empty()
			and not preview.simulation.submit({"type": "sorting", "payload": old}).ok):
		return
	sim.advance_to(1)
	var departed := sim.snapshot()
	_check("供电关闭仍从真实两场发货，不从远区的水站副本取", _view().bins["0"].reserved == 6
		and _view().bins["1"].reserved == 4 and _view().sources.normal.output == {"metal": 2}
		and sim.state.water.station.output.is_empty() and _price(cfg).is_empty())
	var clone := Simulation.new()
	if not _check("异区在途快照可独立恢复", clone.restore(JSON.parse_string(JSON.stringify(departed, "", true, true))).ok):
		return
	sim.advance_to(37)
	clone.advance_to(37)
	_check("同时恢复与连续推进到达状态相同，不重复入箱", sim.snapshot().ports == clone.snapshot().ports
		and _view().bins["0"].stock == {"metal": 6} and _view().bins["1"].stock == {"plastic": 4})
	_check("回访仍不能经旧世界改写共用账", sim.load_level(ConfigLoader.load_level_config(0, SEED)).ok
		and prior.ports == sim.state.ports and prior.ports.quote(prior, sim.map, cfg).is_empty()
		and not prior.ports.command(prior, sim.map, old).ok and _reject(old) and not _price(cfg).is_empty())


func _init() -> void:
	SaveManager.use_test_directory()
	_run()
	_persistence()
	_rules()
	_capacity()
	_shared()
	_guard_cases()
	_live()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if passed == EXPECTED and failed == 0 else 1)
