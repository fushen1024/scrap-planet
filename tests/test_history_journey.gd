extends "res://tests/test_biome_journey.gd"

## 10.2：全新种子槽、跳过和恢复教学、实绩单次记录、跨岸与离线提交。
## 行走只发摇杆方向，菜单使用正式输入。只在独立测试槽拨动 6 秒时钟。
const CLOCK := 1700000000
var _first_pick := -1
var _notes := {}


func _run() -> void:
	_boot()
	var ready := await _history()
	_check("真实入门、生产、交易和跨区旅程走到底", ready)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if ready and failed == 0 else 1)


func _journal() -> Dictionary:
	return game.sim.query({"kind": "journal"})


func _entry(id: String) -> Dictionary:
	return _journal().get("entries", {}).get(id, {})


func _step(direction: Vector2) -> void:
	super(direction)
	if _first_pick < 0 and not game.sim.state.cargo.is_empty():
		_first_pick = game.sim.state.tick


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/history-journey-" + label + ".png")


func _record(id: String, tick: int, zone: int, clear := 0, visited := 1) -> bool:
	var expected := {"tick": tick, "level_id": zone, "visited_mask": visited, "cleared_mask": clear}
	print("HISTORY ", id, " got=", _entry(id), " expected=", expected)
	if _notes.has(id) or _entry(id) != expected:
		return false
	_notes[id] = expected
	return _journal().entries == _notes


func _same_play(before: Dictionary) -> bool:
	var after := game.sim.snapshot()
	var old := before.duplicate(true)
	after.erase("journal")
	old.erase("journal")
	return after == old


func _guide(page: String) -> bool:
	var panel := game._workshop
	var guide = panel.get("guide")
	return panel.visible and guide != null and guide.active and guide.page == page \
			and panel.data.get("journal", {}) == _journal()


func _book() -> bool:
	if game._workshop.visible:
		return false
	if not game._hud.is_region_open():
		_touch(Vector2(game._hud.size.x - 26, 62))
		await _draw_frame()
	if not game._hud.is_region_open():
		return false
	_touch(game._hud.planet_rect().get_center())
	await _draw_frame()
	await _panel(261, 13)
	var guide = game._workshop.get("guide")
	if guide == null or not guide.active:
		return false
	return _guide(guide.page)


func _leave() -> bool:
	await _panel(116, 16)
	if not _guide("abilities"):
		return false
	await _panel(257, 167)
	return not game._workshop.visible and not game._joystick._active and game.sim._move_input == Vector2.ZERO


## 测试旅程仍经局内选项返回选档；大图控制必须在实际绘制后点击。
func _switch_menu() -> bool:
	for i in 2:
		if not game._workshop.visible:
			break
		game.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
		await _draw_frame()
	if game._workshop.visible:
		return false
	var hud := game._hud
	_touch(Vector2(hud.size.x - 26, 62))
	await _draw_frame()
	if not hud.atlas_interactive() or not hud._atlas.button(&"menu").has_area():
		return false
	_touch(hud._atlas.button(&"menu").get_center())
	await _draw_frame()
	if not hud._menu_rect(3).has_area():
		return false
	_touch(hud._menu_rect(3).get_center())
	await _draw_frame()
	return game._slots.visible


func _lesson() -> bool:
	_tap(game._slots.slot_rect(1))
	source_slot = SaveManager.path(SaveManager.SAVE)
	if not await _switch_menu():
		return false
	source_digest = FileAccess.get_sha256(source_slot)
	_tap(game._slots.seed_rect(2))
	for digit in str(SITE_SEED):
		_tap(game._slots.digit_rect(int(digit)))
	_tap(game._slots.seed_confirm_rect())
	await _draw_frame()
	var start := game.sim.snapshot()
	var j := _journal()
	if not _check("另开 38157 号空槽，从零启用引导，未强制拦截移动", not game._slots.visible
			and not game._workshop.visible and j.get("world_seed") == SITE_SEED and j.get("guide_enabled") == true
			and j.entries.is_empty() and j.archive.is_empty() and game.sim.state.materials.is_empty()
			and j.abilities == {"salvage": true, "mechanics": false, "industry": false, "ecology": false, "rebirth": false}
			and game.sim.state.industry.coins == 0 and start.tick == 0):
		print("新档记录 ", j)
		return false
	if not _check("星球页进入首步教学，浏览不记伪成就", await _book() and _guide("tutorial")
			and game._workshop.get("guide").step == 0 and game.sim.snapshot() == start):
		return false
	await _photo("welcome")
	await _panel(257, 167)
	await _panel(257, 167)
	if not _check("可逐页查看到第三步，尚未完成的动作不因翻页解锁", _guide("tutorial")
			and game._workshop.get("guide").step == 2 and game.sim.snapshot() == start):
		return false
	await _panel(155, 167)
	if not _check("从第三步回到第二步", _guide("tutorial") and game._workshop.get("guide").step == 1):
		return false
	await _photo("step")
	await _panel(53, 167)
	if not _check("主动跳过，转到能力页，不发物资、资金或成就", _guide("abilities")
			and not _journal().guide_enabled and _journal().entries.is_empty() and _same_play(start)):
		return false
	await _photo("skipped")
	if not _check("跳过后退出，重开仍关闭且没有遮挡", await _leave() and _reopen() and not _journal().guide_enabled
			and not game._workshop.visible and _same_play(start)):
		return false
	if not _check("未开启教学时真实首件吸附照样记入当时地图", _pick_nearest() and _first_pick > 0
			and _record("waste_collected", _first_pick, 1) and not game.sim.state.cargo.is_empty()):
		return false
	var loaded := game.sim.snapshot()
	if not _check("带货重开，记录和教学偏好仍在且能重新进入", _reopen() and _journal().entries == _notes
			and not _journal().guide_enabled and await _book()):
		return false
	await _panel(41, 16)
	await _panel(53, 167)
	if not _check("重新启用引导回到第一节，不重置货物、地图、时钟或实绩", _journal().guide_enabled
			and _guide("tutorial") and game._workshop.get("guide").step == 0
			and _journal().entries == _notes and _same_play(loaded)):
		return false
	return _check("开启后再次重开偏好保留", await _leave() and _reopen() and _journal().guide_enabled
			and _journal().entries == _notes and _same_play(loaded))


func _collect_and_trade() -> bool:
	var w := game.sim.state
	var f: Dictionary = w.facilities.values()[0]
	if not _walk(f.pos):
		return false
	_touch(game._hud.button_rect().get_center())
	if not _check("现场卸货登记当步，不把等待加工视为完成", w.cargo.is_empty() and not f.input.is_empty()
			and _record("cargo_unloaded", w.tick, 1)):
		return false
	for i in 600:
		if not f.output.is_empty():
			break
		_step(Vector2.ZERO)
	if not _check("实际出料才登记首批，未点击收取不代记", not f.output.is_empty()
			and _record("batch_completed", w.tick, 1)):
		return false
	for i in 600:
		if f.input.is_empty():
			break
		_step(Vector2.ZERO)
	_touch(game._hud.workshop_rect().get_center())
	await _draw_frame()
	await _panel(254, 117, true)
	if not _check("工坊收取入库双触只记一次", f.output.is_empty() and not w.materials.is_empty()
			and _record("output_collected", w.tick, 1)):
		return false
	if not _check("摇杆清完首岸 36 件，之前四项的地图和时间不随重复操作变化", await _clear_land()
			and w.materials == {"metal": 30, "plastic": 18, "organic": 24} and _journal().entries == _notes):
		print("首岸记录 ", _journal())
		return false
	if not _check("出售三份金属共 9 币，仅一条真实交易记录", await _sell(3) and cash == 9
			and _record("manual_sale", w.tick, 0, 1)):
		return false
	if not _check("以 8 币买草种，不冒记播种实绩", await _garden() and await _buy(false, 0, 1, 8)
			and cash == 1 and _journal().entries == _notes):
		return false
	if not _check("真正播种才记录生态实绩", await _plant(false, 0, 1) and _record("species_introduced", w.tick, 1, 1)):
		return false
	await _shut()
	if not await _book():
		return false
	await _panel(190, 16)
	if not _check("成就页按六个实绩展示，未达信息不计入", _guide("achievements") and _notes.size() == 6):
		return false
	await _photo("earned")
	return await _leave()


func _production() -> bool:
	var w := game.sim.state
	_touch(game._hud.workshop_rect().get_center())
	await _draw_frame()
	await _panel(62, 16)
	await _panel(139, 134)
	await _panel(148, 48)
	await _panel(148, 48)
	await _panel(148, 76)
	await _panel(240, 134)
	if not _check("手动轴承登记一次，不增加资金或自动生产勋章", _only_product("bearing")
			and w.industry.coins == 1 and _record("manufactured", w.tick, 0, 1)):
		return false
	await _panel(192, 16)
	await _panel(218, 46)
	await _panel(225, 131)
	await _shut()
	_step(Vector2.ZERO)
	if not _check("开启自动生产，剩 89 步不能提前记章", w.industry.production.job.get("remaining") == 89
			and _journal().entries == _notes):
		return false
	if not _check("真实在线等待至差 20 步，候选首片将跨过首件完成时刻", _sim_time(69)
			and w.industry.production.job.get("remaining") == 20 and _journal().entries == _notes and await _switch_menu()):
		return false
	return await _offline(w.tick)


func _offline(start: int) -> bool:
	var path := SaveManager.path(SaveManager.SAVE)
	var digest := FileAccess.get_sha256(path)
	var menu = game._slots
	var state := game.sim.snapshot()
	if not SaveManager.set_test_time(CLOCK + 6):
		return false
	_tap(menu.slot_rect(2))
	await _draw_frame()
	game._process(1.0 / 60.0)
	if not _check("离线候选已实得首件，但当前世界和磁盘均未授章", menu.offline.phase == "running"
			and menu.offline.completed_ticks >= 20 and menu._job._candidate.snapshot().journal.entries.auto_finished.tick == start + 20
			and game.sim.snapshot() == state and FileAccess.get_sha256(path) == digest):
		return false
	_tap(menu.offline_cancel_rect())
	await _draw_frame()
	if not _check("取消离线事务也无章、无成品，源档不动", menu.offline.phase == "" and _journal().entries == _notes
			and game.sim.snapshot() == state and FileAccess.get_sha256(path) == digest):
		return false
	_tap(menu.slot_rect(2))
	await _draw_frame()
	for i in 100:
		if menu.offline.phase != "running":
			break
		game._process(1.0 / 60.0)
	var disk: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not _check("正式落盘后两件成品只留首件当步，离线报告不加奖励", menu.offline.phase == "done"
			and menu.offline.report.produced == 2 and menu.offline.report.coin_delta == 0 and disk.tick == start + 180
			and disk.journal.entries.auto_finished.tick == start + 20 and _record("auto_finished", start + 20, 0, 1)):
		print("离线结果 ", disk.get("journal"), " ", menu.offline.report)
		return false
	await _draw_frame()
	_tap(menu.offline_accept_rect())
	await _draw_frame()
	var w := game.sim.state
	if not _check("三件总耗 6/3，余料 21/15 中预留 2/1，无隐性奖励", not menu.visible and w.industry.coins == 1
			and w.materials == {"metal": 21, "plastic": 15, "organic": 24} and _journal().entries == _notes
			and w.industry.production.job.get("remaining") == 20 and w.industry.production.reserved("metal") == 2
			and w.industry.production.reserved("plastic") == 1):
		print("库存 ", w.materials)
		return false
	return _check("同秒重开没有第二笔，也没有新增历史", _reopen() and _journal().entries == _notes
			and not game._slots.visible and game.sim.state.tick == start + 180)


## 使用实际地图引路和角色位移，跨属地后重新读取已换锚点的路线，绝不改坐标。
func _drive_east() -> bool:
	await _shut()
	var hud := game._hud
	_touch(Vector2(hud.size.x - 26, 62))
	await _draw_frame()
	if not hud.atlas_interactive() or not hud._atlas.button(&"places").has_area():
		return false
	# 选择真实绘制的地名辅助控件，而不是假定缩放/聚合后的标记必可独立点击。
	_touch(hud._atlas.button(&"places").get_center())
	await _draw_frame()
	if not hud._atlas.button(&"next").has_area():
		return false
	_touch(hud._atlas.button(&"next").get_center())
	await _draw_frame()
	if hud._atlas.selected != 1 or not hud.route_action_rect(1).has_area():
		return false
	var before := game.sim.snapshot()
	_touch(hud.route_action_rect(1).get_center())
	await _draw_frame()
	if not hud.atlas_interactive() or game.sim.snapshot() != before or not hud.route_action_rect(0).has_area():
		return false
	_touch(hud.route_action_rect(0).get_center())
	if hud.is_region_open() or game._world_view.navigation.is_empty():
		return false
	for leg in 4:
		var origin := game.sim.state.level_id
		var path := game._world_view.navigation.duplicate()
		for point: Vector2 in path:
			for tick in 100:
				if game.sim.query({"kind": &"visited"}).has(2) or game.sim.state.level_id != origin:
					break
				var diff := point - Vector2(game.sim.state.robot.pos)
				if diff.length() < 0.075:
					break
				if tick == 99:
					return false
				_step((diff * 4.0).limit_length())
			if game.sim.query({"kind": &"visited"}).has(2):
				_step(Vector2.ZERO)
				return game.sim.state.level_id == 2 and game.sim.query({"kind": &"waypoints"}).has(2)
			if game.sim.state.level_id != origin:
				break
		if game.sim.state.level_id == origin:
			return false
	return false


func _east() -> bool:
	if not _check("沿实际引路驾入未访东岸，首遇地图不随回访或新增区域改写", await _drive_east()
			and _journal().entries == _notes and _journal().archive.is_empty()):
		print("东岸记录 ", _journal())
		return false
	if not _check("再拾东岸废品不重置第一枚勋章", _pick_nearest() and game.sim.state.used_capacity() > 0
			and _journal().entries == _notes and _entry("waste_collected").visited_mask == 1):
		return false
	var saved := game.sim.snapshot()
	# v3 跨区实驾后的计时器只经过正常 JSON 往返，其他状态仍逐键精确比较。
	saved.buff_timer = JSON.parse_string(JSON.stringify(saved.buff_timer, "", true, true))
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	_boot()
	_tap(game._slots.slot_rect(2))
	var reopened := not game._slots.visible and not SaveManager.recovered and SaveManager.active_slot == 2 \
		and game.sim.snapshot() == saved and int(saved.get("schema_version", 0)) >= 16 \
		and FileAccess.get_sha256(source_slot) == source_digest
	if not _check("东岸带货读档仍有八个唯一实绩，能力和成就均可查看", reopened and _journal().entries == _notes
			and _notes.size() == 8 and _journal().guide_enabled and await _book()):
		return false
	await _panel(116, 16)
	if not _check("已开能力由事实决定，无独立点数", _guide("abilities") and _journal().abilities == {
			"salvage": true, "mechanics": false, "industry": true, "ecology": true, "rebirth": false}):
		return false
	await _panel(38 + 59 * 2, 68)
	await _photo("east")
	await _panel(190, 16)
	for i in 2:
		await _panel(155, 167)
	if not _check("东岸手册可回看自动产出首达步数", _guide("achievements") and game._workshop.get("guide").sheet == 2):
		return false
	await _photo("offline")
	print("HISTORY EAST ", game.sim.state.tick, " ", _journal())
	if not _check("查看手册不修改场景、档案、钱或货", _guide("achievements")
			and game.sim.snapshot() == saved and await _leave()):
		return false
	return _check("关闭继续真实操作，一号独立存档字节不动", _sim_time(1)
			and _journal().entries == _notes and FileAccess.get_sha256(source_slot) == source_digest)


func _history() -> bool:
	if not await _lesson() or not await _collect_and_trade():
		return false
	if not await _production():
		return false
	return await _east()
