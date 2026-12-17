extends SceneTree

## T：独立校验，不是无注资旅程。预置清理进度、浮航设备及一件外壳；
## 用真实西水 ID 和付费投种；跨岸后不得借用驻留世界的空水域。
const Exhausted := preload("res://tests/test_recovery_integration.gd")
const Near := preload("res://tests/test_planet_integration.gd")
const W := WorldState.Water
const SEED := 38157
const LAST := "water_-3_26"
const WEST := "west_water"
const KELP := "coastal_kelp"
const LEAF := "floating_leaf"
const EXPECTED := 27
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


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_sampling()
	_fifteenth()
	_last_native()
	_hold()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))


func _submit(action: String, args: Dictionary) -> Dictionary:
	return sim.submit({"type": action, "payload": args})


func _move(level: int) -> bool:
	return sim.load_level(ConfigLoader.load_level_config(level - 1, SEED)).ok


func _plant(action: String, id: String, n: int) -> bool:
	return _submit(action, {"world_seed": SEED, "level_id": sim.state.level_id, "zone": WEST,
			"species": id, "quantity": n}).ok


func _shallow() -> bool:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	if not Near.legacy_fixture_access(sim, 2):
		return false
	var w := sim.state
	w.industry.coins = 200
	w.water.equipment = W.SURFACE
	for id in w.water.finds:
		if id != LAST and w.water.find_layer(id) == W.SURFACE:
			w.water.taken[id] = true
	return w.water.taken.size() == 14 and w.ecology.advance(w, {}) \
			and _plant("buy_specimen", KELP, 3) and _plant("introduce_species", KELP, 3) \
			and _plant("buy_specimen", LEAF, 1) and not _plant("introduce_species", LEAF, 1)


func _sample(quality: int, n: int, elapsed: int) -> bool:
	var w := sim.state
	var plot = w.ecology._plots[WEST]
	return plot._tick == w.tick and plot._clean == quality and plot._quality == quality \
			and plot._populations[KELP] == n and plot._elapsed[KELP] == elapsed


func _sampling() -> void:
	if not _check("西水 14/23 已植藻，浮叶未达标", _shallow() and _sample(6086, 3, 0)):
		return
	sim.advance_to(899)
	if not _check("离开首岸保留上一段的899步", _move(2) and _sample(6086, 3, 899)):
		return
	var w := sim.state
	var e := w.ecology
	var wrong := WorldState.new()
	wrong.setup(ConfigLoader.load_level_config(0, SEED))
	var running := {"1": wrong}
	var before := e.snapshot()
	var old := e.revision
	w.tick += 1
	w.water.taken["not-native"] = true
	_check("新增假 ID 不能刷新环境或部分推进", not e.advance(w, running) and e.revision == old and e.snapshot() == before)
	w.water.taken.erase("not-native")
	var claimed := w.water.take_find(LAST, W.SURFACE)
	_check("异区新增第15件：只结旧时段一次，忽略驻留副本", claimed and e.advance(w, running)
			and _sample(6521, 4, 0) and e.revision == old + 1)
	old = e.revision
	_check("同一步重复拾取和采样均不增加、不重复使报告失效",
		not w.water.take_find(LAST, W.SURFACE) and e.advance(w, {}) and _sample(6521, 4, 0) and e.revision == old)
	_check("仍不允许异地投放或采藻", not _plant("introduce_species", LEAF, 1)
			and sim.query({"kind": "ecology"}).west_water.is_empty() and not sim.query({"kind": "kelp"}).supported)
	_check("摄取后全球报告与局部采样同值", sim.query({"kind": "planet"}).regions.west_water.quality == 6521
			and _sample(6521, 4, 0) and e.revision == old)
	w.tick += 1
	_check("下一步不重复补时", e.advance(w, {}) and _sample(6521, 4, 1) and e.revision == old)


func _request(data: Dictionary) -> bool:
	var q := sim.query({"kind": "skimmer_quote", "request": data})
	return not q.is_empty() and _submit("skimmer", q).ok


func _sail() -> bool:
	var w := sim.state
	w.robot.pos = W.SHORE
	w.industry.discovered["casing"] = true
	w.industry.products["casing/0"] = 1
	return _request({"action": "build", "casing": "casing/0"}) and not w.industry.products.has("casing/0") \
			and _request({"action": "set_working", "working": true})


func _reopen() -> bool:
	var raw := sim.snapshot()
	if not sim.restore(JSON.parse_string(JSON.stringify(raw, "", true, true))).ok:
		return false
	var current := sim.snapshot()
	for key in ["tick", "water", "planet", "ecology", "skimmer", "journal", "recovery"]:
		if current.get(key) != raw.get(key):
			return false
	return true


func _fifteenth() -> void:
	if not _shallow():
		_check("浅水尾件夹具", false)
		return
	sim.advance_to(849)
	if not _check("首岸实造普品艇；进入二区后只有同一份西水", _sail() and _move(2)
			and not sim.state.water.active and _sample(6086, 3, 849)):
		return
	sim.advance_to(899)
	var w := sim.state
	var revision := w.ecology.revision
	_check("航线和拣拾倒计时不预支第15件", not w.water.taken.has(LAST) and _sample(6086, 3, 899)
			and not w.skimmer.has_buffered() and not _plant("introduce_species", LEAF, 1))
	var picked := sim.advance_to(900).filter(func(e): return e.type == &"skimmer_collected")
	_check("真实远区艇在第51步拾取，恰遇900步只长一株", picked.size() == 1
			and picked[0].payload.waste_id == LAST and not w.water.take_find(LAST, W.SURFACE)
			and w.water.taken.size() == 15
			and w.water.taken.has(LAST) and w.skimmer.has_buffered() and _sample(6521, 4, 0)
			and w.ecology.revision == revision + 1 and not _plant("introduce_species", LEAF, 1))
	_check("不重开、不多走一步，回首岸即可投浮叶", _move(1) and _sample(6521, 4, 0)
			and sim.query({"kind": "ecology"}).west_water.quality == 6521 and _plant("introduce_species", LEAF, 1))
	_check("首岸重开不重发，浅水清完仍余8件深水", _reopen() and _sample(6521, 4, 0)
			and sim.query({"kind": "planet"}).regions.west_water.remaining == 8
			and sim.state.ecology.water_populations(sim.state).floating_leaf == 1)


## 此世界只余一个真实漂流桶。用 J 的已清20区夹具；清理和成品为独立前置。
func _one_left() -> bool:
	sim = Exhausted.exhausted()
	if sim == null:
		return false
	var raw := sim.snapshot()
	raw.water.taken.erase(LAST)
	return sim.restore(raw).ok and sim.state.water.taken.size() == 22


func _finish_except_drum() -> bool:
	if not _one_left():
		return false
	sim.state.industry.coins = 20000
	sim.state.industry.discovered["filter"] = true
	sim.state.industry.products["filter/0"] = 5
	for level in range(1, 21):
		if level > 1 and not _move(level):
			return false
		if level in Near.FACTORIES:
			if not Near._install(sim).ok:
				return false
			continue
		var view := sim.query({"kind": "ecology"})
		if not Near._introduce(sim, view, false, false):
			return false
		if level == 1:
			if not Near._introduce(sim, view.west_water, true, false) or not _plant("buy_specimen", KELP, 1) \
					or not _plant("introduce_species", KELP, 1):
				return false
	return _move(1) and _sample(9565, 7, 0) and _sail() and _move(2)


func _only_first(rows: Array) -> Array:
	return rows.filter(func(event): return event.type == &"planet_restored")


func _last_native() -> void:
	if not _check("治理五区及付费引种，22/23 不开放藻材或首达", _finish_except_drum()
			and not sim.state.ecology.kelp_evidence(sim.state) and sim.query({"kind": "planet"}).remaining == 1
			and sim.query({"kind": "planet_archive"}).is_empty()):
		return
	var before := sim._advance_automation(0, 32)
	var picking := sim._advance_automation(32, 50)
	_check("同一离线候选在取件前一步仍未达成", before.ok and picking.ok and _only_first(before.events + picking.events).is_empty()
			and _sample(9565, 7, 50) and not sim.query({"kind": "planet"}).complete)
	var last := sim._advance_automation(50, 51)
	var w := sim.state
	var first := _only_first(last.events)
	var receipt: Array = last.events.filter(func(event): return event.type == &"skimmer_collected")
	var history := sim.query({"kind": "planet_archive"})
	_check("真实第23件同步采样，当步首达且历史唯一", last.ok and first.size() == 1 and first[0].tick == 51
			and receipt.size() == 1 and receipt[0].payload.waste_id == LAST and not w.water.take_find(LAST, W.SURFACE)
			and w.water.taken.has(LAST) and _sample(10000, 7, 51) and w.planet.completed_tick == 51
			and history.get("tick") == 51 and history.regions.west_water.quality == 10000)
	_check("离区已有真实西水采收凭证，但不能远采或凭空入库", w.ecology.kelp_evidence(w)
			and not sim.query({"kind": "kelp"}).supported and w.material_count("kelp_biomass") == 0)
	_check("载货中重开和返航不重领，不回写首达", _reopen() and _only_first(sim.advance_to(120)).is_empty()
			and sim.query({"kind": "planet_archive"}) == history and _sample(10000, 7, 120)
			and sim.state.material_count("kelp_biomass") == 0)
	_check("返岸现场才可采，船不代采", _move(1) and sim.query({"kind": "kelp"}).available
			and not sim.query({"kind": "kelp"}).ready and sim.state.material_count("kelp_biomass") == 0)


func _order() -> Dictionary:
	return sim.query({"kind": "recovery_order"})


func _pending() -> bool:
	var w := sim.state
	var original := sim.snapshot()
	var row := _order()
	var request := {"world_seed": SEED, "level_id": w.level_id, "stage": 0, "tick": w.tick,
			"target": row.target, "quote_id": "unavailable"}
	var denied := _submit("survey_recovery", request)
	return row.reason == &"pending_goods" and not row.available and row.assets == 0 and row.quote.is_empty() \
			and not denied.ok and denied.code == &"pending_goods" and denied.events.is_empty() and sim.snapshot() == original


func _hold() -> void:
	if not _check("另一个耗尽档：空艇不算资产，原生件未清先拒", _one_left() and _sail()
			and not sim.state.skimmer.has_buffered() and _order().assets == 0 and _order().reason == &"insufficient_cleanup"):
		return
	sim.advance_to(50)
	_check("有预约还未拾取不造货", not sim.state.skimmer.has_buffered() and _order().reason == &"insufficient_cleanup")
	sim.advance_to(51)
	var w := sim.state
	_check("艇舱是仅有实货，未卸也不可获救", w.skimmer.has_buffered() and w.skimmer.cargo() == {"wet_drum": 1}
			and w.cargo.is_empty() and w.water.station.input.is_empty() and w.water.station.output.is_empty() and _pending())
	_check("切岸重开也不丢艇舱，救助仍拦截", _move(2) and _pending() and _reopen() and _pending())
	sim.advance_to(87)
	_check("真卸料后由原水站在制拦截，账本只算一次", not sim.state.skimmer.has_buffered()
			and sim.state.water.station.input == {"wet_drum": 1} and _pending())
	sim.advance_to(148)
	_check("完工输出仍须亲领，空艇不能藏货", sim.state.water.station.output == {"metal": 1, "plastic": 2}
			and _pending() and _move(1) and _pending())
	sim.state.robot.pos = W.SHORE
	_check("实领后按七币评估，闲艇不锁勘测", _submit("collect_output", {"facility_id": W.WET}).ok
			and _order().assets == 7 and _order().available and not sim.state.skimmer.has_buffered() and _reopen())
	sim.state.robot.pos = _order().target
	_check("首点可做，领取仍需二次现场确认", _submit("survey_recovery", _order().quote).ok
			and _order().stage == 1 and sim.snapshot().ecology.stock.is_empty())
