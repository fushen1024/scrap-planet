extends "res://tests/test_power_journey.gd"

## 04 / 10.1 两个真实回收口、两处实建仓库。复用已验证的正式选档、
## 摇杆与工坊输入，不预置世界/材料/余额。离线只在临时目录设置测试时钟。
const BERTHS := [Vector2(4.5, 28.5), Vector2(9.5, 29.5)]
const FEES := {"normal": [5, 5], "wet": [4, 10]}
const BANK := {"metal": 2, "plastic": 3, "organic": 14}
var _completed := false


func _run() -> void:
	_boot()
	await _sorting_story()
	if not _completed and failed == 0:
		_check("双源旅程应走到回访终点", false)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if _completed and failed == 0 else 1)


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/sorting-journey-" + label + ".png")


func _sort() -> Dictionary:
	return game.sim.query({"kind": "sorting"})


func _box(index: int) -> Dictionary:
	return _sort().get("bins", {}).get(str(index), {})


func _leg(source: String, index: int) -> Dictionary:
	for item in _sort().get("lines", []):
		if item.source == source and item.index == index:
			return item
	return {}


func _build(index: int) -> bool:
	var w := game.sim.state
	await _panel(82, 131)
	if not game._placing:
		return false
	var pos: Vector2 = BERTHS[index]
	var screen := game.get_canvas_transform() * (pos * WorldView.TILE)
	_touch(game._hud.get_transform().affine_inverse() * screen)
	await _draw_frame()
	if game._pending_layout.get("payload", {}).get("position") != pos:
		print("建仓受阻 ", index, " ", screen, " ", game.sim.query({"kind": "placement", "position": pos}))
		return false
	_touch(game._hud.confirm_rect().get_center())
	await _draw_frame()
	return w.logistics.depots.size() == index + 1 and w.logistics.depots[index].pos == pos


func _setup() -> bool:
	var started := _new_historical_ring(1, SEED_A)
	var w := game.sim.state
	if not _check("38157 v3 空档：无钱、无仓、无原料", started and SaveManager.active_slot == 1 and w.world_seed == SEED_A
			and w.materials.is_empty() and w.logistics.depots.is_empty() and w.industry.coins == 0):
		return false
	for i in 3:
		if i:
			await _leave()
		if not await _gather():
			return false
	if not _check("三趟实捡 25 件，得 24 金属、11 塑料、16 有机", w.wastes.size() == 11
			and w.materials == {"metal": 24, "plastic": 11, "organic": 16}):
		return false
	await _panel(109, 16)
	for i in 10:
		await _panel(158, 46)
	if not _check("商城卖出十份金属获得 30 币", w.industry.coins == 30 and w.material_count("metal") == 14):
		return false
	await _panel(192, 16)
	await _panel(147, 16)
	if not _check("分两次地图放置 A/B 真仓，共扣 6 金属 4 塑料", await _build(0) and await _build(1)
			and w.materials == {"metal": 8, "plastic": 7, "organic": 16} and w.industry.coins == 30):
		return false
	await _panel(192, 16)
	await _panel(175, 93)
	await _panel(247, 46)
	await _leave()
	if not _check("浮航扣 6/4/2；无旧仓直送或港口货包", w.water.equipment == W.SURFACE and w.materials == BANK
			and w.logistics.depots.all(func(d): return not d.connected and d.packet.is_empty())):
		return false
	await _energy()
	await _panel(254, 46)
	await _leave()
	if not _check("关闭基础电源后正常拾取实物，普通和水域分别卸货", _power().supply == 0 and _loads()):
		return false
	print("SORTING START ", w.tick, " ", w.robot.pos, " ", w.materials, " ", w.industry.coins, " ", w.water.station.input)
	return true


func _open_sort() -> bool:
	await _workbench()
	await _panel(192, 16)
	await _panel(147, 16)
	await _panel(45, 76)
	var panel = game._workshop.get("sorting")
	return panel != null and panel.active


func _reopen() -> bool:
	# JSON 往返时 buff_timer 双精度尾数可能差几个 ULP。先核对预期的实际编码，
	# 再对整份档案逐字段全等检查，运输、库存、余步等整数绝不取近似值。
	var saved := game.sim.snapshot()
	var encoded: Dictionary = JSON.parse_string(JSON.stringify(saved, "", true, true))
	if absf(saved.buff_timer - encoded.buff_timer) > 1e-12:
		return false
	saved.buff_timer = encoded.buff_timer
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	_boot()
	_tap(game._slots.slot_rect(1))
	var current := game.sim.snapshot()
	if current != saved:
		for key in saved:
			if current.get(key) != saved[key]:
				print("复核差异 ", key, " ", str(saved[key]).left(240), " vs ", str(current.get(key)).left(240))
	return not game._slots.visible and not SaveManager.recovered and SaveManager.active_slot == 1 \
			and current == saved and current.schema_version >= 27


func _sorting_story() -> void:
	if not await _setup():
		return
	if not _check("正式物流页打开分拣，取到水陆两源，尚无分拣线", await _open_sort() and _sort().get("supported") == true
			and _sort().sources.has("normal") and _sort().sources.has("wet") and _sort().lines.is_empty()):
		return
	if not await _links() or not await _shipping():
		return
	if not await _overflow() or not await _mixed():
		return
	_completed = await _cross_region()


func _select(source: String, index: int) -> bool:
	var panel = game._workshop.sorting
	if panel.source != source:
		await _panel(45, 44)
	if panel.index != index:
		await _panel(150, 44)
	return panel.active and panel.source == source and panel.index == index


func _route(q: Dictionary, source: String, index: int) -> bool:
	var start := W.SHORE if source == "wet" else Vector2(7.5, 26.5)
	var fee: int = FEES[source][index]
	if q.get("price") != fee or q.get("ticks") != 6 * fee or q.get("length") != fee \
			or q.path.size() != fee + 1 or q.path[0] != start or q.path.back() != BERTHS[index]:
		return false
	for i in q.path.size():
		if not game.sim.map.can_stand(q.path[i], 0.4) or game.sim.state.water.form(q.path[i]) != W.LAND \
				or (i > 0 and q.path[i].distance_to(q.path[i - 1]) != 1):
			return false
	return true


func _attach(source: String, index: int, id: String, prio: int, keep: int, cancel := false) -> bool:
	var panel = game._workshop.sorting
	if not await _select(source, index):
		return false
	var original := game.sim.snapshot()
	for i in 3:
		if panel.id == id:
			break
		await _panel(248, 44)
	for i in 4:
		if panel.priority == prio:
			break
		await _panel(43, 105)
	if panel.keep != keep:
		await _panel(155 if panel.keep < keep else 95, 105)
	if panel.id != id or panel.priority != prio or panel.keep != keep:
		print("分拣草稿 ", panel.id, " ", panel.priority, " ", panel.keep)
		return false
	var cash := game.sim.state.industry.coins
	await _panel(250, 135)
	var q: Dictionary = game._pending_layout.get("payload", {}).duplicate(true)
	if game._layout_kind != "sorting" or not _route(q, source, index) or game.sim.snapshot() != original:
		print("明细 ", q, " ", game._layout_kind)
		return false
	var tag := source + str(index)
	if cancel or tag == "wet1":
		await _photo("route-" + tag)
	if cancel:
		_touch(game._hud.cancel_rect().get_center())
		await _draw_frame()
		return panel.active and original == game.sim.snapshot() and _leg(source, index).is_empty()
	_touch(game._hud.confirm_rect().get_center())
	await _draw_frame()
	var leg := _leg(source, index)
	print("SORTING LINK ", tag, " ", q.path, " fee=", q.price, " left=", game.sim.state.industry.coins)
	return panel.active and _route(leg, source, index) and leg.id == id and leg.priority == prio \
			and leg.keep == keep and leg.enabled and game.sim.state.industry.coins == cash - q.price


func _links() -> bool:
	if not _check("普通→A 预览沿实地五格，取消保持现场全部状态", await _attach("normal", 0, "metal", 2, 1, true)):
		return false
	if not _check("普通场两线各 5 币，A 次优先，B 首选，同源金属共享留 1", await _attach("normal", 0, "metal", 2, 1)
			and await _attach("normal", 1, "metal", 1, 1)):
		return false
	if not _check("水站塑料→A 4 币，金属→B 10 币；实路逐格、还剩 6 币", await _attach("wet", 0, "plastic", 1, 0)
			and await _attach("wet", 1, "metal", 1, 0) and _sort().lines.size() == 4
			and game.sim.state.industry.coins == 6 and game.sim.state.materials == BANK):
		return false
	await _photo("linked")
	await _leave()
	if not _check("断电下两作业无进度，启用四条线没有赠货", _idle(12) and _box(0).used == 0
			and _box(1).used == 0 and _sort().lines.all(func(line): return line.packet == 0)):
		return false
	await _energy()
	await _panel(254, 46)
	await _leave()
	return _check("两口恢复满电，前 59 步实物未产出", _power().supply == 96 and _idle(59)
			and _sort().lines.all(func(line): return line.packet == 0) and game.sim.state.materials == BANK)


func _packet(source: String, index: int, n: int, ticks: int) -> bool:
	var line := _leg(source, index)
	return line.get("packet") == n and line.get("remaining") == ticks


func _shipping() -> bool:
	if not _idle(1):
		return false
	var w := game.sim.state
	print("SORTING SEND ", w.tick, " dry=", w.facilities.values()[0].output, " wet=", w.water.station.output,
			" boxes=", _sort().bins, " packets=", _sort().lines.map(func(r): return [r.source, r.index, r.packet, r.remaining]))
	if not _check("同一步普通金属优先发往 B 而留 1；水站拆为金属、塑料分送", _packet("normal", 0, 0, 0)
			and _packet("normal", 1, 1, 30) and _packet("wet", 0, 2, 24) and _packet("wet", 1, 1, 60)
			and w.facilities.values()[0].output == {"metal": 1} and w.water.station.output.is_empty()):
		return false
	if not _check("出车后两个物理箱各预占两格，23 步后仍无入仓或入全局", _idle(23)
			and _box(0).reserved == 2 and _box(1).reserved == 2 and _box(0).stock.is_empty()
			and _box(1).stock.is_empty() and _packet("wet", 0, 2, 1) and w.materials == BANK):
		return false
	if not _check("抵达前一步保存重开，保留三件在途包和真实预约", _reopen() and _packet("wet", 0, 2, 1)
			and _packet("normal", 1, 1, 7) and _packet("wet", 1, 1, 37)):
		return false
	if not _check("第 24 步只有 A 收到两塑料，第 29 步 B 仍空", _idle(1)
			and _box(0).stock == {"plastic": 2} and _box(0).reserved == 0
			and _idle(5) and _box(1).stock.is_empty() and _packet("normal", 1, 1, 1)):
		return false
	if not _check("第 30 步 B 收到普通金属，水站另 1 金属仍在途 30 步", _idle(1)
			and _box(1).stock == {"metal": 1} and _packet("wet", 1, 1, 30) and game.sim.state.materials == BANK):
		return false
	if not await _open_sort() or not await _select("wet", 1):
		return false
	await _photo("transit")
	await _leave()
	return await _last_second()


func _last_second() -> bool:
	var before := game.sim.snapshot()
	var control := Simulation.new()
	if not control.restore(before).ok:
		return false
	control.advance_to(before.tick + 29)
	if not _check("同一存档在线对照：第 59 步 B 箱仍仅一件", control.query({"kind": "sorting"}).bins["1"].stock == {"metal": 1}):
		return false
	control.advance_to(before.tick + 30)
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	if not SaveManager.set_test_time(1700000001):
		return false
	_boot()
	_tap(game._slots.slot_rect(1))
	await _draw_frame()
	for frame in 100:
		if game._slots.offline.phase != "running":
			break
		game._process(1.0 / 60.0)
	var report: Dictionary = game._slots.offline.report
	print("SORTING OFFLINE ", game._slots.offline.phase, " ", report)
	if not _check("测试时钟 1 秒，正式继续只入 B 箱，账本和在线第 60 步完全一致",
			game._slots.offline.phase == "done" and report.credited_seconds == 1 and report.get("sorted_deliveries") == 1
			and report.shipped == 0 and report.material_delta.is_empty() and report.coin_delta == 0
			and game.sim.snapshot().ports == control.snapshot().ports and _box(1).stock == {"metal": 2}
			and game.sim.state.materials == BANK and game.sim.state.industry.coins == 6):
		return false
	await _draw_frame()
	await _photo("offline")
	_tap(game._slots.offline_accept_rect())
	await _draw_frame()
	return _check("同秒再次重开，不重放离线或重复落货", not game._slots.visible and _reopen()
			and _box(1).stock == {"metal": 2} and _box(0).stock == {"plastic": 2} and game.sim.state.materials == BANK)


func _drums() -> bool:
	var w := game.sim.state
	var route := [Vector2(-5.5, 26.5), Vector2(-8.5, 26.5), Vector2(-15.5, 26.5),
			Vector2(-20.5, 26.5), Vector2(-24.5, 26.5), Vector2(-29.5, 26.5)]
	if not _follow(route):
		return false
	route.reverse()
	route.append(W.SHORE)
	if not _follow(route) or w.cargo != {"wet_drum": 6}:
		print("采桶 ", w.cargo, " ", w.robot.pos)
		return false
	for i in 2:
		_touch(game._hud.button_rect().get_center())
		if w.water.station.input != {"wet_drum": 3} or not _idle(60):
			return false
		print("SORTING BATCH ", i + 1, " ", w.tick, " ", _sort().bins, " ", w.water.station.output)
		if i == 0:
			if not _check("三只漂流桶拆出 6 塑料、3 金属，先占位后到仓", _packet("wet", 0, 6, 24)
					and _packet("wet", 1, 3, 60) and _idle(60) and _box(0).stock == {"plastic": 8}
					and _box(1).stock == {"metal": 5}):
				return false
		elif not _check("第二批只发可容纳的 4 塑料，另 2 仍留水站，B 另占 3", _packet("wet", 0, 4, 24)
				and _box(0).reserved == 4 and _box(0).free == 0 and _box(0).used == 8
				and _packet("wet", 1, 3, 60) and w.water.station.output == {"plastic": 2}):
			return false
	return w.cargo.is_empty() and _idle(120) and _box(0).stock == {"plastic": 12} and _box(0).free == 0 \
			and w.water.station.output == {"plastic": 2} and _box(1).stock == {"metal": 8} and w.materials == BANK


func _switch(source: String, index: int, enabled: bool) -> bool:
	if not await _select(source, index):
		return false
	var original := game.sim.snapshot()
	var leg := _leg(source, index)
	if leg.is_empty() or leg.enabled == enabled:
		return false
	await _panel(250, 105)
	if game.sim.snapshot() != original:
		return false
	await _panel(250, 135)
	return _leg(source, index).enabled == enabled


func _claim(index: int, amount: Dictionary, label: String) -> bool:
	var w := game.sim.state
	if not _walk(BERTHS[index], true):
		return false
	if game._hud.is_region_open():
		game.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
		if not _follow([game.sim.gate_position()]) or not _walk(BERTHS[index]):
			return false
	if not await _open_sort() or not await _select("wet", index):
		return false
	var before := game.sim.snapshot()
	var expected := w.materials.duplicate()
	for id in amount:
		expected[id] = w.material_count(id) + amount[id]
	await _panel(53, 135)
	var q: Dictionary = game._workshop.sorting.pending.duplicate(true)
	if q.is_empty() or game.sim.snapshot() != before or _box(index).stock != amount:
		return false
	await _photo(label)
	await _panel(53, 135)
	if game.sim.snapshot() != before:
		return false
	await _panel(53, 135)
	await _panel(250, 135, true)
	var current := game.sim.snapshot()
	var stale := game.sim.submit({"type": "sorting", "payload": q})
	await _leave()
	return not stale.ok and stale.events.is_empty() and w.materials == expected \
			and _box(index).stock.is_empty() and current == game.sim.snapshot()


func _overflow() -> bool:
	if not _check("往返外海实取余下六桶，A 12 满、B 8，水站还留两件，无溢出丢失", await _drums()):
		return false
	if not _check("满箱重开仍然阻塞，不自动入总仓", _reopen() and _idle(30)
			and _box(0).used == 12 and game.sim.state.water.station.output == {"plastic": 2}):
		return false
	if not await _open_sort() or not await _select("wet", 0):
		return false
	await _photo("full")
	var original := game.sim.snapshot()
	await _panel(53, 135)
	if not _check("水站离仓超过 1.8 格，按钮和报价都不允许远程取货", game._workshop.sorting.pending.is_empty()
			and game.sim.query({"kind": "sorting_quote", "request": {"action": "collect", "index": 0}}).is_empty()
			and original == game.sim.snapshot()):
		return false
	if not _check("暂停水站→A，已到仓与待发塑料均不转移", await _switch("wet", 0, false)
			and _box(0).used == 12 and game.sim.state.water.station.output == {"plastic": 2}):
		return false
	await _leave()
	return _check("实走到 A，先取消再双触整箱提取，旧收据重放不生效", await _claim(0, {"plastic": 12}, "collect")
			and game.sim.state.material_count("plastic") == 15 and _box(0).free == 12)


func _mixed() -> bool:
	await _workbench()
	await _panel(192, 16)
	await _panel(147, 16)
	if game._workshop.depot != 0:
		await _panel(98, 46)
	await _panel(230, 131)
	if game._pending_layout.get("payload", {}).get("price") != 5:
		print("普通口 ", game._pending_layout)
		return false
	_touch(game._hud.confirm_rect().get_center())
	await _draw_frame()
	await _leave()
	var w := game.sim.state
	var direct: Dictionary = w.logistics.depots[0]
	var dry: Dictionary = w.facilities.values()[0]
	if not _check("再付 5 币接旧直送，分拣留 1 不允许旧车绕过", direct.connected and w.industry.coins == 1
			and _idle(10) and direct.packet.is_empty() and dry.output == {"metal": 1}):
		return false
	if not await _open_sort() or not await _switch("normal", 0, false) or not await _switch("normal", 1, false):
		return false
	await _leave()
	if not _check("两条普通分拣全停，旧车才取走该一件金属", _idle(1) and direct.packet == {"metal": 1}
			and direct.remaining == 30 and dry.output.is_empty()):
		return false
	if not await _open_sort() or not await _switch("normal", 1, true):
		return false
	await _photo("mixed")
	await _leave()
	if not _check("分拣重启不影响旧车，29 步未到，30 步只入工坊原料", _idle(29) and direct.remaining == 1
			and w.material_count("metal") == 2 and _idle(1) and w.material_count("metal") == 3
			and _box(1).stock == {"metal": 8} and direct.packet.is_empty()):
		return false
	if not await _open_sort() or not await _switch("normal", 1, false):
		return false
	await _leave()
	return _check("实走到 B，水陆混合的实箱 8 金属只取一次", await _claim(1, {"metal": 8}, "mixed-claim")
			and w.material_count("metal") == 11 and w.industry.coins == 1)


func _cross_region() -> bool:
	var w := game.sim.state
	var dry: Dictionary = w.facilities.values()[0]
	var direct: Dictionary = w.logistics.depots[0]
	for trip in w.initial_waste_count:
		if w.wastes.is_empty() and w.cargo.is_empty():
			break
		for i in w.initial_waste_count:
			if not _pick_nearest():
				break
		if w.cargo.is_empty() or not _walk(dry.pos):
			return false
		_touch(game._hud.button_rect().get_center())
		for i in 1200:
			if dry.input.is_empty() and dry.output.is_empty() and direct.packet.is_empty():
				break
			_step(Vector2.ZERO)
	if not _check("完成首区其余陆地拆解，沿用旧车，不动关停水线的两件", game.sim.is_gate_active()
			and w.wastes.is_empty() and w.cargo.is_empty() and dry.input.is_empty() and dry.output.is_empty()
			and direct.packet.is_empty() and w.water.station.output == {"plastic": 2}):
		return false
	var before := game.sim.snapshot()
	var locked := game.sim.submit({"type": &"fast_travel", "payload": {"id": 2}})
	if not _check("清场不会解锁未到访邻岸；快移不改世界、车辆与仓账", locked.code == &"level_locked"
			and game.sim.snapshot() == before and game.sim.query({"kind": &"visited"}) == {1: true}):
		return false
	# 新档导航给出整条路径。先驾到首区最后一格，再开线并实际驶过接缝，
	# 让途中包仍能在 24 步到达前于另区存档，而不提前越界或跳时间。
	var geo := w.water.geo
	if geo == null:
		return false
	var route: Array = game.sim.query({"kind": "directions", "id": 2}).get("path", [])
	var approach := []
	var crossing := Vector2.ZERO
	for point: Vector2 in route:
		if geo.owns_position(w.level_id, point):
			approach.append(point)
			continue
		if not approach.is_empty() and geo.locate(w.level_id, point).get("id") == 2:
			crossing = point - Vector2(approach.back())
		break
	if crossing.length_squared() != 1.0 or not _follow(approach) or game.sim.state.level_id != 1:
		return false
	if not await _open_sort() or not await _switch("wet", 0, true):
		return false
	await _leave()
	var start := w.tick
	var stock := w.materials.duplicate()
	for i in 20:
		_step(crossing)
		if game.sim.state.level_id == 2:
			break
	var away := game.sim.state
	print("SORTING CROSS ", start, " → ", away.tick, " ", away.robot.pos, " ", away.materials, " ", _sort().bins)
	if not _check("自然边界驶入二区，西水实货仍驶向一区 A，异区不开放远程提货", away.level_id == 2
			and game.sim.query({"kind": &"visited"}).get(2) == true
			and game.sim.query({"kind": &"waypoints"}).get(2) == true
			and _packet("wet", 0, 2, 25 - (away.tick - start)) and _box(0).reserved == 2
			and game.sim.query({"kind": "sorting_quote", "request": {"action": "collect", "index": 0}}).is_empty()):
		return false
	if not _check("异区重开并继续到第 24 步，只有首区 A 实箱收货", _reopen() and _idle(24 - (game.sim.state.tick - start))
			and _box(0).stock.is_empty() and _idle(1) and _box(0).stock == {"plastic": 2}
			and game.sim.state.materials == stock and game.sim.state.water.station.output.is_empty()):
		return false
	if not _check("按原路回首区，无复收或额外扣费", _cross(1, Vector2.LEFT)
			and _box(0).stock == {"plastic": 2} and game.sim.state.industry.coins == 1):
		return false
	if not _check("回到 A 取滞留的两塑料，四条实线与手提账再次存盘", await _claim(0, {"plastic": 2}, "home")
			and _reopen() and _sort().lines.size() == 4 and _box(0).used == 0 and _box(1).used == 0):
		return false
	print("SORTING FINAL ", game.sim.state.tick, " ", game.sim.state.materials, " coins=", game.sim.state.industry.coins)
	# 36 件陆地 + 7 漂流桶共 37/32/24。售 10 金属、建两仓 6/4、浮航 6/4/2。
	return _check("清点 43 件拆解所得：扣除卖料、建仓、浮航，余额等于售料减五线", game.sim.state.materials
			== {"metal": 15, "plastic": 24, "organic": 22} and game.sim.state.industry.coins == 30 - 24 - 5)
