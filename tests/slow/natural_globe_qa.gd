extends SceneTree

## Slow QA only. From a genuinely new slot to a separately started post-ending process.
const VERSION := 3
const DEFAULT_SEED := 2024
const SIZE := Vector2i(2048, 1024)
const CLOCK := 1700000000
const E := preload("res://data/industry_rules.gd")
const GRASS := "fiber_grass"
const FLOWER := "starflower"
const PAIR := "meadow_butterfly"

var sim: Simulation
var yes := 0
var no := 0
var crossed := 0
var finish_count := 0
var phase := ""
var world_seed := DEFAULT_SEED

func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# Do not run this external script in a normal game session.
	if OS.get_environment("F_PROBE_ISOLATED") != "1":
		quit(2)
		return
	var args := OS.get_cmdline_user_args()
	if args.size() not in [1, 3] or args[0] not in ["--initial", "--west", "--east", "--tour", "--cold"]:
		quit(2)
		return
	# Keep the original one-argument entry as the default 2024 run.
	if args.size() == 3:
		if args[1] != "--seed" or args[2] not in ["2024", "4096", "38157"]:
			quit(2)
			return
		world_seed = int(args[2])
	phase = args[0]
	SaveManager.use_test_directory()
	SaveManager.set_test_time(CLOCK)
	var ok := false
	if phase == "--initial":
		var opened := SaveManager.start_slot(1, "new", world_seed, VERSION, SIZE)
		if not _check("genuine new isolated slot", opened.ok and SaveManager.is_test_directory()):
			quit(1)
			return
		sim = opened.simulation
		ok = _natural()
	else:
		var text := FileAccess.get_file_as_string(OS.get_environment("F_PROBE_SOURCE"))
		var data = JSON.parse_string(text)
		sim = Simulation.new()
		var loaded: bool = data is Dictionary and text.sha256_text() == OS.get_environment("F_PROBE_SOURCE_HASH").to_lower() \
				and sim.restore(data).ok and sim.state.world_seed == world_seed \
				and sim.state.generator_version == VERSION and sim.state.world_size == SIZE
		if not _check("prior stage bytes match manifest and decode normally", loaded and SaveManager.is_test_directory()):
			quit(1)
			return
		print("F STAGE INPUT sha=", text.sha256_text(), " tick=", sim.state.tick, " coins=", sim.state.industry.coins)
		match phase:
			"--west": ok = _west()
			"--east": ok = _east()
			"--tour": ok = _tour()
			"--cold": ok = _cold_ending()
	var hash := _export_checkpoint() if ok and no == 0 else ""
	var view := _planet()
	var record := {"ok": ok and no == 0 and not hash.is_empty(), "phase": phase.trim_prefix("--"),
		"passed": yes, "failed": no, "tick": sim.state.tick, "seen": _visits(), "gear": sim.state.water.equipment,
		"world_seed": sim.state.world_seed, "world_size": [sim.state.world_size.x, sim.state.world_size.y],
		"remaining": view.get("remaining", -1), "basis_points": view.get("display_basis_points", -1),
		"completed_tick": view.get("completed_tick", -1), "ending_events": finish_count, "sha256": hash}
	print("F PORTABLE RESULT ", JSON.stringify(record))
	quit(0 if record.ok else 1)


func _export_checkpoint() -> String:
	var source := SaveManager.path(SaveManager.SAVE)
	var path := OS.get_environment("F_PROBE_CHECKPOINT")
	if not SaveManager.is_test_directory() or not path.is_absolute_path() or FileAccess.file_exists(path):
		return ""
	var data := FileAccess.get_file_as_bytes(source)
	if data.is_empty():
		return ""
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return ""
	file.store_buffer(data)
	file.close()
	return FileAccess.get_sha256(path).to_lower()


func _check(label: String, ok: bool) -> bool:
	if ok:
		yes += 1
	else:
		no += 1
	print("PASS " if ok else "FAIL ", label)
	return ok


func _cmd(kind: String, payload: Dictionary = {}) -> Dictionary:
	var result := sim.submit({"type": kind, "payload": payload})
	if result.ok:
		_capture(result.events)
	if not result.ok and kind not in ["water_module", "survey_recovery", "move_depot", "freight_link", "connect_depot"]:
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
	var cfg := ConfigLoader.load_level_config(sim.state.level_id - 1, world_seed, VERSION, SIZE)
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


func _survey() -> Dictionary:
	return sim.query({"kind": "recovery_order"})


func _species(id: String, quantity: int) -> Dictionary:
	return {"world_seed": world_seed, "level_id": sim.state.level_id, "species": id, "quantity": quantity}

func _drain() -> bool:
	if not _walk(_base().pos):
		print("cash-out walk to base failed ", sim.state.robot.pos, " -> ", _base().pos)
		return false
	for i in 12:
		var f := _base()
		if not f.output.is_empty() and not _cmd("collect_output", {"facility_id": f.id}).ok:
			return false
		if not sim.state.cargo.is_empty():
			if not _cmd("unload_cargo", {"facility_id": f.id}).ok:
				return false
		if sim.state.cargo.is_empty() and f.input.is_empty() and f.job.is_empty():
			return true
		_wait(120)
	return false


func _pick_home() -> bool:
	var iterations := 0
	while not sim.state.wastes.is_empty() and iterations < 200:
		var items: Array = sim.state.wastes.values()
		var here: Vector2 = sim.state.robot.pos
		items.sort_custom(func(a, b): return here.distance_squared_to(a.pos) < here.distance_squared_to(b.pos))
		var progress := false
		for item in items:
			if not sim.state.has_waste(item.id):
				progress = true
				break
			if sim.state.remaining_capacity() < sim.state.unit_of(item.item_id):
				continue
			var before: int = sim.state.wastes[item.id].remaining
			if not _walk(item.pos) and not _reach(sim.state.level_id, item.pos):
				continue
			_wait(1)
			if not sim.state.has_waste(item.id) or sim.state.wastes[item.id].remaining < before:
				progress = true
				break
		if not progress and sim.state.cargo.is_empty():
			print("unreachable native remains ", sim.state.wastes, " at ", sim.state.robot.pos)
			return false
		if sim.state.remaining_capacity() < 3 or not progress:
			if not _drain():
				return false
		iterations += 1
	return sim.state.wastes.is_empty() and _drain()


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
			var prior := sim.state.level_id
			_advance(1)
			if prior != sim.state.level_id:
				crossed += 1
		if not ok:
			print("stalled actual movement towards ", world_cell, " at ", sim.state.level_id, " ", sim.state.robot.pos)
			return false
	return true



func _advance(ticks: int) -> Array:
	var events := sim.advance_to(sim.state.tick + ticks)
	_capture(events)
	return events


func _capture(events: Array) -> void:
	for event in events:
		if event.type == &"planet_restored":
			finish_count += 1
			print("F ENDING EVENT ", event)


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


func _drain_wet() -> bool:
	if not _reach(1, WorldState.Water.SHORE):
		return false
	for i in 12:
		var station: Dictionary = sim.state.water.station
		if not station.output.is_empty() and not _cmd("collect_output", {"facility_id": station.id}).ok:
			return false
		if not sim.state.cargo.is_empty() and not _cmd("unload_cargo", {"facility_id": station.id}).ok:
			return false
		if sim.state.cargo.is_empty() and station.input.is_empty() and station.job.is_empty():
			return true
		_wait(120)
	return false


func _west_items(layer: int) -> bool:
	var sea := sim.state.water
	var prior := -1
	for i in 24:
		var candidates := []
		for id in sea.finds:
			if sea.find_layer(id) == layer and not sea.taken.has(id):
				candidates.append(sea.finds[id])
		if candidates.is_empty():
			return _drain_wet()
		var here: Vector2 = sim.state.robot.pos
		candidates.sort_custom(func(a, b): return here.distance_squared_to(a.position) < here.distance_squared_to(b.position))
		var selected: Dictionary = candidates[0]
		var units := sim.state.unit_of(selected.item_id)
		if sim.state.remaining_capacity() < units and not _drain_wet():
			return false
		if not _reach(1, selected.position):
			print("Could not navigate to ", selected.id, ": ", selected.position)
			return false
		if layer == WorldState.Water.DEEP and not sea.diving and not _cmd("water_layer", {"diving": true}).ok:
			return false
		_wait(1)
		if not sea.taken.has(selected.id):
			print("Direct position failed to collect ", selected.id, " at ", sim.state.robot.pos, " phase ", sea.form(sim.state.robot.pos))
			return false
		if prior != sea.taken.size():
			print("F WEST ITEM ", sim.state.tick, " ", selected.id, " total_take=", sea.taken.size())
			prior = sea.taken.size()
	return false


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
	return ConfigLoader.load_level_config(id - 1, world_seed, VERSION, SIZE).facilities[0].pos


func _found(id: String, n: int, west := false) -> bool:
	var req := _species(id, n)
	if west:
		req["zone"] = "west_water"
	return _cmd("buy_specimen", req).ok and _cmd("introduce_species", req).ok


func _west() -> bool:
	if not _check("closed natural chapter v3, floating gear only", sim.state.world_seed == world_seed
			and sim.state.water.equipment == 1 and sim.state.water.taken.is_empty() and _survey().stage == 2):
		return false
	if not _check("real drive, valid surface cargo, input and processing for all 15 western shallow finds",
			_west_items(WorldState.Water.SURFACE) and sim.state.water.taken.size() == 15):
		return false
	var dive_bill := WorldState.Water.DIVE
	if not _check("original materials earned in water, enough for exact dive module bill",
			sim.state.can_afford(dive_bill) and _cmd("water_module", {"module": "dive"}).ok and _checkpoint("dive-installed")):
		return false
	if not _check("explicit real dives recover all 8 deep finds, original 23 goes to zero",
			_west_items(WorldState.Water.DEEP) and sim.state.water.taken.size() == 23
			and sim.state.water.equipment == 2 and not sim.state.water.diving and _checkpoint("west-clean")):
		return false
	if not _check("first west restoration founders bought with genuine credits",
			_capital(64, {"metal": 5, "plastic": 1}) and _found("coastal_kelp", 1, true) and _found("floating_leaf", 1, true)):
		return false
	_wait(3600)
	if not _check("reef fish stocked only after actual host growth", _found("reef_fish", 2, true)):
		return false
	_wait(5400)
	var p := _planet()
	if not _check("real West recovery meets population/quality, no premature global ending",
			p.regions.west_water.complete and not p.complete and p.completed_tick == -1 and _checkpoint("west-restored")):
		return false
	var harvest := sim.query({"kind": "kelp"})
	if not harvest.get("available", false) or not _reach(1, harvest.target):
		return _check("real kelp target near west coast", false)
	harvest = sim.query({"kind": "kelp"})
	if not _check("natural surplus kelp harvested and sold by on-scene quote above reserve",
			harvest.get("ready", false) and _cmd("harvest_kelp", harvest.quote).ok
			and _cmd("merchant_sale", sim.query({"kind": "kelp"}).sale_offer.quote).ok 			and _reach(1, _home_point(1)) and _checkpoint("west-first-trade")):
		return false
	return true

func _clear_current() -> bool:
	var id := sim.state.level_id
	if not _pick_home():
		return false
	var geo := sim.state.water.geo
	for item in geo.field_catalog():
		if item.owner == id and not sim.state.field_taken.has(item.id):
			if not _global_walk(item.cell, true) or not sim.state.field_taken.has(item.id) or not _drain():
				print("field get failed ", item)
				return false
	return _planet().regions["region_%d" % id].remaining == 0


func _restore_land(id: int) -> bool:
	var land := sim.query({"kind": "ecology"})
	var profile: String = land.get("profile", "")
	var row: Dictionary = _planet().regions["region_%d" % id]
	var filt := sim.query({"kind": "remediation"})
	if row.industrial and not filt.installed:
		var need: int = maxi(0, 1 - sim.state.material_count("plastic")) * E.BUY[1] 			+ maxi(0, 2 - sim.state.material_count("organic")) * E.BUY[2]
		if sim.state.industry.coins < need or not _raw_buy("plastic", 1 - sim.state.material_count("plastic")) 				or not _raw_buy("organic", 2 - sim.state.material_count("organic")):
			return false
		var made := _cmd("manufacture", {"amounts": [0, 1, 2]})
		if not made.ok or made.data.product != "filter":
			return false
		var offer := sim.query({"kind": "remediation_quote", "filter": "filter/%d" % made.data.grade})
		return not offer.is_empty() and _cmd("install_filter", offer).ok
	if row.industrial:
		return row.industrial_load == 0
	var agents := []
	var cost := 0
	for spec in land.rows:
		if spec.quantity > 0:
			continue
		var amount := 2 if spec.action == "release" else 1
		cost += amount * spec.price
		if spec.action == "release":
			agents.append(spec.species)
	if not land.get("supported", false):
		print("no natural habitat ", profile, ", local entry ", id, ", data ", land)
		return false
	if sim.state.industry.coins < cost:
		# Sell actual production while preserving the current recipient and known routes.
		for mat in E.MATERIALS:
			var n := mini(sim.state.material_count(mat), ceili(float(maxi(0, cost - sim.state.industry.coins)) / E.SELL[E.MATERIALS.find(mat)]))
			if n > 0 and not _cmd("trade", {"action": "sell", "id": mat, "quantity": n}).ok:
				return false
	if sim.state.industry.coins < cost:
		return false
	for spec in land.rows:
		if spec.quantity == 0 and spec.action == "plant" and not _found(spec.species, 1):
			return false
	if not agents.is_empty():
		_wait(7200)
		for id_species in agents:
			if not _found(id_species, 2):
				return false
	return true


func _one_land(id: int) -> bool:
	if not _reach(id, _home_point(id)) or not sim.state.visited.has(id):
		return _check("actual driving to region %d" % id, false)
	if not _clear_current() or not _checkpoint("region-%d-cleared" % id):
		return _check("native clearing with actual delivery at region %d" % id, false)
	if not _restore_land(id):
		return _check("local wildlife or remediation command in region %d" % id, false)
	return _check("founders or filter in region %d written with real resources" % id, _checkpoint("region-%d-planted" % id))


func _east() -> bool:
	if not _check("west milestone exists and no ending already recorded", sim.state.water.taken.size() == 23
		and _planet().regions.west_water.complete and _planet().completed_tick == -1):
		return false
	if not _one_land(2):
		return false
	_wait(5400)
	return _check("western and eastern banks both restored on disk, never marked global early",
		_planet().regions.region_2.complete and _planet().regions.west_water.complete
		and not _planet().complete and _checkpoint("both-banks"))


func _tour() -> bool:
	if not _check("quest continues with deep gear and clean west", sim.state.water.taken.size() == 23
		and sim.state.water.equipment == 2 and _planet().regions.west_water.complete):
		return false
	var order := [2, 5, 4, 3, 14, 15, 16, 17, 18, 19, 20, 9, 8, 7, 6, 10, 11, 12, 13]
	for id in order:
		if _planet().regions["region_%d" % id].complete:
			continue
		if not _one_land(id):
			return false
	_wait(10800)
	var end := _planet()
	print("F TOUR FINAL complete=", end.get("complete"), " ratio=", end.get("ratio"), " score=", end.get("display_basis_points"),
		" total=", end.get("total"), " remaining=", end.get("remaining"), " completed_tick=", end.get("completed_tick"),
		" rows=", end.get("regions", {}).size())
	if not _check("exact world total threshold, no missing locations, at most one ending event",
			end.get("complete", false) and is_equal_approx(end.ratio, 1.0) and end.remaining == 0 and _visits() == 20
			and end.get("completed_tick", -1) >= 0 and finish_count == 1 and _checkpoint("first-ending")):
		return false
	if not _check("first-ending archive retained by a fresh restore", _close_open() and _planet().completed_tick == end.completed_tick):
		return false
	if not _reach(1, _home_point(1)):
		return false
	_wait(5400)
	if not _cmd("harvest_fiber", _species(GRASS, 3)).ok 			or not _cmd("refine_fiber", {"batches": 1}).ok 			or not _raw_buy("metal", maxi(0, 1 - sim.state.material_count("metal"))):
		return _check("post-ending fiber/resin and supplies", false)
	var made := _cmd("manufacture", {"amounts": [1, 0, 0], "substitutions": {"bio_resin": 3}})
	if not made.ok:
		return false
	var sold := _cmd("trade", {"action": "sell", "id": "%s/%d" % [made.data.product, made.data.grade], "quantity": 1})
	return _check("continue actual manufacture and trade without another ending",
		sold.ok and _planet().completed_tick == end.completed_tick and finish_count == 1 and _checkpoint("post-ending-trade"))


func _squander() -> bool:
	for material in E.MATERIALS:
		var stock := sim.state.material_count(material)
		if stock > 0 and not _cmd("trade", {"action": "sell", "id": material, "quantity": stock}).ok:
			return false
	while sim.state.industry.coins >= 10:
		var cash := sim.state.industry.coins
		var units := mini(99, maxi(1, floori(float(cash) / 10)))
		if not _cmd("trade", {"action": "buy", "id": "metal", "quantity": units}).ok 				or not _cmd("trade", {"action": "sell", "id": "metal", "quantity": units}).ok:
			return false
	return true


func _natural() -> bool:
	if not _check("untouched inventory, only birth center visited, no float", sim.state.materials.is_empty()
			and sim.state.industry.coins == 0 and sim.state.water.equipment == 0 and _visits() == 1):
		return false
	if not _check("early survey refuses on native land", _survey().reason == &"insufficient_cleanup"):
		return false
	if not _check("real steering, pickups and processing clear only birth center", _pick_home()):
		return false
	var geo := sim.state.water.geo
	for item in geo.field_catalog():
		if item.owner != 1 or sim.state.field_taken.has(item.id):
			continue
		if not _global_walk(item.cell) or not sim.state.field_taken.has(item.id) or not _drain():
			return _check("birth center field salvage collected by real driving", false)
	var pre := _planet()
	if not _check("remote native material still exists and global ending has not fired",
			pre.get("remaining", 0) >= 23 and pre.regions.region_1.remaining == 0
			and not pre.complete and pre.completed_tick == -1 and _visits() == 1):
		return false
	if not _check("buy/sell through normal market leaves unable to buy float or founders",
			_squander() and sim.state.materials.is_empty() and sim.state.industry.coins < 10
			and not _cmd("water_module", {"module": "float"}).ok):
		return false
	print("F NATURAL BEFORE SURVEY tick=", sim.state.tick, " cash=", sim.state.industry.coins, " remaining=", pre.remaining)
	var prior_cash := sim.state.industry.coins
	var survey := _survey()
	if not _check("unvisited land not prerequisite for first shore survey", survey.get("available", false)
			and survey.get("module") == "float" and survey.grant == {GRASS: 1, FLOWER: 1, PAIR: 2}):
		print("survey state ", survey)
		return false
	var token := {}
	for stage in 2:
		if not _walk(survey.target):
			return _check("walk to real survey point", false)
		_wait(1)
		survey = _survey()
		if not _check("point %d verified and accepted" % stage,
				survey.get("ready", false) and _cmd("survey_recovery", survey.quote).ok):
			return false
		token = survey.quote.duplicate(true)
		survey = _survey()
	if not _check("grant adds no coins or gear; retry rejected; clean disk reopening",
			sim.state.industry.coins == prior_cash and sim.state.water.equipment == 0
			and _survey().stage == 2 and not _cmd("survey_recovery", token).ok and _close_open()
			and _survey().stage == 2 and _planet().remaining == pre.remaining):
		return false
	if not _cmd("introduce_species", _species(GRASS, 1)).ok 			or not _cmd("introduce_species", _species(FLOWER, 1)).ok:
		return _check("founders planted on the named shore", false)
	_wait(3600)
	if not _cmd("introduce_species", _species(PAIR, 2)).ok:
		return _check("pair released after real host growth", false)
	_wait(5400)
	var sold := 0
	while sim.state.industry.coins < 122:
		var eco := sim.query({"kind": "ecology"})
		var surplus: int = eco.get("harvestable", 0)
		if surplus <= 0:
			if sold == 0:
				return _check("no growth surplus at honest worked deadline", false)
			_wait(5400)
			continue
		if not _cmd("harvest_fiber", _species(GRASS, surplus)).ok:
			return _check("harvest keeps grass breeding minimum", false)
		for i in surplus:
			var sale: Dictionary = sim.query({"kind": "industry"}).fiber_offer.quote
			if sale.is_empty() or not _cmd("trade", sale).ok:
				return _check("fiber market settles real goods", false)
			sold += 1
		if sold > 66:
			return _check("income did not reconcile to expected fiber price", false)
	print("F NATURAL FIBER sold=", sold, " coins=", sim.state.industry.coins, " supply=", sim.state.power.view(sim.state).base_supply)
	if not _check("material-free start now paid exactly by renewable sales",
			sold > 0 and sim.state.industry.coins == prior_cash + sold * 2 and sim.state.material_count("plant_fiber") == 0):
		return false
	var price := 0
	for id in WorldState.Water.FLOAT:
		var qty: int = WorldState.Water.FLOAT[id]
		price += E.BUY[E.MATERIALS.find(id)] * qty
		if not _cmd("trade", {"action": "buy", "id": id, "quantity": qty}).ok:
			return _check("market supplies existing float recipe", false)
	if not _check("float module buys and consumes original 6/4/2 bill, no false cleanup",
			price == 112 and _cmd("water_module", {"module": "float"}).ok
			and sim.state.water.equipment == 1 and sim.state.water.taken.is_empty()
			and _planet().remaining == pre.remaining and _close_open() and _survey().stage == 2):
		return false
	return true


## Another engine process, not the fresh Simulation in _tour. Finish is history, not a restored award.
func _cold_ending() -> bool:
	var old := _planet()
	var when: int = old.get("completed_tick", -1)
	if not _check("post-ending disk preserves all 21 complete archive rows in a separate process",
			old.get("complete", false) and old.get("ratio") == 1.0 and old.remaining == 0
			and old.archive.regions.size() == 21 and when >= 0 and _visits() == 20):
		return false
	if not _check("post-ending case trade is present, world remains playable", sim.state.industry.coins > 0
			and is_same(sim.state.industry.discovered.get("casing"), true)
			and _reach(1, _home_point(1))):
		return false
	_wait(5400)
	if not _cmd("harvest_fiber", _species(GRASS, 3)).ok or not _cmd("refine_fiber", {"batches": 1}).ok 			or not _raw_buy("metal", maxi(0, 1 - sim.state.material_count("metal"))):
		return _check("post-ending plant cycle not paused", false)
	var made := _cmd("manufacture", {"amounts": [1, 0, 0], "substitutions": {"bio_resin": 3}})
	if not made.ok:
		return _check("real post-ending manufacturing outside original process", false)
	var before := sim.state.industry.coins
	var sold := _cmd("trade", {"action": "sell", "id": "%s/%d" % [made.data.product, made.data.grade], "quantity": 1})
	return _check("actual new sale increases balance and no second ending event", sold.ok
			and sim.state.industry.coins > before and finish_count == 0 and _planet().completed_tick == when
			and _checkpoint("cold-post-ending-trade"))
