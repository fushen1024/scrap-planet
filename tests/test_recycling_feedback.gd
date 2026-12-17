extends "res://tests/test_relocation_journey.gd"

## G12/01.4：本地正式出料的界面反馈，不把离线事件或读档回执当作现场。
const FACILITY := "facility_starter"
const Bases := preload("res://systems/world/remote_bases.gd")
const CLOCK := 1700000000
var _completion := {}


func _visible_flash() -> Dictionary:
	# 只读现时绘制输入。旧版没有此槽时返回空，以便断言能有含义地失败。
	var effects = game._world_view.get("_recycle_fx")
	if not effects is Dictionary:
		return {}
	var entry: Dictionary = effects.get(FACILITY, {})
	return entry if entry.get("until", -1.0) > game._world_view._clock else {}


func _first_batch() -> bool:
	var sim := game.sim
	var station := sim.state.get_facility(FACILITY)
	var old: Vector2 = station.pos
	var move := _offer("facility", old)
	if not _check("独立空槽从真实报价迁移普通处理场", SaveManager.active_slot == 1
			and not move.is_empty() and move.price == 0 and _commit("move_facility", move)
			and station.pos == move.position and station.pos != old):
		return false
	if not _check("真实摇杆捡废品回旧址，卸料失败不发场站动效", _pick_nearest() and _walk(old)
			and not sim.state.cargo.is_empty()):
		return false
	var before := sim.snapshot()
	game._on_unload_requested()
	if not _check("旧站坐标拒收，不变更货舱或启动亮点", sim.snapshot() == before and _visible_flash().is_empty()):
		return false
	var route: Array = sim.query({"kind": "directions", "id": 1}).get("path", [])
	if not _check("沿真实路径到迁后处理场，再从 HUD 正式交货",
			not route.is_empty() and route.back() == station.pos and _follow(route)):
		return false
	game._on_unload_requested()
	before = sim.snapshot()
	var oracle := Simulation.new()
	if not _check("确有待加工原料，交货本身不发出料动效", not station.input.is_empty()
			and station.output.is_empty() and _visible_flash().is_empty() and oracle.restore(before).ok):
		return false
	var due := sim.state.tick + Simulation.Recycling.DURATION
	var early := oracle.advance_to(due - 1)
	for step in range(Simulation.Recycling.DURATION - 1):
		_step(Vector2.ZERO)
	if not _check("离出料差一步：同刻同账，无批次回执或亮点",
			sim.state.tick == due - 1 and early.all(func(e): return e.type != &"batch_completed")
			and sim.snapshot() == oracle.snapshot() and _visible_flash().is_empty()):
		return false
	var receipts := oracle.advance_to(due).filter(func(e): return e.type == &"batch_completed")
	_step(Vector2.ZERO)
	if not _check("真出料一步只产生一个回执，画面不改物料账和快照",
			receipts.size() == 1 and receipts[0].tick == due and receipts[0].payload.facility_id == FACILITY
			and station.output == receipts[0].payload.materials and sim.snapshot() == oracle.snapshot()):
		return false
	_completion = receipts[0]
	var flash := _visible_flash()
	return _check("真正的本地出料回执恰在迁后灯座启动一次亮点",
			flash.get("tick") == due and flash.get("pos") == station.pos and flash.get("pos") != old)


func _playback_guards() -> void:
	var view := game._world_view
	var before := game.sim.snapshot()
	var original := _visible_flash().duplicate()
	view._process(0.05)
	game._dispatch_events([_completion], true)
	_check("同一批次回执重复派发不延寿、不改变快照", _visible_flash() == original
			and game.sim.snapshot() == before)
	view._process(0.17)
	_check("原亮点在0.22秒后消失，动画时间不走模拟", _visible_flash().is_empty()
			and game.sim.snapshot() == before)
	view.clear_recycling_flash()
	game._dispatch_events([_completion])
	_check("只经通用回执分发而非前台模拟步不补播放", _visible_flash().is_empty())
	view.preview_only = true
	view.flash_recycling(FACILITY, original.pos, _completion.tick)
	_check("预览视图不接收亮点", view._recycle_fx.is_empty())
	view.preview_only = false
	# 真远区加工，由正规远区调度出的回执，同样的 facility_starter ID。夹具只给远区站入料。
	var active := Simulation.new()
	if not active.restore(before).ok:
		_check("远区试验可从同一权威存档建对照", false)
		return
	var remote := WorldState.new()
	remote.setup(ConfigLoader.load_level_config(1, active.state.world_seed))
	remote.get_facility(FACILITY).input = {"crushed_can": 1}
	var rows := {"2": remote.region_save()}
	var bases := Bases.new(Simulation)
	if not bases.ensure("2", rows):
		_check("远区试验可启用真实区域 2", false)
		return
	var events := []
	for step in range(Simulation.Recycling.DURATION):
		active.state.tick += 1
		bases.step(active.state, rows, events, ["2"])
	if not _check("远区同 ID 处理场确有正常出料回执", events.size() == 1
			and events[0].type == &"batch_completed" and events[0].payload.level_id == 2
			and events[0].payload.facility_id == FACILITY and events[0].payload.materials == {"metal": 1}):
		return
	game._dispatch_events(events, true)
	_check("远区真回执只调度保存与遥测，不误闪本区同编号处", _visible_flash().is_empty()
			and game.sim.snapshot() == before)


func _cold() -> void:
	var w := game.sim.state
	var f := w.get_facility(FACILITY)
	var before: Dictionary = f.output.duplicate()
	var tick := w.tick
	if not _check("出料完成后正式保存，档案无表现字段", SaveManager.save(game.sim)
			and not FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE)).contains("recycle_fx")):
		return
	game.free()
	_boot()
	_tap(game._slots.slot_rect(1))
	if not _check("同钟冷打开已出料档，不补亮点或重复产出", not game._slots.visible
			and game.sim.state.tick == tick and game.sim.state.get_facility(FACILITY).output == before
			and _visible_flash().is_empty()):
		return
	if not _check("新一批真实捡货交料可留下待加工档", _pick_nearest() and _walk(game.sim.state.get_facility(FACILITY).pos)):
		return
	game._on_unload_requested()
	var source := game.sim.snapshot()
	if not _check("输入确已入迁后站，离线候选尚未加工",
			not game.sim.state.get_facility(FACILITY).input.is_empty() and SaveManager.save(game.sim)):
		return
	game.free()
	_boot()
	SaveManager.set_test_time(CLOCK + 2)
	_tap(game._slots.slot_rect(1))
	await process_frame
	await process_frame
	for frame in 100:
		if game._slots.offline.phase != &"running":
			break
		game._process(1.0 / 60.0)
	var report: Dictionary = game._slots.offline.report
	_check("冷启动离线确实加工一次，但旧结果不闪现场灯", game._slots.offline.phase == &"done"
			and report.get("processed") == 1 and game.sim.state.tick == source.tick + 60
			and game.sim.state.get_facility(FACILITY).output != before and _visible_flash().is_empty())


func _run() -> void:
	SaveManager.set_test_time(CLOCK)
	_boot()
	_tap(game._slots.slot_rect(1))
	if _first_batch():
		_playback_guards()
		await _cold()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == 19 else 1)
