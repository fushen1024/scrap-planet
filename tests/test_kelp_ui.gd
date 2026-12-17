extends "res://tests/test_biome_journey.gd"

## 复用西岸实驾起步。海藻产自实际首次清理、投放和生长，所有正向操作走触屏。
func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	if label in ["gear", "polluted", "dive", "sea"]:
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	var filename := "res://dist/kelp-ui-%s-%d.png" % [label, DisplayServer.window_get_size().x]
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _bed() -> Dictionary:
	return game.sim.query({"kind": "kelp"})


func _hud_bed() -> bool:
	var hud := game._hud
	var center: Vector2 = hud.size - Vector2(44, 21)
	if not hud.kelp_rect().has_point(center):
		return false
	_touch(center)
	await _draw_frame()
	return game._workshop.visible and game._workshop.ecology.west and game._workshop.ecology.service == "kelp"


func _blocked() -> bool:
	var before := game.sim.snapshot()
	var staging := SaveManager.path(SaveManager.TEMP)
	if not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(staging) != OK:
		return false
	await _panel(250, 135, true)
	DirAccess.remove_absolute(staging)
	return game._workshop.notice.contains("保存失败") and game.sim.snapshot() == before


func _navigate() -> bool:
	var panel := game._workshop
	if not await _wet_garden():
		return false
	await _photo("entry")
	await _panel(155, 135, true)
	if not _check("西水原空位为近海藻床入口，陆地纤维和精制入口独立", panel.ecology.service == "kelp"
			and panel.data.ecology.west_water.get("kelp") == _bed() and _bed().reason == &"ecology_incomplete"):
		print("入口 ", panel.ecology.service, " ", panel.data.ecology.west_water.get("kelp"), " ", _bed())
		return false
	var before := game.sim.snapshot()
	await _panel(52, 135)
	await _panel(152, 135)
	await _panel(250, 135)
	if not _check("苗种未成熟，不能追踪、采收或卖出；原废货舱不含海藻", panel.visible
			and game.sim.snapshot() == before and game._hud.kelp.is_empty() and _bed().stored == 0):
		return false
	await _photo("young")
	await _shut()
	if not _check("正常等待 180 秒达到 9 藻 4 叶 4 鱼，岸上只有坐标无采收报价", _sim_time(5400)
			and _numbers(_view(true), "quantity") == [9, 4, 4] and _bed().available and not _bed().ready
			and _bed().quote.is_empty() and _bed().reason == &"out_of_range" and await _wet_garden()):
		print("实际种群 ", _numbers(_view(true), "quantity"), " ", _bed())
		return false
	await _panel(155, 135)
	before = game.sim.snapshot()
	await _panel(250, 135)
	if not _check("陆地远程不代采", game.sim.snapshot() == before and _bed().surplus == 3):
		return false
	await _photo("shore")
	var goal: Vector2 = _bed().target
	await _panel(52, 135)
	if not _check("追踪仅标点；不瞬移、发物或激活返航", not panel.visible and game._hud.kelp.target == goal
			and not game._to_dock and game._world_view.navigation.is_empty() and game.sim.snapshot() == before):
		return false
	_touch(game._hud.kelp_rect().get_center())
	await _draw_frame()
	await _panel(52, 135)
	if not _check("岸上通过提示可重新进入，取消追踪不影响种群", panel.visible
			and game._hud.kelp.is_empty() and game.sim.snapshot() == before):
		return false
	await _panel(52, 135)
	var w := game.sim.state
	var route: Dictionary = w.water.route_to_station(game.sim.map, goal, w.robot.radius)
	if route.is_empty():
		return false
	var path: Array = route.path.duplicate()
	path.reverse()
	path.append(goal)
	if not _follow(path.slice(0, 8)):
		return false
	game._update_camera(true)
	await _photo("tracking")
	if not _check("循真实水道抵达近海目标，没有自动采收", _follow(path.slice(8))
			and w.water.form(w.robot.pos) == W.SURFACE and w.water.area(w.robot.pos) == "近海"
			and _bed().ready and _bed().stored == 0 and not _bed().quote.is_empty() and game._hud.kelp.ready):
		print("实驾 ", w.robot.pos, " ", _bed())
		return false
	game._update_camera(true)
	await _photo("arrived")
	var expected := game._ui_point(game.get_canvas_transform() * (goal * WorldView.TILE))
	return _check("视口标注与种群实际锚点一致，右下按钮打开现场页面", game._hud.kelp_mark.distance_to(expected) < 0.1
			and await _hud_bed())


func _cut() -> bool:
	var goal: Vector2 = _bed().target
	var population: int = _bed().population
	await _photo("ready")
	if not _check("采收保存失败则完整退回，不减株、不发货", await _blocked()):
		return false
	await _panel(250, 135, true)
	var info := _bed()
	if not _check("双指实采一次，撤标、更换目标，扣一株、入一份材料，不改原废", info.population == population - 1
			and info.target != goal and info.stored == 1 and game.sim.state.material_count("kelp_biomass") == 1
			and game._workshop.notice.contains("海藻") and game._hud.kelp.is_empty()
			and game.sim.state.cargo.is_empty() and game.sim.state.water.taken.size() == 23):
		return false
	await _photo("cut")
	await _panel(152, 135, true)
	var pending: Dictionary = game._workshop.ecology.kelp.pending
	if not _check("核价不出售，重开保留海藻、清空挂单和追踪，不接受旧会话", pending == info.sale_offer.quote
			and not pending.is_empty() and _reopen() and _bed().stored == 1 and _reject(pending)
			and game._hud.kelp.is_empty() and await _hud_bed() and game._workshop.ecology.kelp.pending.is_empty()):
		return false
	return true


func _sale() -> bool:
	var panel := game._workshop
	var kelp = panel.ecology.kelp
	var before := game.sim.snapshot()
	await _panel(152, 135)
	var first: Dictionary = _bed().sale_offer
	if not _check("核对园艺商会的到港或远程实价", kelp.pending == first.quote and first.available == 1
			and first.price == (4 if first.docked else 3) and game.sim.snapshot() == before):
		return false
	await _photo("confirm")
	await _panel(52, 135)
	if not _check("取消核价，回到藻床，不误触追踪或成交", kelp.pending.is_empty() and panel.visible
			and game._hud.kelp.is_empty() and game.sim.snapshot() == before):
		return false
	await _panel(152, 135)
	if not _sim_time(M.VISIT_TICKS - game.sim.state.tick % M.VISIT_TICKS):
		return false
	before = game.sim.snapshot()
	await _panel(250, 135, true)
	if not _check("跨轮清空旧报价，旧确认位置不能顺带触发采藻", kelp.pending.is_empty() and kelp.expired
			and _bed().sale_offer.price != first.price and game.sim.snapshot() == before):
		return false
	await _photo("expired")
	await _panel(152, 135)
	if not _check("新报价写盘失败保留库存与币，必须重新核价", await _blocked() and kelp.pending.is_empty()):
		return false
	await _panel(152, 135, true)
	var actual: Dictionary = _bed().sale_offer
	await _photo("reprice")
	await _panel(250, 135, true)
	if not _check("确认双击只成交一份，实收本轮价格，未给额外材料", _bed().stored == 0
			and game.sim.state.industry.coins == actual.price and _bed().sale_offer.quote.is_empty()
			and panel.notice.contains("海藻") and kelp.pending.is_empty() and panel.ecology.service == "kelp"):
		return false
	await _photo("sold")
	before = game.sim.snapshot()
	await _panel(152, 135)
	return _check("卖完不可重复核价，读档有币无货且水域仍再生", game.sim.snapshot() == before and kelp.pending.is_empty()
			and _reopen() and game.sim.state.industry.coins == actual.price and _bed().stored == 0
			and _bed().population > 8 and game.sim.state.water.taken.size() == 23)


func _renewable_story() -> void:
	_tap(game._slots.slot_rect(1))
	source_slot = SaveManager.path(SaveManager.SAVE)
	if not await _switch_menu():
		return
	source_digest = FileAccess.get_sha256(source_slot)
	if not _check("独立 38157 号种子从零回收，清理首区陆地", not source_digest.is_empty()
			and await _pick_slot(2, SITE_SEED) and await _clear_land()):
		return
	if not await _gear() or not await _sea_story() or not await _navigate() or not await _cut():
		return
	_finished = await _sale()
