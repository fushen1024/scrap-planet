extends SceneTree

const Art := preload("res://scenes/game/habitat_visuals.gd")
const FLORA := ["fiber_grass", "starflower", "dune_grass", "oilpod_shrub",
	"copper_pine", "silver_birch", "river_reed", "floating_leaf", "coastal_kelp"]
const FAUNA := ["meadow_butterfly", "dune_lizard", "forest_squirrel", "river_frog", "shore_crab", "reef_fish"]
## G09：水域和陆地共用真实地图，只有主动购买并投放后才绘制。夹具只预置清理和周转金。
## 图形验收：--script res://tests/test_biome_visuals.gd -- --capture；同一镜头同一 tick 比对。
const Water := preload("res://systems/world/waterways.gd")
const SAMPLES := {"dry": 4, "forest": 9, "marsh": 11, "coast": 17, "meadow": 20, "west_water": 1}
const SPECIES := {
	"dry": {"dune_grass": 12, "oilpod_shrub": 8, "dune_lizard": 6},
	"forest": {"copper_pine": 12, "silver_birch": 8, "forest_squirrel": 6},
	"marsh": {"river_reed": 12, "floating_leaf": 8, "river_frog": 6},
	"coast": {"coastal_kelp": 12, "shore_crab": 6},
	"meadow": {"fiber_grass": 12, "starflower": 8, "meadow_butterfly": 6},
	"west_water": {"coastal_kelp": 12, "floating_leaf": 8, "reef_fish": 6},
}
const EXPECTED := 66
var camera := Camera2D.new()
var view := WorldView.new()
var capture := false
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _art() -> void:
	for id in FLORA + FAUNA:
		var texture := load(Art.sprite_path(id)) as Texture2D
		var frame := Art.sprite_region(id)
		var size := 16 if id == "meadow_butterfly" else 24
		_check("图集取样不裁掉或重复个体 " + id, texture != null \
			and Rect2(Vector2.ZERO, texture.get_size()).encloses(frame) \
			and frame == Rect2(48 if id in FLORA else 0, 0, size, size))
	_check("未知物种不能构造任意资源路径", Art.sprite_path("../world").is_empty()
		and Art.sprite_region("").size == Vector2.ZERO)


func _prepare(level: int, seed_value: int) -> Simulation:
	var cfg := ConfigLoader.load_level_config(level - 1, seed_value)
	var sim := Simulation.new()
	sim.setup(cfg)
	sim.state.industry.coins = 2000
	for key in sim.state.wastes.keys():
		while sim.state.has_waste(key):
			sim.state.take_one_waste(key)
	if level == 1:
		sim.state.water.equipment = Water.DEEP
		for id in sim.state.water.finds:
			sim.state.water.taken[id] = true
	sim.advance_to(sim.state.tick + 1)
	view.setup(sim, cfg)
	return sim


func _valid(bed: Variant, profile: String, sim: Simulation) -> bool:
	var seen := {}
	if not bed.active or bed.profile != profile or bed.sites.size() != SPECIES[profile].size():
		return false
	for id in SPECIES[profile]:
		var positions: Array = bed.sites.get(id, [])
		if positions.size() != SPECIES[profile][id]:
			return false
		for cell: Vector2i in positions:
			if seen.has(cell):
				return false
			seen[cell] = true
			if profile == "west_water":
				var depth := Water.DEEP if id == "reef_fish" else Water.SURFACE
				if cell.x >= 0 or sim.state.water.terrain(cell) != depth:
					return false
			elif not Rect2i(0, 0, 64, 64).has_point(cell):
				return false
	return true


func _clipped(bed: Variant, sim: Simulation) -> bool:
	var water := sim.state.water
	for id in bed.sites:
		for i in bed.sites[id].size():
			var cell: Vector2i = bed.sites[id][i]
			var box: Rect2 = bed._boxes[id][i]
			if box.get_center() != (Vector2(cell) + Vector2.ONE * 0.5) * WorldView.TILE:
				return false
			var first := Vector2i((box.position / WorldView.TILE).floor())
			var last := Vector2i((box.end / WorldView.TILE).ceil())
			for y in range(first.y, last.y):
				for x in range(first.x, last.x):
					if water.terrain(Vector2i(x, y)) != water.terrain(cell):
						return false
	return true


func _send(sim: Simulation, profile: String, action: StringName) -> bool:
	for species in SPECIES[profile]:
		var data := {"species": species, "quantity": SPECIES[profile][species],
			"world_seed": sim.state.world_seed, "level_id": sim.state.level_id}
		if profile == "west_water":
			data.zone = profile
		var result := sim.submit({"type": action, "payload": data})
		if not result.ok:
			print("  ", action, " ", species, ": ", result.code)
			return false
	return true


func _shots(profile: String, sites: Dictionary, stage: String) -> Dictionary:
	var result := {}
	if not capture:
		return result
	for species in sites:
		var cell: Vector2i = sites[species][0]
		var focus := (Vector2(cell) + Vector2.ONE * 0.5) * WorldView.TILE
		var viewport := view.get_viewport_rect().size
		var start := Vector2(-Water.WIDTH if profile == "west_water" else 0, 0) * WorldView.TILE
		var end := Vector2(64, 64) * WorldView.TILE
		camera.position = focus.clamp(start + viewport * 0.5, end - viewport * 0.5)
		camera.force_update_scroll()
		view.queue_redraw()
		await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		var path := "res://dist/biome-%s-%s-%s-%d.png" % [profile, species, stage, frame.get_width()]
		if frame.save_png(path) != OK:
			_check(path, false)
		# 相机靠边时目标不在正中；只对照这一格，防止别处的变化掩盖漏画。
		var scale_factor := Vector2(frame.get_size()) / viewport
		var center := (focus - camera.get_screen_center_position() + viewport * 0.5) * scale_factor
		var size := scale_factor * WorldView.TILE
		var crop := Rect2i(Vector2i(center - size * 0.5), Vector2i(size))
		result[species] = hash(frame.get_region(crop).get_data())
	return result


func _profile(profile: String) -> void:
	var wet := profile == "west_water"
	var key := "water_populations" if wet else "populations"
	var sim := _prepare(SAMPLES[profile], 38157)
	var bed = view.get("_water_habitat" if wet else "_habitat")
	var marks := _valid(bed, profile, sim)
	_check(profile + " 物种对应唯一真实地图位置", marks)
	if not marks:
		return
	var sites: Dictionary = bed.sites.duplicate(true)
	var rules = load("res://data/biome_habitat_rules.gd")
	var desc: Dictionary = rules.west_water(sim.state) if wet else rules.profile(view._world_config)
	_check(profile + " 不另造生境落点", sites == desc.anchors)
	_check(profile + " 整个精灵不越水岸、不越深度", _clipped(bed, sim))
	var clean := sim.query({"kind": "collection"})
	_check(profile + " 恢复地表不等于已引种", clean.has(key) and clean[key].is_empty())
	var bought := _send(sim, profile, &"buy_specimen")
	_check(profile + " 苗种背包不计入种群", bought and sim.query({"kind": "collection"})[key].is_empty())
	var before := await _shots(profile, sites, "empty")
	var ok := _send(sim, profile, &"introduce_species")
	var live := sim.query({"kind": "collection"})
	ok = ok and live[key] == SPECIES[profile]
	for species in sites:
		ok = ok and bed.count_for(species, live[key]) == sites[species].size() \
			and bed.count_for(species, {species: 9999}) == sites[species].size() \
			and bed.count_for(species, {species: -3}) == 0
	_check(profile + " 按真实投放数显示且限于容量", ok and bed.count_for("未知", {"未知": 8}) == 0)
	var saved := sim.snapshot()
	var after := await _shots(profile, sites, "live")
	for id in before:
		if before[id] == after[id]:
			_check(profile + " 投放后目标格画面应变化 " + id, false)
	_check(profile + " 绘制不改存档、海陆不串种群", sim.snapshot() == saved
		and live.get("populations" if wet else "water_populations", {}).is_empty())
	var preview := WorldView.new()
	preview.preview_only = true
	preview.setup(sim, view._world_config)
	var other = preview.get("_water_habitat" if wet else "_habitat")
	_check(profile + " 重建预览坐标不漂移", other.sites == sites and preview._art == view._art)
	preview.free()


func _run() -> void:
	_art()
	capture = OS.get_cmdline_user_args().has("--capture")
	if capture and DisplayServer.get_name() == "headless":
		_check("截图必须在图形模式运行", false)
		quit(1)
		return
	root.add_child(view)
	view.set_process(false)
	root.add_child(camera)
	await process_frame
	_check("海岸与陆地分开绘制", view.get("_water_habitat") != null)
	if view.get("_water_habitat") != null:
		for profile in SAMPLES:
			await _profile(profile)
		_prepare(3, 2024)
		_check("切到工业区不残留海陆种群", not view.get("_water_habitat").active and view.get("_water_habitat").sites.is_empty()
			and not view.get("_habitat").active and view.get("_habitat").sites.is_empty())
	view.free()
	camera.free()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))
