extends "res://tests/test_planet_journey.gd"

## 06.3 / 07.1 / 10.1：首槽新建，正常方向与命令清空全星，再由冷继续完成整轮生长。
## 仅拨隔离测试时钟。在线对照从同一份主档读取，不写回，不冒充 Android 进程重启。
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const EXPECTED := 20
var _base_tick := 0
var _wall := 0
var _first_mask := 0


func _main() -> void:
	var ok := _prepare() and _online_reference() and _offline_first() and _trade_after_reopen()
	_check(ok, "从空槽到自然离线首通、跨次续玩和再生交易")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if ok and failed == 0 and passed == EXPECTED else 1)


## Keep this historical, separate cold-first-ending case on the native v1 world.
## Enter unvisited maps by steering; only return to already visited locations through the game API.
func _move(id: int) -> bool:
	if sim.state.level_id == id:
		return sim.state.visited.has(id)
	if sim.state.visited.has(id):
		return sim.load_level(ConfigLoader.load_level_config(id - 1, sim.state.world_seed)).ok
	return _drive_to_adjacent(id)


func _prepare() -> bool:
	if not _check(SaveManager.is_test_directory() and not SaveManager.has_save()
			and SaveManager.slots()[0].status == "empty", "首槽主备均空，只使用隔离测试目录"):
		return false
	var opened := SaveManager.start_slot(1, "new")
	if not opened.ok:
		return false
	# 不能直接调用 _exhaust()：它会 setup 第二个世界，丢失新建槽的引导与会话。
	sim = opened.simulation
	if not _check(sim.state.world_seed == 2024 and sim.state.generator_version == 1 and sim.state.tick == 0
			and sim.query({"kind": &"visited"}) == {1: true} and sim.query({"kind": &"waypoints"}) == {1: true}
			and sim.state.industry.coins == 0 and sim.state.materials.is_empty() and sim.state.industry.products.is_empty()
			and sim.query({"kind": "journal"}).guide_enabled, "正式新建默认种子，只开放首区，资金与库存为零"):
		return false
	var total := 0
	_arrived_pickups = 0
	for id in range(1, 21):
		if not _move(id) or not _run_region(false, true) or clears != 1 \
				or items + _arrived_pickups != sim.state.initial_waste_count:
			print("NATURAL CLEAN FAILED id=", id, " actual=", sim.state.level_id, " tick=", sim.state.tick)
			return false
		total += items + _arrived_pickups
	if not _check(total == 1312 and sim.state.visited.size() == 20 and _move(1)
			and _drain_water() and sim.state.water.taken.size() == 23
			and _depleted(), "实际接缝走完二十陆区，浮航、潜水取完西水，1312+23 件已处理"):
		return false
	# Real seam travel changes the elapsed buff windows, not any unit price. Reconcile earned goods and receipts.
	var earnings := 0
	var raw_stock := sim.state.materials.duplicate()
	for index in IndustryRules.MATERIALS.size():
		var id: String = IndustryRules.MATERIALS[index]
		earnings += sim.state.material_count(id) * IndustryRules.SELL[index]
		while sim.state.material_count(id) > 0:
			var qty := mini(999, sim.state.material_count(id))
			if not _command("trade", {"action": "sell", "id": id, "quantity": qty}).ok:
				return false
	print("NATURAL HISTORIC REAL SALE raw=", raw_stock, " earnings=", earnings, " wallet=", sim.state.industry.coins)
	if not _check(raw_stock == {"metal": 1089, "plastic": 790, "organic": 773}
			and earnings == 6393 and sim.state.industry.coins == earnings
			and _make_filters(5) and _cultivate(BUTTERFLY)
			and sim.state.industry.coins == earnings - 3201, "实售 6393 币，五滤芯与十六处引种共付 3201 币"):
		return false
	for id in ZONES:
		if not _move(id) or not _install_command():
			return false
	_base_tick = sim.state.tick
	if not _check(_filters() == 0 and _one_short(_planet()) and SaveManager.save(sim),
			"全部治理后 9879 基点，只有第 20 区差一只蝴蝶；尚未等待即存档"):
		return false
	var disk := SaveManager._read(1, SaveManager.SAVE)
	_wall = int(disk.last_wall_time)
	print("NATURAL START tick=", _base_tick, " wall=", _wall, " cash=", sim.state.industry.coins)
	return _check(_wall > 0 and disk.tick == _base_tick and disk.planet.completed_tick == -1
		and disk.planet.archive.is_empty() and disk.journal.first_mask == 0, "生长前的主档没有首通历史")


func _one_short(view: Dictionary) -> bool:
	return _sole_failure(view, "region_20") and view.remaining == 0 and view.display_basis_points == 9879 \
		and view.regions.region_20.populations[BUTTERFLY] == 3 and view.regions.region_20.goals[BUTTERFLY] == 4


func _endings(events: Array) -> Array:
	return events.filter(func(e): return e.type == &"planet_restored")


func _online_reference() -> bool:
	var ref := Simulation.new()
	var original := _digest()
	if not ref.restore(SaveManager._read(1, SaveManager.SAVE)).ok:
		return false
	if not _check(_endings(ref.advance_to(_base_tick + 2699)).is_empty() and _one_short(ref.query({"kind": "planet"})),
			"独立在线对照：第 2699 步仍差一只，不发首通"):
		return false
	var first := _endings(ref.advance_to(_base_tick + 2700))
	var view := ref.query({"kind": "planet"})
	if not _check(first.size() == 1 and first[0].tick == _base_tick + 2700 and first[0].payload.world_seed == 2024
			and view.complete and view.display_basis_points == 10000 and view.completed_tick == first[0].tick
			and view.archive.tick == first[0].tick and view.archive.regions.size() == 21
			and view.archive.regions.region_20.populations[BUTTERFLY] == 4, "第 2700 步繁殖达标，21 处一次归档"):
		return false
	_record = view.archive.duplicate(true)
	_first_mask = ref.snapshot().journal.first_mask
	return _check(_first_mask != 0 and _endings(ref.advance_to(_base_tick + 2760)).is_empty()
		and ref.query({"kind": "planet_archive"}) == _record and _digest() == original,
		"在线后续 60 步不重发，不改离线起点")


func _digest(file := SaveManager.SAVE) -> String:
	return FileAccess.get_sha256(SaveManager.path(file))


## 只通过冷继续入口读盘、换算秒数、推进与提交，既不复用活动世界也不手写候选。
func _continue_at(second: int, elapsed: int) -> Dictionary:
	if not SaveManager.set_test_time(_wall + second):
		return {}
	var original := _digest()
	var job := Settlement.new()
	var result := job.begin(1)
	for i in 128:
		if result.phase != &"running":
			break
		if result.simulation != null or not result.archive.is_empty() or not result.report.is_empty():
			return {}
		result = job.pump()
	var ticks := elapsed * 30
	if not result.ok or result.phase != &"done" or result.simulation == sim or SaveManager.recovered \
			or result.credited_seconds != elapsed or result.capped or result.completed_ticks != ticks \
			or result.total_ticks != ticks or result.simulation.state.tick != sim.state.tick + ticks:
		print("NATURAL CONTINUE rejected ", second, " ", result.phase, " ", result.code, " ", result.completed_ticks)
		return {}
	if elapsed == 0:
		if not result.report.is_empty() or _digest() != original:
			return {}
	elif result.report.credited_seconds != elapsed or result.report.elapsed_seconds != elapsed or _digest() == original:
		return {}
	var saved := _digest()
	for repeat in [job.progress(), job.pump(), job.cancel(), job.begin(1)]:
		if not repeat.archive.is_empty() or repeat.phase != &"done" or repeat.completed_ticks != ticks:
			return {}
	if _digest() != saved:
		return {}
	sim = result.simulation
	print("NATURAL CONTINUE offset=", second, " credited=", elapsed, " tick=", sim.state.tick,
			" archive=", result.archive.get("tick", -1), " bp=", _planet().display_basis_points)
	return result


func _cancel_first() -> bool:
	var main := _digest()
	var backup := _digest(SaveManager.BACKUP)
	var job := Settlement.new()
	if not SaveManager.set_test_time(_wall + 92) or job.begin(1).phase != &"running":
		return false
	# 第一个 32 步片段越过第 30 步，但还没到 90 步结算目标；只读检查候选，不向外领取。
	var step := job.pump()
	if not _check(step.phase == &"running" and step.archive.is_empty() and step.report.is_empty()
			and step.simulation == null and job._candidate.query({"kind": "planet_archive"}) == _record
			and _digest() == main, "候选刚达标但尚未落盘，报告、档案、世界均未交付"):
		return false
	var cancelled := job.cancel()
	return _check(cancelled.phase == &"cancelled" and cancelled.archive.is_empty() and job.pump().archive.is_empty()
		and _digest() == main and _digest(SaveManager.BACKUP) == backup and _one_short(_planet()),
		"取消已达标候选，主备与原会话仍停在 89 秒")


func _offline_first() -> bool:
	var early := _continue_at(89, 89)
	var disk := SaveManager._read(1, SaveManager.SAVE)
	if not _check(not early.is_empty() and early.archive.is_empty() and _one_short(_planet())
			and disk.tick == _base_tick + 2670 and disk.last_wall_time == _wall + 89
			and disk.planet.completed_tick == -1 and disk.planet.archive.is_empty(), "冷继续 89 秒，仍差 30 步，未发首通"):
		return false
	if not _cancel_first():
		return false
	var first := _continue_at(92, 3)
	if not _check(not first.is_empty() and first.archive == _record and _archive_ok()
			and _planet().complete and _planet().display_basis_points == 10000
			and sim.snapshot().journal.first_mask == _first_mask, "重试只补三秒，首通档案与成就截面逐项等于在线对照"):
		return false
	disk = SaveManager._read(1, SaveManager.SAVE)
	var readback := Simulation.new()
	if not _check(disk.last_wall_time == _wall + 92 and disk.tick == _base_tick + 2760
			and disk.planet.completed_tick == _base_tick + 2700 and _digest() == _digest(SaveManager.BACKUP)
			and readback.restore(disk).ok and readback.query({"kind": "planet_archive"}) == _record,
			"成功帧主备一致，保存实际达标步而非结算结束步，独立读盘可还原全部档案"):
		return false
	first.archive.clear()
	var same := _continue_at(92, 0)
	if not _check(not same.is_empty() and same.archive.is_empty() and _archive_ok(),
			"清空回执不改档案，同秒重开不写盘、不发第二份"):
		return false
	var next := _continue_at(93, 1)
	return _check(not next.is_empty() and next.archive.is_empty() and _archive_ok()
		and _endings(sim.advance_to(sim.state.tick + 30)).is_empty(), "再补一秒并恢复在线，仍不重发首通事件")


func _trade_after_reopen() -> bool:
	var wallet := sim.state.industry.coins
	if not _check(_move(1) and _command("harvest_fiber", _species("fiber_grass", 3)).ok
			and _command("refine_fiber", {"batches": 1}).ok and _buy_material("metal", 1)
			and _command("manufacture", SAMPLE).ok and sim.state.industry.products.size() == 1,
			"首通后回首区，收三留六，精制、购入金属、制造外壳"):
		return false
	var key: String = sim.state.industry.products.keys()[0]
	var sale := _command("trade", {"action": "sell", "id": key})
	var cash := sim.state.industry.coins
	print("NATURAL TRADE ", key, " paid=", sale.data.get("price"), " cash=", cash)
	if not _check(key.begins_with("casing/") and sale.ok and cash == wallet - 10 + sale.data.price
			and cash >= wallet and sim.state.industry.products.is_empty() and _endings(sale.events).is_empty()
			and _planet().complete and _archive_ok() and SaveManager.save(sim), "真实成交覆盖金属成本，达标与首份档案不变"):
		return false
	var last := _continue_at(93, 0)
	return _check(not last.is_empty() and last.archive.is_empty() and sim.state.level_id == 1
		and sim.state.industry.coins == cash and sim.state.industry.products.is_empty() and _planet().complete
		and _archive_ok() and sim.snapshot().journal.first_mask == _first_mask,
		"交易后再重开，余额、首通时间和当时的成就截面保留，无新回执")
