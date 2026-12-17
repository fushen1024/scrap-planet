extends SceneTree

# 04928dc / Godot 4.7.2 未改版 generate() 的 var_to_bytes 摘要。
# 包含有序阻挡（含重复）、盐、全部废品/设施、原地表和失败兜底信息。
const WORLDS := [
	[0, 19, "2410a7c699a67124a735e324798ea748d3164e45dc7a03381bd7b83cbfb5d14b"],
	[2024, 5, "f499fb8750d18e639b4b7da367d8ebf74d8e74d42f0c7454594703804ed0e99d"],
	[38157, 4, "e4e51bf026b5f135c264215fbc47a02f8187ef422c5b5e7be09cb7065c82c4cb"],
	[2147483647, 12, "fdf008ee46447666a5169d8c5e25a3e4c52c9930af656a2405d3f1eb1b00c963"],
	[790, 12, "2fd8f090bc5cc8d340a314b9a0aee12e522c9e35647c66ee0d2ddda1f69f688c"],
]
const SPECIAL := [
	[{"seed": 1, "water_ratio": 1.0, "waste_count": 2},
		"9da0a9de650335eb091e83c2a1ace34e1b6c12f2b42499a71c1409d04ad8fa3e"],
	[{"seed": 1, "water_ratio": 1.0, "waste_count": 2, "world_seed": 7, "grid": Vector2i(1, 2)},
		"70b09917034110659c28ef8a08c4eaea4e0ece97a5d726a1db30375d661a541e"],
	[{"seed": 1, "biome": "wetland"},
		"55fb27a72674cbeb05ddb2b88f7933d1815e7b4b846ba118317e7db5c9ffb278"],
	[{"seed": 1, "width": 37, "height": 49, "biome": "wetland", "waste_count": 8},
		"f8a392321a5e6eb3c09ba66ba0885f34fe664f77f66e2470ed02b14c250677c2"],
	[{"seed": 97, "width": 71, "height": 42, "waste_count": 12, "boulder_count": 79},
		"fcf838a91bf6c26b81b0eb641d0aab3f6eff5c703efe411f5eb7560e934a2de0"],
	[{"seed": 3579, "width": 64, "height": 64, "boulder_count": 160, "biome": "wetland", "waste_count": 10},
		"4ee214e7d08d50ffd0f5bfccce9039a09bf617092988a324b7c94182318e19a7"],
]
var passed := 0
var failed := 0


func _init() -> void:
	for row in WORLDS:
		_probe("%d 世界 %d 区" % [row[0], row[1]], _params(row[0], row[1]), row[2])
	for i in SPECIAL.size():
		_probe("边界样本 %d" % i, SPECIAL[i][0].duplicate(true), SPECIAL[i][1])
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))


func _probe(label: String, params: Dictionary, frozen: String) -> void:
	var raw := RegionGenerator.generate(params)
	_check(label + "：正式整图与旧版逐字节一致", _digest(raw) == frozen)
	var script: Script = load("res://systems/world/region_generator.gd")
	var plan = script.call("plan", params) if script.has_method("plan") else null
	_check(label + "：独立生成计划无需交出完整地表", plan != null and not plan.metadata().has("terrain_rows"))
	if plan == null:
		return
	var meta: Dictionary = plan.metadata()
	var mask_size: int = (meta.map_width * meta.map_height + 3) >> 2
	_check(label + "：计划不预填字形，仅按每格两位留存约束", plan._cfg.terrain_rows.is_empty()
		and plan._mask.size() == mask_size)
	var rows: Array = raw.terrain_rows
	raw.erase("terrain_rows")
	_check(label + "：无页骨架不冒充可载入整图且布局清单不变", var_to_bytes(meta) == var_to_bytes(raw)
		and RegionGenerator.validate(meta) == "地形尺寸不匹配")
	var pages_x: int = (meta.map_width + 7) >> 3
	var pages_y: int = (meta.map_height + 7) >> 3
	_check(label + "：负页、尾外页和溢出页均拒绝", plan.page(Vector2i(-1, 0)).is_empty()
		and plan.page(Vector2i(0, pages_y)).is_empty() and plan.page(Vector2i(pages_x, 0)).is_empty()
		and plan.page(Vector2i(536870912, 0)).is_empty())
	_check(label + "：逆序 8×8 页包括非整页与完整原版一致", _reverse_pages(plan, rows, pages_x, pages_y))
	params.clear()
	meta.wastes.clear()
	meta.blocked_cells.clear()
	var copy: Dictionary = plan.materialize()
	var exact := _digest(copy) == frozen
	copy.facilities[0].pos[0] = -1
	copy.terrain_rows.clear()
	_check(label + "：输入、元数据、页、整图均不能反写计划", exact and _digest(plan.materialize()) == frozen
		and plan.page(Vector2i.ZERO)[0] == rows[0].left(8) and plan._cfg.terrain_rows.is_empty())


func _reverse_pages(plan: Variant, rows: Array, pages_x: int, pages_y: int) -> bool:
	for y in range(pages_y - 1, -1, -1):
		for x in range(pages_x - 1, -1, -1):
			var key := Vector2i(x, y)
			var page: Array = plan.page(key)
			if page.size() != mini(8, rows.size() - 8 * y):
				return false
			for i in page.size():
				if page[i] != rows[y * 8 + i].substr(x * 8, 8):
					return false
			page.clear()
	return true


func _params(world: int, level: int) -> Dictionary:
	var entry: Dictionary = ConfigLoader.load_level_list()[level - 1]
	var params: Dictionary = entry.generated.duplicate(true)
	if world != ConfigLoader.DEFAULT_WORLD_SEED:
		params.seed = ((world ^ int(params.seed)) * 1103515245 + 12345) & ConfigLoader.MAX_WORLD_SEED
		params.world_seed = world
		params.grid = Vector2i(entry.grid_x, entry.grid_y)
	params.item_ids = params.get("waste_pool", ConfigLoader.load_waste_defs().keys())
	return params


func _digest(data: Variant) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(var_to_bytes(data))
	return ctx.finish().hex_encode()


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)
