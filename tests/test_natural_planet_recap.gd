extends "res://tests/test_natural_offline_ending.gd"

## BD / 10.2。沿用 AK 真开局和真实交易，只在测试目录拨时钟；回顾按钮全部走触屏事件。
const CHECKS := 26
const Milestones := preload("res://data/milestone_rules.gd")
var _timeline := []


func _main() -> void:
	var ok := _prepare() and await _open_first() and await _play_controls()
	if ok:
		ok = _trade_after_reopen() and await _revisit()
	_check(ok, "空槽真实恢复、回顾、继续经营和重看原档案")
	if is_instance_valid(game):
		game.free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if ok and failed == 0 and passed == CHECKS else 1)


## 等到第 90 秒自然达标，另有 3 秒自动推进。必须先出现已入账的结算报告。
func _open_first() -> bool:
	if not SaveManager.set_test_time(_wall + 93):
		return false
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	await _frame()
	var slots = game._slots
	_tap_screen(slots.get_transform() * slots.slot_rect(1).get_center())
	await _frame()
	if not _check(slots.visible and slots.offline.phase == &"running" and slots.offline.total_ticks == 2790,
			"首槽正式继续，受理 93 秒自然生长"):
		return false
	for i in 256:
		if slots.offline.phase != &"running":
			break
		game._process(1.0 / 60.0)
	await _frame()
	if not _check(slots.visible and slots.offline.phase == &"done" and slots.offline.report.credited_seconds == 93
			and game.sim != sim and not game._workshop.visible, "结算落盘后先显示报告，不抢播档案"):
		return false
	sim = game.sim
	_record = _planet().archive.duplicate(true)
	_first_mask = sim.snapshot().journal.first_mask
	var disk := SaveManager._read(1, SaveManager.SAVE)
	var check := Simulation.new()
	print("BD report tick=", sim.state.tick, " archive=", _record.get("tick"), " first_mask=", _first_mask)
	if not _check(_planet().complete and _planet().display_basis_points == 10000 and _record.tick == _base_tick + 2700
			and _record.regions.size() == 21 and _record.regions.region_20.populations[BUTTERFLY] == 4
			and _first_mask != 0 and disk.tick == _base_tick + 2790 and disk.last_wall_time == _wall + 93
			and not _digest().is_empty() and _digest() == _digest(SaveManager.BACKUP) and check.restore(disk).ok
			and check.query({"kind": "planet_archive"}) == _record and check.snapshot().journal.first_mask == _first_mask,
			"第 2700 步自然首达，21 处档案与成就截面已在主备落盘，不取报告末步"):
		return false
	_tap_screen(slots.get_transform() * slots.offline_accept_rect().get_center())
	await _frame()
	return _check(not slots.visible and _mode("archive") and game._workshop.planet.first
		and game._workshop.planet.record == _record and not game._workshop.planet.recap.playing,
		"关闭报告后只显示首达摘要，玩家自行决定是否回顾")


func _history_ok(rows: Array) -> bool:
	if rows.size() < 2:
		return false
	var history: Dictionary = sim.snapshot().journal.entries
	var shown := 0
	var previous := -1
	for i in rows.size() - 1:
		var row: Dictionary = rows[i].duplicate(true)
		var id: String = row.id
		var pos := Milestones.ORDER.find(id)
		row.erase("id")
		if pos < 0 or shown & (1 << pos) or row.tick < previous or row.tick > _record.tick or row != history.get(id):
			return false
		shown |= 1 << pos
		previous = row.tick
	var last: Dictionary = rows.back()
	var all_places := (1 << 21) - 1
	return shown == _first_mask and last.id == "planet_restored" and last.tick == _record.tick \
		and last.visited_mask == all_places and last.cleared_mask == all_places \
		and last.area == _record.area and last.total == _record.total


## 回顾使用正常重绘时钟。与无 UI 的同起点逐步对照，区分世界本身的推进和回顾副作用。
func _play_controls() -> bool:
	var reference := Simulation.new()
	if not reference.restore(sim.snapshot()).ok:
		return false
	var digest := _digest()
	await _panel(155, 167, true)
	var replay = game._workshop.planet.recap
	if not _check(_mode("recap") and replay.playing and not replay.finished and replay.seed_value == 2024
			and _history_ok(replay.frames), "手动回顾只列首达截面内的实际足迹，末帧为 21 处首达"):
		return false
	_timeline = replay.frames.duplicate(true)
	print("BD frames=", _timeline.size(), " ids=", _timeline.map(func(row): return row.id))
	await _photo("bd-playing")
	await _panel(155, 167)
	var cursor: int = replay.elapsed
	if not _live_step():
		return false
	await _frame()
	if not _check(not replay.playing and not replay.finished and replay.elapsed == cursor,
			"暂停时实际重绘不挪动游标"):
		return false
	await _panel(155, 167)
	for i in 12:
		if replay.elapsed > cursor:
			break
		if not _live_step():
			return false
		await _frame()
	if not _check(replay.playing and replay.elapsed > cursor and not replay.finished, "继续播放后真实时钟推进"):
		return false
	await _panel(265, 15)
	if not _check(replay.finished and not replay.playing and replay.index() == _timeline.size() - 1
			and replay.frames == _timeline, "跳至已落盘的原始结局，不重建足迹"):
		return false
	await _photo("bd-skipped")
	await _panel(155, 167)
	if not _check(replay.playing and replay.index() == 0 and not replay.finished and replay.frames == _timeline,
			"重播回到原来的第一帧"):
		return false
	await _panel(54, 167)
	if not _check(_mode("archive") and not game._workshop.planet.first and replay.frames.is_empty(),
			"返回历史摘要不再标记首次"):
		return false
	await _panel(155, 167)
	await _panel(257, 167)
	if not _check(not game._workshop.visible and replay.frames.is_empty() and not replay.playing and _live_step(),
			"从回顾点继续游戏，原现场可正常推进"):
		return false
	return _check(_endings(reference.advance_to(sim.state.tick)).is_empty() and reference.snapshot() == sim.snapshot()
		and _archive_ok() and _digest() == digest and _digest(SaveManager.BACKUP) == digest,
		"与同起点无回顾世界逐字段一致，主备字节不变，不再颁发首达")


func _revisit() -> bool:
	var digest := _digest()
	var before := sim.snapshot()
	if not _check(await _boot(false) and not game._workshop.visible and _archive_ok() and await _open(),
			"交易重开不追弹，从地图主动打开星球"):
		return false
	await _panel(155, 167)
	if not _check(_mode("archive") and not game._workshop.planet.first and game._workshop.planet.record == _record,
			"旧档摘要仍是首次真实达标记录"):
		return false
	await _panel(155, 167)
	if not _check(_mode("recap") and game._workshop.planet.recap.frames == _timeline,
			"后续经营不会倒填首达回顾"):
		return false
	await _panel(257, 167)
	return _check(not game._workshop.visible and _digest() == digest and sim.snapshot() == before and _archive_ok(),
		"再看回顾不修改成交结果、历史或主档")
