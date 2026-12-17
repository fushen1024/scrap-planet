extends "res://tests/test_habitat_journey.gd"

## 05.2 / 06.2 / 10.1 无注资采收机：真实开槽、摇杆方向和工坊触控。
## 生长等待加速推进同一模拟；仅测试目录注入离线时间。仅满仓极限用单独内存夹具。
const MACHINE := "riparian_harvester"
const ROTOR := "precision_rotor/"
const PERIODS := [1800, 1500, 1200, 1050, 900]
var _grades: Array[int] = []
var _unit_site := Vector2.ZERO


func _run() -> void:
	_boot()
	var ready := await _test_machine()
	_check("真实采收机旅程走到底，旧槽不动", ready and FileAccess.get_sha256(source_slot) == source_digest)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if ready and failed == 0 else 1)


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/harvester-journey-" + label + ".png")


func _field() -> Dictionary:
	return game.sim.query({"kind": "harvesters"})


func _license() -> Dictionary:
	var market := game.sim.query({"kind": "merchants", "trade_quotes": true})
	return market.merchants[1].get("blueprint", {})


func _close() -> void:
	if game._workshop.visible:
		await _panel(284, 16)


func _capital() -> bool:
	_tap(game._slots.slot_rect(1))
	source_slot = SaveManager.path(SaveManager.SAVE)
	if not await _switch_menu():
		return false
	source_digest = FileAccess.get_sha256(source_slot)
	if not _check("另开 38157 号二槽，从零拾取、拆解并收取首批", not source_digest.is_empty()
			and await _pick_slot(2, SITE_SEED)):
		return false
	var w := game.sim.state
	for trip in w.initial_waste_count:
		if w.wastes.is_empty():
			break
		await _close()
		if not await _gather():
			return false
	var f: Dictionary = w.facilities.values()[0]
	print("HARVESTER START ", w.tick, " ", w.materials)
	if not _check("首区 36 件陆地废品全回收，余额 0，实收 30 金属、18 塑料、24 有机",
			w.initial_waste_count == 36 and w.wastes.is_empty() and w.cargo.is_empty() and f.input.is_empty()
			and f.output.is_empty() and w.materials == {"metal": 30, "plastic": 18, "organic": 24}
			and w.industry.coins == 0 and w.industry.products.is_empty() and _eco().quality == 10000):
		return false
	await _open_shop()
	for i in 3:
		for n in [20, 8, 18][i]:
			await _panel(158, 46 + i * 27)
	cash = 112
	plastic = 10
	organic = 6
	if not _check("常驻商城卖 20 金属、8 塑料、18 有机筹足 112 币", _stock(10)):
		return false
	await _panel(62, 16)
	await _panel(188, 135)
	await _panel(55, 45)
	for i in 2:
		await _panel(240, 134, true)
	for i in 2:
		var old := w.industry.products.duplicate()
		await _panel(154, 45)
		await _panel(240, 134, true)
		for id in w.industry.products:
			if id.begins_with(ROTOR) and w.industry.products[id] == old.get(id, 0) + 1:
				_grades.append(int(id.get_slice("/", 1)))
	plastic -= 2
	print("HARVESTER PARTS ", _grades, " ", w.industry.products, " ", w.materials)
	if not _check("两套合金坯→转子仅耗 10 金属、2 塑料，保留真实不同品质备选", _stock() and _grades.size() == 2
			and _grades == [2, 0] and w.industry.products.size() == 2):
		return false
	return true


func _restore_bank() -> bool:
	if not await _garden() or not await _pay(0, 1):
		return false
	await _panel(248, 105)
	if not await _pay(1, 3):
		return false
	await _panel(248, 105)
	if not await _pay(2, 2):
		return false
	await _panel(248, 105, true)
	await _close()
	if not _check("播草一株、花三株、放蝶两只，首岸未达采收门槛，余 50 币", _stock() and cash == 50
			and _counts() == [1, 3, 2] and _seeds() == [0, 0, 0] and _eco().harvestable == 0):
		return false
	if not _check("7200 模拟步自然增长到 9/7/4，三株盈余未被自动收走",
			_sim_time(7200) and _counts() == [9, 7, 4] and _eco().harvestable == 3 and _stock()):
		return false
	print("HARVESTER FIELD ", game.sim.state.tick, " ", _counts(), " ", _field().get("blueprint"), " offer=", _license().get("price"))
	return _check("恢复河岸不等于赠送图纸；园艺商会到访时售价 50",
			_field().get("blueprint") == false and _field().installed.is_empty()
			and _license().get("id") == MACHINE and _license().docked and _license().price == 50)


func _station() -> Dictionary:
	return _field().get("installed", {})


func _untouched(kind: String, payload: Dictionary) -> bool:
	var original := game.sim.snapshot()
	var result := game.sim.submit({"type": kind, "payload": payload})
	return not result.ok and result.events.is_empty() and game.sim.snapshot() == original


func _controls() -> bool:
	if not await _garden():
		return false
	await _panel(35, 135)
	await _panel(152, 135)
	return game._workshop.visible and game._workshop.harvester.active


func _buy_plan() -> bool:
	if not await _enter():
		return false
	await _panel(222, 46)
	await _panel(155, 167)
	await _panel(50, 136)
	var panel := game._workshop
	var offer := _license()
	var original := game.sim.snapshot()
	if not _check("园艺商会 → 采购 → 河岸图纸，显示此班真实报价",
			panel.harvester.active and panel.data.harvester_offer == offer and not offer.quote.is_empty()):
		return false
	await _panel(250, 135, true)
	if not _check("双指预览未扣款，待确认单与正式报价逐字段一致",
			panel.harvester.pending == offer.quote and game.sim.snapshot() == original):
		return false
	await _photo("plan")
	await _panel(53, 135)
	if not _check("取消图纸交易，现金与转子均未动", panel.harvester.pending.is_empty() and game.sim.snapshot() == original):
		return false
	await _panel(250, 135)
	await _panel(250, 135, true)
	cash -= 50
	if not _check("双指只买一份，实扣 50 币，不可重放旧单", _license().owned and _license().quote.is_empty()
			and _field().blueprint and _stock() and cash == 0 and _untouched("merchant_buy", offer.quote)):
		return false
	var quotes: Dictionary = _field().quotes
	print("HARVESTER LICENSE ", game.sim.state.tick, " cash=", cash, " parts=", game.sim.state.industry.products)
	return _check("图纸跨存读，未安装前普通和稀有两种转子都有正式报价", quotes.size() == 2
			and quotes.has(ROTOR + "0") and quotes.has(ROTOR + "2") and _reopen() and _field().blueprint
			and _untouched("install_harvester", quotes[ROTOR + "2"]) and _field().quotes.size() == 2)


## 对照只从未装机时的真实快照另开内存分支。非主线点击，不注入转子、品质或币。
func _ordinary() -> bool:
	var copy := Simulation.new()
	if not copy.restore(game.sim.snapshot()).ok:
		return false
	var key := ROTOR + "0"
	var offer: Dictionary = copy.query({"kind": "harvesters"}).quotes[key]
	var on := {"world_seed": SITE_SEED, "level_id": 1, "enabled": true, "keep": 8, "quota": 3}
	if not copy.submit({"type": "install_harvester", "payload": offer}).ok \
			or not copy.submit({"type": "set_harvester", "payload": on}).ok:
		return false
	var begin := copy.state.tick
	copy.advance_to(begin + 1799)
	var state: Dictionary = copy.query({"kind": "harvesters"}).installed
	if state.rotor != key or state.period_ticks != PERIODS[0] or state.remaining != 1 or copy.state.material_count("plant_fiber") != 0:
		print("普通对照未达预期 ", state)
		return false
	copy.advance_to(begin + 1800)
	print("HARVESTER CONTROL ", key, " first=", copy.state.tick - begin, " harvested=", copy.state.material_count("plant_fiber"))
	return copy.state.material_count("plant_fiber") == 1 and copy.state.industry.products == {"precision_rotor/2": 1} \
			and game.sim.state.tick == begin and _station().is_empty() and _stock()


func _assemble() -> bool:
	if not _check("同一真实中途快照命令对照：普通转子恰 1800 步采一，主线未扣件", _ordinary()):
		return false
	if not await _controls():
		return false
	var panel = game._workshop.harvester
	var before := game.sim.snapshot()
	var key := ROTOR + "2"
	var quote: Dictionary = _field().quotes[key]
	await _panel(156, 98)
	await _panel(250, 135, true)
	if not _check("纤维页改选稀有，预览锁定确切转子且未支付",
			panel.grade == 2 and panel.pending == quote and game.sim.snapshot() == before and quote.period_ticks == PERIODS[2]):
		return false
	await _photo("confirm")
	await _panel(53, 135)
	if not _check("取消装配未扣转子，不自动改选普通", panel.pending.is_empty() and panel.grade == 2 and game.sim.snapshot() == before):
		return false
	await _panel(250, 135)
	await _panel(250, 135, true)
	var row := _station()
	print("HARVESTER INSTALLED ", row)
	if not _check("只扣一件稀有，不另收币，不准同区复装，普通件保留",
			row.get("rotor") == key and _field().quotes.is_empty() and _field().sites.size() == 1
			and _stock() and game.sim.state.industry.products == {"precision_rotor/0": 1}
			and _untouched("install_harvester", quote)):
		return false
	_unit_site = row.site
	if not _check("初装默认停机，保留 6 株、连续模式、周期 1200 步",
			not row.enabled and row.keep == 6 and row.quota == -1 and row.period_ticks == 1200 and row.remaining == 1200):
		return false
	await _photo("installed")
	await _close()
	return _check("未主动开机，即使等一个半周期也不消耗植物或电力",
			_sim_time(1800) and _stock() and _counts()[0] == 11 and _station().remaining == 1200
			and game.sim.query({"kind": "power"}).demand == 0)


func _power() -> Dictionary:
	return game.sim.query({"kind": "power"})


func _toggle_power() -> bool:
	if not game._workshop.visible:
		_touch(game._hud.workshop_rect().get_center())
		await _draw_frame()
	await _panel(24, 16)
	await _panel(254, 167)
	if not game._workshop.power.active:
		return false
	await _panel(254, 46, true)
	await _close()
	return true


func _power_cycle() -> bool:
	if not await _controls():
		return false
	var start := game.sim.snapshot()
	var controls = game._workshop.harvester
	for i in 2:
		await _panel(106, 105)
		await _panel(188, 105)
	await _panel(267, 105)
	if not _check("保留 8 株、限采 6 份、启用仅为草稿", controls.keep == 8 and controls.quota == 6 and controls.enabled
			and game.sim.snapshot() == start):
		return false
	await _photo("draft")
	await _panel(250, 135, true)
	await _close()
	if not _check("正式应用后满电 457 步，单机负载 24，仍需 743 步", _station().enabled and _station().keep == 8
			and _station().quota == 6 and _sim_time(457) and _station().remaining == 743 and _stock()
			and _power().demand == 24 and _power().efficiency == 1.0 and _power().harvester_lines == 1):
		print("供电 ", _power(), " 机组 ", _station())
		return false
	if not _check("通过电网界面关停基础电源，原草继续生长，采收与配额不动",
			await _toggle_power() and not _power().starter_enabled and _sim_time(900)
			and _power().supply == 0 and _power().demand == 24 and _station().remaining == 743
			and _counts()[0] == 12 and _stock() and _station().quota == 6):
		return false
	if not await _controls():
		return false
	await _photo("unpowered")
	await _close()
	if not _check("真实重开保留停电、剩余工时和原址", _reopen() and not _power().starter_enabled
			and _station().site == _unit_site and _station().remaining == 743 and _stock()):
		return false
	if not _check("复电再跑 742 步，缺最后一步没有实物", await _toggle_power() and _power().starter_enabled
			and _sim_time(742) and _station().remaining == 1 and _stock()):
		return false
	if not _check("第 1200 个有效工作步才采一份，不自动出售", _sim_time(1) and _stock(0, 1)
			and _counts()[0] == 11 and _station().quota == 5 and _station().remaining == 1200):
		return false
	print("HARVESTER RARE active=1200 power_cut=900 quota=", _station().quota, " cash=", cash)
	return true


## 单列极值夹具：拷贝刚收第一株的真实世界，只有这里构造 2^31-1 库存，绝不落盘。
func _inventory_cap() -> bool:
	var original := game.sim.snapshot()
	var copy := Simulation.new()
	if not copy.restore(original).ok:
		return false
	copy.state.add_materials({"plant_fiber": WorldState.MAX_TICK - 1})
	var receipts := copy.advance_to(copy.state.tick + 2500)
	var row: Dictionary = copy.query({"kind": "harvesters"}).installed
	var view := copy.query({"kind": "ecology"})
	print("HARVESTER CAP FIXTURE ", row)
	if row.quota != 5 or view.rows[0].quantity != 12 or copy.state.material_count("plant_fiber") != WorldState.MAX_TICK \
			or receipts.any(func(e): return e.type == &"fiber_harvested"):
		return false
	var quote: Dictionary = copy.query({"kind": "industry"}).fiber_offer.quote
	if not copy.submit({"type": "trade", "payload": quote}).ok or copy.state.industry.coins != 2:
		return false
	copy.advance_to(copy.state.tick + 2400)
	return copy.state.material_count("plant_fiber") == WorldState.MAX_TICK \
			and copy.query({"kind": "harvesters"}).installed.quota == 4 \
			and game.sim.snapshot() == original and _stock(0, 1)


func _away() -> bool:
	if not _check("极值内存夹具：满仓不减库存或配额，腾一格最多补一份，真实世界未受影响", _inventory_cap()):
		return false
	if not await _switch_menu():
		return false
	var original := game.sim.snapshot()
	var online := Simulation.new()
	if not online.restore(original).ok:
		return false
	var receipts := online.advance_to(original.tick + 2400)
	var cuts := receipts.filter(func(e): return e.type == &"fiber_harvested" and e.payload.get("automatic", false))
	if not _check("同一真实出发点前台对照，80 秒在两个周期末各采一份", cuts.size() == 2
			and cuts[0].tick == original.tick + 1200 and cuts[1].tick == original.tick + 2400
			and online.state.material_count("plant_fiber") == 3):
		return false
	if not SaveManager.set_test_time(1700000080):
		return false
	var menu := game._slots
	_tap(menu.slot_rect(2))
	await _draw_frame()
	for i in 500:
		if menu.offline.phase != "running":
			break
		game._process(1.0 / 60.0)
	var report: Dictionary = menu.offline.report
	print("HARVESTER OFFLINE ", original.tick, "→", game.sim.state.tick, " cuts=", report.get("harvested"), " delta=", report.get("material_delta"))
	if not _check("隔离时钟 +80 秒，继续游戏只报两份自动纤维，不增星币或成品", menu.offline.phase == "done"
			and report.get("harvested") == 2 and report.material_delta == {"plant_fiber": 2}
			and report.coin_delta == 0 and report.product_delta.is_empty() and _stock(0, 3)):
		print("离线结果 ", menu.offline.phase, " ", report)
		return false
	await _photo("report")
	await _draw_frame()
	_tap(menu.offline_accept_rect())
	await _draw_frame()
	var outcome := game.sim.snapshot()
	var control := online.snapshot()
	var differences := []
	for k in control:
		if control[k] != outcome[k]:
			differences.append(k)
	print("HARVESTER PARITY excluding ambient clock/pickup deltas only ", differences)
	# 离线不触发机器人临时道具刷新；其余状态必须完全一致。
	for key in ["buff_timer", "pickups"]:
		control.erase(key)
		outcome.erase(key)
	if not _check("在线与离线除临时道具及刷新时钟外完全一致，离线不移机器人",
			not menu.visible and control == outcome and _station().quota == 3 and _station().remaining == 1200
			and _counts()[0] == 11):
		return false
	return _check("正式落盘后同秒重开没有第二笔，也未改一号槽", _reopen() and _stock(0, 3)
			and _station().quota == 3 and game.sim.state.tick == original.tick + 2400)


func _remote() -> bool:
	var start := game.sim.state.tick
	var before := game.sim.snapshot()
	var locked := game.sim.submit({"type":&"fast_travel","payload":{"id":2}})
	if not _check("清完西岸不伪造东岸到访或快移，必须实际驾驶", locked.code == &"level_locked"
			and not game._hud.is_region_open() and game.sim.snapshot() == before
			and game.sim.query({"kind":&"visited"}) == {1:true}):
		return false
	if not _check("驾驶至东岸，采收机不复制，图纸共用，仍只有西岸一台", _cross(2, Vector2.RIGHT) and _field().blueprint and _station().is_empty()
			and _field().sites.size() == 1 and _field().sites[0].level_id == 1 and _counts() == [0, 0, 0]):
		return false
	var travelled := game.sim.state.tick - start
	print("HARVESTER TRAVEL ", travelled, " ", _field().sites)
	if travelled >= 3599:
		return false
	if not _check("离开西岸仍按供电生产，三周期差一步时只有五份，尚余一次配额",
			_sim_time(3599 - travelled) and _stock(0, 5) and _field().sites[0].quota == 1
			and _field().sites[0].remaining == 1 and _power().harvester_lines == 1):
		return false
	if not _check("最后一步到额即停，余量清零，不借下一份", _sim_time(1) and _stock(0, 6)
			and not _field().sites[0].enabled and _field().sites[0].quota == 0
			and _field().sites[0].remaining == 1200 and _sim_time(1300) and _stock(0, 6)
			and _power().harvester_lines == 0):
		return false
	if not _check("异岸读档重开再开回西岸，保护线与已耗配额不重置",
			_reopen() and _cross(1, Vector2.LEFT) and _station().site == _unit_site and _station().keep == 8
			and _station().quota == 0 and not _station().enabled and _counts()[0] >= 8 and _stock(0, 6)):
		return false
	if not await _controls():
		return false
	await _photo("done")
	print("HARVESTER RETURN ", game.sim.state.tick, " plants=", _counts(), " left=", _station().quota)
	return _check("限额模式无自动销售和复制：纤维六份、余额零、剩普通转子一件，原生废品仍空",
			_stock(0, 6) and game.sim.state.wastes.is_empty()
			and game.sim.state.industry.products == {"precision_rotor/0": 1})


func _threshold() -> bool:
	var panel = game._workshop.harvester
	await _panel(267, 105)
	if not _check("配额耗尽后不能仅点开关赊取新一轮", not panel.enabled and _station().quota == 0):
		return false
	await _panel(188, 105)
	for n in 3:
		await _panel(106, 105)
	await _panel(267, 105)
	await _panel(250, 135, true)
	await _close()
	if not _check("主动改为连续、留十一，完整一轮才把十二株采到十一株", _station().keep == 11
			and _station().quota == -1 and _station().enabled and _counts()[0] == 12
			and _sim_time(1199) and _stock(0, 6) and _sim_time(1) and _stock(0, 7) and _counts()[0] == 11):
		print("保护线设置失败 ", _station(), " ", _counts())
		return false
	if not _check("保护线上的 899 步不耗电、不屯工时、也不扣母株", _sim_time(899)
			and _station().remaining == 1200 and _stock(0, 7) and _counts()[0] == 11 and _power().demand == 0):
		return false
	if not await _controls():
		return false
	await _photo("keep")
	await _close()
	if not _check("重开后第 900 步草自然长到十二株，才恢复首步工作", _reopen() and _sim_time(1)
			and _station().remaining == 1199 and _stock(0, 7) and _counts()[0] == 12 and _power().demand == 24):
		print("恢复时刻 ", _station(), " ", _counts(), " ", _power())
		return false
	print("HARVESTER THRESHOLD ", game.sim.state.tick, " crops=", _counts(), " remaining=", _station().remaining)
	return true


func _test_machine() -> bool:
	if not await _capital() or not await _restore_bank() or not await _buy_plan() or not await _assemble():
		return false
	return await _power_cycle() and await _away() and await _remote() and await _threshold()
