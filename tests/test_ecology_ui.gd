extends "res://tests/test_regions.gd"

## 不修改库存和种群。从初始禁用状态到真实清区、商人、投放、生长、精制及替代制造。
var game: GameRoot
var panel
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)


func _frame() -> void:
	await process_frame
	await process_frame


func _tap(x: int, y: int, twice := false) -> void:
	var point: Vector2 = panel._origin() + Vector2(x, y)
	game._press(point, 2)
	if twice:
		game._press(point, 3)
	await _frame()


func _shot(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	var filename := "res://dist/ecology-ui-" + key + "-" + str(DisplayServer.window_get_size().x) + ".png"
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _shop() -> void:
	game._hud.refresh(sim.query())
	game._press(game._hud.workshop_rect().get_center(), 1)
	await _frame()
	await _tap(109, 16)


func _stock(index: int) -> int:
	return panel.data.ecology.rows[index].stock


func _count(index: int) -> int:
	return panel.data.ecology.rows[index].quantity


func _flow() -> void:
	await _shop()
	await _shot("shop")
	await _tap(42, 167)
	var eco = panel.get("ecology")
	var opened: bool = eco != null and eco.active and panel.tab == 2 and panel.data.has("ecology")
	_check(opened, "常驻商城进入生态园")
	if not opened:
		return
	var before := sim.snapshot()
	await _tap(144, 105)
	await _tap(248, 105)
	await _tap(159, 135)
	await _tap(255, 135)
	_check(sim.snapshot() == before and not panel.data.ecology.rows[0].can_introduce,
		"新档没有钱或适宜环境，点购买、种植、采收和精制均不改账")
	await _shot("locked")
	await _tap(284, 16)
	_check(not eco.active and not panel.visible, "离开时收起生态园")
	_check(_run_region(false, true), "按正常路径清区并收取材料")
	await _shop()
	await _tap(254, 167)
	for i in 2:
		if i == 1:
			await _tap(288, 71)
		await _tap(196, 112)
		await _tap(261, 112)
		await _tap(140, 135)
	await _tap(42, 167)
	await _tap(42, 167)
	var money: int = sim.state.industry.coins
	_check(eco.active and not panel.merchant.active and money >= 62 and panel.data.ecology.quality >= 9000,
		"靠商人卖料赚得苗种款，生态质量随真实治理恢复")
	await _tap(255, 61)
	await _tap(74, 105)
	await _tap(144, 105, true)
	_check(_stock(2) == 2 and sim.state.industry.coins == money - 24, "双指购买只结算一批两只")
	before = sim.snapshot()
	await _tap(248, 105)
	_check(sim.snapshot() == before and _count(2) == 0, "花丛不足禁止放归，保留库存")
	await _shot("waiting")
	await _tap(55, 61)
	await _tap(144, 105)
	await _tap(248, 105)
	_check(_count(0) == 1 and _stock(0) == 0, "换种类回到一份，按真实库存种草")
	await _tap(155, 61)
	await _tap(74, 105)
	await _tap(74, 105)
	await _tap(74, 105)
	await _tap(20, 105)
	await _tap(144, 105)
	await _tap(248, 105, true)
	_check(_count(1) == 3 and _stock(1) == 0 and sim.state.industry.coins == money - 62, "调整批量后仅投放三株花")
	await _tap(255, 61)
	await _tap(74, 105)
	await _tap(248, 105)
	_check(_stock(2) == 0 and _count(2) == 2, "满足宿主门槛后成对放归")
	await _shot("growing")
	sim.advance_to(sim.state.tick + 240 * Simulation.STEPS_PER_SECOND)
	game._refresh_workshop()
	await _frame()
	_check(_count(0) == 9 and _count(1) == 7 and _count(2) == 4 and panel.data.ecology.harvestable == 3,
		"三种群按各自周期生长，达到可持续采收条件")
	await _tap(55, 61)
	await _shot("harvest")
	await _tap(159, 135, true)
	await _tap(159, 135)
	_check(_count(0) == 6 and sim.state.material_count("plant_fiber") == 3, "采集与重复点击均不损害保底六株")
	await _tap(255, 135, true)
	_check(sim.state.material_count("plant_fiber") == 0 and sim.state.material_count("bio_resin") == 3,
		"真实纤维一次精制三份树脂")
	await _shot("refined")
	await _tap(62, 16)
	await _tap(148, 48)
	before = sim.snapshot()
	_check(not eco.active and not panel.data.preview.ok and not panel.filters().has("substitutions"),
		"切回制造，树脂默认不投入")
	await _tap(147, 167)
	var real := {"metal": 1, "bio_resin": 3}
	_check(panel.data.preview.get("cost") == real and panel.data.preview.get("product") == "casing"
		and panel.data.preview.get("effective") == [1, 2, 0] and sim.snapshot() == before,
		"可选三树脂抵两塑料，预览只列真实成本，不提前扣料")
	await _shot("recipe")
	await _tap(19, 167)
	_check(not panel.data.preview.ok and not panel.filters().has("substitutions"), "减回零时完整移除替代字段")
	await _tap(147, 167)
	await _tap(139, 134)
	_check(panel.amounts == [0, 0, 0] and not panel.filters().has("substitutions"), "清零同步移除替代")
	await _tap(148, 48)
	await _tap(147, 167)
	var metal: int = sim.state.material_count("metal")
	var plastic: int = sim.state.material_count("plastic")
	await _tap(240, 134, true)
	await _tap(240, 134)
	_check(sim.state.material_count("metal") == metal - 1 and sim.state.material_count("plastic") == plastic
		and sim.state.material_count("bio_resin") == 0 and sim.state.industry.products.size() == 1
		and sim.state.industry.production.last.get("model") == 3,
		"精制后只支付一次金属和树脂，缺货不擅自改扣塑料")
	var loaded := Simulation.new()
	_check(SaveManager.load_into(loaded) and loaded.snapshot() == sim.snapshot(), "生态与替代配方制造通过正常存档重开")
	await _tap(191, 16)
	await _tap(218, 47)
	var plan: Dictionary = panel.data.production.plans["plan_1"].versions[0]
	_check(panel.has_method("resin_label") and panel.resin_label(plan) == "树脂 3 抵塑料 2",
		"图纸保留实际树脂数量和替代折算，不因保存通知而隐藏")
	await _shot("blueprint")
	await _tap(231, 133)
	sim.advance_to(sim.state.tick + 1)
	game._refresh_workshop()
	await _frame()
	_check(panel.tab == 6 and panel.data.production.job.is_empty()
		and panel.data.production.status == "等待原料" and sim.state.material_count("plastic") == plastic
		and panel.has_method("line_resin") and panel.line_resin().contains("树脂 3"),
		"开线缺树脂时显示下一批用量，不得用现有塑料代扣")
	await _shot("waiting-resin")


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	root.add_child(game)
	game.set_process(false)
	game._audio_enabled = false
	game._vibration_enabled = false
	game._hud._banner_t = -1
	sim = game.sim
	panel = game._workshop
	await _frame()
	await _flow()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
