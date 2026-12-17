extends "res://tests/test_biomass_ui.gd"

## AL / 05.3、06.2。隔离档里主动停机再报废，实测触控与文件写入失败回滚。
## 只在准备阶段调用原有藻料夹具；无注资证据在 test_biomass_recovery_journey。


const Terminal := preload("res://tests/test_planet_integration.gd")


func _setup_paid() -> bool:
	game._open_workshop(0)
	await _frame()
	await _tap(254, 167)
	await _tap(267, 72)
	await _tap(258, 132)
	await _tap(158, 132)
	await _tap(175, 132)
	await _tap(254, 46)
	if not sim.submit({"type": "manufacture", "payload": {"amounts": [2, 1, 0]}}).ok \
			or not sim.submit({"type": "blueprint", "payload": {"action": "save"}}).ok \
			or not sim.submit({"type": "blueprint", "payload": {"action": "start", "id": "plan_1", "rev": 1}}).ok:
		return false
	await _advance(1)
	if not _fuel(ALGAE, ALGAE, 299) or not _board().get("retire_quote", {}).is_empty():
		return false
	await _tap(258, 132)
	return not _board().installed.enabled and _fuel(ALGAE, ALGAE, 299) and _saved()


func _preview_retire() -> void:
	var before := sim.snapshot()
	_press(36, 125)
	_press(241, 132, 2)
	await _frame()
	_check("点报废仅预览，第二指不得同帧确认，不改库存", _fits() and sim.snapshot() == before
		and panel.power.retiring == _board().retire_quote and panel.power.retiring.fuel_left == 299)
	await _shot("retire")
	await _advance(3)
	_check("停电等待时不吞已付炉时，未改机组则报价跨正常步仍有效", _fuel(ALGAE, ALGAE, 299)
		and not panel.power.retiring.is_empty() and panel.power.retiring == _board().retire_quote)
	before = sim.snapshot()
	await _tap(68, 132)
	_check("取消保留机组、任务和余炉", panel.power.retiring.is_empty() and _two_keys() and sim.snapshot() == before)
	await _tap(36, 125)
	await _tap(45, 72)
	_check("换机型即收起确认", panel.power.retiring.is_empty() and panel.power.selected == 0 and sim.snapshot() == before)
	await _tap(267, 72)
	await _tap(36, 125)
	var req := {"world_seed": sim.state.world_seed, "level_id": 1, "source_id": "region_01", "fuel_id": "organic"}
	_check("通过实际燃料命令变更下炉", sim.submit({"type": "set_biomass_fuel", "payload": req}).ok)
	game._refresh_workshop()
	await _frame()
	_check("变更后的旧确认自动失效", panel.power.retiring.is_empty() and _fuel("organic", ALGAE, 299)
		and panel.notice.contains("已变化"))
	await _tap(36, 125)
	await _tap(62, 14)
	_check("离开供电页不保留确认", panel.power.retiring.is_empty() and not panel.power.active)
	await _tap(21, 14)
	await _tap(254, 167)


func _retire_ui() -> void:
	await _tap(36, 125)
	var before := sim.snapshot()
	var old: Dictionary = panel.power.retiring
	_check("拦截临时文件写入后，机位、在制、余炉和存档均回滚", await _blocked(241)
		and sim.snapshot() == before and _fuel("organic", ALGAE, 299) and panel.power.retiring.is_empty()
		and panel.notice.contains("保存失败") and _board().retire_quote != old)
	if failed:
		return
	await _tap(36, 125)
	_press(241, 132)
	_press(258, 132, 2)
	await _frame()
	var after := sim.snapshot()
	_check("重新确认只拆一次，已付海藻余炉与标记作废，不返币料", _board().installed.is_empty()
		and _board().sites.is_empty() and after.power.grid.fuel.is_empty() and not after.power.grid.has("kelp_paid")
		and before.materials == after.materials and before.industry == after.industry
		and panel.power.pending.is_empty() and panel.power.retiring.is_empty() and panel.notice.contains("已报废"))
	_check("读盘后仍为空位，原工单未被加速，本区负荷按实际来源重算", _saved()
		and sim.query({"kind": "remediation"}).industrial_load == 0 and not _board().starter_enabled)
	var remaining: int = sim.state.industry.production.job.remaining
	await _advance(1)
	_check("停电保持剩余工作量，未因拆机获得免费电量", _board().demand == 24 and _board().supply == 0
		and sim.state.industry.production.job.remaining == remaining)
	await _tap(254, 46)
	await _advance(1)
	_check("玩家主动恢复基础供电后从原进度继续", sim.state.industry.production.job.remaining == remaining - 1)


## 同一动作也可能是全星最后一项负荷，必须先落盘再庆祝。临界档沿用隔离夹具。
func _last_pressure() -> bool:
	SaveManager.use_test_directory()
	var source := Terminal.near_end("filter")
	if source == null or not source.load_level(ConfigLoader.load_level_config(1, Terminal.SEED)).ok:
		return false
	for id in ["metal", "plastic"]:
		var trade := {"action": "buy", "id": id, "quantity": 3 if id == "metal" else 2}
		if not source.submit({"type": "trade", "payload": trade}).ok:
			return false
	var req := {"world_seed": Terminal.SEED, "level_id": 2, "kind": "biomass"}
	if not source.submit({"type": "power_install", "payload": req}).ok \
			or not source.submit({"type": "set_power", "payload": {"source_id": "region_02", "enabled": false}}).ok \
			or not source.load_level(ConfigLoader.load_level_config(15, Terminal.SEED)).ok \
			or not Terminal._install(source).ok or not source.load_level(ConfigLoader.load_level_config(1, Terminal.SEED)).ok:
		return false
	var raw := source.snapshot()
	raw.schema_version = 36  # 临界档未勘测，字段严格符合旧版。
	raw.erase("visited")
	raw.erase("waypoints")
	raw.water.erase("diving")
	# 旧全局编号权限经迁移保留；v36 原账的基础仓仍随活动场址。
	var old_capacity := ConfigLoader.road_capacity(ConfigLoader.load_level_list()[raw.level_id - 1])
	raw.base_capacity = old_capacity
	raw.cargo_capacity = old_capacity
	var prior := Simulation.new()
	if not prior.restore(raw).ok or not SaveManager.save(prior):
		return false
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok:
		return false
	game._start_session(opened.simulation)
	sim = game.sim
	panel = game._workshop
	await _frame()
	game._open_workshop(0)
	await _frame()
	await _tap(254, 167)
	await _tap(36, 125)
	var planet := sim.query({"kind": "planet"})
	_check("v36 临界档最后一项负荷未清，停机、预览都不是首达", not planet.complete
		and planet.completed_tick == -1 and planet.regions.region_2.industrial_load == 1
		and not panel.power.retiring.is_empty() and game._restored_archive.is_empty())
	_check("最后一步写盘受阻，机组、历史和首通界面均回滚", await _blocked(241)
		and sim.query({"kind": "planet"}).completed_tick == -1 and not panel.planet.first
		and game._restored_archive.is_empty())
	if failed:
		return false
	await _tap(36, 125)
	await _tap(241, 132)
	planet = sim.query({"kind": "planet"})
	_check("重试落盘后才显示真实 100% 和 21 地首达档案", planet.complete
		and planet.display_basis_points == 10000 and planet.completed_tick == sim.state.tick
		and panel.planet.first and game._restored_archive == planet.archive and planet.archive.regions.size() == 21)
	var reloaded := SaveManager.start_slot(1, "continue")
	if not reloaded.ok:
		return false
	var after: Simulation = reloaded.simulation
	return after.query({"kind": "planet_archive"}) == planet.archive and after.query({"kind": "power"}).installed.is_empty() \
		and not after.advance_to(after.state.tick + 1).any(func(e): return e.type == &"planet_restored")


func _run() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	var opened := SaveManager.start_slot(1, "new", 38157)
	game._start_session(opened.simulation)
	game._audio_enabled = false
	game._vibration_enabled = false
	sim = game.sim
	panel = game._workshop
	await _frame()
	_check("隔离测试实收一份海藻并消耗，停机后保留 299 步", _harvest() and await _setup_paid())
	_check("停用未过滤生物质机提供本区报废确认", not _board().get("retire_quote", {}).is_empty() and _fits())
	if not failed:
		await _preview_retire()
	if not failed:
		await _retire_ui()
	if not failed:
		_check("重开保留档案，不补回机组、不重发首达", await _last_pressure())
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
