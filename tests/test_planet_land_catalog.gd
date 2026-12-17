extends "res://tests/test_seed_journey.gd"

const AtlasDriver := preload("res://tests/world42_atlas_driver.gd")

## 通过真实旧档槽和地图按钮进入 v2 冷面板。在此之前不得生成目标世界程序区对照。
const Tracker := preload("res://systems/eco/planet_tracker.gd")
const Rules := preload("res://data/biome_habitat_rules.gd")
const Recovery := preload("res://systems/eco/planet_recovery.gd")


func _keys(table: Dictionary, n: int) -> Array:
	var keys := []
	for key: Vector3i in table:
		if key.x == n and key.z >= 3:
			keys.append(key.z + 1)
	return keys


func _cold_panel() -> void:
	# 新空槽使用 v3；原 BQ 摘要验证的是 v2，不能用 v3 生成结果替换旧 oracle。
	var seed_fixture := Simulation.new()
	seed_fixture.setup(ConfigLoader.load_level_config(0, SEED_A))
	var raw := seed_fixture.snapshot()
	raw.schema_version = 41
	raw.unlocked_level = 1
	raw.erase("visited")
	raw.erase("waypoints")
	raw.water.erase("diving")
	raw.saved_at = 1700000000
	raw.last_wall_time = raw.saved_at
	if not _check("只在隔离测试目录构造旧版首岸档", SaveManager.is_test_directory()):
		return
	var file := FileAccess.open(SaveManager.path(SaveManager.SAVE), FileAccess.WRITE)
	if not _check("旧版首岸测试档可写", file != null):
		return
	file.store_string(JSON.stringify(raw, "", true, true))
	file.close()
	_boot()
	var menu = game._slots
	_tap(menu.slot_rect(1))
	if not _check("从真实槽窗继续旧版选种首岸", not menu.visible and game.sim != null
			and game.sim.state.world_seed == SEED_A and game.sim.state.level_id == 1
			and game.sim.state.generator_version == 2):
		return
	game._open_region_select()
	await process_frame
	await process_frame
	var before := game.sim.snapshot()
	var key := "%d:%d:0x0:%d" % [SEED_A, 2, Rules.VERSION]
	if not _check("真实冷入口，无同种子程序图、候选或旧模板", not Tracker._templates.has(key)
			and _keys(ConfigLoader._levels, SEED_A).is_empty() and _keys(ConfigLoader._pending_land, SEED_A).is_empty()):
		return
	await AtlasDriver.action(game._hud, &"planet")
	await process_frame
	await process_frame
	var panel = game._workshop.planet
	var cached := _keys(ConfigLoader._levels, SEED_A)
	print("BQ 38157 cold program maps=", cached)
	_check("只看面板不建立程序区整图或偷偷预览", cached.is_empty()
			and _keys(ConfigLoader._pending_land, SEED_A).is_empty())
	var report := game.sim.query({"kind": "planet"})
	_check("正式点击显示二十一地真实面积、清单与未访状态", panel.active and panel.mode == "live"
			and report == panel.live and report.area == 84992 and report.regions.size() == 21
			and report.remaining == report.total and not report.regions.region_20.visited
			and report.regions.west_water.area == 3072 and report.completed_tick == -1)
	_check("首次报告、全区模板、污染基线及原生顺序与旧整图相同", _report_hash(game.sim, report) == FIRST)
	_check("再次查询不改原生清单、货品、时钟或生态", Tracker._templates.has(key)
			and before == game.sim.snapshot() and game.sim.query({"kind": "planet"}) == report)
	game._press(game._workshop._origin() + Vector2(257, 167), 2)
	await process_frame
	_check("关闭星球面板后恢复游戏", not panel.active and not game._workshop.visible)


## 沿用 test_land_pages 的接缝夹具；起始位置不是从空档实走获得的。
func _after_close() -> void:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(2, SEED_A))
	for edge in sim.state.water.roads:
		if edge.target == 4:
			sim.state.robot.pos = edge.center - Vector2(edge.dir)
	game._start_session(sim)
	game._audio_enabled = false
	game._vibration_enabled = false
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	var near := game._neighbor
	var key := Vector3i(SEED_A, 2, 3)
	_check("关窗后第三至第四区仍走冷邻区分页", game._neighbor_id == 4 and near != null
			and near.paged_terrain and near._terrain_rows.is_empty() and not game._neighbor_config.has("terrain_rows")
			and not ConfigLoader._levels.has(key))
	for i in 24:
		_step(Vector2.UP)
		if sim.state.level_id == 4:
			break
	_step(Vector2.ZERO)
	_check("摇杆真实越线才提升四区，盐、原生件和接缝水面不变", sim.state.level_id == 4
			and sim.state.seed_value == 1803844358 and sim.state.initial_waste_count == 78
			and hash(sim.state.water.rows) == 3447987579 and ConfigLoader._levels.has(key))


## Godot 4.7.2 / BO 14d0610 独立整图算法的字节摘要。顺序属于验收内容。
const FIRST := "59ee66549b10e46cf6461d7ba2ee0eb9911eadf4aa088b38a1cf7ab7fe27f8fc"
const RETRIED := "02986a0c264ba285fe8eb759675ad4bce3fffb0b12d6313c67d4c84eecfcc4b9"


func _report_hash(sim: Simulation, report: Dictionary) -> String:
	var sha := HashingContext.new()
	sha.start(HashingContext.HASH_SHA256)
	var tracker = sim.state.planet
	sha.update(var_to_bytes([report, tracker._zones, tracker._score._catalog, tracker._score._water_ids]))
	return sha.finish().hex_encode()


func _mixed_cache() -> void:
	var seed_value := 790
	var key := Vector3i(seed_value, 2, 11)
	var warm := ConfigLoader.load_level_config(4, seed_value)
	var a := ConfigLoader.preview_land(key.z, seed_value)
	var b := ConfigLoader.preview_land(13, seed_value)
	ConfigLoader.preview_scenery(a.config, a.plan)
	var projected: Array = a.plan.page(Vector2i(4, 7))
	a.config.decorations.clear()
	a.plan._mask.fill(0)
	b.config.wastes.clear()
	var old := ConfigLoader._pending_land.duplicate(true)
	var loaded := _keys(ConfigLoader._levels, seed_value)
	var rec := Recovery.new()
	_check("独立清单仍用真实重试盐、面积与西水原生件", rec.setup(seed_value) and rec._area == 84992
			and rec._catalog["12"].seed == 933259215 and rec._water_ids.size() == 23)
	_check("独立清单不挤掉待进入的两张邻图或生成新热图", old.size() == 2 and loaded == [5]
			and _keys(ConfigLoader._levels, seed_value) == loaded and ConfigLoader._pending_land.keys() == old.keys()
			and ConfigLoader._pending_land == old)
	var loader: Script = load("res://core/config_loader.gd")
	if not _check("提供不缓存完整程序图的清单入口", loader.has_method("catalog_land")):
		return
	var lightweight: Dictionary = loader.call("catalog_land", 6, seed_value, false)
	var rules: Script = Rules
	_check("纯计数用的缺景物元数据不可作为栖息地依据", not lightweight.config.has("decorations")
			and rules.call("profile", lightweight.config, lightweight.plan).is_empty())
	var repeated: Dictionary = loader.call("catalog_land", key.z, seed_value, true)
	if not _check("外部投影破坏不能改变清单和原有景物", repeated.get("plan") != null
			and repeated.config.generator_attempt == 4 and not repeated.config.decorations.is_empty()
			and repeated.plan.page(Vector2i(4, 7)) == projected and repeated.plan != old[key].plan):
		return
	repeated.plan._mask.fill(0)
	repeated.config.wastes.clear()
	var hot: Dictionary = loader.call("catalog_land", 4, seed_value, true)
	_check("热图沿用完整配置，不另建计划", hot.plan == null and hot.config == warm)
	hot.config.wastes.clear()
	_check("热图副本不能反写缓存；越界不选图", ConfigLoader.load_level_config(4, seed_value) == warm
			and loader.call("catalog_land", -1, seed_value, true).is_empty()
			and loader.call("catalog_land", 20, seed_value, true).is_empty()
			and loader.call("catalog_land", 2, -1, true).is_empty())
	var sha := HashingContext.new()
	sha.start(HashingContext.HASH_SHA256)
	var valid := true
	for i in range(3, 20):
		var bundle: Dictionary = loader.call("catalog_land", i, seed_value, true)
		var cfg: Dictionary = bundle.config
		var profile: Dictionary = rules.call("profile", cfg, bundle.plan)
		valid = valid and (bundle.plan == null) == (i == 4) and cfg.has("terrain_rows") == (i == 4)
		if i == 11:
			var forged := cfg.duplicate(true)
			forged.seed += 1
			forged.map_id = "gen_%d" % forged.seed
			_check("无行配置不能冒充完整地图，计划与盐必须配对", Rules.profile(cfg).is_empty()
					and rules.call("profile", forged, bundle.plan).is_empty())
			forged = cfg.duplicate(true)
			forged.world_seed += 1
			_check("同一盐和阻挡不能冒充另一世界", rules.call("profile", forged, bundle.plan).is_empty())
			forged = cfg.duplicate(true)
			forged.level_id = 4
			forged.level_index = 3
			_check("同一盐和阻挡不能冒充另一地区", rules.call("profile", forged, bundle.plan).is_empty())
			forged = cfg.duplicate(true)
			forged.generator_attempt -= 1
			_check("来源包括真实重试次数，私有副本保持配对", rules.call("profile", forged, bundle.plan).is_empty()
					and rules.call("profile", cfg, bundle.plan.copy()) == profile)
		var field := PollutionField.new()
		field.setup(cfg.map_width, cfg.map_height)
		for row in cfg.wastes:
			field.stamp(row.pos, 0.55, 2.0)
		field.mark_baseline()
		sha.update(var_to_bytes([cfg.map_id, cfg.seed, cfg.get("generator_attempt", -1), cfg.blocked_cells,
				cfg.facilities, cfg.wastes, cfg.landmarks, cfg.decorations, cfg.buildings, profile,
				field.copy_baseline(), field._dirty_total]))
	_check("十七区有序资源、地标、底物、锚点和污染基线逐字节等于旧版", valid and sha.finish().hex_encode() == RETRIED)
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, seed_value))
	var report := sim.query({"kind": "planet"})
	_check("正式模板继承相同结果，仍不提升或替换任何邻区", _report_hash(sim, report)
			== "1814e2f1d99c9137288fca70aa1586d742934c7ece8a13e76777e1728c493370"
			and _keys(ConfigLoader._levels, seed_value) == loaded and ConfigLoader._pending_land.keys() == old.keys()
			and ConfigLoader._pending_land == old and old[key].plan.page(Vector2i(4, 7)) == projected)


func _abort_and_retry() -> void:
	var loader: Script = load("res://core/config_loader.gd")
	if not loader.has_method("catalog_land"):
		return
	var rec := Recovery.new()
	var seen := []
	var refuse := func(cfg: Dictionary, _plan, _item: Dictionary) -> bool:
		seen.append(cfg.level_id)
		return cfg.level_id != 4
	var keys := Tracker._templates.keys()
	_check("第四区拒绝不发布半份清单或模板", not rec.call("setup", 2024, refuse) and seen == [1, 2, 3, 4]
			and rec._seed == -1 and rec._catalog.is_empty() and rec._water_ids.is_empty()
			and Tracker._templates.keys() == keys)
	var change := func(_cfg: Dictionary, _plan, item: Dictionary) -> bool:
		item.ids.clear()
		item.total = 0
		return true
	_check("同一对象可重试，外部回调不可反写已核清单", rec.call("setup", 2024, change)
			and rec._catalog.size() == 20 and rec._water_ids.size() == 23
			and rec._catalog["1"].total == 36 and rec._catalog["1"].ids.size() == 36)
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, 2024))
	var report := sim.query({"kind": "planet"})
	_check("第三个世界仍是原始总量，模板有限，初始世界不串图", report.total == 1335 and report.remaining == 1335
			and _report_hash(sim, report) == "10ea09aa38296316825b710447518124edb2ab6cde7233e9bf358c887528358f"
			and Tracker._templates.size() == 2 and _keys(ConfigLoader._levels, 2024).is_empty()
			and _keys(ConfigLoader._levels, SEED_A) == [4])


## 保持旧版公开 validate 的优先级。旧种子不检查岸线；允许从边外一步走入。
func _layout_guards() -> void:
	var cfg := {"map_width": 11, "map_height": 9, "terrain_rows": [],
			"facilities": [{"pos": [1.5, 2.5]}], "robot_pos": [1.5, 4.5],
			"blocked_cells": [[4294967297, 2]], "wastes": [{"pos": [8.5, 4.5]}]}
	for y in cfg.map_height:
		cfg.terrain_rows.append("...........")
	_check("超出向量坐标的阻挡不应绕回基地", RegionGenerator.validate(cfg, true).is_empty())
	cfg.robot_pos = [4294967297, 4]
	_check("过大出生点不绕回内陆，旧世界不查闸口", RegionGenerator.validate(cfg, true) == "出生点或闸口不可达"
			and RegionGenerator.validate(cfg).is_empty())
	cfg.robot_pos = [1.5, 4.5]
	cfg.blocked_cells = [[8, 4], [9, 3], [10, 4], [9, 5]]
	_check("岸线孤岛先于废品报告，旧世界仍拒绝不可达废品", RegionGenerator.validate(cfg, true) == "东西岸线存在孤岛"
			and RegionGenerator.validate(cfg) == "有 1 件垃圾不可达")
	cfg.blocked_cells.append_array([[5, 0], [4, 1], [6, 1], [5, 2]])
	_check("南北优先于东西", RegionGenerator.validate(cfg, true) == "南北岸线存在孤岛")
	cfg.blocked_cells.append([4, 2])
	_check("闸口优先于孤岛", RegionGenerator.validate(cfg, true) == "出生点或闸口不可达")
	cfg.facilities[0].pos = [-0.5, 2.5]
	cfg.blocked_cells = [[-1, 2], [-1, 2]]
	_check("边外基地也按原格检查重复阻挡", RegionGenerator.validate(cfg) == "处理场落在阻挡格")
	cfg.blocked_cells.clear()
	_check("未阻挡时保留从边外进入的原语义", RegionGenerator.validate(cfg).is_empty())


func _run() -> void:
	await _cold_panel()
	_after_close()
	_mixed_cache()
	_abort_and_retry()
	_layout_guards()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
