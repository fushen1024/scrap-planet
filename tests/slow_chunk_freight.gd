extends "res://tests/test_solar_placement_journey.gd"

## BL / 04.1 + 04.3，双进程专项，使用隔离用户目录。以下命令先后运行：
## godot --headless --fixed-fps 60 --resolution 960x576 --script res://tests/slow_chunk_freight.gd -- --prepare
## 第二次只把 --prepare 换成上次 BL_NEXT 后的所有参数。两进程各建新槽，复制主备原始字节。
## 继承 38157 摇杆和触控行程。w028 在 (10,34)，属 (1,4) 页，含晕圈采样下标 (2+1)*10+(2+1)。
const PAGE := Vector2i(1, 4)
const ITEM := "w028"
const LOAD := {"glass_bottle": 1, "scrap_metal": 1}
const CLOCK := 1700000000
const DISK := [SaveManager.SAVE, SaveManager.BACKUP]
const STOCK := {"organic": 22, "metal": 14, "plastic": 8}
var _ticket := ""


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var ok := false
	var checks := 0
	if args.size() == 1 and args[0] == "--prepare":
		checks = 49
		_boot()
		await _grid_story()
		ok = not _ticket.is_empty()
	elif args.size() == 5 and args[0] == "--cold":
		checks = 12
		ok = await _cold(args)
	if is_instance_valid(game):
		game.queue_free()
		await process_frame
	_check("专项抵达最终检查点", ok and passed + 1 == checks)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	if ok and failed == 0 and not _ticket.is_empty():
		print("BL_NEXT --cold ", _ticket)
	quit(0 if ok and failed == 0 else 1)


func _exact_disk(clock: int) -> bool:
	var data := game.sim.snapshot()
	data.saved_at = clock
	data.last_wall_time = clock
	return SaveManager.is_test_directory() and SaveManager.active_slot == 1 and not SaveManager.recovered \
			and SaveManager._active_owner == game.sim.get_instance_id() \
			and FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) == JSON.stringify(data, "", true, true).sha256_text()


## 对照模拟页、绘制页与原生清单，而非仅看“少了一件”。
func _page() -> String:
	var sim := game.sim
	var v := game._world_view
	if sim.state.level_id != 2 or v.sim != sim or v.preview_only:
		return ""
	v._refresh_pollution(sim.query({"kind": &"collection"}))
	var chunk := v._terrain_chunk(PAGE)
	var data := sim.pollution_page(PAGE)
	if data.samples.size() != 100 or data.baseline.size() != 64 or chunk.recovery.size() != 64:
		return ""
	var parts := [data.samples.to_byte_array().hex_encode(), data.baseline.to_byte_array().hex_encode(),
			chunk.recovery.to_byte_array().hex_encode()]
	for y in 8:
		parts.append(v._terrain_rows[PAGE.y * 8 + y].substr(PAGE.x * 8, 8))
	for tile in chunk.surfaces:
		parts.append(tile.resource_path if tile != null else "")
	var ids := sim.state.wastes.keys()
	ids.sort()
	parts.append(ids)
	return JSON.stringify(parts).sha256_text()


func _travel(id: int) -> bool:
	var hud := game._hud
	var tick := game.sim.state.tick
	_touch(Vector2(hud.size.x - hud.MINIMAP_MARGIN - hud.MINIMAP_SIZE * 0.5, 40 + hud.MINIMAP_SIZE * 0.5))
	if not hud.is_region_open():
		return false
	_touch(hud.region_rect(id - 1).get_center())
	return not hud.is_region_open() and game.sim.state.level_id == id and game.sim.state.tick == tick


func _toggle_route() -> void:
	await _workbench()
	await _panel(191, 16)
	await _panel(106, 16)
	await _panel(43, 104)
	if game._workshop.tab == 10 and game._workshop.selected_base == 2:
		await _panel(236, 133)
	await _leave()


func _source() -> bool:
	var goal: Vector2 = game.sim.state.facilities.values()[0].pos
	for i in 3:
		if not _walk(goal, true):
			return false
		if not game._hud.is_region_open():
			return game.sim.state.robot.pos.distance_to(goal) < 0.1
		game.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	return false


func _disable_away() -> bool:
	# 沿用 BF 至二岸，改为首岸回送：先实采，再沿边界返回；发车后空舱才点小地图。
	await _panel(254, 46)
	await _leave()
	var w := game.sim.state
	var dirty := _page()
	var initial := game.sim.pollution_page(PAGE)
	if not _check("二区实采 w028 废铁片，沿途吸入 w025 玻璃瓶", not dirty.is_empty()
			and _power().supply == 24 and w.wastes.has(ITEM) and w.wastes.has("w025") and _walk(w.wastes[ITEM].pos)
			and not w.wastes.has(ITEM) and not w.wastes.has("w025") and w.cargo == LOAD):
		print("BL pickup ", w.robot.pos, " ", w.cargo, " ", w.wastes.get(ITEM))
		return false
	var clean := _page()
	var page := game.sim.pollution_page(PAGE)
	print("BL PAGE ", dirty, " -> ", clean, " sample ", initial.samples[33], " -> ", page.samples[33])
	if not _check("页内实测污染下降，底图基线不变", clean != dirty and not clean.is_empty()
			and initial.baseline == page.baseline and page.samples[33] < initial.samples[33]):
		return false
	var cargo := w.cargo.duplicate()
	if not _check("带货沿接缝实走回首岸，机位和已付仓仍在", _cross(1, Vector2.LEFT) and _source()
			and game.sim.state.cargo == cargo and _power().installed.get("position") == _anchor
			and game.sim.state.logistics.depots[0].connected):
		return false
	var cash := game.sim.state.industry.coins
	var materials := game.sim.state.materials.duplicate()
	await _toggle_route()
	var lines: Array = game.sim.snapshot().freight
	if not _check("从工坊选已到访二区为收货区，尚未发车", lines.size() == 1
			and lines[0].source == 1 and lines[0].target == 2 and lines[0].trip.is_empty()):
		print("BL ROUTE ", lines, " tab=", game._workshop.tab)
		return false
	_touch(game._hud.button_rect().get_center())
	var f: Dictionary = game.sim.state.facilities.values()[0]
	if not _check("正式卸料，下一步先发车而非本地加工", f.input == cargo and game.sim.state.cargo.is_empty()
			and _idle(1) and f.input.is_empty() and f.job.is_empty()):
		return false
	await _toggle_route()
	lines = game.sim.snapshot().freight
	print("BL TRIP ", lines, " stock=", materials, " cash=", cash, " site=", _anchor)
	if not _check("停止后续发货，当前车次仍有全程 60 步", lines.size() == 1 and lines[0].target == 0
			and lines[0].trip == {"target": 2, "network": 2, "cargo": cargo, "remaining": 60}):
		return false
	if not _check("空舱点地图到二区，已清页逐值一致，车次、库存和币不变", _travel(2)
			and _page() == clean and game.sim.snapshot().freight == lines
			and game.sim.state.materials == materials and game.sim.state.industry.coins == cash):
		return false
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	var row := SaveManager._read(1, SaveManager.SAVE)
	if not _check("测试主档在途 v40，真实原生废品未再生", SaveManager.is_test_directory()
			and row.schema_version == WorldState.SCHEMA_VERSION and row.schema_version >= 40
			and row.tick == game.sim.state.tick and row.last_wall_time == CLOCK
			and row.level_id == 2 and row.world_seed == SEED_A and row.freight[0].trip.remaining == 60
			and row.power.sites["1"].solar_anchor.x == int(_anchor.x) and row.power.sites["1"].solar_anchor.y == int(_anchor.y)
			and row.water.taken == ["water_-3_26"] and not game.sim.state.wastes.has(ITEM)
			and _exact_disk(CLOCK) and materials == STOCK and cash == 5):
		return false
	print("BL DISK tick=", row.tick, " schema=", row.schema_version, " slot=", SaveManager.active_slot)
	var main := FileAccess.get_sha256(SaveManager.path(DISK[0]))
	var backup := FileAccess.get_sha256(SaveManager.path(DISK[1]))
	if main.is_empty() or backup.is_empty():
		return false
	_ticket = " ".join([SaveManager.directory.get_file(), main, backup, clean])
	return true


func _copy_pair(args: PackedStringArray) -> bool:
	var ids := args[1].split("-")
	if not SaveManager.is_test_directory() or ids.size() != 2 or not ids[0].is_valid_int() \
			or not ids[1].is_valid_int() or int(ids[0]) == OS.get_process_id():
		return false
	var source := "user://tests/" + args[1] + "/"
	for i in 2:
		var origin: String = source + DISK[i]
		var target := SaveManager.path(DISK[i])
		if not FileAccess.file_exists(origin) or FileAccess.file_exists(target) or args[2 + i].length() != 64 \
				or FileAccess.get_sha256(origin) != args[2 + i]:
			return false
		if DirAccess.copy_absolute(origin, target) != OK or FileAccess.get_sha256(target) != args[2 + i]:
			return false
	return true


## 独立在线对照只读原档，不接管槽位，也不把对照当成真人操作。
func _reference(row: Dictionary) -> Dictionary:
	var s := Simulation.new()
	if not s.restore(row).ok or s.snapshot().freight.size() != 1 or s.state.materials != STOCK \
			or s.state.industry.coins != 5 or s.snapshot().freight[0].trip.cargo != LOAD:
		return {}
	var start := s.state.tick
	var f: Dictionary = s.state.facilities.values()[0]
	var events := s.advance_to(start + 59)
	var pending: Array = s.snapshot().freight
	if not _check("同源在线第 59 步仍剩一步，目标场为空", pending.size() == 1 and pending[0].target == 0
			and pending[0].trip.remaining == 1 and pending[0].trip.cargo == LOAD
			and f.input.is_empty() and f.output.is_empty() and f.job.is_empty()
			and not events.any(func(e): return e.type == &"dispatch_arrived")):
		return {}
	var delivered := s.advance_to(start + 60).filter(func(e): return e.type == &"dispatch_arrived")
	print("BL REFERENCE ", delivered, " job=", f.job)
	if not _check("第 60 步只到一车三格，原车退场，拆解预留载荷", delivered.size() == 1
			and delivered[0].tick == start + 60 and delivered[0].payload.source == 1 and delivered[0].payload.target == 2
			and delivered[0].payload.units == 3 and s.snapshot().freight.is_empty()
			and f.input == LOAD and f.job.get("items") == LOAD and f.job.get("remaining") == 59):
		return {}
	return s.snapshot()


func _matched(expected: Dictionary) -> bool:
	var actual := game.sim.snapshot()
	for field in ["tick", "world_seed", "level_id", "waste", "pollution", "water", "facilities", "freight",
			"materials", "power", "regions", "industry", "robot", "cargo"]:
		if not actual.has(field) or actual[field] != expected[field]:
			print("BL mismatch ", field)
			return false
	return true


## 仅接受已知 buff_timer 经正式 JSON 双精度编解码的几个 ULP；其余字段全等。
func _same_second() -> bool:
	var saved := game.sim.snapshot()
	var encoded: Dictionary = JSON.parse_string(JSON.stringify({"timer": saved.buff_timer}, "", true, true))
	if absf(encoded.timer - saved.buff_timer) > 1e-12:
		return false
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	if not _exact_disk(CLOCK + 2):
		return false
	game.free()
	_boot()
	_tap(game._slots.slot_rect(1))
	var current := game.sim.snapshot()
	if current.buff_timer != encoded.timer or absf(current.buff_timer - saved.buff_timer) > 1e-12:
		return false
	print("BL timer delta*1e15=", (current.buff_timer - saved.buff_timer) * 1e15)
	saved.buff_timer = encoded.timer
	return not game._slots.visible and not SaveManager.recovered and SaveManager.active_slot == 1 \
			and SaveManager._active_owner == game.sim.get_instance_id() and current == saved


## 后续切区会正常轮换主备；只在本次全新测试槽留存 8737 步时的原始到账凭据。
func _receipt() -> bool:
	if not _exact_disk(CLOCK + 2):
		return false
	var source := SaveManager.path(SaveManager.SAVE)
	var copy := SaveManager.path("bl_receipt.json")
	if FileAccess.file_exists(copy) or DirAccess.copy_absolute(source, copy) != OK:
		return false
	var digest := FileAccess.get_sha256(copy)
	print("BL RECEIPT ", SaveManager.directory.get_file(), " ", digest)
	return not digest.is_empty() and digest == FileAccess.get_sha256(source)


func _cold(args: PackedStringArray) -> bool:
	if not _check("新进程校验原始主备字节，复制到空隔离槽", _copy_pair(args)):
		return false
	var row := SaveManager._read(1, SaveManager.SAVE)
	if not _check("冷档仍是首岸已停发的一车，目的地、在途余步与水域记录保持",
			not SaveManager._verified(1, SaveManager.SAVE) and row.level_id == 2 and row.world_seed == SEED_A
			and row.last_wall_time == CLOCK and row.water.taken == ["water_-3_26"] and row.freight.size() == 1
			and row.freight[0].source == 1 and row.freight[0].target == 0 and row.freight[0].trip.remaining == 60
			and row.freight[0].trip.target == 2 and row.freight[0].trip.network == 2):
		return false
	var expected := _reference(row)
	if expected.is_empty() or not SaveManager.set_test_time(CLOCK + 2):
		return false
	_boot()
	_tap(game._slots.slot_rect(1))
	await _draw_frame()
	for i in 24:
		if game._slots.offline.phase != &"running":
			break
		game._process(1.0 / 60.0)
	var r: Dictionary = game._slots.offline.report
	var saved := SaveManager._read(1, SaveManager.SAVE)
	print("BL COLD ", game._slots.offline.phase, " tick=", saved.tick, " remote=", r.get("remote_deliveries"))
	if not _check("两秒冷继续恰好交付一次，确认前已落盘", game._slots.offline.phase == &"done"
			and _receipt()
			and r.credited_seconds == 2 and r.remote_deliveries == 1 and r.shipped == 1 and r.processed == 0
			and saved.tick == row.tick + 60 and saved.last_wall_time == CLOCK + 2 and saved.freight.is_empty()):
		return false
	await _draw_frame()
	_tap(game._slots.offline_accept_rect())
	await _draw_frame()
	game._process(0.0)
	if not _check("冷主档与在线车次、区域、库存、工单相符，仍是原采集页", not game._slots.visible
			and not SaveManager.recovered and _matched(expected) and _page() == args[4]):
		return false
	var f: Dictionary = game.sim.state.facilities.values()[0]
	var balance := game.sim.state.materials.duplicate()
	if not _check("加工恰差一步仍无产出，下一步仅得金属二塑料一", _idle(58) and f.output.is_empty()
			and f.job.get("remaining") == 1 and _idle(1) and f.input.is_empty() and f.job.is_empty()
			and f.output == {"metal": 2, "plastic": 1} and game.sim.state.materials == balance):
		return false
	await _workbench()
	await _panel(254, 117)
	await _leave()
	balance.metal += 2
	balance.plastic += 1
	var cash := game.sim.state.industry.coins
	var site: Dictionary = row.power.sites["1"].solar_anchor
	var pos := Vector2(site.x, site.y) + Vector2.ONE * 0.5
	if not _check("实际收取，空舱地图回首岸，旧仓和机位仍在且无重复供电", f.output.is_empty()
			and game.sim.state.materials == balance and _travel(1)
			and game.sim.state.wastes.is_empty() and game.sim.state.logistics.depots[0].connected
			and cash == 5 and balance == {"organic": 22, "metal": 16, "plastic": 9}
			and _power().installed.get("position") == pos and _power().supply == 24 and _power().sites.size() == 1):
		return false
	var water := game.sim.state.water.snapshot()
	if not _check("原西河桶仍已采，水域站未重扣重产", water.taken == ["water_-3_26"]
			and game.sim.state.water.terrain(Vector2i(-3, 26)) == W.SURFACE
			and water.output == {"metal": 1, "plastic": 2} and water == expected.water):
		return false
	if not _check("地图回二区再等 120 步，同秒主档重开全量核对", _travel(2) and _idle(120) and _same_second()):
		return false
	var w := game.sim.state
	var dest: Dictionary = w.facilities.values()[0]
	print("BL FINAL tick=", w.tick, " stock=", w.materials, " cash=", w.industry.coins, " site=", pos)
	return _check("二次回访与同秒重开：车次、工单不重放，两件不重生，无重收或另扣费",
			game.sim.snapshot().freight.is_empty() and _page() == args[4] and not w.wastes.has(ITEM)
			and not w.wastes.has("w025") and dest.input.is_empty() and dest.job.is_empty() and dest.output.is_empty()
			and w.materials == balance and w.industry.coins == cash and w.tick == row.tick + 239)
