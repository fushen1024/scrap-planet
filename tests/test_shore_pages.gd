extends SceneTree

## 独立算出旧全图岸线的坐标、相交和顺序；不把位置和改水夹具当成玩家旅程。
const TILE := 16
const ALL := Rect2(0, 0, 1024, 1024)
const SHORE := Rect2(238, 880, 352, 224)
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


func _reference(rows: Array, rect: Rect2) -> Array:
	var expected := []
	for y in 64:
		for x in 64:
			if rows[y][x] != "w":
				continue
			for n in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var next: Vector2i = Vector2i(x, y) + n
				if next.x < 0 or next.y < 0 or next.x >= 64 or next.y >= 64 or rows[next.y][next.x] == "w":
					continue
				var start := Vector2i(x, y) * TILE + Vector2i(n).max(Vector2i.ZERO) * TILE
				var box := Rect2(start, Vector2i(absi(n.y), absi(n.x)) * TILE).grow(8)
				if rect.intersects(box):
					expected.append([box, start, n])
	return expected


func _visible(index: Variant, rect: Rect2) -> Array:
	var result := []
	var entries: Array = index if index is Array else index.visible(rect)
	for entry in entries:
		if rect.intersects(entry[0]):
			result.append([entry[0], entry[1], entry[2]])
	return result


func _arrival(game: GameRoot) -> void:
	var source := Simulation.new()
	source.setup(ConfigLoader.load_level_config(2, 38157))
	for edge in source.state.water.roads:
		if edge.target == 4:
			source.state.robot.pos = edge.center - Vector2(edge.dir)
	game._start_session(source)
	game._audio_enabled = false
	game._vibration_enabled = false
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	var near := game._neighbor
	var cold := near != null and near.paged_terrain and game._neighbor_id == 4
	_check("真实 3→4 冷投影没有原始行或已选地表", cold and near._terrain_rows.is_empty()
		and near._terrain_chunks.is_empty())
	if not cold:
		return
	var index: Variant = near._banks
	var count: int = index.size()
	var built: int = count if index is Array else index._pages.size()
	print("SHORE before segments=", count, " allocated=", built, " legacy=", index is Array)
	_check("装配冷邻区尚未创建岸线页或任何岸段", count > 0 and built == 0)
	var before := source.snapshot()
	var seen := _visible(index, SHORE)
	var first: Dictionary = {} if index is Array else index._pages.duplicate()
	var again := _visible(index, SHORE)
	_check("仅为局部视口创建少量页，重复裁剪不碰模拟", not first.is_empty() and first.size() <= 16
		and again == seen and source.snapshot() == before and near._terrain_chunks.is_empty())
	var preview = near._virgin
	preview._wet.fill(0)
	_check("投影被修改不能改变已建立的水格索引", _visible(index, SHORE) == seen)
	for i in 24:
		game._on_joystick_changed(Vector2.UP)
		game._process(1.0 / 30.0)
		if source.state.level_id == 4:
			break
	game._on_joystick_changed(Vector2.ZERO)
	var entered: Variant = game._world_view._banks
	var rows := source.state.water.rows
	_check("正式落地独立核验完整水面、实际盐和原生清单", source.state.level_id == 4
		and source.state.seed_value == 1803844358 and source.state.initial_waste_count == 78
		and rows.size() == 64 and hash(rows) == 3447987579)
	var expected := _reference(rows, SHORE)
	var now := _visible(entered, SHORE)
	_check("预览和正式落地可见岸段与旧逐格顺序完全一致", not expected.is_empty()
		and expected == seen and expected == now)
	var reused := 0
	for key in first:
		if is_same(first[key], entered._pages.get(key)):
			reused += 1
	print("SHORE after segments=", entered.size(), " visible=", now.size(), " pages=", first.size(), " shared=", reused)
	_check("实际过界不重建与邻区重叠的静态岸线页", not first.is_empty() and reused == first.size()
		and is_same(entered, index))
	_check("正式整图档、热查询和反向可执行副本不改", game.world_config == ConfigLoader.load_level_config(3, 38157)
		and game._neighbor_id == 3 and game._neighbor.sim != null)


func _ordering(index: Variant, rows: Array) -> Variant:
	var start := Rect2(20, 0, 16, 32)
	var pan := Rect2(28, 0, 16, 32)
	var left: Array = index.visible(start)
	var ordered: Variant = index.get("_ordered")
	var right: Array = index.visible(pan)
	_check("同一页窗平移 8 像素仍逐帧精裁，进出两向可见集合都正确", left.size() == 2 and right.is_empty()
		and _visible(left, start) == _reference(rows, start) and _reference(rows, pan).is_empty()
		and index.visible(start) == left)
	_check("页窗相同只复用只读的岸段次序", ordered != null and ordered.is_read_only()
		and is_same(ordered, index.get("_ordered")))
	var other := Rect2(996, 0, 16, 32)
	var far := _visible(index, other)
	_check("同宽跨页不复用上个页窗，返回后重排", not far.is_empty() and far == _reference(rows, other)
		and not is_same(ordered, index.get("_ordered")) and index.visible(start) == left
		and not is_same(ordered, index.get("_ordered")))
	var previous: Variant = index._pages[Vector2i.ZERO]
	index.visible(ALL)
	var after: Variant = index.get("_ordered")
	_check("超限窗口不持有淘汰页；回到首屏重建正确只读顺序", after != null and after.is_empty()
		and not index._pages.has(Vector2i.ZERO) and index.visible(start) == left
		and not is_same(previous, index._pages[Vector2i.ZERO]) and not index.get("_ordered").is_empty())
	return index.get("_ordered")


func _fixture() -> void:
	var cfg := ConfigLoader.load_level_config(3, 38157)
	var sim := Simulation.new()
	sim.setup(cfg)
	var view := WorldView.new()
	var rows := []
	for y in 64:
		rows.append(".".repeat(64))
	sim.state.water.rows = rows
	view.setup(sim, cfg)
	var dry: Variant = view._banks
	_check("干地不产岸", dry.is_empty() and _visible(dry, ALL).is_empty())
	rows.fill("w".repeat(64))
	view.setup(sim, cfg)
	var sea: Variant = view._banks
	_check("全水无地图外岸段，旧视图保持原状", sea.is_empty() and _visible(sea, ALL).is_empty()
		and dry.is_empty() and not is_same(dry, sea))
	for p in [Vector2i(63, 0), Vector2i(62, 7), Vector2i(63, 8), Vector2i(63, 63), Vector2i(0, 0),
			Vector2i(0, 7), Vector2i(1, 8), Vector2i(8, 8), Vector2i(7, 7), Vector2i(8, 7)]:
		rows[p.y][p.x] = "."
	view.setup(sim, cfg)
	var bits: Variant = view._banks
	var expected := _reference(rows, ALL)
	_check("同一世界、盐和区域改动一侧水格必须重新取图", not is_same(bits, sea)
		and sea.is_empty() and bits.size() == expected.size() and _visible(bits, ALL) == expected)
	var exact := true
	for rect in [Rect2(-64, -64, 72, 72), Rect2(-512, -512, 64, 64), Rect2(-10.5, 64, 33, 91),
			Rect2(127, 127, 2, 2), Rect2(135.9, 119.5, 3, 3), Rect2(1004, -2, 32, 180),
			Rect2(1024, 1024, 9, 9), Rect2(119, 120, 1, 40), Rect2(120, 120, 1, 40)]:
		exact = exact and _visible(bits, rect) == _reference(rows, rect)
	_check("负坐标、63 位、四角、页缝与八像素余量裁剪正确", exact)
	var order: Variant
	if bits is Array:
		_check("静态岸段与缓存须只读且有界", false)
	else:
		order = _ordering(bits, rows)
		var entries: Array = bits.visible(ALL)
		var frozen := not entries.is_empty()
		for entry in entries:
			frozen = frozen and entry.is_read_only()
		for page in bits._pages.values():
			frozen = frozen and page.is_read_only()
			for line in page:
				frozen = frozen and line.is_read_only()
		_check("静态岸段与页内顺序只读且全区遍历后最多保留 24 页", frozen
			and bits._pages.size() <= 24 and _visible(bits, ALL) == expected)
	for world in [0, 2024, 790, 38157, 2147483647]:
		var other := cfg.duplicate()
		other.world_seed = world
		other.generator_version = ConfigLoader.generator_version(world)
		view.setup(sim, other)
	var art: Variant = view._art
	_check("换档同形不串页、共享几何缓存及整图缓存均有界", not is_same(view._banks, bits)
		and art.landscapes.size() <= 4 and art.get("shores") != null and art.shores.size() <= 4)
	var other_index: Variant = view._banks
	if not other_index is Array:
		var crop := Rect2(20, 0, 16, 32)
		_check("另一个种子的同形水面和同一页窗独立重排", _visible(other_index, crop) == _reference(rows, crop)
			and order != null and not is_same(order, other_index.get("_ordered")))
	var hand := ConfigLoader.load_level_config(0, 2024)
	var original := Simulation.new()
	original.setup(hand)
	view.setup(original, hand)
	_check("手工首岸保留原算法与旧计数", _visible(view._banks, ALL) == _reference(original.state.water.rows, ALL))
	view.free()


func _run() -> void:
	var game: GameRoot = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	_arrival(game)
	game.queue_free()
	await process_frame
	_fixture()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
