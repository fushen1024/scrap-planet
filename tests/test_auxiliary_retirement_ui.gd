extends "res://tests/test_auxiliary_ui.gd"

## 独立合成槽；使用现有建台命令和正式工坊触点，不把预置物资算成开局。
const RETIRE_X := 271
const CONFIRM_X := 235
const ACTION_Y := 135
const CANCEL_X := 80


func _hit(x: int, y := ACTION_Y) -> bool:
	var point := Vector2(x, y)
	for button in game._workshop._buttons:
		if button.rect.has_point(point):
			return true
	return false


func _quote() -> Dictionary:
	return _station().get("retire_quote", {})


func _sha(name: String) -> String:
	var path := SaveManager.path(name)
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""


func _unchanged(snap: Dictionary, main: String, back: String) -> bool:
	return sim.snapshot() == snap and _sha(SaveManager.SAVE) == main and _sha(SaveManager.BACKUP) == back


func _fixture() -> bool:
	# 当前区域正常挂牌；测试套件、余额为明确注入，不使用真实存档。
	sim.state.industry.discovered["factory_kit"] = true
	sim.state.industry.products = {KIT: 2}
	sim.state.industry.coins = 100
	var spot := _spot()
	var quote := sim.query({"kind": "auxiliary_quote", "request": {"action": "build", "position": spot, "kit": KIT}})
	return spot.is_finite() and sim.submit({"type": "auxiliary", "payload": quote}).ok 		and _station().installed and game._save_game(false)


func _exercise() -> void:
	var panel := game._workshop
	_hud(game._hud.workshop_rect())
	await _frame()
	await _panel(262, 46)
	_check("已安装且是当前空台，旧物流和新拆台入口相互独立", _active() and _fits()
		and _hit(155) and _hit(RETIRE_X) and not _quote().is_empty())
	var snap := sim.snapshot()
	var main := _sha(SaveManager.SAVE)
	var back := _sha(SaveManager.BACKUP)
	_tap(RETIRE_X, ACTION_Y)
	_tap(CONFIRM_X, ACTION_Y, 1)
	await _frame()
	_check("同帧第二指不能确认；确认页取代动作行且不进入选址", _active() and _fits()
		and _hit(CANCEL_X) and not _hit(155) and _hit(CONFIRM_X) and not game._placing
		and game._world_view.layout_preview.is_empty() and _unchanged(snap, main, back))
	if failed:
		return
	await _panel(CANCEL_X, ACTION_Y)
	_check("取消只回手动页、不写盘、不提交", _hit(RETIRE_X) and _hit(155)
		and _unchanged(snap, main, back))

	await _panel(RETIRE_X, ACTION_Y)
	await _panel(62, 16)
	_check("换页清空确认，原确认坐标不拆台", not _active() and _unchanged(snap, main, back))
	await _panel(23, 16)
	await _panel(262, 46)
	await _panel(RETIRE_X, ACTION_Y)
	var old_quote := _quote()
	var link: Dictionary = _station().link
	_check("第二条通道通过真实命令接线", sim.submit({"type": "auxiliary", "payload": link.quote}).ok
		and _station().link.connected and _quote().is_empty())
	game._refresh_workshop()
	_tap(CONFIRM_X, ACTION_Y)
	await _frame()
	_check("刷新失效单时清热区，不能点穿到下一页", _station().installed and _station().link.connected
		and panel.notice.contains("变化") and not _hit(RETIRE_X) and _hit(155))
	await _panel(RETIRE_X, ACTION_Y)
	_check("已连线停留在辅助台，拆台按键不可用", not _hit(RETIRE_X) and not panel.auxiliary.routing
		and _station().installed and _station().link.connected)
	await _panel(155, ACTION_Y)
	await _panel(244, ACTION_Y)
	_check("已拆线与拆整台保持不同报价和确认", panel.auxiliary.routing and panel.auxiliary.removing
		and panel.auxiliary.pending.get("action") == "remove" and _station().installed)
	await _panel(244, ACTION_Y)
	_check("确认拆线之后仍有实台，链接与拆台报价独立", panel.auxiliary.routing
		and not _station().link.connected and _station().installed and _quote() != old_quote)
	await _panel(55, ACTION_Y)
	if failed:
		return
	snap = sim.snapshot()
	main = _sha(SaveManager.SAVE)
	back = _sha(SaveManager.BACKUP)
	await _panel(RETIRE_X, ACTION_Y)
	var stale := _quote()
	var staging := SaveManager.path(SaveManager.TEMP)
	if not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(staging) != OK:
		_check("创建独立临时文件阻断", false)
		return
	_tap(CONFIRM_X, ACTION_Y)
	await _frame()
	var cleared := DirAccess.remove_absolute(staging) == OK
	var fresh := _quote()
	_check("真实阻断暂存时主备和世界不变，告知未拆除且提供新单",
		cleared and _unchanged(snap, main, back) and _station().installed
		and not stale.is_empty() and not fresh.is_empty() and fresh != stale
		and "保存失败，未拆除" in panel.notice and not "已拆除" in panel.notice and _hit(RETIRE_X))
	if failed:
		return
	await _panel(RETIRE_X, ACTION_Y)
	_tap(CONFIRM_X, ACTION_Y)
	_tap(CONFIRM_X, ACTION_Y, 1)
	await _frame()
	var after := sim.snapshot()
	_check("新单两次确认只拆一次，成功后不返套件、币或材料", _active()
		and not _station().installed and not game._placing and "已拆除" in panel.notice
		# 原坐标可被恢复的建台入口占用；应断言暂无拆台报价，而非这一像素没有按钮。
		and _quote().is_empty() and panel.auxiliary.retire_review.is_empty()
		and snap.industry == after.industry and snap.materials == after.materials
		and snap.facilities == after.facilities and sim.query().auxiliary.is_empty())
	_check("主档已更新，备份仍是拆除前主档；同帧双指没有二次写入", _sha(SaveManager.SAVE) != main
		and _sha(SaveManager.BACKUP) == main)
	var reopened := SaveManager.start_slot(1, "continue")
	_check("正式再次继续未恢复已拆台，也不重新发还物资", reopened.ok and not SaveManager.recovered
		and reopened.simulation.snapshot() == after and not reopened.simulation.query({"kind": "auxiliary"}).installed)


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	var menu := game._slots
	_touch(menu.get_transform() * menu.seed_rect(1).get_center())
	await _frame()
	for digit in [3, 8, 1, 5, 7]:
		_touch(menu.get_transform() * menu.digit_rect(digit).get_center())
	_touch(menu.get_transform() * menu.seed_confirm_rect().get_center())
	game._audio_enabled = false
	game._vibration_enabled = false
	sim = game.sim
	game._hud.dismiss_guide()
	game._hud._banner_t = -1
	await _frame()
	_check("合成材料与合法台址仅写测试槽", SaveManager.is_test_directory()
		and sim.state.world_seed == 38157 and _fixture())
	if not failed:
		await _exercise()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
