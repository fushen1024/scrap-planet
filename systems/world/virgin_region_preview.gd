extends RefCounted

## 只投影从未进入的程序区。不能执行命令、结算、激活或写档。
## 使用同一生成计划与接壤算法，不在渲染层重掷地图或推算已清进度。
const Water := preload("res://systems/world/waterways.gd")
const SIZE := Water.Roads.SIZE
const PAGE := PollutionField.PAGE_SIZE
const STRIDE := PollutionField.SAMPLE_STRIDE
const RADIUS := 2
var water := Water.new()
var collection := {}
var terrain_plan: RegionGenerator.RegionPlan
var _patches := {}
var _wet := PackedInt64Array()
var _centers: Array[Vector2i] = []


static func supports(cfg: Dictionary) -> bool:
	if cfg.level_id < 4 or cfg.level_id > 20 or cfg.map_id != "gen_%d" % cfg.seed \
			or cfg.map_width != SIZE or cfg.map_height != SIZE or cfg.get("generator_fallback", false) \
			or cfg.facilities.size() != 1 or cfg.facilities[0].id != "facility_starter" or cfg.wastes.is_empty():
		return false
	# 初始印迹必须完全落在 64² 内，越界数据不能跨边折回。
	for row in cfg.wastes:
		var p := Vector2i(row.pos)
		if p.x < RADIUS or p.y < RADIUS or p.x >= SIZE - RADIUS or p.y >= SIZE - RADIUS:
			return false
	return true


func _init(cfg: Dictionary, plan: RegionGenerator.RegionPlan = null) -> void:
	terrain_plan = plan
	if plan == null:
		water.bind_map(cfg, false)
	else:
		_bind_pages(cfg)
	var items := []
	for row in cfg.wastes:
		_centers.append(Vector2i(row.pos))
		items.append({"id": row.id, "item_id": row.item_id, "position": row.pos, "remaining": row.remaining})
	items.sort_custom(func(a, b): return str(a.id) < str(b.id))
	# 零引种不画锚点；未经清理的平滑核含中心 4/12，恢复度至多 2/3，不会画额外恢复植被。
	collection = {"waste": items, "facilities": [{"position": cfg.facilities[0].pos}],
		"populations": {}, "water": {"home": false, "finds": []}}


## 原生水格都属于阻挡；巨石覆盖的水格不再画水。未接壤外圈的 w 仅是画面，
## 不属于可航水域。Water.terrain 在无 rows 时只读 _edge_water，额外登记内陆水。
func _bind_pages(cfg: Dictionary) -> void:
	water.world_seed = cfg.world_seed
	water.roads = Water.Roads.exits_for(cfg.level_id, cfg.world_seed)
	Water.Roads.Border.apply(cfg, [], water.roads, water.open_land, water.edge_rocks, water._edge_water, _patches)
	_wet.resize(SIZE)
	for cell in cfg.blocked_cells:
		var p := Vector2i(cell[0], cell[1])
		if not terrain_plan.is_water(p.x, p.y):
			continue
		if _rim(p):
			if _patches.get(p, "w") != "w":
				continue
		else:
			water._edge_water[p] = true
		_wet[p.y] |= 1 << p.x


static func _rim(p: Vector2i) -> bool:
	return p.x == 0 or p.y == 0 or p.x == SIZE - 1 or p.y == SIZE - 1


func wet_at(x: int, y: int) -> bool:
	return (_wet[y] & (1 << x)) != 0


func terrain_page(key: Vector2i) -> Array:
	if terrain_plan == null:
		return []
	var page := terrain_plan.page(key)
	if page.is_empty():
		return []
	for y in PAGE:
		for x in PAGE:
			var p := key * PAGE + Vector2i(x, y)
			if _patches.has(p) and (_rim(p) or page[y][x] in [".", ",", "g", "u"]):
				page[y][x] = _patches[p]
	return page


## 每次地表页缺失只投放覆盖该 10×10 取样窗的原生印迹。按配置顺序调用
## 原 stamp，保留逐次 Float32 舍入；不保留污染场，不另外缓存地表页。
func pollution_page(key: Vector2i) -> Dictionary:
	var origin := key * PAGE - Vector2i.ONE
	if origin.x < -1 or origin.y < -1 or origin.x >= SIZE - 1 or origin.y >= SIZE - 1:
		return {}
	var field := PollutionField.new()
	field.setup(STRIDE, STRIDE)
	var reach := Rect2i(0, 0, STRIDE, STRIDE).grow(RADIUS)
	for center in _centers:
		var local := center - origin
		# PollutionField.copy_page 按线性索引裁边：x=-1 读上一行末格，x=64 读下一行首格。
		if origin.x == -1 and center.x >= SIZE - 1 - RADIUS:
			local += Vector2i(-SIZE, 1)
		elif origin.x + STRIDE == SIZE + 1 and center.x <= RADIUS:
			local += Vector2i(SIZE, -1)
		if reach.has_point(local):
			field.stamp(Vector2(local), 0.55, RADIUS)
	var samples := field.copy_values()
	var base := PackedFloat32Array()
	base.resize(PAGE * PAGE)
	for y in PAGE:
		for x in PAGE:
			base[y * PAGE + x] = samples[(y + 1) * STRIDE + x + 1]
	return {"samples": samples, "baseline": base}
