extends SceneTree

const Water := preload("res://systems/world/waterways.gd")
# Godot 4.7.2 / 9fe1834 原版实际冷读：世界、区域、获选盐、依次拒绝的原因、
# 地图原格/碰撞/物品顺序/装饰及过渡海岸道路的二进制摘要。不得从新算法回填。
const CASES := [
	[2147483647, 17, 978522418, ["处理场落在阻挡格"],
		"4e5d0ab3da3892e09721c375778269890aed9b291434ace396b2f8013cd86a7d"],
	[2147483647, 13, 968506678, ["出生点或闸口不可达"],
		"0bcb32c15abedcdba3da6ed0f609fb5b38b39978ceaac2e34d931edef805d5a4"],
	[790, 12, 933259215, ["处理场落在阻挡格", "出生点或闸口不可达", "出生点或闸口不可达", "处理场落在阻挡格"],
		"6d18e8297b1b510622bc07dcb7957d6f60f4a7937c6dc03f71b85c2c297b9d0e"],
	[126, 12, 491036746, ["出生点或闸口不可达"],
		"cdce4b6689d7178c1644255aaad6d90a033f09761086dbc5ccfe6dd04e371ff8"],
	[2024, 12, 14356, [],
		"9a941c216e69709f8a4c4a0354ddd5159d495643379eda6b20ea5346cf0c20a9"],
	[0, 17, 65478594, [],
		"f8c6aeaccd8b49d420b77ab3b20a1f92eaa8e08351e241ef572656c364aabfe4"],
	[38157, 14, 540592400, [],
		"dc84648489ae2243617ffbf1285c554ad6c5b50af4c66a287a7fc1342df51845"],
]
var passed := 0
var failed := 0


func _init() -> void:
	for row in CASES:
		_cold(row)
	_legacy_and_bounds()
	_fallbacks()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))


func _cold(row: Array) -> void:
	var world: int = row[0]
	var level: int = row[1]
	var salt: int = row[2]
	var reasons: Array = row[3]
	var label := "%d 世界 %d 区：" % [world, level]
	var cfg := ConfigLoader.load_level_config(level - 1, world)
	_check(label + "实际重试次数和获选盐保持不变", cfg.seed == salt
		and cfg.generator_attempt == reasons.size() and not cfg.has("generator_fallback"))
	_check(label + "生成布局、废品与接壤道路逐字节匹配原版", _map_hash(cfg) == row[4])
	cfg.terrain_rows.clear()
	_check(label + "再访问不污染缓存", _map_hash(ConfigLoader.load_level_config(level - 1, world)) == row[4])
	if reasons.is_empty():
		return
	var entry: Dictionary = ConfigLoader.load_level_list()[level - 1]
	var params: Dictionary = entry.generated.duplicate(true)
	params.world_seed = world
	params.grid = Vector2i(entry.grid_x, entry.grid_y)
	params.item_ids = params.get("waste_pool", ConfigLoader.load_waste_defs().keys())
	var shore := RegionGenerator._shoreline(params)
	for i in reasons.size():
		var first := salt - (reasons.size() - i) * 7919
		var result := RegionGenerator._try_generate(first, params, shore)
		_check(label + "%d 仅返回旧拒绝原因，不生成全图和废品" % first, result == {"rejected": reasons[i]})


func _legacy_and_bounds() -> void:
	# 旧版不要求闸口。湿地 1 的闸口被淹，但拒绝的实际原因是另有一件废品不可达。
	var legacy := {"seed": 1, "biome": "wetland"}
	var first := RegionGenerator._try_generate(1, legacy, {})
	_check("无共享岸线时仍实算可达性", first.has("terrain_rows") and first.terrain_rows[26][11] == "w"
		and RegionGenerator.validate(first) == "有 1 件垃圾不可达")
	_check("旧世界可达性失败仍由原验证器换盐", _digest(RegionGenerator.generate(legacy))
		== "55fb27a72674cbeb05ddb2b88f7933d1815e7b4b846ba118317e7db5c9ffb278")
	var small := {"seed": 1, "width": 37, "height": 49, "biome": "wetland", "waste_count": 8}
	_check("非标准尺寸不套用固定启动块", _digest(RegionGenerator.generate(small))
		== "f8a392321a5e6eb3c09ba66ba0885f34fe664f77f66e2470ed02b14c250677c2")
	var water := RegionGenerator._value_noise(8, 26, 978514499, 0.07)
	var edge := RegionGenerator._try_generate(978514499, {"water_ratio": 1.0 - water}, {})
	_check("恰在水位阈值时不提前拒绝", edge.has("terrain_rows") and edge.terrain_rows[26][8] == "#")


func _fallbacks() -> void:
	# 极端参数仅验证两条兜底路径，不作为正常世界的性能样本。
	var params := {"seed": 1, "water_ratio": 1.0, "waste_count": 2}
	var old := RegionGenerator.generate(params)
	_check("旧版 12 次失败后保底模板和最后原因不变", old.get("generator_fallback", false)
		and _digest(old) == "9da0a9de650335eb091e83c2a1ace34e1b6c12f2b42499a71c1409d04ad8fa3e")
	params.world_seed = 7
	params.grid = Vector2i(1, 2)
	var custom := RegionGenerator.generate(params)
	_check("自选世界 12 次失败后仍保留湾口和保底盐", custom.get("generator_fallback", false)
		and _digest(custom) == "70b09917034110659c28ef8a08c4eaea4e0ece97a5d726a1db30375d661a541e")


func _digest(data: Variant) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(var_to_bytes(data))
	return ctx.finish().hex_encode()


func _map_hash(cfg: Dictionary) -> String:
	var water := Water.new()
	water.bind_map(cfg)
	return _digest([cfg.seed, cfg.get("generator_attempt", -1), cfg.get("generator_fallback", false),
		cfg.get("generator_error", ""), cfg.terrain_rows, cfg.blocked_cells, cfg.robot_pos,
		cfg.facilities, cfg.wastes, cfg.landmarks, cfg.decorations, water.rows, water.roads])


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)
