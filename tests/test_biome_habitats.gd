extends SceneTree

## 06.1 / G09：从真实生成结果验证底物、锚点和封闭水面，不把美术样图当作地图。
const PATH := "res://data/biome_habitat_rules.gd"
const SEEDS := [0, 2024, 38157, ConfigLoader.MAX_WORLD_SEED]
const Water := preload("res://systems/world/waterways.gd")
var H: Variant
var passed := 0
var failed := 0


func _check(ok: bool, label: String) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _inventory() -> void:
	var used := {}
	var seeds := {"fiber_grass": 8, "starflower": 10, "copper_pine": 22, "silver_birch": 20,
		"oilpod_shrub": 14, "dune_grass": 9, "river_reed": 12, "floating_leaf": 16, "coastal_kelp": 24}
	var prices: bool = H.VERSION == 1 and H.PROFILES.size() == 7
	var bounds := true
	var textures := true
	for group in H.PROFILES.values():
		for id in group:
			var row: Dictionary = H.TYPES[id]
			used[id] = true
			var plant := seeds.has(id)
			prices = prices and row.price is int and row.price == seeds.get(id, 12) \
				and row.action == ("plant" if plant else "release") and not row.name.is_empty()
			var slot: int = group.find(id) if plant else 2
			bounds = bounds and row.quality == [5000, 6500, 9000][slot] and row.limit == [12, 8, 6][slot] \
				and row.goal == [6, 4, 4][slot] and row.period == [900, 1800, 2700][slot]
			var files := ["wildlife/%s" % id]
			if plant:
				files = ["flora/%s_pack" % id, "flora/%s_growth" % id, "flora/%s_loose" % id]
			for file in files:
				var art := load("res://assets/%s.png" % file) as Texture2D
				textures = textures and art != null and art.get_height() > 0 and art.get_width() > 0
	_check(used.size() == 15 and H.TYPES.size() == 15 and prices, "九种苗与六种动物价格有界，沿用两岸原价和引种类型")
	_check(bounds, "三类生长门槛、目标、容量和周期保留旧两岸参数")
	_check(textures, "实际加载九组种包、种子、生长图和全部动物贴图")


func _fit(cfg: Dictionary, result: Dictionary) -> bool:
	if result.is_empty() or result.profile == "west_water" or result.species != H.PROFILES[result.profile]:
		return false
	if result.profile == "industrial":
		return result.industrial_pending and result.species.is_empty() and result.anchors.is_empty()
	if result.industrial_pending or result.anchors.size() != result.species.size():
		return false
	var seen := {}
	var map := TestMap.new()
	map.setup(cfg.map_width, cfg.map_height, cfg.blocked_cells)
	var wet := Water.new()
	wet.bind_map(cfg)
	for id in result.species:
		if result.anchors[id].size() != H.TYPES[id].limit:
			return false
		for point: Vector2i in result.anchors[id]:
			if seen.has(point) or not Rect2i(1, 1, cfg.map_width - 2, cfg.map_height - 2).has_point(point):
				return false
			seen[point] = true
			if id in ["coastal_kelp", "floating_leaf"]:
				if wet.terrain(point) != Water.SURFACE:
					return false
				continue
			if map.is_cell_blocked(point) or wet.terrain(point) != Water.LAND:
				return false
			if result.profile in ["forest", "meadow"] and wet.rows[point.y][point.x] != "g":
				return false
			if result.profile == "dry" and wet.rows[point.y][point.x] not in H.DRY:
				return false
			if id in ["river_frog", "river_reed", "shore_crab"]:
				var bank := false
				for d in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
					bank = bank or wet.terrain(point + d) == Water.SURFACE
				if not bank:
					return false
	return true


## 已种草的旧岸口不保存坐标。按旧全局生态版本读回后应仍在同区同种、同一组锚点。
func _old_bank(cfg: Dictionary, result: Dictionary) -> bool:
	var sim := Simulation.new()
	sim.setup(cfg)
	var w := sim.state
	w.industry.coins = 8
	for id in w.wastes.keys():
		while w.has_waste(id):
			w.take_one_waste(id)
	sim.advance_to(1)
	var payload := {"world_seed": w.world_seed, "level_id": w.level_id, "species": "fiber_grass", "quantity": 1}
	for action in ["buy_specimen", "introduce_species"]:
		if not sim.submit({"type": action, "payload": payload}).ok:
			return false
	var old := sim.snapshot()
	old.schema_version = 19
	old.unlocked_level = cfg.level_id
	old.erase("visited")
	old.erase("waypoints")
	old.water.erase("diving")
	old.erase("journal")
	old.ecology.version = 1
	var copy := Simulation.new()
	if not copy.restore(JSON.parse_string(JSON.stringify(old, "", true, true))).ok:
		return false
	var restored := ConfigLoader.load_level_config(copy.state.level_id - 1, copy.state.world_seed)
	return copy.query().populations == {"fiber_grass": 1} and copy.snapshot().ecology.plots == old.ecology.plots \
		and H.profile(restored) == result


func _native() -> void:
	var profiles := ["meadow", "meadow", "industrial", "dry", "dry", "dry", "forest", "forest", "forest",
		"forest", "marsh", "marsh", "industrial", "industrial", "industrial", "industrial", "coast", "dry", "coast", "meadow"]
	for seed_value in SEEDS:
		var repeat := true
		var suitable := true
		var native := true
		var audit := []
		for i in ConfigLoader.load_level_list().size():
			var cfg := ConfigLoader.load_level_config(i, seed_value)
			var original: Dictionary = cfg.duplicate(true)
			var result: Dictionary = H.profile(cfg)
			var check: Dictionary = H.profile(ConfigLoader._build_level_config(i, seed_value))
			repeat = repeat and cfg == original and result == check
			if i < 2:
				repeat = repeat and _old_bank(cfg, result)
			if not _fit(cfg, result):
				suitable = false
				print("无合适锚点 ", seed_value, " 区", i + 1, " ", result)
			if result.get("profile") != profiles[i]:
				native = false
			audit.append(result.get("profile", "none"))
		print("HABITATS ", seed_value, " ", " ".join(audit))
		_check(suitable and audit.size() == 20, "%d：20区锚点不重叠，地表及浅岸类型适配" % seed_value)
		_check(native, "%d：与原生地貌匹配，工业区域不冒充种植完成" % seed_value)
		_check(repeat, "%d：绕过缓存重建一致，旧两岸 v19 实际引种 JSON 重开不漂移" % seed_value)


func _water() -> void:
	for seed_value in SEEDS:
		var sim := Simulation.new()
		sim.setup(ConfigLoader.load_level_config(0, seed_value))
		var w := sim.state
		var before := sim.snapshot()
		var result: Dictionary = H.west_water(w)
		var valid: bool = result.get("profile") == "west_water" and sim.snapshot() == before and w.water.equipment == 0
		if not valid:
			_check(false, "西部水域应存在")
			return
		var used := {}
		for gear in ["float", "dive"]:
			w.add_materials(Water.FLOAT if gear == "float" else Water.DIVE)
			valid = valid and w.water.install(w, gear) == &""
			for id in result.species:
				if (id == "reef_fish") != (gear == "dive"):
					continue
				valid = valid and result.anchors[id].size() == H.TYPES[id].limit
				for point: Vector2i in result.anchors[id]:
					var pos := Vector2(point) + Vector2.ONE * 0.5
					valid = valid and not used.has(point) and point.x < 0 and w.water.terrain(point) == w.water.equipment \
						and not w.water.route_to_station(sim.map, pos, w.robot.radius).is_empty()
					used[point] = true
		_check(valid and used.size() == 26 and result == H.west_water(w),
			"%d：不送装备；负横坐标浅海、镜湖、深水锚点按真实模块可通航" % seed_value)
		w.water.tiles.fill(Water.REEF)
		_check(H.west_water(w).is_empty(), "%d：封闭礁石不能冒充通航水面" % seed_value)


func _fallback() -> void:
	var cfg := ConfigLoader.load_level_config(11, 38157)
	var raw := RegionGenerator._fallback({"seed": cfg.seed})
	cfg.merge(ConfigLoader._normalize_generated(raw), true)
	var dry: Dictionary = H.profile(cfg)
	_check(dry.get("profile") == "dry" and dry.fallback and dry.traits.water == 0 and _fit(cfg, dry),
		"湿地保底图仅有边框水，使用真实沙砾种群，不假造浮叶栖地")
	var old: Dictionary = dry.duplicate(true)
	if not dry.is_empty():
		dry.species.clear()
		dry.anchors.clear()
	_check(old == H.profile(cfg), "结果隔离；刷新不能污染目录或重排已有位置")
	var trapped := Vector2i(cfg.robot_pos)
	for d in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var p: Vector2i = trapped + d
		cfg.blocked_cells.append([p.x, p.y])
	_check(H.profile(cfg).is_empty(), "孤岛未连通，不能只按全图面积通过")
	_check(H.profile({}).is_empty() and H.profile(ConfigLoader.load_test_map()).is_empty(),
		"缺图和测试地图不冒充有效原生栖地")


func _init() -> void:
	SaveManager.use_test_directory()
	if _check(ResourceLoader.exists(PATH), "生态物种适配表已接入"):
		H = load(PATH)
		_inventory()
		_native()
		_water()
		_fallback()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
