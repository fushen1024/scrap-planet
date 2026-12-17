extends "res://tests/test_relocation_ui.gd"

## 桌面触点，合成品质库存明确隔离，不是自然制造旅程。
const KIT := "factory_kit/3"
const OTHER := "factory_kit/1"
const OLD_ROTOR := "precision_rotor/2"
const NORMAL_ROTOR := "precision_rotor/0"
const REVIEW := 159
const CONFIRM := 245
const CANCEL := 56


func _hit(point: Vector2) -> bool:
	return game._workshop._buttons.any(func(item): return item.rect.has_point(point))


func _finger(x: int, y: int, finger := 0) -> void:
	_touch(game._hud.get_transform() * (game._workshop._origin() + Vector2(x, y)), finger)


func _quote() -> Dictionary:
	return sim.query({"kind": "kit_reclaim_quote", "id": KIT})


func _sha(name: String) -> String:
	var path := SaveManager.path(name)
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""


func _unchanged(snap: Dictionary, main: String, backup: String) -> bool:
	return sim.snapshot() == snap and _sha(SaveManager.SAVE) == main and _sha(SaveManager.BACKUP) == backup


func _flow() -> void:
	var panel := game._workshop
	_touch(game._hud.get_transform() * game._hud.workshop_rect().get_center())
	await _frame()
	await _panel(109, 16)
	await _panel(198, 135)
	_check("夹具有两个套件品质，翻页到第二个成品", panel.page == 1 and panel.data.products == {KIT: 2, OTHER: 1, OLD_ROTOR: 1})
	_check("套件拆解在原卖出、分页和商城入口之外", _hit(Vector2(REVIEW, 135)) and _hit(Vector2(CONFIRM, 135))
		and _hit(Vector2(198, 135)) and _hit(Vector2(142, 167)) and _fits())
	var before := sim.snapshot()
	var main := _sha(SaveManager.SAVE)
	var backup := _sha(SaveManager.BACKUP)
	_finger(REVIEW, 135)
	_finger(CONFIRM, 135, 1)
	await _frame()
	var pending: Dictionary = panel._salvage
	_check("双指先只核对精确品质单据，不拆件也不误卖", not pending.is_empty() and pending == _quote()
		and pending.get("id") == KIT and pending.get("output_id") == NORMAL_ROTOR and pending.get("output_quantity") == 1
		and _unchanged(before, main, backup) and _fits())
	if failed:
		return
	await _panel(CANCEL, 135)
	_check("取消不动成品、金钱或存档", panel._salvage.is_empty() and _unchanged(before, main, backup))
	await _panel(REVIEW, 135)
	await _panel(62, 16)
	await _panel(109, 16)
	await _panel(142, 167)
	_check("切页后可以进入独立商城，旧确认不复活", panel.mall_blueprint.active and panel._salvage.is_empty()
		and _unchanged(before, main, backup))
	await _panel(44, 167)
	await _panel(REVIEW, 135)
	sim.state.industry.products[KIT] = 1
	game._refresh_workshop()
	_finger(CONFIRM, 135)
	await _frame()
	_check("精确库存变化后旧单只可返回，无拆除或领料", panel._salvage_expired
		and not _hit(Vector2(CONFIRM, 135)) and sim.state.industry.products == {KIT: 1, OTHER: 1, OLD_ROTOR: 1}
		and _sha(SaveManager.SAVE) == main)
	await _panel(CANCEL, 135)
	sim.state.industry.products[KIT] = 2
	game._refresh_workshop()
	await _frame()
	await _panel(REVIEW, 135)
	var doomed: Dictionary = panel._salvage
	var staging := SaveManager.path(SaveManager.TEMP)
	if not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(staging) != OK:
		_check("隔离暂存故障目录可创建", false)
		return
	await _panel(CONFIRM, 135)
	var removed := DirAccess.remove_absolute(staging) == OK
	var fresh := _quote()
	_check("真正写盘失败整单回滚，仅报未拆解，并提供新签单重试", removed and _unchanged(before, main, backup)
		and panel._salvage.is_empty() and "保存失败" in panel.notice and not "已拆" in panel.notice
		and not doomed.is_empty() and not fresh.is_empty() and fresh != doomed and _hit(Vector2(REVIEW, 135)))
	if failed:
		return
	await _panel(REVIEW, 135)
	_finger(CONFIRM, 135)
	_finger(CONFIRM, 135, 1)
	await _frame()
	var after := sim.snapshot()
	_check("成功恰拆一件史诗套件，回一件普通转子，不影响其他品质", panel._salvage.is_empty()
		and panel.notice.contains("普通精密转子") and after.industry.products == {
			KIT: 1, OTHER: 1, OLD_ROTOR: 1, NORMAL_ROTOR: 1})
	_check("不返星币或原料、不改变制造发现、随机数、批次和实体", before.industry.coins == after.industry.coins
		and before.materials == after.materials and before.industry.discovered == after.industry.discovered
		and before.industry.rng == after.industry.rng and before.production == after.production
		and before.facilities == after.facilities and before.get("auxiliaries", {}) == after.get("auxiliaries", {}))
	_check("同帧二指只写一次，备份不覆盖；主档仍用当前存档格式", _sha(SaveManager.SAVE) != main
		and _sha(SaveManager.BACKUP) == main and after.schema_version == WorldState.SCHEMA_VERSION)
	var reopened := SaveManager.start_slot(1, "continue")
	_check("正式重开仍保留产出，没有二次发料", reopened.ok and not SaveManager.recovered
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
	sim.state.industry.discovered = {"factory_kit": true, "precision_rotor": true}
	sim.state.industry.products = {KIT: 2, OTHER: 1, OLD_ROTOR: 1}
	sim.state.add_materials({"metal": 4, "plastic": 3, "organic": 2})
	await _frame()
	_check("两档套件与旧转子只进隔离合成档", SaveManager.is_test_directory() and SaveManager.save(sim))
	if not failed:
		await _flow()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
