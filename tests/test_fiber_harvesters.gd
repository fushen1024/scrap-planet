extends SceneTree

## G09 / 06.2：内存夹具仅预置原废清理、币和成品；栖地、图纸、装机消耗均走真实命令。
const FILE := "res://systems/eco/fiber_harvesters.gd"
const GRASS := "fiber_grass"
const MAX_COUNT := 2147483647
const PERIODS := [1800, 1500, 1200, 1050, 900]
const EXPECTED := 51
var passed := 0
var failed := 0
var sim: Simulation


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)
	return ok


func _init() -> void:
	SaveManager.use_test_directory()
	if _check("河岸采收机领域脚本存在", ResourceLoader.exists(FILE)):
		_terms()
		_cycles()
		_sleeping()
		_restore_checks()
		_reservations()
		_interruptions()
		_dispatch_proof()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))


func _cmd(kind: String, payload: Dictionary) -> Dictionary:
	return sim.submit({"type": kind, "payload": payload})


func _reject(kind: String, payload: Dictionary) -> bool:
	var before := sim.snapshot()
	var result := _cmd(kind, payload)
	return not result.ok and result.events.is_empty() and result.data.is_empty() and sim.snapshot() == before


func _view() -> Dictionary:
	return sim.query({"kind": "harvesters"})


func _new() -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, 38157))
	# Formerly assigned live unlocked_level; preserve the old test's access only through its saved protocol.
	var old := sim.snapshot()
	old.schema_version = 41
	old.unlocked_level = 20
	old.erase("visited")
	old.erase("waypoints")
	old.water.erase("diving")
	if not sim.restore(old).ok:
		_check("历史跨岸权限可读，不假造到访",false)
		return
	sim.state.industry.coins = 5000
	sim.state.industry.discovered["precision_rotor"] = true
	for grade in 5:
		sim.state.industry.products["precision_rotor/%d" % grade] = 2


func _grow(count := 12) -> bool:
	var w := sim.state
	for id in w.wastes.keys():
		while w.has_waste(id):
			w.take_one_waste(id)
	if not w.ecology.advance(w, {}):
		return false
	var plants := {GRASS: count, "starflower": 4, "meadow_butterfly": 4}
	for id in plants:
		var ask := {"world_seed": w.world_seed, "level_id": w.level_id, "species": id, "quantity": plants[id]}
		if not _cmd("buy_specimen", ask).ok or not _cmd("introduce_species", ask).ok:
			return false
	return true


func _buy() -> bool:
	var q := sim.query({"kind": "merchant_buy_quote", "merchant_id": "growers_guild", "id": "riparian_harvester"})
	return q.get("price") == 50 and _cmd("merchant_buy", q).ok


func _request(enabled := true, keep := 6, quota := -1) -> Dictionary:
	return {"world_seed": sim.state.world_seed, "level_id": sim.state.level_id,
		"enabled": enabled, "keep": keep, "quota": quota}


func _terms() -> void:
	_new()
	if not _check("未达标地块没有报价", _view().has("quotes") and _view().quotes.is_empty()):
		return
	if not _check("草花蝶已达保护线，未买图纸仍不报价", _grow() and _view().reason == &"blueprint_required"
			and _view().quotes.is_empty()):
		return
	if not _check("只用真实园艺商会回执，五种转子可选", _buy() and _view().blueprint and _view().quotes.size() == 5):
		return
	var offers := _view().quotes as Dictionary
	var all_ok := true
	for grade in 5:
		var row: Dictionary = offers["precision_rotor/%d" % grade]
		all_ok = all_ok and row.grade == grade and row.period_ticks == PERIODS[grade] and row.available == 2
	_check("周期来自所选实际品质，不从请求读取工作量", all_ok)
	var q: Dictionary = offers["precision_rotor/4"]
	var bad := q.merged({"period_ticks": 1}, true)
	_check("改动报价、品质替换及伪造价格均整笔拒绝", _reject("install_harvester", bad)
		and _reject("install_harvester", q.merged({"rotor": "precision_rotor/1"}, true))
		and _reject("install_harvester", q.merged({"price": 0})))
	var old := sim.snapshot()
	if not _check("同种同库存重开之前的报价不能重放", sim.restore(old).ok and _reject("install_harvester", q)):
		return
	q = _view().quotes["precision_rotor/4"]
	var money := sim.state.industry.coins
	var result := _cmd("install_harvester", q)
	_check("消耗且只消耗指定实物，不另扣币，默认停机", result.ok and result.events[0].type == &"harvester_installed"
		and sim.state.industry.products["precision_rotor/4"] == 1 and sim.state.industry.products["precision_rotor/0"] == 2
		and sim.state.industry.coins == money and not _view().installed.enabled and _view().installed.remaining == 900)
	_check("同一地块只装一台，不能重复付款", _reject("install_harvester", q) and _view().quotes.is_empty())


func _install(grade := 4) -> bool:
	var q: Dictionary = _view().get("quotes", {}).get("precision_rotor/%d" % grade, {})
	return not q.is_empty() and _cmd("install_harvester", q).ok


func _fiber() -> int:
	return sim.state.material_count("plant_fiber")


func _cycles() -> void:
	_new()
	if not _check("满生态但恰好6株仍可安装", _grow(6) and _buy() and _install()):
		return
	var cfg := _request(true, 6, 3)
	var valid := true
	for item in [{"quota": 2}, {"quota": 0}, {"quota": 3.0}, {"keep": 12}, {"keep": 5},
			{"keep": 7.0}, {"enabled": 1}, {"level_id": 2}, {"world_seed": 2}, {"unknown": 2}]:
		valid = valid and _reject("set_harvester", cfg.merged(item, true))
	_check("配置拒绝任意配额、错区、伪类型和保护线外值", valid)
	_check("启用三次，不重复应用相同规则", _cmd("set_harvester", cfg).ok and _reject("set_harvester", cfg))
	sim.advance_to(899)
	_check("无盈余不空转", _fiber() == 0 and _view().installed.remaining == 900
		and _view().installed.reason == &"no_surplus" and sim.state.power.view(sim.state).demand == 0)
	sim.advance_to(900)
	_check("刚长出第7株的同一步获得一次供电", _view().installed.remaining == 899
		and sim.state.power.view(sim.state).demand == 24 and _fiber() == 0)
	_check("未到期的最后一步不授予", sim.advance_to(1798).is_empty() and _view().installed.remaining == 1 and _fiber() == 0)
	var events := sim.advance_to(1799)
	_check("到期原子减草、入仓、发出自动收据", events.size() == 1 and events[0].type == &"fiber_harvested"
		and events[0].payload.automatic and events[0].payload.materials == {"plant_fiber": 1}
		and _fiber() == 1 and sim.query().populations[GRASS] == 6 and _view().installed.quota == 2)
	var machines = sim.state.get("harvesters")
	_check("同一步再次申请或重复消费不得补领", machines.prepare(sim.state) < 0
		and not machines.consume(sim.state, 1000000, events) and events.size() == 1 and _fiber() == 1)
	_check("暂停保留实际剩余配额", _cmd("set_harvester", _request(false, 6, 2)).ok)
	sim.advance_to(2800)
	_check("关闭无产出，可原额续用", _fiber() == 1 and _view().installed.remaining == 900
		and _cmd("set_harvester", _request(true, 6, 2)).ok)
	sim.advance_to(5600)
	_check("额度耗尽后停机，不私自重启", _fiber() == 3 and not _view().installed.enabled
		and _view().installed.reason == &"quota_done" and _view().installed.quota == 0
		and _view().installed.remaining == 900 and not _cmd("set_harvester", _request(true, 6, 0)).ok)
	_check("改为连续、留11株", _cmd("set_harvester", _request(true, 11)).ok)
	sim.advance_to(15600)
	_check("连续运行不降到所选阈值以下", _fiber() > 3 and sim.query().populations[GRASS] >= 11)


func _visit(level_id: int) -> bool:
	return sim.load_level(ConfigLoader.load_level_config(level_id - 1, sim.state.world_seed)).ok


func _sleeping() -> void:
	_new()
	if not _check("01、20 均由实际草地判定；非草地不开放", _grow() and _buy() and _install()
			and _cmd("set_harvester", _request()).ok and _visit(4) and not _view().supported
			and _visit(20) and _grow() and _install() and _cmd("set_harvester", _request()).ok):
		return
	sim.state.materials["plant_fiber"] = MAX_COUNT - 1
	sim.advance_to(899)
	var rows: Array = _view().sites
	_check("根仓剩一格只为低区号作业，异地先完", rows.size() == 2 and rows[0].level_id == 1
		and rows[0].remaining == 1 and rows[1].level_id == 20 and rows[1].remaining == 900)
	var events := sim.advance_to(900)
	_check("同一仓位只落一份，远区真实扣草", _fiber() == MAX_COUNT and events.size() == 1 and events[0].payload.level_id == 1
		and sim.state.ecology.sample_counts("1", 900)[GRASS] == 11 and sim.query().populations[GRASS] == 12)
	sim.advance_to(1100)
	_check("满仓停止，不消耗下一周期", _view().installed.reason == &"output_full" and _view().installed.remaining == 900
		and _fiber() == MAX_COUNT and not sim.state.ecology.can_idle_skip(sim.state))
	sim.state.materials.erase("plant_fiber")
	sim.advance_to(1500)
	_check("取空恢复作业，多个地块同时推进", _view().installed.remaining == 500 and _view().sites[0].remaining == 500)
	var dry := sim.snapshot()
	var copy := Simulation.new()
	if not _check("恢复异区账本，不重授库存", copy.restore(JSON.parse_string(JSON.stringify(dry, "", true, true))).ok
			and copy.snapshot().harvesters == dry.harvesters and copy.state.material_count("plant_fiber") == 0):
		return
	var actual := copy.advance_to(2000)
	_check("两台同期完成，按地块顺序各发一张且断点一致", actual == sim.advance_to(2000)
		and actual.size() == 2 and actual[0].payload.level_id == 1 and actual[1].payload.level_id == 20
		and _fiber() == 2 and copy.snapshot() == sim.snapshot())


func _restore_checks() -> void:
	_new()
	if not _check("预置付费机位", _grow() and _buy() and _install(1)):
		return
	var receipt := sim.snapshot()
	var saved: Dictionary = receipt.harvesters.sites["1"]
	var rejected := true
	for item in [{"keep": 5}, {"quota": true}, {"quota": 13}, {"quota": 1}, {"quota": 0}, {"enabled": 1}, {"rotor": "precision_rotor/01"},
			{"rotor": "bearing/1"}, {"site": "fake"}, {"installed_tick": 1}, {"job": {"remaining": 1}},
			{"job": {"remaining": 1500, "work_credit": 1}}, {"quota": 0, "enabled": true}]:
		var broken := receipt.duplicate(true)
		broken.harvesters.sites["1"] = saved.merged(item, true)
		rejected = rejected and not sim.restore(broken).ok and sim.snapshot() == receipt
	_check("拒绝伪造任务、提前工时、未来安装和跨种实物，拒绝无副作用", rejected)
	var illicit := receipt.duplicate(true)
	illicit.harvesters.sites["2"] = saved
	_check("不允许未部署地块复制", not sim.restore(illicit).ok and sim.snapshot() == receipt)
	var service = sim.state.get("harvesters")
	var empty: Dictionary = receipt.harvesters.merged({"sites": {}}, true)
	_check("恢复不能在存活账本上覆写台账", not service.restore(sim.state, empty, 24) and sim.snapshot() == receipt)


func _reservations() -> void:
	_new()
	if not _check("准备已购图纸的生态区", _grow() and _buy()):
		return
	var sku := "precision_rotor/1"
	var quote: Dictionary = _view().quotes[sku]
	# 精确模拟产线持有的同品质预约；完整制造旅程另有集成覆盖。
	sim.state.industry.production.job = {"parts": {sku: 2}}
	_check("产线预约不能被安装挪用，旧报价立即失效", not _view().quotes.has(sku)
		and _reject("install_harvester", quote))
	sim.state.industry.production.job.parts[sku] = 1
	_check("有余量也只消耗尚未预约的那件", _view().quotes[sku].available == 1
		and _reject("install_harvester", quote) and _install(1) and sim.state.industry.products[sku] == 1)
	sim.state.industry.production.job.clear()
	var row := _view()
	row.installed.keep = 11
	row.sites.clear()
	_check("只读面板不能经引用改规则或删站", _view().installed.keep == 6 and _view().sites.size() == 1)


func _interruptions() -> void:
	_new()
	if not _check("开启一台普通档", _grow() and _buy() and _install(0) and _cmd("set_harvester", _request()).ok):
		return
	sim.advance_to(200)
	_check("断电前确实推进", _view().installed.remaining == 1600
		and _cmd("set_power", {"source_id": "starter", "enabled": false}).ok)
	sim.advance_to(400)
	_check("断电不发货不扣草不消耗时间", _view().installed.remaining == 1600 and _fiber() == 0
		and _cmd("set_power", {"source_id": "starter", "enabled": true}).ok)
	sim.state.add_materials({"metal": 3, "plastic": 2})
	var w := sim.state
	_check("新增未治理设施立即阻断", _cmd("power_install", {"world_seed": w.world_seed,
		"level_id": w.level_id, "kind": "biomass"}).ok and _view().installed.reason == &"industrial_load")
	if not _check("异区被污染机器允许重开但不能推进", _visit(4) and sim.restore(sim.snapshot()).ok):
		return
	sim.advance_to(2100)
	_check("停滞期间无进度、无空转需求", _fiber() == 0 and _view().sites[0].remaining == 1600
		and sim.state.power.view(sim.state).demand == 0 and _visit(1))
	sim.state.industry.discovered["filter"] = true
	sim.state.industry.products["filter/0"] = 1
	var q := sim.query({"kind": "remediation_quote", "filter": "filter/0"})
	_check("安装真实滤芯后就地恢复", _cmd("install_filter", q).ok and _view().installed.reason == &"ok")
	sim.advance_to(3699)
	_check("治理不能补发停机时间", _view().installed.remaining == 1 and _fiber() == 0)
	_check("人工采余量后，机器不能同株重复入仓", _cmd("harvest_fiber", {"world_seed": sim.state.world_seed,
		"level_id": 1, "species": GRASS, "quantity": 6}).ok and _fiber() == 6
		and sim.advance_to(3700).is_empty() and _view().installed.remaining == 1 and _fiber() == 6)
	sim.advance_to(4599)
	_check("保护线再长1株才消费最后一步", _fiber() == 7 and sim.query().populations[GRASS] == 6)


func _dispatch_proof() -> void:
	_new()
	if not _check("准备已装机且有作业意愿的候选", _grow() and _buy() and _install()
			and _cmd("set_harvester", _request()).ok):
		return
	var w := sim.state
	var h = w.get("harvesters")
	w.tick += 1
	_check("同一拍只允许一次预检", w.ecology.advance(w, {}) and h.prepare(w) == 1 and h.prepare(w) < 0)
	var events := []
	_check("不能先消费再调度", not h.consume(w, 1000000, events)
		and h.prepared_count(w) == 1 and _view().installed.remaining == 900)
	var grant := w.power.step(w, 0, 1)
	_check("拒绝伪造非本拍工作量，不破坏已核实的供电", grant.ok and not h.consume(w, 17, events)
		and h.consume(w, grant.work_units, events) and _view().installed.remaining == 899
		and not h.consume(w, grant.work_units, events) and events.is_empty())
