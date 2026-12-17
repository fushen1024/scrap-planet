extends "res://tests/test_solar_placement_journey.gd"

## BF 界面边界夹具。只向临时槽提供原料；测试中断、失效和磁盘写失败，不代替空槽实走。
func _run() -> void:
	_boot()
	await _flow()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed != 0))


func _fits() -> bool:
	var panel := game._workshop
	var buttons: Array = panel._buttons
	for i in buttons.size():
		var rect: Rect2 = buttons[i].rect
		if not Rect2(Vector2.ZERO, panel.SIZE).encloses(rect):
			return false
		for k in i:
			if rect.intersects(buttons[k].rect):
				return false
	return not buttons.is_empty()


func _select(p: Vector2) -> bool:
	if not game._workshop.visible:
		await _energy()
	await _panel(130, 132)
	if not _site_mode():
		return false
	_touch(_local(p))
	await _draw_frame()
	return _shown(p)


func _flow() -> void:
	if not _check("临时目录的真实选档页", SaveManager.is_test_directory() and game._slots.visible):
		return
	_tap(game._slots.seed_rect(1))
	for digit in str(SEED_A):
		_tap(game._slots.digit_rect(int(digit)))
	_tap(game._slots.seed_confirm_rect())
	await _energy()
	await _panel(130, 132)
	if not _check("无料不可进入选址，按钮不重叠", _panel_back() and _fits()):
		return
	await _leave()
	game.sim.state.add_materials({"metal": 9, "plastic": 6})
	if not _check("真实测试槽写入预备材料", SaveManager.save(game.sim)):
		return
	await _energy()
	var before := game.sim.snapshot()
	var p := _spot()
	var next := _spot(p)
	if not _check("镜头内可选两个不同场址", p.is_finite() and next.is_finite() and _fits()):
		print("robot=", game.sim.state.robot.pos, " first=", p, " next=", next)
		return
	await _panel(115, 72)
	await _panel(130, 132)
	_check("风电不开放太阳能选址", _panel_back() and game._workshop.power.selected == 1)
	await _panel(45, 72)
	await _panel(258, 132)
	_check("既有附场预览保留，需再确认才付款", game._workshop.power.pending.get("kind") == "solar"
		and _fits() and before == game.sim.snapshot())
	await _panel(258, 132)
	if not _check("取消旧预览后独立进入选址", await _select(p)):
		return
	var confirm := game._hud.confirm_rect().get_center()
	_touch(_local(next))
	_touch(confirm, 2)
	await _draw_frame()
	_check("已画旧单切新点同帧双指仍不扣", _shown(next) and before == game.sim.snapshot())
	_touch(game._hud.prompt_rect().get_center())
	_touch(game._hud.detail_rect().get_center())
	_check("点提示或详情不穿透地面", _shown(next))
	_touch(_local(game.sim.state.robot.pos))
	await _draw_frame()
	_touch(confirm)
	_check("非法位置覆盖原单后不能付费", _site_mode() and game._pending_layout.is_empty()
		and game._hud.layout_warning and game.sim.snapshot() == before)
	game.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await _draw_frame()
	if not _check("系统返回供电页，不残留任何放置状态", _panel_back() and before == game.sim.snapshot()):
		return
	if not _check("再次进入后，点选出有效单", await _select(p)):
		return
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_touch(confirm)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	game._process(0.0)
	await _draw_frame()
	if not _check("失焦即废单，同钟恢复不弹旧页面", _no_site() and not game._workshop.visible
			and not game._slots.visible and game.sim.snapshot() == before):
		return
	if not _check("失焦后可再次选址", await _select(p)):
		return
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	_touch(confirm)
	game.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	game._process(0.0)
	await _draw_frame()
	if not _check("同钟后台恢复也不能确认旧单", _no_site() and not game._workshop.visible
			and not game._slots.visible and game.sim.snapshot() == before):
		return
	if not _check("失败回滚夹具只在临时目录阻塞写盘", await _select(p) and SaveManager.is_test_directory()
			and DirAccess.make_dir_absolute(SaveManager.path(SaveManager.TEMP)) == OK):
		return
	var rev := SaveManager._revision(1)
	_touch(confirm)
	await _draw_frame()
	_check("保存失败回供电页，世界、库存和主备不变", _panel_back() and game._workshop.notice.contains("保存失败")
		and rev == SaveManager._revision(1) and game.sim.snapshot() == before)
	if not _check("解除阻塞后可重新报价", DirAccess.remove_absolute(SaveManager.path(SaveManager.TEMP)) == OK
			and await _select(p)):
		return
	game._open_slots()
	await _draw_frame()
	_check("打开选档即废单，选档层独占输入", game._slots.visible and _no_site() and not game._workshop.visible)
	_tap(game._slots.slot_rect(2))
	await _draw_frame()
	if not _check("新槽无旧报价和安装，旧槽主档保留", SaveManager.active_slot == 2 and _no_site()
			and not game._workshop.visible and _power().sites.is_empty()
			and SaveManager._read(1, SaveManager.SAVE).power.sites.is_empty()):
		return
	game._open_slots()
	_tap(game._slots.slot_rect(1))
	await _draw_frame()
	if not _check("重进原槽先核实同一进度，才重新签发", before == game.sim.snapshot() and await _select(p)):
		return
	var main := SaveManager.path(SaveManager.SAVE)
	var text := FileAccess.get_file_as_string(main)
	var file := FileAccess.open(main, FileAccess.WRITE) if SaveManager.is_test_directory() else null
	if not _check("只在临时主档加入一个换行", file != null and not text.is_empty() and file.store_string(text + "\n")):
		return
	file.close()
	rev = SaveManager._revision(1)
	_touch(confirm)
	await _draw_frame()
	_check("主档同一步异字节不覆写，废单回选档", game._slots.visible and _no_site() and not game._workshop.visible
		and game.sim.snapshot() == before and SaveManager._revision(1) == rev)
