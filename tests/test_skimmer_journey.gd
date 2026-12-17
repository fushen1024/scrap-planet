extends "res://tests/test_biome_journey.gd"

## T / 10.1：38157 零资产开局；触控做实物、装机和领奖，移动只沿用正式摇杆。
## 全程不修改地形、角色、库存或机组；离线仅设置隔离档墙钟，并独立逐步对照。
const CLOCK_START := 1700000000
const LAND_REVENUE := {"metal": 30, "plastic": 18, "organic": 24}
const AFTER_COST := {"metal": 23, "plastic": 12, "organic": 22}
const SEA_REVENUE := {"metal": 7, "plastic": 22, "organic": 16}
var casing := ""
var targets := {}
var deep_ids := {}
var expected_goods := {}
var drops := 0
var surface_cells := {}


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/skimmer-journey-" + label + ".png")


func _boat(sim: Simulation = null) -> Dictionary:
	return (game.sim if sim == null else sim).query({"kind": "skimmer"})


func _request(request: Dictionary) -> Dictionary:
	return game.sim.query({"kind": "skimmer_quote", "request": request})


func _reopen() -> bool:
	# 只对照已知 buff_timer JSON 编解码的双精度尾数，不对时间步、船程等做近似。
	var before := game.sim.snapshot()
	var encoded: Dictionary = JSON.parse_string(JSON.stringify(before, "", true, true))
	if absf(before.buff_timer - encoded.buff_timer) > 1e-12:
		return false
	before.buff_timer = encoded.buff_timer
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	_boot()
	_tap(game._slots.slot_rect(2))
	var after := game.sim.snapshot()
	if after != before:
		for key in before:
			if before[key] != after.get(key):
				print("复核差异 ", key, " ", str(before[key]).left(240), " vs ", str(after.get(key)).left(240))
	return not game._slots.visible and not SaveManager.recovered and SaveManager.active_slot == 2 \
			and before == after and after.schema_version == WorldState.SCHEMA_VERSION and after.schema_version >= 30 \
			and FileAccess.get_sha256(source_slot) == source_digest


func _deck() -> bool:
	await _water_menu()
	await _panel(253, 167)
	var panel = game._workshop.get("skimmer")
	return game._workshop.visible and panel != null and panel.active


func _plus(a: Dictionary, b: Dictionary) -> Dictionary:
	var combo := a.duplicate()
	for k in b:
		combo[k] = int(combo.get(k, 0)) + int(b[k])
	return combo


func _start_boat() -> bool:
	_tap(game._slots.slot_rect(1))
	source_slot = SaveManager.path(SaveManager.SAVE)
	if not await _switch_menu():
		return false
	source_digest = FileAccess.get_sha256(source_slot)
	if not _check("保留1号档；新种子38157空手清完36件陆废", not source_digest.is_empty()
			and await _pick_slot(2, SITE_SEED) and await _clear_land()
			and game.sim.state.materials == LAND_REVENUE and game.sim.state.industry.coins == 0):
		return false
	var w := game.sim.state
	await _open_shop()
	await _panel(62, 16)
	await _panel(139, 134)
	await _panel(148, 48)
	await _panel(148, 77)
	await _panel(148, 77)
	var plan: Dictionary = game._workshop.data.preview
	if not _check("手配一金二塑外壳，预览不先扣", plan.get("product") == "casing"
			and plan.cost == {"metal": 1, "plastic": 2} and w.materials == LAND_REVENUE):
		return false
	await _photo("recipe")
	await _panel(240, 134, true)
	if not _check("一次制造只出一件实物外壳", _only_product("casing")
			and w.materials == {"metal": 29, "plastic": 16, "organic": 24}):
		return false
	casing = w.industry.products.keys()[0]
	await _shut()
	if not _walk(W.SHORE) or not w.water.taken.is_empty():
		return false
	for id in w.water.finds:
		var row: Dictionary = w.water.finds[id]
		# 原生件所属作业层独立于机器人形态；沉船上方默认仍可浮航。
		match w.water.find_layer(id):
			W.SURFACE:
				targets[id] = row
				expected_goods = _plus(expected_goods, W.GOODS[row.item_id].materials)
			W.DEEP:
				deep_ids[id] = row
	print("SKIMMER STOCK ", w.tick, " ", casing, " ", targets.size(), " ", deep_ids.size(), " ", expected_goods)
	if not _check("独立按现场水深划分15浅8深，浅水材料精确7金22塑16有机",
			targets.size() == 15 and deep_ids.size() == 8 and expected_goods == SEA_REVENUE):
		return false
	var build := {"action": "build", "casing": casing}
	if not _check("未装浮航不签装船单，已有外壳仍在", _request(build).is_empty() and _only_product("casing")):
		return false
	await _water_menu()
	await _panel(247, 46, true)
	if not _check("只装浮航，未买潜水，未付星币", w.water.equipment == W.SURFACE
			and w.materials == AFTER_COST and w.industry.coins == 0):
		return false
	await _shut()
	var ticket := _request(build)
	if not _check("靠水站后出现正式装艇报价与运输面板", not ticket.is_empty() and await _deck()
			and not _boat().get("installed", true) and _boat().remaining == 15):
		print("缺少实单 ", ticket, " ", _boat())
		return false
	await _photo("entry")
	await _panel(250, 135)
	if not _check("核对页不先消费，品质对应实做外壳", not game._workshop.skimmer.pending.is_empty()
			and game._workshop.skimmer.grade == int(casing.get_slice("/", 1)) and _only_product("casing")):
		return false
	await _panel(80, 135)
	if not _check("取消装配，外壳、材料与海面原状保留", game._workshop.skimmer.pending.is_empty()
			and _only_product("casing") and w.materials == AFTER_COST and w.water.taken.is_empty()):
		return false
	await _panel(250, 135)
	await _panel(250, 135, true)
	var view := _boat()
	print("SKIMMER INSTALL ", w.tick, " ", view.casing, " ", view.dock, " grade=", view.grade)
	if not _check("双触确认只装一艘，消耗唯一指定外壳，默认关闭", view.installed and not view.working
			and view.casing == casing and w.industry.products.is_empty() and view.position == view.dock
			and w.materials == AFTER_COST and _request(build).is_empty()):
		return false
	await _photo("installed")
	await _shut()
	return _check("待命空等120步不出港，重开维持状态", _sim_time(120) and w.water.taken.is_empty()
			and _boat().phase == &"idle" and _reopen() and _boat().installed and not _boat().working)


func _starter() -> bool:
	await _shut()
	await _open_shop()
	await _panel(24, 16)
	await _panel(254, 167)
	var before: bool = game.sim.query({"kind": "power"}).starter_enabled
	await _panel(254, 46)
	await _shut()
	return game.sim.query({"kind": "power"}).starter_enabled != before


func _wet_sum(store: Dictionary) -> int:
	var count := 0
	for k in store:
		count += int(store[k])
	return count


func _melt(store: Dictionary) -> Dictionary:
	var result := {}
	for item in store:
		for i in int(store[item]):
			result = _plus(result, W.GOODS[item].materials)
	return result


func _conservation(sim: Simulation, view: Dictionary) -> bool:
	var w := sim.state
	var wet := w.water
	var box := wet.station
	var collected := {}
	for id in wet.taken:
		if not targets.has(id) or deep_ids.has(id):
			return false
		collected = _plus(collected, W.GOODS[targets[id].item_id].materials)
	var buffered := _plus(_melt(view.cargo), _plus(_melt(box.input), box.output))
	return _plus(AFTER_COST, collected) == _plus(w.materials, buffered) \
			and w.industry.coins == 0 and w.cargo.is_empty() and _wet_sum(view.cargo) <= 1 \
			and _wet_sum(box.input) <= 3 and _wet_sum(box.output) <= 36 and wet.equipment == W.SURFACE


# 逐步对照每个航段：既不斜穿礁石，也不允许静态取货或未靠泊提前卸货。
func _track(sim: Simulation, current: bool) -> bool:
	var w := sim.state
	var old := _boat(sim)
	var n := w.water.taken.size()
	var eligible: bool = targets.has(old.target_id) and not w.water.taken.has(old.target_id)
	var tick := w.tick
	if current:
		_step(Vector2.ZERO)
	else:
		sim.advance_to(tick + 1)
	var now := _boat(sim)
	if now.is_empty() or w.tick != tick + 1 or not _conservation(sim, now):
		print("航行计量不符 ", w.tick, " ", now, " ", w.water.station, " ", w.materials)
		return false
	var delta: Vector2 = now.position - old.position
	if delta.length() > 1.0 / float(now.edge_ticks) + 0.00001 or (delta.x != 0 and delta.y != 0) \
			or not surface_cells.has(Vector2i(now.position.floor())):
		print("非四邻航段 ", old.position, " → ", now.position)
		return false
	if w.water.taken.size() != n:
		var id: String = old.target_id
		if w.water.taken.size() != n + 1 or not old.cargo.is_empty() or not eligible \
				or now.position != targets[id].position or not w.water.taken.has(id) \
				or _wet_sum(now.cargo) != 1 or now.cargo.get(targets[id].item_id) != 1:
			print("拾取异常 ", w.tick, " ", old, " ", now)
			return false
		print("SKIMMER PICK ", w.tick, " ", w.level_id, " ", id, " ", now.position, " ", now.cargo)
	elif not old.cargo.is_empty() and now.cargo.is_empty():
		if now.position != now.dock or old.target_id.is_empty() or drops + 1 != w.water.taken.size():
			print("卸货异常 ", w.tick, " ", old, " ", now)
			return false
		drops += 1
		print("SKIMMER DROP ", w.tick, " ", drops, " ", w.water.station.input, " ", w.water.station.output)
	elif old.cargo != now.cargo:
		return false
	return true


func _track_steps(n: int) -> bool:
	for i in n:
		if not _track(game.sim, true):
			return false
	return true


func _sail_and_wait() -> bool:
	var wet := game.sim.state.water
	for y in 64:
		for x in range(-W.WIDTH, 1):
			if wet.terrain(Vector2i(x, y)) == W.SURFACE:
				surface_cells[Vector2i(x, y)] = true
	if not _check("普通品质每格12步、拾取15步，靠泊点在真实水面", _boat().edge_ticks == 12
			and _boat().pick_ticks == 15 and _boat().grade == 0 and surface_cells.has(Vector2i(_boat().dock.floor()))):
		return false
	if not _check("关闭基础供电只会停岸站，不会替玩家操作", await _starter()
			and not game.sim.query({"kind": "power"}).starter_enabled and await _deck()):
		return false
	await _panel(250, 135, true)
	if not _check("真实开工键双触只启动一次，尚未移动或拾货", _boat().working
			and _boat().position == _boat().dock and wet.taken.is_empty()):
		return false
	await _shut()
	if not _check("第一条水面边只在12步走完，首程未到拾取点", _track_steps(12)
			and _boat().position.distance_to(_boat().dock) == 1.0 and wet.taken.is_empty()):
		return false
	await _photo("outbound")
	if not _check("途中重新选档不回港、不并船、不重派", _reopen() and _boat().working
			and _boat().position.distance_to(_boat().dock) == 1.0):
		return false
	if not _check("第50步仍未取；第51步仅第一只桶在艇内", _track_steps(38)
			and game.sim.state.water.taken.is_empty() and _track_steps(1)
			and _boat().cargo == {"wet_drum": 1} and game.sim.state.water.taken.size() == 1):
		return false
	await _photo("cargo")
	if not _check("带桶重开，前35步不提前卸货，第36步回岸交一件，不入总库", _reopen()
			and _track_steps(35) and game.sim.state.water.station.input.is_empty()
			and _track_steps(1) and drops == 1 and game.sim.state.water.station.input == {"wet_drum": 1}
			and game.sim.state.materials == AFTER_COST):
		return false
	for i in 2000:
		if _boat().phase == &"blocked":
			break
		if not _track_steps(1):
			return false
	var snapshot := game.sim.snapshot()
	print("SKIMMER BLOCK ", snapshot.tick, " ", snapshot.water, " ", snapshot.skimmer)
	if not _check("岸站6格装满3件，第4件原封留艇", drops == 3 and _boat().phase == &"blocked"
			and _boat().position == _boat().dock and _wet_sum(_boat().cargo) == 1
			and _wet_sum(snapshot.water.input) == 3 and snapshot.water.output.is_empty()
			and snapshot.water.taken.size() == 4 and game.sim.state.materials == AFTER_COST):
		return false
	if not await _deck():
		return false
	await _photo("waiting")
	await _shut()
	if not _check("堵仓180步再重开，艇仓、站仓、实物都不丢不多", _track_steps(180) and _reopen()
			and game.sim.snapshot().water == snapshot.water and _boat().phase == &"blocked" and drops == 3):
		return false
	return true


## 本旧地理的导航末点在缝外；过界后的坐标已重锚，不能继续追旧末点。
func _drive_west_edge(target: int) -> bool:
	var hints := game.sim.query({"kind": "directions", "id": target})
	if hints.get("hops", []) != [target] or hints.get("path", []).is_empty():
		return false
	var origin := game.sim.state.level_id
	for point: Vector2 in hints.path:
		for tick in 100:
			var delta: Vector2 = point - game.sim.state.robot.pos
			if delta.length() < 0.075:
				break
			if tick == 99:
				print("接缝前无法到达 ", origin, " → ", target, " ", point, " 从 ", game.sim.state.robot.pos)
				return false
			_step((delta * 4.0).limit_length())
			if game.sim.state.level_id != origin:
				_step(Vector2.ZERO)
				return game.sim.state.level_id == target and game._level_index == target - 1 \
					and game.world_config.get("world_seed") == SITE_SEED \
					and game.sim.query({"kind": "visited"}).has(target)
	return false


func _handoff() -> bool:
	var start := game.sim.snapshot()
	if not _check("驾驶穿过自然边界到二区，水面机仍携第四件，不重开首区第二艘",
			_drive_west_edge(2) and game.sim.state.level_id == 2 and game.sim.snapshot().water == start.water
			and game.sim.snapshot().skimmer == start.skimmer):
		print("越区差异 ", game.sim.snapshot().skimmer, " ", _boat())
		return false
	if not _check("异区不允许代管艇；原艇与货同档重开", _request({"action": "set_working", "working": false}).is_empty()
			and _reopen() and game.sim.snapshot().skimmer == start.skimmer and await _starter()):
		return false
	if not _check("异区恢复供电，首步只启动水站，未提前入库", _track_steps(1)
			and game.sim.query({"kind": "power"}).supply == 96
			and game.sim.state.water.station.job.remaining == 59 and drops == 3):
		print("供电 ", game.sim.state.water.station, " ", game.sim.query({"kind": "power"}))
		return false
	var oracle := Simulation.new()
	if not _check("以同一份真实在制档构造只读对照，不注资不换区", oracle.restore(game.sim.snapshot()).ok
			and oracle.snapshot().water == game.sim.snapshot().water
			and oracle.snapshot().skimmer == game.sim.snapshot().skimmer):
		return false
	var batches := 0
	var elapsed := 0
	var anchor := game.sim.snapshot()
	var maximum := 0
	# 逐步前台对照，直到15件全卸完且有充足时间让最后一批进入等取货状态。
	while elapsed < 9000:
		var old := _wet_sum(oracle.state.water.station.output)
		if not _track(oracle, false):
			return false
		elapsed += 1
		var units := _wet_sum(oracle.state.water.station.output)
		if units > old:
			batches += 1
		maximum = maxi(maximum, units)
		if drops == 15 and elapsed % 30 == 0 and units == 36 and oracle.state.water.station.blocked:
			break
	print("SKIMMER REFERENCE ", anchor.tick, " → ", oracle.state.tick, " ", elapsed, " ", batches, " ", oracle.snapshot().water)
	if not _check("逐步对照已逐件真取真交15件，实箱36满，另三件完整滞留", drops == 15 and maximum == 36
			and elapsed == 7140 and batches == 10 and oracle.state.tick == anchor.tick + 7140
			and _boat(oracle).cargo.is_empty() and _boat(oracle).remaining == 0
			and oracle.state.water.station.blocked and _wet_sum(oracle.state.water.station.output) == 36
			and _wet_sum(oracle.state.water.station.input) == 3 and _conservation(oracle, _boat(oracle))):
		return false
	if not _check("对照与原槽隔离，原艇仍在等待，原库存与进度未变",
			anchor == game.sim.snapshot() and _boat().phase == &"blocked"):
		return false
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	_boot()
	var wall := CLOCK_START + int(elapsed / 30.0)
	if not SaveManager.set_test_time(wall):
		return false
	_tap(game._slots.slot_rect(2))
	await _draw_frame()
	var ui = game._slots.offline
	if not _check("同槽真实回访，候选按对照的秒数推进", ui.phase == &"running" and ui.total_ticks == elapsed):
		return false
	var calls := 0
	while ui.phase == &"running" and calls < 20000:
		game._process(1.0 / 60.0)
		calls += 1
	await _draw_frame()
	if not _check("限次泵完候选，提交后才报到货", ui.phase == &"done" and ui.completed_ticks == elapsed):
		return false
	var r: Dictionary = ui.report
	print("SKIMMER REPORT ", game.sim.state.tick, " ", r)
	if not _check("报告只记真实处理，不代领、不售货、不计作总库运输", r.processed == batches
			and r.shipped == 0 and r.sold == 0 and r.coin_delta == 0 and r.material_delta.is_empty()
			and r.product_delta.is_empty() and r.credited_seconds * 30 == elapsed):
		return false
	await _photo("report")
	_tap(game._slots.offline_next_rect())
	await _draw_frame()
	if not _check("水面明细单列本次11件捞取和12件交岸，第一件来自离线前艇仓",
			ui.page == 1 and r.get("skimmer_collected") == 11 and r.get("skimmer_unloaded") == 12):
		return false
	await _photo("detail")
	var now := game.sim.snapshot()
	var expected := oracle.snapshot()
	if not _check("同源离线和逐步前台，码头、路径进度、拾取记录及库存逐项一致",
			expected.tick == now.tick and expected.water == now.water and expected.skimmer == now.skimmer
			and expected.materials == now.materials and game.sim.state.materials == AFTER_COST and game.sim.state.level_id == 2):
		print("台账差异 ", now.water, " ", now.skimmer, " 对照 ", expected.skimmer)
		return false
	var disk: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE)))
	if not _check("报告关闭前已落盘，实槽时钟、机组和岸站实物与前台对照一致", disk.last_wall_time == wall
			and disk.tick == expected.tick and disk.skimmer == JSON.parse_string(JSON.stringify(expected.skimmer))
			and disk.water == JSON.parse_string(JSON.stringify(expected.water))):
		return false
	_tap(game._slots.offline_accept_rect())
	await _draw_frame()
	game._process(90.0)
	if not _check("报告后首帧大间隔和同秒重开不重复取货卸货", game.sim.state.tick == now.tick and _reopen()
			and game.sim.snapshot().water == expected.water and game.sim.snapshot().skimmer == expected.skimmer):
		return false
	return true


func _back_to_shore() -> bool:
	return _walk(W.SHORE) and game.sim.state.water.station_access(game.sim.state.robot.pos) \
		and game.sim.state.robot.pos.distance_to(W.SHORE) <= 0.1


func _withdraw() -> bool:
	if not _check("由实路回首区，15浅已取、8深仍在，靠岸前未代领", _drive_west_edge(1)
			and game.sim.state.water.taken.size() == 15 and _boat().remaining == 0
			and game.sim.state.materials == AFTER_COST and _back_to_shore() and _sim_time(90)):
		return false
	var w := game.sim.state
	var wet := w.water
	var box := wet.station
	for id in deep_ids:
		if wet.taken.has(id):
			return false
	if not _check("原地等90步未绕过36份仓限；湿站另有三件待拆", _wet_sum(box.output) == 36
			and box.output == {"metal": 6, "plastic": 18, "organic": 12}
			and box.input == {"wet_drum": 1, "wet_net": 2} and box.blocked and _conservation(game.sim, _boat())):
		return false
	var first: Dictionary = box.output.duplicate()
	await _water_menu()
	await _photo("packed")
	await _panel(249, 114, true)
	if not _check("第一轮双触手取恰36份，输入未被抢先清空", box.output.is_empty()
			and _wet_sum(box.input) == 3 and w.materials == _plus(AFTER_COST, first)):
		return false
	await _shut()
	if not _check("恢复供电下完整59步无出料，第60步另得9份", _sim_time(59)
			and box.output.is_empty() and _sim_time(1) and box.input.is_empty()
			and box.output == {"metal": 1, "plastic": 4, "organic": 4} and _plus(first, box.output) == SEA_REVENUE):
		return false
	await _water_menu()
	await _photo("tail")
	await _panel(249, 114, true)
	await _panel(249, 114)
	await _shut()
	if not _check("第二轮9份仅入账一次，7金22塑16有机合计45，星币仍0", w.materials == _plus(AFTER_COST, SEA_REVENUE)
			and box.output.is_empty() and box.input.is_empty() and w.industry.coins == 0):
		return false
	if not _check("同一存档回访不造新船、不重取，原一号档不动", _reopen() and _sim_time(300)
			and _conservation(game.sim, _boat()) and _boat().remaining == 0
			and _boat().position == _boat().dock and game.sim.state.water.taken.size() == 15
			and game.sim.state.materials == {"metal": 30, "plastic": 34, "organic": 38}
			and FileAccess.get_sha256(source_slot) == source_digest and await _deck()):
		return false
	await _photo("final")
	print("SKIMMER FINAL ", game.sim.state.tick, " ", game.sim.state.water.taken.size(), " ", game.sim.state.materials)
	return true


func _renewable_story() -> void:
	_finished = await _start_boat() and await _sail_and_wait() and await _handoff() and await _withdraw()
