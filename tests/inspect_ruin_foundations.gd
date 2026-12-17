extends SceneTree

## 真实地理与 WorldView，不开存档。GPU 运行：--resolution 960x576
## --script res://tests/inspect_ruin_foundations.gd -- 960 OUT_DIR [VERSION]；宽屏用 1272。
## OUT_DIR 是已存在的独立证据目录，默认 g4。两镜覆盖完整干渠，不能只拍中段。
const Geo := preload("res://systems/world/world_geography.gd")
const W := preload("res://systems/world/waterways.gd")
const Terrain := preload("res://scenes/game/terrain_layer.gd")
const WORLD := Vector2i(2048, 1024)
const RUINS := {
	"hoist": Rect2i(45, 9, 7, 7), "south": Rect2i(17, 45, 7, 7), "east": Rect2i(50, 38, 5, 5),
	"gully-west": Rect2i(8, 20, 16, 3), "gully-east": Rect2i(24, 20, 16, 3),
}
var errors := 0
var output := ""
var camera := Camera2D.new()
var layer := Terrain.new()
var view := WorldView.new()
var geo: Geo


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if not ok:
		printerr("FAIL: ", label)
		errors += 1


func _capture(name: String) -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	await process_frame
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	_check(frame.save_png(output.path_join(name + ".png")) == OK, name + " save")
	return frame


func _inspect(key: String, area: Rect2i) -> void:
	var center := area.get_center()
	if key == "hoist":
		center += Vector2i(-5, -1)
	var bounds := Rect2(Vector2(center) - Vector2(15, 8), Vector2(30, 16))
	camera.position = Vector2(center) * Terrain.TILE
	camera.force_update_scroll()
	view.show()
	layer.hide()
	view.stream_pages(geo, 1, bounds)
	await _capture(key)
	view.hide()
	layer.show()
	layer.stream(geo, 1, bounds, 0)
	var image := await _capture(key + "-terrain")
	var unique := {}
	var blocked := 0
	var dark_tiles := 0
	var step := Terrain.TILE * 3
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var xy := Vector2i(x, y)
			var s := geo.surface(geo.absolute(1, xy))
			var matching: bool = s.glyph in ["~", "="] if key.begins_with("gully-") else s.glyph == "#"
			if s.depth == W.ROCK and matching and not view.sim.state.water.can_drive(
					view.sim.map, Vector2(xy) + Vector2.ONE * 0.5, 0.4):
				blocked += 1
			var p := image.get_size() / 2 + (xy - center) * step
			if not Rect2i(Vector2i.ZERO, image.get_size()).encloses(Rect2i(p, Vector2i.ONE * step)):
				_check(false, key + ": out of frame " + str(xy))
				continue
			var region := image.get_region(Rect2i(p, Vector2i.ONE * step))
			unique[hash(region.get_data())] = true
			var luminance := 0.0
			for j in range(1, step, 3):
				for i in range(1, step, 3):
					luminance += region.get_pixel(i, j).get_luminance()
			if luminance / (Terrain.TILE * Terrain.TILE) < 0.40:
				dark_tiles += 1
	print("RUIN ", key, " blocked=", blocked, " distinct=", unique.size(), " dark=", dark_tiles)
	_check(blocked == area.get_area(), key + ": collision and depth unchanged")
	_check(unique.size() * 4 >= area.get_area() * 3 and dark_tiles == 0, key + ": no repeated black boulder slab")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if DisplayServer.get_name() == "headless" or args.size() not in [2, 3] or int(args[0]) not in [960, 1272]:
		quit(2)
		return
	output = args[1]
	root.size = Vector2i(int(args[0]), 576)
	root.add_child(camera)
	root.add_child(layer)
	root.add_child(view)
	var version := int(args[2]) if args.size() == 3 else Geo.CONTINUITY
	geo = ConfigLoader.geography(2024, version, WORLD)
	if geo == null:
		printerr("unsupported world ", version)
		quit(2)
		return
	var cfg := geo.center_config(1)
	var sim := Simulation.new()
	sim.setup(cfg)
	view.setup(sim, cfg)
	print("RUIN GPU g", version, " ", RenderingServer.get_video_adapter_name(), " ", root.size, " ", cfg.landmarks)
	for key in RUINS:
		await _inspect(key, RUINS[key])
	for spot in [Vector2i(7, 29), Vector2i(59, 30), Vector2i(-1, 29)]:
		camera.position = Vector2(spot) * Terrain.TILE
		camera.force_update_scroll()
		layer.stream(geo, 1, Rect2(Vector2(spot) - Vector2(15, 8), Vector2(30, 16)), 0)
		await _capture("control-%d" % spot.x)
	print("RUIN GPU errors=", errors)
	quit(0 if errors == 0 else 1)
