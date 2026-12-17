extends "res://tests/test_regions.gd"

## BU / 03.3：通过 tests/run_program_depot.py 用三个独立进程验收同一条本地仓线路。
## 走主场景开档、地图与工坊触控，继承真实移动/卸料指令。只设置测试钟，不写人物、资源或解锁。
const SEED_A := 38157
const CLOCK := 1700000000
const DISK := [SaveManager.SAVE, SaveManager.BACKUP]
const SITE := Vector2(8.5, 48.5)
const BASE := Vector2(8.5, 26.5)
const PRICE := 24
const TRIP := 144
const LOAD := {"metal": 2}
const PAID := {"organic": 107, "metal": 98, "plastic": 72}
const FINAL := {"organic": 107, "metal": 99, "plastic": 72}
var game: GameRoot
var passed := 0
var failed := 0
var ticket := ""


func _init() -> void:
	var profile := OS.get_environment("BU_DEPOT_ROOT").replace("\\", "/").simplify_path()
	var user := OS.get_user_data_dir().replace("\\", "/").simplify_path()
	if not profile.is_absolute_path() or not user.begins_with(profile + "/"):
		quit(2)
		return
	SaveManager.use_test_directory()
	print("BU_PROFILE ", SaveManager.directory.get_file())
	call_deferred("_go")
	create_timer(40.0).timeout.connect(func(): quit(2))


func _check(tag: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("[PASS] " if ok else "[FAIL] ", tag)
	return ok


func _boot() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	game._audio_enabled = false
	game._vibration_enabled = false


func _frame() -> void:
	await process_frame
	await process_frame


func _tap(p: Vector2) -> void:
	var e := InputEventScreenTouch.new()
	e.position = (game._slots if game._slots.visible else game._hud).get_transform() * p
	e.pressed = true
	game._input(e)
	e.pressed = false
	game._input(e)


func _travel(id: int) -> bool:
	var hud := game._hud
	var tick := game.sim.state.tick
	_tap(Vector2(hud.size.x - hud.MINIMAP_MARGIN - hud.MINIMAP_SIZE * 0.5, 40 + hud.MINIMAP_SIZE * 0.5))
	if not hud.is_region_open():
		return false
	_tap(hud.region_rect(id - 1).get_center())
	return not hud.is_region_open() and game.sim.state.level_id == id and game.sim.state.tick == tick


func _panel(x: int, y: int) -> void:
	_tap(game._workshop._origin() + Vector2(x, y))
	await _frame()


func _logistics() -> bool:
	_tap(game._hud.workshop_rect().get_center())
	await _frame()
	await _panel(192, 16)
	await _panel(147, 16)
	return game._workshop.visible and game._workshop.tab == 8


## 不调用 TestMap.find_path 或读取 quote.path 来求距离，用原始阻挡格独立核四邻域最短路。
func _bfs(cfg: Dictionary, start: Vector2i) -> Dictionary:
	var closed := {}
	for p in cfg.blocked_cells:
		closed[Vector2i(int(p[0]), int(p[1]))] = true
	var costs := {start: 0}
	var frontier := [start]
	var i := 0
	while i < frontier.size():
		var current: Vector2i = frontier[i]
		i += 1
		for delta in [Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN, Vector2i.RIGHT]:
			var cell: Vector2i = current + delta
			if cell.x < 0 or cell.x >= cfg.map_width or cell.y < 0 or cell.y >= cfg.map_height:
				continue
			if closed.has(cell) or costs.has(cell):
				continue
			costs[cell] = int(costs[current]) + 1
			frontier.append(cell)
	return costs


func _valid(q: Dictionary) -> bool:
	if q.get("price") != PRICE or q.get("path", []).size() != PRICE + 1:
		return false
	var dist := _bfs(game.world_config, Vector2i(BASE))
	if q.path[0] != BASE or q.path.back() != SITE or BASE.distance_to(SITE) != 22.0:
		return false
	for i in q.path.size():
		var p: Vector2 = q.path[i]
		if p.floor() + Vector2(0.5, 0.5) != p or dist.get(Vector2i(p), -1) != i:
			return false
		if i > 0 and p.distance_to(q.path[i - 1]) != 1.0:
			return false
	return true


func _station() -> Dictionary:
	return sim.state.facilities.values()[0]


func _drive(target: Vector2) -> bool:
	grid.region = Rect2i(0, 0, sim.map.width, sim.map.height)
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	grid.update()
	for y in sim.map.height:
		for x in sim.map.width:
			var p := Vector2i(x, y)
			grid.set_point_solid(p, sim.map.is_cell_blocked(p))
	if not _walk(target, 0.13):
		return false
	_step(Vector2.ZERO)
	game._update_camera(true)
	return sim.state.robot.pos.distance_to(target) < 0.25


func _sale(action: String, amount: int) -> bool:
	var before := sim.state.industry.coins
	var metal := sim.state.material_count("metal")
	var result := sim.submit({"type": "trade", "payload": {"action": action, "quantity": amount, "id": "metal"}})
	if not result.ok:
		return false
	game._dispatch_events(result.events)
	var delta := amount if action == "buy" else -amount
	return sim.state.material_count("metal") == metal + delta \
			and sim.state.industry.coins == before - delta * (10 if delta > 0 else 3)


func _build(q: Dictionary) -> bool:
	if not _check("绕障 22 格直距，独立 BFS 核 24 个四邻步和 24 币", _valid(q) and _drive(q.path[PRICE - 1])):
		return false
	await _frame()
	var old := sim.snapshot()
	var money := sim.state.industry.coins
	var metals := sim.state.material_count("metal")
	var plastic := sim.state.material_count("plastic")
	if not _check("打开工坊物流页", await _logistics()):
		return false
	await _panel(82, 131)
	var screen := game.get_canvas_transform() * (SITE * WorldView.TILE)
	var point := game._hud.get_transform().affine_inverse() * screen
	_tap(point)
	await _frame()
	print("BU site=", SITE, " local=", point, " pos=", sim.state.robot.pos, " prompt=", game._hud.layout_prompt)
	if not _check("正式地图选址，预览扣零", game._placing and game._hud.layout_confirm_drawn
			and game._pending_layout.get("payload", {}).get("position") == SITE
			and game._hud.layout_prompt.contains("接线另付 24 币")
			and game._world_view.layout_preview == q and sim.snapshot() == old):
		return false
	_tap(game._hud.confirm_rect().get_center())
	await _frame()
	if not _check("放置只扣 3 金属 2 塑料，未接线", sim.state.logistics.depots.size() == 1
			and not sim.state.logistics.depots[0].connected
			and sim.state.industry.coins == money and sim.state.material_count("metal") == metals - 3
			and sim.state.material_count("plastic") == plastic - 2):
		return false
	await _panel(284, 15)
	return not game._workshop.visible


func _fund() -> bool:
	if not _drive(BASE):
		return false
	var f := _station()
	if not sim.state.cargo.is_empty():
		if not sim.submit({"type": "unload_cargo", "payload": {"facility_id": f.id}}).ok:
			return false
	for i in 600:
		if f.input.is_empty() and f.job.is_empty() and f.output.is_empty():
			break
		_step(Vector2.ZERO)
		if not f.output.is_empty() and not sim.submit({"type": "collect_output", "payload": {"facility_id": f.id}}).ok:
			return false
	print("BU before sale ", sim.state.materials, " wallet=", sim.state.industry.coins)
	return f.input.is_empty() and f.job.is_empty() and f.output.is_empty() and sim.state.cargo.is_empty() \
		and sim.state.material_count("metal") == 127 and sim.state.industry.coins == 0 \
		and _sale("sell", 30) and _sale("buy", 1) and sim.state.materials == PAID and sim.state.industry.coins == 80


func _connect(placement: Dictionary) -> bool:
	if not _check("沿途所捡如数结算，实卖富余金属后买回一份，库存 98", _fund() and await _logistics()):
		return false
	var quote := sim.query({"kind": "route", "index": 0})
	var before := sim.snapshot()
	var digest := _pair()
	var money := sim.state.industry.coins
	await _panel(230, 131)
	if not _check("同路再报价，地图、HUD、命令一致", _valid(quote) and quote.path == placement.path
			and game._hud.layout_confirm_drawn and game._hud.layout_prompt.contains("24 格 · 24 币")
			and game._pending_layout.get("payload") == quote and game._world_view.layout_preview == quote
			and sim.snapshot() == before):
		return false
	_tap(game._hud.cancel_rect().get_center())
	await _frame()
	if not _check("取消不接线，不改全快照或磁盘", not game._placing and sim.snapshot() == before
			and _pair() == digest and digest.size() == 2):
		return false
	if not await _logistics():
		return false
	await _panel(230, 131)
	if not _check("重复拉起同价，确认前不扣款", game._pending_layout.get("payload") == quote
			and game._hud.layout_confirm_drawn and sim.snapshot() == before):
		return false
	_tap(game._hud.confirm_rect().get_center())
	await _frame()
	var d: Dictionary = sim.state.logistics.depots[0]
	var paid := sim.snapshot()
	var again := sim.submit({"type": "connect_depot", "payload": quote})
	print("BU payment ", money, "->", sim.state.industry.coins, " tick=", sim.state.tick, " cells=", d.path.size() - 1)
	if not _check("触控确认一笔；重放拒绝，不多扣一币", d.connected and d.path == quote.path and not again.ok
			and again.code == &"quote_changed" and sim.snapshot() == paid
			and sim.state.industry.coins == money - PRICE and _exact_disk(CLOCK)
			and _archive("bu_paid.json")):
		return false
	await _panel(284, 15)
	return not game._workshop.visible


func _exact_disk(clock: int) -> bool:
	var data := sim.snapshot()
	data.saved_at = clock
	data.last_wall_time = clock
	return SaveManager.is_test_directory() and SaveManager.active_slot == 1 and not SaveManager.recovered \
		and SaveManager._active_owner == sim.get_instance_id() \
		and FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) == JSON.stringify(data, "", true, true).sha256_text()


## 保存时截取正式主档原文，避免后续切图轮换覆盖接线、离线待入库两个中间检查点。
func _archive(name: String) -> bool:
	var source := SaveManager.path(SaveManager.SAVE)
	var target := SaveManager.path(name)
	if FileAccess.file_exists(target) or DirAccess.copy_absolute(source, target) != OK:
		return false
	var digest := FileAccess.get_sha256(source)
	print("BU_RAW ", name, " ", digest)
	return digest.length() == 64 and digest == FileAccess.get_sha256(target)


func _pair() -> Array:
	var pair := []
	for name in DISK:
		var digest := FileAccess.get_sha256(SaveManager.path(name))
		if digest.length() != 64:
			return []
		pair.append(digest)
	return pair


func _arrivals(events: Array) -> Array:
	return events.filter(func(e): return e.type == &"freight_arrived")


func _hold() -> bool:
	var w := sim.state
	var f := _station()
	var d: Dictionary = w.logistics.depots[0]
	if not w.wastes.has("w062"):
		return false
	var p: Vector2 = w.wastes.w062.pos
	if not _check("真实走到四区 w062，带回金属废件", _drive(Vector2(p.floor()) + Vector2(0.5, 0.5)) and _drive(BASE)
			and not w.wastes.has("w062") and w.cargo == {"scrap_metal": 1}
			and sim.submit({"type": "unload_cargo", "payload": {"facility_id": f.id}}).ok):
		print("BU cargo=", w.cargo, " left=", w.wastes.has("w062"))
		return false
	for i in 200:
		if not d.packet.is_empty():
			break
		_step(Vector2.ZERO)
	print("BU issue ", w.tick, " packet=", d.packet, " remaining=", d.remaining, " stock=", w.materials)
	if not _check("拆解恰得金属 2；整包离场，耗时 24×6", d.packet == LOAD and d.remaining == TRIP and not d.blocked
			and w.tick == 26143
			and w.cargo.is_empty() and f.output.is_empty() and f.input.is_empty() and f.job.is_empty()
			and w.materials == PAID and w.industry.coins == 56):
		return false
	var events := sim.advance_to(w.tick + TRIP - 1)
	if not _check("尚余一步不预支；真实地图回三区时包不跨区", d.remaining == 1 and _arrivals(events).is_empty()
			and _travel(3) and sim.snapshot().regions["4"].depots[0].remaining == 1):
		return false
	events = sim.advance_to(sim.state.tick + 1)
	print("BU blocked ", sim.state.tick, " ", sim.snapshot().regions["4"].depots)
	return _check("仅空一份，剩余 0 后两份皆停在四区待入库", _arrivals(events).is_empty() and _blocked())


func _blocked() -> bool:
	var live: WorldState = sim._remote.running.get("4")
	if live == null or sim.state.level_id != 3 or sim.state.materials != PAID:
		return false
	var d: Dictionary = live.logistics.depots[0]
	return d.blocked and d.remaining == 0 and d.connected and d.packet == LOAD \
		and sim.state.industry.coins == 56 and live.facilities.values()[0].output.is_empty() \
		and sim.snapshot().regions["4"].depots[0].packet == LOAD and not live.wastes.has("w062")


func _seal(stage: String, clock: int) -> bool:
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	if not _exact_disk(clock):
		return false
	var pair := _pair()
	if pair.size() != 2:
		return false
	ticket = " ".join([stage, SaveManager.directory.get_file()] + pair)
	return true


func _prepare() -> bool:
	if not SaveManager.set_test_time(CLOCK) or SaveManager.has_save():
		return false
	_boot()
	_tap(game._slots.seed_rect(1).get_center())
	for digit in str(SEED_A):
		_tap(game._slots.digit_rect(int(digit)).get_center())
	_tap(game._slots.seed_confirm_rect().get_center())
	sim = game.sim
	if not _check("38157 空档，无注入或跳关", sim.state.world_seed == SEED_A and not game._unlock_all and sim.state.tick == 0
			and sim.state.materials.is_empty() and sim.state.industry.coins == 0 and sim.unlocked_level == 1):
		return false
	for id in [1, 2, 3]:
		if not _check("清空第 %d 区自然解锁，空舱点图换区" % id, _run_region(false)
				and sim.unlocked_level == id + 1 and _travel(id + 1)):
			return false
		print("BU cleared ", id, " items=", items, " tick=", sim.state.tick, " stock=", sim.state.materials)
	if not _check("程序区 4 原生，盐和工厂正确", sim.state.level_id == 4 and sim.state.seed_value == 1803844358
			and sim.state.initial_waste_count == 78 and _station().pos == BASE and sim.state.logistics.depots.is_empty()):
		return false
	var q := sim.query({"kind": "placement", "position": SITE})
	if not await _build(q) or not await _connect(q) or not _hold():
		return false
	return _check("剩余 0 全包堵塞随正式主备落盘", _seal("--cold", CLOCK))


func _copy_pair(args: PackedStringArray) -> bool:
	var ids := args[1].split("-")
	if not SaveManager.is_test_directory() or ids.size() != 2 or not ids[0].is_valid_int() \
			or not ids[1].is_valid_int() or int(ids[0]) == OS.get_process_id():
		return false
	var src := "user://tests/" + args[1] + "/"
	for i in 2:
		var origin: String = src + DISK[i]
		var to := SaveManager.path(DISK[i])
		if not FileAccess.file_exists(origin) or FileAccess.file_exists(to) or args[2 + i].length() != 64 \
				or FileAccess.get_sha256(origin) != args[2 + i]:
			return false
		if DirAccess.copy_absolute(origin, to) != OK or FileAccess.get_sha256(to) != args[2 + i]:
			return false
	return true


func _cold(args: PackedStringArray) -> bool:
	if not _check("第二进程只复制主备原字节，SHA 逐一相符", _copy_pair(args) and SaveManager.set_test_time(CLOCK + 2)):
		return false
	var row := SaveManager._read(1, SaveManager.SAVE)
	var backup := SaveManager._read(1, SaveManager.BACKUP)
	if not _check("主备差一步，未从热缓存接管", not SaveManager._verified(1, SaveManager.SAVE)
			and backup.tick + 1 == row.tick and backup.regions["4"].depots[0].remaining == 1
			and backup.regions["4"].depots[0].packet == row.regions["4"].depots[0].packet):
		return false
	# JSON 数字是浮点；直接逐项核数量，不用 live int 字典和 JSON float 字典做深比较。
	var packet: Dictionary = row.regions["4"].depots[0].packet
	if not _check("冷读三区，四区 0 步未入库全包和源记录仍在", row.get("level_id") == 3 and row.world_seed == SEED_A
			and row.schema_version == WorldState.SCHEMA_VERSION and row.last_wall_time == CLOCK
			and row.regions["4"].depots[0].remaining == 0 and packet.size() == 1 and packet.metal == 2):
		return false
	_boot()
	_tap(game._slots.slot_rect(1).get_center())
	await _frame()
	for i in 24:
		if game._slots.offline.phase != &"running":
			break
		game._process(1.0 / 60.0)
	var report: Dictionary = game._slots.offline.report
	var disk := SaveManager._read(1, SaveManager.SAVE)
	print("BU offline tick=", disk.tick, " blockers=", report.blockers)
	if not _check("2 秒冷结算后仍未到货，原堵包未变", game._slots.offline.phase == &"done"
			and report.credited_seconds == 2 and report.shipped == 0 and report.local_deliveries == 0
			and report.remote_deliveries == 0 and disk.tick == row.tick + 60 and disk.last_wall_time == CLOCK + 2
			and disk.regions["4"].depots == row.regions["4"].depots and disk.materials == row.materials
			and disk.industry.coins == row.industry.coins and _archive("bu_offline.json")):
		return false
	if not _check("离线报告准确指出四区仓位，不虚报收支", report.material_delta.is_empty()
			and report.coin_delta == 0 and report.blockers.size() == 1 and report.blockers[0].place == "4区物流仓"
			and report.blockers[0].reason == "总库位不足" and report.blockers[0].action == "消耗库存原料"):
		return false
	await _frame()
	_tap(game._slots.offline_accept_rect().get_center())
	await _frame()
	game._process(0.0)
	sim = game.sim
	if not _check("主档正常接管，堵塞可推导，不回退备份", not SaveManager.recovered and not game._slots.visible
			and SaveManager._active_owner == sim.get_instance_id() and sim.state.tick == disk.tick and _blocked()):
		return false
	var money := sim.state.industry.coins
	var events := sim.advance_to(sim.state.tick + TRIP)
	if not _check("再等一个运距仍保留整包，余额不动", _arrivals(events).is_empty() and _blocked()):
		return false
	if not _check("只实卖一份金属，库存 98→97、钱包 +3，未偷跑", _sale("sell", 1) and sim.state.material_count("metal") == 97
			and sim.snapshot().regions["4"].depots[0].packet == LOAD):
		return false
	var due := sim.state.tick + 1
	var arrived := _arrivals(sim.advance_to(due))
	print("BU release ", arrived, " stock=", sim.state.materials, " wallet=", sim.state.industry.coins)
	if not _check("下一步仅四区 0 号仓到货一次，97+2=99", due == 26492 and arrived.size() == 1 and arrived[0].tick == due
			and arrived[0].payload.level_id == 4 and arrived[0].payload.index == 0 and arrived[0].payload.materials == LOAD
			and sim.state.materials == FINAL and sim.state.industry.coins == money + 3
			and sim.snapshot().regions["4"].depots[0].packet.is_empty()):
		return false
	if not _check("再等 144 步无重发，点图回四区仍同一条线路", _arrivals(sim.advance_to(due + TRIP)).is_empty()
			and _travel(4) and _delivered()):
		return false
	return _check("正式暂停将只到货一次的状态写回主档", _seal("--verify", CLOCK + 2))


func _delivered() -> bool:
	var w := sim.state
	if w.level_id != 4 or w.world_seed != SEED_A or w.logistics.depots.size() != 1 or w.materials != FINAL:
		return false
	var d: Dictionary = w.logistics.depots[0]
	return d.pos == SITE and d.connected and not d.blocked and d.packet.is_empty() and d.remaining == 0 \
		and _valid({"price": PRICE, "path": d.path}) and w.industry.coins == 59 \
		and not w.wastes.has("w062") and _station().output.is_empty()


func _verify(args: PackedStringArray) -> bool:
	if not _check("第三进程复制第二份主备字节并校验", _copy_pair(args) and SaveManager.set_test_time(CLOCK + 2)):
		return false
	var row := SaveManager._read(1, SaveManager.SAVE)
	var pair := _pair()
	_boot()
	_tap(game._slots.slot_rect(1).get_center())
	await _frame()
	sim = game.sim
	if not _check("同秒重开 0 结算，原生垃圾不复活、不重收费", not game._slots.visible and not SaveManager.recovered and _delivered()
			and row.tick == sim.state.tick and row.last_wall_time == CLOCK + 2 and row.depots[0].packet.is_empty()
			and SaveManager._active_owner == sim.get_instance_id() and not game._unlock_all
			and JSON.parse_string(JSON.stringify(sim.snapshot().industry, "", true, true)) == row.industry
			and JSON.parse_string(JSON.stringify(sim.snapshot().materials, "", true, true)) == row.materials):
		return false
	var receipts := _arrivals(sim.advance_to(sim.state.tick + TRIP))
	print("BU final tick=", sim.state.tick, " stock=", sim.state.materials, " coins=", sim.state.industry.coins)
	return _check("再等一轮库存与钱包不变，0 重复到货，主备原样", receipts.is_empty()
			and _delivered() and _pair() == pair and pair.size() == 2)


func _go() -> void:
	var args := OS.get_cmdline_user_args()
	var ok := false
	if args.size() == 1 and args[0] == "--prepare":
		ok = await _prepare()
	elif args.size() == 4 and args[0] == "--cold":
		ok = await _cold(args)
	elif args.size() == 4 and args[0] == "--verify":
		ok = await _verify(args)
	if is_instance_valid(game):
		game.free()
	await process_frame
	print("BU total=", passed, " failed=", failed, " ok=", ok)
	if ok and not ticket.is_empty():
		print("BU_NEXT ", ticket)
	quit(0 if ok and failed == 0 else 1)
