extends "res://tests/test_kelp_journey.gd"

## 06.2 / 10.1 复用西海实地旅程：只用实际清理所得，不赠送设备、材料或种群。
## 正向动作均走面板；离线仅调整测试槽时钟；拒绝的非法设置用命令重放。


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/biomass-journey-" + label + ".png")


func _reopen() -> bool:
	# JSON 往返时 buff_timer 双精度尾数可能差几个 ULP。先核对预期的实际编码，
	# 再对整份档案逐字段全等检查，燃料、库存、余步等整数绝不取近似值。
	var saved := game.sim.snapshot()
	var encoded: Dictionary = JSON.parse_string(JSON.stringify(saved, "", true, true))
	if absf(saved.buff_timer - encoded.buff_timer) > 1e-12:
		return false
	saved.buff_timer = encoded.buff_timer
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	_boot()
	_tap(game._slots.slot_rect(2))
	var current := game.sim.snapshot()
	if current != saved:
		for key in saved:
			if current.get(key) != saved[key]:
				print("复核差异 ", key, " ", str(saved[key]).left(240), " vs ", str(current.get(key)).left(240))
	return not game._slots.visible and not SaveManager.recovered and SaveManager.active_slot == 2 \
			and current == saved and current.schema_version >= 28


func _power() -> Dictionary:
	return game.sim.query({"kind": "power"})


func _runway() -> int:
	return game.sim.state.industry.production.job.get("remaining", -1)


func _paid(current: String, left: int, future: String, organic: int, kelp: int) -> bool:
	var p := _power()
	var sites: Array = p.sites
	var stocks := {"organic": organic, KELP: kelp}
	return sites.size() == 1 and sites[0].level_id == 1 and sites[0].kind == "biomass" \
			and sites[0].get("active_fuel_id") == current and sites[0].fuel_left == left \
			and sites[0].get("fuel_id") == future and p.get("fuel_stocks") == stocks \
			and game.sim.state.material_count("organic") == organic and game.sim.state.material_count(KELP) == kelp


func _controls() -> bool:
	await _shut()
	_touch(game._hud.workshop_rect().get_center())
	await _draw_frame()
	await _panel(24, 16)
	await _panel(254, 167)
	return game._workshop.visible and game._workshop.power.active


func _prepare() -> bool:
	if not _check("西水三群皆成熟、海藻尚未采；由回收页打开真实电源面板",
			_sim_time(1) and _valid_account(0, 0, [9, 4, 4]) and await _controls()):
		return false
	await _panel(267, 72)
	await _panel(258, 132)
	await _panel(158, 132)
	var w := game.sim.state
	if not _check("付 3 金属 2 塑料装机，默认有机，下炉菜单与真实库存一致",
			w.material_count("metal") == 15 and w.material_count("plastic") == 39
			and _power().starter_enabled and _paid("", 0, "organic", 36, 0)
			and game._workshop.data.power.installed == _power().installed):
		return false
	await _panel(175, 132, true)
	await _panel(254, 46)
	if not _check("海藻零库存仍允许指定，关闭基础电；没有点火或偷扣有机质",
			not _power().starter_enabled and _paid("", 0, KELP, 36, 0) and _power().installed.enabled):
		return false
	await _photo("empty")
	await _shut()
	_touch(game._hud.workshop_rect().get_center())
	await _draw_frame()
	await _panel(62, 16)
	await _panel(140, 132)
	await _panel(150, 76)
	await _panel(150, 102)
	await _panel(150, 102)
	await _panel(243, 134)
	await _shut()
	var local := game.sim.query({"kind": "remediation"})
	if not _check("未隐去陆地机组负荷，实产滤芯花一塑两有机，西水独立无工业负荷",
			local.industrial_load == 1 and local.quotes.size() == 1 and _view(true).industrial_load == 0
			and w.material_count("plastic") == 38 and w.material_count("organic") == 34):
		print("BIOMASS filter ", local, " ", w.materials)
		return false
	if not game._hud.is_region_open():
		_touch(Vector2(game._hud.size.x - 26, 62))
		await _draw_frame()
	await AtlasDriver.action(game._hud, &"planet")
	await _draw_frame()
	await _panel(53, 167)
	await _panel(254, 135)
	await _panel(254, 135)
	var clean := game.sim.query({"kind": "remediation"})
	if not _check("在星球治理面板实际用掉该滤芯，首区负荷降零，钱包仍零",
			clean.installed and clean.industrial_load == 0 and local.quotes.has(clean.filter)
			and w.industry.products.get(clean.filter, 0) == 0 and w.industry.coins == 0):
		print("BIOMASS after ", clean)
		return false
	await _photo("governed")
	await _panel(53, 167)
	await _panel(257, 167)
	if game._workshop.visible:
		return false
	_touch(game._hud.workshop_rect().get_center())
	await _draw_frame()
	await _panel(62, 16)
	await _panel(140, 132)
	await _panel(150, 47)
	await _panel(150, 47)
	await _panel(150, 76)
	await _panel(243, 134)
	await _panel(192, 16)
	await _panel(218, 46)
	await _panel(225, 131)
	await _shut()
	if not _check("实做轴承、存图开工；有机 34 不顶替空海藻，产线停在首批 90 步",
			_sim_time(1) and _power().demand == 24 and _power().fuel_starved
			and _power().supply == 0 and _runway() == 90 and _paid("", 0, KELP, 34, 0)):
		print("BIOMASS WAIT ", _power(), " ", w.materials, " ", w.industry.production.job)
		return false
	return true


func _sea_income(_founders_tick: int) -> bool:
	if not await _prepare():
		return false
	if not _check("从岸边拖动摇杆到西水浅滩，制程仍停机；只收一份真实海藻",
			await _sail() and _runway() == 90 and await _take_one() and _paid("", 0, KELP, 34, 1)):
		return false
	await _photo("cut")
	var offer: Dictionary = _sale().quote
	await _shut()
	if not _check("下一步才消耗这一份海藻，旧售单失效；一份有机也没花",
			not offer.is_empty() and _sim_time(1) and _runway() == 89
			and _paid(KELP, 299, KELP, 34, 0) and _refused("merchant_sale", offer)
			and _sale().quote.is_empty() and game.sim.state.industry.coins == 0):
		return false
	print("BIOMASS LIT ", game.sim.state.tick, " ", _power().installed, " line=", _runway())
	if not await _controls():
		return false
	await _panel(104, 132, true)
	if not _check("菜单改为下炉有机，当前海藻余时 299 未被换掉，实际物料不变",
			_paid(KELP, 299, "organic", 34, 0) and game._workshop.data.power.installed == _power().installed):
		return false
	await _photo("paid")
	await _panel(254, 46)
	await _shut()
	if not _check("基础电足时推进九步，已付海藻余时冻结",
			_sim_time(9) and _runway() == 80 and _paid(KELP, 299, "organic", 34, 0)
			and _power().starter_enabled and _power().supply == 96):
		return false
	if not await _controls():
		return false
	await _panel(254, 46)
	await _panel(258, 132)
	await _shut()
	if not _check("关闭两路电源，原料、停机余炉及在制品完整落盘重开",
			_sim_time(5) and _runway() == 80 and _reopen() and not _power().starter_enabled
			and not _power().installed.enabled and _paid(KELP, 299, "organic", 34, 0) and _runway() == 80):
		return false
	return await _excursion()


func _excursion() -> bool:
	var w := game.sim.state
	var route: Dictionary = w.water.route_to_station(game.sim.map, w.robot.pos, w.robot.radius)
	if not _check("实航回站并穿过自然陆路到二区，首区机组只读，停机余额不变",
			not route.is_empty() and _follow(route.path) and await _next_land(2, Vector2.RIGHT)
			and _power().installed.is_empty() and _paid(KELP, 299, "organic", 34, 0) and _runway() == 80):
		print("BIOMASS TRAVEL ", game.sim.state.level_id, " ", game.sim.state.robot.pos, " ", _power().sites)
		return false
	var foreign := {"world_seed": SITE_SEED, "level_id": 1, "source_id": "region_01", "fuel_id": KELP}
	if not _check("异区不能越权切首区燃料；重开仍在二区，无额外点火",
			_refused("set_biomass_fuel", foreign) and _reopen() and game.sim.state.level_id == 2
			and _paid(KELP, 299, "organic", 34, 0) and _runway() == 80 and await _controls()):
		return false
	await _photo("remote")
	await _shut()
	if not _check("原路返首区，未开启与当前/下炉两项均保持原值",
			await _next_land(1, Vector2.LEFT) and game.sim.state.level_id == 1 and not _power().installed.enabled
			and _paid(KELP, 299, "organic", 34, 0) and _runway() == 80 and await _controls()):
		return false
	await _photo("return")
	await _panel(258, 132)
	await _shut()
	if not _check("重新启用仅开关，不预扣下一炉或改写当前付费",
			_power().installed.enabled and _paid(KELP, 299, "organic", 34, 0) and _runway() == 80):
		return false
	print("BIOMASS RETURN ", game.sim.state.tick, " ", _power().installed, " ", game.sim.state.materials)
	return await _use_fuel()


func _use_fuel() -> bool:
	var before := game.sim.snapshot()
	var control := Simulation.new()
	if not control.restore(before).ok:
		return false
	control.advance_to(before.tick + 299)
	var site: Dictionary = control.query({"kind": "power"}).installed
	if not _check("同一存档在线对照：前 299 步用完已付海藻，不扣有机",
			site.fuel_left == 0 and site.active_fuel_id == "" and control.state.material_count("organic") == 34):
		return false
	control.advance_to(before.tick + 300)
	site = control.query({"kind": "power"}).installed
	if not _check("对照第 300 步才点新有机炉，仅扣 1 份、剩 299",
			site.fuel_left == 299 and site.active_fuel_id == "organic" and control.state.material_count("organic") == 33):
		return false
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	if not SaveManager.set_test_time(1700000010):
		return false
	_boot()
	_tap(game._slots.slot_rect(2))
	await _draw_frame()
	for frame in 100:
		if game._slots.offline.phase != "running":
			break
		game._process(1.0 / 60.0)
	var report: Dictionary = game._slots.offline.report
	print("BIOMASS OFFLINE ", game._slots.offline.phase, " ", report)
	if not _check("测试钟十秒，离线只报实扣有机一份，不把关机保留的付费算两次",
			game._slots.offline.phase == "done" and report.credited_seconds == 10
			and report.get("fuel_used") == {"organic": 1} and report.material_delta.get("organic") == -1
			and report.produced == 3 and report.coin_delta == 0 and _paid("organic", 299, "organic", 33, 0)):
		return false
	var expected := control.snapshot()
	var current := game.sim.snapshot()
	for key in ["power", "production", "industry", "materials", "tick", "ecology", "journal"]:
		if current[key] != expected[key]:
			print("BIOMASS DIFF ", key, " ", expected[key], " ", current[key])
			return false
	if not _check("线上同刻整份供电、制造、库存、生态与手册一致，离线不移动或解新区域",
			_runway() == 50 and current.robot == before.robot and current.visited == before.visited and current.waypoints == before.waypoints):
		return false
	await _draw_frame()
	await _photo("results")
	_tap(game._slots.offline_next_rect())
	await _draw_frame()
	if not _check("库存明细只记金属六、塑料三、有机一的净扣和三件确切品质轴承",
			game._slots.offline.page == 1 and game._slots.offline.rows.size() == 5
			and report.material_delta == {"metal": -6, "plastic": -3, "organic": -1}
			and report.product_delta == {"bearing/0": 1, "bearing/2": 2}):
		return false
	await _photo("stock")
	_tap(game._slots.offline_next_rect())
	await _draw_frame()
	if not _check("点火明细独立成页，查看不会再次扣料或改变时钟",
			game._slots.offline.page == 2 and game._slots.offline.report.fuel_used == {"organic": 1}
			and current == game.sim.snapshot()):
		return false
	await _photo("fuel")
	_tap(game._slots.offline_accept_rect())
	await _draw_frame()
	if not _check("同秒再次重开，不重复结算或再扣料；默认槽文件完全不变",
			not game._slots.visible and _reopen() and _paid("organic", 299, "organic", 33, 0)
			and _runway() == 50 and FileAccess.get_sha256(source_slot) == source_digest and await _controls()):
		return false
	await _photo("reopened")
	return true