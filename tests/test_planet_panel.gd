extends "res://tests/test_ecology_ui.gd"

const AtlasDriver := preload("res://tests/world42_atlas_driver.gd")

## 正常摇杆采集、制造和治理。仅在测试目录阻塞暂存文件以验证失败未收费。
func _picture(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	var filename := "res://dist/planet-panel-" + key + "-" + str(DisplayServer.window_get_size().x) + ".png"
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _map() -> void:
	game._hud.refresh(sim.query())
	game._open_region_select()
	await _frame()
	await AtlasDriver.action(game._hud, &"planet")
	await _frame()


func _make_filter() -> void:
	await _shop()
	await _tap(62, 16)
	await _tap(148, 77)
	await _tap(148, 106)
	await _tap(148, 106)
	_check(panel.data.preview.get("product") == "filter", "塑料一份、有机两份可制造净化滤芯")
	for i in 3:
		await _tap(240, 134, true)
	await _tap(284, 16)


func _live() -> void:
	game._open_region_select()
	await _frame()
	var rect: Rect2 = game._hud.planet_rect()
	_check(rect.has_area() and not rect.intersects(game._hud._atlas.button(&"menu"))
			and not rect.intersects(game._hud.region_rect(0)), "星球入口不与选项或地图标记重叠")
	await _picture("map")
	await AtlasDriver.action(game._hud, &"planet")
	await _frame()
	var state: Dictionary = sim.query({"kind": "planet"})
	_check(panel.planet.active and panel.planet.mode == "live" and not game._hud.is_region_open()
		and panel.planet.live == state and state.area == 84992 and state.regions.size() == 21,
		"地图进入实时页，按陆地和西水共 21 地面积统计")
	await _picture("live")
	await _tap(155, 167)
	_check(panel.planet.mode == "live" and panel.planet.record.is_empty(), "新档不开放首达档案")
	await _tap(21, 104)
	_check(panel.planet.focus == "west_water", "可单独核对未清西水")
	await _tap(291, 104)
	_check(panel.planet.focus == "region_1", "返回本地详情")
	await _tap(53, 167)
	var before := sim.snapshot()
	await _tap(254, 135)
	_check(panel.planet.mode == "filter" and panel.planet.pending.is_empty() and before == sim.snapshot(),
		"无工业来源时不能提前装滤芯")
	await _picture("clean")
	await _tap(257, 167)
	_check(not panel.visible and not panel.planet.active, "继续游戏关闭面板")
	var after_play := sim.snapshot()
	var disk := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	game._on_sim_event({"type": "level_gate_reached", "payload": {"final": true}})
	_check(not game._hud.is_region_open() and not panel.visible and not panel.planet.first
		and panel.planet.record.is_empty() and after_play == sim.snapshot()
		and FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) == disk,
		"退役的末闸回执不会弹图、写档或宣告星球恢复")
	game._on_sim_event({"type": "planet_restored", "tick": sim.state.tick, "payload": {"world_seed": sim.state.world_seed}})
	_check(not panel.visible and panel.planet.record.is_empty(), "伪造恢复事件不能打开档案")


func _install() -> void:
	await _shop()
	await _tap(42, 167)
	await _picture("industrial")
	await _tap(266, 167)
	var info: Dictionary = panel.data.ecology.remediation
	var choices: Array = info.quotes.keys()
	choices.sort()
	_check(panel.planet.mode == "filter" and info.industrial_load == 1 and not info.installed
		and choices.size() > 0, "工业地从生态园直达本区治理，列真实可用档位")
	if choices.is_empty():
		return
	var current: String = choices.back()
	var grade := int(current.get_slice("/", 1))
	var key := 38 + 59 * grade
	var before := sim.snapshot()
	await _tap(key, 98)
	await _picture("choose")
	await _tap(254, 135, true)
	_check(panel.planet.pending == info.quotes[current] and panel.planet.grade == grade and sim.snapshot() == before,
		"双指核对只锁定亲选品质，未确认不扣件")
	await _picture("review")
	await _tap(53, 167)
	_check(panel.planet.pending.is_empty() and panel.planet.mode == "filter" and sim.snapshot() == before,
		"取消核对恢复选择，不收费")
	await _tap(254, 135)
	await _tap(257, 167)
	_check(not panel.visible and panel.planet.pending.is_empty() and sim.snapshot() == before,
		"关闭清除报价，不收费")
	await _map()
	await _tap(53, 167)
	await _tap(key, 98)
	await _tap(254, 135)
	_check(SaveManager.load_into(sim), "通过真实档案重读同一位置")
	game._refresh_workshop()
	await _frame()
	_check(panel.planet.pending.is_empty() and panel.notice.contains("变化"), "同档重启时旧报价失效")
	await _tap(key, 98)
	await _tap(254, 135)
	before = sim.snapshot()
	var staging := SaveManager.path(SaveManager.TEMP)
	var blocked := SaveManager.is_test_directory() and DirAccess.make_dir_absolute(staging) == OK
	if blocked:
		await _tap(254, 135, true)
		DirAccess.remove_absolute(staging)
	_check(blocked and panel.notice.contains("保存失败") and panel.planet.pending.is_empty()
		and before == sim.snapshot() and panel.planet.record.is_empty(), "保存失败退回滤芯，不生成治理状态或档案")
	await _tap(key, 98)
	await _tap(254, 135)
	var held: Dictionary = panel.data.products.duplicate(true)
	var coins: int = panel.data.coins
	held[current] -= 1
	if held[current] == 0:
		held.erase(current)
	await _tap(254, 135, true)
	info = panel.data.ecology.remediation
	_check(panel.data.products == held and panel.data.coins == coins and info.installed and info.filter == current
		and info.industrial_load == 0 and panel.planet.pending.is_empty(), "仅消耗所选品质一个，不另扣币，治理实际生效")
	_check(panel.planet.live.regions.region_3.complete and not panel.planet.live.complete
		and panel.planet.live.display_basis_points > 0 and panel.planet.record.is_empty(),
		"单区清空且治理后真实星球分数上升，不提前宣告通关")
	await _picture("installed")
	before = sim.snapshot()
	await _tap(254, 135, true)
	_check(before == sim.snapshot(), "已装不重复收费")
	await _tap(53, 167)
	await _picture("weighted")
	await _tap(257, 167)
	var loaded := Simulation.new()
	_check(SaveManager.load_into(loaded) and loaded.snapshot() == sim.snapshot(), "已治理与成品余量经正式存档重开一致")
	await _shop()
	await _tap(42, 167)
	await _picture("maintained")


## 下列边界使用预置的临界档，不计作普通玩家从开局的生产或旅行记录。
func _fixture(kind: String) -> bool:
	SaveManager.use_test_directory()
	var source := preload("res://tests/test_planet_integration.gd").near_end(kind)
	if source == null:
		return false
	if kind == "growth":
		source.advance_to(2699)
	if not SaveManager.save(source):
		return false
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok:
		return false
	game._start_session(opened.simulation)
	sim = game.sim
	panel = game._workshop
	await _frame()
	return true


func _ending_filter() -> void:
	if not await _fixture("filter"):
		_check(false, "激活治理临界测试档")
		return
	await _map()
	_check(panel.planet.live.remaining == 0 and not panel.planet.live.complete
		and panel.planet.live.display_basis_points < 10000 and panel.planet.record.is_empty(),
		"临界夹具 · 原废品全清但工业未治理，不能到 100%")
	await _tap(53, 167)
	await _tap(254, 135)
	var before := sim.snapshot()
	var dir := DirAccess.open(SaveManager.directory)
	if dir.make_dir(SaveManager.TEMP) != OK:
		_check(false, "阻断临界写入")
		return
	await _tap(254, 135)
	_check(panel.planet.mode == "filter" and not panel.planet.first and panel.planet.record.is_empty()
		and panel.notice.contains("保存失败") and before == sim.snapshot(), "临界夹具 · 首达写入失败完全回退，无档案无扣件")
	dir.remove(SaveManager.TEMP)
	await _tap(254, 135)
	await _tap(254, 135, true)
	var archive := sim.query({"kind": "planet_archive"})
	_check(not archive.is_empty() and panel.planet.mode == "archive" and panel.planet.first
		and panel.planet.record == archive and SaveManager._read(1, SaveManager.SAVE).planet.archive.tick == archive.tick,
		"临界夹具 · 重新确认后写盘首达，仅弹一次")
	await _picture("first")
	await _tap(257, 167)
	game._process(0.05)
	_check(sim.state.tick > 0 and not panel.visible, "临界夹具 · 继续游戏后仍可推进")
	var home := await _select_place(1, true)
	if home:
		game._on_industry_command({"type": "power_install", "payload": {"world_seed": sim.state.world_seed,
			"level_id": 1, "kind": "biomass"}})
	await _map()
	_check(home and not panel.planet.live.complete and panel.planet.live.display_basis_points < 10000
		and panel.planet.record == archive, "临界夹具 · 从地图回已访首区，新机组令实时分回落，首次档案不变")
	await _picture("regression")
	await _tap(155, 167)
	_check(not panel.planet.first and panel.planet.mode == "archive" and panel.planet.record == archive,
		"临界夹具 · 历史档案只读回看，不重颁")
	await _picture("history")
	await _tap(257, 167)
	game._open_slots()
	game._press(game._slots.slot_rect(1).get_center(), 1)
	await _frame()
	sim = game.sim
	panel = game._workshop
	_check(not game._slots.visible and not panel.visible and not panel.planet.first, "临界夹具 · 重开旧档不自动再弹")
	await _map()
	await _tap(155, 167)
	_check(not panel.planet.first and panel.planet.record == archive and not panel.planet.live.complete,
		"临界夹具 · 重开后档案可查，仍与实时状态区分")
	await _tap(257, 167)


func _ending_growth() -> void:
	if not await _fixture("growth"):
		_check(false, "激活生长临界测试档")
		return
	var dir := DirAccess.open(SaveManager.directory)
	if dir.make_dir(SaveManager.TEMP) != OK:
		_check(false, "阻断自然首达写入")
		return
	game._process(1.0 / 30)
	_check(sim.state.tick == 2700 and not panel.visible and game._restored_archive.is_empty()
		and not game._pending_ending.is_empty(), "临界夹具 · 自然首达尚未写盘不得弹出")
	dir.remove(SaveManager.TEMP)
	game._open_slots()
	await _frame()
	_check(not game._slots.visible and panel.visible and panel.planet.first and panel.planet.mode == "archive"
		and panel.planet.record.get("tick") == 2700, "临界夹具 · 存档重试成功先展示首次档案，不能被选档吞掉")


func _ending_offline() -> void:
	if not await _fixture("growth"):
		_check(false, "激活离线临界测试档")
		return
	game._open_slots()
	var menu := game._slots
	SaveManager.set_test_time(1700000001)
	game._press(menu.slot_rect(1).get_center(), 1)
	await _frame()
	for i in 200:
		if menu.offline.phase != &"running":
			break
		game._process(1.0 / 60.0)
	await _frame()
	sim = game.sim
	panel = game._workshop
	_check(menu.visible and menu.offline.phase == &"done" and not panel.visible and not panel.planet.first
		and sim.query({"kind": "planet_archive"}).get("tick") == 2700,
		"临界夹具 · 离线入账优先展示结算，不与档案叠加")
	game._press(menu.offline_accept_rect().get_center(), 1)
	await _frame()
	_check(not menu.visible and panel.visible and panel.planet.mode == "archive" and panel.planet.first
		and panel.planet.record.get("tick") == 2700, "临界夹具 · 确认离线报告后才打开落盘的首次档案")
	await _tap(257, 167)


## 地图触点只选择引路或已访快移；所选按钮必须已绘制并且状态可用。
func _select_place(target: int, travel: bool) -> bool:
	var hud := game._hud
	hud.refresh(sim.query())
	game._open_region_select()
	if not await AtlasDriver.place(hud, target) or hud._atlas._can_travel() != travel:
		return false
	if not await AtlasDriver.action(hud, &"travel" if travel else &"guide"):
		return false
	await _frame()
	return not hud.is_region_open() and (sim.state.level_id == target if travel else not game._world_view.navigation.is_empty())


## 本回归的旧地图同样必须沿自然接边首次驶入；不制造到访或领取资格。
func _drive_for_cleanup(target: int) -> bool:
	if not await _select_place(target, false):
		return false
	var outward := Vector2.ZERO
	for road in sim.state.water.roads:
		if road.target == target:
			outward = Vector2(road.dir)
	if outward.is_zero_approx():
		return false
	for point: Vector2 in game._world_view.navigation.duplicate():
		for tick in 100:
			var delta := point - Vector2(sim.state.robot.pos)
			if delta.length() < 0.075:
				break
			if tick == 99 or not sim.submit({"type": &"set_move_input",
					"payload": {"direction": (delta * 4.0).limit_length()}}).ok:
				return false
			game._dispatch_events(sim.advance_to(sim.state.tick + 1))
	if not sim.submit({"type": &"set_move_input", "payload": {"direction": outward}}).ok:
		return false
	for tick in 30:
		game._dispatch_events(sim.advance_to(sim.state.tick + 1))
		if sim.state.level_id == target:
			# 水陆权威通行允许接边格，但旧测试的干地 AStar 不认识边缘借位；实走进内一格再清理。
			for inner in 20:
				if not sim.map.is_cell_blocked(Vector2i(sim.state.robot.pos.floor())):
					break
				game._dispatch_events(sim.advance_to(sim.state.tick + 1))
			sim.reset_move_input()
			last_dir = Vector2.ZERO
			game._update_camera(true)
			return sim.query({"kind": &"visited"}).has(target) and not panel.planet.first
	sim.reset_move_input()
	return false


func _flow() -> void:
	var supported: bool = panel.get("planet") != null and game._hud.has_method("planet_rect")
	_check(supported, "地图和工坊提供星球恢复面板")
	if not supported:
		return
	await _live()
	for id in range(1, 4):
		if (id > 1 and not await _drive_for_cleanup(id)) or sim.state.level_id != id or not _run_region(false, true):
			_check(false, "实际驾驶首访并清理 %02d 区" % id)
			return
	await _make_filter()
	await _install()
	await _ending_filter()
	await _ending_growth()
	await _ending_offline()
