extends "res://tests/test_renewable_industry.gd"

## 06.1–06.3、10.1：首次进区用正常摇杆跨缝，回访只用已访权限；不注资、改坐标、废品或解锁。
## 主线安装与通关/回顾走正式触控；另从三个真实中途快照验证独立的未达标状态。
## 以模拟步加速，非真机实耗时间；只将故意损坏的副本传给拒绝测试。
const PRICES := {"meadow": 136, "dry": 158, "forest": 260, "marsh": 184, "coast": 192, "west_water": 256}
const ZONES := [3, 13, 14, 15, 16]
const BUTTERFLY := "meadow_butterfly"
const SAMPLE_END := {"amounts": [0, 1, 2]}
# 真实共享接边改变拾取/增益时机。这次原生陆水路径实得 1089/790/773 再按原价全卖。
const OLD_ROAD_SALE := 1089 * 3 + 790 * 2 + 773 * 2
var game: GameRoot
var _wet_limit := {}
var _record := {}


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_main")


func _main() -> void:
	var ok := await _restore_planet()
	_check(ok, "原生废品耗尽、真实生态和治理达标后仍能经营")
	if is_instance_valid(game):
		game.free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == 32 else 1)


func _planet() -> Dictionary:
	return sim.query({"kind": "planet"})


func _local() -> Dictionary:
	return sim.query({"kind": "remediation"})


func _command(kind: String, payload: Dictionary) -> Dictionary:
	var r := super(kind, payload)
	if r.ok and kind == "collect_output" and payload.get("facility_id") == Water.WET \
			and sim.state.water.taken.size() == 22 and sim.state.cargo.is_empty() and _wet_limit.is_empty():
		_wet_limit = sim.snapshot()
	return r


func _move(id: int) -> bool:
	if not sim.state.visited.has(id):
		return false
	return sim.state.level_id == id or (_command("fast_travel", {"id": id}).ok and sim.state.level_id == id)


func _filters() -> int:
	var total := 0
	var products := sim.state.industry.products
	for key in products:
		if key.begins_with("filter/"):
			total += int(products[key])
	return total


func _buy_material(id: String, n: int) -> bool:
	return _command("trade", {"action": "buy", "id": id, "quantity": n}).ok


func _make_filters(n: int) -> bool:
	var w := sim.state
	var start := w.industry.coins
	if _filters() != 0 or not w.materials.is_empty() or not _buy_material("plastic", n) or not _buy_material("organic", n * 2):
		return false
	for i in n:
		if not _command("manufacture", SAMPLE_END).ok or _filters() != i + 1:
			return false
	print("PLANET FILTERS ", n, " ", w.industry.products, " wallet=", start, " to ", w.industry.coins)
	return w.materials.values().all(func(value): return value == 0) and start - w.industry.coins == n * 25


func _unfinished(view: Dictionary) -> bool:
	return view.get("area") == 84992 and view.get("total") == 1335 and view.regions.size() == 21 \
			and not view.complete and view.display_basis_points < 10000 and view.completed_tick == -1 and view.archive.is_empty()


func _plant_region(west := false, short_id := "") -> bool:
	var w := sim.state
	var view := sim.query({"kind": "ecology"})
	var e: Dictionary = view.west_water if west else view
	if not e.supported or e.quality < 9000 or not PRICES.has(e.profile) or not e.stock.is_empty():
		print("不可引种 ", w.level_id, " ", e.profile, " ", e.quality)
		return false
	var before := w.industry.coins
	for row in e.rows:
		var n: int = 6 if row == e.rows[0] else 4
		if row.species == short_id:
			n -= 1
		var request := {"world_seed": w.world_seed, "level_id": w.level_id, "species": row.species, "quantity": n}
		if west:
			request.zone = "west_water"
		if not _command("buy_specimen", request).ok or not _command("introduce_species", request).ok:
			print("投放失败 ", w.level_id, " ", row.species, " n=", n)
			return false
	view = sim.query({"kind": "ecology"})
	e = view.west_water if west else view
	for row in e.rows:
		var missing := int(row.species == short_id)
		if row.quantity != row.goal - missing or row.stock != 0:
			return false
	return e.stock.is_empty() and before - w.industry.coins == PRICES[e.profile] - _discount(short_id)


func _discount(short_id: String) -> int:
	return 12 if short_id == BUTTERFLY else (8 if short_id == "fiber_grass" else 0)


func _cultivate(short_id := "") -> bool:
	var before := sim.state.industry.coins
	for i in range(1, 21):
		if not _move(i):
			return false
		if i in ZONES:
			continue
		if not _plant_region(false, short_id if i == 20 else ""):
			return false
		if i == 1 and not _plant_region(true):
			return false
	var eco: Dictionary = sim.snapshot().ecology
	print("PLANET CULTIVATE plots=", eco.plots.size(), " species_short=", short_id,
			" debit=", before - sim.state.industry.coins, " cash=", sim.state.industry.coins)
	return eco.plots.size() == 16 and before - sim.state.industry.coins == 3088 - _discount(short_id)


func _sole_failure(view: Dictionary, key: String) -> bool:
	if not _unfinished(view) or not view.regions.has(key):
		return false
	for id in view.regions:
		var row: Dictionary = view.regions[id]
		if not row.visited or row.complete != (id != key):
			print("意外未达标 ", id, " ", row)
			return false
	return true


func _install_command() -> bool:
	var local := _local()
	var old := _filters()
	if local.get("quotes", {}).is_empty() or local.installed or local.industrial_load != 1:
		print("无真实治理报价 ", sim.state.level_id, " ", local)
		return false
	var ticket: Dictionary = local.quotes.values()[0]
	var result := _command("install_filter", ticket)
	return result.ok and result.events.size() == 1 and result.events[0].type == &"filter_installed" \
			and _filters() == old - 1 and _local().installed and _local().industrial_load == 0


func _last_waste_branch() -> bool:
	if not sim.restore(_wet_limit).ok:
		return false
	for id in IndustryRules.MATERIALS:
		while sim.state.material_count(id) > 0:
			var qty := mini(999, sim.state.material_count(id))
			if not _command("trade", {"action": "sell", "id": id, "quantity": qty}).ok:
				return false
	if not _make_filters(5) or not _cultivate():
		return false
	for id in ZONES:
		if not _move(id) or not _install_command():
			return false
	var view := _planet()
	print("PLANET NEAR waste ", view.get("display_basis_points"), " ", view.get("regions", {}).get("west_water"))
	return _sole_failure(view, "west_water") and view.display_basis_points == 9984 \
			and view.remaining == 1 and view.regions.west_water.remaining == 1 \
			and view.regions.west_water.quality >= 9000 and view.regions.west_water.populations == view.regions.west_water.goals


func _plant_branch(actual: Dictionary) -> bool:
	if not sim.restore(actual).ok or not _cultivate("fiber_grass"):
		return false
	for id in ZONES:
		if not _move(id) or not _install_command():
			return false
	var view := _planet()
	print("PLANET NEAR plant ", view.get("display_basis_points"), " ", view.get("regions", {}).get("region_20"))
	return _sole_failure(view, "region_20") and view.remaining == 0 and view.display_basis_points == 9919 \
			and view.regions.region_20.populations == {"fiber_grass": 5, "starflower": 4, "meadow_butterfly": 4} \
			and view.regions.region_20.goals.fiber_grass == 6


func _load_branch(actual: Dictionary) -> bool:
	if not sim.restore(actual).ok or sim.state.level_id != 20:
		return false
	var add := {"world_seed": sim.state.world_seed, "level_id": 20, "species": BUTTERFLY, "quantity": 1}
	if not _command("buy_specimen", add).ok or not _command("introduce_species", add).ok:
		return false
	var view := _planet()
	print("PLANET NEAR load ", view.get("display_basis_points"), " ", view.get("regions", {}).get("region_16"))
	return _sole_failure(view, "region_16") and view.display_basis_points == 9518 and view.remaining == 0 and view.regions.region_16.industrial_load == 1


func _reject_version_or_zone() -> bool:
	var original := sim.snapshot()
	var bad := original.duplicate(true)
	bad.schema_version = SaveManager.Migration.SWEEPER_SCHEMA + 1
	var denied := sim.restore(bad)
	if denied.ok or not denied.events.is_empty() or sim.snapshot() != original:
		return false
	bad = original.duplicate(true)
	bad.ecology.plots["20"].region = "region_1"
	denied = sim.restore(bad)
	return not denied.ok and denied.events.is_empty() and original == sim.snapshot()


func _frame() -> void:
	await process_frame
	await process_frame


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _frame()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/planet-journey-" + label + ".png")


func _tap_screen(point: Vector2, finger := 1) -> void:
	var event := InputEventScreenTouch.new()
	event.index = finger
	event.position = point
	event.pressed = true
	game._input(event)
	event.pressed = false
	game._input(event)


func _boot(save_first := true) -> bool:
	if save_first and not SaveManager.save(sim):
		return false
	var seen := sim.state.tick
	var level := sim.state.level_id
	if is_instance_valid(game):
		game.free()
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	await _frame()
	_tap_screen(game._slots.get_transform() * game._slots.slot_rect(1).get_center())
	game._audio_enabled = false
	game._vibration_enabled = false
	await _frame()
	if game._slots.visible or game._workshop.visible or SaveManager.recovered or SaveManager.active_slot != 1:
		print("重开首档失败 ", game._slots.visible, " ", SaveManager.slots()[0])
		return false
	sim = game.sim
	return sim.state.tick == seen and sim.state.level_id == level


func _panel(x: int, y: int, twice := false) -> void:
	var pos: Vector2 = game._hud.get_transform() * (game._workshop._origin() + Vector2(x, y))
	_tap_screen(pos)
	if twice:
		_tap_screen(pos, 2)
	await _frame()


func _mode(mode: String) -> bool:
	var planet = game._workshop.get("planet")
	return game._workshop.visible and planet != null and planet.active and planet.mode == mode


func _open() -> bool:
	if game._workshop.visible or not game._hud.has_method("planet_rect"):
		return false
	if not game._hud.is_region_open():
		_tap_screen(game._hud.get_transform() * Vector2(game._hud.size.x - 26, 62))
		await _frame()
	if not game._hud.is_region_open():
		return false
	var rect: Rect2 = game._hud.call("planet_rect")
	_tap_screen(game._hud.get_transform() * rect.get_center())
	await _frame()
	return _mode("live")


func _install_ui(id: int) -> bool:
	if not _move(id) or not await _boot():
		print("无法进入治理地块 ", id)
		return false
	var local := _local()
	var before := _filters()
	if local.get("quotes", {}).is_empty() or local.installed or local.industrial_load != 1 or not await _open():
		print("无法打开星球治理 ", id, " ", local)
		return false
	if id == 16:
		await _photo("live-before")
	await _panel(53, 167)
	var panel = game._workshop.get("planet")
	if not _mode("filter"):
		return false
	var key := "filter/%d" % panel.grade
	if not local.quotes.has(key):
		print("未选中可用滤芯 ", key, " ", local.quotes)
		return false
	var products := sim.state.industry.products.duplicate()
	products[key] -= 1
	var old := sim.snapshot()
	await _panel(254, 135, true)
	if not _mode("filter") or _filters() != before or sim.snapshot() != old:
		print("核对阶段误消耗 ", id)
		return false
	if id == 3:
		await _photo("confirm")
		await _panel(53, 167)
		if not _mode("filter") or sim.snapshot() != old:
			return false
		await _panel(254, 135)
	await _panel(254, 135, true)
	var current := _local()
	print("PLANET INSTALLED ", id, " ", key, " sources=", current.sources, " after=", _filters())
	if not current.installed or current.filter != key or current.industrial_load != 0 or _filters() != before - 1:
		return false
	for product in products:
		if products[product] != sim.state.industry.products.get(product, 0):
			return false
	return true


func _archive_ok() -> bool:
	var p := _planet()
	return p.archive == _record and p.completed_tick == _record.tick and not _record.is_empty()


func _live_step() -> bool:
	var tick := sim.state.tick
	for i in 3:
		game._process(1.0 / Simulation.STEPS_PER_SECOND)
		if sim.state.tick > tick:
			return sim.state.tick == tick + 1
	return false


func _present() -> bool:
	var begin := sim.state.tick
	var events := sim.advance_to(begin + 2699)
	var view := _planet()
	print("PLANET NEAR species ", view.get("display_basis_points"), " ", view.get("regions", {}).get("region_20"))
	if not _check(_sole_failure(view, "region_20") and view.remaining == 0 and view.display_basis_points == 9879
			and view.regions.region_20.populations[BUTTERFLY] == 3 and view.regions.region_20.goals[BUTTERFLY] == 4
			and not events.any(func(e): return e.type == &"planet_restored"), "只差一只蝴蝶且只差最后一步，仍不通关"):
		return false
	if not _check(await _boot() and _unfinished(_planet()) and _live_step(), "正常选档，最后一步由主场景推进"):
		return false
	await _frame()
	var now := _planet()
	print("PLANET FIRST ", now.get("completed_tick"), " / ", sim.state.tick, " bp=", now.get("display_basis_points"),
			" panel=", game._workshop.visible)
	if not _check(now.complete and now.display_basis_points == 10000 and now.completed_tick == begin + 2700
			and now.archive.tick == now.completed_tick and now.archive.regions.size() == 21
			and _mode("archive") and game._workshop.get("planet").first,
			"21 块区域全部真实达标时，首次回顾按实际达标步触发"):
		return false
	_record = now.archive.duplicate(true)
	var disk: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE)))
	if not _check(disk.planet.completed_tick == now.completed_tick and disk.planet.archive.tick == now.completed_tick
			and disk.tick == now.completed_tick and disk.planet.archive.regions.size() == 21, "首次展示前已将档案持久化到主档"):
		return false
	await _photo("first-archive")
	if not _check(await _boot(false) and _archive_ok() and _live_step() and not game._workshop.visible,
			"尚未确认就重开，绝不重播首次回顾，进度仍能向前"):
		return false
	if not await _open():
		return false
	await _photo("live-after")
	await _panel(155, 167)
	if not _check(_mode("archive") and not game._workshop.get("planet").first and _archive_ok(),
			"再次进入回顾为玩家主动查看，不覆盖首份档案"):
		return false
	await _photo("archive")
	await _panel(257, 167)
	return not game._workshop.visible and _live_step()


func _restore_planet() -> bool:
	if not _exhaust():
		return false
	if not _check(_wet_limit.get("water", {}).get("taken", []).size() == 22 and sim.state.industry.coins == OLD_ROAD_SALE,
			"确实经过只剩一件水货时刻；实际接边线路全部拆卖得 6393 币"):
		print("水域分支 ", _wet_limit.keys())
		return false
	if not _check(_make_filters(6), "回购 6 塑料、12 有机，正常投入 150 币制造 6 个实物滤芯"):
		return false
	var empty := _planet()
	if not _check(_unfinished(empty) and empty.remaining == 0, "清完 1312+23 件原生废品并不代表生态恢复"):
		print("全星视图 ", empty.keys(), " ", empty.get("total"))
		return false
	var active := sim
	sim = Simulation.new()
	if not _check(_last_waste_branch(), "真实途中分支：地块、负荷、物种都达标，仅余一件水货绝不通关"):
		return false
	sim = Simulation.new()
	if not _check(_plant_branch(active.snapshot()), "真实中途副本：全部净化、其他物种达标，仅少一株纤维草仍不能通关"):
		return false
	sim = active
	if not _check(_cultivate(BUTTERFLY) and sim.state.industry.coins == OLD_ROAD_SALE - 150 - (3088 - 12),
			"主线 15 区和西水付费引种，试验站还差一只蝴蝶"):
		return false
	if not _check(_reject_version_or_zone(), "未来版本和错区植被副本均拒绝，原档、库存与历史完全不动"):
		return false
	if not _move(3):
		return false
	var quote: Dictionary = _local().get("quotes", {}).get("filter/0", {})
	if not _check(not quote.is_empty() and _move(13) and _reject("install_filter", quote) and _filters() == 6,
			"同种子跨区不得复用滤芯报价，未扣库存"):
		return false
	for id in [3, 13, 14, 15]:
		if not _check(await _install_ui(id), "%d 区从地图查看星球、核对并消耗一件所选滤芯" % id):
			return false
	if not _move(20):
		return false
	var state := sim.snapshot()
	sim = Simulation.new()
	if not _check(_load_branch(state), "真实中途副本：所有种群达标，16 区仅余一点负荷也不能触发"):
		return false
	sim = game.sim
	if not _check(await _install_ui(16) and _filters() == 1 and _move(20), "最后一处重工业治理成功，余一件滤芯"):
		return false
	if not await _present():
		return false
	return await _postgame()


func _postgame() -> bool:
	var start := sim.state.industry.coins
	if not _check(_move(1) and _buy_material("metal", 3) and _buy_material("plastic", 2)
			and sim.state.industry.coins == start - 48, "通关后原世界仍可交易，48 币实际购买发电材料"):
		return false
	var request := {"world_seed": sim.state.world_seed, "level_id": 1, "kind": "biomass"}
	var built := _command("power_install", request)
	var live := _planet()
	print("PLANET REGRESS ", live.get("display_basis_points"), " wallet=", sim.state.industry.coins,
			" load=", _local().get("industrial_load"))
	if not _check(built.ok and not live.complete and live.display_basis_points == 9518 and _archive_ok()
			and _local().industrial_load == 1 and live.regions.region_1.industrial_load == 1,
			"真实建设生物质机增加负荷，实时恢复度下降，首次档案不撤销"):
		return false
	if not _check(await _boot() and not _planet().complete and _archive_ok() and await _open(),
			"退化状态重开也不丢失首次档案"):
		return false
	await _photo("regressed")
	await _panel(257, 167)
	if not _check(await _install_ui(1) and _filters() == 0 and _archive_ok() and _planet().complete
			and not _mode("archive"), "最后一枚真实滤芯治理新增负荷，不重播通关"):
		return false
	var events := sim.advance_to(sim.state.tick + 30)
	if not _check(not events.any(func(e): return e.type == &"planet_restored") and _archive_ok()
			and await _boot() and _archive_ok() and _planet().complete and not game._workshop.visible,
			"再次恢复后 30 步和重开都不再触发"):
		return false
	var harvest := _command("harvest_fiber", _species("fiber_grass", 3))
	if not _check(harvest.ok and _command("refine_fiber", {"batches": 1}).ok and _buy_material("metal", 1)
			and _command("manufacture", SAMPLE).ok, "结局后仍能收三留六、精制、购料和制造"):
		return false
	var key: String = sim.state.industry.products.keys()[0]
	var result := _command("trade", {"action": "sell", "id": key})
	print("PLANET CONTINUE ", key, " cash=", sim.state.industry.coins, " archive=", _record.tick)
	return _check(key.begins_with("casing/") and result.ok and sim.state.industry.coins >= start - 48
			and _archive_ok() and _planet().complete and await _boot() and _archive_ok() and _planet().complete,
			"出售价覆盖购料，继续经营并重开不清理原档案")
