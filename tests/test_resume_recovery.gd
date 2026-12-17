extends "res://tests/test_kelp_fuel_journey.gd"

## 同进程续回：H2 末鱼和 J 耗尽是隔离临界夹具，P 首区沿用无注资旅程。
## 只在测试目录按可控秒推进，真实结算、读写与游戏通知，不访问玩家档。
const Near := preload("res://tests/test_planet_integration.gd")
const Empty := preload("res://tests/test_recovery_integration.gd")
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const WALL := 1700000000


func _digest(name := SaveManager.SAVE) -> String:
	return FileAccess.get_sha256(SaveManager.path(name))


func _finish_resume(job: RefCounted) -> Dictionary:
	for i in 200:
		var step: Dictionary = job.pump()
		if step.phase != &"running":
			return step
	return {}


func _edge() -> bool:
	SaveManager.use_test_directory()
	sim = Near.near_end("growth")
	if sim == null:
		return false
	sim.advance_to(2699)
	return sim.state.planet.completed_tick == -1 and SaveManager.save(sim)


func _resume_first() -> bool:
	if not _check(_edge(), "20区临界夹具只差西水最后一条鱼，生长还差一步"):
		return false
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok:
		return false
	sim = opened.simulation
	var lease := SaveManager.suspend(sim)
	if not _check(lease.ok and lease.lease > 0, "激活中的首达临界世界挂起，保存唯一结算来源"):
		return false
	var original := _digest()
	var source := sim.snapshot()
	var job := Settlement.new()
	var result := job.begin_resume(sim, lease.lease, WALL + 3)
	if not _check(result.phase == &"running" and result.archive.is_empty()
			and result.report.is_empty() and result.simulation == null, "续回未提交时无首达回执和世界移交"):
		return false
	result = job.pump()
	if not _check(result.phase == &"running" and result.archive.is_empty() and result.report.is_empty()
			and job._candidate.state.planet.completed_tick == 2700 and _digest() == original
			and sim.snapshot() == source, "首片已繁殖，但候选不得提前改写活档、历史或回执"):
		return false
	result = _finish_resume(job)
	if not _check(result.get("phase") == &"done" and result.archive.get("tick") == 2700
			and result.simulation.state.tick == 2789 and _digest() == _digest(SaveManager.BACKUP),
			"落盘后只交付真实第2700步的首达档案，主备一致"):
		return false
	var old := sim
	sim = result.simulation
	var history := sim.snapshot()
	var committed := _digest()
	if not _check(not SaveManager.save(old) and committed == _digest() and history.planet.archive == result.archive
			and job.progress().archive.is_empty() and job.pump().archive.is_empty()
			and job.cancel().archive.is_empty(), "旧世界不能抹掉首达；轮询或取消均不再次发放"):
		return false
	result.archive.clear()
	if not _check(SaveManager.set_test_time(WALL + 3) and sim.snapshot() == history
			and not history.planet.archive.is_empty() and history.journal.first_mask > 0,
			"回执深复制，首达时已获徽章掩码随档保留"):
		return false
	result = _again(4)
	return _check(result.get("phase") == &"done" and result.archive.is_empty()
		and sim.snapshot().planet == history.planet and sim.snapshot().journal == history.journal
		and sim.state.tick == 2819, "已有首达后再次真续回，仅推进30步，原档案和首达身份均不改写")


func _again(after_seconds: int) -> Dictionary:
	var lease := SaveManager.suspend(sim)
	if not lease.ok or not SaveManager.set_test_time(WALL + after_seconds):
		return {}
	var job := Settlement.new()
	var result := job.begin_resume(sim, lease.lease)
	if result.phase != &"running":
		return {}
	result = _finish_resume(job)
	if result.get("phase") == &"done":
		sim = result.simulation
	return result


func _abort_first() -> bool:
	if not _edge():
		return false
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok:
		return false
	sim = opened.simulation
	var token := SaveManager.suspend(sim)
	if not token.ok:
		return false
	var saved := _digest()
	var job := Settlement.new()
	if job.begin_resume(sim, token.lease, WALL + 3).phase != &"running" or job.pump().phase != &"running":
		return false
	var seen := job._candidate.state.planet.completed_tick
	var cancelled := job.cancel()
	if not _check(seen == 2700 and cancelled.phase == &"cancelled" and cancelled.archive.is_empty()
			and cancelled.report.is_empty() and cancelled.simulation == null and job.pump().archive.is_empty()
			and _digest() == saved and sim.state.planet.completed_tick == -1, "候选已达后取消，档案和报告一同废弃"):
		return false
	var replay := Settlement.new().begin_resume(sim, token.lease, WALL + 3)
	if not _check(not replay.ok and replay.archive.is_empty() and _digest() == saved,
			"取消后旧挂起凭证不可再消费"):
		return false
	job = Settlement.new()
	if job.begin(1, WALL + 3).phase != &"running":
		return false
	var fresh := _finish_resume(job)
	return _check(fresh.get("phase") == &"done" and fresh.archive.tick == 2700
		and fresh.simulation.state.tick == 2789 and _digest() != saved,
		"从原槽重选才结算并交付一次真实首达")


func _power_resume() -> bool:
	SaveManager.use_test_directory()
	if not _clean_and_plant() or not _install_source() or not _at_bed():
		return false
	if not _check(_command("manufacture", {"amounts": [2, 1, 0]}).ok
			and _command("blueprint", {"action": "save"}).ok and _produce() and _starter(false)
			and _stored(1) and _bench(1, 0) and not sim.snapshot().journal.entries.has("auto_finished"),
			"P 真实二号槽，近海手采一份、关闭原初，自动线还未开工"):
		return false
	var source := sim
	var before := source.snapshot()
	var lease := SaveManager.suspend(sim)
	if not lease.ok or not SaveManager.set_test_time(WALL + 30):
		return false
	var digest := _digest()
	var job := Settlement.new()
	var result := job.begin_resume(source, lease.lease)
	if result.phase != &"running":
		return false
	result = job.pump()
	if not _check(result.phase == &"running" and result.report.is_empty() and result.simulation == null
			and source.snapshot() == before and _digest() == digest and job._candidate.state.material_count(KELP) == 0,
			"首片仅候选点火，原世界、存档与报告仍保持"):
		return false
	result = _finish_resume(job)
	if not _check(result.get("phase") == &"done" and result.report.credited_seconds == 30
			and result.report.fuel_used == {KELP: 1} and result.report.produced == 3
			and result.report.harvested == 0 and result.report.sold == 0 and result.report.coin_delta == 0
			and result.report.material_delta == {KELP: -1, "metal": -6, "plastic": -3},
			"30秒仅真扣一藻，三件轴承真实入账，无代采代卖"):
		print("RESUME KELP ", result.get("report"))
		return false
	sim = result.simulation
	var after := sim.snapshot()
	if not _check(sim != source and after.tick == before.tick + PERIOD and after.robot == before.robot
			and _kelp().population == 12 and _kelp().ready and _stored(0) and _bench(4, 60) and _stalled()
			and _furnace_balance(1, 0), "900步自然回满，角色原地、第四批仍停电且没有额外库存"):
		return false
	var badge: Dictionary = after.journal.entries.get("auto_finished", {})
	var reopened := Simulation.new()
	if not _check(badge.get("tick") == before.tick + 90 and badge.level_id == 0
			and after.journal.entries.size() == before.journal.entries.size() + 1 and SaveManager.load_into(reopened)
			and reopened.snapshot() == after and not SaveManager.save(source),
			"只增加一次全局自动制造徽章，发生时刻是第90步而非结算目标，旧世界不可覆盖"):
		return false
	if not _check(_at_bed() and _stored(1), "手动再采后才有下一份真实燃料"):
		return false
	result = _again(33)
	return _check(result.get("phase") == &"done" and result.report.produced == 1
		and result.report.fuel_used == {KELP: 1} and _bench(5, 60) and _stored(0)
		and sim.snapshot().journal == after.journal and _furnace_balance(1, 210),
		"再续回3秒延续旧批次，不刷新首次徽章或预支下一次收获")


## J 耗尽夹具仅保留一艘水下残骸，造仓与接线费用作为固定前置；
## 不填充任何包或箱。只通过真实拾取、处理与运输把这一件拆成4金属1塑料。
func _stage_bins() -> bool:
	SaveManager.use_test_directory()
	sim = Empty.exhausted(SEED_ID)
	if sim == null:
		return false
	var raw := sim.snapshot()
	var id := ""
	for key in sim.state.water.finds:
		if sim.state.water.finds[key].item_id == "wet_wreck":
			id = key
			break
	if id.is_empty():
		return false
	raw.water.taken.erase(id)
	if not sim.restore(raw).ok:
		return false
	var w := sim.state
	w.add_materials({"metal": 6, "plastic": 4})
	w.industry.coins = 10
	for i in 2:
		if not _command("depot", {"position": Vector2(4.5 + 2 * i, 28.5)}).ok:
			return false
		var quote := sim.query({"kind": "sorting_quote", "request": {"action": "connect", "source": "wet",
			"index": i, "id": "metal" if i == 0 else "plastic", "priority": 1, "keep": 0}})
		if quote.is_empty() or not _command("sorting", quote).ok:
			return false
	w.robot.pos = w.water.finds[id].position
	if not _command("water_layer", {"diving": true}).ok:
		return false
	sim.advance_to(w.tick + 1)
	if not _command("water_layer", {"diving": false}).ok:
		return false
	w.robot.pos = Water.SHORE
	if not w.water.taken.has(id) or not _command("unload_cargo", {"facility_id": Water.WET}).ok:
		return false
	sim.advance_to(w.tick + 60)
	return w.industry.coins == 0 and w.materials.values().all(func(n): return is_same(n, 0)) \
		and w.ports.pending_goods() and SaveManager.save(sim)


func _bin_resume() -> bool:
	if not _stage_bins():
		return false
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok:
		return false
	sim = opened.simulation
	var board := sim.query({"kind": "sorting"})
	if not _check(board.bins["0"].used == 0 and board.bins["1"].used == 0 and board.lines.size() == 2
			and board.lines[0].packet + board.lines[1].packet == 5
			and sim.query({"kind": "recovery_order"}).reason == &"pending_goods",
			"J 耗尽夹具两包在途，不能借空仓提前申请调查"):
		return false
	var before := sim.snapshot()
	var result := _again(3)
	if not _check(result.get("phase") == &"done" and result.report.get("sorted_deliveries") == 2
			and result.report.shipped == 0 and result.report.material_delta.is_empty() and result.report.coin_delta == 0,
			"3秒只记两次真实抵箱，不算作直达库存或收入"):
		return false
	board = sim.query({"kind": "sorting"})
	if not _check(board.bins["0"].stock == {"metal": 4} and board.bins["1"].stock == {"plastic": 1}
			and sim.query({"kind": "recovery_order"}).reason == &"pending_goods"
			and sim.snapshot().recovery == before.recovery and sim.snapshot().robot == before.robot
			and sim.snapshot().materials == before.materials and sim.snapshot().ecology.stock.is_empty(),
			"实物留箱未代领，拒绝救助且无苗种或调查进度"):
		return false
	result = _again(6)
	return _check(result.get("phase") == &"done" and not result.report.has("sorted_deliveries")
		and sim.query({"kind": "sorting"}).bins == board.bins and sim.state.ports.pending_goods()
		and sim.query({"kind": "recovery_order"}).reason == &"pending_goods",
		"再次挂起不复制、不重报两箱，也不把待领资产变为救济")


func _background(seconds: int) -> void:
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	SaveManager.set_test_time(WALL + seconds)
	game.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	game._process(0.0)


func _guard_first_panel() -> bool:
	if not _edge() or not await _boot(false):
		return false
	var original := _digest()
	var path := SaveManager.path(SaveManager.TEMP)
	if not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(path) != OK:
		return false
	var changed := _live_step()
	var pending: Dictionary = game._pending_ending.duplicate(true)
	_background(3)
	var held: bool = changed and pending.get("tick") == 2700 and pending == game._pending_ending \
		and original == _digest() and game._restored_archive.is_empty() and not game._slots.visible \
		and game.sim == sim and sim.state.tick == 2700
	if not _check(DirAccess.remove_absolute(path) == OK and held, "真实通知往返，写盘受阻的待首达不被续回覆盖"):
		return false
	if not _check(game._save_game() and _mode("archive") and game._workshop.planet.first
			and game._pending_ending.is_empty() and game._restored_archive.tick == 2700 and _digest() != original,
			"恢复写入后首次存档才展示真实第2700步首达"):
		return false
	var first := sim.snapshot()
	var generation := SaveManager.current_generation()
	_background(7)
	return _check(game.sim == sim and game._workshop.planet.first and _mode("archive")
		and not game._slots.visible and generation == SaveManager.current_generation() and sim.snapshot() == first,
		"首达页仍展示时再次暂停回来，不签新结算或替换所在世界")


func _init() -> void:
	call_deferred("_resume_cases")


func _resume_cases() -> void:
	_check(_resume_first(), "首达续回")
	_check(_abort_first(), "首达取消与重试")
	_check(_power_resume(), "海藻发电与里程碑续回")
	_check(_bin_resume(), "恢复调查和两条在途货线续回")
	_check(await _guard_first_panel(), "首达显示保护")
	if is_instance_valid(game):
		game.free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == 37 else 1)
