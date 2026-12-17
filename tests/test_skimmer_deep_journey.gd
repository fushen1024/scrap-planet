extends "res://tests/test_skimmer_journey.gd"

## U / 10.1：沿用 T 的真实零资产开局、触控、摇杆及停电跨岸，不写入世界或库存。
## 旧 39 项逐项要求通过但不重复计数。只给隔离目录注入墙钟；手动泵结算而非真等 12 小时。
const BEFORE_RETROFIT := {"metal": 30, "plastic": 34, "organic": 38}
const AFTER_RETROFIT := {"metal": 20, "plastic": 30, "organic": 36}
const WRECK_GOODS := {"metal": 32, "plastic": 8}
const CAP_TICKS := 43200 * 30
var _preparing := true
var _prior := 0
var _paused_edges := {}
var _rotor := ""
var _grade := -1
var _launch := 0
var _picks := {}
var _delivered := 0
var _coast := Vector2.ZERO
var _depth_steps := 0


func _check(label: String, ok: bool) -> bool:
	if _preparing and ok:
		_prior += 1
		return true
	return super._check(label, ok)


func _photo(label: String) -> void:
	if _preparing or DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/skimmer-deep-journey-" + label + ".png")


func _track(sim: Simulation, current: bool) -> bool:
	if not super._track(sim, current):
		return false
	var tick := sim.state.tick
	if current and _preparing:
		var station := sim.state.water.station
		var edge := &"unpowered" if sim.state.level_id == 1 else &"repowered"
		if not _paused_edges.has(edge) and _boat(sim).phase == &"blocked" \
				and station.input == {"wet_drum": 3} and not station.job.is_empty() \
				and sim._automation_idle_until(tick + 900) == tick:
			_paused_edges[edge] = {"tick": tick, "remaining": station.job.remaining}
	return true


func _prelude() -> bool:
	var ok := await _start_boat() and await _sail_and_wait() and await _handoff() and await _withdraw()
	_preparing = false
	var w := game.sim.state
	if not _check("复玩 T 全程39项完整成功，15浅已领、8深仍在、二号档未花星币", ok and _prior == 39
			and w.level_id == 1 and w.world_seed == 38157
			and w.industry.coins == 0 and w.materials == BEFORE_RETROFIT and w.industry.products.is_empty()
			and _boat().working and _boat().phase == &"idle" and _boat().cargo.is_empty() and drops == 15):
		return false
	var dark: Dictionary = _paused_edges.get(&"unpowered", {})
	var lit: Dictionary = _paused_edges.get(&"repowered", {})
	if not _check("堵艇仍有湿站工单，停电与异区复电首步都不可跳",
			dark.get("remaining") == 60 and lit.get("remaining") == 59
			and dark.tick < lit.tick and w.tick > lit.tick + 7140):
		print("湿站在制 ", _paused_edges)
		return false
	await _panel(250, 135, true)
	if not _check("停泊空艇明确停机", not _boat().working and _boat().position == _boat().dock):
		return false
	await _shut()
	await _open_shop()
	await _panel(62, 16)
	await _panel(187, 134)
	await _panel(240, 134, true)
	if not _check("靠岸用三金制坯，不凭空赠转子", _only_product("alloy_blank")
			and w.materials == {"metal": 27, "plastic": 34, "organic": 38}):
		return false
	await _panel(154, 45)
	await _panel(240, 134, true)
	if not _check("实坯加两金一塑只换一枚精密转子", _only_product("precision_rotor")
			and w.materials == {"metal": 25, "plastic": 33, "organic": 38}):
		return false
	_rotor = w.industry.products.keys()[0]
	_grade = int(_rotor.get_slice("/", 1))
	await _photo("rotor")
	var request := {"action": "upgrade", "rotor": _rotor}
	if not _check("仅有玩家浮航与库存转子不能改艇", _request(request).is_empty()
			and w.water.equipment == W.SURFACE and _boat().remaining == 0 and w.water.taken.size() == 15):
		return false
	await _water_menu()
	await _panel(247, 80, true)
	if not _check("实购潜水扣五金三塑二有机，不替玩家改装也不吞转子", w.water.equipment == W.DEEP
			and w.materials == AFTER_RETROFIT and _only_product("precision_rotor") and w.industry.coins == 0):
		return false
	await _photo("dive")
	print("DIVE PREP ", w.tick, " ", _rotor, " ", w.materials, " ", _paused_edges)
	return _check("玩家已可潜水，靠泊停机空艇仅签实际转子单", not _request(request).is_empty()
			and _boat().get("deep_remaining") == 8 and _boat().get("upgraded") == false)


func _upgrade_hull() -> bool:
	await _panel(253, 167)
	var panel = game._workshop.skimmer
	var req := {"action": "upgrade", "rotor": _rotor}
	var ticket := _request(req)
	if not _check("只显示真实稀有转子库存及八个深水目标", panel.active and _grade == 2
			and _boat().rotors == {_rotor: 1} and _boat().remaining == 0 and _boat().deep_remaining == 8):
		return false
	await _panel(145, 135)
	if not _check("改装选择默认匹配唯一转子并显示核对前状态", panel.get("upgrading") == true
			and panel.get("deep_grade") == _grade and panel.pending.is_empty()):
		return false
	await _photo("choose")
	await _panel(38 + 59 * _grade, 99)
	await _panel(250, 135, true)
	if not _check("同帧双触只到核对页，实物未扣", panel.pending == ticket and _only_product("precision_rotor")
			and not _boat().upgraded and game.sim.state.materials == AFTER_RETROFIT):
		print("核对错误 ", panel, " ", panel.pending)
		return false
	await _photo("confirm")
	await _panel(80, 135)
	if not _check("取消核对不扣件或变更存档中船体", panel.pending.is_empty() and _only_product("precision_rotor")
			and not _boat().upgraded and not game.sim.snapshot().skimmer.has("deep")):
		return false
	if not panel.upgrading:
		await _panel(145, 135)
	await _panel(250, 135)
	await _panel(250, 135, true)
	var view := _boat()
	_launch = game.sim.state.tick
	print("DIVE INSTALL ", _launch, " ", _rotor, " ", game.sim.snapshot().skimmer)
	if not _check("确认只消耗选中转子，仍为原船、停机空舱，未产生第二艘", view.upgraded and not view.working
			and view.rotor == _rotor and view.casing == casing and view.phase == &"idle" and view.cargo.is_empty()
			and view.position == view.dock and view.remaining == 0 and view.deep_remaining == 8
			and not panel.upgrading and not panel.pending and game.sim.state.industry.products.is_empty()
			and game.sim.snapshot().skimmer.deep == {"rotor": _rotor, "upgraded_tick": _launch}):
		return false
	if not _check("稀有转子 9 步每格、9 步打捞，浅水船体原 12/15 不变", view.deep_grade == 2
			and view.deep_edge_ticks == 9 and view.deep_pick_ticks == 9 and view.edge_ticks == 12 and view.pick_ticks == 15):
		return false
	var snapshot := game.sim.snapshot()
	if not _check("重复改装与过期票都拒绝，无储物或工单变化", _request(req).is_empty()
			and not game.sim.submit({"type": "skimmer", "payload": ticket}).ok and snapshot == game.sim.snapshot()):
		return false
	await _photo("equipped")
	await _shut()
	if not _check("真档重开，停泊装置保留且不会自行出发", _reopen() and _boat().upgraded
			and _boat().rotor == _rotor and not _boat().working and await _deck()):
		return false
	await _panel(250, 135, true)
	await _shut()
	return _check("开始键只启用同一艘潜航艇", game.sim.state.tick == _launch and _boat().working
			and _boat().position == _boat().dock and game.sim.state.water.taken.size() == 15)


func _balanced() -> bool:
	var w := game.sim.state
	var wet := w.water
	var box := wet.station
	var hull := _boat()
	if not hull.upgraded or not hull.working or hull.rotor != _rotor or hull.casing != casing \
			or w.industry.coins != 0 or not w.cargo.is_empty() or not w.industry.products.is_empty() \
			or wet.equipment != W.DEEP or hull.remaining != 0 or not w.robot.pos.is_equal_approx(_coast):
		return false
	if _wet_sum(hull.cargo) > 1 or _wet_sum(box.input) > 2 or _wet_sum(box.output) > 36 \
			or wet.taken.size() != 15 + _picks.size() or hull.deep_remaining != 8 - _picks.size() \
			or _picks.size() - _delivered != _wet_sum(hull.cargo):
		return false
	var held := _plus(w.materials, _plus(box.output, _plus(_melt(box.input), _melt(hull.cargo))))
	return held == _plus(AFTER_RETROFIT, {"metal": 4 * _picks.size(), "plastic": _picks.size()})


func _trace_depth(ticks: int) -> bool:
	for n in ticks:
		var w := game.sim.state
		var wet := w.water
		var tick := w.tick
		var old := _boat()
		var count := wet.taken.size()
		_step(Vector2.ZERO)
		var hull := _boat()
		if hull.is_empty() or w.tick != tick + 1:
			return false
		var move: Vector2 = old.position - hull.position
		var tile := Vector2i(hull.position.floor())
		if move.length() > 1.0 / 9.0 + 1e-5 or (move.x != 0 and move.y != 0) \
				or wet.terrain(tile) not in [W.SURFACE, W.DEEP] or (hull.target_id != "" and not deep_ids.has(hull.target_id)):
			print("越界 ", w.tick, " ", old.position, " → ", hull.position, " ", tile)
			return false
		if wet.terrain(tile) == W.DEEP:
			_depth_steps += 1
		if wet.taken.size() != count:
			var id: String = old.target_id
			if not deep_ids.has(id) or _picks.has(id) or wet.taken.size() != count + 1 or not wet.taken.has(id) \
					or hull.position != deep_ids[id].position or wet.terrain(tile) != W.DEEP \
					or hull.cargo != {"wet_wreck": 1} or not old.cargo.is_empty():
				return false
			_picks[id] = w.tick
			print("DIVE PICK ", w.tick, " ", id, " ", hull.position)
		elif old.cargo != hull.cargo:
			if old.cargo != {"wet_wreck": 1} or not hull.cargo.is_empty() or hull.position != hull.dock:
				return false
			_delivered += 1
			print("DIVE DROP ", w.tick, " ", _delivered, " ", wet.station.input, " ", wet.station.output)
		if not _balanced():
			print("深水对账异常 ", w.tick, " ", wet.station, " ", hull, " ", w.materials)
			return false
	return true


func _eight() -> bool:
	_coast = game.sim.state.robot.pos
	if not _check("首目标来自深层沉船，刚开一格尚未拾取", _trace_depth(9)
			and _boat().target_id == "water_-35_26" and _boat().position.distance_to(_boat().dock) == 1
			and _picks.is_empty()):
		return false
	await _photo("depart")
	if not _check("首航35格，315步到深水格心，打捞前手上仍空", _trace_depth(306)
			and _boat().phase == &"picking" and _boat().position == deep_ids["water_-35_26"].position
			and _depth_steps > 0 and _boat().cargo.is_empty() and game.sim.state.tick == _launch + 315):
		return false
	if not _check("第323步空，第324步真装入第一艘沉船的残骸，未提前入岸", _trace_depth(8)
			and _picks.is_empty() and _trace_depth(1) and _picks == {"water_-35_26": _launch + 324}
			and _boat().cargo == {"wet_wreck": 1} and _delivered == 0):
		return false
	if not _check("载货中重开仍在原深水格，不重捞不瞬移", _reopen() and _balanced()
			and _boat().position == deep_ids["water_-35_26"].position and await _deck()):
		return false
	await _photo("cargo")
	await _shut()
	if not _check("第638步未卸，第639步实到港，不入总仓", _trace_depth(314) and _delivered == 0
			and _trace_depth(1) and _delivered == 1 and game.sim.state.tick == _launch + 639
			and game.sim.state.water.station.input == {"wet_wreck": 1} and _boat().cargo.is_empty()
			and game.sim.state.materials == AFTER_RETROFIT):
		return false
	for i in 14000:
		if _delivered == 8:
			break
		if not _trace_depth(1):
			return false
	if not _check("逐格跨过海面进入深水，八件八返，沿途无重复领取", _delivered == 8
			and _picks.size() == 8 and _boat().deep_remaining == 0 and _boat().position == _boat().dock
			and _boat().cargo.is_empty() and _depth_steps > 50 and _balanced()):
		return false
	var wet := game.sim.state.water
	var box := wet.station
	print("DIVE HOLD ", game.sim.state.tick, " ", _depth_steps, " ", box.output, " ", box.input, " ", game.sim.state.pickups.size())
	if not _check("七件出料35份，末件需5份空间，仍留在输入而非侵占总仓", box.output == {"metal": 28, "plastic": 7}
			and box.input == {"wet_wreck": 1} and box.job.is_empty() and box.blocked and _balanced()):
		return false
	await _water_menu()
	await _photo("packed")
	await _shut()
	return _reopen() and _balanced()


func _step_range(sim: Simulation, end: int) -> bool:
	while sim.state.tick < end:
		var tick := sim.state.tick
		var last := mini(end, tick + Simulation.OFFLINE_SLICE)
		var r := sim._advance_automation(tick, last)
		if not r.ok or not r.events.is_empty() or sim.state.tick != last:
			print("逐步边界 ", tick, " ", r)
			return false
	return sim.state.tick == end


func _identical(left: Dictionary, right: Dictionary) -> bool:
	if left == right:
		return true
	for k in left.keys() + right.keys():
		if left.get(k) != right.get(k):
			print("快慢差异 ", k, " ", str(left.get(k)).left(170), " → ", str(right.get(k)).left(170))
			break
	return false


## 只在确证无人能清出料、在制为空且该批放不下时，才允许跳过等待。
## 可另传 -- --verify-full-step 把离线逐步对照从 3600 步延至 1296000 步，主槽始终实跑同一 12h 结算。
func _compare_wait() -> Dictionary:
	var anchor := game.sim.snapshot()
	var end: int = anchor.tick + CAP_TICKS
	var fast := Simulation.new()
	var slow := Simulation.new()
	if not _check("两份独立候选来自同一真档，拾取物未过期时不能跳过", fast.restore(anchor).ok
			and slow.restore(anchor).ok and not fast.state.pickups.is_empty()
			and fast._automation_idle_until(end) == anchor.tick and fast.snapshot() == slow.snapshot()
			and anchor.tick == _launch + 6462 and _depth_steps == 1926):
		return {}
	var began := Time.get_ticks_usec()
	while fast.state.tick < anchor.tick + 7200 and fast._automation_idle_until(end) == fast.state.tick:
		if not _step_range(fast, fast.state.tick + Simulation.OFFLINE_SLICE):
			return {}
	var from := fast.state.tick
	var warm: int = from - anchor.tick
	var box := fast.state.water.station
	if not _check("先实跑待过期物；无分拣、无在制、整批堵塞，才可跨剩余窗口", warm > 0 and warm < 7200
			and fast.state.pickups.is_empty() and box.blocked and box.job.is_empty()
			and box.input == {"wet_wreck": 1} and box.output == {"metal": 28, "plastic": 7}
			and fast._automation_idle_until(end) == end):
		print("堵仓资格 ", warm, " ", fast.state.pickups, " ", fast.state.active_buffs, " ", box)
		return {}
	var full := OS.get_cmdline_user_args().has("--verify-full-step")
	var limit := end if full else from + 3600
	var jump := fast._advance_idle(from, limit)
	var quick := Time.get_ticks_usec() - began
	var t := Time.get_ticks_usec()
	var exact := _step_range(slow, limit)
	var cost := Time.get_ticks_usec() - t
	print("DIVE WAIT ", anchor.tick, " ", from, " ", end, " warm=", warm, " skipped=", end - from)
	print("WAIT BENCH compared=", limit - anchor.tick, " fast_us=", quick, " slow_us=", cost)
	if not _check("离线快进与独立逐步内核全快照相同，未捏造卸船或产出", jump.ok and jump.events.is_empty()
			and exact and _identical(fast.snapshot(), slow.snapshot())):
		return {}
	if not full:
		if fast._automation_idle_until(end) != end or not fast._advance_idle(limit, end).ok:
			return {}
	var expected := fast.snapshot()
	if not _check("十二小时上限只推进候选时间，未改动船、物料、湿站及原槽",
			expected.tick == end and expected.water == anchor.water and expected.skimmer == anchor.skimmer
			and expected.materials == anchor.materials and fast.state.materials == AFTER_RETROFIT
			and game.sim.snapshot() == anchor):
		return {}
	return expected


func _continue_wait(expected: Dictionary) -> bool:
	var start := game.sim.state.tick
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	var original: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE)))
	var next_clock := CLOCK_START + 238 + 43201
	game.free()
	_boot()
	if not _check("二号槽真实写盘后仅将墙钟向前拨 12 小时多 1 秒", original.last_wall_time == CLOCK_START + 238
			and original.tick == start and original.schema_version == WorldState.SCHEMA_VERSION
			and original.schema_version >= 31 and SaveManager.set_test_time(next_clock)):
		return false
	_tap(game._slots.slot_rect(2))
	await _draw_frame()
	var ui = game._slots.offline
	if not _check("继续只开一个候选，明确显示十二小时封顶", ui.phase == &"running" and ui.total_ticks == CAP_TICKS):
		return false
	var calls := 0
	var t := Time.get_ticks_usec()
	while ui.phase == &"running" and calls < 2000:
		game._process(1.0 / 60.0)
		calls += 1
	print("WAIT SUMMARY pumps=", calls, " usec=", Time.get_ticks_usec() - t)
	await _draw_frame()
	if not _check("原存档页完成结算，仅补1296000步，未发货、未领料、无收入", ui.phase == &"done"
			and ui.completed_ticks == CAP_TICKS and ui.report.credited_seconds == 43200
			and ui.report.elapsed_seconds == 43201 and ui.report.capped and ui.report.processed == 0
			and ui.report.shipped == 0 and ui.report.sold == 0 and ui.report.coin_delta == 0
			and ui.report.material_delta.is_empty() and ui.report.product_delta.is_empty()
			and not ui.report.has("skimmer_collected") and not ui.report.has("skimmer_unloaded")):
		print("冷启 ", ui.phase, " ", ui.report)
		return false
	await _photo("cap")
	if not _check("离线结束时水站余一格，报告明确提示领取，空艇不误报",
			ui.issues == [{"place": "西岸水域站", "reason": "出料位不足", "action": "领取水站出料"}]):
		print("实际清单 ", ui.issues)
		return false
	_tap(ui.issues_rect(game._slots.size))
	await _draw_frame()
	if not _check("实点待处理只切换明细，不改世界或发放货物", ui.page == 1 and ui.drawn
			and _identical(game.sim.snapshot(), expected) and _balanced()):
		return false
	await _photo("issues")
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE)))
	print("DIVE COMMITTED ", saved.tick, " ", saved.last_wall_time, " ", ui.report)
	if not _check("报告关闭前即已落盘；冷启与快进全快照完全一致", saved.tick == start + CAP_TICKS
			and saved.last_wall_time == next_clock and saved.water == original.water
			and saved.skimmer == original.skimmer and saved.materials == original.materials
			and _identical(game.sim.snapshot(), expected) and _balanced()):
		return false
	_tap(game._slots.offline_accept_rect())
	await _draw_frame()
	game._process(60.0)
	return _check("收起报告后丢弃尾帧大间隔，不重复补时或取货", game.sim.state.tick == expected.tick
			and _balanced() and _identical(game.sim.snapshot(), expected))


func _finish_wrecks() -> bool:
	var w := game.sim.state
	var box := w.water.station
	var at := w.tick
	await _water_menu()
	await _photo("resume")
	await _panel(249, 114, true)
	var first := {"metal": 48, "plastic": 37, "organic": 36}
	if not _check("回访手取 35 份才解堵，末件还在，下一步不再允许快进", box.output.is_empty()
			and box.input == {"wet_wreck": 1} and w.materials == first and _balanced()
			and game.sim._automation_idle_until(at + 600) == at):
		return false
	await _shut()
	if not _check("解堵后的第一步恢复加工，未跳帧或提前出料", _trace_depth(1) and w.tick == at + 1
			and box.job.remaining == 59 and box.output.is_empty() and w.materials == first):
		return false
	if not _check("第59步仍在制；第60步只出最后一份四金一塑", _trace_depth(58)
			and box.job.remaining == 1 and _trace_depth(1) and box.input.is_empty()
			and box.output == {"metal": 4, "plastic": 1} and w.materials == first):
		return false
	await _water_menu()
	await _photo("tail")
	await _panel(249, 114, true)
	await _panel(249, 114)
	await _shut()
	var all := _plus(SEA_REVENUE, WRECK_GOODS)
	if not _check("最终手取共八件深水收益 32/8；浅深合计 39金30塑16有机", all == {"metal": 39, "plastic": 30, "organic": 16}
			and w.materials == _plus(AFTER_RETROFIT, WRECK_GOODS) and w.materials == {"metal": 52, "plastic": 38, "organic": 36}
			and w.water.taken.size() == 23 and box.output.is_empty() and _balanced()):
		return false
	if not _check("同秒再开与再等300步，八件和原有15件均不重发，一号槽未改", _reopen() and game.sim.state.tick == at + 60
			and _trace_depth(300) and game.sim.state.tick == at + 360 and _boat().position == _boat().dock
			and _picks.size() == 8 and _delivered == 8 and _balanced() and _boat().deep_grade == _grade
			and FileAccess.get_sha256(source_slot) == source_digest and await _deck()):
		return false
	await _photo("final")
	print("DIVE FINAL ", game.sim.state.tick, " ", _delivered, " ", game.sim.state.materials, " ", all)
	return true


func _renewable_story() -> void:
	if not await _prelude() or not await _upgrade_hull() or not await _eight():
		return
	var expected := _compare_wait()
	_finished = not expected.is_empty() and await _continue_wait(expected) and await _finish_wrecks()
