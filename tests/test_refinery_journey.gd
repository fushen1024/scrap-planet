extends "res://tests/test_habitat_journey.gd"

## 05.2 / 06.2 / 10.1 真实首岸清理、生产、引种、放置、供电、接仓与续档。
## 通过触控和摇杆方向操作，等待期加速逐步模拟；总仓上限另从中途快照按实价执行生产命令，无注入。
const Work := preload("res://core/powered_work.gd")
const SITE := Vector2(4.5, 28.5)
const KIT := "factory_kit/2"
var _site := Vector2.ZERO
var _legacy_wire := []
var _ordinary := Vector2.ZERO


func _run() -> void:
	_boot()
	var ready := await _test_refinery()
	if ready:
		ready = await _cross_back()
	_check("精炼专线旅程走到底，原槽不动", ready and FileAccess.get_sha256(source_slot) == source_digest)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if ready and failed == 0 else 1)


## After the real paid operations, drive a round trip across the seam. Nothing here purchases a route.
func _cross_back() -> bool:
	var before: Dictionary = game.sim.snapshot()
	if not _check("原岸未先发快移权，实际驾驶入东岸无重复机组、扣款或交货",
			not game.sim.query({"kind":&"visited"}).has(2) and _cross(2,Vector2.RIGHT)
			and not _field().installed and game.sim.snapshot().refineries == before.refineries
			and game.sim.snapshot().materials == before.materials and game.sim.state.industry.coins == cash):
		return false
	if not _check("异岸实际存读后驾驶回原址，收费、线路和收货库存原样", _reopen_east()
			and game.sim.state.level_id == 2 and _cross(1,Vector2.LEFT) and _field().position == _site
			and game.sim.state.industry.coins == cash):
		return false
	var after: Dictionary = game.sim.snapshot()
	return _check("往返未产生重复付款、卸收、搬迁或重建", after.refineries == before.refineries
		and after.depots == before.depots and after.materials == before.materials
		and after.industry.products == before.industry.products and FileAccess.get_sha256(source_slot) == source_digest)


## Use the exact encoded JSON value for the fractional buff clock; all gameplay fields stay exact.
func _reopen_east() -> bool:
	var east: Dictionary = game.sim.snapshot()
	var encoded: Dictionary = JSON.parse_string(JSON.stringify(east, "", true, true))
	if absf(east.buff_timer - encoded.buff_timer) > 1e-12:
		return false
	east.buff_timer = encoded.buff_timer
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	_boot()
	_tap(game._slots.slot_rect(2))
	return not game._slots.visible and not SaveManager.recovered and SaveManager.active_slot == 2 \
		and game.sim.snapshot() == east and FileAccess.get_sha256(source_slot) == source_digest


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	if label in ["preview", "line", "moving"]:
		for i in 210:
			await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/refinery-journey-" + label + ".png")


func _field() -> Dictionary:
	return game.sim.query({"kind": "refinery"})


func _power() -> Dictionary:
	return game.sim.query({"kind": "power"})


func _close() -> void:
	if game._workshop.visible:
		await _panel(284, 16)


func _open() -> void:
	if not game._workshop.visible:
		_touch(game._hud.workshop_rect().get_center())
		await _draw_frame()


func _aim(pos: Vector2) -> void:
	var pixel := game.get_canvas_transform() * (pos * WorldView.TILE)
	_touch(game._hud.get_transform().affine_inverse() * pixel)
	await _draw_frame()


func _accept(confirm: bool) -> void:
	var button := game._hud.confirm_rect() if confirm else game._hud.cancel_rect()
	_touch(button.get_center())
	await _draw_frame()


func _workshop_stock() -> bool:
	_tap(game._slots.slot_rect(1))
	source_slot = SaveManager.path(SaveManager.SAVE)
	if not is_instance_valid(game._workshop) or not await _switch_menu():
		return false
	source_digest = FileAccess.get_sha256(source_slot)
	if not _check("另开二槽，38157 无注资首批废品实际采集、卸载与回收", not source_digest.is_empty()
			and await _pick_slot(2, SITE_SEED)):
		return false
	var w := game.sim.state
	for trip in w.initial_waste_count:
		if w.wastes.is_empty():
			break
		await _close()
		if not await _gather():
			return false
	_ordinary = w.facilities.values()[0].pos
	plastic = 18
	organic = 24
	if not _check("36 件陆地废品清零，实得 30 金属、18 塑料、24 有机，余额零", w.initial_waste_count == 36
			and w.wastes.is_empty() and w.cargo.is_empty() and _stock(30) and w.industry.products.is_empty()):
		return false
	await _panel(62, 16)
	await _panel(188, 135)
	for i in 2:
		for x in [55, 154, 253]:
			await _panel(x, 45)
			await _panel(240, 134, true)
	plastic -= 6
	organic -= 2
	print("REFINERY KITS ", w.industry.products, " ", w.materials, " ", w.tick, " ordinary=", _ordinary)
	if not _check("两个合金坯经转子制成两件不同档套件，净耗 12/6/2",
			_stock(18) and w.industry.products == {"factory_kit/1": 1, KIT: 1}):
		return false
	await _open_shop()
	for i in 3:
		for j in [8, 6, 22][i]:
			await _panel(158, 46 + i * 27)
	cash = 80
	plastic -= 6
	organic -= 22
	if not _check("只售 8/6/22，筹足 80 币承担引种和两条线路", _stock(10)):
		return false
	await _panel(24, 16)
	await _panel(254, 167)
	await _panel(45, 72)
	await _panel(258, 132)
	await _panel(158, 132, true)
	await _panel(254, 46)
	await _close()
	plastic -= 2
	if not _check("实际出资 3/2 装太阳能并关基础供电，单机只供 24", _stock(7)
			and _power().installed.kind == "solar" and not _power().starter_enabled and _power().supply == 24):
		return false
	await _open()
	await _panel(62, 16)
	await _panel(139, 134)
	await _panel(148, 48)
	await _panel(148, 48)
	await _panel(148, 76)
	await _panel(240, 134, true)
	await _panel(192, 16)
	await _panel(218, 46)
	await _close()
	plastic -= 1
	return _check("实制轴承并保存图纸，不提前开机", _stock(5) and w.industry.production.plans.size() == 1
			and not w.industry.production.running and w.industry.products.size() == 3)


func _depot() -> bool:
	await _open()
	await _panel(192, 16)
	await _panel(147, 16)
	await _panel(82, 131)
	if not game._placing:
		return false
	await _aim(SITE)
	if game._pending_layout.get("payload", {}).get("position") != SITE:
		return false
	await _accept(true)
	plastic -= 2
	if not _check("原仓库用 3 金属 2 塑料建成，预留足够支持一批轴承", _stock(2)
			and game.sim.state.logistics.depots.size() == 1):
		return false
	await _panel(230, 131)
	var price: int = game._pending_layout.get("payload", {}).get("price", 0)
	await _accept(true)
	await _close()
	cash -= price
	var row: Dictionary = game.sim.state.logistics.depots[0]
	print("REFINERY DEPOT ", row, " cash=", cash)
	_legacy_wire = row.path.duplicate()
	return _check("普通处理场接仓已真实付费，线路驻留，与专线分账", price == 5 and _legacy_wire.size() == 6
			and _legacy_wire.front() == _ordinary and _legacy_wire.back() == SITE and _stock(2) and row.connected)


func _harvest() -> bool:
	if not await _garden():
		return false
	for i in 3:
		var n: int = [1, 3, 2][i]
		await _choose(i, n)
		await _panel(144, 105, true)
		cash -= PRICES[i] * n
		await _panel(248, 105, true)
	await _close()
	if not _check("支付 62 币恢复草花蝶 1/3/2，余 13 币，尚无可采盈余", _stock(2) and cash == 13
			and _counts() == [1, 3, 2] and _seeds() == [0, 0, 0] and _eco().harvestable == 0):
		return false
	for i in 3:
		if not _sim_time(9900 if i == 0 else 5400) or _eco().harvestable != 6 or not await _garden():
			return false
		await _panel(159, 135)
		await _panel(159, 135)
		await _close()
		if not _stock(2, (i + 1) * 6) or _counts()[0] != 6:
			return false
	print("REFINERY FIBER ", game.sim.state.tick, " ", game.sim.state.materials, " ", _counts(), " wallet=", cash)
	return _check("连续三轮正常生长和手采，无野生原料补给，18 纤维、0 树脂", _stock(2, 18)
			and _counts() == [6, 8, 6] and _reopen())


func _intact() -> bool:
	var w := game.sim.state
	var depots := w.logistics.depots
	return w.facilities.size() == 1 and w.facilities.values()[0].pos == _ordinary and depots.size() == 1 \
			and depots[0].pos == SITE and depots[0].connected and depots[0].path == _legacy_wire \
			and depots[0].packet.is_empty() and depots[0].remaining == 0 and game.sim.snapshot().freight.is_empty()


func _distinct() -> bool:
	return _intact() and _field().position == _site and _field().port == _site + Vector2.DOWN \
			and _field().kit == KIT and game.sim.state.industry.products.get("factory_kit/1") == 1 \
			and not game.sim.state.industry.products.has(KIT)


func _denied(action: String, payload: Dictionary) -> bool:
	var original := game.sim.snapshot()
	var result := game.sim.submit({"type": action, "payload": payload})
	return not result.ok and result.events.is_empty() and game.sim.snapshot() == original


func _panel_site() -> bool:
	if not await _garden():
		return false
	await _panel(35, 135)
	await _panel(52, 135)
	return game._workshop.visible and game._workshop.refinery.active


func _placement() -> bool:
	if not _walk(Vector2(7.5, 30.5)) or not _reopen():
		print("驾驶至站点附近失败 ", game.sim.state.robot.pos)
		return false
	await _draw_frame()
	var complete_label := "中心已清" if game.sim.state.water.geo != null else "陆地原废已清"
	if not _check("西岸陆地原废已清，重进横幅不再误报极小残尘为 99%",
			game.sim.state.wastes.is_empty() and complete_label in game._hud._banner_sub
			and "99%" not in game._hud._banner_sub):
		print("横幅 ", game._hud._banner_sub)
		return false
	if not _check("纤维详情进入精炼页，展示两件真库存，默认未建", await _panel_site()
			and _field().kits == {"factory_kit/1": 1, KIT: 1} and not _field().installed and _intact()):
		print("面板 ", _field())
		return false
	var original := game.sim.snapshot()
	await _panel(156, 98)
	await _photo("kit")
	await _panel(250, 135)
	if game._layout_kind != "refinery":
		return false
	await _aim(SITE)
	if not _check("点已建仓格，整块占用冲突，不生成扣件报价", game._hud.layout_warning
			and game._pending_layout.is_empty() and original == game.sim.snapshot()):
		print("占用检验 ", game._pending_layout, " ", game._hud.layout_prompt)
		return false
	_site = Vector2(3.5, 31.5)
	var quote := game.sim.query({"kind": "refinery_build_quote", "position": _site, "kit": KIT})
	await _aim(_site)
	if not _check("真实 3×3 土地与稀有套件预览，无预扣", not quote.is_empty()
			and game._pending_layout.get("payload") == quote and game._world_view.layout_preview.position == _site
			and game._hud.layout_confirm_drawn and original == game.sim.snapshot()):
		print("候选 ", quote, " ", game._pending_layout, " ", game._hud.layout_prompt)
		return false
	await _photo("preview")
	await _accept(false)
	if not _check("取消回到选件页，未扣币或材料", not game._placing and game._workshop.refinery.active
			and game.sim.snapshot() == original):
		return false
	await _panel(156, 98)
	await _panel(250, 135)
	await _aim(_site)
	await _accept(true)
	print("REFINERY BUILT ", game.sim.state.tick, " ", _field().position, " ", _field().port, " ", _field().kit)
	if not _check("实扣稀有套件一件，优秀件不动，普通场、原连接和跨区运输不变", _field().installed
			and not _field().enabled and _stock(2, 18) and _distinct() and _denied("build_refinery", quote)):
		print("已建 ", _field(), " ", game.sim.state.industry.products)
		return false
	await _close()
	return _check("默认停机跨过完整周期，零扣料、零出货、无耗电", _sim_time(90) and _field().input == 0
			and _field().output == 0 and _power().refinery_lines == 0 and _stock(2, 18) and _reopen() and _distinct())


func _paired(steps: int, credit: int) -> bool:
	var a: Dictionary = game.sim.state.industry.production.job
	var f: Dictionary = _field().job
	return _field().input == 3 and _field().output == 0 and a.get("remaining") == steps \
			and f.get("remaining") == steps and a.get("work_credit", 0) == credit \
			and f.get("work_credit", 0) == credit and _stock(2, 15)


func _operate() -> bool:
	if not await _panel_site():
		return false
	var original := game.sim.snapshot()
	for i in 3:
		await _panel(135, 105)
	await _panel(210, 105)
	if not _check("精炼保留 3 和启用只是草稿", original == game.sim.snapshot()
			and game._workshop.refinery.keep == 3 and game._workshop.refinery.enabled):
		return false
	await _panel(270, 105, true)
	await _close()
	await _open()
	await _panel(192, 16)
	await _panel(225, 131)
	if not _sim_time(1):
		return false
	var power := _power()
	print("REFINERY SPLIT ", power.supply, " ", power.demand, " ", _field().job)
	if not _check("24 太阳能同时供精炼与轴承，实扣纤维 3，两线只走半步", _paired(90, Work.SCALE >> 1)
			and _field().enabled and _field().keep == 3 and power.supply == 24 and power.demand == 48
			and power.refinery_lines == 1 and power.efficiency == 0.5):
		print("分电失败 ", _field(), " ", power, " ", game.sim.state.industry.production.job)
		return false
	await _panel(143, 131)
	await _close()
	if not _check("只停后续轴承生产，重开保留两线在制、余数与精炼原料去向", _reopen()
			and _paired(90, Work.SCALE >> 1) and not game.sim.state.industry.production.running):
		return false
	if not _check("第 179 步仍差半步，箱子与全局库存均未提前到货", _sim_time(178)
			and _paired(1, Work.SCALE >> 1) and _field().collect_quote.is_empty()):
		return false
	if not await _panel_site():
		return false
	await _photo("partial")
	await _close()
	plastic -= 1
	if not _check("第 180 步同批完成，轴承付料，三树脂只入本地箱", _sim_time(1)
			and _field().output == 3 and _field().input == 0 and _stock(0, 15)
			and game.sim.state.industry.production.job.is_empty() and _distinct()):
		print("半速完成 ", _field(), " ", game.sim.state.materials)
		return false
	var old: Dictionary = _field().collect_quote
	if not _check("产线停后 90 步再成三份，箱满六份，旧提取额失效", not old.is_empty() and _sim_time(89)
			and _field().job.remaining == 1 and _field().input == 3 and _field().output == 3 and _stock(0, 12)
			and _sim_time(1) and _field().output == 6 and _field().limit == 6 and _denied("collect_refinery", old)):
		return false
	if not _check("满箱等待整个周期也不预扣第三批，零负载，重开保留", _sim_time(90) and _stock(0, 12)
			and _field().input == 0 and _power().demand == 0 and _field().reason == &"output_full"
			and _reopen() and _field().output == 6 and _stock(0, 12)):
		return false
	if not await _panel_site():
		return false
	await _photo("full")
	for i in 6:
		await _panel(135, 105)
	await _panel(270, 105)
	var whole: Dictionary = _field().collect_quote
	await _panel(52, 135, true)
	print("REFINERY LOCAL ", game.sim.state.tick, " ", game.sim.state.materials, " ", _field().keep)
	return _check("手提六份只入账一次，再留九份纤维供专线精炼", not whole.is_empty() and _field().keep == 9
			and _field().output == 0 and _stock(0, 12, 6) and _denied("collect_refinery", whole) and _distinct())


func _move_price(position: Vector2) -> Dictionary:
	return game.sim.query({"kind": "relocation", "target": "depot", "position": position, "index": 0})


func _paid() -> bool:
	var original := game.sim.snapshot()
	var bid := game.sim.query({"kind": "refinery_route", "index": 0})
	var move := _move_price(Vector2(6.5, 28.5))
	print("REFINERY PATH ", bid.get("path"), " length=", bid.get("length"), " move=", move.get("price"))
	if not _check("真实端口至仓库的四邻域最短路：5 格 5 币 30 步", not bid.is_empty() and not move.is_empty()
			and bid.path.front() == _site + Vector2.DOWN and bid.path.back() == SITE and bid.length == 5
			and bid.price == 5 and bid.ticks == 30 and bid.path.size() == 6):
		return false
	for i in range(1, bid.path.size()):
		var offset: Vector2 = bid.path[i] - bid.path[i - 1]
		if offset not in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
			return false
	await _panel(250, 135, true)
	if not _check("专线付费预览真实路径，第二指不能代付", game._layout_kind == "refinery_route"
			and game._pending_layout.get("payload") == bid and game._world_view.layout_preview.path == bid.path
			and original == game.sim.snapshot()):
		return false
	await _photo("line")
	await _accept(false)
	if not _check("取消专线，无费无变更", original == game.sim.snapshot() and game._workshop.refinery.active):
		return false
	await _panel(250, 135)
	await _accept(true)
	cash -= bid.price
	if not _check("只付一次 5 币，普通处理场线路仍在，原可迁仓报价失效", _stock(0, 12, 6) and cash == 8
			and _distinct() and _field().route.path == bid.path and _move_price(move.position).is_empty()
			and _denied("move_depot", move) and _denied("connect_refinery", bid)):
		return false
	await _close()
	return true


## 只在正常接线后的临时分支继续玩到自动仓上限，不向任一快照塞钱、物种或材料。
## 原料全靠实际生长，合法命令按正式报价买卖；出发前、结束后主游戏一字不改。
func _cap_branch() -> bool:
	var original := game.sim.snapshot()
	var copy := Simulation.new()
	if not copy.restore(original).ok:
		return false
	var settings := {"world_seed": SITE_SEED, "level_id": 1, "enabled": false, "keep": 9}
	if not copy.submit({"type": "set_refinery", "payload": settings}).ok:
		return false
	var cut := {"world_seed": SITE_SEED, "level_id": 1, "species": "fiber_grass", "quantity": 3}
	for i in 31:
		copy.advance_to(copy.state.tick + 2700)
		if not copy.submit({"type": "harvest_fiber", "payload": cut}).ok \
				or not copy.submit({"type": "refine_fiber", "payload": {"batches": 1}}).ok:
			print("手提余量不足 ", i, " ", copy.state.materials)
			return false
	if not _check("同源分支另 31 轮采割精制 93，连原有 6 满 99，未动主档",
			copy.state.material_count("bio_resin") == 99 and copy.state.material_count("plant_fiber") == 12
			and copy.query({"kind": "ecology"}).rows[0].quantity == 6 and game.sim.snapshot() == original):
		return false
	settings.enabled = true
	if not copy.submit({"type": "set_refinery", "payload": settings}).ok:
		return false
	copy.advance_to(copy.state.tick + 120)
	var held := copy.query({"kind": "refinery"})
	print("REFINERY CAP ", copy.state.tick, " ", copy.state.materials, " held=", held.packet, " blocked=", held.blocked)
	if not _check("总仓已满，真实三树脂整包到达待收，不能断线或冒领", held.packet == 3 and held.blocked
			and held.remaining == 0 and held.disconnect_quote.is_empty() and held.collect_quote.is_empty()
			and copy.state.material_count("bio_resin") == 99 and copy.state.material_count("plant_fiber") == 9):
		return false
	var loaded := Simulation.new()
	if not loaded.restore(JSON.parse_string(JSON.stringify(copy.snapshot(), "", true, true))).ok:
		return false
	loaded.advance_to(loaded.state.tick + 90)
	var kit := {"action": "sell", "id": "factory_kit/1"}
	var metal := {"action": "buy", "id": "metal", "quantity": 1}
	var part := {"amounts": [1, 0, 0], "substitutions": {"bio_resin": 3}}
	if not _check("JSON 重开仍堵，卖出多余优秀套件、买金属、生产外壳腾空 3",
			loaded.query({"kind": "refinery"}).blocked and loaded.submit({"type": "trade", "payload": kit}).ok
			and loaded.submit({"type": "trade", "payload": metal}).ok and loaded.state.industry.coins == cash + 32 - 10
			and loaded.submit({"type": "manufacture", "payload": part}).ok and loaded.state.material_count("bio_resin") == 96):
		print("分支库存 ", loaded.state.industry.products, " ", loaded.state.materials, " ", loaded.state.industry.coins)
		return false
	var events := loaded.advance_to(loaded.state.tick + 60)
	var arrivals := events.filter(func(e): return e.type == &"refinery_arrived")
	return _check("腾位下一步只到账一包，继续等待不重发，主档仍旧", arrivals.size() == 1
			and arrivals[0].tick == copy.state.tick + 91 and loaded.state.material_count("bio_resin") == 99
			and loaded.query({"kind": "refinery"}).packet == 0 and game.sim.snapshot() == original)


func _delivery() -> bool:
	var early: Dictionary = _field().disconnect_quote
	if not _check("满速第 89 步无在途无入账，专线出货前仍可断开", not early.is_empty() and _sim_time(89)
			and _field().job.remaining == 1 and _field().packet == 0 and _stock(0, 9, 6)):
		return false
	if not _check("第 90 步装车三份，仍需完整 30 步；没有普通仓货包", _sim_time(1) and _field().packet == 3
			and _field().remaining == 30 and _field().output == 0 and _stock(0, 9, 6) and _distinct()
			and _denied("disconnect_refinery", early)):
		return false
	await _open()
	await _panel(24, 16)
	await _panel(254, 167)
	await _panel(258, 132)
	await _close()
	if not _check("途中切掉太阳能，停电继续走；半程重开只剩十五步", _power().supply == 0 and _sim_time(15)
			and _field().remaining == 15 and _reopen() and _field().remaining == 15 and _distinct()):
		return false
	print("REFINERY ROAD ", game.sim.state.tick, " packet=", _field().packet, " left=", _field().remaining)
	await _photo("moving")
	if not await _panel_site():
		return false
	var original := game.sim.snapshot()
	await _panel(52, 135)
	await _panel(250, 135, true)
	if not _check("在途时点提取与断线都不可用，余额、货包和路径不变",
			original == game.sim.snapshot() and game._workshop.refinery.pending.is_empty()):
		return false
	await _photo("transit")
	await _close()
	if not _check("第 29 步未到账，第 30 步恰入三份；再等完整运期没有重放", _sim_time(14)
			and _field().remaining == 1 and _stock(0, 9, 6) and _sim_time(1) and _stock(0, 9, 9)
			and _field().packet == 0 and _sim_time(30) and _stock(0, 9, 9) and _distinct()):
		return false
	if not await _panel_site():
		return false
	original = game.sim.snapshot()
	await _panel(250, 135, true)
	if not _check("空线先提示不退费用，不允许双指跳过确认", not _field().disconnect_quote.is_empty()
			and game._workshop.refinery.pending == _field().disconnect_quote and original == game.sim.snapshot()):
		return false
	await _photo("disconnect")
	await _panel(52, 135)
	if not _check("取消断线保留实际连接，空线仓也不能越过专线迁走", _move_price(Vector2(6.5, 28.5)).is_empty()
			and original == game.sim.snapshot() and game._workshop.refinery.pending.is_empty()):
		return false
	await _panel(250, 135)
	await _panel(250, 135, true)
	await _close()
	return _check("确认后只断树脂口，五币不退，不移普通线路", _field().route.is_empty()
			and _stock(0, 9, 9) and cash == 8 and _distinct() and _reopen())


func _relocate() -> bool:
	var target := Vector2(6.5, 28.5)
	var move := _move_price(target)
	if not _check("断开后才重新允许原仓迁址，普通线路另报三币", move.get("price") == 3 and move.connected
			and move.path.size() == 4 and move.path.front() == _ordinary and move.path.back() == target):
		return false
	await _open()
	await _panel(192, 16)
	await _panel(147, 16)
	await _panel(260, 74)
	await _aim(_site)
	if not _check("迁仓撞到精炼站不能落位，不改变旧仓", game._placing and game._pending_layout.is_empty()
			and _distinct() and _stock(0, 9, 9)):
		return false
	await _aim(target)
	if not _check("合法迁址报价与实际按钮一致，点地未先收费", game._pending_layout.get("payload") == move
			and _stock(0, 9, 9)):
		return false
	await _accept(true)
	await _close()
	cash -= move.price
	if not _reopen():
		return false
	var depot: Dictionary = game.sim.state.logistics.depots[0]
	print("REFINERY END ", game.sim.state.tick, " ", depot, " ", game.sim.state.materials,
			" ", game.sim.state.industry.products, " cash=", cash)
	return _check("迁仓实付三币，重开只留普通线路，精炼站不随迁、无重收重扣", _stock(0, 9, 9)
			and cash == 5 and depot.pos == target and depot.path == move.path and depot.connected
			and depot.packet.is_empty() and game.sim.snapshot().freight.is_empty()
			and _field().route.is_empty() and _field().position == _site and _field().keep == 9
			and _field().output == 0 and _field().packet == 0 and game.sim.state.facilities.values()[0].pos == _ordinary
			and game.sim.state.industry.products.get("factory_kit/1") == 1 and game.sim.state.wastes.is_empty())


func _test_refinery() -> bool:
	if not await _workshop_stock() or not await _depot() or not await _harvest() or not await _placement():
		return false
	if not await _operate() or not await _paid() or not _cap_branch():
		return false
	return await _delivery() and await _relocate()
