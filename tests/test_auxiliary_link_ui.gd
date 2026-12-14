extends "res://tests/test_auxiliary_ui.gd"

## W · 同一真实建台位置，走工坊触控、银行存档事务和读档。
## 可加 -- --capture。两端预置待交废品，双向交通由正式模拟生成。
func _link() -> Dictionary:
	return _station().get("link", {})


func _show_packets() -> void:
	game._open_auxiliary()
	await _frame()
	await _panel(155, 135)
	await _panel(240, 135)
	await _panel(240, 135)
	var main: Dictionary = sim.state.facilities.values()[0]
	sim.state.robot.pos = _station().port
	sim.state.add_cargo("tangled_net", 12)
	var sent := sim.submit({"type": "auxiliary", "payload": _station().unload_quote})
	sim.state.robot.pos = main.pos + Vector2.DOWN
	sim.state.add_cargo("tangled_net", 12)
	var second := sim.submit({"type": "unload_cargo", "payload": {"facility_id": main.id}})
	_check("再次付费接线后双端交料", sent.ok and second.ok and _link().connected and _link().coins == 0)
	if failed:
		return
	sim.advance_to(62)
	var panel := game._workshop
	panel.notice = ""
	game._refresh_workshop()
	await _frame()
	var original := sim.snapshot()
	var link := _link()
	_check("双向均有真实在途包，不可拆线", _fits() and panel.auxiliary.routing and link.feed.count == 6
		and link.back.count == 6 and link.remove_quote.is_empty())
	await _shot("link-transit")
	await _panel(240, 135)
	_check("在途点击拆线不改变世界", panel.auxiliary.pending.is_empty() and sim.snapshot() == original)
	panel.hide()
	sim.advance_to(88)
	await _locate(Vector2(7.5, 29.5))
	game._world_view.queue_redraw()
	await _frame()
	var marker: Dictionary = sim.query().auxiliary.link
	_check("地图沿真实路线绘制回运包", marker.path == link.path and marker.back.count == 6 and marker.back.remaining == link.ticks - 28)
	await _shot("link-map")
	sim.advance_to(650)
	game._open_auxiliary()
	await _frame()
	await _panel(155, 135)
	_check("真实满仓画面提示回运待卸", _fits() and _link().back.blocked and main.output == {"organic": 36})
	await _shot("link-blocked")


func _operate_link() -> void:
	var panel := game._workshop
	var aux = panel.auxiliary
	game._open_auxiliary()
	await _frame()
	_check("建台后保留手动页和物流入口", _active() and not aux.routing and _fits() and not _link().is_empty())
	if failed:
		return
	await _shot("link-home")
	var original := sim.snapshot()
	await _panel(155, 135)
	_check("打开物流页可查看路线与费用，余额不足无单", aux.routing and _fits() and _link().price > 0
		and _link().coins == 0 and _link().quote.is_empty())
	await _shot("link-short")
	await _panel(240, 135)
	_check("缺币点击不进入支付确认", aux.pending.is_empty() and sim.snapshot() == original)
	var cost: int = _link().price
	sim.state.industry.coins = cost + 11
	_check("有足额星币的测试夹具独立存盘", game._save_game(false))
	game._refresh_workshop()
	await _frame()
	original = sim.snapshot()
	await _shot("link-route")
	_tap(240, 135)
	_tap(240, 135, 1)
	await _frame()
	_check("同帧双指只打开价格核对，不会先付款", not aux.pending.is_empty() and aux.pending == _link().quote
		and sim.snapshot() == original and _fits())
	if failed:
		return
	await _shot("link-confirm")
	await _panel(55, 135)
	_check("取消回线路页，无扣款", aux.routing and aux.pending.is_empty() and sim.snapshot() == original)
	await _panel(240, 135)
	sim.state.industry.coins = 0
	game._refresh_workshop()
	await _frame()
	_check("核对中失去购买力，撤销旧报价", aux.pending.is_empty() and panel.notice.contains("变化"))
	sim.state.industry.coins = cost + 11
	game._refresh_workshop()
	await _frame()
	await _panel(240, 135)
	_check("接线落盘失败回滚", await _blocked(240) and not _link().connected and aux.pending.is_empty())
	await _panel(240, 135)
	_tap(240, 135)
	_tap(240, 135, 1)
	await _frame()
	_check("接线只支付一次并开启双向运输", _link().connected and _link().enabled
		and _link().coins == 11 and aux.pending.is_empty() and _fits())
	if failed:
		print(panel.notice, " ", _link())
		return
	await _shot("link-open")
	await _panel(155, 135)
	_check("暂停仍保留接线", not _link().enabled and _link().connected and _link().coins == 11 and _fits())
	await _shot("link-paused")
	var loaded := Simulation.new()
	_check("重开保留暂停与余额", SaveManager.load_into(loaded) and loaded.snapshot() == sim.snapshot()
		and not loaded.query({"kind": "auxiliary"}).link.enabled)
	await _panel(155, 135)
	_check("恢复免费", _link().enabled and _link().coins == 11)
	await _panel(240, 135)
	_check("空线拆除须二次核对", aux.removing and not aux.pending.is_empty()
		and aux.pending == _link().remove_quote and _link().connected and _fits())
	await _shot("link-remove")
	await _panel(55, 135)
	_check("取消拆除不丢线", aux.pending.is_empty() and _link().connected)
	await _panel(240, 135)
	await _panel(240, 135)
	_check("确认拆线不退款", not _link().connected and _link().coins == 11 and aux.pending.is_empty())
	await _panel(55, 135)
	_check("回到原辅助台操作页", _active() and not aux.routing and _fits())
	await _panel(155, 135)
	await _panel(45, 167)
	_check("底部回收键退出线路页并清空选择", not aux.active and not aux.routing and aux.pending.is_empty())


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
	sim.state.industry.coins = 0
	var q := sim.query({"kind": "auxiliary_quote", "request": {"action": "build", "position": _spot(), "kit": KIT}})
	var result := sim.submit({"type": "auxiliary", "payload": q})
	_check("独立建台存盘", result.ok and _station().installed and game._save_game(false))
	if not failed:
		await _operate_link()
	if not failed:
		await _show_packets()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
