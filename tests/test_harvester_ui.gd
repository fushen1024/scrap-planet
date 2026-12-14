extends "res://tests/test_ecology_ui.gd"

## 真实采集、造件、售料、买苗和生长。仅用独立测试目录调时与阻塞临时文件。
func _picture(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	var filename := "res://dist/harvester-ui-" + key + "-" + str(DisplayServer.window_get_size().x) + ".png"
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _farm() -> Dictionary:
	return panel.data.ecology.harvesters


func _advance(steps: int) -> Array:
	var events := sim.advance_to(sim.state.tick + steps)
	game._dispatch_events(events)
	game._refresh_workshop()
	await _frame()
	return events


func _fail_commit() -> bool:
	var staging := SaveManager.path(SaveManager.TEMP)
	if not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(staging) != OK:
		return false
	var before := sim.snapshot()
	await _tap(250, 135, true)
	DirAccess.remove_absolute(staging)
	return panel.notice.contains("保存失败") and before == sim.snapshot()


func _merchant() -> void:
	await _tap(254, 167)
	await _tap(222, 46)
	await _tap(155, 167)
	await _picture("growers" if panel.data.coins > 0 else "empty")
	await _tap(50, 136)


func _fiber() -> void:
	await _tap(35, 135)
	await _tap(152, 135)


func _prepare() -> bool:
	await _shop()
	await _merchant()
	var before := sim.snapshot()
	await _tap(250, 135, true)
	_check(panel.harvester.active and panel.harvester.pending.is_empty() and not _farm().blueprint
		and sim.snapshot() == before and panel.data.harvester_offer.price == 50,
		"园艺商会正式采购入口，开局缺币不可买")
	await _tap(42, 167)
	_check(panel.merchant.active and panel.merchant.mode == "buy" and not panel.harvester.active,
		"退出图纸页保留原供货页")
	await _tap(284, 16)
	if not _run_region(false, true):
		return false
	await _shop()
	await _tap(62, 16)
	await _tap(190, 135)
	for i in 3:
		for x in [51, 154]:
			await _tap(x, 45)
			await _tap(240, 134)
	_check(panel.data.used == 3 and panel.data.products.keys().all(func(k): return k.begins_with("precision_rotor/")),
		"工业配方把真实合金坯进一步制成三件精密转子")
	for id in ["metal", "organic", "plastic"]:
		var n := sim.state.material_count(id)
		if n > 0 and not sim.submit({"type": "trade", "payload": {"action": "sell", "id": id, "quantity": n}}).ok:
			return false
	game._refresh_workshop()
	_check(panel.data.coins >= 112 and panel.data.used == 3, "只有卖出采集所得换币，保留转子供安装")
	await _tap(109, 16)
	return panel.data.coins >= 112


func _plan() -> bool:
	await _merchant()
	var before := sim.snapshot()
	await _tap(250, 135, true)
	_check(panel.harvester.pending == panel.data.harvester_offer.quote and not panel.harvester.pending.is_empty()
		and before == sim.snapshot(), "双指预览只锁定当班真实报价")
	await _picture("quote")
	await _tap(53, 135)
	_check(panel.harvester.pending.is_empty() and before == sim.snapshot(), "取消图纸交易不扣费")
	await _tap(250, 135)
	await _advance(1800)
	_check(panel.harvester.pending.is_empty() and panel.notice.contains("变化") and not _farm().blueprint,
		"换班后核对过期，未暗中换价")
	await _tap(250, 135)
	_check(await _fail_commit() and not _farm().blueprint, "图纸写盘失败保留星际币，不假报到账")
	var money: int = panel.data.coins
	await _tap(250, 135)
	await _tap(250, 135, true)
	_check(_farm().blueprint and panel.harvester.active and panel.data.coins == money - 50
		and panel.data.harvester_offer.owned and panel.data.harvester_offer.quote.is_empty(),
		"重试只扣 50 币一次，当前页进入装配")
	before = sim.snapshot()
	await _tap(250, 135)
	_check(before == sim.snapshot() and panel.harvester.pending.is_empty(), "生态尚未恢复，持图和持件仍不能偷装")
	await _picture("waiting")
	await _tap(109, 16)
	await _tap(42, 167)
	return _farm().blueprint


func _meadow() -> bool:
	for i in 3:
		await _tap(55 + i * 98, 61)
		for j in [0, 2, 1][i]:
			await _tap(74, 105)
		await _tap(144, 105)
		await _tap(248, 105)
	await _advance(30 * 240)
	await _tap(35, 135)
	await _picture("fiber")
	await _tap(152, 135)
	_check(panel.harvester.active and _count(0) == 9 and _count(1) >= 4 and _count(2) == 4
		and not _farm().quotes.is_empty(), "河岸实种恢复，从纤维页进入真实装配")
	return panel.harvester.active and not _farm().quotes.is_empty()


func _install() -> bool:
	var keys: Array = _farm().quotes.keys()
	keys.sort()
	var part: String = keys.back()
	var grade := int(part.get_slice("/", 1))
	var button := 38 + 59 * grade
	var before := sim.snapshot()
	await _tap(button, 98)
	await _picture("choose")
	await _tap(250, 135, true)
	_check(panel.harvester.pending == _farm().quotes[part] and panel.harvester.grade == grade
		and before == sim.snapshot(), "选用未预留的精确品质，安装核对不扣件")
	await _picture("install")
	await _tap(53, 135)
	_check(before == sim.snapshot() and panel.harvester.pending.is_empty(), "取消装配不扣件")
	await _tap(250, 135)
	await _tap(284, 16)
	_check(not panel.harvester.active and panel.harvester.pending.is_empty() and before == sim.snapshot(),
		"关闭工坊彻底清除安装确认")
	await _shop()
	await _tap(42, 167)
	await _fiber()
	await _tap(button, 98)
	await _tap(250, 135)
	_check(await _fail_commit() and _farm().installed.is_empty(), "装配写盘失败不能吞掉精密转子")
	var expected: Dictionary = panel.data.products.duplicate()
	expected[part] -= 1
	if expected[part] == 0:
		expected.erase(part)
	var balance: int = panel.data.coins
	await _tap(button, 98)
	await _tap(250, 135)
	await _tap(250, 135, true)
	var row: Dictionary = _farm().installed
	_check(row.get("grade") == grade and row.rotor == part and panel.data.products == expected
		and panel.data.coins == balance and not row.enabled and row.keep == 6 and row.quota == -1,
		"实装只扣选中档一件，不另收费，默认关闭")
	if row.is_empty():
		return false
	var visible := sim.query().get("harvester", {}) as Dictionary
	_check(visible.get("site") == row.site and visible.get("grade") == grade,
		"装配后世界视图锚点与机组对应，不把附属机画在处理场")
	await _picture("installed")
	await _advance(2000)
	_check(panel.data.ecology.plant_fiber == 0, "手动开机前等待不会自动采纤")
	return true


func _power() -> void:
	await _tap(25, 16)
	await _tap(254, 167)
	await _tap(252, 45)
	await _tap(109, 16)
	await _tap(42, 167)
	await _fiber()


func _return_report() -> void:
	await _shop()
	await _tap(42, 167)
	await _fiber()
	await _tap(188, 105)
	await _tap(267, 105)
	await _tap(250, 135)
	_check(_farm().installed.quota == -1 and _farm().installed.enabled, "配额选新一轮后才可重新开启")
	var held: int = panel.data.ecology.plant_fiber
	await _tap(284, 16)
	game._open_slots()
	var menu := game._slots
	if not SaveManager.set_test_time(1700000120):
		_check(false, "独立时钟")
		return
	game._press(menu.slot_rect(1).get_center(), 2)
	await _frame()
	for i in 2000:
		if menu.offline.phase != &"running":
			break
		game._process(1.0 / 60.0)
		if i % 20 == 19:
			await _frame()
	await _frame()
	var report: Dictionary = menu.offline.report
	var amount: int = report.get("harvested", 0)
	_check(menu.offline.phase == &"done" and amount > 0 and report.material_delta.get("plant_fiber") == amount
		and game.sim.state.material_count("plant_fiber") == held + amount and report.coin_delta == 0,
		"正式继续的自动采纤实数与库存增量一致，未虚构售卖或制造")
	await _picture("report")
	game._press(menu.offline_next_rect().get_center(), 3)
	await _frame()
	_check(menu.offline.page == 1 and menu.offline.rows.size() == 1 and menu.offline.rows[0].name == "植物纤维",
		"库存明细只记净变动，不重复计入收获总量")
	await _picture("net")


func _run_machine() -> void:
	var ui = panel.harvester
	var before := sim.snapshot()
	for i in 6:
		await _tap(106, 105)
	await _tap(188, 105)
	await _tap(267, 105)
	_check(ui.enabled and ui.quota == 3 and ui.keep == 11 and before == sim.snapshot(),
		"保留上限十一、限采三份、开关均须显式应用")
	await _picture("draft")
	await _tap(53, 135)
	_check(not ui.enabled and ui.keep == 6 and ui.quota == -1, "撤销表单恢复实机设置")
	await _tap(27, 105)
	await _tap(106, 105)
	await _tap(188, 105)
	await _tap(267, 105)
	_check(await _fail_commit() and not _farm().installed.enabled, "开机保存失败恢复旧设置")
	await _tap(250, 135, true)
	_check(_farm().installed.enabled and _farm().installed.keep == 7 and _farm().installed.quota == 3,
		"手动应用开关、保护线七株与三份配额")
	await _advance(1)
	var row: Dictionary = _farm().installed
	_check(panel.data.power.harvester_lines == 1 and row.remaining < row.period_ticks,
		"开机后读取真实电网与剩余工时")
	await _picture("powered")
	var remaining: int = row.remaining
	await _power()
	await _advance(20)
	_check(panel.data.power.efficiency == 0 and _farm().installed.remaining == remaining
		and ui.state_label(_farm().installed, panel.data.power).contains("停电"),
		"全局停电如实提示且不扣工时")
	await _picture("blackout")
	await _power()
	var memo: String = panel.notice
	var events: Array = await _advance(remaining)
	var seen := events.filter(func(e): return e.type == &"fiber_harvested" and e.payload.get("automatic", false))
	_check(seen.size() == 1 and _farm().installed.quota == 2 and panel.data.ecology.plant_fiber == 1
		and panel.notice == memo and game._save_timer > 0, "自动采纤有真实回执并计划保存，不覆盖手动通知")
	await _picture("gathered")
	await _tap(267, 105)
	await _tap(250, 135)
	_check(not _farm().installed.enabled and _farm().installed.quota == 2, "关闭不重置未用完的两份配额")
	await _tap(267, 105)
	await _tap(250, 135)
	await _advance(2 * row.period_ticks + 2)
	_check(_farm().installed.quota == 0 and panel.data.ecology.plant_fiber == 3 and _count(0) >= 7,
		"达到配额即停，只采纤维草，保留底线")
	await _picture("done")
	await _tap(267, 105)
	_check(not ui.enabled and ui.quota == 0 and not _farm().installed.enabled,
		"零配额不能打开无效开关，必须先选新配额")
	await _tap(284, 16)
	var at_site := _walk(row.site, 0.6)
	_check(at_site, "按摇杆移动到真实附属点")
	if at_site:
		_step(Vector2.ZERO)
		game._update_camera(true)
		await _frame()
		await _picture("world")


func _flow() -> void:
	var initial := SaveManager.start_slot(1, "new", ConfigLoader.DEFAULT_WORLD_SEED)
	if not initial.ok:
		_check(false, "新建隔离测试世界")
		return
	game._start_session(initial.simulation)
	sim = game.sim
	panel = game._workshop
	await _frame()
	var exists: bool = panel.get("harvester") != null
	_check(exists, "有可触控的园艺图纸与河岸采收机面板")
	if not exists or not await _prepare() or not await _plan() or not await _meadow() or not await _install():
		return
	await _run_machine()
	await _return_report()
