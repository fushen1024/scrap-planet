extends "res://tests/test_planet_journey.gd"

## 04.1 / 10.1。由 run_cold_planet_journey.py 串行运行三次，不加入默认回归。
## 选种、换区和继续走主场景触屏；驾驶、采收、交易与治理走正式模拟。只控制隔离钟。
const Habitat := preload("res://data/biome_habitat_rules.gd")
const SEEDS := [1, 7, 17, 42, 99, 137, 233, 997, 2025, 4096, 65535, 104729]
const WORLD := 42
const CLOCK := 1700000000
const DISK := [SaveManager.SAVE, SaveManager.BACKUP]
var _folder := ""
var _receipt := {}
var _targets := {}
var _seen := {}
var _trace_ok := true
var _visits := []
var _plots := {}
var _paid := 0


func _init() -> void:
	_folder = OS.get_environment("COLD_PLANET_HOME").replace("\\", "/").simplify_path()
	var home := OS.get_user_data_dir().replace("\\", "/").simplify_path()
	if not _folder.is_absolute_path() or not home.begins_with(_folder + "/APPDATA/"):
		quit(2)
		return
	SaveManager.use_test_directory()
	call_deferred("_main")


func _main() -> void:
	var args := OS.get_cmdline_user_args()
	var ok := _check(SaveManager.is_test_directory() and not SaveManager.has_save()
		and SaveManager.set_test_time(CLOCK) and not args.is_empty(), "独立空测试目录、固定时钟")
	if ok:
		match args[0]:
			"--measure":
				ok = _measure()
			"--play":
				ok = _play()
			"--cold":
				ok = await _cold(args)
			_:
				ok = false
	if is_instance_valid(game):
		game.free()
	await process_frame
	if ok and failed == 0:
		_receipt.visits = _visits
		var file := FileAccess.open(SaveManager.path("trace.json"), FileAccess.WRITE)
		ok = file != null and file.store_string(JSON.stringify(_receipt, "", true, true))
		if file != null:
			file.close()
	print("COLD_PROFILE ", SaveManager.directory.get_file())
	print("COLD_RESULT pass=", passed, " fail=", failed, " ok=", ok)
	quit(0 if ok and failed == 0 else 1)


## A 取正式完整图；B 只从已抵达的模拟读取。Python 根据阻挡格独立算距离。
func _layout(board: TestMap, station: Vector2, blocked: Array, waste: Array) -> Dictionary:
	var dock := Vector2i(station)
	var rows := {}
	for row in waste:
		var p: Vector2 = row.pos
		if rows.has(row.id) or row.remaining != 1:
			return {}
		rows[row.id] = [row.item_id, p.x, p.y, board.find_path(Vector2i(p), dock, false).size()]
	return {"dock": [dock.x, dock.y], "blocked": blocked, "waste": rows}


func _measure() -> bool:
	var samples := {}
	for code in SEEDS:
		var cfg := ConfigLoader.load_level_config(3, code)
		if cfg.get("world_seed") != code or cfg.level_id != 4 or cfg.map_width != 64 or cfg.map_height != 64:
			return false
		var board := TestMap.new()
		board.setup(64, 64, cfg.blocked_cells)
		var f: Dictionary = cfg.facilities[0]
		for row in cfg.wastes:
			if cfg.item_units[row.item_id] > cfg.cargo_capacity or (not f.accepted_items.is_empty()
					and row.item_id not in f.accepted_items):
				return false
		var layout := _layout(board, f.pos, cfg.blocked_cells, cfg.wastes)
		if not _check(layout.get("waste", {}).size() == 78, "完整配置 04 区可接收清单 %d" % code):
			return false
		samples[str(code)] = layout
	_receipt.samples = samples
	return not SaveManager.has_save()


func _screen(fresh: bool) -> bool:
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	game._audio_enabled = false
	game._vibration_enabled = false
	var slots := game._slots
	var frame := slots.get_transform()
	if fresh:
		_tap_screen(frame * slots.seed_rect(1).get_center())
		for digit in str(WORLD):
			_tap_screen(frame * slots.digit_rect(int(digit)).get_center())
		_tap_screen(frame * slots.seed_confirm_rect().get_center())
	else:
		_tap_screen(frame * slots.slot_rect(1).get_center())
	sim = game.sim
	return not slots.visible and not game._unlock_all and not SaveManager.recovered \
		and SaveManager.active_slot == 1 and SaveManager._active_owner == sim.get_instance_id() \
		and sim.state.world_seed == WORLD and sim.state.generator_version == 2 and _cold_source()


func _cold_source() -> bool:
	for index in range(3, 20):
		if ConfigLoader._levels.has(Vector3i(WORLD, 2, index)):
			print("COLD unexpected full map id=", index + 1, " tick=", sim.state.tick)
			return false
	var id := sim.state.level_id
	if id < 4:
		return true
	var water := sim.state.water
	return water._remote_key == Vector3i(WORLD, 2, id - 1) and water._surface != null \
		and water._surface._raw.is_empty() and water._rows.is_empty() and not water._surface._exposed \
		and not game._view_config.has("terrain_rows")


func _move(id: int) -> bool:
	var w := sim.state
	if sim.unlocked_level < id or not w.cargo.is_empty() or not _cold_source():
		return false
	if w.level_id == id:
		return true
	var hud := game._hud
	var center := Vector2(hud.size.x - hud.MINIMAP_MARGIN - hud.MINIMAP_SIZE * 0.5, 40 + hud.MINIMAP_SIZE * 0.5)
	var previous := int(SaveManager._writes.get(1, 0))
	_tap_screen(hud.get_transform() * center)
	if not hud.is_region_open():
		return false
	_tap_screen(hud.get_transform() * hud.region_rect(id - 1).get_center())
	var disk := SaveManager._read(1, SaveManager.SAVE)
	_visits.append([w.level_id, id, w.tick])
	return not hud.is_region_open() and sim.state.level_id == id and sim.state.tick == w.tick \
		and SaveManager._writes.get(1, 0) == previous + 1 and disk.get("level_id") == id \
		and disk.tick == w.tick and disk.world_seed == WORLD and _cold_source()


## 复用 test_regions 的路径选择、卸货、领取及过闸条件。只旁观每个方向命令的真实事件。
func _step(direction: Vector2) -> void:
	if direction != last_dir:
		var result := sim.submit({"type": &"set_move_input", "payload": {"direction": direction}})
		_trace_ok = _trace_ok and result.ok
		last_dir = direction
	var w := sim.state
	var previous: Vector2 = w.robot.pos
	var before := w.used_capacity()
	var added := 0
	for event in sim.advance_to(w.tick + 1):
		match event.type:
			&"waste_collected":
				var p: Dictionary = event.payload
				var origin: Dictionary = _targets.get(p.waste_id, {})
				var point: Vector2 = p.position
				_trace_ok = _trace_ok and not _seen.has(p.waste_id) and p.quantity == 1 and event.tick == w.tick \
					and origin.get("item_id") == p.item_id and point == origin.get("pos", origin.get("position"))
				_seen[p.waste_id] = [p.item_id, point.x, point.y, event.tick]
				added += w.unit_of(p.item_id)
				items += 1
			&"level_cleared":
				clears += 1
			&"level_gate_reached":
				gates += 1
				final_gate = event.payload.final
				_trace_ok = _trace_ok and event.payload.level_id == w.level_id
			&"planet_restored", &"road_crossed":
				_trace_ok = false
	units += added
	_trace_ok = _trace_ok and w.used_capacity() == before + added
	velocity = w.robot.pos - previous


func _sweep() -> bool:
	var count := 0
	var summary := []
	for id in range(1, 21):
		if not _move(id) or sim.unlocked_level != id:
			print("COLD travel failed ", id, " from ", sim.state.level_id)
			return false
		var w := sim.state
		var f: Dictionary = w.facilities.values()[0]
		_targets = w.wastes.duplicate(true)
		_seen = {}
		if id == 4:
			var blocked := []
			for y in sim.map.height:
				for x in sim.map.width:
					if sim.map.is_cell_blocked(Vector2i(x, y)):
						blocked.append([x, y])
			_receipt.live = _layout(sim.map, f.pos, blocked, w.wastes.values())
			_receipt.collected = _seen
		var start := w.tick
		if not _check(_run_region(id == 20) and _trace_ok and _seen.size() == _targets.size()
				and _seen.size() == items and f.output.is_empty() and f.job.is_empty()
				and sim.unlocked_level == mini(20, id + 1) and _cold_source(),
				"%02d 区逐件收齐、过闸解锁、未升完整图" % id):
			print("COLD land block ", id, " tick=", w.tick, " left=", w.wastes.size(), " trace=", _trace_ok)
			return false
		summary.append([id, start, w.tick, items, loads, gates])
		count += items
	_receipt.land = summary
	if not _move(1):
		return false
	_targets = sim.state.water.finds.duplicate(true)
	_seen = {}
	return _check(count == 1312 and _drain_water() and _trace_ok and _seen.size() == 23
		and sim.state.water.equipment == Water.DEEP and _depleted() and _unfinished(_planet())
		and _planet().remaining == 0 and _cold_source(), "20 区及西水实收，耗尽不误触首达")


func _sell_all() -> bool:
	var w := sim.state
	if w.industry.coins != 0:
		return false
	_receipt.raw = w.materials.duplicate()
	var total := 0
	for i in IndustryRules.MATERIALS.size():
		var id: String = IndustryRules.MATERIALS[i]
		while w.material_count(id) > 0:
			var n := mini(999, w.material_count(id))
			var sold := _command("trade", {"action": "sell", "id": id, "quantity": n})
			total += n * int(IndustryRules.SELL[i])
			if not sold.ok or w.industry.coins != total:
				return false
	_receipt.income = total
	return w.materials.is_empty() and total > 0


func _stock_plot(west: bool, short_one: bool) -> bool:
	var view := sim.query({"kind": "ecology"})
	var plot: Dictionary = view.west_water if west else view
	var key := "west_water" if west else "region_%d" % sim.state.level_id
	if plot.fallback:
		print("COLD profile fallback ", key, " biome=", plot.biome, " actual=", plot.profile)
	if not plot.supported or _plots.has(key) or (short_one and not plot.goals.species.has(BUTTERFLY)):
		print("COLD no valid natural ending for ", key, " profile=", plot.profile)
		return false
	var expected := 0
	var prices := {}
	for row in plot.rows:
		var spec: Dictionary = Habitat.TYPES[row.species]
		var n := int(spec.goal) - int(short_one and row.species == BUTTERFLY)
		if row.price != spec.price or row.goal != spec.goal or row.quantity != 0:
			return false
		expected += n * int(spec.price)
		prices[row.species] = [n, spec.price]
	var before := sim.state.industry.coins
	if not _plant_region(west, BUTTERFLY if short_one else "") or before - sim.state.industry.coins != expected:
		return false
	_plots[key] = {"profile": plot.profile, "fallback": plot.fallback, "prices": prices, "debit": expected}
	_paid += expected
	return true


func _restore_habitats() -> bool:
	if not _sell_all() or not _make_filters(ZONES.size()):
		return false
	var rate := 0
	for i in IndustryRules.BUY.size():
		rate += int(IndustryRules.BUY[i]) * int(IndustryRules.RECIPES.filter.min[i])
	_paid = ZONES.size() * rate
	_receipt.filters = _paid
	for id in range(1, 21):
		if not _move(id):
			return false
		if id not in ZONES and not _stock_plot(false, id == 20):
			return false
		if id == 1 and not _stock_plot(true, false):
			return false
	for zone in ZONES:
		if not _move(zone) or not _install_command():
			return false
	var w := sim.state
	_receipt.plots = _plots
	_receipt.balance = w.industry.coins
	print("COLD ledger income=", _receipt.income, " paid=", _paid, " balance=", w.industry.coins)
	return _plots.size() == 16 and _filters() == 0 and sim.snapshot().ecology.stock.is_empty() \
		and w.industry.coins == _receipt.income - _paid and w.industry.coins > 0 and _cold_source()


func _play() -> bool:
	if not _check(_screen(true) and sim.state.level_id == 1 and sim.unlocked_level == 1 and sim.state.tick == 0
			and sim.state.materials.is_empty() and sim.state.industry.coins == 0 and sim.state.devices.is_empty()
			and sim.state.industry.products.is_empty() and sim.state.water.equipment == 0, "触屏空槽选 42"):
		return false
	if not _sweep() or not _check(_restore_habitats(), "逐区核引种与五枚滤芯实际扣款，并留经营余款"):
		return false
	var wait := int(Habitat.TYPES[BUTTERFLY].period) - 1
	var events := sim.advance_to(sim.state.tick + wait)
	var near := _planet()
	_receipt.before = sim.state.tick
	return _check(not events.any(func(e): return e.type == &"planet_restored")
		and _sole_failure(near, "region_20") and near.regions.region_20.populations[BUTTERFLY] == 3
		and game._save_game() and _cold_source(), "仅差末蝶自然生长一步，未提前通关，保留隔离主备")


func _copy_pair(args: PackedStringArray) -> bool:
	if args.size() != 3:
		return false
	for i in 2:
		var path := _folder.path_join("incoming").path_join(DISK[i])
		var dest := SaveManager.path(DISK[i])
		if args[i + 1].length() != 64 or FileAccess.get_sha256(path) != args[i + 1] \
				or FileAccess.file_exists(dest) or DirAccess.copy_absolute(path, dest) != OK \
				or FileAccess.get_sha256(dest) != args[i + 1]:
			return false
	return true


func _cold(args: PackedStringArray) -> bool:
	if not _check(_copy_pair(args) and _screen(false) and _sole_failure(_planet(), "region_20")
			and sim.state.level_id == ZONES.back() and sim.state.industry.coins > 0
			and FileAccess.get_sha256(SaveManager.path(DISK[0])) == args[1]
			and FileAccess.get_sha256(SaveManager.path(DISK[1])) == args[2],
			"独立进程同钟继续，主备原文无变化，不回退"):
		return false
	var wallet := sim.state.industry.coins
	var due := sim.state.tick + 1
	var hits := sim.advance_to(due).filter(func(e): return e.type == &"planet_restored")
	var report := _planet()
	if not _check(hits.size() == 1 and hits[0].tick == due and report.complete and report.display_basis_points == 10000
			and report.completed_tick == due and report.archive.regions.size() == 21
			and report.archive.regions.region_20.populations[BUTTERFLY] == 4
			and SaveManager.confirm_ending(sim, hits[0]).ok and not SaveManager.confirm_ending(sim, hits[0]).ok
			and _cold_source(), "下一步真首达一次，重复确认失败"):
		return false
	var pin := FileAccess.get_sha256(SaveManager.path(DISK[0]))
	if not _check(pin.length() == 64 and pin == FileAccess.get_sha256(SaveManager.path(DISK[1]))
			and await _boot(false) and _planet().archive == report.archive and _cold_source()
			and FileAccess.get_sha256(SaveManager.path(DISK[0])) == pin
			and FileAccess.get_sha256(SaveManager.path(DISK[1])) == pin, "镜像和同秒主场景重开一致"):
		return false
	_receipt.first = due
	_receipt.mirror = pin
	if not _move(1) or sim.advance_to(due + 30).any(func(e): return e.type == &"planet_restored"):
		return false
	return _check(_command("harvest_fiber", _species("fiber_grass", 3)).ok and _grass() == ROOTS
		and _command("refine_fiber", {"batches": 1}).ok and sim.state.material_count("bio_resin") == 3
		and sim.state.industry.coins == wallet and _depleted() and _planet().complete
		and _planet().archive == report.archive and game._save_game() and _cold_source(),
		"再开经营，采三留六精制三树脂，无原废重生、重复奖励或首达改写")
