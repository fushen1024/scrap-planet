extends SceneTree

## Synthetic inventory, earlier exploration and staging. Real terrain, first craft,
## SaveManager transaction, in-flight restore, movement, handoff and old v44 row.
const SEED := 38157
const SIZE := Vector2i(512, 256)
const TARGET := 12
const FROM := Vector2(19.5, 63.5)
const ID := "dev_0"
const REGION := &"begin_sweeper_region_quote"
const Transit := preload("res://systems/world/sweeper_dispatch.gd")
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> bool:
	print("  [PASS] " if ok else "  [FAIL] ", label)
	passed += int(ok)
	failed += int(not ok)
	return ok


func _finish() -> void:
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))


func _local(sim: Simulation, device: Dictionary) -> void:
	device.zones = {"1": {"x": FROM.x, "y": FROM.y}, "12": {"x": 19.5, "y": 2.5}}
	var before: Dictionary = device.duplicate(true)
	var cmd := {"type": &"device", "payload": {"id": ID, "action": "assign_region", "region": TARGET}}
	_check("stale destination rejected without changing the device", not sim.submit(cmd).ok and device == before)
	cmd.payload.region = 1
	_check("confirming our district stations the sweeper and only clears our restriction",
		sim.submit(cmd).ok and device.stationed and device.zones == {"12": before.zones["12"]})
	_check("ordinary follow still available", sim.submit({"type": &"device",
		"payload": {"id": ID, "action": "station"}}).ok and not device.stationed)
	device.zones = before.zones
	var empty := Simulation.new()
	empty.setup(ConfigLoader.load_level_config(0, SEED, 4, SIZE))
	var site: Vector2 = empty.state.facilities.values()[0].pos
	empty.state.add_device(ID, site, 4)
	var waiter: Dictionary = empty.state.devices[ID]
	waiter.stationed = true
	_check("not cleared while native waste remains", is_same(empty.query({"kind": &"status"}).get("sweeper_area_cleared"), false))
	empty.state.wastes.clear()
	waiter.mode = "return"
	_check("no premature handoff on final return", is_same(empty.query({"kind": &"status"}).get("sweeper_area_cleared"), false))
	waiter.mode = "idle"
	_check("returned, unloaded unit awaits further orders in status and industry",
		is_same(empty.query({"kind": &"status"}).get("sweeper_area_cleared"), true)
		and is_same(empty.query({"kind": &"industry"}).get("sweeper_area_cleared"), true))
	waiter.cargo_used = 1
	_check("blocked cargo cannot trigger the prompt", is_same(empty.query({"kind": &"status"}).get("sweeper_area_cleared"), false))


func _run() -> void:
	var opened := SaveManager.start_slot(1, "new", SEED, 4, SIZE)
	if not _check("synthetic new g4 world", opened.ok):
		_finish()
		return
	var sim: Simulation = opened.simulation
	sim.state.robot.pos = sim.state.facilities.values()[0].pos
	sim.state.add_materials({"metal": 40, "plastic": 30})
	if not _check("real sweeper craft", sim.submit({"type": &"craft_device", "payload": {}}).ok):
		_finish()
		return
	var device: Dictionary = sim.state.devices[ID]
	device.pos = FROM
	_local(sim, device)
	if not _check("region dispatch entry point", sim.has_method(REGION)):
		_finish()
		return
	_check("invalid region and current area never start transit", sim.call(REGION, ID, 0).phase == &"invalid"
		and sim.call(REGION, ID, 21).phase == &"invalid" and sim.call(REGION, ID, 1).phase == &"local_ready")
	var history := sim.snapshot()
	_check("unvisited district is selectable without fabricating a visit or station",
		sim.call(REGION, ID, TARGET).phase == &"unvisited" and history == sim.snapshot())
	var destination := WorldState.new()
	var cfg := ConfigLoader.load_level_config(TARGET - 1, SEED, 4, SIZE)
	destination.setup(cfg)
	var terrain := TestMap.new()
	terrain.setup(cfg.map_width, cfg.map_height, cfg.blocked_cells)
	sim.state.visited[TARGET] = true
	sim._waypoints[TARGET] = true
	sim._regions[str(TARGET)] = destination.region_save()
	var site: Vector2 = destination.facilities.values()[0].pos
	var goal: Vector2i = sim.state.water.geo.absolute(TARGET, Vector2i(site.floor()))
	if not _check("v42 before cross-confirmation", SaveManager.save(sim) and sim.storage_schema() == 42):
		_finish()
		return
	# Isolate a bad receiving endpoint without changing the actual terrain or save.
	var station: Dictionary = sim._regions[str(TARGET)].facilities[0]
	var blocked := Vector2(-1, -1)
	for y in range(cfg.map_height):
		for x in range(cfg.map_width):
			var at := Vector2(x + 0.5, y + 0.5)
			if not terrain.can_stand(at, 0.4):
				blocked = at
				break
		if blocked.x >= 0:
			break
	station.x = blocked.x
	station.y = blocked.y
	var dead: Dictionary = sim.call(REGION, ID, TARGET)
	while dead.phase == &"pending":
		dead = sim.pump_sweeper_quote()
		await process_frame
	_check("non-LAND receiving site cannot issue a dispatch: %s" % dead.phase,
		blocked.x >= 0 and dead.phase == &"no_route" and dead.payload.is_empty()
		and sim._sweeper_transit.count() == 0 and sim.state.devices.has(ID))
	station.x = site.x
	station.y = site.y
	var quote: Dictionary = sim.call(REGION, ID, TARGET)
	while quote.phase == &"pending":
		quote = sim.pump_sweeper_quote()
		await process_frame
	if not _check("automatic route to real receiving station: %s (%d cells)" % [quote.phase, quote.route.size()],
			quote.phase == &"ready" and quote.radius == 0.0 and quote.route.size() > 4
			and quote.route[-1] == Vector2(goal) + Vector2.ONE * 0.5):
		_finish()
		return
	var from_history: Dictionary = device.zones["1"].duplicate()
	var dispatch := SaveManager.commit_sweeper_dispatch(sim, quote.payload)
	if not _check("v44 transaction transfers ownership exactly once",
			dispatch.ok and sim.storage_schema() == 44 and sim.state.devices.is_empty()
			and sim._sweeper_transit.contains(ID)):
		_finish()
		return
	var rows: Array = sim._sweeper_transit.snapshot()
	_check("explicit whole-region intent survives transit", is_same(rows[0].get("whole_region"), true))
	var compatibility := Transit.new()
	var old := rows.duplicate(true)
	old[0].erase("whole_region")
	_check("old 15-key v44 shape preserved exactly", compatibility.restore_rows(old, SIZE, 0)
		and compatibility.snapshot() == old)
	var invalid := rows.duplicate(true)
	invalid[0]["whole_region"] = 1
	_check("malformed new intent cannot alter the ledger", not compatibility.restore_rows(invalid, SIZE, 0)
		and compatibility.snapshot() == old)
	_check("legacy arrival still restores the cell restriction", destination.adopt_sweeper(old[0], terrain)
		and destination.devices[ID].zones["12"] == {"x": rows[0].target_x, "y": rows[0].target_y})
	var observer := Simulation.new()
	_check("a read-only restored copy cannot overwrite an in-flight save",
		SaveManager.load_into(observer) and not SaveManager.save(observer))
	var resumed := SaveManager.start_slot(1, "continue")
	if not _check("in-flight cold restore keeps both scope and single ownership", resumed.ok
			and resumed.simulation._sweeper_transit.snapshot() == rows and resumed.simulation.state.devices.is_empty()):
		_finish()
		return
	var restored: Simulation = resumed.simulation
	var origin := restored._sweeper_transit.marker(ID, SIZE)
	restored.advance_to(restored.state.tick + 1)
	var moved := restored._sweeper_transit.marker(ID, SIZE)
	_check("first tick moves normally instead of teleporting", not moved.is_empty()
		and moved.position.distance_to(origin.position) > 0 and moved.position.distance_to(origin.position) < 0.1)
	var receipts := 0
	for i in range(quote.route.size() * 14):
		if not restored._sweeper_transit.contains(ID):
			break
		for event in restored.advance_to(restored.state.tick + 1):
			receipts += int(event.type == &"sweeper_arrived")
	var target: WorldState = restored._remote.running.get(str(TARGET))
	if not _check("exactly one remote handoff after continuous movement", receipts == 1
			and not restored._sweeper_transit.contains(ID) and restored.state.devices.is_empty()
			and target != null and target.devices.has(ID)):
		_finish()
		return
	var resident: Dictionary = target.devices[ID]
	_check("only the destination radius is removed, prior history is retained",
		resident.stationed and resident.zones == {"1": from_history}
		and resident.pos == site.floor() + Vector2.ONE * 0.5)
	_check("post-arrival station ownership survives save", SaveManager.save(restored))
	restored.advance_to(restored.state.tick + 1)
	var next := target.get_waste(resident.target_id)
	_check("regional assignment selects native work beyond the old 8-cell radius",
		not next.is_empty() and site.distance_to(next.pos) > 8.0)
	var reopened := SaveManager.start_slot(1, "continue")
	_check("saved resident, no duplicate source or transit after reopening", reopened.ok
		and reopened.simulation._sweeper_transit.count() == 0 and reopened.simulation.state.devices.is_empty()
		and reopened.simulation.snapshot().regions[str(TARGET)].residents.size() == 1)
	_finish()
