extends "res://tests/test_planet_panel.gd"

## 合成临界夹具 + 真实达标提交、存档和界面，不是无注资首通。-- --capture 可选。
const EXPECTED_CHECKS := 21


func _picture(key: String) -> void:
	if not OS.get_cmdline_user_args().has("--capture"):
		return
	if DisplayServer.get_name() == "headless":
		_check(false, "截图需要图形环境")
		return
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	var path := "res://dist/planet-recap-%s-%d.png" % [key, frame.get_width()]
	if frame.save_png(path) != OK:
		_check(false, path)


func _old_slot(raw: Dictionary) -> bool:
	SaveManager.use_test_directory()
	raw.erase("journal")
	# 仍恢复真正的 v21 外形，而不是用 v21 标签写入 v42 的探索账和水层。
	raw.erase("visited")
	raw.erase("waypoints")
	raw.water.erase("diving")
	raw.erase("recovery")
	raw.schema_version = 21
	# v21 把机身容量按当前地区配置保存，当代随身容量不能原样投影到旧格式。
	var legacy_land := ConfigLoader.load_level_config(int(raw.level_id) - 1, int(raw.world_seed))
	if legacy_land.is_empty():
		return false
	raw.base_capacity = int(legacy_land.cargo_capacity)
	raw.cargo_capacity = raw.base_capacity + Simulation.Rules.CAPACITY_PER_LEVEL * int(raw.upgrades.get("capacity", 0))
	var file := FileAccess.open(SaveManager.path(SaveManager.SAVE), FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(raw, "", true, true))
	file.close()
	var started := SaveManager.start_slot(1, "continue")
	if not started.ok:
		return false
	game._start_session(started.simulation)
	sim = game.sim
	panel = game._workshop
	await _frame()
	return true


func _trade(model: Simulation) -> bool:
	var buy := model.query({"kind": "merchant_buy_quote", "merchant_id": "salvage_union", "id": "metal"})
	if not model.submit({"type": "merchant_buy", "payload": buy}).ok:
		return false
	var sell := model.query({"kind": "merchant_quote", "merchant_id": "salvage_union",
		"id": "metal", "quantity": 1})
	return model.submit({"type": "merchant_sale", "payload": sell}).ok


func _competing(before: Dictionary) -> bool:
	# 同样的交易在另一副本中先于首达发生。总账、收据和世界相同，唯一区别是回顾边界。
	var other := Simulation.new()
	if not other.restore(before).ok or not _trade(other):
		return false
	var quote := other.query({"kind": "remediation_quote", "filter": "filter/0"})
	if not other.submit({"type": "install_filter", "payload": quote}).ok:
		return false
	var a := other.snapshot()
	var b := sim.snapshot()
	if a.planet != b.planet or a.journal.entries != b.journal.entries \
			or a.journal.get("first_mask") == b.journal.get("first_mask"):
		return false
	var digest := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	SaveManager._checked.clear()
	return not SaveManager.save(other) and digest == FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))


func _late_sale(expected: int) -> bool:
	var start_tick := sim.state.tick
	if not _trade(sim) or not SaveManager.save(sim):
		return false
	var saved := SaveManager.start_slot(1, "continue")
	if not saved.ok:
		return false
	var now: Dictionary = saved.simulation.query({"kind": "journal"})
	if now.entries.get("manual_sale", {}).get("tick") != start_tick or now.archive.tick != start_tick:
		return false
	var history := preload("res://scenes/game/planet_recap.gd").new()
	if not history.start(sim.state.world_seed, now.archive, now) or history.frames.size() != expected:
		return false
	for row in history.frames:
		if row.id == "manual_sale":
			return false
	return true


func _flow() -> void:
	var supported: bool = panel.planet.get("recap") != null
	_check(supported, "星球档案有独立的回顾视图")
	if not supported:
		return
	if not await _fixture("filter"):
		_check(false, "激活治理临界测试档")
		return
	await _map()
	await _tap(155, 167)
	_check(panel.planet.mode == "live" and not panel.planet.recap.playing, "未达标时回顾入口不可用")
	await _picture("progress")
	var before := sim.snapshot()
	await _tap(53, 167)
	await _tap(254, 135)
	await _tap(254, 135)
	var archive := sim.query({"kind": "planet_archive"})
	_check(not archive.is_empty() and panel.planet.first and panel.planet.mode == "archive"
		and not panel.planet.recap.playing, "真实首次达标显示已存档摘要，不强制播放")
	await _picture("archive")
	var original := sim.snapshot()
	var digest := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	await _tap(155, 167, true)
	var replay = panel.planet.recap
	_check(panel.planet.mode == "recap" and replay.playing and not replay.finished, "手动点回顾，双指仅启动一遍")
	_check(replay.seed_value == sim.state.world_seed and replay.frames.size() == original.journal.entries.size() + 1
		and replay.frames.back().tick == archive.tick and replay.frames.back().id == "planet_restored",
		"种子和首达来自已确认档案，不补造玩家事件")
	var valid := true
	for item in replay.frames:
		if item.id != "planet_restored":
			var row: Dictionary = original.journal.entries[item.id]
			if row.tick != item.tick or row.visited_mask != item.visited_mask or row.cleared_mask != item.cleared_mask:
				valid = false
	_check(valid, "缩略图只使用当时记录的到访和原生清空位")
	await _tap(155, 167)
	var cursor: int = replay.elapsed
	replay._advance(500)
	_check(not replay.playing and not replay.finished and cursor == replay.elapsed, "暂停不会自动前进")
	await _picture("milestone")
	await _tap(155, 167)
	replay._advance(500)
	_check(replay.playing and replay.elapsed > cursor, "恢复播放从暂停位置续播")
	await _tap(265, 15)
	_check(replay.finished and not replay.playing and replay.index() == replay.frames.size() - 1,
		"跳过仅显示已落盘的首达结果")
	await _picture("final")
	await _tap(155, 167)
	_check(replay.playing and not replay.finished and replay.index() == 0, "手动重播可回到第一帧")
	for i in 36:
		replay._advance(500)
	_check(replay.finished and not replay.playing, "正常播放结束后停住，不自动循环")
	await _tap(54, 167)
	_check(panel.planet.mode == "archive" and not panel.planet.first and not replay.playing,
		"返回历史摘要不再颁发首达")
	await _tap(155, 167)
	await _tap(257, 167)
	_check(not panel.visible and not replay.playing and replay.frames.is_empty(), "继续游戏彻底关闭回顾")
	_check(sim.snapshot() == original and FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) == digest,
		"回顾、跳过和重播均不改账、不保存、不追加任何事件")
	var prior := SaveManager._read(1, SaveManager.SAVE)
	_check(_late_sale(original.journal.entries.size() + 1), "首达同一步后续成交只记新实绩，不混入原回顾")
	_check(_competing(before), "只差成交先后顺序的另一世界也不可改写已签发的首达回顾")
	var loaded: bool = await _old_slot(prior)
	_check(loaded and not panel.visible and sim.query({"kind": "journal"}).entries.is_empty(),
		"恢复 v21 既有首通不追弹，不虚构迁移前的里程碑")
	if not loaded:
		return
	await _map()
	await _tap(155, 167)
	await _tap(155, 167)
	replay = panel.planet.recap
	_check(replay.frames.size() == 1 and replay.frames[0].id == "planet_restored" and panel.planet.record == archive,
		"无旧事件时只播放真实首达地图")
	await _picture("legacy")
	await _tap(257, 167)
	_check(_late_sale(1), "旧档迁移同一步成交也不得倒填首达历程")
	game._process(0.1)
	_check(not panel.visible and sim.state.tick > original.tick and sim.query({"kind": "planet_archive"}) == archive,
		"回顾结束仍可继续原世界，不改变历史")
	_check(passed + failed == EXPECTED_CHECKS - 1, "回顾交互验收覆盖完整")
