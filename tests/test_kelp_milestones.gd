extends "res://tests/test_kelp_sale.gd"

## AE / 10.2。手动用合成库存；自动沿用已校验的 v27 西水档和装机夹具。
## 成交、历程观察、读档及离线提交均走正式入口，不注入成就或改动玩家目录。
const Rules := preload("res://data/milestone_rules.gd")


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_manual_receipts()
	var sim := _commission()
	if sim:
		var base := sim.snapshot()
		_auto_receipts(base)
		_offline_receipts(sim)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _book(sim: Simulation) -> Dictionary:
	return sim.query({"kind": "journal"}).entries


func _bid(sim: Simulation) -> Dictionary:
	return sim.query({"kind": "kelp"}).sale_offer.quote


func _invalid_receipts(event: Dictionary, patches: Array) -> bool:
	var original := event.duplicate(true)
	for key in event.payload:
		var missing := event.duplicate(true)
		missing.payload.erase(key)
		if not Rules.for_event(missing).is_empty():
			return false
	for patch in patches + [{"action": "buy"}, {"merchant_id": "salvage_union"}, {"quantity": 0},
			{"quantity": true}, {"price": 0}, {"coin_delta": 0}, {"quote_id": "stale"},
			{"zone": "land"}, {"level_id": 2}, {"docked": not event.payload.docked}]:
		var bad := event.duplicate(true)
		bad.payload.merge(patch, true)
		if not Rules.for_event(bad).is_empty():
			return false
	return event == original


func _manual_receipts() -> void:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	var w := sim.state
	_check("无货无报价，不颁实绩", _bid(sim).is_empty() and _book(sim).is_empty())
	w.add_materials({KELP: 2})
	var bid := _bid(sim)
	_check("询价和伪造提交不记账", not bid.is_empty()
		and Rules.for_event({"type": &"traded", "tick": w.tick, "payload": bid}).is_empty()
		and not _send(sim, "merchant_sale", bid.merged({"price": 0}, true)) and _book(sim).is_empty())
	var result := sim.submit({"type": "merchant_sale", "payload": bid})
	if not _check("手卖一份只收到三币及一张远程回执", result.ok and result.events.size() == 1
			and w.industry.coins == 3 and w.material_count(KELP) == 1):
		return
	var event: Dictionary = result.events[0]
	var first := _book(sim)
	_check("西水手卖归入全局首卖，不计自动售货", Rules.for_event(event) == "manual_sale"
		and first.size() == 1 and first.get("manual_sale", {}).get("level_id") == 0
		and first.manual_sale.tick == w.tick)
	_check("手卖拒绝缺项、非单件、错轮、伪装自动和错价", _invalid_receipts(event, [
		{"automatic": true}, {"available": 0}, {"epoch": 1}, {"world_seed": -1},
		{"quantity": 2, "price": 6, "coin_delta": 6}, {"price": 4, "coin_delta": 4}]))
	_check("旧报价及成交回执均不能再兑付", not _send(sim, "merchant_sale", bid)
		and not _send(sim, "merchant_sale", result.data) and _book(sim) == first)
	sim.advance_to(1)
	_check("再次手卖仍留首条，不另外发币", _send(sim, "merchant_sale", _bid(sim))
		and _book(sim).get("manual_sale", {}) == first.get("manual_sale", {}) and w.industry.coins == 6)
	var reopened := Simulation.new()
	_check("快照重开仍只保留原始首卖", reopened.restore(sim.snapshot()).ok
		and _book(reopened).get("manual_sale", {}).get("tick") == 0 and _book(reopened) == _book(sim))


func _auto_receipts(base: Dictionary) -> void:
	var sim := Simulation.new()
	if not _check("读取旧历程不补自动卖货", sim.restore(base).ok and not _book(sim).has("auto_sale")):
		return
	var w := sim.state
	var manual: Dictionary = _book(sim).manual_sale
	_check("自动规则和留量以内不授章", _send(sim, "set_kelp_sale", SALE)
		and sim.advance_to(w.tick + _farm(sim).sale.next_ticks).is_empty() and not _book(sim).has("auto_sale"))
	w.materials[KELP] = 4
	w.industry.coins = 2147483647
	sim.advance_to(w.tick + _farm(sim).sale.next_ticks)
	_check("钱包已满不记自动首卖", not _book(sim).has("auto_sale") and w.material_count(KELP) == 4)
	sim.advance_to(28800)
	w.industry.coins = 0
	_check("远程价低于底价，没有收入或首卖", _send(sim, "set_kelp_sale", SALE.merged({"min_price": 4}, true))
		and sim.advance_to(28950).is_empty() and w.industry.coins == 0 and not _book(sim).has("auto_sale"))
	if not _check("恢复远程底价", _send(sim, "set_kelp_sale", SALE)):
		return
	var trades := sim.advance_to(29100).filter(func(e): return e.type == &"traded")
	if not _check("三份自动成交只收九币、一张回执", trades.size() == 1 and w.industry.coins == 9
			and w.material_count(KELP) == 1 and trades[0].payload.quantity == 3):
		return
	var row: Dictionary = _book(sim).get("auto_sale", {})
	_check("远程自动批售计入全局首卖，不改旧手卖", Rules.for_event(trades[0]) == "auto_sale"
		and row.get("tick") == 29100 and row.level_id == 0 and _book(sim).manual_sale == manual)
	_check("自动拒绝错时、假数量、假商会及收支不符", _invalid_receipts(trades[0], [
		{"automatic": false}, {"automatic": 1}, {"quantity": 1}, {"coin_delta": 3}, {"price": 3}])
		and Rules.for_event(trades[0].merged({"tick": 29101}, true)).is_empty())
	w.materials[KELP] = 2
	sim.advance_to(29250)
	_check("下一窗口成交不覆写首条", w.industry.coins == 12 and not row.is_empty() and _book(sim).auto_sale == row)


func _offline_receipts(sim: Simulation) -> void:
	sim.state.materials[KELP] = 3
	var due := sim.state.tick + int(_farm(sim).sale.next_ticks)
	if not _check("保存到港出售前的真实机组", _send(sim, "set_kelp_sale", SALE) and SaveManager.save(sim)
			and not _book(sim).has("auto_sale")):
		return
	var job := Settlement.new()
	var start := job.begin(1, START + 5)
	_check("离线候选不对外授章，取消后原档不变", start.phase == &"running" and start.simulation == null
		and job.cancel().phase == &"cancelled" and not _book(sim).has("auto_sale"))
	var cold := _settle(5)
	if not _check("写盘后才有一次两份到港成交，八币只入账一次", cold.phase == &"done"
			and cold.report.get("kelp_sold") == 2 and cold.report.get("kelp_revenue") == 8
			and cold.simulation.state.industry.coins == 8 and cold.simulation.state.material_count(KELP) == 1):
		return
	var entries := _book(cold.simulation)
	_check("离线首卖用实际成交步，旧场景和既有手卖不受影响",
		entries.get("auto_sale", {}).get("tick") == due and entries.auto_sale.level_id == 0
		and entries.manual_sale == _book(sim).manual_sale and not _book(sim).has("auto_sale"))
	var again := _settle(5)
	_check("同钟重开保留实绩，不重发、不重复报告", again.phase == &"done" and again.report.is_empty()
		and again.simulation.state.industry.coins == 8 and entries.has("auto_sale")
		and _book(again.simulation) == entries)
