extends SceneTree

# 起始位置为独立夹具。跨区使用真实方向输入，不把夹具当成空档旅程。
const PAGE := Vector2i(4, 7)
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _start(game: GameRoot, world: int, id: int, target: int) -> Simulation:
	var source := Simulation.new()
	source.setup(ConfigLoader.load_level_config(id - 1, world))
	for side in source.state.water.roads:
		if side.target == target:
			source.state.robot.pos = side.center - Vector2(side.dir)
	game._start_session(source)
	game._audio_enabled = false
	game._vibration_enabled = false
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	return source


func _cold(game: GameRoot, key: Vector3i) -> bool:
	var view := game._neighbor
	var exists := view != null and view.sim == null and game._neighbor_id == key.z + 1
	_check("%s 真实冷邻区使用静态投影" % key, exists)
	if not exists:
		return false
	var cold := not ConfigLoader._levels.has(key) and not game._neighbor_config.has("terrain_rows") \
		and view._terrain_rows.is_empty() and view._virgin.water.rows.is_empty()
	_check("尚未请求地表时，不写满原图/过渡图或塞入正式缓存", cold)
	_check("投机安装时尚未生成硬地杂物，不缓存整图景物或未请求的页",
		not game._neighbor_config.has("decorations") and view._terrain_chunks.is_empty()
		and not view._art.landscapes.has(key.z + 1))
	return cold


func _arrival(game: GameRoot) -> void:
	var key := Vector3i(38157, 2, 3)
	var source := _start(game, key.x, 3, 4)
	if not _cold(game, key):
		return
	var before := source.snapshot()
	var near := game._neighbor
	var first = near._terrain_chunk(PAGE)
	_check("首次仅求视野单页、重复命中不重建", first != null and first.surfaces[0] != null
		and near._terrain_chunks.size() == 1 and near._terrain_chunk(PAGE) == first
		and near._terrain_rows.is_empty() and not ConfigLoader._levels.has(key))
	# 执行生产 _process 的景物发布阶段，停在 draw 扫入实际可视页之前。
	# 这里验证的是景物发布本身不能顺带扩张已请求的唯一材质页。
	near._process(0.0)
	var decor: Array = game._neighbor_config.get("decorations", []).duplicate(true)
	var projected: Array = near._virgin.call("terrain_page", PAGE)
	_check("首帧软硬地景物仍不拉取远处地表", not decor.is_empty() and projected.size() == 8
		and near._terrain_chunks.size() == 1 and not ConfigLoader._levels.has(key) and source.snapshot() == before)
	var plan = near._virgin.get("terrain_plan")
	var cfg := game._neighbor_config
	cfg.decorations.clear()
	cfg.wastes.clear()
	cfg.seed = -9
	plan._mask.fill(0)
	plan._lattice._across.fill(-1.0)
	plan._cfg.wastes.clear()
	var fresh := source.query({"kind": "neighbor", "id": 4, "render_only": true, "page_terrain": true})
	_check("重复查询不继承被改坏的字典、清单或计划掩码", not fresh.config.wastes.is_empty()
		and fresh.config.seed == 1803844358 and fresh.virgin.terrain_page(PAGE) == projected
		and fresh.virgin.terrain_plan != plan and not ConfigLoader._levels.has(key))
	for i in 24:
		game._on_joystick_changed(Vector2.UP)
		game._process(1.0 / 30.0)
		if source.state.level_id == 4:
			break
	game._on_joystick_changed(Vector2.ZERO)
	var active := game.world_config
	var exact: bool = active.has("terrain_rows") and active.terrain_rows.size() == 64
	for y in 8:
		exact = exact and projected[y] == source.state.water.rows[56 + y].substr(32, 8)
	_check("不预热全图，真实跨界提升正确盐、整图、景物、碰撞及原生清单", source.state.level_id == 4 and exact
		and active.seed == 1803844358 and active.decorations == decor and active.wastes.size() == 78
		and source.state.initial_waste_count == 78 and not source.map._blocked.is_empty()
		and ConfigLoader._levels.has(key) and active == ConfigLoader.load_level_config(3, key.x))
	_check("反向回望使用真实区域副本", game._neighbor_id == 3 and game._neighbor.sim != null)


func _swaps(game: GameRoot) -> void:
	var source := _start(game, 790, 11, 12)
	if not _cold(game, Vector3i(790, 2, 11)):
		return
	var kept = game._neighbor._virgin
	var page: Array = kept.call("terrain_page", PAGE)
	_check("连续四次拒绝的盐仍获选原版配置", game._neighbor_config.seed == 933259215
		and game._neighbor_config.generator_attempt == 4)
	var valid := true
	for seed_value in [0, 2024, 2147483647]:
		_start(game, seed_value, 11, 12)
		valid = valid and game._neighbor_config.world_seed == seed_value and not game._neighbor_config.has("terrain_rows")
	var loader: Script = load("res://core/config_loader.gd")
	var pending: Dictionary = loader.get("_pending_land")
	_check("换档候选有界，不串种且旧投影独立可读", valid and pending.size() <= 2
		and not pending.has(Vector3i(790, 2, 11)) and kept.terrain_page(PAGE) == page)
	var ref := source.query({"kind": "neighbor", "id": 12, "render_only": true})
	var rows: Array = ref.virgin.water.rows
	var matches := true
	for y in 8:
		matches = matches and page[y] == rows[56 + y].substr(32, 8)
	_check("候选淘汰后普通 render_only 仍有原整图", matches and ref.config.seed == 933259215
		and ref.config.terrain_rows.size() == 64 and ref.virgin.water.rows.size() == 64)
	var hot := source.query({"kind": "neighbor", "id": 12, "render_only": true, "page_terrain": true})
	_check("完整缓存命中不另建计划", hot.config == ref.config and hot.virgin.terrain_plan == null)
	var old := source.query({"kind": "neighbor", "id": 12, "page_terrain": true})
	_check("未明确请求渲染的旧接口仍提供模拟", old.simulation is Simulation and old.config == ref.config)


func _lattice() -> void:
	var script: Script = load("res://systems/world/region_generator.gd")
	var cls = script.get_script_constant_map().get("NoiseLattice")
	_check("按需预览复用精确格点而非重复散列", cls != null)
	if cls == null:
		return
	for salt in [0, 1803844358, 2147483647]:
		for scale in [0.07, 0.09]:
			var strip = cls.new(salt, scale)
			var exact := true
			for y in 64:
				for x in 64:
					var v: float = strip.value(x, y)
					if v != RegionGenerator._value_noise(x, y, salt, scale):
						exact = false
			_check("%d / %.2f 所有 4096 个 Float64 逐值相等，不保留完整采样表" % [salt, scale],
				exact and strip._across.size() <= 7 * 64)


func _run() -> void:
	_lattice()
	var game: GameRoot = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	_arrival(game)
	_swaps(game)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
