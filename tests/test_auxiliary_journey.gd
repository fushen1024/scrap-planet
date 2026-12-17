extends "res://tests/test_sorting_journey.gd"

## S / 04 与 10.1：38157 首岸实捡、制造、选址、并发供电及跨区返场。
## 移动沿用摇杆方向；触屏确认每件实物，不写库存、坐标、刷量或解锁标志。
const WorldAtlas := preload("res://tests/world42_atlas_driver.gd")
const T0 := 1700000000
var item_key := ""
const SITE := Vector2(12.5, 31.5)
const PORT := SITE + Vector2.DOWN
const BASE_STOCK := {"metal": 1, "plastic": 0, "organic": 7}
var place := SITE
var expected := {}
var extra := {}
var home_gain := {}
var initial := {}
var before_cap := 0


func _run() -> void:
	_boot()
	_completed = await _story()
	if not _completed and failed == 0:
		_check("辅助回收必须走到实物回访终点", false)
	game.queue_free()
	await process_frame
	if _completed:
		_completed = await _v4_conservation()
		game.queue_free()
		await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if _completed and failed == 0 else 1)


## 新版地形可能改变先够到哪些原生件。独立验证装载上限及真实产物，不复制旧定额或硬编码新结果。
var _check_v4_capacity := false
var _v4_capacity_ok := true
var _v4_peak := 0


func _step(direction: Vector2) -> void:
	super(direction)
	if _check_v4_capacity:
		var w := game.sim.state
		var slots := w.used_capacity()
		_v4_peak = maxi(_v4_peak, slots)
		_v4_capacity_ok = _v4_capacity_ok and slots <= w.capacity_effective()


func _v4_conservation() -> bool:
	SaveManager.use_test_directory()
	_boot()
	_tap(game._slots.seed_rect(1))
	for digit in str(SEED_A):
		_tap(game._slots.digit_rect(int(digit)))
	_tap(game._slots.seed_confirm_rect())
	var w := game.sim.state
	if not _check("独立 38157 v4 真实选种，零库存、无注资", SaveManager.active_slot == 1
			and w.generator_version == ConfigLoader.CONTINUITY_GENERATOR_VERSION and w.world_seed == SEED_A
			and w.cargo.is_empty() and w.materials.is_empty() and w.industry.coins == 0):
		return false
	var native: Dictionary = w.wastes.duplicate(true)
	_check_v4_capacity = true
	var gathered := await _gather()
	if gathered:
		await _leave()
		gathered = await _gather()
	_check_v4_capacity = false
	var consumed := {}
	var sampled := 0
	for id in native:
		var row: Dictionary = native[id]
		var count := int(row.remaining) - int(w.wastes.get(id, {}).get("remaining", 0))
		if count > 0:
			consumed[row.item_id] = int(consumed.get(row.item_id, 0)) + count
			sampled += count
	var station: Dictionary = w.facilities.values()[0]
	print("AUX V4 real picks=", sampled, " capacity_peak=", _v4_peak, " products=", w.materials)
	return _check("v4 两趟真实回收：途中不超舱位，原生投入与领取产物严格守恒", gathered
		and _v4_capacity_ok and _v4_peak > 0 and sampled > 0 and w.field_taken.is_empty()
		and w.cargo.is_empty() and station.job.is_empty() and station.input.is_empty()
		and station.output.is_empty() and w.materials == _materials(consumed))


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/auxiliary-journey-" + label + ".png")


func _aux() -> Dictionary:
	return game.sim.query({"kind": "auxiliary"})


func _offer(action: String) -> Dictionary:
	var request := {"action": action}
	if action == "build":
		request["kit"] = item_key
		request["position"] = place
	return game.sim.query({"kind": "auxiliary_quote", "request": request})


func _make_kit() -> bool:
	# 精确账本来自 v3 的历史路线；使用真正的空档建立/继续，不改任何经济字段。
	var legacy := SaveManager.start_slot(1, "new", SEED_A, ConfigLoader.GLOBAL_GENERATOR_VERSION,
		ConfigLoader.DEFAULT_WORLD_SIZE)
	if not _check("独立 v3 历史经济夹具可建档", legacy.get("ok", false)):
		return false
	game._slots.open(false)
	_tap(game._slots.slot_rect(1))
	var w := game.sim.state
	if not _check("38157 v3 新档零资产、陆地36件", SaveManager.active_slot == 1
			and w.generator_version == ConfigLoader.GLOBAL_GENERATOR_VERSION
			and w.world_seed == SEED_A and w.wastes.size() == 36 and w.cargo.is_empty()
			and w.industry.coins == 0 and w.materials.is_empty() and w.industry.products.is_empty()):
		return false
	for i in 2:
		if i:
			await _leave()
		if not await _gather():
			return false
		print("AUX EARN ", i + 1, " ", w.tick, " ", w.materials, " ", w.wastes.size())
	if not _check("两趟主场实捡，19金8塑10有机，仍有17件待回收", w.wastes.size() == 17
			and w.materials == {"metal": 19, "plastic": 8, "organic": 10} and w.cargo.is_empty()):
		return false
	await _panel(109, 16)
	for i in 3:
		await _panel(158, 46)
	if not _check("售3金属得9币", w.industry.coins == 9 and w.material_count("metal") == 16):
		return false
	await _panel(250, 73)
	if not _check("实付9币买1塑料，正好补足后续双模块开销", w.industry.coins == 0
			and w.materials == {"metal": 16, "plastic": 9, "organic": 10}):
		return false
	await _panel(62, 16)
	await _panel(187, 134)
	await _panel(240, 134, true)
	if not _check("只造一件合金坯", _only_product("alloy_blank")):
		return false
	await _panel(154, 45)
	await _panel(240, 134)
	if not _check("合金坯变成唯一转子", _only_product("precision_rotor")):
		return false
	await _panel(253, 45)
	await _panel(240, 134)
	if not _check("转子制成套件，实付6/3/1，保留主场和17件", _only_product("factory_kit")
			and w.materials == {"metal": 10, "plastic": 6, "organic": 9} and w.wastes.size() == 17):
		return false
	item_key = w.industry.products.keys()[0]
	print("AUX KIT ", item_key, " ", w.tick, " ", w.materials)
	await _photo("kit")
	await _panel(25, 16)
	await _panel(175, 93)
	await _panel(247, 46)
	await _leave()
	if not _check("浮航实扣6/4/2，余料足装太阳能", w.water.equipment == W.SURFACE
			and w.materials == {"metal": 4, "plastic": 2, "organic": 7}):
		return false
	_step(Vector2.ZERO)
	if not await _install():
		return false
	return _check("太阳能实扣3/2，关基础与机组，未自动消耗套件", _power().supply == 0
			and _only_product("factory_kit") and w.industry.coins == 0
			and w.materials == BASE_STOCK)


func _entry() -> bool:
	await _workbench()
	await _panel(24, 16)
	await _panel(262, 46)
	return _shown()


func _shown() -> bool:
	var a = game._workshop.get("auxiliary")
	return game._workshop.visible and a != null and a.active


func _hit_map(point: Vector2) -> void:
	var pixel := game.get_canvas_transform() * (point * WorldView.TILE)
	_touch(game._hud.get_transform().affine_inverse() * pixel)
	await _draw_frame()


func _erect() -> bool:
	var w := game.sim.state
	if not _walk(Vector2(7.5, 29.5)):
		return false
	await _draw_frame()
	var original := game.sim.snapshot()
	var quote := _offer("build")
	if not _check("首岸实地主场旁有可达独立选址，核对工坊套件", _aux().get("supported") == true
			and not _aux().installed and item_key == "factory_kit/2" and not quote.is_empty()
			and _aux().kits.get(item_key) == 1 and await _entry()):
		print("Aux lookup ", _aux(), " ", quote)
		return false
	await _panel(156, 99)
	await _panel(250, 135)
	await _hit_map(SITE)
	if not _check("真地图预览地点和品质，未消耗套件", game._placing and game._pending_layout.get("payload") == quote
			and game.sim.snapshot() == original):
		print("Aux select ", game._pending_layout, " ", quote, " ", game._ui_point(game.get_canvas_transform() * (SITE * WorldView.TILE)))
		return false
	await _photo("preview-site")
	_touch(game._hud.cancel_rect().get_center())
	await _draw_frame()
	if not _check("取消退回台页，物资与场地都保留", _shown() and not game._placing and game.sim.snapshot() == original):
		return false
	await _panel(156, 99)
	await _panel(250, 135)
	await _hit_map(SITE)
	_touch(game._hud.confirm_rect().get_center())
	_touch(game._hud.confirm_rect().get_center(), 2)
	await _draw_frame()
	var installed := _aux()
	print("AUX BUILT ", installed.position, " port=", installed.port, " ", installed.kit)
	if not _check("只扣一件稀有套件，主场和海站不动；入口24、每批6/60步、出料36",
			_shown() and installed.installed and installed.kit == item_key and installed.position == SITE
			and installed.port == PORT and installed.limit == 24 and installed.duration == 60 and installed.batch == 6
			and installed.capacity == 36 and installed.input == 0 and installed.used == 0 and w.industry.products.is_empty()
			and w.materials == BASE_STOCK and _offer("build").is_empty()
			and game.sim.snapshot().facilities == original.facilities and game.sim.snapshot().water == original.water):
		return false
	await _photo("built")
	await _leave()
	return _check("建造即存档，同槽重开仍是同址同单", _reopen() and _aux().position == SITE and _aux().kit == item_key)


func _materials(moved: Dictionary) -> Dictionary:
	var goods := {}
	for k in moved:
		var recipe: Dictionary = game.sim.state.item_materials[k]
		for mat in recipe:
			goods[mat] = int(goods.get(mat, 0)) + int(moved[k]) * int(recipe[mat])
	return goods


func _add(a: Dictionary, b: Dictionary) -> Dictionary:
	var result := a.duplicate()
	for k in b:
		result[k] = int(result.get(k, 0)) + int(b[k])
	return result


func _touch_aux() -> bool:
	_touch(game._hud.button_rect().get_center())
	await _draw_frame()
	return _shown()


func _fill() -> bool:
	var w := game.sim.state
	var primary: Dictionary = w.facilities.values()[0]
	if not _pick_nearest() or not _walk(primary.pos):
		return false
	print("AUX PRIMARY ", w.cargo, " ", w.used_capacity())
	var first := w.cargo.duplicate()
	_touch(game._hud.button_rect().get_center())
	if not _check("主场旧卸货保留原路，普通件实存，辅台仍空", w.cargo.is_empty() and not first.is_empty() and first == {"tangled_net": 1}
			and primary.input == first and _aux().input == 0 and _power().supply == 0):
		return false
	if not _walk(W.SHORE) or not _sail_to(Vector2(-2.5, 26.5)) or not _sail_to(W.SHORE) or not _walk(PORT):
		return false
	var wet := w.cargo.duplicate()
	var wet_offer := _aux()
	print("AUX WET ", wet, " ", wet_offer.unload_reason)
	if not _check("西河浮航捡真桶，送到台口只提示水专属，不代卸不扣", wet == {"wet_drum": 1}
			and wet_offer.within_range and wet_offer.unload_reason == &"wet_only" and _offer("unload").is_empty()
			and await _entry()):
		return false
	await _panel(80, 135)
	if not _check("点禁用交料，辅台、主场、海站和湿货均没变化", _aux().input == 0
			and w.cargo == wet and primary.input == first and w.water.station.input.is_empty()):
		return false
	await _photo("wet")
	await _leave()
	for trip in 5:
		for i in w.initial_waste_count:
			if not _pick_nearest():
				break
		var loaded := w.cargo.duplicate()
		if not _walk(PORT):
			return false
		var prior: int = _aux().input
		var before := game.sim.snapshot()
		var near := _offer("unload")
		print("AUX LOAD ", trip, " ", prior, " + ", loaded, " ", w.used_capacity(), " left ", w.wastes.size())
		if not _check("靠近辅台操作只开面板不暗扣，第%d趟" % (trip + 1), trip < 3 and not near.is_empty()
				and await _touch_aux() and w.cargo == loaded and game.sim.snapshot() == before):
			print("Aux hud ", game._workshop.visible, " ", game._hud.button_rect(), " ", game._workshop.tab)
			return false
		await _panel(80, 135, true)
		var moved := {}
		for key in loaded:
			var n := int(loaded[key]) - int(w.cargo.get(key, 0))
			if n > 0:
				moved[key] = n
		expected = _add(expected, _materials(moved))
		print("AUX ACCEPTED ", _aux().input, " moved=", moved, " cargo=", w.cargo, " expected=", expected)
		if not _check("双触交料第%d趟，保留整桶、主场和总库" % (trip + 1), _aux().input == [10, 20, 24][trip]
				and not moved.has("wet_drum") and w.cargo.get("wet_drum") == 1 and primary.input == first
				and w.materials == BASE_STOCK):
			return false
		if w.cargo.size() > 1:
			extra = w.cargo.duplicate()
			extra.erase("wet_drum")
			await _photo("full")
			await _leave()
			break
		await _leave()
	return _check("超仓保留普通溢出和整桶，断电期间无出料", not extra.is_empty() and _aux().input == 24
			and _aux().remaining == 60 and _aux().used == 0 and _offer("unload").is_empty()
			and extra == {"scrap_metal": 1, "shattered_solar_panel": 2} and w.wastes.is_empty()
			and expected == {"metal": 7, "plastic": 6, "organic": 12})


func _timed(ticks: int, credit: int) -> bool:
	var a: Dictionary = _aux().job
	var b: Dictionary = game.sim.state.facilities.values()[0].job
	return a.get("remaining") == ticks and b.get("remaining") == ticks \
			and a.get("work_credit", 0) == credit and b.get("work_credit", 0) == credit


func _both() -> bool:
	if not _check("停电双台需求48，未产未扣，多走90步仍余60", _idle(90) and _timed(60, 0)
			and _power().demand == 48 and _power().supply == 0 and _power().auxiliary_lines == 1
			and _aux().input == 24 and _aux().used == 0):
		print("Aux timing ", _aux(), " ", _power())
		return false
	await _energy()
	await _panel(258, 132)
	if not _check("只开太阳能24带主辅48，同刻各获半步", _idle(1) and _power().demand == 48
			and _power().supply == 24 and _power().efficiency == 0.5 and _timed(60, 500000)):
		return false
	await _photo("partial")
	await _leave()
	if not _check("余半步时重开，两个工单和湿货均保真", _reopen() and _timed(60, 500000)
			and _aux().input == 24 and game.sim.state.cargo.get("wet_drum") == 1):
		return false
	var w := game.sim.state
	var primary: Dictionary = w.facilities.values()[0]
	if not _check("第119步仍各差半步，箱和总库不提前到账", _idle(118) and _timed(1, 500000)
			and _aux().output.is_empty() and primary.output.is_empty() and w.materials == BASE_STOCK):
		return false
	_step(Vector2.ZERO)
	var done := _aux()
	print("AUX PAIR ", w.tick, " ", primary.output, " ", done.input, " ", done.output)
	if not _check("第120步主辅同出，首批6格只进辅箱，不合并主场或总库",
			primary.output == {"organic": 2} and done.input == 18 and done.used > 0
			and _add(done.output, _materials(done.stacks)) == expected and w.materials == BASE_STOCK):
		return false
	if not _check("空闲主场释放负载，单台满功率第59步仍欠1", _idle(59)
			and _power().supply == 24 and _power().demand == 24 and _power().efficiency == 1
			and _aux().remaining == 1 and _aux().output == done.output and _aux().input == 18):
		return false
	_step(Vector2.ZERO)
	if not _check("第60步只结算辅台下一批，剩货和出料总量守恒", _aux().used > done.used
			and _aux().input < 18 and _add(_aux().output, _materials(_aux().stacks)) == expected
			and w.materials == BASE_STOCK):
		return false
	return true


func _claims() -> bool:
	var w := game.sim.state
	if not _check("转至河岸，超载的普通件与桶都还在，远端辅箱不可取", _walk(W.SHORE)
			and _offer("collect").is_empty() and w.cargo == _add(extra, {"wet_drum": 1})):
		return false
	_touch(game._hud.button_rect().get_center())
	print("AUX WET UNLOAD ", w.cargo, " ", w.water.station.input, " ", w.robot.pos)
	if not _check("原水站只收桶，不扣剩余陆地件", w.water.station.input == {"wet_drum": 1} and w.cargo == extra):
		return false
	if not _check("三处出料各自保留，24格陆货实产7/6/12，未自动入库", _idle(500)
			and w.water.station.output == {"metal": 1, "plastic": 2}
			and _aux().output == expected and _aux().used == 25 and _aux().input == 0 and w.materials == BASE_STOCK):
		return false
	if not await _entry():
		return false
	var old := game.sim.snapshot()
	await _panel(230, 135)
	if not _check("工坊远程查看实箱但不能点击领料", _aux().collect_reason == &"out_of_range" and game.sim.snapshot() == old):
		return false
	await _photo("remote")
	await _panel(45, 167)
	await _panel(254, 117)
	await _panel(175, 93)
	await _panel(247, 112)
	await _leave()
	print("AUX OTHER ", w.materials, " ", w.water.station.output, " ", w.facilities.values()[0].output)
	if not _check("两个旧入口各领一次，不消耗辅台实存", w.materials == {"metal": 2, "plastic": 2, "organic": 9}
			and w.facilities.values()[0].output.is_empty() and w.water.station.output.is_empty() and _aux().output == expected):
		return false
	if not _walk(PORT) or not await _entry():
		return false
	var bank := _add(w.materials, expected)
	var quote := _offer("collect")
	await _photo("ready")
	await _panel(230, 135, true)
	if not _check("走到出入口双触，25份仅入账一次，尾货仍在机舱", not quote.is_empty() and w.materials == bank
			and _aux().used == 0 and w.cargo == extra and _offer("collect").is_empty()):
		return false
	await _panel(80, 135)
	if not _check("腾空后手动再交真溢出8格；本趟仍未出料", w.cargo.is_empty() and _aux().input == 8
			and _aux().stacks == extra and _aux().used == 0 and w.materials == bank):
		return false
	home_gain = _materials(extra)
	initial = bank
	await _leave()
	await _energy()
	await _panel(258, 132)
	await _leave()
	return _check("停机留存末两批，只等重新供电", _idle(1) and _power().supply == 0
			and _aux().input == 8 and _aux().remaining == 60 and _aux().used == 0)


## 地图导航只给摇杆方向。换锚点后读取显示层重新绑定的路线，到新中心前不快移。
func _drive_center(target: int) -> bool:
	var hud := game._hud
	_touch(Vector2(hud.size.x - 26, 62))
	await _draw_frame()
	if not hud.is_region_open():
		return false
	if not await WorldAtlas.place(hud, target):
		return false
	var route := hud.route_action_rect(0)
	if not route.has_area():
		return false
	_touch(route.get_center())
	if hud.is_region_open():
		return false
	for leg in 4:
		var from_id := game.sim.state.level_id
		var path := game._world_view.navigation.duplicate()
		for point: Vector2 in path:
			for tick in 100:
				if game.sim.state.level_id != from_id:
					break
				var diff := point - Vector2(game.sim.state.robot.pos)
				if diff.length() < 0.075:
					break
				if tick == 99:
					return false
				_step((diff * 4.0).limit_length())
				if game.sim.state.level_id == target and game.sim.query({"kind": &"visited"}).has(target):
					_step(Vector2.ZERO)
					return game.sim.query({"kind": &"waypoints"}).has(target)
			if game.sim.state.level_id != from_id:
				break
		if game.sim.state.level_id == from_id:
			return false
	return false


func _away() -> bool:
	if not _check("正常驾驶首次过界到二区；只读查看没有远程顶替首区", await _drive_center(2)
			and _aux().get("level_id") == 2 and not _aux().installed and _offer("collect").is_empty()
			and game.sim.state.materials == initial):
		return false
	var snap := game.sim.snapshot()
	print("AUX AWAY ", snap.tick, " ", snap.auxiliaries)
	if not _check("异区停机重开，首岸末件仍满60步", snap.auxiliaries.sites["1"].input == extra
			and snap.auxiliaries.sites["1"].job.remaining == 60 and _reopen()):
		return false
	await _energy()
	await _panel(254, 46)
	if not _check("二区开启基础供电，首岸机组仍关，远区第一步恰好用一格", _idle(1)
			and _power().supply == 96 and _power().demand == 24 and _power().auxiliary_lines == 1
			and game.sim.snapshot().auxiliaries.sites["1"].job.remaining == 59):
		return false
	await _photo("away")
	await _leave()
	before_cap = game.sim.state.tick
	return true


func _cap_and_return() -> bool:
	# 测试目录只注入两次读盘之间的墙钟间隔；推进和入账由正式控制器执行。
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	_boot()
	if not SaveManager.set_test_time(T0 + 43201):
		return false
	_tap(game._slots.slot_rect(1))
	await _draw_frame()
	var ui = game._slots.offline
	if not _check("同槽出现超时结算，候选计算期间不直接领货", ui.phase == &"running"
			and ui.total_ticks == 1296000 and game._slots.visible):
		return false
	var calls := 0
	var stamp := Time.get_ticks_usec()
	while ui.phase == &"running" and calls < 200000:
		game._process(1.0 / 60.0)
		calls += 1
	print("METRIC AUX ", calls, " calls, ", Time.get_ticks_usec() - stamp, " us, ", ui.phase)
	await _draw_frame()
	if not _check("离开43201秒，结算严格截到43200秒", ui.phase == &"done"
			and ui.report.elapsed_seconds == 43201 and ui.report.credited_seconds == 43200
			and ui.report.capped and ui.completed_ticks == 1296000):
		return false
	var r: Dictionary = ui.report
	print("AUX REPORT ", r)
	if not _check("两批只进辅箱；运输、交易、净库存都不报收益", r.processed == 2 and r.shipped == 0
			and r.sold == 0 and r.coin_delta == 0 and r.material_delta.is_empty() and r.product_delta.is_empty()):
		return false
	var disk: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE)))
	var local: Dictionary = disk.auxiliaries.sites["1"]
	print("AUX DISK ", disk.tick, " ", local, " ", initial, " ", home_gain)
	if not _check("确认前主档已固定新时间及8份产物，二区未代领", disk.tick == before_cap + 1296000
			and disk.last_wall_time == T0 + 43201 and local.input.is_empty() and local.job.is_empty()
			and local.output == JSON.parse_string(JSON.stringify(home_gain)) and home_gain == {"metal": 4, "plastic": 4}
			and game.sim.state.materials == initial and game.sim.state.level_id == 2):
		return false
	await _photo("cap")
	_tap(game._slots.offline_accept_rect())
	await _draw_frame()
	game._process(90.0)
	if not _check("关闭报告后的长帧无重复，按相同时间重开无第二份报告", not game._slots.visible
			and game.sim.state.tick == before_cap + 1296000 and _reopen() and game.sim.state.materials == initial
			and game.sim.snapshot().auxiliaries.sites["1"].output == home_gain):
		return false
	if not _check("实走返回一区，不在台前领不到首岸箱", await _drive_center(1)
			and _aux().output == home_gain and _aux().used == 8 and _offer("collect").is_empty()
			and game.sim.state.materials == initial):
		return false
	if not _check("沿路走回原址，近台才有领料报价", _walk(PORT) and await _entry()
			and _aux().within_range and not _offer("collect").is_empty()):
		return false
	await _photo("home")
	await _panel(230, 135, true)
	await _panel(230, 135)
	# 36件陆废和1只水桶合计31/20/24，再扣卖料净3/-1/0、套件6/3/1、浮航6/4/2、太阳能3/2/0。
	var final_stock := {"metal": 13, "plastic": 12, "organic": 21}
	if not _check("双触加再次提货只领一次，37件出料与全部开支逐项相抵", _aux().used == 0
			and _offer("collect").is_empty() and game.sim.state.materials == final_stock
			and game.sim.state.materials == _add(initial, home_gain) and game.sim.state.industry.coins == 0):
		return false
	await _leave()
	if not _check("再次重开无重复入账、凭空现金或剩余原料", _reopen()
			and not _aux().input and not _aux().used and _offer("collect").is_empty()
			and game.sim.state.materials == final_stock and game.sim.state.industry.coins == 0):
		return false
	print("AUX FINAL ", game.sim.state.tick, " ", game.sim.state.materials)
	return true


func _story() -> bool:
	return await _make_kit() and await _erect() and await _fill() and await _both() \
			and await _claims() and await _away() and await _cap_and_return()
