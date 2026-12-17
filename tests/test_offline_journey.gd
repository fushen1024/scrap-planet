extends "res://tests/test_workbench_journey.gd"

## 07.1 / 07.2 / 10.1 真实选种、收料、制造、升级、自动售货与续档。
## 只在隔离档注入整数时间，并以临时同名空目录模拟无法写入；不改库存或世界进度。
const CLOCK := 1700000000
const CAP_SECONDS := 43200
const RATE := 30
var _source_path := ""


func _run() -> void:
	_boot()
	await _journey_offline()
	if not _done and failed == 0:
		_check("离线旅程应走到最终复核", false)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/offline-journey-" + label + ".png")


func _market() -> Dictionary:
	return game.sim.query({"kind": "merchants"})


func _make_stock() -> bool:
	if not _check("零预算新档，首趟从现场卸料收取", await _pick_slot(2, SITE_SEED)):
		return false
	for i in 2:
		await _close()
		if not await _gather():
			return false
	if not _check("两条工业链实制套件，无注资", _inventory(24, 11, 16) and await _kits()):
		return false
	await _close()
	if not _check("额外拾取一批垃圾随身保留，不手动卸货", _pick_nearest() and not game.sim.state.cargo.is_empty()
			and _walk(_site()) and _inventory(12, 5, 14)):
		return false
	if not _check("手动制件后开工，原批预留 2 金属 1 塑料", await _sample()):
		return false
	if not await _upgrade():
		return false
	await _open()
	await _panel(109, 16)
	await _panel(254, 167)
	await _panel(268, 167)
	for i in 2:
		await _panel(149, 46)
	await _panel(263, 46)
	for i in 5:
		await _panel(286, 75)
	await _panel(73, 104)
	await _panel(264, 134)
	await _close()
	print("OFFLINE START ", game.sim.state.tick, " ", game.sim.state.cargo, " ", game.sim.state.materials,
			" ", game.sim.state.industry.products, " ", _market().rules)
	return _check("有机留五件、园艺优先，不提前出售", _market().rules.get("organic") == {
			"keep": 5, "min_price": 1, "priority": "growers_guild"} and _stock_after_upgrade() and _remaining() == 89)


func _disk() -> Dictionary:
	if not FileAccess.file_exists(_source_path):
		return {}
	return JSON.parse_string(FileAccess.get_file_as_string(_source_path))


func _journey_offline() -> void:
	if not await _make_stock():
		return
	_source_path = SaveManager.path(SaveManager.SAVE)
	if not _check("实际开菜单保存到测试槽", SaveManager.is_test_directory() and await _switch_menu()
			and FileAccess.file_exists(_source_path)):
		return
	var before := _disk()
	if not _check("v19 首次落盘有独立的离线基准", before.get("schema_version", 0) >= 19
			and before.get("last_wall_time") == CLOCK and before.tick == 4634):
		return
	var short := _reference(6)
	if not _check("同档在线静置六秒对照，满电旧批和新批各完成一次，留五份有机", not short.is_empty()
			and short.materials == {"organic": 5, "metal": 6, "plastic": 2} and short.coins == 21
			and short.snap.production.job.remaining == 59 and short.bearings == 3):
		print("实际对照 ", short.get("materials"), " ", short.get("coins"))
		return
	if not await _interruptions():
		return
	if not await _short_continue(short):
		return
	if not await _long_continue():
		return
	_done = await _cap()


func _reference(seconds: int) -> Dictionary:
	# 同一份磁盘状态作为只读起点，无输入地推进正常在线模拟，生产结果不抄离线实现。
	var online := Simulation.new()
	if not online.restore(_disk()).ok:
		return {}
	var start := Time.get_ticks_usec()
	var target := online.state.tick + seconds * RATE
	online.advance_to(target)
	var usec := Time.get_ticks_usec() - start
	var w := online.state
	var total := 0
	for key in w.industry.products:
		if key.get_slice("/", 0) == "bearing":
			total += int(w.industry.products[key])
	print("ONLINE seconds=", seconds, " usec=", usec, " tick=", w.tick, " wallet=", w.industry.coins,
			" stock=", w.materials, " ", w.industry.products, " remaining=", w.industry.production.job.get("remaining"))
	return {"snap": online.snapshot(), "materials": w.materials.duplicate(), "coins": w.industry.coins, "bearings": total}


func _same_production(expected: Dictionary) -> bool:
	var current := game.sim.snapshot()
	for key in ["tick", "industry", "materials", "production", "power", "merchants", "trade", "ecology"]:
		if current.get(key) != expected.get(key):
			print("生产差异 ", key, " ", str(current.get(key)).left(300), " | ", str(expected.get(key)).left(300))
			return false
	return true


func _no_manual_action(source: Dictionary) -> bool:
	var current := _disk()
	for key in ["level_id", "unlocked_level", "world_seed", "generator_version", "world_size", "visited",
			"waypoints", "field_taken", "robot", "cargo", "waste", "gate_inside", "water", "upgrades"]:
		if not source.has(key) or current.get(key) != source[key]:
			print("玩家差异 ", key, " ", str(current.get(key)).left(200), " | ", str(source.get(key)).left(200))
			return false
	# This is the real new globe opened through the slot UI, not historical travel permission.
	return (not current.cargo.is_empty() and current.level_id == 1 and current.unlocked_level == 0
		and current.visited.size() == 1 and current.visited[0] == 1
		and current.waypoints.size() == 1 and current.waypoints[0] == 1)


func _phase() -> String:
	return str(game._slots.offline.phase)


func _report() -> Dictionary:
	return game._slots.offline.report


func _restart(now: int) -> bool:
	if not SaveManager.set_test_time(now):
		return false
	game.free()
	_boot()
	await _draw_frame()
	return game._slots.visible


func _begin(now: int) -> bool:
	if not game._slots.visible or not SaveManager.set_test_time(now):
		return false
	_tap(game._slots.slot_rect(2))
	await _draw_frame()
	return game._slots.visible and _phase() == "running"


func _pump(label: String) -> bool:
	# 只计量控制器每帧回调，不把绘制/等待、场景初始化或在线对照算作模拟加速。
	var calls := 0
	var peak := 0
	var terminal := 0
	var total := 0
	var previous := 0
	while _phase() == "running" and calls < 200000:
		var step_start := Time.get_ticks_usec()
		game._process(1.0 / 60.0)
		var took := Time.get_ticks_usec() - step_start
		calls += 1
		total += took
		if _phase() == "running":
			peak = maxi(peak, took)
			var progress: int = game._slots.offline.completed_ticks
			if progress < previous:
				return false
			previous = progress
		else:
			terminal = took
		if total > 45000000:
			return false
	print("PUMP ", label, " calls=", calls, " us=", total, " max_running_us=", peak,
			" final_call_us=", terminal, " phase=", _phase(), " report=", _report())
	return calls > 0 and _phase() != "running"


func _digest() -> Array:
	var result := []
	for path in [_source_path, _source_path.get_base_dir().path_join(SaveManager.BACKUP)]:
		result.append(FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "")
	return result


func _interruptions() -> bool:
	var original := _digest()
	var source := game.sim.snapshot()
	if not _check("正式继续入口先展示进度，未发放、未动主备档", await _begin(CLOCK + 6)
			and _report().is_empty() and _digest() == original):
		return false
	var slots = game._slots
	await _photo("progress")
	_tap(slots.slot_rect(1))
	game._process(1.0 / 60.0)
	if not _check("处理中拦截其他槽的点击，未提交候选世界", _phase() == "running"
			and game.sim.snapshot() == source and _digest() == original and SaveManager.active_slot == 2):
		return false
	_tap(slots.offline_cancel_rect())
	await _draw_frame()
	if not _check("取消回到选档，当前世界、主备档和报告都无收益", slots.visible and _phase().is_empty()
			and game.sim.snapshot() == source and _digest() == original and _report().is_empty()):
		print("取消状态 ", slots.visible, " ", _phase(), " ", slots._notice)
		return false
	if not await _restart(CLOCK + 6):
		return false
	var temp := _source_path.get_base_dir().path_join(SaveManager.TEMP)
	if not SaveManager.is_test_directory() or not temp.begins_with("user://tests/") or DirAccess.dir_exists_absolute(temp):
		return false
	if DirAccess.make_dir_absolute(temp) != OK:
		return false
	var attempted := await _begin(CLOCK + 6) and _pump("blocked-write")
	# 仅移走本测试刚创建的空目录，不能改动救援文件或玩家主档。
	var cleared := DirAccess.remove_absolute(temp) == OK
	await _draw_frame()
	if not _check("写盘失败保留旧档，不展示已领取报告，允许重新选择", attempted and cleared
			and game._slots.visible and _phase() != "done" and _report().is_empty() and _digest() == original
			and not game._slots._notice.is_empty()):
		print("写盘失败状态 ", _phase(), " ", game._slots._notice, " ", _digest())
		return false
	await _photo("failed")
	return await _restart(CLOCK + 6)


func _enter_same(now: int, state: Dictionary) -> bool:
	if not await _restart(now):
		return false
	_tap(game._slots.slot_rect(2))
	await _draw_frame()
	if game._slots.visible or not _report().is_empty() or SaveManager.recovered or SaveManager.active_slot != 2:
		return false
	var current := game.sim.snapshot()
	if absf(current.buff_timer - state.buff_timer) < 1e-12:
		current.buff_timer = state.buff_timer
	return current == state


func _accept() -> bool:
	await _draw_frame()
	var slots = game._slots
	_tap(slots.offline_accept_rect())
	await _draw_frame()
	return not slots.visible and SaveManager.active_slot == 2 and not SaveManager.recovered


func _short_continue(short: Dictionary) -> bool:
	var before := _disk()
	if not _check("失败重试只应用同一六秒，报告出现前已落盘", await _begin(CLOCK + 6) and _pump("active-6s")
			and _phase() == "done" and _disk().get("tick") == 4814 and _disk().get("last_wall_time") == CLOCK + 6):
		return false
	var report := _report()
	if not _check("报告区分原料消耗、真实成品与自动售出，不捏造运输", report.get("credited_seconds") == 6
			and report.get("elapsed_seconds") == 6 and not report.capped and report.produced == 2
			and report.sold == 9 and report.coin_delta == 21 and report.shipped == 0 and report.processed == 0
			and report.material_delta == {"metal": -4, "plastic": -2, "organic": -9}
			and report.product_delta == {"bearing/1": 1, "bearing/2": 1}):
		print("报告 ", report)
		return false
	await _photo("short")
	await _draw_frame()
	var paid := _digest()
	var slots = game._slots
	_tap(slots.offline_next_rect())
	await _draw_frame()
	await _photo("detail")
	for i in 8:
		game._process(1.0 / 60.0)
	if not _check("报告未确认时冻结，翻页不发第二份", _phase() == "done"
			and paid == _digest() and _report() == report and slots.offline.page == 1 and _no_manual_action(before)):
		return false
	if not _check("接受后在线与离线逐项对齐，包括随机、功率、商人、在制和货品",
			await _accept() and _same_production(short.snap)):
		return false
	var expected := game.sim.snapshot()
	if not _check("同秒重开没有第二笔收益也不再次弹报告", await _enter_same(CLOCK + 6, expected)):
		return false
	if not _check("回拨一秒不倒推也不派发", await _enter_same(CLOCK + 5, expected)):
		return false
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	return _check("回拨后普通保存不调低检查点，恢复时钟不补一秒", _disk().last_wall_time == CLOCK + 6
			and await _enter_same(CLOCK + 6, expected))


func _long_continue() -> bool:
	if not await _switch_menu():
		return false
	var before := _disk()
	var hour := _reference(3600)
	if not _check("一小时同档在线对照，余量只够两批", not hour.is_empty() and hour.bearings == 5
			and hour.coins == 21 and hour.materials.get("metal") == 2 and hour.materials.get("plastic", 0) == 0):
		return false
	if not _check("自动规则仍开，一小时到库存耗尽，核对无额外收益",
			await _begin(CLOCK + 3606) and _pump("active-to-empty-3600s") and _phase() == "done"
			and _report().credited_seconds == 3600 and _report().produced == 2 and _report().sold == 0
			and _report().coin_delta == 0 and not _report().capped and _no_manual_action(before)):
		return false
	await _photo("hour")
	if not _check("不点接受即退出，再开已领账与正常在线一小时完全一致", await _restart(CLOCK + 3606)
			and await _continue_loaded() and _same_production(hour.snap)):
		return false
	await _open()
	await _panel(109, 16)
	await _panel(254, 167)
	await _panel(268, 167)
	for i in 2:
		await _panel(149, 46)
	await _panel(263, 46)
	await _panel(264, 134)
	await _close()
	return _check("通过正式面板关闭自动出售，产线仍开但原料耗尽", _market().rules.is_empty()
			and _remaining() == 0 and game.sim.state.industry.production.running)


func _continue_loaded() -> bool:
	_tap(game._slots.slot_rect(2))
	await _draw_frame()
	return not game._slots.visible and _report().is_empty() and SaveManager.active_slot == 2 and not SaveManager.recovered


func _cap() -> bool:
	if not await _switch_menu():
		return false
	var before := _disk()
	var now := CLOCK + 3606 + CAP_SECONDS + 1
	if not _check("超过上限一秒，仍只推进 1,296,000 步，检查点写入完整时刻", await _begin(now)
			and _pump("waiting-43201s") and _phase() == "done" and _disk().tick == before.tick + CAP_SECONDS * RATE
			and _disk().last_wall_time == now and _no_manual_action(before)):
		return false
	var report := _report()
	if not _check("上限和真实零收益如实报告", report.elapsed_seconds == CAP_SECONDS + 1
			and report.credited_seconds == CAP_SECONDS and report.capped and report.sold == 0 and report.produced == 0
			and report.processed == 0 and report.shipped == 0 and report.coin_delta == 0
			and report.material_delta.is_empty() and report.product_delta.is_empty()):
		return false
	await _photo("cap")
	if not await _accept():
		return false
	var expected := game.sim.snapshot()
	if not _check("余量不足不凭空生产，保留原有库存、等级、配方和随机状态", _disk().industry == before.industry
			and _disk().materials == before.materials and _disk().production == before.production):
		return false
	if not _check("同秒重复重启，超限一秒绝不再发", await _enter_same(now, expected)
			and await _enter_same(now, expected)):
		return false
	if not await _switch_menu():
		return false
	return _check("真实时间再前进一秒，恰好新增 30 步", await _begin(now + 1)
			and _pump("waiting-1s") and _phase() == "done" and _report().credited_seconds == 1
			and not _report().capped and _disk().tick == expected.tick + RATE and _disk().last_wall_time == now + 1
			and _no_manual_action(before) and await _accept())
