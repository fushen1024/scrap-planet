extends "res://tests/test_merchant_ui.gd"

## AU 临界档与断写都用独立夹具；不当作真实开局。操作从「改装 → 工作台 II」进入。
const Terminal := preload("res://tests/test_planet_integration.gd")
const KIT := "factory_kit/2"


func _picture(name: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	var filename := "res://dist/retire-bench-%s-%d.png" % [name, DisplayServer.window_get_size().x]
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _press(x: int, finger: int) -> void:
	game._press(panel._origin() + Vector2(x, 135), finger)


func _open_bench() -> void:
	game._open_workshop(3)
	await _frame()
	await _tap(254, 167)


func _install_kit(s: Simulation) -> bool:
	s.state.industry.discovered["factory_kit"] = true
	s.state.industry.products[KIT] = 1
	var q := s.query({"kind": "workbench_quote", "kit": KIT})
	return s.submit({"type": "upgrade_workbench", "payload": q}).ok


func _blocked() -> bool:
	var digest := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	var before := sim.snapshot()
	var staging := SaveManager.path(SaveManager.TEMP)
	if digest.is_empty() or not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(staging) != OK:
		return false
	await _tap(233, 135)
	return DirAccess.remove_absolute(staging) == OK and sim.snapshot() == before and panel.notice.contains("保存失败") \
		and FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) == digest


func _review() -> void:
	var bench = panel.bench
	var before := sim.snapshot()
	var q: Dictionary = panel.data.bench_retire_quote
	await _picture("ready")
	_press(233, 1)
	_press(75, 2)
	await _frame()
	_check(bench.retiring == q and not bench.acknowledged and sim.snapshot() == before,
		"核对损失不扣任何物品，第二指不能跳过第一道确认")
	await _picture("warning")
	await _tap(233, 135)
	_check(bench.retiring.is_empty() and sim.snapshot() == before, "取消损失提示不动世界")
	await _tap(233, 135)
	_press(75, 1)
	_press(233, 2)
	await _frame()
	_check(bench.retiring == q and bench.acknowledged and sim.snapshot() == before,
		"接受损失后仍须单独确认拆除，双触不能越过")
	await _picture("confirm")
	await _tap(75, 135)
	_check(bench.retiring.is_empty() and not bench.acknowledged and sim.snapshot() == before, "最后一刻可返回")
	await _tap(233, 135)
	await _tap(75, 135)
	await _tap(62, 16)
	_check(not bench.active and bench.retiring.is_empty() and not bench.acknowledged, "换页清空二次确认")
	await _open_bench()
	await _tap(233, 135)
	await _tap(75, 135)
	sim.advance_to(sim.state.tick + 3)
	game._refresh_workshop()
	await _frame()
	_check(bench.retiring == q and bench.acknowledged, "正常推进不使稳定报价逐帧过期")
	var changed := sim.submit({"type": "power_install", "payload": {
		"level_id": 1, "world_seed": sim.state.world_seed, "kind": "biomass"}})
	game._refresh_workshop()
	_press(233, 1)
	await _frame()
	_check(changed.ok and panel.notice.contains("变化") and bench.retiring.is_empty() and not bench.acknowledged
		and panel.data.bench_level == 2 and panel.data.bench_retire_quote.remaining_load == 1,
		"新增真实负荷时收起确认，旧热区不拆台")
	_check(SaveManager.save(sim), "双负荷状态落盘")


func _confirm() -> void:
	await _tap(233, 135)
	await _tap(75, 135)
	var bid: Dictionary = panel.bench.retiring
	_check(await _blocked() and panel.data.bench_level == 2 and panel.bench.retiring.is_empty()
		and panel.data.bench_retire_quote != bid, "断写回滚世界与主档，旧报价不再有效")
	if failed:
		return
	await _tap(233, 135)
	await _tap(75, 135)
	_press(233, 1)
	_press(233, 2)
	await _frame()
	_check(panel.data.bench_level == 1 and panel.notice.contains("已拆除") and panel.bench.retiring.is_empty()
		and sim.query({"kind": "remediation"}).sources == ["biomass"] and sim.state.industry.products.is_empty(),
		"二次确认只拆一次，物资不返，不改机组")
	await _picture("done")
	var reopened := SaveManager.start_slot(1, "continue")
	_check(reopened.ok and not SaveManager.recovered and reopened.simulation.snapshot() == sim.snapshot(),
		"从主档重开保留同一等级、实物、电源和治理义务")


func _last_load() -> bool:
	SaveManager.use_test_directory()
	var source := Terminal.near_end("filter")
	if source == null or not source.load_level(ConfigLoader.load_level_config(0, Terminal.SEED)).ok \
			or not _install_kit(source) or not source.load_level(ConfigLoader.load_level_config(15, Terminal.SEED)).ok \
			or not Terminal._install(source).ok or not source.load_level(ConfigLoader.load_level_config(0, Terminal.SEED)).ok \
			or not SaveManager.save(source):
		return false
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok:
		return false
	game._start_session(opened.simulation)
	sim = game.sim
	panel = game._workshop
	await _frame()
	await _open_bench()
	await _tap(233, 135)
	await _tap(75, 135)
	var view := sim.query({"kind": "planet"})
	_check(not view.complete and view.completed_tick == -1 and view.regions.region_1.industrial_load == 1
		and game._restored_archive.is_empty() and panel.bench.acknowledged, "最后一项负荷只核对不提前首通")
	_check(await _blocked() and sim.query({"kind": "planet"}).completed_tick == -1
		and game._restored_archive.is_empty() and not panel.planet.first, "断写时不发档案，旧的二级台仍在")
	if failed:
		return false
	await _tap(233, 135)
	await _tap(75, 135)
	await _tap(233, 135)
	view = sim.query({"kind": "planet"})
	_check(view.complete and view.display_basis_points == 10000 and view.completed_tick == sim.state.tick
		and view.archive.regions.size() == 21 and panel.planet.first and game._restored_archive == view.archive,
		"只有拆除落盘后才展示精确首达")
	var opened_again := SaveManager.start_slot(1, "continue")
	if not opened_again.ok:
		return false
	var after: Simulation = opened_again.simulation
	return after.state.industry.bench_level == 1 and after.query({"kind": "planet_archive"}) == view.archive \
		and not after.advance_to(after.state.tick + 1).any(func(e): return e.type == &"planet_restored")


func _flow() -> void:
	var opened := SaveManager.start_slot(1, "new")
	if not opened.ok:
		_check(false, "准备隔离档")
		return
	game._start_session(opened.simulation)
	sim = game.sim
	panel = game._workshop
	sim.state.add_materials({"metal": 3, "plastic": 2})
	_check(_install_kit(sim) and SaveManager.save(sim), "隔离夹具的真实升台已保存")
	await _open_bench()
	_check(panel.bench.active and not panel.data.get("bench_retire_quote", {}).is_empty(), "首岸二级工作台有本地拆除入口")
	if not failed:
		await _review()
	if not failed:
		await _confirm()
	if not failed:
		_check(await _last_load(), "最后一项工业负荷首达档案重开不重发")
