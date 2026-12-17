extends SceneTree

## 只在隔离目录用 J 的耗尽世界；回放最后一件陆地废品及西水尾货。定位是夹具，
## 工业套件、入料与产物全经真实命令；不写钱包、不填仓、不构造辅助台内账。
const Fixture := preload("res://tests/test_recovery_integration.gd")
const W := WorldState.Water
const Sites := preload("res://core/refinery_sites.gd")
const EXPECTED := 17
var sim: Simulation
var target: Vector2
var site: Vector2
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
	sim = Fixture.exhausted()
	if _check("耗尽夹具：无星币无货物，可接受委托", sim != null and _order().assets == 0 and _order().available):
		target = _order().target
		_run()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))


func _order() -> Dictionary:
	return sim.query({"kind": "recovery_order"})


func _table() -> Dictionary:
	return sim.query({"kind": "auxiliary"})


func _quote(request: Dictionary) -> Dictionary:
	return sim.query({"kind": "auxiliary_quote", "request": request})


func _send(kind: String, data: Dictionary) -> bool:
	return sim.submit({"type": kind, "payload": data}).ok


func _reopen() -> bool:
	var original := sim.snapshot()
	if not sim.restore(JSON.parse_string(JSON.stringify(original, "", true, true))).ok:
		return false
	var reopened := sim.snapshot()
	# 唯有每步累加 1/30 的道具计时允许 JSON 尾位差；物料、账本、在制步数仍逐字段精确比较。
	if absf(reopened.buff_timer - original.buff_timer) > 1e-12:
		return false
	return reopened.merged({"buff_timer": original.buff_timer}, true) == original


func _reserve() -> Array:
	var row := sim.snapshot()
	var land := WorldState.new()
	land.setup(ConfigLoader.load_level_config(0, Fixture.SEED))
	for id in land.wastes.keys():
		if id != "w001":
			land.take_one_waste(id)
	var local := land.region_save()
	row.waste = local.waste
	row.pollution = local.pollution
	var wrecks := []
	var nets := []
	for id in sim.state.water.finds:
		match sim.state.water.finds[id].item_id:
			"wet_wreck":
				if wrecks.size() < 3:
					wrecks.append(id)
			"wet_net":
				if nets.size() < 4:
					nets.append(id)
	if wrecks.size() != 3 or nets.size() != 4:
		return []
	for id in wrecks + nets:
		row.water.taken.erase(id)
	if not sim.restore(row).ok:
		return []
	return [wrecks[0], wrecks[1], nets[0], wrecks[2], nets[1], nets[2], nets[3]]


func _wet(id: String, reject_at_table := false) -> bool:
	var w := sim.state
	w.robot.pos = w.water.finds[id].position
	# 定位是夹具，装备不等于下潜；拾取必须实际发生在权威物件层。
	var layer: int = w.water.find_layer(id)
	if layer == W.DEEP and not _send("water_layer", {"diving": true}):
		return false
	if w.water.form(w.robot.pos) != layer:
		return false
	sim.advance_to(w.tick + 1)
	if not w.water.taken.has(id) or (layer == W.DEEP and not _send("water_layer", {"diving": false})):
		return false
	if reject_at_table:
		w.robot.pos = Sites.port(site)
		var before := sim.snapshot()
		if _table().unload_reason != &"wet_only" or not _quote({"action": "unload"}).is_empty() \
				or _send("auxiliary", {"action": "unload"}) or sim.snapshot() != before or w.cargo != {"wet_wreck": 1}:
			return false
	w.robot.pos = W.SHORE
	if not _send("unload_cargo", {"facility_id": W.WET}):
		return false
	sim.advance_to(w.tick + 60)
	return _send("collect_output", {"facility_id": W.WET})


func _kit() -> Dictionary:
	var parts := {}
	var key := ""
	for amounts in [[3, 0, 0], [2, 1, 0], [1, 2, 1]]:
		var payload := {"line": "industrial", "amounts": amounts, "parts": parts}
		var result := sim.submit({"type": "manufacture", "payload": payload})
		if not result.ok:
			return {}
		key = "%s/%d" % [result.data.product, result.data.grade]
		parts = {key: 1}
	for y in range(6, 60):
		for x in range(4, 60):
			site = Vector2(x, y) + Vector2.ONE * 0.5
			if Sites.validate_auxiliary(sim.state, sim.map, site):
				return _quote({"action": "build", "position": site, "kit": key})
	return {}


## 请求形状合法；弱实现若真给报价，直接拿它提交。拒绝不能靠旧报价或坐标错误蒙混过关。
func _blocked() -> bool:
	var w := sim.state
	w.robot.pos = target
	var before := sim.snapshot()
	var row := _order()
	var q: Dictionary = row.quote
	if q.is_empty():
		q = {"world_seed": w.world_seed, "level_id": w.level_id, "stage": 0, "tick": w.tick,
			"target": target, "quote_id": "unavailable"}
	var result := sim.submit({"type": "survey_recovery", "payload": q})
	return row.reason == &"pending_goods" and not row.available and row.quote.is_empty() and row.assets == 40 \
			and not result.ok and result.code == &"pending_goods" and result.events.is_empty() and sim.snapshot() == before


func _bank(index: int) -> bool:
	return sim.load_level(ConfigLoader.load_level_config(index, Fixture.SEED)).ok


func _run() -> void:
	var wet := _reserve()
	if not _check("两残骸和一渔网实收 8/3/2，余陆地一瓶和西水四件", wet.size() == 7
			and _wet(wet[0]) and _wet(wet[1]) and _wet(wet[2])
			and sim.state.materials == {"metal": 8, "plastic": 3, "organic": 2}
			and sim.query({"kind": "planet"}).remaining == 5):
		return
	var plan := _kit()
	if not _check("合金坯→转子→套件逐件实耗，建真实空台", not plan.is_empty() and _send("auxiliary", plan)
			and sim.state.industry.products.is_empty() and _table().installed and not sim.state.auxiliary.has_buffered()):
		return
	_check("水域专属残骸不可卸到辅助台，原水站仍可回收", _wet(wet[3], true))
	if not _check("最后三渔网回收，40 币等值但不够 42；陆地尚未清不发", _wet(wet[4]) and _wet(wet[5])
			and _wet(wet[6]) and _order().assets == 40 and _order().reason == &"insufficient_cleanup"):
		return
	sim.state.robot.pos = sim.state.wastes.w001.pos
	sim.advance_to(sim.state.tick + 1)
	sim.state.robot.pos = Sites.port(site)
	var before := sim.snapshot()
	var unload := _quote({"action": "unload"})
	var facts := sim.query({"kind": "planet"})
	if not _check("陆地末瓶在舱：空台和未提交报价不是库存，原货舱仍挡", not unload.is_empty()
			and sim.state.cargo == {"glass_bottle": 1} and not sim.state.auxiliary.has_buffered()
			and before == sim.snapshot() and _blocked()):
		return
	sim.state.robot.pos = Sites.port(site)
	if not _check("普通末件仅在已建辅台输入仓，无其他待领商品", _send("auxiliary", unload) and sim.state.cargo.is_empty()
			and _table().input == 1 and _table().remaining == 0 and _table().used == 0 and sim.state.auxiliary.has_buffered()):
		return
	_check("未开工实料阻止预览及首点提交", _blocked())
	sim.advance_to(sim.state.tick + 1)
	_check("首个有效步在制，不能按未来产物计资或获救助", _table().remaining == 59 and _blocked())
	_check("在制跨区离开、重开，不能隐去首岸批次", _bank(1) and not _table().installed
			and _order().reason == &"pending_goods" and _reopen() and _order().reason == &"pending_goods")
	sim.advance_to(sim.state.tick + 59)
	var reopened := _reopen()
	var reason: StringName = _order().reason
	var returned := _bank(0)
	_check("异区真实完成后待领也阻，返回原岸未提前记入全球仓", reopened and reason == &"pending_goods"
			and returned and _table().input == 0 and _table().remaining == 0 and _table().output == {"plastic": 1}
			and _blocked())
	_check("普通台不制造生态和恢复史，采集后的全球事实不变", facts.remaining == 0 and not facts.complete
			and sim.query({"kind": "planet"}) == facts and sim.snapshot().ecology.stock.is_empty())
	sim.state.robot.pos = Sites.port(site)
	var collect := _quote({"action": "collect"})
	_check("未领取的出料报价和 JSON 重开都没有释放委托", not collect.is_empty() and _blocked() and _reopen() and _blocked())
	sim.state.robot.pos = Sites.port(site)
	collect = _quote({"action": "collect"})
	_check("实领一份仅入账一次，40+2 达救助门槛，仍不送苗", _send("auxiliary", collect)
			and not _send("auxiliary", collect) and not sim.state.auxiliary.has_buffered()
			and _order().assets == 42 and _order().reason == &"sufficient_assets" and _order().stage == 0)
	_check("实付太阳能 3 金属 2 塑料后资产 29，空台不锁单", _send("power_install", {
			"world_seed": Fixture.SEED, "level_id": 1, "kind": "solar"}) and _order().assets == 29 and _order().available)
	sim.advance_to(sim.state.tick + 60)
	_check("空转及无货询价不产出资产；空台跨区重开后照常受理", _table().used == 0 and not sim.state.auxiliary.has_buffered()
			and _quote({"action": "collect"}).is_empty() and _reopen() and _bank(1) and _order().available and _bank(0))
	sim.state.robot.pos = target
	_check("可实做首点，原 J 勘测记录不提前补种", _send("survey_recovery", _order().quote)
			and _order().stage == 1 and _reopen() and _order().stage == 1 and sim.snapshot().ecology.stock.is_empty())
