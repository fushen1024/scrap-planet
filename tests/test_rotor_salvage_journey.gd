extends "res://tests/test_industry_journey.gd"

## BA。38157 空档从拾取到拆解，不注资。唯一故障是隔离写盘临时路径被占用。
func _run() -> void:
	_boot()
	var done := await _story()
	_check("空档成品拆解旅程结束", done)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if done and not failed and passed == 13 else 1)


func _fits() -> bool:
	var panel := game._workshop
	var buttons: Array = panel._buttons
	for i in buttons.size():
		var bounds: Rect2 = buttons[i].rect
		if not Rect2(Vector2.ZERO, panel.SIZE).encloses(bounds):
			return false
		for j in i:
			if bounds.intersects(buttons[j].rect):
				return false
	return not buttons.is_empty()


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	var path := "res://dist/salvage-%s-%d.png" % [label, DisplayServer.window_get_size().x]
	if DirAccess.make_dir_recursive_absolute("res://dist") != OK or root.get_texture().get_image().save_png(path) != OK:
		_check("保存截图 " + label, false)
		return
	print("CAPTURE ", path)


func _break_save() -> bool:
	var before := game.sim.snapshot()
	var filename := SaveManager.path(SaveManager.SAVE)
	var digest := FileAccess.get_sha256(filename)
	var staging := SaveManager.path(SaveManager.TEMP)
	if not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(staging) != OK:
		return false
	await _panel(245, 135)
	var released := DirAccess.remove_absolute(staging) == OK
	return released and not digest.is_empty() and digest == FileAccess.get_sha256(filename) \
		and game.sim.snapshot() == before and game._workshop.notice.contains("保存失败")


func _story() -> bool:
	_tap(game._slots.seed_rect(1))
	for digit in str(SEED_A):
		_tap(game._slots.digit_rect(int(digit)))
	_tap(game._slots.seed_confirm_rect())
	var w := game.sim.state
	if not _check("38157 空档无成品、无材料、零币", w.world_seed == SEED_A and w.industry.coins == 0
			and w.materials.is_empty() and w.industry.products.is_empty()):
		return false
	if not _check("真实行走、拾取、回收和领取", await _gather()):
		return false
	var starting := w.materials.duplicate()
	await _panel(62, 14)
	await _panel(187, 134)
	await _panel(240, 134)
	await _panel(154, 45)
	await _panel(240, 134)
	if not _check("合金坯到精密转子实耗五金属一塑料", _only_product("precision_rotor")
			and w.material_count("metal") == starting.metal - 5 and w.material_count("plastic") == starting.plastic - 1):
		return false
	var sku: String = w.industry.products.keys()[0]
	var before := game.sim.snapshot()
	await _panel(104, 15)
	if not _check("交易页翻页、拆解和原卖按钮命中区独立", _fits()):
		return false
	await _photo("row")
	await _panel(156, 134, true)
	var panel := game._workshop
	var draft = panel.get("_salvage")
	if not _check("同帧双指只核价，品质与回收数来自当前成品", draft is Dictionary and draft.get("id") == sku
			and draft.metal == 2 and game.sim.snapshot() == before and _fits()):
		return false
	await _photo("review")
	await _panel(52, 135)
	if not _check("取消不扣件也不返料", panel.get("_salvage").is_empty() and game.sim.snapshot() == before):
		return false
	await _panel(156, 134)
	await _panel(62, 14)
	await _panel(104, 15)
	if not _check("切换页面清除未确认的拆解", panel.get("_salvage").is_empty() and game.sim.snapshot() == before):
		return false
	await _panel(156, 134)
	var lease := SaveManager.suspend(game.sim)
	game._refresh_workshop()
	await _draw_frame()
	await _panel(245, 135)
	if not _check("真实暂停让待确认票失效，旧触击不拆解也不卖货", lease.ok and panel.get("_salvage_expired")
			and game.sim.snapshot() == before and SaveManager.cancel_suspend(game.sim, lease.lease)):
		return false
	game._refresh_workshop()
	await _draw_frame()
	await _panel(245, 135)
	if not _check("恢复后不自动复活失效确认单", panel.get("_salvage_expired") and game.sim.snapshot() == before):
		return false
	await _panel(52, 135)
	await _panel(156, 134)
	if not _check("模拟保存失败，成品、材料、已发现记录和档案字节原样恢复", await _break_save()):
		return false
	await _panel(156, 134)
	await _panel(245, 135, true)
	w = game.sim.state
	if not _check("两次确认只返两份金属，无币且不返塑料", w.material_count("metal") == starting.metal - 3
			and w.material_count("plastic") == starting.plastic - 1 and w.industry.products.is_empty()
			and w.industry.coins == 0 and w.industry.rng == before.industry.rng
			and w.industry.discovered == before.industry.discovered and panel.notice.contains("金属")):
		return false
	await _photo("receipt")
	var end := game.sim.snapshot()
	print("BA SALVAGE ", sku, " ", starting, " -> ", end.materials, " coins=", w.industry.coins)
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	_boot()
	_tap(game._slots.slot_rect(1))
	return _check("同槽重开没有回退、重放或新存档协议", not SaveManager.recovered and game.sim.snapshot() == end
		and not game.sim.submit({"type": "salvage_rotor", "payload": draft}).ok
		and end.schema_version == WorldState.SCHEMA_VERSION and not end.industry.has("salvage"))
