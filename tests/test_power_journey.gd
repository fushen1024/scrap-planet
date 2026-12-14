extends "res://tests/test_industry_journey.gd"

## 05.3 / 10.1 无注资首区：三趟拆解 → 制造、存图和出售 → 接线、浮航、装机。
## 三条作业共用同一电网。仅查询及核账读模拟数据，成功操作只走摇杆方向和界面点击。
const W := preload("res://systems/world/waterways.gd")


func _run() -> void:
	_boot()
	await _grid_story()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _power() -> Dictionary:
	return game.sim.query({"kind": "power"})


func _workbench() -> void:
	if not game._workshop.visible:
		_touch(game._hud.workshop_rect().get_center())
		await _draw_frame()


func _energy() -> void:
	await _workbench()
	await _panel(24, 16)
	await _panel(254, 167)


func _book() -> bool:
	await _panel(62, 16)
	await _panel(140, 132)
	await _panel(150, 47)
	await _panel(150, 47)
	await _panel(150, 76)
	await _panel(243, 134)
	if not _only_product("bearing"):
		return false
	await _panel(192, 16)
	await _panel(218, 46)
	await _panel(192, 16)
	await _panel(104, 16)
	await _panel(246, 134)
	var industry := game.sim.state.industry
	return industry.products.is_empty() and industry.coins >= 10 and industry.production.plans.size() == 1


func _depot() -> bool:
	var w := game.sim.state
	var cash := w.industry.coins
	var stock := w.materials.duplicate()
	await _panel(192, 16)
	await _panel(147, 16)
	await _panel(82, 131)
	if not game._placing:
		return false
	var pos := Vector2(4.5, 28.5)
	var screen := game.get_canvas_transform() * (pos * WorldView.TILE)
	_touch(game._hud.get_transform().affine_inverse() * screen)
	await _draw_frame()
	if game._pending_layout.get("payload", {}).get("position") != pos:
		print("建仓选址 ", game._pending_layout, " ", screen, " ", game.sim.query({"kind": "placement", "position": pos}))
		return false
	_touch(game._hud.confirm_rect().get_center())
	await _draw_frame()
	if w.logistics.depots.size() != 1:
		return false
	await _panel(230, 131)
	if game._pending_layout.get("payload", {}).get("price") != 5:
		return false
	_touch(game._hud.confirm_rect().get_center())
	await _draw_frame()
	return w.logistics.depots[0].connected and w.industry.coins == cash - 5 \
			and w.material_count("metal") == stock.metal - 3 and w.material_count("plastic") == stock.plastic - 2


func _grid_story() -> void:
	_tap(game._slots.seed_rect(1))
	for digit in str(SEED_A):
		_tap(game._slots.digit_rect(int(digit)))
	_tap(game._slots.seed_confirm_rect())
	var w := game.sim.state
	if not _check("空档开局，摇杆拾取、卸料与收取", SaveManager.active_slot == 1 and w.materials.is_empty()
			and w.industry.coins == 0 and w.industry.products.is_empty() and await _gather()):
		return
	await _panel(285, 15)
	if not _check("第二趟原生废品拆解完成，仍有原生物料可拾取", await _gather() and not w.wastes.is_empty()):
		return
	await _panel(285, 15)
	if not _check("第三趟攒足浮航与开工成本，保留陆地作业", await _gather() and not w.wastes.is_empty()):
		return
	print("GRID STOCK tick=", w.tick, " ", w.materials, " left=", w.wastes.size())
	if not _check("制造一件轴承、存图，卖出赚取接线费", await _book()):
		return
	if not _check("实际选址建仓，确认五格付费路线", await _depot()):
		return
	await _panel(192, 16)
	await _panel(175, 93)
	await _panel(247, 46)
	await _panel(285, 15)
	if not _check("制作浮航模块后仍有装机和产线预留的库存", w.water.equipment == 1
			and w.can_afford({"metal": 5, "plastic": 3})):
		print("剩余 ", w.materials)
		return
	# 最后一批拆解完成当步仍有负载，下一空闲步才是零需求。
	_step(Vector2.ZERO)
	var initial := _power()
	if not _check("默认基础供电 96，空闲无负载且不误报缺电", initial.get("starter_enabled") == true
			and initial.get("supply") == 96 and initial.get("demand") == 0 and initial.get("efficiency") == 1.0):
		print("供电 ", initial)
		return
	if not await _install():
		return
	if not _loads():
		_check("双场卸料", false)
		return
	if not await _third_speed() or not await _parcel():
		return
	if not _check("自然清空首区剩余废品，正常过闸并沿边界驶入二区", _boundary()):
		print("过境 ", game.sim.state.robot.pos, " ", game.sim.state.cargo)
		return
	var grid := _power()
	print("GRID AWAY ", grid.supply, " ", grid.sites)
	if not _check("二区未建站，基础 96 只计一次，首区太阳能仍贡献 24", grid.level_id == 2
			and grid.installed.is_empty() and grid.sites.size() == 1 and grid.supply == 120 and grid.starter_enabled):
		return
	if not _check("二区重开，跨区供电与账本不变", _reopen() and _power() == grid):
		return
	await _energy()
	await _photo("remote")
	_check("远区关闭基础只剩首区太阳能", await _disable_away())


func _disable_away() -> bool:
	await _panel(254, 46)
	return _power().supply == 24 and not _power().starter_enabled and _reopen() and _power().supply == 24


func _sail_to(point: Vector2) -> bool:
	for i in 200:
		var offset: Vector2 = point - game.sim.state.robot.pos
		if offset.length() < 0.075:
			_step(Vector2.ZERO)
			return true
		_step((offset * 4.0).limit_length())
	return false


func _loads() -> bool:
	var w := game.sim.state
	var f: Dictionary = w.facilities.values()[0]
	if not _pick_nearest() or w.cargo.is_empty() or not _walk(f.pos):
		return false
	_touch(game._hud.button_rect().get_center())
	if not _check("摇杆拾取陆地件并按钮卸料，首区普通处理场有货", w.cargo.is_empty() and not f.input.is_empty()):
		return false
	if not _walk(W.SHORE) or not _sail_to(Vector2(-2.5, 26.5)) or not _sail_to(W.SHORE):
		return false
	_touch(game._hud.button_rect().get_center())
	return _check("浮航驶入西河，载一只漂流桶返回水域站并卸货", w.cargo.is_empty()
			and w.water.station.input == {"wet_drum": 1})


func _start_line() -> bool:
	await _workbench()
	await _panel(192, 16)
	await _panel(225, 131)
	return game.sim.state.industry.production.running


func _leave() -> void:
	await _panel(285, 15)


func _jobs() -> Array:
	var w := game.sim.state
	return [w.facilities.values()[0].job, w.water.station.job, w.industry.production.job].duplicate(true)


func _timing(steps: int, credit: int) -> bool:
	var jobs := _jobs()
	for i in 3:
		if jobs[i].get("remaining") != [60, 60, 90][i] - steps or jobs[i].get("work_credit", 0) != credit:
			print("实际作业 ", jobs)
			return false
	return true


func _idle(ticks: int) -> bool:
	var start := game.sim.state.tick
	for i in ticks:
		_step(Vector2.ZERO)
	return game.sim.state.tick == start + ticks


func _reopen() -> bool:
	var saved := game.sim.snapshot()
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	_boot()
	_tap(game._slots.slot_rect(1))
	return not game._slots.visible and not SaveManager.recovered and SaveManager.active_slot == 1 \
			and game.sim.snapshot() == saved and int(saved.get("schema_version", 0)) >= 15


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/power-journey-" + label + ".png")


func _install() -> bool:
	var w := game.sim.state
	await _energy()
	if not _check("工坊 → 回收 → 全局供电", game._workshop.visible
			and game._workshop.data.has("power") and game._workshop.power.active):
		return false
	var original := game.sim.snapshot()
	await _panel(119, 72)
	var wind: int = game._workshop.power.selected
	await _panel(45, 72)
	await _panel(258, 132, true)
	if not _check("预览风电再切回太阳能，触碰预览不直接购买", wind == 1
			and game._workshop.power.pending.get("kind") == "solar" and game.sim.snapshot() == original):
		return false
	await _photo("preview")
	await _panel(258, 132)
	if not _check("取消安装，整个档案无扣料或新电源", original == game.sim.snapshot()
			and _power().installed.is_empty() and game._workshop.power.pending.is_empty()):
		return false
	var stock := w.materials.duplicate()
	await _panel(258, 132)
	await _panel(158, 132, true)
	var now := _power()
	if not _check("双触确认只装一台太阳能，实扣金属 3 塑料 2", now.installed.get("kind") == "solar"
			and now.sites.size() == 1 and w.material_count("metal") == stock.metal - 3
			and w.material_count("plastic") == stock.plastic - 2 and w.material_count("organic") == stock.organic):
		print("安装后 ", now)
		return false
	await _panel(254, 46, true)
	if not _check("双触只关闭一次基础供电，太阳能仍在供电", not _power().starter_enabled and _power().supply == 24):
		return false
	await _panel(258, 132)
	var off := _power()
	if not _check("全关、无负载时不误报停产", off.supply == 0 and off.demand == 0 and off.efficiency == 1):
		return false
	await _leave()
	return true


func _third_speed() -> bool:
	var w := game.sim.state
	if not _check("点击图纸启用自动轴承产线", await _start_line()):
		return false
	if not _check("全关但仍能提交作业，三条产线零进度", _idle(6) and _timing(0, 0)
			and _power().demand == 72 and _power().efficiency == 0 and w.industry.production.reserved("metal") == 2):
		print("预留 ", _power(), " ", _jobs())
		return false
	await _panel(142, 131)
	if not _check("只生产本批，不因停线按钮丢失已预留的轴承", not w.industry.production.running and _timing(0, 0)):
		return false
	await _leave()
	await _energy()
	await _photo("disabled")
	await _panel(258, 132)
	if not _idle(1):
		return false
	var powering := _power()
	if not _check("1 台太阳能带 3 线，供 24 需 72", powering.supply == 24 and powering.demand == 72
			and is_equal_approx(powering.efficiency, 1.0 / 3.0)):
		return false
	await _photo("partial")
	await _leave()
	if not _check("同一模拟步普通场、水域站、自动线均获得 333333 进度", _timing(0, 333333)):
		return false
	if not _check("v15 重开保留三线进度、供电和余数", _reopen() and _timing(0, 333333)
			and not _power().starter_enabled and _power().supply == 24):
		return false
	if not _check("再走两步均整进一格，不因读档舍入漂移", _idle(2) and _timing(1, 0)):
		return false
	if not _check("179 步仍差 1/3 格，三个作业均未结算", _idle(176) and _timing(59, 666666)):
		return false
	if not _idle(1):
		return false
	var now := game.sim.state
	var dry: Dictionary = now.facilities.values()[0]
	var wet: Dictionary = now.water.station
	var parcel: Dictionary = now.logistics.depots[0]
	print("GRID DELIVERY ", parcel, " ", dry.input, " ", wet.output)
	return _check("第 180 步双场出料，五格线路发出货包，产线仍需 30 步", dry.job.is_empty()
			and wet.job.is_empty() and wet.input.is_empty() and wet.output == {"metal": 1, "plastic": 2}
			and parcel.remaining == 30 and parcel.packet == {"metal": 2} and now.industry.production.job.remaining == 30)


func _parcel() -> bool:
	var w := game.sim.state
	await _energy()
	await _panel(258, 132)
	await _leave()
	var d: Dictionary = w.logistics.depots[0]
	var shipment: Dictionary = d.packet.duplicate()
	var unsent := w.materials.duplicate()
	var expected := unsent.duplicate()
	for key in shipment:
		expected[key] = int(expected.get(key, 0)) + int(shipment[key])
	var before: Vector2 = w.robot.pos
	var tick := w.tick
	for i in 4:
		_step(Vector2.RIGHT)
	if not _check("停电后摇杆仍能移动，在途货包仍计时", w.tick == tick + 4 and w.robot.pos != before
			and d.remaining == 26 and _power().supply == 0 and w.industry.production.job.remaining == 30):
		return false
	if not _check("第 29 步未提前到货，第 30 步到账一次，生产进度不动", _idle(25) and d.remaining == 1
			and d.packet == shipment and w.materials == unsent and _idle(1) and w.materials == expected
			and d.packet.is_empty() and w.industry.production.job.remaining == 30):
		return false
	var coins := w.industry.coins
	await _energy()
	await _panel(254, 46)
	if not _check("仅恢复基础电，供 96，原有任务恢复满速", _idle(1) and _power().supply == 96
			and _power().efficiency == 1 and _power().demand == 24):
		return false
	await _leave()
	if not _check("继续 29 步还差一步，满 30 步恰好完成一个轴承", _idle(28) and w.industry.production.job.remaining == 1
			and w.industry.products.is_empty() and _idle(1) and _only_product("bearing")
			and w.industry.production.job.is_empty()):
		return false
	expected.metal -= 2
	expected.plastic -= 1
	if not _check("轴承只实扣金属 2 塑料 1，水域材料仍在站内", w.materials == expected
			and w.water.station.output == {"metal": 1, "plastic": 2}):
		return false
	if not _check("继续等待未重复交付或重复扣预留，也未重收线路费", _idle(90) and _only_product("bearing")
			and w.materials == expected and w.industry.production.reserved("metal") == 0 and w.industry.coins == coins):
		return false
	await _energy()
	await _panel(258, 132)
	await _leave()
	return _check("恢复太阳能，供 120，重开无状态差异", _power().supply == 120 and _reopen() and _power().supply == 120)


func _boundary() -> bool:
	var w := game.sim.state
	var f: Dictionary = w.facilities.values()[0]
	var d: Dictionary = w.logistics.depots[0]
	for trip in 10:
		if w.wastes.is_empty() and w.cargo.is_empty():
			break
		for i in w.initial_waste_count:
			if not _pick_nearest():
				break
		if w.cargo.is_empty() or not _walk(f.pos):
			return false
		_touch(game._hud.button_rect().get_center())
		for i in 1200:
			if f.input.is_empty() and f.output.is_empty() and d.packet.is_empty():
				break
			_step(Vector2.ZERO)
		if not f.input.is_empty() or not f.output.is_empty() or not d.packet.is_empty():
			return false
	if not game.sim.is_gate_active() or not _walk(game.sim.gate_position(), true):
		return false
	if not game._hud.is_region_open() or game.sim.unlocked_level != 2:
		return false
	game.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	if game._hud.is_region_open() or not _follow([game.sim.gate_position()]):
		return false
	return w.wastes.is_empty() and w.cargo.is_empty() and _cross(2, Vector2.RIGHT)
