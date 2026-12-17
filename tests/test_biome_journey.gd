extends "res://tests/test_habitat_journey.gd"

## 06.1 / 10.1 选种新档，清理首区陆地和西岸河湖外海，再沿自然边界去干涸河床。
## 移动和等待只发摇杆与正常时钟。正确操作用正式面板；错种等必须拒绝的负例重放命令。
const W := preload("res://systems/world/waterways.gd")
const SEA := ["coastal_kelp", "floating_leaf", "reef_fish"]
const DRY := ["dune_grass", "oilpod_shrub", "dune_lizard"]


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/biome-journey-" + label + ".png")


func _shut() -> void:
	if game._workshop.visible:
		await _panel(285, 15)


func _clear_land() -> bool:
	var w := game.sim.state
	await _shut()
	for trip in w.initial_waste_count:
		if w.wastes.is_empty():
			break
		if not await _gather():
			print("无法领取 ", w.level_id, " ", w.robot.pos, " ", w.wastes.size(), " ", w.cargo, " ", game._hud.is_region_open())
			return false
		await _shut()
	_step(Vector2.ZERO)
	var f: Dictionary = w.facilities.values()[0]
	print("BIOME LAND ", w.level_id, " ×", w.initial_waste_count, " ", w.materials, " ", w.tick,
			" quality=", _eco().get("quality"), " profile=", _eco().get("profile"))
	return w.wastes.is_empty() and w.cargo.is_empty() and f.input.is_empty() and f.output.is_empty() \
			and f.job.is_empty() and game.sim.is_gate_active()


func _next_land(target: int, direction: Vector2) -> bool:
	await _shut()
	var hud := game._hud
	_touch(Vector2(hud.size.x - 26, 62))
	await _draw_frame()
	if not hud.is_region_open():
		return false
	if not await AtlasDriver.place(hud, target):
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
		if path.is_empty():
			return false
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
					return true
			if game.sim.state.level_id != from_id:
				break
		if game.sim.state.level_id == from_id:
			if game._geo != null:
				return false
			# 旧地形箭头到实际岸边格，继续沿原方向驾驶越过最后半格。
			for tick in 30:
				_step(direction)
				if game.sim.state.level_id == target and game.sim.query({"kind": &"visited"}).has(target):
					_step(Vector2.ZERO)
					return true
			return false
	return false


func _water_menu() -> void:
	if not game._workshop.visible:
		_touch(game._hud.workshop_rect().get_center())
		await _draw_frame()
	await _panel(25, 16)
	await _panel(175, 93)


func _gear() -> bool:
	var w := game.sim.state
	if not _walk(W.SHORE):
		return false
	await _water_menu()
	var before := game.sim.snapshot()
	await _panel(247, 80)
	if not _check("不能越级潜水；未扣材料也未生成西岸物种", w.water.equipment == 0 and game.sim.snapshot() == before):
		return false
	await _panel(247, 46, true)
	if not _check("仅扣真实浮航成本 6/4/2", w.water.equipment == W.SURFACE and w.materials == {
			"metal": 24, "plastic": 14, "organic": 22}):
		return false
	await _panel(247, 80, true)
	if not _check("再扣 5/3/2 安装潜水，未付星币", w.water.equipment == W.DEEP and w.materials == {
			"metal": 19, "plastic": 11, "organic": 20} and w.industry.coins == 0):
		return false
	await _photo("gear")
	await _shut()
	return true


func _clear_sea() -> bool:
	var w := game.sim.state
	var wet := w.water
	var deep := 0
	var trips := 0
	for id in wet.finds:
		if wet.taken.has(id):
			continue
		var point: Vector2 = wet.finds[id].position
		var route: Dictionary = wet.route_to_station(game.sim.map, point, w.robot.radius)
		if route.is_empty():
			return false
		var outbound: Array = route.path.duplicate()
		outbound.reverse()
		outbound.append(point)
		if not _follow(outbound):
			return false
		if wet.find_layer(id) == W.DEEP:
			await _draw_frame()
			_touch(game._hud.layer_rect().get_center())
			if wet.form(w.robot.pos) != W.DEEP or not _sim_time(1):
				return false
			if not deep:
				await _photo("dive")
			deep += 1
			await _draw_frame()
			_touch(game._hud.layer_rect().get_center())
			if wet.form(w.robot.pos) != W.SURFACE:
				return false
		if not wet.taken.has(id) or not _follow(route.path):
			return false
		for cargo in 4:
			if w.cargo.is_empty():
				break
			_touch(game._hud.button_rect().get_center())
			if wet.station.input.is_empty() or not _sim_time(60):
				return false
			await _water_menu()
			await _panel(249, 114, true)
			await _shut()
			trips += 1
			if not wet.station.input.is_empty() or not wet.station.output.is_empty():
				print("水域站仍有货 ", wet.station)
				return false
		if not w.cargo.is_empty():
			return false
	print("BIOME WATER ", wet.taken.size(), " / ", wet.finds.size(), " deep=", deep, " batches=", trips,
			" tick=", w.tick, " ", w.materials)
	return deep > 0 and wet.taken.size() == 23 and wet.finds.size() == 23 and wet.station.job.is_empty()


func _view(water: bool) -> Dictionary:
	return _eco().get("west_water", {}) if water else _eco()


func _row_ids(view: Dictionary) -> Array:
	return view.get("rows", []).map(func(row): return row.species)


func _numbers(view: Dictionary, key: String) -> Array:
	return view.get("rows", []).map(func(row): return row[key])


func _sell(n: int) -> bool:
	var w := game.sim.state
	var start := w.material_count("metal")
	await _open_shop()
	for i in n:
		await _panel(158, 46)
	cash += n * 3
	return w.material_count("metal") == start - n and w.industry.coins == cash


func _wet_garden() -> bool:
	if not await _garden():
		return false
	await _panel(266, 39)
	var panel = game._workshop.ecology
	return panel.get("west") == true and _row_ids(_view(true)) == SEA


func _buy(water: bool, index: int, n: int, unit: int) -> bool:
	var eco := _view(water)
	var stock := _numbers(eco, "stock")
	var populations := _numbers(eco, "quantity")
	if stock.size() != 3 or eco.rows[index].price != unit:
		return false
	stock[index] += n
	await _choose(index, n)
	await _panel(144, 105, true)
	cash -= n * unit
	var after := _view(water)
	return game.sim.state.industry.coins == cash and stock == _numbers(after, "stock") \
			and populations == _numbers(after, "quantity")


func _plant(water: bool, index: int, n: int) -> bool:
	var eco := _view(water)
	var stock := _numbers(eco, "stock")
	var populations := _numbers(eco, "quantity")
	if stock.size() != 3 or stock[index] < n:
		return false
	stock[index] -= n
	populations[index] += n
	await _choose((index + 1) % 3, 1)
	await _choose(index, n)
	await _panel(248, 105, true)
	var after := _view(water)
	return game.sim.state.industry.coins == cash and stock == _numbers(after, "stock") \
			and populations == _numbers(after, "quantity")


func _reject_specimen(id: String, water := false) -> bool:
	# 无法从正式按钮发出的跨栖地申请；直接重放命令来验证拒绝且不扣任何物资。
	var original := game.sim.snapshot()
	var payload := {"species": id, "quantity": 1, "level_id": game.sim.state.level_id, "world_seed": SITE_SEED}
	if water:
		payload.zone = "west_water"
	var result := game.sim.submit({"type": "introduce_species", "payload": payload})
	return not result.ok and result.code == &"habitat_mismatch" and result.events.is_empty() \
			and game.sim.snapshot() == original


func _before_dive() -> bool:
	if not _check("卖出八份金属，仅用回收所得购一份海藻苗", await _sell(8)
			and await _wet_garden() and await _buy(true, 0, 1, 24) and cash == 0):
		print("西岸入口 ", _view(true))
		return false
	var original := game.sim.snapshot()
	await _panel(248, 105, true)
	if not _check("西岸陆地清完并不替代水货清理，西水未清不能投放", _eco().quality == 10000
			and _view(true).quality < 5000 and original == game.sim.snapshot() and _view(true).rows[0].stock == 1):
		return false
	await _photo("polluted")
	await _shut()
	return true


func _sea_story() -> bool:
	if not await _before_dive():
		return false
	if not _check("实驾潜入深水，河湖海全部 23 件逐批卸货收取，校验实物结余", await _clear_sea()
			and game.sim.state.materials == {"organic": 36, "metal": 50, "plastic": 41}
			and _view(true).quality == 10000 and _view(true).cleanliness == 10000):
		return false
	if not _check("卖出 32 份金属，仅支出八币留一份陆地草种", await _sell(32)
			and await _garden() and await _buy(false, 0, 1, 8) and cash == 88):
		return false
	await _panel(266, 39)
	if not _check("西水与河岸区分物种，确切购两只礁鱼并拒绝投错草种", _view(true).profile == "west_water"
			and _reject_specimen("fiber_grass", true) and await _buy(true, 2, 2, 12)):
		return false
	var before := game.sim.snapshot()
	await _panel(248, 105)
	if not _check("还缺海藻寄主时，已购买的鱼不凭空放归、不丢弃", before == game.sim.snapshot()
			and _numbers(_view(true), "stock") == [1, 0, 2]):
		return false
	if not _check("用剩余 64 币再买两海藻、一浮叶，全部核价", await _buy(true, 0, 2, 24)
			and await _buy(true, 1, 1, 16) and cash == 0):
		return false
	if not _check("真实按钮植三海藻和一浮叶、放归成对礁鱼，陆地仍为空", await _plant(true, 0, 3)
			and await _plant(true, 1, 1) and await _plant(true, 2, 2)
			and _numbers(_view(true), "quantity") == [3, 1, 2] and _counts() == [0, 0, 0]
			and _seeds() == [1, 0, 0] and _numbers(_view(true), "stock") == [0, 0, 0]):
		print("水域投放 ", _view(true))
		return false
	await _photo("sea")
	await _shut()
	return _check("重开保留深潜、23件清理和首区独立西水，不动默认档", _reopen()
			and game.sim.state.water.equipment == W.DEEP and game.sim.state.water.taken.size() == 23
			and _numbers(_view(true), "quantity") == [3, 1, 2] and game.sim.snapshot().ecology.plots.has("west_water"))


func _dry_story() -> bool:
	if not _check("已清理的干涸河床支持沙草、油荚与沙蜥；拒绝库存里的草地种", _eco().get("profile") == "dry"
			and _row_ids(_eco()) == DRY and _eco().quality == 10000 and _counts() == [0, 0, 0]
			and _reject_specimen("fiber_grass") and _eco().stock == {"fiber_grass": 1}):
		print("旱地 ", _eco())
		return false
	if not _check("第 4 区再出售 25 金属；不够三株寄主时不能放归", await _sell(25)
			and cash == 75 and await _garden() and await _buy(false, 2, 2, 12)):
		return false
	var before := game.sim.snapshot()
	await _panel(248, 105, true)
	if not _check("沙蜥仍在库存，其他物种也没有出现", game.sim.snapshot() == before and _seeds() == [0, 0, 2]):
		return false
	if not _check("实际支付 9 + 3×14，余额清零，余一份未用河岸草种", await _buy(false, 0, 1, 9)
			and await _buy(false, 1, 3, 14) and cash == 0 and _seeds() == [1, 3, 2]):
		return false
	before = game.sim.snapshot()
	await _panel(144, 105, true)
	if not _check("余额不足时不多给一份、不倒扣", game.sim.snapshot() == before):
		return false
	if not _check("仅用干旱适配物种恢复真实地块", await _plant(false, 0, 1) and await _plant(false, 1, 3)
			and await _plant(false, 2, 2) and _counts() == [1, 3, 2] and _seeds() == [0, 0, 0]
			and _eco().stock == {"fiber_grass": 1}):
		return false
	await _photo("dry")
	await _panel(266, 167)
	if not _check("旱地可查看当前物种详情，不改变库存或种群", game._workshop.ecology.details and _counts() == [1, 3, 2]
			and _eco().stock == {"fiber_grass": 1} and cash == 0):
		return false
	await _photo("details")
	await _shut()
	var period: int = _eco().rows[0].period_ticks
	if not _check("生长前最后一步正常重开，尾数不重置", period > 1 and _sim_time(period - 1)
			and _counts()[0] == 1 and _eco().rows[0].elapsed == period - 1 and _reopen()):
		return false
	if not _check("只再前进一步才长出第二株，西水和干河床仍为独立生境", _sim_time(1)
			and _counts()[0] == 2 and _eco().rows[0].elapsed == 0 and game.sim.snapshot().ecology.plots.has("4")
			and game.sim.snapshot().ecology.plots.has("west_water") and _view(true).is_empty()):
		return false
	var record := game.sim.snapshot()
	# 38157 新实走路线只处理原生件：西水后 18/41/36，二区 41/25/35、三区 56/31/46、
	# 四区 101/33/44，再售 25 金。旧路线的固定结余不能用于本趟，仍逐项检查精确结果。
	if not _check("西水在离区期间真实繁殖至上限，未凭空发放其他资源或种群", record.ecology.plots.size() == 2
			and record.ecology.plots.west_water.tick == record.tick and record.ecology.plots.west_water.populations == {
			"coastal_kelp": 12, "floating_leaf": 8, "reef_fish": 6} and game.sim.state.industry.coins == 0
			and record.field_taken.is_empty() and game.sim.state.materials == {"metal": 191, "plastic": 130, "organic": 161}):
		return false
	print("BIOME DRY t=", record.tick, " cash=", cash, " ", record.ecology)
	return true


## v3 的固定水货/材料账是旧路线的合同。v4 会沿合法岸带吸取额外旱地原生件；
## 旱地件必须去陆地处理，不把它算进水域站的历史 23 件证据。
func _open_historical_seed() -> bool:
	var result := SaveManager.start_slot(2, "new", SITE_SEED, ConfigLoader.GLOBAL_GENERATOR_VERSION,
		ConfigLoader.DEFAULT_WORLD_SIZE)
	if not result.get("ok", false):
		return false
	game._slots.open(false)
	_tap(game._slots.slot_rect(2))
	var w := game.sim.state
	if game._slots.visible or SaveManager.active_slot != 2 or w.world_seed != SITE_SEED \
			or w.generator_version != ConfigLoader.GLOBAL_GENERATOR_VERSION or w.industry.coins != 0 \
			or not w.materials.is_empty() or not w.industry.products.is_empty():
		return false
	return await _gather()

func _renewable_story() -> void:
	_tap(game._slots.slot_rect(1))
	source_slot = SaveManager.path(SaveManager.SAVE)
	if not await _switch_menu():
		return
	source_digest = FileAccess.get_sha256(source_slot)
	if not _check("默认档另存，二号 38157 v3 历史世界从零采集", not source_digest.is_empty()
			and await _open_historical_seed() and await _clear_land() and game.sim.state.initial_waste_count == 36):
		return
	if not await _gear() or not await _sea_story():
		return
	for id in [2, 3, 4]:
		if not _check("沿地图引路实际驾驶进入 %d 区，未直接加载" % id, await _next_land(id, Vector2.UP if id == 4 else Vector2.RIGHT)
				and _view(true).is_empty()):
			return
		if not _check("第 %d 区原废、货舱与处理场实际清空" % id, await _clear_land()):
			return
		if id == 3:
			if not _check("旧工业区不能伪种草，西水命令不能越区", _eco().profile == "industrial"
					and _reject_specimen("fiber_grass") and _reject_specimen("coastal_kelp", true)):
				return
	if not await _dry_story():
		return
	_finished = _check("切换新种子，旧档物种、物料与装备不串档", await _switch_menu()
			and FileAccess.get_sha256(source_slot) == source_digest and await _pick_slot(3, OTHER_SEED, ConfigLoader.CONTINUITY_GENERATOR_VERSION)
			and _eco().world_seed == OTHER_SEED and _counts() == [0, 0, 0] and _eco().stock.is_empty()
			and _numbers(_view(true), "quantity") == [0, 0, 0] and game.sim.state.water.equipment == W.LAND)
