extends "res://tests/test_biome_journey.gd"

## 06.2 / 10.1 读取西水实际可达点，去程用屏幕摇杆，采收与交易走正式触控。
## 清废复用 H1 的方向输入，等待用正常模拟步；不注资、不预设种群或装备、不修改墙钟。
const KELP := "kelp_biomass"
const GUILD := "growers_guild"


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/kelp-journey-" + label + ".png")


func _kelp() -> Dictionary:
	return game.sim.query({"kind": "kelp"})


func _valid_account(harvested: int, coins: int, populations: Array) -> bool:
	var w := game.sim.state
	return w.material_count("metal") == 18 and w.material_count("plastic") == 41 \
			and w.material_count("organic") == 36 and w.material_count(KELP) == harvested \
			and w.material_count("plant_fiber") == 0 and w.material_count("bio_resin") == 0 \
			and w.cargo.is_empty() and w.industry.coins == coins and w.industry.products.is_empty() \
			and _numbers(_view(true), "quantity") == populations and _numbers(_view(true), "stock") == [0, 0, 0] \
			and _counts() == [0, 0, 0] and _seeds() == [1, 0, 0] and w.water.taken.size() == 23


func _renewable_story() -> void:
	_tap(game._slots.slot_rect(1))
	source_slot = SaveManager.path(SaveManager.SAVE)
	if not await _switch_menu():
		return
	source_digest = FileAccess.get_sha256(source_slot)
	if not _check("二号档选择种子 38157，先用摇杆清完西岸 36 件陆地废品",
			not source_digest.is_empty() and await _pick_slot(2, SITE_SEED) and await _clear_land()
			and game.sim.state.initial_waste_count == 36):
		return
	if not await _gear() or not await _sea_story():
		return
	if not _check("两套装备和 23 件水货均入账，卖 40 金属的 120 币全用于苗种，未产任何海藻原料",
			_valid_account(0, 0, [3, 1, 2])):
		return
	var founders_tick := game.sim.state.tick
	print("KELP FOUNDERS tick=", founders_tick, " wallet=0 ", game.sim.state.materials)
	if not _check("首批礁鱼未达四只前，不能把自然生长当作可采收入",
			_sim_time(5399) and _valid_account(0, 0, [8, 3, 3]) and _reopen()):
		return
	var current := _kelp()
	if not _check("未达标前查询无作业订单或出售报价、原料为零", current.has("quote")
			and current.quote.is_empty() and not current.available and current.stored == 0
			and current.has("sale_offer") and current.sale_offer.quote.is_empty()):
		print("KELP initial ", current)
		return
	_finished = await _sea_income(founders_tick)


func _bed() -> bool:
	var w = game._workshop
	if w.visible and w.ecology.active and w.ecology.get("service") == "kelp":
		return true
	if not await _garden():
		return false
	if not w.ecology.west:
		await _panel(266, 39)
	await _panel(155, 135)
	return w.visible and w.ecology.west and w.ecology.get("service") == "kelp" \
			and w.data.ecology.west_water.get("kelp") == _kelp()


func _finger(down: bool) -> void:
	var stick := game._joystick
	var event := InputEventScreenTouch.new()
	event.index = 3
	event.pressed = down
	event.position = stick.get_transform() * stick.idle_center()
	game._input(event)


func _steer_to(target: Vector2) -> bool:
	var world := game.sim.state
	var wet := world.water
	var map := game.sim.map
	var path := AStarGrid2D.new()
	path.region = Rect2i(-W.WIDTH, 0, W.WIDTH + map.width, map.height)
	path.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	path.update()
	for y in map.height:
		for x in range(-W.WIDTH, map.width):
			var cell := Vector2i(x, y)
			if not wet.can_stand(map, Vector2(cell) + Vector2.ONE * 0.5, world.robot.radius):
				path.set_point_solid(cell)
	var cells := path.get_id_path(Vector2i(world.robot.pos.floor()), Vector2i(target.floor()))
	if cells.is_empty() or game._workshop.visible:
		return false
	var start := world.tick
	var stick := game._joystick
	var drag := InputEventScreenDrag.new()
	drag.index = 3
	_finger(true)
	for cell in cells:
		var goal := Vector2(cell) + Vector2.ONE * 0.5
		for i in 100:
			var diff: Vector2 = goal - world.robot.pos
			if diff.length() < 0.075:
				break
			if not stick._active or i == 99:
				print("KELP 航路阻塞 ", world.robot.pos, " → ", goal)
				_finger(false)
				return false
			drag.position = stick.get_transform() * (stick.idle_center() + 12.0 * (diff * 4.0).limit_length())
			game._input(drag)
			game._process(1.0 / Simulation.STEPS_PER_SECOND)
	_finger(false)
	game._process(1.0 / Simulation.STEPS_PER_SECOND)
	await _draw_frame()
	print("KELP SAIL ", start, " → ", world.tick, " target=", target, " cells=", cells.size(),
			" arrived=", world.robot.pos, " populations=", _numbers(_view(true), "quantity"))
	return not stick._active and game.sim._move_input == Vector2.ZERO and world.tick > start \
			and world.robot.pos.distance_to(target) <= 0.1 and world.robot.pos.x < 0.0 \
			and wet.form(world.robot.pos) == W.SURFACE


func _refused(kind: String, quote: Dictionary) -> bool:
	var before := game.sim.snapshot()
	var result := game.sim.submit({"type": kind, "payload": quote})
	return not result.ok and result.events.is_empty() and result.data.is_empty() \
			and before == game.sim.snapshot()


func _monitor_bed() -> bool:
	var hud := game._hud
	var button: Rect2 = hud.call("kelp_rect")
	_touch(button.get_center())
	await _draw_frame()
	return game._workshop.visible and game._workshop.ecology.get("service") == "kelp" \
			and game._workshop.data.ecology.west_water.kelp == _kelp()


func _sail() -> bool:
	for attempt in 4:
		var k := _kelp()
		if k.ready:
			return await _bed()
		if not k.available or not k.quote.is_empty():
			return false
		if game._hud.get("kelp") == {}:
			if not await _bed():
				return false
			var before := game.sim.snapshot()
			await _panel(52, 135)
			if game._workshop.visible or game._hud.get("kelp") == {} or before != game.sim.snapshot():
				print("未起航 ", game._hud.get("kelp"), " ", game._workshop.visible)
				return false
		if not await _steer_to(k.target):
			return false
		if _kelp().ready:
			return await _monitor_bed()
		# 航行途中自然增殖时重新读取取材点，不能用早先的坐标越界取材。
	return false


func _take_one() -> bool:
	var k := _kelp()
	if not k.ready or k.population <= k.keep or k.quote.get("quantity") != 1 or k.stored < 0:
		return false
	var before := game.sim.snapshot()
	var populations := _numbers(_view(true), "quantity")
	populations[0] -= 1
	await _panel(250, 135, true)
	var current := _kelp()
	print("KELP CUT tick=", before.tick, " ", k.population, "→", current.population, " stored=", current.stored)
	return game.sim.state.tick == before.tick and _numbers(_view(true), "quantity") == populations \
			and current.stored == k.stored + 1 and current.population == k.population - 1 \
			and current.population >= 6 and game._hud.get("kelp") == {} \
			and game.sim.state.industry.coins == before.industry.coins and _refused("harvest_kelp", k.quote)


func _floor() -> bool:
	for i in 12:
		if _kelp().population == 6:
			return true
		if not await _sail() or not await _take_one():
			return false
	return false


func _sale() -> Dictionary:
	return _kelp().sale_offer


func _pending_kelp() -> Dictionary:
	return game._workshop.ecology.kelp.pending.duplicate(true)


func _trade_one() -> bool:
	var offer := _sale()
	var n: int = _kelp().stored
	var price := 4 if offer.docked else 3
	var before := game.sim.snapshot()
	var start := game.sim.state.industry.coins
	if offer.merchant_id != GUILD or offer.id != KELP or offer.available != n \
			or offer.quantity != 1 or offer.price != price or offer.quote.is_empty():
		return false
	await _panel(152, 135, true)
	if _pending_kelp() != offer.quote or before != game.sim.snapshot():
		return false
	await _panel(250, 135, true)
	print("KELP SOLD tick=", before.tick, " price=", price, " left=", _kelp().stored,
			" cash=", game.sim.state.industry.coins)
	return _pending_kelp().is_empty() and game.sim.state.tick == before.tick \
			and game.sim.state.industry.coins == start + price and _kelp().stored == n - 1 \
			and before.ecology == game.sim.snapshot().ecology and _refused("merchant_sale", offer.quote)


func _sea_income(founders_tick: int) -> bool:
	if not _check("只再推进一步便是 9 藻、4 叶、4 鱼；远离目标有余量而无凭据",
			_sim_time(1) and _valid_account(0, 0, [9, 4, 4]) and _kelp().available
			and not _kelp().ready and _kelp().surplus == 3 and _kelp().keep == 6 and _kelp().quote.is_empty()):
		print("KELP 达标 ", _kelp())
		return false
	var start := game.sim.snapshot()
	if not _check("从陆地西水页进入藻床，面板目标与实时查询一致", await _bed()):
		return false
	await _panel(250, 135)
	if not _check("未到位时原料、种群、钱包均不变", game.sim.snapshot() == start):
		return false
	await _photo("ashore")
	await _panel(52, 135)
	if not _check("追踪仅标记西海实际水面，不会自动行驶或扣款",
			game._hud.get("kelp") != null and not game._hud.kelp.is_empty() and not game._workshop.visible
			and game.sim.snapshot() == start and _kelp().target.x < 0 and _sim_time(2)
			and game.sim.snapshot().robot == start.robot):
		return false
	await _photo("tracking")
	if not _check("真实拖动虚拟摇杆到达负 x 浅水，HUD 热点重新打开作业页",
			await _sail() and _kelp().ready and _kelp().quote.has("quote_id")):
		print("KELP 靠岸 ", _kelp())
		return false
	await _photo("at-bed")
	var token: Dictionary = _kelp().quote
	var changed := token.duplicate(true)
	changed.quantity = 2
	if not _check("订单改成两份被拒，合法旧单重开后也拒，真实位置和存档不变",
			_refused("harvest_kelp", changed) and _reopen() and _refused("harvest_kelp", token)
			and _kelp().ready and _kelp().quote != token and game._hud.kelp.is_empty()):
		return false
	if not _check("同帧双指只采一份、停止追踪，不把藻材当纤维或自动成交",
			await _bed() and await _take_one() and _valid_account(1, 0, [8, 4, 4])):
		return false
	await _photo("first-cut")
	if not _check("实驾追踪变动目标逐株采到 6/4/4，三份入库，保留繁殖底线",
			await _floor() and _valid_account(3, 0, [6, 4, 4])):
		print("KELP 采底 ", _kelp())
		return false
	start = game.sim.snapshot()
	await _panel(250, 135, true)
	if not _check("不可再采，保留线重开不丢种群或已入库三份", not _kelp().available
			and _kelp().quote.is_empty() and start == game.sim.snapshot() and _reopen()
			and _valid_account(3, 0, [6, 4, 4]) and await _bed()):
		return false
	await _photo("floor")
	start = game.sim.snapshot()
	var original := _sale()
	await _panel(152, 135, true)
	if not _check("园艺商会核价只展示本笔单价，不会提前扣货", original.available == 3
			and original.docked and original.price == 4
			and _pending_kelp() == original.quote and start == game.sim.snapshot()):
		return false
	await _photo("sale-preview")
	await _panel(52, 135)
	var forged: Dictionary = original.quote.duplicate(true)
	forged.quantity = 2
	if not _check("擅自改成两份的订单未扣库发钱，仍可使用原单", _refused("merchant_sale", forged)
			and _sale().quote == original.quote):
		return false
	if not _check("取消交易不改账，下一笔同帧重复确认只能出售一份",
			_pending_kelp().is_empty() and start == game.sim.snapshot() and await _trade_one()
			and _valid_account(2, original.price, [6, 4, 4])):
		return false
	await _photo("sale")
	var old: Dictionary = _sale().quote
	await _shut()
	var remains: int = 900 - _view(true).rows[0].elapsed
	if not _check("自然恢复前一刻重启，余量不丢、先前未成交的报价失效",
			remains > 1 and _sim_time(remains - 1) and _reopen() and _kelp().population == 6
			and _view(true).rows[0].elapsed == 899 and _refused("merchant_sale", old)):
		return false
	if not _check("下一步新长一株，仍须到实地逐株采，三份实物不自动兑币",
			_sim_time(1) and _kelp().population == 7 and _kelp().stored == 2 and await _sail()
			and await _take_one() and _valid_account(3, original.price, [6, 4, 4])):
		return false
	old = _sale().quote
	var docked: bool = _sale().docked
	await _shut()
	var to_next := M.VISIT_TICKS - game.sim.state.tick % M.VISIT_TICKS
	# 新的实际航行用时使换班晚于第4次浮叶生长。保留原换班与入账，
	# 验证原60秒浮叶与30秒海藻周期恰好同时到期，不发藻料或星币。
	var to_leaf := founders_tick + 4 * 60 * Simulation.STEPS_PER_SECOND - game.sim.state.tick
	if not _check("换班途中浮叶与海藻同拍自然生长，库存、余额与礁鱼不变",
			to_leaf > 1 and to_leaf < to_next and _sim_time(to_leaf - 1)
			and _valid_account(3, original.price, [6, 4, 4])
			and _sim_time(1) and _valid_account(3, original.price, [7, 5, 4])):
		print("KELP LEAF ", game.sim.state.tick, " ", _numbers(_view(true), "quantity"))
		return false
	if not _check("按真实时钟换班，远程价 3、到港价 4，旧报价不能沿用",
			_sim_time(to_next - to_leaf) and _refused("merchant_sale", old) and _sale().docked != docked
			and _sale().price + original.price == 7 and _kelp().stored == 3 and await _bed()):
		return false
	var last: Dictionary = _sale().quote
	var second: int = _sale().price
	if not _check("换班后逐份卖完三份实物，远近两轮到账均按实价",
			await _trade_one() and await _trade_one() and await _trade_one() and _kelp().stored == 0
			and game.sim.state.industry.coins == original.price + second * 3 and _sale().quote.is_empty()):
		return false
	start = game.sim.snapshot()
	await _panel(152, 135, true)
	if not _check("仓空时不可再次出售，重开仅保留四份成交款", start == game.sim.snapshot()
			and _reopen() and _refused("merchant_sale", last)):
		return false
	await _shut()
	var earned := game.sim.state.industry.coins
	if not _check("四次原料实售共 4 + 3 + 3 + 3，七藻五叶四鱼，新余量未采未卖",
			_valid_account(0, 13, [7, 5, 4]) and _kelp().surplus == 1 and _kelp().available
			and game.sim.snapshot().schema_version >= 26):
		return false
	print("KELP FINISH t=", game.sim.state.tick, " wallet=", earned, " marine=", _numbers(_view(true), "quantity"))
	if not _check("同进程新开同种子三号档，旧采收与交易凭据均无效，未种海藻也无收益",
			await _switch_menu() and await _pick_slot(3, SITE_SEED) and _refused("harvest_kelp", token)
			and _refused("merchant_sale", last) and _kelp().stored == 0 and game.sim.state.industry.coins == 0
			and _numbers(_view(true), "quantity") == [0, 0, 0]):
		return false
	if not await _switch_menu():
		return false
	_tap(game._slots.slot_rect(2))
	return _check("回到真实二号档，收益与种群不串档，默认槽原样不动",
			not game._slots.visible and game.sim.snapshot() == start and game.sim.state.industry.coins == earned
			and FileAccess.get_sha256(source_slot) == source_digest)
