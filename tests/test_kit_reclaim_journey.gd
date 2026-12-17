extends "res://tests/test_rotor_salvage_journey.gd"

## 从空档经正式触点造套件，再拆回转子并验证下游回收，未发放测试库存。
func _run() -> void:
	_boot()
	var done := await _story()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if done and not failed and passed == 10 else 1)


func _story() -> bool:
	_tap(game._slots.seed_rect(1))
	for digit in str(SEED_A):
		_tap(game._slots.digit_rect(int(digit)))
	_tap(game._slots.seed_confirm_rect())
	var w := game.sim.state
	if not _check("新世界无材料、成品和星币", w.world_seed == SEED_A and w.materials.is_empty()
			and w.industry.products.is_empty() and w.industry.coins == 0):
		return false
	if not _check("实地拾荒回场，领足制造所需材料", await _gather()):
		return false
	var initial := w.materials.duplicate()
	await _panel(62, 14)
	await _panel(187, 134)
	await _panel(240, 134)
	await _panel(154, 45)
	await _panel(240, 134)
	if not _check("合金坯制成精密转子", _only_product("precision_rotor")):
		return false
	await _panel(253, 45)
	await _panel(240, 134)
	if not _check("装配一件套件，净耗六金属、三塑料、一有机", _only_product("factory_kit")
			and w.material_count("metal") == initial.metal - 6 and w.material_count("plastic") == initial.plastic - 3
			and w.material_count("organic") == initial.organic - 1):
		return false
	var sku: String = w.industry.products.keys()[0]
	var before := game.sim.snapshot()
	await _panel(104, 15)
	await _photo("kit-row")
	await _panel(156, 134, true)
	var panel := game._workshop
	var quote: Dictionary = panel._salvage
	if not _check("双指只打开当前品质的核对页", quote.get("id") == sku and quote.get("output_id") == "precision_rotor/0"
			and _fits() and game.sim.snapshot() == before):
		return false
	await _photo("kit-review")
	await _panel(245, 135, true)
	var after := game.sim.snapshot()
	if not _check("双指确认仅回一普通转子，原料、制造随机状态及星币不变",
			w.industry.products == {"precision_rotor/0": 1} and w.industry.coins == 0
			and after.materials == before.materials and after.industry.rng == before.industry.rng
			and panel.notice.contains("普通精密转子") and _fits()):
		return false
	await _photo("kit-receipt")
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	_boot()
	_tap(game._slots.slot_rect(1))
	if not _check("重进库存与保存一致，旧票拒绝", not SaveManager.recovered and game.sim.snapshot() == after
			and not game.sim.submit({"type": "reclaim_kit", "payload": quote}).ok):
		return false
	_touch(game._hud.workshop_rect().get_center())
	await _draw_frame()
	await _panel(104, 15)
	await _panel(156, 134)
	if not _check("转子二次拆解需另行确认", game._workshop._salvage.get("metal") == 2
			and game.sim.snapshot() == after):
		return false
	await _panel(245, 135)
	w = game.sim.state
	_check("最终仅返两金属，零币无剩余成品", w.material_count("metal") == initial.metal - 4
		and w.material_count("plastic") == initial.plastic - 3 and w.material_count("organic") == initial.organic - 1
		and w.industry.products.is_empty() and w.industry.coins == 0)
	return _check("两次拆解都不重抽品质，仍用当前存档格式", w.industry.rng == before.industry.rng
		and w.industry.discovered == before.industry.discovered and after.schema_version == WorldState.SCHEMA_VERSION)
