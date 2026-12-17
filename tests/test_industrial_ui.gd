extends SceneTree

## 用正式工坊检查按钮、预览与图纸。只预备原料，所有成品均从实际制造按钮获得。
var game: GameRoot
var panel
var sim: Simulation
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _tap(x: int, y: int) -> void:
	game._press(panel._origin() + Vector2(x, y), 2)
	await process_frame
	await process_frame


func _capture(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/" + label + ".png")


func _flow() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	root.add_child(game)
	game.set_process(false)
	game._audio_enabled = false
	sim = game.sim
	panel = game._workshop
	sim.state.add_materials({"metal": 80, "plastic": 50, "organic": 20})
	game._open_workshop()
	await process_frame
	await _tap(62, 14)
	var before := sim.snapshot()
	await _tap(187, 134)
	_check(panel.data.preview.get("product") == "alloy_blank" and sim.snapshot() == before,
		"制造页打开工业链，不提前扣料")
	if panel.data.preview.get("product") != "alloy_blank":
		return
	await _tap(154, 45)
	await _tap(240, 134)
	_check(not panel.data.preview.ok and sim.snapshot() == before, "缺坯时禁用制造，不回退基础配方")
	await _tap(51, 45)
	for i in 8:
		await _tap(240, 134)
	var keys: Array = panel.data.products.keys()
	keys.sort()
	_check(keys.size() >= 2 and sim.state.material_count("metal") == 56, "通过点击取得多档合金坯")
	if keys.size() < 2:
		return
	await _tap(154, 45)
	_check(panel.data.preview.get("parts") == {keys[0]: 1}, "显式预选现有最低档")
	var basic: float = panel.data.preview.chances[4]
	await _tap(66, 104)
	_check(panel.data.preview.get("parts") == {keys[1]: 1} and panel.data.preview.chances[4] > basic,
		"手选下一品质档，概率随零件变化")
	await _tap(94, 74)
	_check(panel.data.preview.cost == {"metal": 3, "plastic": 1}, "允许额外投入原料")
	await _tap(20, 74)
	_check(panel.data.preview.cost == {"metal": 2, "plastic": 1}, "回到最低制造量")
	await _capture("multistage-rotor")
	var parts_before: int = panel.data.products[keys[1]]
	await _tap(240, 134)
	var line = sim.state.industry
	_check(line.production.last.product == "precision_rotor" and line.production.last.parts == {keys[1]: 1}
		and line.products.get(keys[1], 0) == parts_before - 1, "只使用指定档零件")
	await _tap(192, 16)
	await _tap(218, 46)
	_check(line.production.plans.plan_1.versions[0].parts == {keys[1]: 1}, "图纸库储存确切品质")
	await _capture("multistage-blueprint")
	await _tap(225, 131)
	_check(line.production.running and panel.tab == 6, "同一图纸可直接用于自动生产")
	await _tap(143, 131)
	await _tap(192, 16)
	await _tap(62, 14)
	await _tap(187, 134)
	await _tap(253, 45)
	_check(panel.data.preview.get("product") == "factory_kit", "返回工业页选择制造台套件")
	await _capture("multistage-kit")
	await _tap(240, 134)
	_check(line.production.last.product == "factory_kit" and sim.state.material_count("organic") == 19,
		"从真实按钮完成三级装配")
	var clone := Simulation.new()
	_check(SaveManager.load_into(clone) and clone.state.industry.products == line.products
		and clone.state.industry.production.snapshot() == line.production.snapshot(), "正式操作保存工业库存和图纸版本")
	await _tap(45, 134)
	await _tap(148, 48)
	await _tap(148, 48)
	await _tap(148, 76)
	_check(panel.data.preview.get("product") == "bearing", "从工业链返回后不污染原先的手动配比")
	await _tap(100, 14)
	for i in panel.data.products.size() - 1:
		await _tap(198, 134)
	await _tap(247, 134)
	_check(line.coins > 0, "交易页可浏览并出售新增成品")


func _run() -> void:
	await _flow()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
