extends "res://tests/test_auxiliary_ui.gd"

## AJ 触屏、旧回调、存储故障。仅夹具给出初始套件和星币，余下操作走实际界面。
const SITE := Vector2(12.5, 31.5)
const DEST := Vector2(14.5, 26.5)


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	var opened := SaveManager.start_slot(1, "new", 38157)
	game._start_session(opened.simulation)
	game._audio_enabled = false
	game._vibration_enabled = false
	sim = game.sim
	game._hud.dismiss_guide()
	game._hud._banner_t = -1
	await _frame()
	await _locate(Vector2(7.5, 29.5))
	sim.state.industry.discovered["factory_kit"] = true
	sim.state.industry.products = {KIT: 1}
	sim.state.industry.coins = 100
	var q := sim.query({"kind": "auxiliary_quote", "request": {"action": "build", "position": SITE, "kit": KIT}})
	_check("同区只有一件套件，落地并存盘", sim.submit({"type": "auxiliary", "payload": q}).ok
		and _station().installed and game._save_game(false))
	if not failed:
		await _gate()
	if not failed:
		await _change_site()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _enabled(x: int, y: int) -> bool:
	return game._workshop._buttons.any(func(item): return item.rect.has_point(Vector2(x, y)))


func _gate() -> void:
	var panel := game._workshop
	_hud(game._hud.workshop_rect())
	await _frame()
	_check("无专线时主场可迁", panel.visible and _enabled(43, 94) and not panel.data.get("auxiliary_bound", false))
	var move := sim.query({"kind": "auxiliary_quote", "request": {"action": "move", "position": DEST}})
	var connect: Dictionary = _station().link.quote
	var ok: bool = sim.submit({"type": "auxiliary", "payload": connect}).ok
	# 未刷新屏幕前点旧按钮。不能只在绘制时禁用。
	await _panel(43, 94)
	_check("旧主场按钮遇新接线，实时复核并说明停发拆线", ok and not game._placing
		and panel.visible and panel.notice.contains("辅助台") and panel.notice.contains("拆线"))
	if failed:
		return
	_check("已连接即使无货，不能复用迁址报价", not move.is_empty()
		and not sim.submit({"type": "auxiliary", "payload": move}).ok and _station().link.connected)
	panel.notice = ""
	game._refresh_workshop()
	await _frame()
	_check("回收页据实禁用主场迁址", panel.data.get("auxiliary_bound", false)
		and not _enabled(43, 94) and _fits())
	await _shot("aj-bound")
	await _panel(262, 46)
	await _panel(155, 135)
	await _panel(155, 135)
	var stale := sim.query({"kind": "auxiliary_quote", "request": {"action": "move", "position": DEST}})
	_check("暂停不等于断开，不授权迁台", _station().link.connected and not _station().link.enabled
		and stale.is_empty() and _station().get("move_reason") == &"connected")
	await _panel(45, 167)
	_check("暂停专线仍锁主场", panel.data.get("auxiliary_bound", false) and not _enabled(43, 94))
	await _panel(262, 46)
	await _panel(155, 135)
	await _panel(240, 135)
	await _panel(240, 135)
	await _panel(45, 167)
	_check("真拆线后主场迁址入口恢复，不退币", not _station().link.connected and _enabled(43, 94)
		and not panel.data.get("auxiliary_bound", true) and sim.state.industry.coins == 100 - connect.price)
	await _panel(43, 94)
	_check("主场可重新进入选址", game._layout_kind == "move_facility")
	_hud(game._hud.cancel_rect())
	await _frame()


func _change_site() -> void:
	var p := DEST
	var panel := game._workshop
	var before := sim.snapshot()
	var quote := sim.query({"kind": "auxiliary_quote", "request": {"action": "move", "position": p}})
	game._open_auxiliary()
	await _frame()
	await _panel(155, 135)
	_check("无额外套件也显示迁址", panel.auxiliary.routing and not quote.is_empty() and _enabled(155, 135)
		and _fits() and sim.state.industry.products.is_empty())
	if failed:
		return
	await _shot("aj-ready")
	var ticket := sim.state.reserve_batch({"tangled_net": 1}, sim.state.auxiliary._sites["1"])
	await _panel(155, 135)
	_check("旧迁台按钮遇新交料预留，不进入无效选址", ticket.ticket > 0 and not game._placing
		and _active() and panel.notice.contains("交料") and not _enabled(155, 135))
	sim.state.cancel_batch(ticket.ticket)
	game._refresh_workshop()
	await _frame()
	await _panel(155, 135)
	await _ground(SITE)
	_check("原址提示改选，无法提交", game._placing and game._hud.layout_warning and game._pending_layout.is_empty())
	_touch(game.get_canvas_transform() * (p * WorldView.TILE))
	_hud(game._hud.confirm_rect(), 1)
	_check("报价未绘制，不因双指误迁", game._placing and sim.snapshot() == before)
	await _frame()
	_check("地图实价与新台口相符，标明重新接线另付", game._pending_layout.get("payload") == quote
		and game._hud.layout_confirm_drawn and game._hud.layout_detail.contains("另")
		and game._hud.layout_confirm.contains("免费"))
	await _shot("aj-preview")
	_hud(game._hud.cancel_rect())
	await _frame()
	_check("取消无变化并返回台页", _active() and not game._placing and before == sim.snapshot())
	for fault in [true, false]:
		await _panel(155, 135)
		await _panel(155, 135)
		await _ground(p)
		if fault:
			_check("写盘失败，原存档字节与内存位置均回滚", await _blocked() and _station().position == SITE)
		else:
			await _confirm()
	_check("双触后只迁一次，主场、套件、余额不变", _active() and not game._placing
		and panel.notice.contains("已迁") and _station().position == p and not _station().link.connected
		and sim.snapshot().facilities == before.facilities and sim.snapshot().industry == before.industry
		and sim.query().auxiliary.port == p + Vector2.DOWN and _fits())
	await _shot("aj-done")
	var loaded := Simulation.new()
	_check("同槽重开保留新址与身份", SaveManager.load_into(loaded) and loaded.snapshot() == sim.snapshot()
		and loaded.query({"kind": "auxiliary"}).id == quote.facility_id)
	var line: Dictionary = _station().link
	await _panel(155, 135)
	await _panel(240, 135)
	_check("新址接线独立核价", panel.auxiliary.pending == line.quote
		and line.path.back() == p + Vector2.DOWN and not _station().link.connected and _fits())
	await _panel(240, 135)
	_check("重新确认后只扣新线路费一次", _station().link.connected
		and sim.state.industry.coins == line.coins - line.price)
