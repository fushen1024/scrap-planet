extends SceneTree

## Synthetic snapshots only. This test does not simulate a player's v43 upgrade/write.
const Codec := preload("res://systems/progress/save_codec.gd")
const Migration := preload("res://systems/progress/world_migration.gd")
const BASE := 42
const DRAIN := 43
const SWEEPER := 44
const FUTURE := 45
const DAY := 1700000000
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
	print("[PASS] " if ok else "[FAIL] ", label)


func _fixed(slot: int) -> Simulation:
	var cfg := ConfigLoader.load_level_config(slot - 1, 38157,
		ConfigLoader.CONTINUITY_GENERATOR_VERSION, ConfigLoader.COMPACT_WORLD_SIZE)
	var sim := Simulation.new()
	sim.setup(cfg)
	return sim


func _connected(sim: Simulation) -> bool:
	var world := sim.state
	var depot := world.logistics
	world.add_materials({"metal": 30, "plastic": 30, "organic": 30})
	world.industry.coins = 1000
	# Use legal qualified depot placement and published route quote in synthetic fixture.
	var base: Vector2 = world.facilities.values()[0].pos
	for distance in range(2, 9):
		for offset in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN,
				Vector2(-1, -1), Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1)]:
			var target: Vector2 = base + offset * distance
			if depot.preview(world, sim.map, target).is_empty():
				continue
			if depot.build(world, sim.map, target) != &"":
				return false
			var offer := depot.quote(world, sim.map, 0)
			return not offer.is_empty() and depot.connect_depot(world, sim.map, offer) == &""
	return false


func _marked(root: Dictionary, schema: int) -> Dictionary:
	var raw := root.duplicate(true)
	raw.schema_version = schema
	raw.depots[0]["draining"] = true
	return raw


func _hot_marked(decoded: Dictionary) -> bool:
	return not decoded.is_empty() and decoded.storage_schema == DRAIN \
		and decoded.world.logistics.depots.size() == 1 \
		and is_same(decoded.world.logistics.depots[0].get("draining"), true)


func _cold_marked(decoded: Dictionary) -> bool:
	return not decoded.is_empty() and decoded.storage_schema == DRAIN and decoded.regions.has("2") \
		and decoded.regions["2"].depots.size() == 1 \
		and is_same(decoded.regions["2"].depots[0].get("draining"), true)


func _run() -> void:
	var hot := _fixed(1)
	var cold := _fixed(2)
	_check("普通世界默认42；停发43；派工44；45仍为未知外层", WorldState.SCHEMA_VERSION == BASE \
		and Migration.OPEN_SCHEMA == BASE and Migration.DRAIN_SCHEMA == DRAIN \
		and WorldState.Logistics.DRAIN_SCHEMA == DRAIN and Migration.SWEEPER_SCHEMA == SWEEPER \
		and Migration.is_open_schema(SWEEPER) and not Migration.is_open_schema(FUTURE))
	var ready := _connected(hot) and _connected(cold)
	_check("热区与冷区使用真实合法普通仓与线路报价", ready)
	if not ready:
		quit(1)
		return

	var raw := hot.snapshot()
	var original := Codec.decode(raw)
	_check("普通42热区只接受缺省标志，解码后也不写空标记", not original.is_empty() \
		and original.storage_schema == BASE and raw.schema_version == BASE \
		and not raw.depots[0].has("draining") and not original.world.logistics.snapshot()[0].has("draining"))
	_check("42热区停发键不可能激活", Codec.decode(_marked(raw, BASE)).is_empty())
	var marked := _marked(raw, DRAIN)
	var flagged := Codec.decode(marked)
	_check("43热区精确真标志可正常解码与序列化", _hot_marked(flagged) \
		and is_same(flagged.world.logistics.snapshot()[0].get("draining"), true))

	var disk := marked.merged({"saved_at": DAY, "last_wall_time": DAY}, true)
	_check("磁盘检查保持43且检查独立秒级水位", Codec.valid_checkpoint(disk) \
		and _hot_marked(Codec.inspect_storage(disk)) \
		and not Codec.valid_checkpoint(marked.merged({"saved_at": DAY}, true)))
	var schema_only := raw.merged({"schema_version": DRAIN}, true)
	var clean := Codec.decode_session(schema_only)
	_check("43不要求残留停发标记（后续取消/断开后仍为43）", not clean.is_empty() \
		and clean.storage_schema == DRAIN and not clean.world.logistics.snapshot()[0].has("draining"))

	var invalid := 0
	for marker in [false, 1, 1.0, "true", {}, null]:
		var bad := marked.duplicate(true)
		bad.depots[0].draining = marker
		if Codec.decode(bad).is_empty():
			invalid += 1
	_check("六种错型或显式false标志均拒绝", invalid == 6)
	var disconnected := marked.duplicate(true)
	disconnected.depots[0].connected = false
	_check("断开仓不可带停发标志", Codec.decode(disconnected).is_empty())
	var misplaced := marked.duplicate(true)
	misplaced["custom"] = {"depots": [{"connected": true, "draining": true}]}
	_check("扩展容器里的假仓行，即便键和值合法也拒绝", Codec.decode(misplaced).is_empty())
	var future := disk.merged({"schema_version": FUTURE}, true)
	_check("45外层保护；拒绝 checkpoint 和完整恢复", Codec.unknown_version(future) \
		and not Codec.valid_checkpoint(future) and Codec.decode(future).is_empty())
	var wrong_schema := disk.merged({"schema_version": "43"}, true)
	_check("数值字符串不能获知43外层权威", Codec.unknown_version(wrong_schema) \
		and not Codec.valid_checkpoint(wrong_schema) and Codec.decode(wrong_schema).is_empty())

	var legacy := Simulation.new()
	legacy.setup(ConfigLoader.load_level_config(0))
	var legacy_raw := legacy.snapshot()
	var legacy_loaded := Codec.decode(legacy_raw.merged({"schema_version": DRAIN}, true))
	_check("老地理的现代42/43封装都可读，地理生成不变", legacy_raw.schema_version == BASE \
		and not Codec.decode(legacy_raw).is_empty() and not legacy_loaded.is_empty() \
		and legacy_loaded.storage_schema == DRAIN and legacy_loaded.world.generator_version == legacy_raw.generator_version)

	var cold_clean := raw.duplicate(true)
	cold_clean.visited = [1, 2]
	cold_clean.waypoints = [1, 2]
	cold_clean.regions = {"2": cold.state.region_save()}
	var cold_marker := cold_clean.duplicate(true)
	cold_marker.schema_version = DRAIN
	cold_marker.regions["2"].depots[0]["draining"] = true
	_check("42冷区真标志在缓存预热前拒绝", Codec.decode(cold_marker.merged({"schema_version": BASE}, true)).is_empty())
	var cold_loaded := Codec.decode(cold_marker)
	_check("43在规范远区的实体仓保留原始标志和schema", _cold_marked(cold_loaded) \
		and Codec._verified_regions.get("2", {}).get("version") == DRAIN)
	_check("相同43冷行命中缓存仍保留标志", _cold_marked(Codec.decode(cold_marker)))
	_check("43缓存预热后，相同标志冷行降成42仍拒绝", Codec.decode(cold_marker.merged({"schema_version": BASE}, true)).is_empty())
	var neutral43 := Codec.decode(cold_clean.merged({"schema_version": DRAIN}, true))
	var cache_neutral43: Dictionary = Codec._verified_regions.get("2", {})
	var neutral42 := Codec.decode(cold_clean)
	var cache_neutral42: Dictionary = Codec._verified_regions.get("2", {})
	_check("内容相同的中性冷行按实际43/42重新分隔缓存", not neutral43.is_empty() \
		and not neutral42.is_empty() and cache_neutral43.get("version") == DRAIN \
		and cache_neutral42.get("version") == BASE \
		and cache_neutral43.get("row") == cache_neutral42.get("row"))
	var nested := cold_marker.duplicate(true)
	nested.regions["2"]["schema_version"] = DRAIN
	_check("schema只能由根承载，带远区局部schema的43拒绝", Codec.decode(nested).is_empty())
	var alias := cold_marker.duplicate(true)
	alias.regions["02"] = alias.regions["2"]
	alias.regions.erase("2")
	_check("远区编号不得伪装为前导零别名", Codec.decode(alias).is_empty())
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
