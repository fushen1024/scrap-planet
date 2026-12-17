extends SceneTree

## 05.3 供电面板：通过 GameRoot 和真实工坊发送触控，只在隔离档预备原料与生产负载。
const EXPECTED := 26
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
	var path := "res://dist/power-%s-%d.png" % [key, frame.get_width()]
	if frame.save_png(path) != OK:
		push_error("无法保存 " + path)


func _flow() -> void:
	game._open_workshop(0)
	await _frame()
	_check("回收页入口不与旧热区重叠", panel.tab == 0 and _fits())
	await _shot("entry")
	await _tap(254, 167)
	var power = panel.get("power")
	_check("回收页打开真实供电面板", power != null and power.active and panel.data.has("power"))
	if power == null or not power.active or not panel.data.has("power"):
		return
	_check("首区可选四类发电机，电量与全局查询一致", panel.data.power == sim.query({"kind": "power"})
		and panel.data.power.offers.size() == 4 and panel.data.power.starter_enabled and _fits())
	await _tap(258, 132)
	_check("材料不够不产生确认单", power.pending.is_empty() and panel.data.power.installed.is_empty())
	await _shot("shortage")
	sim.state.add_materials({"metal": 6, "plastic": 4})
	game._refresh_workshop()
	await _frame()
	var before := sim.snapshot()
	for i in 4:
		await _tap(45 + 74 * i, 72)
		_check("预览机型 %d，不消耗库存" % i, power.selected == i and power.pending.is_empty()
			and _fits() and sim.snapshot() == before)
		if i == 1 or i == 3:
			await _shot("wind" if i == 1 else "biomass")
	await _tap(45, 72)
	_press(258, 132)
	_press(158, 132, 2)
	_check("预览同帧第二指无法付款", not power.pending.is_empty() and sim.snapshot() == before)
	await _frame()
	_check("确认与取消热区互斥", _fits())
	await _shot("confirm")
	await _tap(258, 132)
	_check("取消不扣材料", power.pending.is_empty() and sim.snapshot() == before)
	await _tap(258, 132)
	await _tap(62, 14)
	_check("切到制造清除旧预览", panel.tab == 1 and not power.active and power.pending.is_empty())
	await _tap(21, 14)
	await _tap(254, 167)
	await _tap(258, 132)
	await _tap(285, 15)
	_check("关闭后不保留待付款状态", not panel.visible and not power.active and power.pending.is_empty())
	game._open_workshop(0)
	await _frame()
	await _tap(254, 167)
	await _tap(258, 132)
	sim.state.spend_materials({"plastic": 4})
	game._refresh_workshop()
	_press(158, 132)
	_check("报价失效后旧热点不触发安装", power.pending.is_empty() and panel.data.power.installed.is_empty())
	sim.state.add_materials({"plastic": 4})
	game._refresh_workshop()
	await _frame()
	_press(254, 46)
	_press(254, 46, 2)
	await _frame()
	_check("同帧双指只关一次基础供电", not panel.data.power.starter_enabled and panel.data.power.base_supply == 0)
	sim.state.facilities.facility_starter.input = {"crushed_can": 1}
	sim.advance_to(sim.state.tick + 2)
	game._refresh_workshop()
	await _frame()
	_check("有负载的停电状态确实来自模拟", panel.data.power.demand > 0 and panel.data.power.efficiency == 0)
	await _shot("outage")
	await _tap(45, 167)
	_check("回收页保留停电提示入口", not power.active and panel.tab == 0 and _fits())
	await _shot("outage-entry")
	await _tap(254, 167)
	await _tap(254, 46)
	_check("恢复基础供电", panel.data.power.starter_enabled and panel.data.power.base_supply > 0)
	var offer: Dictionary = panel.data.power.offers[0]
	await _tap(258, 132)
	_press(158, 132)
	_press(158, 132, 2)
	await _frame()
	_check("确认安装一次，只扣本区报价所需材料", power.pending.is_empty()
		and panel.data.power.installed.get("kind") == "solar" and panel.data.power.sites.size() == 1
		and sim.state.material_count("metal") == 6 - offer.cost.metal
		and sim.state.material_count("plastic") == 4 - offer.cost.plastic)
	if panel.data.power.installed.is_empty():
		return
	await _shot("installed")
	await _tap(119, 72)
	await _tap(258, 132)
	_check("本区已装不能重买或误关", power.pending.is_empty() and panel.data.power.sites.size() == 1
		and panel.data.power.installed.enabled)
	await _tap(45, 72)
	await _tap(258, 132)
	_check("关闭本区机组保留基础供电", not panel.data.power.installed.enabled and panel.data.power.starter_enabled)
	await _tap(258, 132)
	_check("再开本区机组不重复扣料", panel.data.power.installed.enabled
		and sim.state.material_count("metal") == 6 - offer.cost.metal)
	var loaded := Simulation.new()
	_check("正式购买与开关路径写盘重开", SaveManager.load_into(loaded)
		and loaded.query({"kind": "power"}).sites == panel.data.power.sites)
	for width in [320, 424]:
		game._layout_controls(Rect2(0, 0, width, 192))
		await _frame()
		_check("能源面板触区不重叠 %d" % width, _fits())
	game._open_workshop(0)
	await _frame()
	_check("原地重新打开工坊时复位", not power.active and power.pending.is_empty())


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
