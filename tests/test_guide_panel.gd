extends "res://tests/test_ecology_ui.gd"

const AtlasDriver := preload("res://tests/world42_atlas_driver.gd")

## 仅通过正式触控查看教学。演示不能自产出实绩，之后走真实摇杆路线对比。
func _picture(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	var filename := "res://dist/guide-panel-" + key + "-" + str(DisplayServer.window_get_size().x) + ".png"
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _journal() -> Dictionary:
	return sim.query({"kind": "journal"})


func _manual() -> void:
	game._hud.refresh(sim.query())
	game._press(Vector2(game._hud.size.x - 31, 65), 2)
	await _frame()
	await AtlasDriver.action(game._hud, &"planet")
	await _frame()
	if _journal().entries.is_empty():
		await _picture("entry")
	await _tap(261, 13, true)


func _learn() -> void:
	var guide = panel.guide
	_check(_journal().guide_enabled and _journal().entries.is_empty() and not panel.visible
		and game._hud._banner_sub.contains("手册"), "新档只短暂提示手册入口，操作不被接管")
	for i in 20:
		await process_frame
	await _picture("ready")
	var hud := game._hud
	_check(hud.has_method("cargo_hint") and hud.cargo_hint().contains("手册"),
		"教学提示与水域装备提示共用一栏，避免地名叠字")
	hud.set_feedback("临时断电")
	_check(hud.has_method("cargo_hint") and hud.cargo_hint() == "临时断电", "重要反馈优先，不被教学提示盖住")
	hud.set_feedback("")
	game._press(game._joystick.idle_center(), 1)
	_check(game._joystick._active, "未访问手册也能直接操作")
	var before := sim.snapshot()
	await _manual()
	_check(panel.visible and guide.active and guide.page == "tutorial" and guide.step == 0
		and not game._joystick._active and panel.data.journal == _journal(), "地图进星球再进手册，释放在用摇杆")
	await _picture("move")
	await _tap(257, 167, true)
	_check(guide.step == 1, "同帧双指只前进一节")
	await _tap(269, 43)
	_check(guide.step == 1 and before == sim.snapshot(), "重播吸附演示不采集、不产生记录")
	await _picture("collect")
	await _tap(257, 167)
	_check(guide.step == 2, "卸货说明可达")
	await _picture("unload")
	await _tap(155, 167)
	_check(guide.step == 1 and before == sim.snapshot(), "上一步不更改模拟")
	await _tap(53, 167, true)
	_check(guide.page == "abilities" and not _journal().guide_enabled and _journal().entries.is_empty(),
		"中途跳过只关提示，仍可使用能力页")
	await _picture("abilities")
	var loaded := Simulation.new()
	_check(SaveManager.load_into(loaded) and loaded.snapshot() == sim.snapshot(), "提示关闭已保存到本槽")
	await _tap(257, 167)
	var selected := SaveManager.start_slot(1, "continue")
	game._start_session(selected.simulation)
	sim = game.sim
	panel = game._workshop
	await _frame()
	_check(not panel.visible and not game._hud._banner_sub.contains("手册"), "重开关闭提示的档，不再显示教学提示")
	await _manual()
	await _tap(41, 16)
	await _picture("optional")
	await _tap(53, 167)
	_check(panel.guide.page == "tutorial" and panel.guide.step == 0 and _journal().guide_enabled,
		"手册可重新开启，从移动开始")
	var preview := sim.snapshot()
	await _tap(257, 167)
	await _tap(257, 167)
	await _tap(257, 167, true)
	var fourth: bool = panel.guide.page == "tutorial" and panel.guide.step == 3
	_check(fourth and _journal().guide_enabled and sim.snapshot() == preview, "卸货后双指只进入造机课，不提前完成引导")
	if fourth:
		await _sweeper_lesson()
		await _tap(257, 167, true)
	_check(panel.guide.page == "abilities" and not _journal().guide_enabled and _journal().entries.is_empty(),
		"完成四节演示不冒充游戏进度")
	var reopened := SaveManager.start_slot(1, "continue")
	# 只规范化 JSON 对浮点计时尾数的舍入；逻辑步、设置、库存和整份记录仍需一致。
	var expected := sim.snapshot()
	var encoded: Dictionary = JSON.parse_string(JSON.stringify(expected, "", true, true))
	var precise := absf(expected.buff_timer - encoded.buff_timer) <= 1e-12
	expected.buff_timer = encoded.buff_timer
	_check(reopened.ok and precise and reopened.simulation.snapshot() == expected, "完成引导已持久化，重开仍关闭提示")
	if reopened.ok:
		game._start_session(reopened.simulation)
		sim = game.sim
		panel = game._workshop
		await _frame()
		_check(not panel.visible and not game._hud._banner_sub.contains("手册"), "已完成的档不自动打开新增课程")
		await _manual()
		_check(panel.guide.page == "abilities", "完成后手动进手册，默认展示能力图")
	await _tap(271, 16)
	_check(panel.planet.active and not panel.guide.active, "回星球不误触任何治理命令")
	await _tap(257, 167)


func _sweeper_lesson() -> void:
	var guide = panel.guide
	var lesson: Array = guide.LESSONS[3]
	var title: String = "4 / 4 · " + lesson[0]
	var fits: bool = panel.FONT.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x <= 108
	for line in [1, 2]:
		var width: float = panel.FONT.get_string_size(lesson[line], HORIZONTAL_ALIGNMENT_LEFT, -1, 12 if line == 1 else 10).x
		print("GUIDE line=", line, " width=", width, " text=", lesson[line])
		fits = fits and width <= 292
	_check(fits and lesson[1].contains("收取") and lesson[1].contains("处理场") and lesson[1].contains("造清扫机")
		and lesson[2].contains("可达") and lesson[2].contains("取消不扣"), "先取料、靠近处理场、选可达空地，取消免费；文字不截断")
	_check(guide.FIRST_COST == {"metal": 6, "plastic": 4}
		and guide.FIRST_COST == sim.current_craft_cost("field_collector"), "仅标首台用料，六金四塑来自真实配方")
	await _picture("sweeper")
	var before := sim.snapshot()
	await _tap(155, 167)
	_check(guide.step == 2 and sim.snapshot() == before, "造机课可以回到卸货，不改变库存或实绩")
	await _tap(257, 167)
	var control := Simulation.new()
	if not control.restore(before).ok:
		_check(false, "建立相同起点的正常空等对照")
		return
	# 允许前台模拟照常运行；对照同样的空等步，不能把演示当成实际建造。
	for i in 45:
		game._process(1.0 / 30)
	control.advance_to(control.state.tick + 45)
	await _frame()
	_check(guide.step == 3 and guide.elapsed > 1.4 and not game._placing and sim.snapshot() == control.snapshot(),
		"示意动画走完放置步骤，世界与正常空等相同")
	await _picture("placed")
	before = sim.snapshot()
	var digest := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	await _tap(269, 43, true)
	_check(guide.elapsed == 0.0 and guide.step == 3 and before == sim.snapshot()
		and FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) == digest, "双指重播不造机、不存档、不发章")


func _badges() -> void:
	await _manual()
	var guide = panel.guide
	await _tap(116, 16)
	var status: Dictionary = panel.data.journal.abilities
	_check(status.salvage and not status.industry and not status.rebirth, "能力图不把教学完成当作工业与重生能力")
	for i in 5:
		await _tap(38 + 59 * i, 68)
		_check(guide.category == i and guide.page == "abilities", "点选第 %d 类能力" % (i + 1))
	await _picture("rebirth")
	_check(guide.has_method("where_label") and guide.where_label(0) == "全局"
		and guide.where_label(21) == "西水" and guide.where_label(3) == "03 区", "区分全局、陆区和西水成就，不捏造 00 区")
	await _tap(190, 16)
	_check(guide.page == "achievements" and guide.sheet == 0 and _journal().entries.is_empty(),
		"无真实事件时只有未达成徽章")
	await _picture("none")
	var before := sim.snapshot()
	for i in 5:
		await _tap(155, 167)
	_check(guide.sheet == 4 and before == sim.snapshot() and panel.planet.record.is_empty(),
		"翻到末页不能凭空记录首通，不能无限翻页")
	await _picture("last")
	await _tap(53, 167)
	_check(guide.sheet == 3, "成就可向前翻页")
	await _tap(257, 167)
	_check(not panel.visible and not guide.active, "关闭时收起手册")
	if not _run_region(false, true):
		_check(false, "真实采集、卸货与批处理")
		return
	await _manual()
	await _tap(190, 16)
	var rows: Dictionary = panel.data.journal.entries
	_check(rows.has("waste_collected") and rows.has("cargo_unloaded") and rows.has("batch_completed")
		and rows.has("output_collected") and not rows.has("manufactured") and rows.waste_collected.level_id == 1,
		"首区现场实绩驱动徽章，不展示制造或通关假记录")
	await _picture("earned")
	await _tap(155, 167)
	await _picture("mixed")
	await _tap(41, 16)
	await _tap(269, 43)
	_check(_journal().entries == rows, "有实绩后再播教学不改变原始时刻")
	var clock := sim.state.tick
	for i in 12:
		game._process(1.0 / 30)
	await _frame()
	_check(guide.active and guide.elapsed > 0.3 and sim.state.tick == clock + 12,
		"教学示意随前台更新，查看手册时模拟时钟正常")
	await _picture("moving")
	await _tap(269, 43)
	_check(guide.elapsed == 0.0 and sim.state.tick == clock + 12, "重播只重置示意动画的进度")
	before = sim.snapshot()
	for i in 3:
		await _tap(257, 167)
	_check(guide.page == "tutorial" and guide.step == 3 and not _journal().guide_enabled
		and before == sim.snapshot(), "有真实材料时回看造机仍不扣料、不重启提示")
	game._cancel_overlay()
	_check(not panel.visible and not guide.active, "系统返回不遗留手册热区")


func _failure() -> void:
	await _manual()
	await _tap(41, 16)
	var before := sim.snapshot()
	var dir := DirAccess.open(SaveManager.directory)
	if not SaveManager.is_test_directory() or dir.make_dir(SaveManager.TEMP) != OK:
		_check(false, "独立目录只读故障")
		return
	await _tap(53, 167)
	dir.remove(SaveManager.TEMP)
	_check(sim.snapshot() == before and not _journal().guide_enabled and panel.notice.contains("保存失败"),
		"写入失败时保留原提示设置和里程碑，明确告知")
	await _tap(53, 167)
	_check(_journal().guide_enabled, "写入恢复后可重新开启")


func _flow() -> void:
	var ready: bool = panel.get("guide") != null
	_check(ready, "星球进度页可打开可选的新手引导与成就")
	if not ready:
		return
	var new_slot := SaveManager.start_slot(1, "new", ConfigLoader.DEFAULT_WORLD_SEED)
	if not new_slot.ok:
		_check(false, "创建真实首槽")
		return
	game._start_session(new_slot.simulation)
	sim = game.sim
	panel = game._workshop
	await _frame()
	await _learn()
	await _badges()
	await _failure()
