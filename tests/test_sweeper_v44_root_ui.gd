extends SceneTree

const SEED := 38157
const SIZE := Vector2i(512, 256)
const TARGET := 12
var failed := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(text: String, good: bool) -> void:
	print(("PASS " if good else "FAIL ") + text)
	if not good:
		failed += 1


func _tap(game: GameRoot, local: Vector2) -> void:
	for down in [true, false]:
		var touch := InputEventScreenTouch.new()
		touch.index = 0
		touch.position = game._hud.get_transform() * local
		touch.pressed = down
		game._input(touch)


func _run() -> void:
	if not OS.get_environment("SCRAP_SWEEPER_ROOT_ISOLATED").begins_with("sweeper-v44-root-"):
		push_error("Isolation marker missing")
		quit(3)
		return
	SaveManager.use_test_directory()
	var game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	var opened := SaveManager.start_slot(1, "new", SEED, 4, SIZE)
	if not opened.get("ok", false):
		push_error("Fresh isolated g4 slot failed")
		quit(3)
		return
	game._start_session(opened.simulation)
	game._audio_enabled = false
	game._vibration_enabled = false
	# Synthetic visit, materials and starting position. Real manufacture and slot writer.
	var sim: Simulation = game.sim
	sim.state.robot.pos = sim.state.facilities.values()[0].pos
	sim.state.add_materials({"metal": 40, "plastic": 30})
	var craft := sim.submit({"type": &"craft_device", "payload": {}})
	_check("Factory creates the device", craft.ok and sim.state.devices.has("dev_0"))
	var destination := WorldState.new()
	destination.setup(ConfigLoader.load_level_config(TARGET - 1, SEED, 4, SIZE))
	sim.state.visited[TARGET] = true
	sim._waypoints[TARGET] = true
	sim._regions[str(TARGET)] = destination.region_save()
	# Exercise a returning legacy follower, regardless of the default for new machines.
	sim.state.devices.dev_0.stationed = false
	sim.state.devices.dev_0.pos = Vector2(19.5, 63.5)
	sim.state.devices.dev_0.zones = {"1": {"x": 19.5, "y": 63.5}}
	_check("Saved v42 before UI actions", SaveManager.save(sim))
	game._open_workshop(0)
	await process_frame
	var panel = game._workshop
	panel.tap(panel._origin() + Vector2(190, 15))
	await process_frame
	panel.tap(panel._origin() + Vector2(110, 15))
	await process_frame
	_check("Workshop auto then fleet tab actually opens", panel.tab == 7)
	var before: Dictionary = game.sim.snapshot()
	var hud = game._hud
	game._workshop.tap(game._workshop._origin() + Vector2(40, 130))
	await process_frame
	_check("Continuity fleet action opens actual atlas", hud.is_region_open()
			and hud.has_method("is_zone_atlas_open") and hud.is_zone_atlas_open())
	_check("Opening a picker changes no world data", game.sim.snapshot() == before)
	if hud.has_signal("zone_confirm_requested"):
		hud.zone_confirm_requested.emit(9001)
		_check("Unmapped confirm does not close or change the slot", hud.is_region_open() and game.sim.snapshot() == before)
	var atlas = hud._atlas
	_check("Player starts on planet overview", is_equal_approx(atlas.projection.scale, atlas.projection.minimum()))
	if not hud.has_signal("zone_region_requested"):
		_check("Named region selection is connected", false)
		game.free()
		quit(1)
		return
	_tap(game, atlas.projection.project(Vector2(game._geo.district(2).get_center())))
	await process_frame
	_check("Unvisited target gets named refusal, no confirm", atlas.zone_region() == 2
			and atlas._zone_phase == &"unvisited" and not atlas.button(&"zone_confirm").has_area())
	game._exit_overlay()
	await process_frame
	_check("Back out cancels without world mutation", not hud.is_region_open() and game.sim.snapshot() == before)
	# A map tap away from the old 64×64 center must not create a radius restriction.
	game._workshop.tap(game._workshop._origin() + Vector2(40, 130))
	await process_frame
	_tap(game, atlas.projection.project(Vector2(game._geo.district(1).position + Vector2i(3, 3))))
	hud.zone_confirm_requested.emit(game._sweeper_request)
	_check("Current serial alone cannot confirm before paint and tap", hud.is_zone_atlas_open()
			and game.sim.snapshot() == before)
	if not hud.is_zone_atlas_open():
		game.free()
		quit(1)
		return
	await process_frame
	_check("Local preview does not move or bind device", atlas._zone_phase == &"local_ready"
			and atlas.button(&"zone_confirm").has_area() and game.sim.snapshot() == before)
	_tap(game, atlas.button(&"zone_confirm").get_center())
	await process_frame
	_check("Confirm local stationing, no radius or v44 upgrade", not hud.is_region_open()
			and sim.state.devices.dev_0.stationed and sim.state.devices.dev_0.zones.is_empty()
			and sim.storage_schema() == 42)
	game._workshop.tap(game._workshop._origin() + Vector2(40, 130))
	await process_frame
	var away: Vector2i = game._geo.district(TARGET).position + Vector2i(4, 4)
	_tap(game, atlas.projection.project(Vector2(away)))
	await process_frame
	for i in 1800:
		if game._sweeper_preview.get("phase") != &"pending":
			break
		game._process(0.0)
		await process_frame
	_check("Remote district routes independently of the tapped cell",
			atlas.zone_region() == TARGET and atlas._zone_phase == &"dispatch_ready"
			and atlas.button(&"zone_confirm").has_area() and sim.storage_schema() == 42
			and atlas._zone_trace.size() == 39 and Vector2i(atlas._zone_trace[-1].floor()) != away
			and atlas._zone_detail.contains("备份") and atlas._zone_detail.contains("处理场"))
	if atlas.button(&"zone_confirm").has_area():
		_tap(game, atlas.button(&"zone_confirm").get_center())
		await process_frame
		_check("Confirm once transfers ownership to real saved dispatch", not hud.is_region_open()
				and sim.storage_schema() == 44 and sim.state.devices.is_empty()
				and sim._sweeper_transit.contains("dev_0"))
	# Isolated read-only banner fixtures; no further simulation or slot writes.
	game._cancel_overlay()
	hud._banner_t = -1
	game._announce_sweeper_area({"level_id": 1, "waste_remaining": 0})
	_check("Empty center alone cannot advertise a completed sweep", not hud.is_banner_playing())
	game._announce_sweeper_area({"level_id": 2, "sweeper_area_cleared": true})
	_check("Remote clearance cannot announce local handoff", not hud.is_banner_playing())
	game._announce_sweeper_area({"level_id": 1, "sweeper_area_cleared": true})
	_check("Clear message names facility scope and player assignment", hud.is_banner_playing()
			and hud._banner_title.contains("处理场") and hud._banner_sub.contains("指定新地形"))
	hud._banner_t = -1
	game._announce_sweeper_area({"level_id": 1, "sweeper_area_cleared": true})
	_check("Clear message does not loop after dismissal", not hud.is_banner_playing())
	game.free()
	quit(0 if failed == 0 else 1)
