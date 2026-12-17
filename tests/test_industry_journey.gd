extends "res://tests/test_seed_journey.gd"

## 05.1 / 10.1 首区工业链，不等于全球生态通关。
## 用主场景选档、摇杆方向与触屏按钮，不改位置、原料、图纸、品质或解锁状态。
const Rules := preload("res://data/industry_rules.gd")
const SEEDS := [0, 2024, 2147483647]
const COST := {"metal": 6, "plastic": 3, "organic": 1}


func _touch(point: Vector2, finger := 1) -> void:
	var event := InputEventScreenTouch.new()
	event.index = finger
	event.position = game._hud.get_transform() * point
	event.pressed = true
	game._input(event)
	event.pressed = false
	game._input(event)


func _draw_frame() -> void:
	await process_frame
	await process_frame


func _panel(x: int, y: int, twice := false) -> void:
	var p: Vector2 = game._workshop._origin() + Vector2(x, y)
	_touch(p)
	if twice:
		_touch(p, 2)
	await _draw_frame()


func _gather() -> bool:
	var w := game.sim.state
	var facility: Dictionary = w.facilities.values()[0]
	for cycle in 12:
		for item in w.initial_waste_count:
			if not _pick_nearest():
				break
		if w.cargo.is_empty() or not _walk(facility.pos):
			return false
		_touch(game._hud.button_rect().get_center())
		if not w.cargo.is_empty() or facility.input.is_empty():
			return false
		for i in 600:
			if facility.input.is_empty():
				break
			_step(Vector2.ZERO)
		if facility.output.is_empty():
			return false
		_touch(game._hud.workshop_rect().get_center())
		await _draw_frame()
		await _panel(254, 117)
		if not facility.output.is_empty():
			return false
		if w.can_afford(COST):
			return true
		await _panel(284, 15)
	return false


## 历史精确账本必须继续使用当时的环形生成器。实档、选档继续和经营仍走正式入口。
## 不使用位置、货舱、资源注入；新候选的真实空档入口由选档、地图和野外专题核验。
func _new_historical_ring(slot: int, world_seed: int) -> bool:
	if not game._slots.visible:
		return false
	var created := SaveManager.start_slot(slot, "new", world_seed,
			ConfigLoader.GLOBAL_GENERATOR_VERSION, ConfigLoader.DEFAULT_WORLD_SIZE)
	if not created.get("ok", false):
		return false
	game._slots.open(game._slots._in_game)
	_tap(game._slots.slot_rect(slot))
	return not game._slots.visible and SaveManager.active_slot == slot and game.sim.state.world_seed == world_seed \
			and game.sim.state.generator_version == ConfigLoader.GLOBAL_GENERATOR_VERSION


func _only_product(id: String) -> bool:
	var items: Dictionary = game.sim.state.industry.products
	if items.size() != 1:
		return false
	var key: String = items.keys()[0]
	return key.get_slice("/", 0) == id and items[key] == 1


func _play(slot: int, world_seed: int) -> void:
	_boot()
	_tap(game._slots.seed_rect(slot))
	for digit in str(world_seed):
		_tap(game._slots.digit_rect(int(digit)))
	_tap(game._slots.seed_confirm_rect())
	var w := game.sim.state
	var label := "种子 %d · " % world_seed
	if not _check(label + "空槽开局，金钱、原料和成品皆为零", not game._slots.visible
			and w.world_seed == world_seed and SaveManager.active_slot == slot
			and w.industry.coins == 0 and w.materials.is_empty() and w.industry.products.is_empty()):
		return
	if not _check(label + "摇杆拾取、回场卸货、分批拆解并点击收取", await _gather()):
		print("回收受阻 ", w.materials, " ", w.cargo, " ", w.robot.pos)
		return
	var before := w.materials.duplicate()
	await _panel(62, 14)
	await _panel(187, 134)
	await _panel(240, 134, true)
	if not _check(label + "触控进入工业制造；同帧双指只制造一个合金坯", _only_product("alloy_blank")
			and w.material_count("metal") == before.metal - 3 and not game._joystick._active):
		print("工坊 ", game._workshop.tab, " ", game._workshop.notice, " ", w.industry.products)
		return
	await _panel(154, 45)
	await _panel(240, 134)
	if not _check(label + "指定品质坯件只转换一次，库存仅余精密转子", _only_product("precision_rotor")):
		return
	await _panel(253, 45)
	await _panel(240, 134)
	if not _check(label + "转子装配为唯一套件，累计只扣金属6、塑料3、有机1", _only_product("factory_kit")
			and w.material_count("metal") == before.metal - 6 and w.material_count("plastic") == before.plastic - 3
			and w.material_count("organic") == before.organic - 1):
		return
	var expected := game.sim.snapshot()
	var product: String = w.industry.products.keys()[0]
	var grade := int(product.get_slice("/", 1))
	var price := Rules.product_price("factory_kit", grade)
	print("KIT seed=%d product=%s price=%d" % [world_seed, product, price])
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	_boot()
	_tap(game._slots.slot_rect(slot))
	if not _check(label + "同档重开，成品档次、材料及随机状态均保留", not SaveManager.recovered
			and game.sim.snapshot() == expected and not game._workshop.visible):
		return
	_touch(game._hud.workshop_rect().get_center())
	await _draw_frame()
	await _panel(104, 15)
	await _panel(246, 134, true)
	var industry = game.sim.state.industry
	_check(label + "商城按实际品质到账一次，不重复售出", industry.products.is_empty() and industry.coins == price
			and price == [29, 32, 36, 41, 48][grade] and price > 6 * Rules.SELL[0] + 3 * Rules.SELL[1] + Rules.SELL[2])
	await _panel(284, 15)
	_check(label + "返回地图，没有残留触点", not game._workshop.visible and not game._joystick._active
			and game.sim._move_input == Vector2.ZERO)


func _run() -> void:
	for i in SEEDS.size():
		await _play(i + 1, SEEDS[i])
		game.queue_free()
		await process_frame
		if failed > 0:
			break
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
