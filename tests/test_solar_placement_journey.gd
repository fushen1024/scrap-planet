extends "res://tests/test_power_journey.gd"

## BF / 03.3。完整继承原 38157 空槽开局、三趟拆解、制造出售、付费建仓接线与浮航。
## 只替换装机交互，读报价挑可见落点；不直接写库存、设施、相机、坐标或解锁。
var _anchor := Vector2.INF


func _local(p: Vector2) -> Vector2:
	return game._hud.get_transform().affine_inverse() * (game.get_canvas_transform() * (p * WorldView.TILE))


func _inside(p: Vector2) -> bool:
	var size: Vector2 = game._hud.size
	# 按实际贴图和 HUD 热区判定：首岸合法点集中在本机位上下边缘。
	var box := WorldView.solar_rect(p)
	var transform := game._hud.get_transform().affine_inverse() * game.get_canvas_transform()
	var screen := transform * box
	return Rect2(Vector2.ZERO, size).encloses(screen) and not game._hud.confirm_rect().intersects(screen) \
		and not game._hud.cancel_rect().intersects(screen) and not game._hud.detail_rect().intersects(screen) \
		and not game._hud.prompt_rect().intersects(screen)


func _spot(avoid := Vector2.INF) -> Vector2:
	var at: Vector2 = game.sim.state.robot.pos.floor() + Vector2.ONE * 0.5
	for radius in range(3, 18):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var p := at + Vector2(x, y)
				if p == avoid or not _inside(p):
					continue
				if not game.sim.query({"kind": "solar_site_quote", "position": p}).is_empty():
					return p
	return Vector2.INF


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if not SaveManager.is_test_directory():
		push_error("仅测试目录允许保存截图")
		return
	var path := SaveManager.path("bf-%d-%s.png" % [image.get_width(), label])
	if image.save_png(path) != OK:
		push_error("截图保存失败：" + path)


func _site_mode() -> bool:
	return game._placing and game._hud.placing and game._layout_kind == "solar" \
		and not game._workshop.visible and not game._joystick.visible


func _no_site() -> bool:
	return not game._placing and not game._hud.placing and game._layout_kind.is_empty() \
		and game._hud.layout_confirm.is_empty() and not game._hud.layout_confirm_drawn \
		and game._world_view.layout_preview.is_empty() and game._pending_layout.is_empty() and game._joystick.visible


func _panel_back() -> bool:
	return _no_site() and game._workshop.visible and game._workshop.power.active \
		and game._workshop.power.pending.is_empty() and game._workshop.tab == 0


func _shown(p: Vector2) -> bool:
	return _site_mode() and game._pending_layout.get("payload", {}).get("position") == p \
		and game._world_view.layout_preview.get("position") == p and game._world_view.layout_preview.get("valid", false) \
		and game._hud.layout_confirm_drawn and not game._hud.layout_warning


func _install() -> bool:
	var w := game.sim.state
	var before := game.sim.snapshot()
	var revision := SaveManager._revision(1)
	var stock := w.materials.duplicate()
	var cash := w.industry.coins
	await _energy()
	await _photo("entry")
	await _panel(130, 132)
	if not _check("空槽三趟后从工坊进入太阳能选址，确认前不扣料", _site_mode()
			and game._pending_layout.is_empty() and game.sim.snapshot() == before):
		return false
	var depot: Vector2 = w.logistics.depots[0].pos
	_touch(_local(depot))
	await _draw_frame()
	if not _check("已付线路的仓库不能盖板，预览无确认键", game._hud.layout_warning
			and game._pending_layout.is_empty() and not game._hud.layout_confirm_drawn
			and game._world_view.layout_preview.get("position") == depot):
		return false
	await _photo("blocked")
	_anchor = _spot()
	if not _check("当前镜头有合法 3×3 场址", _anchor.is_finite()):
		print("robot=", w.robot.pos, " camera=", game.get_canvas_transform(), " hud=", game._hud.size)
		return false
	var confirm := game._hud.confirm_rect().get_center()
	_touch(_local(_anchor))
	_touch(confirm, 2)
	await _draw_frame()
	if not _check("同帧第二指不能确认未画出的报价", _shown(_anchor) and game.sim.snapshot() == before
			and game._pending_layout.payload.cost == {"metal": 3, "plastic": 2} and game._pending_layout.payload.power == 24):
		return false
	await _photo("preview")
	_touch(game._hud.cancel_rect().get_center())
	await _draw_frame()
	if not _check("取消回供电页，清空虚影，主备与现场均不变", _panel_back()
			and SaveManager._revision(1) == revision and game.sim.snapshot() == before):
		return false
	await _panel(130, 132)
	_touch(_local(_anchor))
	await _draw_frame()
	if not _check("再次选同一位置，核对实际坐标和成本", _shown(_anchor)):
		return false
	_touch(confirm)
	_touch(confirm, 2)
	await _draw_frame()
	var grid := _power()
	var row := SaveManager._read(1, SaveManager.SAVE)
	var a := {"version": 1, "x": int(_anchor.x), "y": int(_anchor.y)}
	print("BF SITE pos=", _anchor, " stock=", stock, " -> ", w.materials, " coins=", cash, " tick=", w.tick)
	if not _check("双触只付 3 金 2 塑，不扣币、不动货线，实际主档只记一处", _panel_back()
			and grid.installed.get("position") == _anchor and grid.installed.enabled and grid.sites.size() == 1
			and grid.supply == 120 and w.industry.coins == cash and w.material_count("metal") == stock.metal - 3
			and w.material_count("plastic") == stock.plastic - 2 and w.material_count("organic") == stock.organic
			and game.sim.snapshot().depots == before.depots and game.sim.snapshot().power.sites["1"].solar_anchor == a
			and row.power.sites["1"].solar_anchor == JSON.parse_string(JSON.stringify(a))):
		return false
	await _photo("receipt")
	await _leave()
	if not _check("原地重开选址机组和库存保持", _reopen()
			and _power().installed.get("position") == _anchor and _power().supply == 120):
		return false
	# 小地图可能遮住刚建好的机组。沿原旅程从工坊控制，实走回访时再当场点击。
	await _energy()
	var once := game.sim.snapshot()
	await _panel(130, 132)
	if not _check("机位满后不可重新进入选址", _panel_back() and once == game.sim.snapshot()):
		return false
	await _panel(254, 46, true)
	if not _check("双触关闭一次基础供电，地面太阳能独供 24", not _power().starter_enabled and _power().supply == 24):
		return false
	await _panel(258, 132)
	var off := _power()
	if not _check("现有开关仍控制同一机组，空闲双关不误报", off.supply == 0 and off.demand == 0
			and off.efficiency == 1 and off.installed.position == _anchor):
		return false
	await _leave()
	return true


func _disable_away() -> bool:
	if not await super._disable_away():
		return false
	if not _check("跨区后只剩首区电力，站号和机位保持", _power().sites.size() == 1
			and _power().sites[0].get("position") == _anchor and _power().installed.is_empty()):
		return false
	if not _check("从二区沿实际边界返回，首岸恢复相同位置", _cross(1, Vector2.LEFT)
			and _power().installed.get("position") == _anchor and _power().supply == 24):
		return false
	# 返程已通过真实世界边界；继续步行时不应出现旧闸门菜单。
	var goal := _anchor + Vector2.RIGHT * 3
	if not _check("摇杆实走回到机位附近，重开保留同一实体",
			_walk(goal) and game.sim.state.robot.pos.distance_to(goal) < 0.1 and not game._hud.is_region_open()
			and _reopen() and _power().installed.get("position") == _anchor):
		return false
	await _draw_frame()
	if not _check("确认机位在当前镜头，回访可见并仍供电", _inside(_anchor)
			and game._world_view.solar_site().get("position") == _anchor and _power().supply == 24):
		print("return=", _local(_anchor), " size=", game._hud.size)
		return false
	await _photo("return")
	_touch(_local(_anchor))
	await _draw_frame()
	return _check("回访触摸真实地面机位，回到同一控制页", _panel_back()
		and game._workshop.data.power.installed.position == _anchor)
