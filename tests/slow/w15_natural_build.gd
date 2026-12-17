extends SceneTree

## Opt-in W15: actual two-sided building/operation after the verified v3 natural opening.
const VERSION := 3
const SEED := 38157
const INITIAL_SHA := "c917549bec76c556920a8a8e50a00f1c890956c90c7ceeb4caea3dff35a3dc76"
const SIZE := Vector2i(2048, 1024)
const CLOCK := 1700000000
const E := preload("res://data/industry_rules.gd")
const GRASS := "fiber_grass"

var sim: Simulation
var yes := 0
var no := 0
var witness_east := 0
var witness_deposit := 0
var built: Dictionary = {}
var crosses_seen: Dictionary = {}


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or args[0] not in ["--verify-input", "--build"]:
		_refuse("expected --verify-input or --build", 2)
		return
	var qa := OS.get_environment("W15_QA_ROOT").replace("\\", "/").simplify_path().trim_suffix("/")
	var project := ProjectSettings.globalize_path("res://").simplify_path().trim_suffix("/")
	var user_data := OS.get_user_data_dir().replace("\\", "/").simplify_path()
	if not qa.is_absolute_path() or not DirAccess.dir_exists_absolute(qa) or qa == project \
			or qa.begins_with(project + "/") or not user_data.begins_with(qa + "/profile/"):
		_refuse("use a new QA root outside the project with a private Godot user directory", 2)
		return
	var source := qa.path_join("verified-initial.json")
	var raw := FileAccess.get_file_as_string(source)
	if raw.sha256_text() != INITIAL_SHA:
		_refuse("not the byte-exact 38157 QA initial checkpoint", 1)
		return
	var data = JSON.parse_string(raw)
	sim = Simulation.new()
	var ok: bool = data is Dictionary and data.get("schema_version") == 42 and sim.restore(data).ok
	if not _check("immutable natural 38157 checkpoint verified", ok and sim.state.level_id == 1 \
			and sim.state.tick == 68126 and sim.state.world_seed == SEED and sim.state.generator_version == VERSION \
			and sim.state.world_size == SIZE and sim.state.visited == {1: true} and sim.state.industry.coins == 10):
		quit(1)
		return
	if args[0] == "--verify-input":
		print("W15 INPUT VERIFIED ", INITIAL_SHA, " tick=", sim.state.tick, "; no saves written")
		quit(0)
		return
	SaveManager.use_test_directory()
	SaveManager.set_test_time(CLOCK)
	if not SaveManager.is_test_directory():
		_refuse("test save directory not selected", 2)
		return
	ok = _build_both()
	if FileAccess.get_sha256(source).to_lower() != INITIAL_SHA:
		_refuse("input checkpoint changed during execution", 1)
		return
	print("W15 TOTAL ", yes, " passed; ", no, " failed")
	quit(0 if ok and yes == 20 and no == 0 else 1)


func _refuse(reason: String, code: int) -> void:
	print("W15 REFUSED: ", reason)
	quit(code)


func _witness_capture(events: Array) -> void:
	for e in events:
		if e.type == &"device_collected" or e.type == &"device_deposit":
			if e.payload.level_id == 2:
				witness_east += int(e.type == &"device_collected")
				witness_deposit += int(e.type == &"device_deposit")


func _cross_witness(target_id: int, target_column: int) -> bool:
	var geo := sim.state.water.geo
	if not _global_walk(Vector2i(target_column, geo.absolute(2, Vector2i(0, 5)).y), false):
		return false
	return sim.state.level_id == target_id and sim.state.visited.has(target_id)


func _siting(id: int, action: String) -> Dictionary:
	var xr := range(58, 47, -1) if id == 1 else range(2, 14)
	var ys := [8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 34, 36, 38, 40, 42, 44, 46, 48, 50, 52, 54, 56]
	for x in xr:
		for y in ys:
			var p := Vector2(x + 0.5, y + 0.5)
			var q: Dictionary
			if action == "move_facility":
				q = sim.query({"kind": "relocation", "position": p, "target": "facility", "index": 0})
			else:
				q = sim.query({"kind": "field_station_quote", "request": {"action": "build", "position": p}})
			if not q.is_empty():
				return q
	return {}


func _establish(id: int) -> bool:
	var ge := sim.state.water.geo
	var before := sim.snapshot()
	var offer := _siting(id, "move_facility")
	if not _check("center %d real ordinary base quote, read-only and free without lines" % id,
			not offer.is_empty() and offer.price == 0 and sim.snapshot() == before):
		return false
	if not _check("center %d applies legitimate occupied-area checked change" % id,
			_cmd("move_facility", offer).ok and _base().pos == offer.position):
		return false
	var pos := ge.absolute(id, Vector2i(offer.position.floor()))
	var near := pos.x if id == 2 else SIZE.x - 1 - pos.x
	if not _check("center %d entire placed base has center near its own side of the seam" % id,
			near >= 0 and near <= 16 and ge.owner(pos) == id):
		return false
	var angle: Vector2 = _base().pos
	if not _walk(angle):
		return _check("arrive physically to construct locally", false)
	var branch := _siting(id, "field_station")
	var cash := sim.state.industry.coins
	if not _check("center %d actual field collection station purchased by exact quote" % id,
			not branch.is_empty() and branch.price > 0 and _cmd("field_station", branch).ok
			and cash - sim.state.industry.coins == branch.price and sim.query({"kind": "field_station"}).position == branch.position):
		return false
	var craft_cost := sim.current_craft_cost(Simulation.RECIPE_SWEEPER)
	var materials_before: Dictionary = sim.state.materials.duplicate(true)
	var price_before := int(sim.state.industry.coins)
	var result := _cmd("craft_device")
	if not _check("center %d actual sweeper manufacture consumes exact materials, no cash twice" % id,
			result.ok and result.events.size() == 1 and result.events[0].type == &"device_crafted"
			and result.events[0].payload.cost == craft_cost and sim.state.industry.coins == price_before
			and craft_cost.keys().all(func(k): return sim.state.material_count(k) == int(materials_before[k]) - int(craft_cost[k]))):
		return false
	var dev_id: String = result.events[0].payload.device_id
	if not _check("center %d actual station command registers unique resident" % id,
			_cmd("device", {"action": "station", "id": dev_id}).ok and sim.state.get_device(dev_id).stationed):
		return false
	built[id] = {"device_id": dev_id, "base": offer.position, "station": branch.position,
		"from_cell": pos, "craft_cost": craft_cost, "price": branch.price}
	print("W15 BUILT ", id, " ", built[id], " cash=", sim.state.industry.coins)
	if id != 2:
		return true
	var site: Vector2 = branch.position
	var wastes: Array = sim.state.wastes.values()
	wastes.sort_custom(func(a, b): return site.distance_squared_to(a.pos) < site.distance_squared_to(b.pos))
	var zone := {}
	for item in wastes:
		if (item.pos as Vector2).distance_to(site) > 16:
			break
		zone = sim.query({"kind": "zone", "id": dev_id, "position": item.pos})
		if not zone.is_empty():
			break
	if not _check("east machine assigned legitimate work radius containing present native waste",
			not zone.is_empty() and _cmd("device", {"id": dev_id, "action": "zone", "position": zone.position}).ok):
		return false
	_wait(1200)
	return _check("east sweeper actually collects and deposits locally", witness_east > 0 and witness_deposit > 0)


func _build_both() -> bool:
	# Input checkpoint is from entirely real prior play. Keep this phase read-only until the public moves/trades.
	var cash := sim.state.industry.coins
	if not _check("capital raised with real renewable harvest/sales only", _capital(370) and sim.state.industry.coins >= 370 \
			and sim.state.industry.coins > cash and sim.state.devices.is_empty() and E.MATERIALS.all(func(k): return sim.state.material_count(k) == 0)):
		return false
	# Two craft costs (6/4 then 8/5) from existing game price schedule, independently checked again at fabrication.
	var before_buy := sim.state.industry.coins
	if not _check("manufacturing inputs bought at live rates without state grants",
			_raw_buy("metal", 14) and _raw_buy("plastic", 9) and sim.state.material_count("metal") == 14 \
			and sim.state.material_count("plastic") == 9 and sim.state.industry.coins == before_buy - 14 * E.BUY[0] - 9 * E.BUY[1]):
		return false
	if not _establish(1):
		return false
	if not _check("continuous dry eastbound joystick crosses global column 2047 to 0",
			_cross_witness(2, 0) and crosses_seen.has("2047:0") and _visits() == 2):
		return false
	if not _establish(2):
		return false
	if not _check("continuous westbound joystick crosses back with both real builds",
			_cross_witness(1, SIZE.x - 1) and crosses_seen.has("0:2047") and _visits() == 2):
		return false
	var s := sim.snapshot()
	return _check("two unique stationary ids and actual remote field station survive byte checkpoint and normal same-slot reopen",
			built[1].device_id != built[2].device_id and _plants_match(s) and _checkpoint("w15-two-real-stations")
			and _close_open() and _plants_match(sim.snapshot()))


func _plants_match(s: Dictionary) -> bool:
	var remote: Dictionary = s.regions.get("2", {})
	var sites: Dictionary = s.get("field_stations", {}).get("sites", {})
	return s.devices.size() == 1 and s.devices[0].id == built[1].device_id \
		and remote.get("residents", []).size() == 1 and remote.residents[0].id == built[2].device_id \
		and Vector2(s.facilities[0].x, s.facilities[0].y) == built[1].base \
		and Vector2(remote.facilities[0].x, remote.facilities[0].y) == built[2].base \
		and sites.has("1") and sites.has("2") and sites["1"].x + 0.5 == built[1].station.x \
		and sites["2"].x + 0.5 == built[2].station.x


func _check(label: String, ok: bool) -> bool:
	if ok:
		yes += 1
	else:
		no += 1
	print("PASS " if ok else "FAIL ", label)
	return ok


func _cmd(kind: String, payload: Dictionary = {}) -> Dictionary:
	var result := sim.submit({"type": kind, "payload": payload})
	if not result.ok:
		print("command rejected ", kind, ": ", result.get("code"), " ", payload)
	return result


func _base() -> Dictionary:
	return sim.state.facilities.values()[0]


func _go(target: Vector2, radius := 0.08) -> bool:
	for i in 70:
		var delta: Vector2 = target - sim.state.robot.pos
		if delta.length() <= radius:
			return true
		if not _cmd("set_move_input", {"direction": (delta * 5.0).limit_length()}).ok:
			return false
		_advance(1)
	return false


func _walk(target: Vector2) -> bool:
	var geo := sim.state.water.geo
	if not geo.in_center(sim.state.level_id, sim.state.robot.pos):
		if not _global_walk(geo.absolute(sim.state.level_id, Vector2i(target.floor())), true):
			return false
		return _go(target)
	var cfg := ConfigLoader.load_level_config(sim.state.level_id - 1, SEED, VERSION, SIZE)
	var dry := TestMap.new()
	dry.setup(cfg.map_width, cfg.map_height, cfg.blocked_cells)
	var from := Vector2i(sim.state.robot.pos.floor())
	var dest := Vector2i(target.floor())
	if from != dest:
		var path := dry.find_path(from, dest, false)
		if path.is_empty():
			return false
		for c in path:
			if not _go(Vector2(c) + Vector2.ONE * 0.5):
				return false
	return _go(target)


func _wait(ticks: int) -> Array:
	_cmd("set_move_input", {"direction": Vector2.ZERO})
	return _advance(ticks)


func _close_open() -> bool:
	if not SaveManager.save(sim):
		return false
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok or SaveManager.recovered:
		return false
	sim = opened.simulation
	return true


func _visits() -> int:
	return sim.state.visited.size()


func _planet() -> Dictionary:
	return sim.query({"kind": "planet"})


func _species(id: String, quantity: int) -> Dictionary:
	return {"world_seed": SEED, "level_id": sim.state.level_id, "species": id, "quantity": quantity}


func _global_walk(goal: Vector2i, afloat := false) -> bool:
	var geo := sim.state.water.geo
	var from: Vector2i = geo.absolute(sim.state.level_id, Vector2i(sim.state.robot.pos.floor()))
	var path := geo.path(from, goal, afloat, not afloat)
	if from != goal and path.is_empty():
		print("unreachable field cell ", from, " -> ", goal)
		return false
	for world_cell in path:
		var ok := false
		for i in 70:
			var local: Vector2i = geo.relative(sim.state.level_id, world_cell)
			var delta: Vector2 = Vector2(local) + Vector2.ONE * 0.5 - sim.state.robot.pos
			if delta.length() < 0.09:
				ok = true
				break
			if not _cmd("set_move_input", {"direction": (delta * 5.0).limit_length()}).ok:
				return false
			_advance(1)
		if not ok:
			print("stalled actual movement towards ", world_cell, " at ", sim.state.level_id, " ", sim.state.robot.pos)
			return false
	return true


func _advance(ticks: int) -> Array:
	var geo := sim.state.water.geo
	var prev := geo.absolute(sim.state.level_id, Vector2i(sim.state.robot.pos.floor()))
	var events := sim.advance_to(sim.state.tick + ticks)
	var next := geo.absolute(sim.state.level_id, Vector2i(sim.state.robot.pos.floor()))
	if absi(next.x - prev.x) == SIZE.x - 1 and next.y == prev.y:
		crosses_seen["%d:%d" % [prev.x, next.x]] = true
		print("W15 TRUE WRAP col ", prev, " -> ", next, " tick=", sim.state.tick)
	_witness_capture(events)
	return events


func _checkpoint(name: String) -> bool:
	if not SaveManager.save(sim):
		print("checkpoint refused ", name)
		return false
	var path := SaveManager.path(SaveManager.SAVE)
	var p := _planet()
	print("F CHECKPOINT ", name, " tick=", sim.state.tick, " region=", sim.state.level_id, " visited=", _visits(),
		" coins=", sim.state.industry.coins, " remain=", p.get("remaining"), " clean=", p.get("display_basis_points"),
		" sha=", FileAccess.get_sha256(path), " path=", ProjectSettings.globalize_path(path))
	return true


func _reach(id: int, point: Vector2) -> bool:
	var geo := sim.state.water.geo
	var goal: Vector2i = geo.absolute(id, Vector2i(point.floor()))
	return _global_walk(goal, true) and sim.state.level_id == id and _go(point)


func _raw_buy(id: String, qty: int) -> bool:
	return qty <= 0 or _cmd("trade", {"action": "buy", "id": id, "quantity": qty}).ok


func _capital(cost: int, keep: Dictionary = {}) -> bool:
	for id in E.MATERIALS:
		var can_sell := sim.state.material_count(id) - int(keep.get(id, 0))
		var need := cost - sim.state.industry.coins
		var n := mini(mini(999, can_sell), ceili(float(need) / E.SELL[E.MATERIALS.find(id)]))
		if n > 0 and not _cmd("trade", {"action": "sell", "id": id, "quantity": n}).ok:
			return false
	if sim.state.industry.coins >= cost:
		return true
	if not _reach(1, _home_point(1)):
		return false
	for i in 100:
		var n: int = sim.query({"kind": "ecology"}).get("harvestable", 0)
		if n < 1:
			_wait(5400)
			continue
		if not _cmd("harvest_fiber", _species(GRASS, n)).ok:
			return false
		for j in n:
			var bid: Dictionary = sim.query({"kind": "industry"}).fiber_offer.quote
			if bid.is_empty() or not _cmd("trade", bid).ok:
				return false
		if sim.state.industry.coins >= cost:
			return true
	# Not enough actual harvest within the explicit wait bound.
	return false


func _home_point(id: int) -> Vector2:
	return ConfigLoader.load_level_config(id - 1, SEED, VERSION, SIZE).facilities[0].pos
