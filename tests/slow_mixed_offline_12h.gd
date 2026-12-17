extends "res://tests/test_kelp_sale.gd"

const Sites := preload("res://core/refinery_sites.gd")
# AW：仅隔离混合负载。不是自然开局或持续满载；两侧沿用同一磁盘档。
const WINDOW := 13 * 3600
const SPAN := 1296000
const CAP := 43200


func _install_depot(sim: Simulation) -> bool:
	var w := sim.state
	w.robot.pos = sim._first_facility().pos
	var q := {}
	# 确定性选址、资金、机器人成本补料、两台机各四罐是夹具。
	for y in range(6, 60):
		for x in range(4, 60):
			var point := Vector2(x, y) + Vector2.ONE * 0.5
			if not Sites.validate_field(w, sim.map, point):
				continue
			q = sim.query({"kind": "field_station_quote", "request": {"action": "build", "position": point}})
			if not q.is_empty() and sim.can_place_device(q.port):
				break
		if not q.is_empty() and sim.can_place_device(q.port):
			break
	if not _check("实建集运站 %d" % w.level_id, not q.is_empty() and _send(sim, "field_station", q)):
		return false
	w.add_materials(sim.current_craft_cost(Simulation.RECIPE_SWEEPER))
	if not _check("按价造机 %d" % w.level_id, _send(sim, "craft_device", {"position": q.port})):
		return false
	var d: Dictionary = w.devices.values()[0]
	if not _check("划区驻留 %d" % w.level_id, (w.level_id == 2 or _send(sim, "device", {"action": "zone", "id": d.id, "position": q.port}))
			and _send(sim, "device", {"action": "station", "id": d.id})):
		return false
	for i in 4:
		w.device_add_cargo(d, "crushed_can", 1)
	d.mode = "return"
	if w.level_id == 1:
		d.paused = true
	print("AW region=", w.level_id, " port=", q.port, " waste=", w.wastes.size(), " paused=", d.paused)
	return true


func _prep() -> Simulation:
	var sim := _commission()
	if not sim or not _check("真实返岸并开放跨区", _gate(sim)):
		return null
	sim.state.industry.coins = 1000
	if not _install_depot(sim):
		return null
	if not _check("开启采售和仅开生物质炉", _configure(sim, true) and _send(sim, "set_kelp_sale", SALE)
			and _send(sim, "set_power", {"source_id": "region_01", "enabled": true})):
		return null
	if not _check("切换二区", sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok) or not _install_depot(sim):
		return null
	if not _check("有效制造预留及双区驻留存档", not sim.snapshot().production.job.is_empty() and SaveManager.save(sim)):
		return null
	return sim


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory() or not _prep():
		quit(1)
		return
	if not _compare_window():
		quit(2)
		return
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 3)


func _cancel() -> bool:
	var path := SaveManager.path(SaveManager.SAVE)
	var digest := FileAccess.get_sha256(path)
	var trial := Settlement.new()
	var pending := trial.begin(1, START + WINDOW)
	for i in 16:
		if pending.phase != &"running" or pending.completed_ticks >= 300:
			break
		pending = trial.pump()
	var stopped := trial.cancel()
	return _check("双区已经交货后取消，不发布报告、不改磁盘", pending.completed_ticks >= 300
			and stopped.phase == &"cancelled" and stopped.simulation == null and stopped.report.is_empty()
			and FileAccess.get_sha256(path) == digest)


func _compare_window() -> bool:
	if not _cancel():
		return false
	var online := Simulation.new()
	if not _check("同一磁盘起点，角色无活动增益", SaveManager.load_into(online)
			and online.state.active_buffs.is_empty() and online.state.hp == online.state.hp_max):
		return false
	var before := online.snapshot()
	# 离线设计不刷玩家道具。仅关闭在线副本未序列化的刷新定义；
	# 不裁剪任何快照键，既有道具、定时器、货物、空闲余时仍逐项检查。
	online.state.buff_defs.clear()
	if not _check("控制玩家随机刷新不改变起点快照", before == online.snapshot() and before.schema_version == WorldState.SCHEMA_VERSION
			and before.devices.size() == 1 and before.regions["1"].residents.size() == 1
			and before.devices[0].stationed and before.regions["1"].residents[0].stationed):
		return false
	var ledger := Report.new()
	ledger.begin(online, Policy.plan(START, START + WINDOW, before.tick))
	var started := Time.get_ticks_usec()
	var events := online.advance_to(before.tick + SPAN)
	var online_us := Time.get_ticks_usec() - started
	ledger.record(events)
	var expected_report := ledger.finish(online)
	var expected := online.snapshot()
	var actual_counts := {}
	var income := 0
	var last_action := 0
	for event in events:
		var key := "%s/%d" % [event.type, event.payload.get("level_id", 0)]
		if not actual_counts.has(key):
			actual_counts[key] = {"n": 0, "first": event.tick - before.tick}
		actual_counts[key].n += 1
		actual_counts[key].last = event.tick - before.tick
		last_action = maxi(last_action, event.tick - before.tick)
		if event.type == &"traded" and event.payload.id == KELP and event.payload.automatic:
			income += event.payload.price
	print("AW online_us=", online_us, " from=", before.tick, " to=", expected.tick, " last_event=", last_action)
	print("AW events=", JSON.stringify(actual_counts))
	for region in [1, 2]:
		_check("第 %d 区真实交站、专线送达、完成回收" % region,
			actual_counts.get("device_deposit/%d" % region, {}).get("n", 0) > 0
			and actual_counts.get("field_station_delivery/%d" % region, {}).get("n", 0) > 0
			and actual_counts.get("batch_completed/%d" % (1 if region == 1 else 0), {}).get("n", 0) > 0)
	_check("二区清扫机真实清完 52 件并有待领取阻塞", actual_counts.get("device_collected/2", {}).get("n") == 52
			and online.state.wastes.is_empty() and online._first_facility().blocked and not online._first_facility().input.is_empty())
	_check("轴承制造、点火与实际采售均发生", actual_counts.get("auto_finished/0", {}).get("n") == 1
			and actual_counts.get("kelp_harvested/1", {}).get("n") == 3
			and actual_counts.get("traded/1", {}).get("n") == 3 and income > 0
			and online.state.power.fuel_totals().get("organic", 0) > 0)
	SaveManager.set_test_time(START + WINDOW)
	var job := Settlement.new()
	started = Time.get_ticks_usec()
	var result := job.begin(1, START + WINDOW)
	var pumps := 0
	while result.phase == &"running" and pumps <= SPAN:
		result = job.pump()
		pumps += 1
	var cold_us := Time.get_ticks_usec() - started
	print("AW cold_us=", cold_us, " pumps=", pumps, " phase=", result.phase, " report=", JSON.stringify(result.report))
	if not _check("原始离开 13 小时，仅推进 12 小时", result.phase == &"done" and result.capped
			and result.credited_seconds == CAP and result.completed_ticks == SPAN and result.total_ticks == SPAN
			and result.report.elapsed_seconds == WINDOW and result.simulation.state.tick == before.tick + SPAN):
		return false
	_check("整份离线报告等于在线事件汇总，燃料、收入、成品和阻塞未遗漏", result.report == expected_report
			and result.report.kelp_revenue == income and result.report.coin_delta == income
			and result.report.produced == 1 and result.report.processed > 1 and result.report.kelp_harvested == 3
			and result.report.kelp_sold == 3 and result.report.fuel_used.organic == online.state.power.fuel_totals().organic)
	var actual: Dictionary = result.simulation.snapshot()
	for key in expected:
		if expected[key] != actual.get(key):
			print("AW mismatch: ", key)
	var fingerprint := JSON.stringify(expected, "", true, true).sha256_text()
	print("AW complete snapshot fields=", expected.size(), " SHA256=", fingerprint)
	_check("全部快照字段及完整精度 JSON 一致", actual == expected and JSON.stringify(actual, "", true, true).sha256_text() == fingerprint)
	var path := SaveManager.path(SaveManager.SAVE)
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	_check("提交检查点推进至实际 13 小时而非仅 12 小时", data.last_wall_time == START + WINDOW
			and data.saved_at == START + WINDOW and data.tick == expected.tick)
	var digest := FileAccess.get_sha256(path)
	var again := _settle(WINDOW)
	_check("同刻重开不重付，恢复全部状态且磁盘原字节不动", again.phase == &"done" and again.report.is_empty()
			and again.simulation.snapshot() == expected and FileAccess.get_sha256(path) == digest)
	var rollback := _settle(CAP)
	return _check("回拨一小时无额外收益，保留原检查点", rollback.phase == &"done" and rollback.report.is_empty()
			and rollback.simulation.snapshot() == expected and FileAccess.get_sha256(path) == digest)
