extends SceneTree

## 从真实工坊入口设置驻留和线路，携货设备在玩家离区后交料。
var game: GameRoot
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	print("  [PASS] " if ok else "  [FAIL] ", label)
	if ok:
		passed += 1
	else:
		failed += 1


func _frame() -> void:
	await process_frame
	await process_frame


func _tap(x: int, y: int) -> void:
	var panel := game._workshop
	var point := panel._origin() + Vector2(x, y)
	game._press(game._hud.get_transform() * point, 3)
	await _frame()


func _shot(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/android/v043-" + label + ".png")


## 用真实恢复赋予旧地图快移权，不写已删除的活动模拟字段或伪造已到访记录。
func _fixture(unlocked: int) -> Simulation:
	var candidate := Simulation.new()
	candidate.setup(ConfigLoader.load_level_config(0))
	var disk := candidate.snapshot()
	disk.schema_version = 41
	disk.unlocked_level = unlocked
	disk.erase("visited")
	disk.erase("waypoints")
	disk.water.erase("diving")
	if not candidate.restore(disk).ok:
		push_error("调度旧档夹具未能恢复")
	return candidate


func _travel(id: int) -> void:
	# 正式地图快移入口会重绑视图、相机和存档；目标是否有许可仍由模拟复核。
	game._open_region_select()
	game._on_travel_requested(id)


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	root.add_child(game)
	game.set_process(false)
	game._audio_enabled = false
	game._vibration_enabled = false
	var sim := _fixture(4)
	game._start_session(sim)
	_travel(2)
	_travel(3)
	_travel(1)
	sim.state.robot.pos = Vector2(7.5, 27.5)
	sim.state.add_materials({"metal": 40, "plastic": 30})
	sim.state.industry.coins = 80
	var store := Vector2(4.5, 28.5)
	var placement := sim.submit({"type": "depot", "payload": {"position": store}})
	var quote := sim.query({"kind": "route", "index": 0})
	var joined := sim.submit({"type": "connect_depot", "payload": quote})
	_check("本区建仓与接线", placement.ok and joined.ok)
	_check("机队制造", sim.submit({"type": "craft_device", "payload": {}}).ok)
	var device: Dictionary = sim.state.devices.dev_0
	device.pos = Vector2(7.5, 26.5)
	for i in 4:
		sim.state.device_add_cargo(device, "crushed_can", 1)
	device.mode = "return"
	var before := sim.snapshot()
	for target in [4, 1, -1, 5, "2", 1.5, null]:
		var result := sim.submit({"type": "freight", "payload": {"target": target}})
		_check("拒绝无效或未到访目的地 %s" % str(target), not result.ok and sim.snapshot() == before)
	game._open_workshop()
	await _frame()
	await _tap(191, 16)
	await _tap(106, 16)
	await _tap(250, 76)
	_check("触摸驻留按钮并保存", device.stationed and game._workshop.data.fleet[0].stationed)
	await _shot("fleet-live")
	await _tap(43, 104)
	var panel := game._workshop
	_check("默认选择已造访的另一基地", panel.tab == 10 and panel.selected_base == 2 and panel.data.outposts.size() == 3)
	await _tap(236, 133)
	_check("开通一至二区自动运输", panel.data.freight.target == 2 and panel.data.freight.connected)
	await _tap(284, 16)
	_travel(3)
	_check("离区留下驻留机", sim.state.devices.is_empty() and sim.state.level_id == 3)
	var events := sim.advance_to(31)
	game._dispatch_events(events)
	_check("驻留设备先交料再发车", events.any(func(e): return e.type == &"dispatch_sent" and e.payload.units == 4))
	var snap := sim.snapshot()
	_check("远区间的车次已在途", snap.freight.size() == 1 and snap.freight[0].trip.remaining == 30)
	_check("工坊切区仍有机队统计", game._save_game() and SaveManager.slots()[0].devices == 1)
	var other := Simulation.new()
	_check("在途和驻留设备落盘回读，观察副本无调度权限", SaveManager.load_into(other) and other.snapshot() == snap
		and other.submit({"type": "freight", "payload": {"target": 0}}).code == &"invalid_command"
		and other.snapshot() == snap)
	game._open_workshop(8)
	await _frame()
	await _tap(43, 104)
	_check("第三区可查看第一至第二区的货车", panel.selected_base == 1 and panel.data.freight.lines[0].units == 4)
	await _shot("dispatch-live")
	await _tap(236, 133)
	_check("远区查看本区不会误切线路", panel.selected_base == 3 and sim.snapshot() == snap)
	var bad := snap.duplicate(true)
	bad.freight[0].trip.cargo.crushed_can = 999
	_check("拒绝伪造货物并保持原车次", not other.restore(bad).ok and other.snapshot() == snap)
	bad = snap.duplicate(true)
	bad.regions["1"].residents[0].stationed = false
	_check("拒绝混入远区的随行机", not other.restore(bad).ok and other.snapshot() == snap)
	bad = snap.duplicate(true)
	bad.regions["1"].residents[0].task.steps = [999999]
	_check("拒绝越界机队路线", not other.restore(bad).ok and other.snapshot() == snap)
	var later := sim.advance_to(120)
	_check("并行恢复后交付事件一致", other.advance_to(120) == later and other.snapshot() == sim.snapshot())
	_check("交付只结算一次", later.filter(func(e): return e.type == &"dispatch_arrived").size() == 1 and sim.advance_to(120).is_empty())
	game._workshop.hide()
	_travel(2)
	var f: Dictionary = sim.state.facilities.values()[0]
	_check("回访目标恰好收到四份金属", f.input.is_empty() and f.output.get("metal", 0) == 4)
	_travel(1)
	game._open_workshop(8)
	await _frame()
	await _tap(43, 104)
	await _tap(236, 133)
	_check("触摸停运并清除空闲线路", sim.snapshot().freight.is_empty())
	await _tap(105, 16)
	await _tap(250, 76)
	_check("随行恢复且无第二台设备", sim.state.devices.size() == 1 and not sim.state.devices.dev_0.stationed)
	game._workshop.hide()
	_travel(2)
	_check("重新随行且回访不重复加工", sim.state.devices.has("dev_0") and sim.state.facilities.values()[0].output.metal == 4)
	# 在第二区西侧观察驻留的第一区机队，实际等待一次远区拾取。
	var observer := _fixture(2)
	observer.state.add_device("dev_0", Vector2(7.5, 26.5), 4)
	observer.submit({"type": "device", "payload": {"id": "dev_0", "action": "station"}})
	observer.load_level(ConfigLoader.load_level_config(1))
	observer.state.robot.pos = Vector2(2.5, 30.5)
	game._start_session(observer)
	game._audio_enabled = false
	game._vibration_enabled = false
	var previous: int = game._neighbor.sim.state.wastes.size()
	var position: Vector2 = game._neighbor.preview_fleet[0].position
	for j in 120:
		game._dispatch_events(observer.advance_to(observer.state.tick + 10))
		game._update_camera(false)
		if game._neighbor.sim.state.wastes.size() < previous:
			break
	var live := observer.query({"kind": "industry"})
	_check("邻区预览显示驻留机移动", game._neighbor.preview_fleet[0].position != position)
	_check("邻区画面清扫与调度统计同步", game._neighbor.sim.state.wastes.size() < previous and game._neighbor.sim.state.wastes.size() == live.outposts[0].remaining)
	game._save_timer = -1.0
	game._schedule_save(1.0)
	game._schedule_save(0.5)
	game._schedule_save(3.0)
	_check("异步出料不会延后较早的存档期限", game._save_timer == 0.5)
	var metrics := Telemetry.new()
	metrics.sample_frame(0)
	metrics.record_duration("save", 2500)
	metrics.record_duration("save", 500)
	var stats := metrics.sample_frame(10000000)
	_check("帧窗口计量记录峰值并清空", stats.stage_peak_ms.save == 2.5 and metrics.sample_frame(20000000).stage_peak_ms.is_empty())
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
