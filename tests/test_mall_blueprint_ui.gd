extends "res://tests/test_relocation_ui.gd"

## 桌面触点夹具。预置币料，真实试制；不代表空档筹款或真机。
const ENTRY_X := 142
const ACTION_X := 235
const CANCEL_X := 78
const AMOUNTS := [2, 1, 1]


func _hit(point: Vector2) -> bool:
	return game._workshop._buttons.any(func(item): return item.rect.has_point(point))


func _finger(x: int, y: int, id := 0) -> void:
	_touch(game._hud.get_transform() * (game._workshop._origin() + Vector2(x, y)), id)


func _offer() -> Dictionary:
	return sim.query({"kind": "mall_blueprint_offer"})


func _pending() -> Dictionary:
	return game._workshop.mall_blueprint.pending


func _sha(name: String) -> String:
	var path := SaveManager.path(name)
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""


func _unchanged(before: Dictionary, main: String, backup: String) -> bool:
	return sim.snapshot() == before and _sha(SaveManager.SAVE) == main and _sha(SaveManager.BACKUP) == backup


func _market() -> void:
	_touch(game._hud.get_transform() * game._hud.workshop_rect().get_center())
	await _frame()
	await _panel(109, 16)


func _fixture() -> void:
	var panel := game._workshop
	await _market()
	_check("原左右入口仍独立、零余额不能买材料，中央有商城图纸", panel.visible and _fits()
		and _hit(Vector2(44, 167)) and _hit(Vector2(254, 167)) and not _hit(Vector2(254, 46))
		and sim.state.industry.coins == 0 and _hit(Vector2(ENTRY_X, 167)))
	await _panel(ENTRY_X, 167)
	var mall: Variant = panel.get("mall_blueprint")
	_check("未发现轴承时仍能进入独立商城并查看上锁图纸", mall != null and mall.active
		and not panel.merchant.active and _offer().get("reason") == &"not_discovered"
		and not _hit(Vector2(ACTION_X, 135)) and _fits())
	if failed:
		return
	var before := sim.snapshot()
	await _panel(ACTION_X, 135)
	_check("锁定状态没有报价或意外扣款", _pending().is_empty() and sim.snapshot() == before)
	await _panel(44, 167)
	_check("返回常驻商店，旧材料、生态和商人入口没有串页", not mall.active and panel.tab == 2
		and _hit(Vector2(44, 167)) and _hit(Vector2(254, 167)) and _hit(Vector2(ENTRY_X, 167)))


func _buy() -> void:
	var panel := game._workshop
	sim.state.add_materials({"metal": 14, "plastic": 6, "organic": 4})
	var trial := sim.submit({"type": "manufacture", "payload": {"amounts": [2, 1, 0]}})
	sim.state.industry.coins = 9
	_check("真实手制发现轴承，差一币显示真实锁因", trial.ok and sim.state.industry.discovered.has("bearing")
		and _offer().get("reason") == &"insufficient_coins")
	if failed:
		return
	game._refresh_workshop()
	await _frame()
	await _panel(ENTRY_X, 167)
	_check("余额不足保留商品，不能核价", panel.mall_blueprint.active and not _hit(Vector2(ACTION_X, 135)))
	sim.state.industry.coins = 10
	_check("隔离夹具存档，无图纸、批次或隐藏收费", SaveManager.save(sim)
		and sim.state.industry.production.plans.is_empty())
	game._refresh_workshop()
	await _frame()
	var before := sim.snapshot()
	var main := _sha(SaveManager.SAVE)
	var backup := _sha(SaveManager.BACKUP)
	_finger(ACTION_X, 135)
	_finger(ACTION_X, 135, 1)
	await _frame()
	var first := _pending()
	_check("同帧第二指不能确认；核价确为 10 币 / V1 实投 2/1/1", not first.is_empty()
		and first.price == 10 and first.recipe.amounts == AMOUNTS and _unchanged(before, main, backup) and _fits())
	if failed:
		return
	await _panel(CANCEL_X, 135)
	_check("取消不占图纸槽、不触碰存档", _pending().is_empty() and _unchanged(before, main, backup))
	await _panel(ACTION_X, 135)
	sim.state.industry.coins = 9
	game._refresh_workshop()
	_finger(ACTION_X, 135)
	await _frame()
	_check("刷新旧报价后仍锁确认，没有误开别的按钮", not _pending().is_empty()
		and not _hit(Vector2(ACTION_X, 135)) and sim.state.industry.coins == 9
		and sim.state.industry.production.plans.is_empty())
	await _panel(CANCEL_X, 135)
	sim.state.industry.coins = 10
	game._refresh_workshop()
	await _frame()
	await _panel(ACTION_X, 135)
	await _panel(62, 16)
	_check("切页清理商城确认，回试制页不扣钱", not panel.mall_blueprint.active
		and _pending().is_empty() and _unchanged(before, main, backup))
	await _panel(109, 16)
	await _panel(ENTRY_X, 167)
	await _panel(ACTION_X, 135)
	var doomed := _pending()
	var staging := SaveManager.path(SaveManager.TEMP)
	if not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(staging) != OK:
		_check("创建独立暂存阻断", false)
		return
	await _panel(ACTION_X, 135)
	var cleared := DirAccess.remove_absolute(staging) == OK
	_check("真实写盘失败回滚，保持商城与新报价，无成功提示", cleared and panel.mall_blueprint.active
		and _pending().is_empty() and panel.notice.contains("保存失败") and not panel.notice.contains("已入库")
		and _unchanged(before, main, backup) and not _offer().quote.is_empty() and _offer().quote != doomed)
	if failed:
		return
	await _panel(ACTION_X, 135)
	_finger(ACTION_X, 135)
	_finger(ACTION_X, 135, 1)
	await _frame()
	var after := sim.snapshot()
	var books := sim.state.industry.production
	var row: Dictionary = books.plans.get("plan_1", {})
	_check("确认只扣 10 币并定位真实商城 V1，原材料和试制现场不变", not row.is_empty()
		and panel.tab == 5 and panel.rev == 1 and panel._id() == "plan_1" and _fits()
		and panel.notice.contains("商城") and row.name == "商城节金轴承"
		and row.source.sku == "mall_bearing" and row.versions[0].amounts == AMOUNTS
		and sim.state.industry.coins == 0 and before.materials == after.materials
		and before.industry.products == after.industry.products and before.industry.rng == after.industry.rng
		and before.production.last == after.production.last and not books.running and books.job.is_empty())
	_check("同帧双指未覆盖备份，主档可见新来源", _sha(SaveManager.SAVE) != main
		and _sha(SaveManager.BACKUP) == main and _offer().reason == &"already_owned")
	if failed:
		return
	await _panel(241, 167)
	_check("定向试制仅回填新版实料，不自动研究、不扣料", panel.tab == 1 and panel.target == "bearing"
		and panel.amounts == AMOUNTS and sim.snapshot() == after)
	var reopened := SaveManager.start_slot(1, "continue")
	_check("重开仍为同一商城来源和整档状态", reopened.ok and not SaveManager.recovered
		and reopened.simulation.snapshot() == after)


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	var opened := SaveManager.start_slot(1, "new", 38157)
	game._start_session(opened.simulation)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	game._audio_enabled = false
	game._vibration_enabled = false
	sim = game.sim
	game._hud.dismiss_guide()
	await _frame()
	await _fixture()
	if not failed:
		await _buy()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
