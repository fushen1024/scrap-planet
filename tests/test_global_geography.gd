extends SceneTree
## 合成起点/浮航模块，随后使用正式移动、采集和编解码。
## 无桌面触控/渲染证据；磁盘冷进程另验，本组只做同进程 JSON 往返。
const G := preload("res://systems/world/world_geography.gd")
const Co := preload("res://systems/world/world_coordinates.gd")
const W := preload("res://systems/world/west_pages.gd")
const SEEDS := [0, 2024, 38157, 2147483647]
var passed := 0
var failed := 0

func _init() -> void:
	call_deferred("_run")

func check(label: String, yes: bool) -> bool:
	if yes:
		passed += 1
	else:
		failed += 1
	print("[PASS] " if yes else "[FAIL] ", label)
	return yes

func geo_for(seed_value: int, dims: Vector2i) -> G:
	return ConfigLoader.geography(seed_value, G.VERSION, dims)

func fresh(seed_value: int, dims: Vector2i, id := 1) -> Simulation:
	var cfg := ConfigLoader.load_level_config(id - 1, seed_value, G.VERSION, dims)
	if cfg.is_empty():
		return null
	var sim := Simulation.new()
	sim.setup(cfg)
	return sim

func move(sim: Simulation, dir: Vector2, n: int) -> Array:
	var submitted := sim.submit({"type": &"set_move_input", "payload": {"direction": dir}})
	if not submitted.get("ok", false):
		return []
	return sim.advance_to(sim.state.tick + n)

func event_count(events: Array, tag: StringName, from := 0, to := 0, item := "") -> int:
	var sum := 0
	for event in events:
		if event.type != tag:
			continue
		if from != 0 and event.payload.get("from") != from:
			continue
		if to != 0 and event.payload.get("level_id") != to:
			continue
		if not item.is_empty() and event.payload.get("waste_id") != item:
			continue
		sum += 1
	return sum

func local_center(geo: G, id: int, cell: Vector2i) -> Vector2:
	return Vector2(geo.relative(id, cell)) + Vector2(0.5, 0.5)

func uses_dry_seam(geo: G, y: int, afloat: bool) -> bool:
	var water := false
	for dx in range(-2, 2):
		var code := geo.world_depth(Vector2i(dx, y))
		if (not afloat and code != W.LAND) or not W.can_cross(code, afloat):
			return false
		water = water or code in [W.SURFACE, W.DEEP]
	return water == afloat

func _cross(seed_value: int, dims: Vector2i, afloat: bool) -> void:
	var geo := geo_for(seed_value, dims)
	var label := "W12 %d %s %s" % [seed_value, dims, "floating" if afloat else "dry"]
	var y := -1
	for at in range(geo.anchor(1).y + 5, geo.anchor(1).y + 59):
		if uses_dry_seam(geo, at, afloat):
			y = at
			break
	if not check(label + " actual four-cell crossing row", y >= 0):
		return
	var west := Vector2i(dims.x - 1, y)
	var east := Vector2i(0, y)
	var canonical := geo.path(west, east, afloat, not afloat)
	check(label + " canonical one-step route both directions", canonical == [east] \
		and geo.path(east, west, afloat, not afloat) == [west])
	var sim := fresh(seed_value, dims)
	if not check(label + " real simulation setup", sim != null):
		return
	sim.state.robot.pos = local_center(geo, 1, west)
	sim.state.water.equipment = W.SURFACE if afloat else W.LAND
	sim.state.add_cargo("crushed_can", 1)
	var cargo := sim.state.cargo.duplicate()
	var start_y: float = sim.state.robot.pos.y
	var out := move(sim, Vector2.RIGHT, 7)
	var forward: bool = sim.state.level_id == 2 and sim.state.robot.pos.x > 0.0 and sim.state.robot.pos.x < 2.0 \
		and sim.state.robot.pos.y == start_y and sim.state.cargo == cargo \
		and event_count(out, &"road_crossed", 1, 2) == 1
	check(label + " right direction, y/cargo continuous", forward)
	if forward:
		var back := move(sim, Vector2.LEFT, 7)
		check(label + " reverse direction, one crossing", sim.state.level_id == 1 \
			and sim.state.robot.pos.x > 62.0 and sim.state.robot.pos.x < 64.0 \
			and sim.state.robot.pos.y == start_y and sim.state.cargo == cargo \
			and event_count(back, &"road_crossed", 2, 1) == 1)

func _page_equal(first: Array, second: Array, shift: Vector2i) -> bool:
	if first.is_empty() or first.size() != second.size():
		return false
	for i in first.size():
		if first[i].key != second[i].key or first[i].rows != second[i].rows \
			or first[i].depth != second[i].depth or second[i].offset - first[i].offset != shift:
			return false
	return true

func _pages(seed_value: int, dims: Vector2i, slow: bool) -> void:
	var geo := geo_for(seed_value, dims)
	var label := "W12–14 %d %s" % [seed_value, dims]
	if not check(label + " geo configured", geo != null):
		return
	var bounds := Rect2(59.0, 46.0, 12.0, 15.0)
	var first := geo.visible_pages(1, bounds)
	var wrap := Rect2(bounds.position + Vector2(dims.x, 0), bounds.size)
	var wrap_back := Rect2(bounds.position - Vector2(dims.x, 0), bounds.size)
	check(label + " page aliases share canonical rows, depth and offset",
		_page_equal(first, geo.visible_pages(1, wrap), Vector2i(dims.x, 0))
		and _page_equal(first, geo.visible_pages(1, wrap_back), Vector2i(-dims.x, 0)))
	if slow:
		var cold := G.new()
		if check(label + " independently configured cache",
			cold.configure(seed_value, dims, ConfigLoader.load_level_list(), ConfigLoader._center_source)):
			cold.center_config(2, true)
			cold.center_config(1, false)
			for id in [3, 4, 5, 6, 7, 8, 9]:
				cold.center_config(id, false)
			cold.visible_pages(1, Rect2(-256, -20, 128, 64))
			check(label + " terrain invariant after other query order and eviction",
				_page_equal(first, cold.visible_pages(1, bounds), Vector2i.ZERO) \
				and geo.field_catalog() == cold.field_catalog())
	var known := {}
	var area := 0
	var good := true
	for id in range(1, 21):
		area += geo.area(id)
	for item in geo.field_catalog():
		if known.has(item.id) or geo.in_center(item.owner, item.position) \
			or geo.owner(item.cell) != item.owner or geo.field_item(item.id) != item \
			or geo.depth(item.owner, Vector2i(item.position.floor())) != W.LAND \
			or geo.entity_id(item.cell + Vector2i(dims.x, 0), "field") != item.id:
			good = false
		known[item.id] = true
	check(label + " native identities unique, outside center; complete area once",
		good and known.size() > 0 and known.size() <= geo.field_limit() and area == dims.x * dims.y)
	var glance := geo.overview()
	var dim: Vector2i = glance["size"]
	var therm: PackedByteArray = glance.temperature
	check(label + " polar climate cooler than equator", therm[0] < therm[(dim.y >> 1) * dim.x] \
		and therm[(dim.y - 1) * dim.x] < therm[(dim.y >> 1) * dim.x])

func _pole(seed_value: int, dims: Vector2i, south: bool) -> void:
	var geo := geo_for(seed_value, dims)
	var y := dims.y - 1 if south else 0
	var dy := 1 if south else -1
	var outside := Vector2i(0, y + dy)
	var label := "W13 %d %s %s" % [seed_value, dims, "south" if south else "north"]
	check(label + " invalid world row never clamps/wraps", geo.owner(outside) == 0 \
		and geo.world_depth(outside) == -1 and geo.path(outside, Vector2i(0, y), true).is_empty() \
		and Co.canonical(outside, dims).y == y + dy)
	var probe := Vector2i(-1, y)
	for x in range(1, dims.x - 2):
		if W.can_cross(geo.world_depth(Vector2i(x, y)), true) \
			and W.can_cross(geo.world_depth(Vector2i(x + 1, y)), true) \
			and geo.owner(Vector2i(x, y)) == geo.owner(Vector2i(x + 1, y)):
			probe.x = x
			break
	if not check(label + " available tangent sample", probe.x > 0):
		return
	var id := geo.owner(probe)
	var sim := fresh(seed_value, dims, id)
	if not check(label + " real simulation setup", sim != null):
		return
	sim.state.water.equipment = W.SURFACE
	var home := local_center(geo, id, probe)
	sim.state.robot.pos = home
	var out := move(sim, Vector2(0, dy), 4)
	check(label + " full hull cannot move outward", sim.state.level_id == id \
		and absf(sim.state.robot.pos.y - home.y) <= 0.13 and event_count(out, &"road_crossed") == 0 \
		and geo.locate(id, home + Vector2(0, dy)).is_empty())
	var along := move(sim, Vector2.RIGHT, 4)
	check(label + " can still turn along the edge", sim.state.level_id == id \
		and sim.state.robot.pos.x > home.x and absf(sim.state.robot.pos.y - home.y) <= 0.13 \
		and event_count(along, &"road_crossed") == 0)

func _contains_field(rows: Array, item_id: String) -> int:
	var n := 0
	for item in rows:
		if item.id == item_id:
			n += 1
	return n

func _field_roundtrip() -> void:
	var dims := G.CANDIDATE
	var chosen := {}
	var geo: G
	for seed_value in SEEDS:
		geo = geo_for(seed_value, dims)
		for item in geo.field_catalog():
			if item.owner == 2 and item.cell.x == 0 and uses_dry_seam(geo, item.cell.y, false):
				chosen = item
				break
		if not chosen.is_empty():
			break
	if not check("W14 found generated cross-seam field item (not injected)", not chosen.is_empty()):
		return
	var id: String = chosen.id
	var cell: Vector2i = chosen.cell
	var left := local_center(geo, 1, cell)
	var right := local_center(geo, 2, cell)
	var bounds_left := Rect2(left - Vector2.ONE, Vector2(2.0, 2.0))
	var bounds_right := Rect2(right - Vector2.ONE, Vector2(2.0, 2.0))
	check("W14 the same native ID is visible exactly once from each anchor",
		_contains_field(geo.field_items(1, bounds_left), id) == 1 \
		and _contains_field(geo.field_items(2, bounds_right), id) == 1)
	var sim := fresh(geo.world_seed, dims)
	if not check("W14 real simulation setup", sim != null):
		return
	sim.state.robot.pos = left - Vector2.RIGHT
	var hold := move(sim, Vector2.ZERO, 1)
	check("W14 no cross-owner attraction despite distance inside magnet radius",
		event_count(hold, &"waste_collected", 0, 0, id) == 0 and not sim.state.field_taken.has(id))
	var events := move(sim, Vector2.RIGHT, 7)
	if not check("W14 actual crossing and pickup exactly once",
			event_count(events, &"road_crossed", 1, 2) == 1 and sim.state.level_id == 2 \
			and event_count(events, &"waste_collected", 0, 0, id) == 1 \
			and sim.state.field_taken.has(id) and not sim.state.visited.has(2) \
			and sim.state.cargo.get(chosen.item_id) == 1):
		return
	check("W14 same owner field not rendered after pickup", _contains_field(sim.state.visible_field(bounds_right), id) == 0)
	var saved = JSON.parse_string(JSON.stringify(sim.snapshot(), "", true, true))
	if not check("W14 恰好一次规范 ID 进入可序列化快照", saved is Dictionary and saved.get("field_taken") == [id]):
		return
	var restored := Simulation.new()
	if not check("W14 用正式编解码恢复跨缝后的货舱和坐标", restored.restore(saved).ok
			and restored.state.level_id == 2 and restored.state.world_seed == geo.world_seed
			and restored.state.world_size == dims and restored.state.robot.pos == sim.state.robot.pos
			and restored.state.cargo == sim.state.cargo and restored.state.field_taken.has(id)):
		return
	var back := move(restored, Vector2.LEFT, 7)
	check("W14 折返没有绘制副本或第二次吸附", restored.state.level_id == 1
		and event_count(back, &"road_crossed", 2, 1) == 1
		and _contains_field(restored.state.visible_field(bounds_left), id) == 0
		and event_count(back, &"waste_collected", 0, 0, id) == 0)
	var again := move(restored, Vector2.RIGHT, 7)
	check("W14 重访无第二次领料，原货量不变", restored.state.level_id == 2
		and _contains_field(restored.state.visible_field(bounds_right), id) == 0
		and event_count(again, &"waste_collected", 0, 0, id) == 0 and restored.state.cargo == sim.state.cargo)

## 查询与玩家视野走同一入口。固定真实海岸格只用作夹具，不改地表或目录。
func _clue_view(sim: Simulation, cell: Vector2i) -> Dictionary:
	var p := local_center(sim.state.water.geo, sim.state.level_id, cell)
	# 左边缘故意裁去旧船骸锚点，验证扩边仅用于渲染，不给货物放宽吸附。
	return sim.query({"kind": &"field_items", "region": Rect2(p + Vector2.RIGHT, Vector2(6.0, 5.0))})


func _visual_clues() -> void:
	const SEED := 271828
	var cfg := ConfigLoader.load_level_config(5, SEED, G.CONTINUITY, G.CANDIDATE)
	var sim := Simulation.new()
	sim.setup(cfg)
	var geo := sim.state.water.geo
	var cell := Vector2i(1817, 294)
	var id := geo.entity_id(cell, "clue")
	var before := geo.field_catalog()
	var before_owners := geo.field_owners().duplicate()
	var first := _clue_view(sim, cell)
	var view: Array = first.get("landmarks", []).filter(func(row: Dictionary) -> bool: return row.id == id)
	var initial: Dictionary = view[0] if view.size() == 1 else {}
	check("W43 第一次真实视野在裁边处绘制一处无交互残骸", view.size() == 1 and initial.get("cell") == cell
		and initial.get("visual") == "coastal_shipwreck" and initial.get("footprint") == Vector2i(3, 2)
		and initial.get("kind") == "landmark" and initial.get("item_id") == "")
	# 合成过界起点与合法浮航，后续往返只用正式移动。
	var approach := Vector2i(cell.x, geo.anchor(1).y - 1)
	sim.state.robot.pos = local_center(geo, 6, approach)
	sim.state.water.equipment = W.SURFACE
	var leaving := move(sim, Vector2.DOWN, 7)
	var across := _clue_view(sim, cell)
	var across_marks: Array = across.get("landmarks", []).filter(func(row: Dictionary) -> bool: return row.id == id)
	var returning := move(sim, Vector2.UP, 7)
	var back := _clue_view(sim, cell)
	var back_marks: Array = back.get("landmarks", []).filter(func(row: Dictionary) -> bool: return row.id == id)
	check("W43 真过界两侧只投影同一 ID，折返回到原视野",
		sim.state.level_id == 6 and event_count(leaving, &"road_crossed", 6, 1) == 1
		and event_count(returning, &"road_crossed", 1, 6) == 1 and back_marks == view
		and across_marks.size() == view.size()
		and (across_marks.is_empty() or across_marks[0].position == local_center(geo, 1, cell)))
	check("W43 视觉线索不进货物、原生账或已发现地标",
		_contains_field(first.get("items", []), id) == 0 and _contains_field(across.get("items", []), id) == 0
		and _contains_field(back.get("items", []), id) == 0 and geo.field_item(id).is_empty() and geo.field_owner(id) == 0
		and geo.field_catalog() == before and geo.field_owners() == before_owners and geo.field_count() == before.size()
		and not sim.state.field_taken.has(id) and event_count(leaving + returning, &"waste_collected", 0, 0, id) == 0
		and _contains_field(geo.discovered_landmarks(sim.state.field_taken), id) == 0)
	# 访问其他规范块，自然挤出旧块；旧版没有该缓存但同样保持原生视图不变。
	for y in range(8, 16):
		for x in range(55, 62):
			var p := local_center(geo, sim.state.level_id, Vector2i(x * 32, y * 32))
			sim.query({"kind": &"field_items", "region": Rect2(p, Vector2(26, 26))})
	var memo: Variant = geo.get("_sites").get("_cue_cache")
	var block := Vector2i(cell.x >> 5, cell.y >> 5)
	var bounded: bool = memo == null or (memo is Dictionary and memo.size() == 24 and not memo.has(block))
	var replay: Array = _clue_view(sim, cell).get("landmarks", []).filter(func(row: Dictionary) -> bool: return row.id == id)
	check("W43 最多记住24块，自然淘汰后重算仍是同一内容", bounded and replay == view
		and (memo == null or (memo.size() <= 24 and memo.has(block))))
	var legacy := fresh(SEED, G.CANDIDATE, 6)
	var old_geo := legacy.state.water.geo
	var old_rows := old_geo.field_catalog()
	var old_view := _clue_view(legacy, cell)
	check("W43 原 v3 不派生地标，查询不改旧代原生目录", old_geo.version == G.VERSION
		and old_view.get("landmarks", [-1]).is_empty()
		and _contains_field(old_view.get("items", []), id) == 0
		and old_geo.field_catalog() == old_rows and old_geo.field_count() == old_rows.size())


func _run() -> void:
	for dims: Vector2i in [G.CANDIDATE, G.COMPACT]:
		for seed_value: int in SEEDS:
			_pages(seed_value, dims, seed_value == 2024)
		for seed_value: int in [2024, 38157]:
			_cross(seed_value, dims, false)
			_cross(seed_value, dims, true)
		_pole(2024, dims, false)
		_pole(38157, dims, true)
	_field_roundtrip()
	_visual_clues()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
