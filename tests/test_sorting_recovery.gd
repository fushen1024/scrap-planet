extends SceneTree

## 只在隔离目录用耗尽世界夹具，预留真实西水废品。移动至站点是测试前置。
## 建仓、线路所需的原料和币来自真实回收与交易，不往分拣账、全局仓或钱包填数。
const Fixture := preload("res://tests/test_recovery_integration.gd")
const W := WorldState.Water
const SITES := [Vector2(4.5, 28.5), Vector2(6.5, 28.5)]
const EXPECTED := 18
var sim: Simulation
var start: Vector2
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
	if _check("已清20区的隔离档未留币或材料", sim != null and _order().assets == 0):
		start = _order().target
		_exercise()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))


func _order() -> Dictionary:
	return sim.query({"kind": "recovery_order"})


func _send(kind: String, args: Dictionary) -> bool:
	return sim.submit({"type": kind, "payload": args}).ok


func _query(args: Dictionary) -> Dictionary:
	return sim.query({"kind": "sorting_quote", "request": args})


func _connect(source: String, index: int, id: String) -> Dictionary:
	return _query({"action": "connect", "source": source, "index": index, "id": id, "priority": 1, "keep": 0})


func _pick(id: String) -> bool:
	var w := sim.state
	var layer := w.water.find_layer(id)
	if layer not in [W.SURFACE, W.DEEP] or w.water.taken.has(id):
		return false
	w.robot.pos = w.water.finds[id].position
	# 夹具定位不代表下潜。残骸要走正式切层和拾取，再上浮后使用真实卸货。
	if layer == W.DEEP and not _send("water_layer", {"diving": true}):
		return false
	sim.advance_to(w.tick + 1)
	if layer == W.DEEP and not _send("water_layer", {"diving": false}):
		return false
	w.robot.pos = W.SHORE
	return w.water.taken.has(id) and _send("unload_cargo", {"facility_id": W.WET})


func _prepare(extra: int) -> Array:
	var reserved := []
	var drum := ""
	for id in sim.state.water.finds:
		match sim.state.water.finds[id].item_id:
			"wet_wreck":
				if reserved.size() < 3 + extra:
					reserved.append(id)
			"wet_drum":
				drum = id
	var before := sim.snapshot()
	for id in reserved + [drum]:
		before.water.taken.erase(id)
	if not sim.restore(before).ok:
		return []
	for id in [drum, reserved.pop_back(), reserved.pop_back(), reserved.pop_back()]:
		if not _pick(id):
			return []
		sim.advance_to(sim.state.tick + 60)
		if not _send("collect_output", {"facility_id": W.WET}):
			return []
	for pos in SITES:
		if not _send("depot", {"position": pos}):
			return []
	for id in ["metal", "plastic"]:
		if not _send("trade", {"action": "sell", "id": id, "quantity": sim.state.material_count(id)}):
			return []
	if not _send("buy_specimen", {"world_seed": Fixture.SEED, "level_id": 1, "species": "fiber_grass", "quantity": 1}):
		return []
	return reserved


func _set_up(n: int) -> Array:
	var wrecks := _prepare(n)
	if not _check("%d件尾货 · 三残骸一漂流桶，建两仓后卖余料、购一草，余15币" % n, wrecks.size() == n
			and sim.state.industry.coins == 15 and _order().assets == 15):
		return []
	var normal := _connect("normal", 0, "metal")
	var opened: bool = not normal.is_empty() and _order().assets == 15 and _send("sorting", normal) \
		and _send("sorting", _connect("wet", 0, "metal")) and _send("sorting", _connect("wet", 1, "plastic"))
	if not _check("%d件尾货 · 实付三条线后零币零材料，报价与空线不算库存" % n, opened
			and sim.state.industry.coins == 0 and _order().assets == 0 and not sim.state.ports.pending_goods()):
		return []
	return wrecks


func _load() -> bool:
	var original := sim.snapshot()
	return sim.restore(JSON.parse_string(JSON.stringify(original, "", true, true))).ok and sim.snapshot() == original


## 若查询误放行，直接提交它给出的真实单据；否则以字段完备的请求证明命令也会重新检查待领实物。
func _blocked(assets: int) -> bool:
	var w := sim.state
	w.robot.pos = start
	var original := sim.snapshot()
	var row := _order()
	var q: Dictionary = row.quote
	if q.is_empty():
		q = {"world_seed": w.world_seed, "level_id": w.level_id, "stage": 0, "tick": w.tick,
			"target": start, "quote_id": "unavailable"}
	var result := sim.submit({"type": "survey_recovery", "payload": q})
	return row.reason == &"pending_goods" and not row.available and row.quote.is_empty() and row.assets == assets \
		and not result.ok and result.code == &"pending_goods" and result.events.is_empty() and sim.snapshot() == original


func _collect(index: int) -> bool:
	sim.state.robot.pos = SITES[index]
	var q := _query({"action": "collect", "index": index})
	return not q.is_empty() and _send("sorting", q) and not _send("sorting", q)


func _exercise() -> void:
	var wrecks := _set_up(1)
	if wrecks.is_empty():
		return
	if not _check("水站最后一件尚在加工：旧规则仍挡在制；不预支未来售价", _pick(wrecks[0])
			and not sim.state.ports.pending_goods() and _blocked(0)):
		return
	sim.advance_to(sim.state.tick + 60)
	var w := sim.state
	var board := sim.query({"kind": "sorting"})
	var cargo := 0
	for line in board.lines:
		cargo += int(line.packet)
	if not _check("水站已清空，两包共5份仅在途，不可从全球仓卖出", w.water.station.output.is_empty()
			and w.water.station.input.is_empty() and w.water.station.job.is_empty()
			and board.bins["0"].used == 0 and board.bins["1"].used == 0 and cargo == 5
			and w.ports.pending_goods() and not _send("trade", {"action": "sell", "id": "metal", "quantity": 1})):
		return
	_check("纯在途货拒发，已清空的源站不影响结论", _blocked(0))
	_check("在途重开仍拒发", _load() and _blocked(0))
	sim.advance_to(sim.state.tick + 60)
	_check("零在途但两仓待领，重开也拒绝", _load() and _blocked(0))
	_check("换至第二岸后首区封存仓不能隐去，返回仍在", sim.load_level(ConfigLoader.load_level_config(1, Fixture.SEED)).ok
			and _order().reason == &"pending_goods" and _load() and _order().reason == &"pending_goods"
			and sim.load_level(ConfigLoader.load_level_config(0, Fixture.SEED)).ok and _blocked(0))
	_check("取出4金属，另仓仅剩一塑料也要先实领", _collect(0) and _blocked(12))
	_check("最后一件领取后按实际14币评估，仍不足34币则恢复勘测", _collect(1)
			and not sim.state.ports.pending_goods() and _order().assets == 14 and _order().cost == 34 and _order().available)
	var before := sim.snapshot()
	var preview := _query({"action": "configure", "source": "normal", "index": 0, "priority": 2, "keep": 36, "enabled": true})
	_check("空仓、未交报价和未来保留量均不冒充库存", not preview.is_empty() and sim.snapshot() == before
			and _order().available and _send("sorting", preview) and _order().assets == 14 and _order().available)
	sim.state.robot.pos = start
	_check("无货后按原首点执行，空分拣线不锁玩家", _send("survey_recovery", _order().quote)
			and _order().stage == 1 and _load() and _order().stage == 1)
	_rich()


func _rich() -> void:
	sim = Fixture.exhausted()
	var wrecks := _set_up(3)
	if wrecks.is_empty():
		return
	for id in wrecks:
		if not _pick(id):
			_check("未收到实际水域尾货", false)
			return
		sim.advance_to(sim.state.tick + 60)
	sim.advance_to(sim.state.tick + 60)
	var board := sim.query({"kind": "sorting"})
	_check("两个仓实存12金属和3塑料，够42币但全球资产为零时不得救助", board.bins["0"].used == 12
			and board.bins["1"].used == 3 and _blocked(0))
	_check("先领小仓后不可继续藏大仓", _collect(1) and _blocked(6))
	_check("全部领取后转为足额资产，不发种、不重复计算", _collect(0) and not sim.state.ports.pending_goods()
			and _order().assets == 42 and _order().reason == &"sufficient_assets" and _order().stage == 0
			and sim.snapshot().ecology.stock == {"fiber_grass": 1} and sim.state.industry.coins == 0)
