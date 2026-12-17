extends SceneTree

## UI contract only: real HUD/Atlas/Workshop nodes with a read-only synthetic view.
const WorkshopPanel := preload("res://scenes/game/workshop.gd")
const SEED := 38157
const SHAPE := Vector2i(512, 256)
var hud: GameHud
var atlas: RefCounted
var sim: Simulation
var places: Array
var picks: Array[Dictionary] = []
var confirms: Array[int] = []
var closes := 0
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _ck(label: String, ok: bool) -> bool:
	print("[PASS] " if ok else "[FAIL] ", label)
	passed += int(ok)
	failed += int(not ok)
	return ok


func _frame() -> void:
	await process_frame
	await process_frame


func _tap(point: Vector2, finger := 0) -> void:
	_touch(point, finger, true)
	_touch(point, finger, false)


func _touch(point: Vector2, finger: int, down: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.index = finger
	event.pressed = down
	event.position = point
	hud.atlas_input(event, point)


func _drag(point: Vector2, finger: int) -> void:
	var event := InputEventScreenDrag.new()
	event.index = finger
	event.position = point
	hud.atlas_input(event, point)


func _button(key: StringName) -> Rect2:
	return atlas.call("button", key)


func _choose(device: String) -> bool:
	var data := sim.query({"kind": "atlas"})
	hud.set_atlas_data(data)
	return hud.call("open_zone_atlas", places, 0, data.waypoints, data.visited, {}, device)


func _run() -> void:
	hud = GameHud.new()
	hud.size = Vector2(320, 192)
	root.add_child(hud)
	if not _ck("GameHud has a dedicated zone atlas modal", hud.has_method("open_zone_atlas")
			and hud.has_method("set_zone_atlas_preview") and hud.has_signal("zone_region_requested")
			and hud.has_signal("zone_confirm_requested") and hud.has_signal("zone_map_closed")):
		quit(1)
		return
	atlas = hud.get("_atlas")
	places = ConfigLoader.load_level_list()
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED, 4, SHAPE))
	var geo := ConfigLoader.geography(SEED, 4, SHAPE)
	hud.set_geography(geo, 1)
	hud.refresh(sim.query())
	hud.connect("zone_region_requested", func(request: int, id: int): picks.append({"request": request, "id": id}))
	hud.connect("zone_confirm_requested", func(request: int): confirms.append(request))
	hud.connect("zone_map_closed", func(): closes += 1)
	_ck("live zone purpose opens Atlas without changing world", _choose("陆地机 1"))
	var projection: RefCounted = atlas.get("projection")
	var box: Rect2 = projection.call("map_box")
	var target: Vector2 = projection.call("project", Vector2(geo.district(1).get_center()))
	_tap(target)
	_ck("before draw the destination tap is ignored", picks.is_empty())
	await _frame()
	_ck("zone opens on the whole world, not a factory detail", is_equal_approx(projection.get("scale"), projection.call("minimum"))
			and projection.get("scale") < 1.0)
	_ck("zone modal omits ordinary map actions and cell fallback", not _button(&"travel").has_area()
			and not _button(&"guide").has_area() and not _button(&"dock").has_area()
			and not _button(&"slots").has_area() and not _button(&"zone_local").has_area())
	_tap(target)
	if not _ck("full map tap selects the entire home district", picks.size() == 1 and picks[0].id == 1):
		quit(1)
		return
	var first: int = picks[0].request
	await _frame()
	_ck("pending has no confirm hit zone", not _button(&"zone_confirm").has_area())
	_ck("late wrong serial rejected", not hud.call("set_zone_atlas_preview", first + 1, &"local_ready",
			PackedVector2Array(), "不应显示"))
	var footer := Vector2(hud.size.x - 50, hud.size.y - 13)
	_touch(footer, 3, true)
	_ck("matching ready preview accepted", hud.call("set_zone_atlas_preview", first, &"local_ready",
			PackedVector2Array(), "本区"))
	_ck("ready data alone does not draw or permit confirm", not _button(&"zone_confirm").has_area())
	await _frame()
	var confirm := _button(&"zone_confirm")
	_touch(footer, 3, false)
	_ck("a finger pressed during pending cannot confirm after paint", confirms.is_empty())
	_ck("confirm is safely contained in rendered footer", confirm.has_area()
			and Rect2(Vector2.ZERO, hud.size).encloses(confirm))
	_tap(confirm.get_center())
	_tap(confirm.get_center(), 1)
	_ck("painted confirm emits exact current serial once", confirms == [first])
	_ck("consumed ready preview cannot recreate confirm", not hud.call("set_zone_atlas_preview", first,
			&"local_ready", PackedVector2Array(), "不应显示"))
	await _frame()
	# Exercise every named region on the initial scale, including all four map edges.
	var all_regions := true
	for place: Dictionary in places:
		var district := geo.district(place.id)
		for cell: Vector2i in [district.position + Vector2i.ONE, district.end - Vector2i(2, 2)]:
			var pixel: Vector2 = projection.call("project", Vector2(cell) + Vector2.ONE * 0.5)
			var previous_count := picks.size()
			_tap(pixel)
			await _frame()
			all_regions = all_regions and picks.size() == previous_count + 1 and picks[-1].id == place.id
	_ck("all 20 district edges choose by ownership, without zoom or a walkable cell", all_regions)
	var count := picks.size()
	var a := box.get_center()
	_touch(a, 1, true)
	_touch(a + Vector2(18, 0), 2, true)
	_drag(a + Vector2(30, 0), 2)
	_touch(a + Vector2(30, 0), 2, false)
	_touch(a, 1, false)
	await _frame()
	_ck("two-finger pinch and release emit no region", picks.size() == count)
	_tap(_button(&"fit").get_center())
	await _frame()
	_tap(_button(&"zone_next").get_center())
	await _frame()
	_ck("next wraps 20 to 1 and displays the correct name", picks[-1].id == 1 and atlas.call("zone_name") == places[0].name)
	_tap(_button(&"zone_prev").get_center())
	await _frame()
	_ck("previous wraps 1 to 20 without zoom", picks[-1].id == 20 and atlas.call("zone_name") == places[19].name)
	_tap(_button(&"zone_here").get_center())
	await _frame()
	_ck("home selects current region, never the old point picker", picks[-1].id == 1 and hud.is_zone_atlas_open())
	_tap(_button(&"zone_next").get_center())
	await _frame()
	if not _ck("fresh named pick supersedes prior serial", picks[-1].id == 2 and picks[-1].request > first):
		quit(1)
		return
	var second: int = picks[-1].request
	for status in [&"unvisited", &"no_route", &"budget", &"stale", &"busy", &"unavailable"]:
		_ck("typed refusal has no living confirm: " + str(status),
				hud.call("set_zone_atlas_preview", second, status, PackedVector2Array(), "派工未确认"))
		await _frame()
		_ck("denied footer omits confirm: " + str(status), not _button(&"zone_confirm").has_area())
	var local: Vector2 = Vector2(geo.district(1).get_center()) + Vector2.ONE * 0.5
	var remote: Vector2 = Vector2(geo.anchor(2)) + Vector2(10.5, 20.5)
	var route := PackedVector2Array([local, remote])
	_ck("a terminal refusal cannot be revived by a late ready callback",
			not hud.call("set_zone_atlas_preview", second, &"dispatch_ready", route, "不应显示"))
	var far_edge := geo.district(2).end - Vector2i(3, 3)
	_tap(projection.call("project", Vector2(far_edge)))
	await _frame()
	if not _ck("dispatch uses a newly selected serial", picks[-1].id == 2 and picks[-1].request > second):
		quit(1)
		return
	var third: int = picks[-1].request
	_ck("remote pick cannot be accepted as local", not hud.call("set_zone_atlas_preview", third,
			&"local_ready", PackedVector2Array(), "不应显示"))
	_ck("dispatch-ready in a different district cannot enable confirm",
			not hud.call("set_zone_atlas_preview", third, &"dispatch_ready",
			PackedVector2Array([remote, local]), "不应显示"))
	_ck("ready route to a different cell inside selected district", hud.call("set_zone_atlas_preview", third,
			&"dispatch_ready", route, "跨区"))
	await _frame()
	_ck("dispatch-ready draws confirm without applying a command", _button(&"zone_confirm").has_area()
			and confirms == [first] and sim.state.tick == 0 and sim.state.devices.is_empty())
	hud.atlas_cancel_input()
	await _frame()
	_ck("focus/resize invalidation discards preview and rejects its late result",
			not _button(&"zone_confirm").has_area() and not hud.call("set_zone_atlas_preview", third,
			&"dispatch_ready", route, "不应显示"))
	_tap(_button(&"zone_close").get_center())
	_ck("cancel has no point-selection fallback", closes == 1 and not hud.is_region_open())
	_ck("new modal still accepts a distinct request", _choose("陆地机 2"))
	await _frame()
	hud.atlas_back()
	_ck("modal Back cancels rather than activate a navigation control",
			closes == 2 and not hud.is_region_open() and confirms == [first])
	await _large_map()
	await _fleet_view()
	hud.queue_free()
	await _frame()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed != 0))


func _large_map() -> void:
	var large := Vector2i(2048, 1024)
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED, 4, large))
	var geo := ConfigLoader.geography(SEED, 4, large)
	hud.set_geography(geo, 1)
	hud.refresh(sim.query())
	hud.size = Vector2(424, 192)
	_ck("large world on wide layout opens the same region picker", _choose("陆地机 1"))
	await _frame()
	var projection: RefCounted = atlas.get("projection")
	var all_regions := true
	for place: Dictionary in places:
		var pixel: Vector2 = projection.call("project", Vector2(geo.district(place.id).get_center()))
		var prior := picks.size()
		_tap(pixel)
		await _frame()
		all_regions = all_regions and picks.size() == prior + 1 and picks[-1].id == place.id
	_ck("every large-world district is accessible at overview scale", all_regions)
	var box: Rect2 = projection.call("map_box")
	var start := box.get_center()
	var distance: float = projection.get("scale") * geo.district(2).size.x * 0.5
	_touch(start, 1, true)
	_drag(start - Vector2(distance, 0), 1)
	_touch(start - Vector2(distance, 0), 1, false)
	await _frame()
	var parts: Array = atlas.call("_district_parts", 2, projection.call("visible"))
	var split_ok := parts.size() == 2
	for part: Rect2 in parts:
		var prior := picks.size()
		_tap(part.get_center())
		await _frame()
		split_ok = split_ok and picks.size() == prior + 1 and picks[-1].id == 2
	_ck("both pieces of a panned district select the same owner across the seam", split_ok)
	hud.atlas_back()
	await _frame()


func _fleet_view() -> void:
	var panel := WorkshopPanel.new()
	panel.tab = 7
	panel.size = Vector2(320, 192)
	root.add_child(panel)
	var view := sim.query({"kind": "industry"})
	view["sweeper_transit"] = [{"id": "dev_0", "region": 2, "status": &"blocked"}]
	panel.refresh(view)
	await _frame()
	panel.tap(panel._origin() + Vector2(165, 167))
	_ck("read-only in-transit deck is reachable with zero local machines", panel.get("_fleet_transit_open"))
	_ck("explicit local phase takes precedence; legacy mode still renders",
			panel.call("_sweeper_phase", {"phase": &"moving", "mode": "collect", "paused": false}) == "驶向废品"
			and panel.call("_sweeper_phase", {"mode": "collect", "paused": false}) == "采集")
	_ck("no writes or device creation from opening a status deck", sim.state.tick == 0 and sim.state.devices.is_empty())
	panel.queue_free()
	await _frame()
