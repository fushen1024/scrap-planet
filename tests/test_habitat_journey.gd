extends "res://tests/test_merchant_journey.gd"

## 05.2 / 06.1 / 06.2 / 10.1 真实两岸：不注资、不预置物种、不改时钟与位置。
## 触控进入工坊与存档，移动仅输入摇杆方向；等待期逐帧推进正常模拟，不等待墙钟。
const SPECIES := ["fiber_grass", "starflower", "meadow_butterfly"]
const PRICES := [8, 10, 12]
var source_slot := ""
var source_digest := ""
var _finished := false
var cash := 0
var plastic := 0
var organic := 0


func _run() -> void:
	_boot()
	await _renewable_story()
	if not _finished and failed == 0:
		_check("旅程不应提前中止", false)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _eco() -> Dictionary:
	return game.sim.query({"kind": "ecology"})


func _stock(metal := 0, fiber := 0, resin := 0) -> bool:
	var w := game.sim.state
	return w.industry.coins == cash and w.material_count("metal") == metal \
			and w.material_count("plant_fiber") == fiber and w.material_count("bio_resin") == resin \
			and w.material_count("plastic") == plastic and w.material_count("organic") == organic


func _sim_time(ticks: int) -> bool:
	var start := game.sim.state.tick
	for i in ticks:
		_step(Vector2.ZERO)
	return game.sim.state.tick == start + ticks


func _open_shop() -> void:
	if not game._workshop.visible:
		_touch(game._hud.workshop_rect().get_center())
		await _draw_frame()
	await _panel(109, 16)


func _garden() -> bool:
	await _open_shop()
	await _panel(42, 167)
	return game._workshop.visible and game._workshop.data.has("ecology")


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/habitat-journey-" + label + ".png")


func _reopen() -> bool:
	var snap := game.sim.snapshot()
	# 过界换路径后会在不同的小数步保存。只按实际 JSON 读写规范化
	# 增益计时器的浮点尾数；其余快照含两个种群账、所在区和货舱仍逐项相等。
	snap.buff_timer = float(JSON.parse_string(JSON.stringify(snap.buff_timer, "", true, true)))
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	_boot()
	_tap(game._slots.slot_rect(2))
	return not game._slots.visible and not SaveManager.recovered and SaveManager.active_slot == 2 \
			and game.sim.snapshot() == snap and int(snap.get("schema_version", 0)) >= 16 \
			and FileAccess.get_sha256(source_slot) == source_digest


func _fund() -> bool:
	_tap(game._slots.slot_rect(1))
	source_slot = SaveManager.path(SaveManager.SAVE)
	if not _check("保留独立的一号新档，局内回选档页", await _switch_menu()):
		return false
	source_digest = FileAccess.get_sha256(source_slot)
	if not _check("二号种子档无注资开局，摇杆采集、卸货、拆解和收取", not source_digest.is_empty()
			and await _pick_slot(2, SITE_SEED)):
		return false
	var w := game.sim.state
	for trip in w.initial_waste_count:
		if w.wastes.is_empty():
			break
		await _panel(285, 15)
		if not await _gather():
			return false
	var f: Dictionary = w.facilities.values()[0]
	print("HABITAT LAND tick=", w.tick, " ", w.materials, " ", w.wastes.size(), " pollution=", w.pollution.restoration())
	if not _check("西岸 36 件陆地废品清零，舱、场、出料均空，未产生免费物料", w.initial_waste_count == 36
			and w.wastes.is_empty() and w.cargo.is_empty() and f.input.is_empty() and f.output.is_empty()
			and w.material_count("plant_fiber") == 0 and w.material_count("bio_resin") == 0 and w.industry.coins == 0):
		return false
	var metal := w.material_count("metal")
	plastic = w.material_count("plastic")
	organic = w.material_count("organic")
	cash = metal * 3
	await _open_shop()
	for i in metal:
		await _panel(158, 46)
	return _check("按商城价出售全部金属，足够支付引种和首批制品，塑料和有机不变", cash == 90 and plastic == 18 and organic == 24
			and _stock() and w.industry.products.is_empty())


func _renewable_story() -> void:
	if not await _fund():
		return
	var before := _eco()
	print("WEST BANK quality=", before.get("quality"), " cleanliness=", before.get("cleanliness"))
	if not _check("西岸陆地清完，清洁和质量均满，但没有免费种群", before.get("supported") == true
			and before.get("cleanliness") == 10000 and before.get("quality", 0) == 10000
			and before.get("industrial_load") == 0 and before.get("harvestable") == 0):
		print("生态入口 ", before)
		return
	if not _check("工坊 → 交易 → 生态园，草花蝶定价明确", await _garden() and _rows_valid()):
		return
	if not await _introduce() or not await _grow():
		return
	if not await _cycle(1):
		return
	await _panel(285, 15)
	if not _check("第二轮只等自然再生，第 2699 步尚缺一株", _sim_time(2699)
			and _counts() == [8, 8, 5] and _eco().harvestable == 2):
		return
	if not _check("第 2700 步再次具备三株盈余，没有重生废品", _sim_time(1)
			and _counts() == [9, 8, 5] and _eco().harvestable == 3 and game.sim.state.wastes.is_empty()):
		return
	if not await _cycle(2):
		return
	if not _check("两轮后重开，成品已售、原生金属零、塑料与有机未被替扣", _reopen() and _stock()
			and _counts() == [6, 8, 5] and game.sim.state.industry.products.is_empty()):
		return
	if not await _two_banks():
		return
	if not _check("回到选档页，一号档摘要未变", await _switch_menu()
			and FileAccess.get_sha256(source_slot) == source_digest):
		return
	_tap(game._slots.slot_rect(1))
	_finished = _check("一号档仍为空档进度，生态、图纸和货币没有串档", SaveManager.active_slot == 1
			and game.sim.state.materials.is_empty() and _counts() == [0, 0, 0] and _seeds() == [0, 0, 0]
			and game.sim.state.industry.coins == 0 and game.sim.state.industry.production.plans.is_empty())


func _rows_valid() -> bool:
	var ecosystem := _eco()
	var panel = game._workshop.get("ecology")
	if ecosystem.rows.size() != 3 or panel == null or not panel.active:
		return false
	for i in 3:
		if ecosystem.rows[i].species != SPECIES[i] or ecosystem.rows[i].price != PRICES[i]:
			return false
	return _counts() == [0, 0, 0] and _seeds() == [0, 0, 0]


func _counts() -> Array:
	return _eco().rows.map(func(row): return row.quantity)


func _seeds() -> Array:
	return _eco().rows.map(func(row): return row.stock)


func _choose(i: int, n: int) -> void:
	await _panel(55 + i * 100, 61)
	for j in n - 1:
		await _panel(74, 105)


func _pay(i: int, n: int) -> bool:
	var seeds := _seeds()
	var populations := _counts()
	seeds[i] += n
	await _choose(i, n)
	await _panel(144, 105, true)
	cash -= PRICES[i] * n
	return _check("购买 %s × %d，双触只支付 %d 币，不自动投放" % [SPECIES[i], n, PRICES[i] * n],
			_stock() and _seeds() == seeds and _counts() == populations)


func _introduce() -> bool:
	if not await _pay(2, 2):
		return false
	var original := game.sim.snapshot()
	await _panel(248, 105)
	if not _check("未达三株寄主时不能放归，蝴蝶库存仍在", game.sim.snapshot() == original and _seeds() == [0, 0, 2]):
		return false
	if not await _pay(0, 1):
		return false
	await _panel(248, 105)
	if not _check("种一株草，实扣一份草种", _counts() == [1, 0, 0] and _seeds() == [0, 0, 2] and _stock()):
		return false
	if not await _pay(1, 3):
		return false
	await _panel(248, 105)
	if not _check("种三株花，达到放归条件后仍需玩家确认", _counts() == [1, 3, 0] and _seeds() == [0, 0, 2]):
		return false
	await _choose(2, 2)
	await _panel(248, 105, true)
	if not _check("放归两只蝴蝶，三笔采购只花 62 币，苗种库存归零", _counts() == [1, 3, 2]
			and _seeds() == [0, 0, 0] and _stock() and cash == 28):
		print("投放 ", _eco())
		return false
	await _photo("introduced")
	await _panel(285, 15)
	return true


func _grow() -> bool:
	var started := game.sim.state.tick
	if not _check("第 899 步尚未繁殖，逐步模拟不跳过生长尾数", _sim_time(899) and _counts() == [1, 3, 2]
			and _eco().rows[0].elapsed == 899):
		return false
	if not _check("v16 中途重开不重置尾数；第 900 步才长第二株草", _reopen() and _sim_time(1) and _counts() == [2, 3, 2]):
		return false
	if not _check("未达蝴蝶数量目标时不得采收", _sim_time(4499) and _counts() == [6, 5, 3]
			and _eco().harvestable == 0 and _stock()):
		return false
	if not _check("第 5400 步达到采收目标，仅多出一株可采", _sim_time(1) and _counts() == [7, 6, 4]
			and _eco().harvestable == 1):
		print("生长 ", _eco())
		return false
	return _check("第一次等足 7200 步，草花蝶 9/7/4，三株盈余", _sim_time(1800)
			and game.sim.state.tick == started + 7200 and _counts() == [9, 7, 4] and _eco().harvestable == 3)


func _collect(round_no: int) -> bool:
	if not await _garden():
		return false
	var populations := _counts()
	populations[0] = 6
	if round_no == 1:
		await _photo("mature")
	await _panel(159, 135, true)
	if not _check("第 %d 轮采三留六，花蝶不减，获得三纤维" % round_no, _counts() == populations
			and _stock(0, 3) and _eco().harvestable == 0):
		print("采收 ", _eco())
		return false
	var once := game.sim.snapshot()
	await _panel(159, 135)
	if not _check("第 %d 轮保底种群不能再采" % round_no, game.sim.snapshot() == once):
		return false
	await _panel(255, 135, true)
	if not _check("第 %d 轮精制 3 纤维为 3 树脂" % round_no, _stock(0, 0, 3) and _counts() == populations):
		return false
	await _open_shop()
	await _panel(245, 46)
	cash -= 10
	return _check("第 %d 轮从零另购一金属仅扣 10 币" % round_no, _stock(1, 0, 3))


func _manual() -> bool:
	await _panel(62, 16)
	await _panel(139, 134)
	await _panel(148, 48)
	await _panel(147, 167)
	var preview: Dictionary = game._workshop.data.preview
	if not _check("树脂替代预览：外壳仅消耗 1 金属与 3 树脂", preview.get("product") == "casing"
			and preview.get("cost") == {"metal": 1, "bio_resin": 3} and _stock(1, 0, 3)):
		print("预览 ", preview)
		return false
	await _photo("substitute")
	await _panel(240, 134, true)
	if not _check("手工制造一件外壳，塑料库存未减少", _stock() and _only_product("casing")):
		return false
	await _panel(192, 16)
	await _panel(218, 46)
	var plans: Dictionary = game.sim.state.industry.production.plans
	if not _check("存入图纸仍有真实替代映射", plans.size() == 1
			and plans.plan_1.versions[0].get("substitutions") == {"bio_resin": 3}
			and plans.plan_1.versions[0].get("mapping") == {"bio_resin": "plastic"}):
		return false
	await _photo("blueprint")
	await _panel(192, 16)
	return true


func _automatic() -> bool:
	await _panel(192, 16)
	await _panel(225, 131)
	if not _check("正式产线预留树脂和金属，不预留塑料", _sim_time(1) and _stock(1, 0, 3)
			and game.sim.state.industry.production.job.get("cost") == {"metal": 1, "bio_resin": 3}):
		return false
	await _photo("reserved")
	await _panel(143, 131)
	await _panel(285, 15)
	if not _check("在制重开后第 89 步仍未扣料", _reopen() and _sim_time(88)
			and _stock(1, 0, 3) and game.sim.state.industry.products.is_empty()):
		return false
	return _check("第 90 步图纸兑现，不再自动开新批", _sim_time(1) and _only_product("casing")
			and _stock() and game.sim.state.industry.production.job.is_empty()
			and not game.sim.state.industry.production.running)


func _cycle(round_no: int) -> bool:
	var start := cash
	if not await _collect(round_no):
		return false
	if round_no == 1:
		if not await _manual():
			return false
	elif not await _automatic():
		return false
	var industry := game.sim.state.industry
	var key: String = industry.products.keys()[0]
	var price := Rules.product_price("casing", int(key.get_slice("/", 1)))
	await _open_shop()
	await _panel(247, 132, true)
	cash += price
	print("ECO CYCLE ", round_no, " ", key, " unit=", price, " wallet=", start, "→", cash,
			" materials=", game.sim.state.materials)
	return _check("第 %d 轮按品质卖出，补回购料成本且无剩余成品" % round_no, price >= 10 and cash >= start
			and _stock() and industry.products.is_empty() and game.sim.state.wastes.is_empty())


func _ready_east() -> bool:
	var w := game.sim.state
	var f: Dictionary = w.facilities.values()[0]
	for trip in 8:
		if _eco().quality >= 5000:
			return true
		for i in w.initial_waste_count:
			if not _pick_nearest():
				break
		if w.cargo.is_empty() or not _walk(f.pos):
			return false
		_touch(game._hud.button_rect().get_center())
		for i in 600:
			if f.input.is_empty():
				break
			_step(Vector2.ZERO)
		_touch(game._hud.workshop_rect().get_center())
		await _draw_frame()
		await _panel(254, 117)
		await _panel(285, 15)
		if not f.output.is_empty():
			return false
	return _eco().quality >= 5000


func _two_banks() -> bool:
	if not await _garden() or not await _pay(0, 1):
		return false
	await _panel(285, 15)
	var before := game.sim.snapshot()
	var guide := game.sim.query({"kind": &"directions", "id": 2})
	var early := game.sim.submit({"type": &"fast_travel", "payload": {"id": 2}})
	if not _check("西岸清场后可引路，未到访东岸不能快移或改变西岸种群",
			not guide.get("path", []).is_empty() and not guide.get("blocked", false)
			and not game._hud.is_region_open() and early.code == &"level_locked"
			and game.sim.snapshot() == before and not game.sim.query({"kind": &"visited"}).has(2)):
		return false
	if not _check("沿陆路实驶抵达二区，东岸地块没有继承西岸种群",
			_cross(2, Vector2.RIGHT) and _eco().supported and _counts() == [0, 0, 0] and _seeds() == [1, 0, 0]):
		return false
	if not await _garden():
		return false
	var untouched := game.sim.snapshot()
	await _panel(55, 61)
	await _panel(248, 105)
	if not _check("东岸未清理时禁止种植，不扣已买草种", _eco().quality < 5000 and game.sim.snapshot() == untouched):
		return false
	await _panel(285, 15)
	if not _check("靠实际清理提升东岸质量至 50% 以上", await _ready_east()):
		print("东岸 ", _eco(), " ", game.sim.state.robot.pos)
		return false
	if not await _garden():
		return false
	await _panel(55, 61)
	await _panel(248, 105)
	if not _check("将西岸买来的草种种在东岸，不重新扣款且只长东岸一株", _seeds() == [0, 0, 0] and _counts() == [1, 0, 0]
			and game.sim.state.industry.coins == cash):
		return false
	await _photo("east")
	await _panel(285, 15)
	print("EAST BANK tick=", game.sim.state.tick, " quality=", _eco().quality, " plots=", game.sim.snapshot().ecology.plots)
	if not _check("二区重开后两岸仍为不同地块，东岸草正常繁殖", _reopen() and _sim_time(900)
			and _counts() == [2, 0, 0] and _seeds() == [0, 0, 0]):
		return false
	return _check("返回原河岸，保留原种群并在离区期间继续生长", _cross(1, Vector2.LEFT)
			and _counts()[0] > 6 and _counts()[1] == 8 and _counts()[2] >= 5 and _seeds() == [0, 0, 0]
			and game.sim.state.industry.coins == cash)
