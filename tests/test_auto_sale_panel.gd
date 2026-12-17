extends SceneTree

## 05.4 自动出售规则触控，库存夹具仅用于验证已配置的最低价/保留量在模拟中生效。
const EXPECTED := 32
var game: GameRoot
var sim: Simulation
var panel
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _frame() -> void:
	await process_frame
	await process_frame


func _press(x: int, y: int, index := 1) -> void:
	var event := InputEventScreenTouch.new()
	event.position = game._hud.get_transform() * (panel._origin() + Vector2(x, y))
	event.index = index
	event.pressed = true
	game._input(event)
	event.pressed = false
	game._input(event)


func _tap(x: int, y: int) -> void:
	_press(x, y)
	await _frame()


func _fits() -> bool:
	var controls: Array = panel._buttons
	for i in controls.size():
		var rect: Rect2 = controls[i].rect
		if not Rect2(Vector2.ZERO, panel.SIZE).encloses(rect):
			return false
		for j in i:
			if rect.intersects(controls[j].rect):
				return false
	return not controls.is_empty()


func _shot(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	var path := "res://dist/auto-sale-%s-%d.png" % [key, frame.get_width()]
	if frame.save_png(path) != OK:
		push_error("无法保存 " + path)


func _rules() -> Dictionary:
	return sim.query({"kind": "merchants"}).rules


func _flow() -> void:
	game._open_workshop(2)
	await _frame()
	await _tap(254, 167)
	await _tap(268, 167)
	var rules = panel.get("auto_sale")
	_check("商人页进入自动出售规则", rules != null and rules.active)
	if rules == null or not rules.active:
		return
	_check("默认金属不开启规则，触区互斥", rules.id == "metal" and not rules.enabled
		and _rules().is_empty() and _fits())
	await _shot("default")
	var clean := sim.snapshot()
	await _tap(141, 75)
	await _tap(286, 75)
	await _tap(73, 104)
	await _tap(264, 134)
	_check("调底价、留仓、优先商人都不暗开", not rules.enabled and rules.min_price == 2 and rules.keep == 1
		and rules.priority == "growers_guild" and sim.snapshot() == clean)
	await _tap(187, 134)
	_check("取消还原草稿，不发交易", rules.min_price == 1 and rules.keep == 0
		and rules.priority == "salvage_union" and sim.snapshot() == clean)
	await _tap(102, 75)
	await _tap(271, 104)
	await _tap(264, 134)
	_check("底价零不可填入", rules._field == "min_price" and rules.min_price == 1)
	await _tap(184, 134)
	await _tap(246, 75)
	for digit in "2147483647":
		var index := (int(digit) + 9) % 10
		await _tap(35 + (index % 5) * 59, 75 if index < 5 else 104)
	await _tap(94, 75)
	_check("超限按键无效，未提交", rules._digits == "2147483647" and rules.keep == 0)
	await _tap(264, 134)
	await _tap(286, 75)
	_check("最大保留数量不能叠加或溢出", rules.keep == 2147483647 and _rules().is_empty())
	await _shot("limit")
	await _tap(246, 75)
	await _tap(94, 75)
	await _tap(35, 134)
	await _tap(35, 75)
	await _tap(114, 134)
	await _tap(184, 134)
	_check("键盘退格与清空后取消，不改外层草稿", rules.keep == 2147483647 and rules._field.is_empty())
	await _tap(22, 46)
	_check("切品类丢弃未存数量", rules.keep == 0 and sim.snapshot() == clean)
	_check("品类反向循环", rules.id == "precision_rotor/0" and not rules.enabled)
	await _tap(149, 46)
	for i in 4:
		await _tap(149, 46)
	await _tap(192, 46)
	await _tap(192, 46)
	_check("可提前选择无库存的精密轴承稀有档", rules.id == "bearing/2" and not rules.enabled)
	_press(263, 46)
	_press(264, 134, 2)
	_check("同帧双指无权应用", rules.enabled and sim.snapshot() == clean)
	await _frame()
	await _tap(73, 104)
	await _tap(286, 75)
	await _tap(102, 75)
	_check("数字键盘触区互斥", _fits())
	await _shot("keypad")
	await _tap(35, 75)
	await _tap(94, 75)
	await _tap(264, 134)
	_check("直接输入最低单价只改草稿", rules.min_price == 12 and sim.snapshot() == clean)
	await _shot("draft")
	await _tap(264, 134)
	var expected := {"min_price": 12, "keep": 1, "priority": "growers_guild"}
	_check("保存只启用指定品质，绝不跨档", _rules() == {"bearing/2": expected}
		and rules.active and rules.enabled and _fits())
	await _shot("saved")
	var loaded := Simulation.new()
	_check("已应用规则持久化", SaveManager.load_into(loaded)
		and loaded.query({"kind": "merchants"}).rules == _rules())
	await _tap(141, 75)
	game._refresh_workshop()
	await _frame()
	_check("报价刷新不覆盖规则草稿", rules.min_price == 13 and _rules()["bearing/2"].min_price == 12)
	await _tap(192, 46)
	_check("史诗档不继承稀有规则", rules.id == "bearing/3" and not rules.enabled)
	for i in 4:
		await _tap(192, 46)
	_check("品质环回读出已存规则", rules.id == "bearing/2" and rules.enabled and rules.min_price == 12)
	await _tap(263, 46)
	await _tap(187, 134)
	_check("取消停用保留已存规则", rules.enabled and _rules().has("bearing/2"))
	await _tap(263, 46)
	await _tap(264, 134)
	_check("明确保存停用才移除", not rules.enabled and _rules().is_empty())
	await _tap(45, 167)
	_check("回商人不退出交易", not rules.active and panel.merchant.active)
	sim.state.add_materials({"metal": 10})
	game._refresh_workshop()
	await _frame()
	await _tap(268, 167)
	await _tap(263, 46)
	for i in 4:
		await _tap(141, 75)
	await _tap(286, 75)
	await _tap(264, 134)
	_check("金属规则应用不在当帧出货", rules.id == "metal" and _rules().metal.min_price == 5
		and _rules().metal.keep == 1 and sim.state.material_count("metal") == 10)
	var events := sim.advance_to(sim.state.tick + panel.data.market.next_auto_ticks)
	var sales := events.filter(func(e): return e.type == &"traded" and e.payload.get("automatic", false))
	_check("到期自动成交一次，真实首尾单价和数量匹配", sales.size() == 1 and sales[0].payload.quantity == 4
		and sales[0].payload.first_price == 6 and sales[0].payload.last_price == 6)
	game._refresh_workshop()
	await _frame()
	_check("金属分档首价 6，底价 5 截止只收 4 件", sim.state.material_count("metal") == 6 and sim.state.industry.coins == 24)
	await _shot("taper")
	await _tap(62, 75)
	await _tap(45, 167)
	await _tap(268, 167)
	_check("退回丢弃未保存底价", rules.min_price == 5)
	await _tap(208, 75)
	await _tap(21, 14)
	_check("改页清除未存表单", not rules.active and _rules().metal.keep == 1)
	await _tap(109, 16)
	await _tap(254, 167)
	await _tap(268, 167)
	await _tap(141, 75)
	await _tap(285, 15)
	_check("关闭工坊不提交草稿", not rules.active and _rules().metal.min_price == 5)
	game._open_workshop(2)
	await _frame()
	await _tap(254, 167)
	await _tap(268, 167)
	_check("重开保留真实已存值", rules.active and rules.min_price == 5 and rules.keep == 1)
	for width in [320, 424]:
		game._layout_controls(Rect2(0, 0, width, 192))
		await _frame()
		_check("自动出售触区不重叠 %d" % width, _fits())
	var stale: Dictionary = panel.data.duplicate(true)
	stale.market.world_seed += 1
	panel.refresh(stale)
	_check("世界变化立即作废旧热点", not rules.active and panel._buttons.is_empty())


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	root.add_child(game)
	game.set_process(false)
	game._audio_enabled = false
	game._vibration_enabled = false
	sim = game.sim
	panel = game._workshop
	await _frame()
	await _flow()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))
