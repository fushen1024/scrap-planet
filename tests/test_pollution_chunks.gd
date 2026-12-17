extends SceneTree

## 04.1 技术块：隔离场夹具与正式存档，不把逐格校验称作 GPU / Android 实测。
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _sync(view: WorldView) -> void:
	view._refresh_pollution(view.sim.query({"kind": &"collection"}))


func _view(sim: Simulation, cfg: Dictionary, preview := false) -> WorldView:
	var view := WorldView.new()
	view.preview_only = preview
	view.setup(sim, cfg)
	_sync(view)
	return view


func _field(sim: Simulation, cfg: Dictionary) -> PollutionField:
	sim.setup(cfg)
	var field := sim.state.pollution
	var full := []
	full.resize(4096)
	full.fill(1.0)
	field.from_array(full)
	field.mark_baseline()
	return field


func _pages(view: WorldView) -> Dictionary:
	var pages := {}
	for y in 4:
		for x in 6:
			var key := Vector2i(x, y)
			pages[key] = view._terrain_chunk(key)
	return pages


func _changed(before: Dictionary, after: Dictionary) -> Array:
	var result := []
	for key in before:
		if before[key] != after[key]:
			result.append(key)
	return result


func _subscribers(cfg: Dictionary) -> void:
	var sim := Simulation.new()
	var field := _field(sim, cfg)
	var a := _view(sim, cfg)
	var b := _view(sim, cfg, true)
	var first := _pages(a)
	var slow := _pages(b)
	var corner := [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]
	field.reduce(Vector2(7, 7), 1.0, 0.5)
	_sync(a)
	var now := _pages(a)
	var changed := _changed(first, now)
	print("CHUNKS cached=", first.size(), " rebuilt=", changed.size(), " kept=", first.size() - changed.size())
	_check("单格跨角仅重建 4 页，保留其余 20 页", changed == corner)
	_check("3×3 核跨对角页，另一消费者尚未刷新", is_equal_approx(now[Vector2i.ONE].recovery[0], 1.0 / 12.0)
			and slow[Vector2i.ONE].recovery[0] == 0.0)
	field.reduce(Vector2(7, 7), 1.0, 0.5)
	_sync(a)
	_check("已清零格重复扣减不重建页面", _changed(now, _pages(a)).is_empty())
	field.reduce(Vector2(26, 18), 0.5, 0.5)
	_sync(a)
	_check("内页单格只重建一页", _changed(now, _pages(a)) == [Vector2i(3, 2)])
	_sync(b)
	_check("慢消费者可补齐多次变化，主视图未吃掉邻区通知",
			_changed(slow, _pages(b)) == corner + [Vector2i(3, 2)])
	var stable := _pages(a)
	field.reduce(Vector2(58, 58), 0.5, 0.5)
	_sync(a)
	_check("离屏清理不扰动驻留页", _changed(stable, _pages(a)).is_empty())
	var later := a._terrain_chunk(Vector2i(7, 7))
	_check("第一次进入离屏页仍读取最新污染", is_equal_approx(later.recovery[18], 1.0 / 6.0))
	a.free()
	b.free()


func _resets(cfg: Dictionary) -> void:
	var sim := Simulation.new()
	var other := Simulation.new()
	var original := _field(sim, cfg)
	var replacement := _field(other, cfg)
	original.reduce(Vector2(7, 7), 1.0, 0.5)
	replacement.reduce(Vector2(26, 18), 0.5, 0.5)
	var view := _view(sim, cfg)
	var old := view._terrain_chunk(Vector2i.ZERO)
	sim.state.pollution = replacement
	_sync(view)
	var changed := view._terrain_chunk(Vector2i.ZERO)
	_check("不同场即使版本相同也不能复用旧地表", original.version == replacement.version
			and changed != old and changed.recovery[63] == 0.0)
	var values := replacement.to_array()
	replacement.set_baseline_from_array(values)
	_sync(view)
	_check("只换基线也要重置全部缓存页", view._terrain_chunks.is_empty())
	var pages := _pages(view)
	var version := replacement.version
	_check("损坏稀疏档不改变污染版本或缓存", not replacement.restore_sparse({"4096": 1})
			and replacement.version == version and _changed(pages, _pages(view)).is_empty())
	replacement.restore_sparse({})
	_sync(view)
	_check("稀疏恢复整场重读", view._terrain_chunks.is_empty() and view._terrain_chunk(Vector2i.ZERO).recovery[0] == 1.0)
	replacement.from_array(values)
	_sync(view)
	_check("全量恢复不沿用旧页面", view._terrain_chunks.is_empty())
	_pages(view)
	replacement.mark_baseline()
	_sync(view)
	_check("重新标定基线后不沿用旧页面", view._terrain_chunks.is_empty())
	view.free()


func _at(data: PackedFloat32Array, x: int, y: int) -> float:
	# AB 的取样规则只裁剪线性索引，包括左右边缘跨行的旧样本。
	var i := y * 64 + x
	return data[i] if i >= 0 and i < data.size() else 0.0


func _old(data: PackedFloat32Array, x: int, y: int) -> float:
	return (_at(data, x, y) * 4.0 + _at(data, x - 1, y) + _at(data, x + 1, y)
		+ _at(data, x, y - 1) + _at(data, x, y + 1)
		+ _at(data, x - 1, y - 1) + _at(data, x + 1, y - 1)
		+ _at(data, x - 1, y + 1) + _at(data, x + 1, y + 1)) / 12.0


func _same_tiles(view: WorldView) -> bool:
	var values := view.sim.copied_pollution()
	var base := view.sim.copied_pollution_baseline()
	for y in 64:
		for x in 64:
			var chunk := view._terrain_chunk(Vector2i(x >> 3, y >> 3))
			var i := (y % 8) * 8 + x % 8
			var baseline := base[y * 64 + x]
			var p := _old(values, x, y) if baseline > 0.02 else 0.0
			var expected := view._recovery_ratio(p, baseline) if baseline > 0.02 else -1.0
			var ch: String = view._terrain_rows[y][x]
			var blocked := view._blocked_cells.has(Vector2i(x, y))
			var variant := int(view._hash01(x * 7 + 3, y * 13 + 5) * 7.0)
			var tex := view._tile_texture(ch, p, baseline, view._hash01(x, y), blocked, variant)
			var under: Texture2D = view._tile_tex.get(ch, tex) if baseline > 0.02 and ch != "#" and not blocked else null
			if chunk.recovery[i] != expected or chunk.surfaces[i] != tex or chunk.underlays[i] != under:
				print("MISMATCH ", x, ",", y, " expected=", expected, " got=", chunk.recovery[i])
				return false
	return true


func _parity(cfg: Dictionary) -> void:
	var sim := Simulation.new()
	var field := _field(sim, cfg)
	var pattern := []
	for i in 4096:
		pattern.append(((i * 37 + 7) % 103) / 102.0)
	field.from_array(pattern)
	var view := _view(sim, cfg)
	_check("64×64 地表恢复值、选图和底图与全量公式逐格一致", _same_tiles(view))
	var right := view._terrain_chunk(Vector2i(7, 0))
	var left := view._terrain_chunk(Vector2i(0, 2))
	field.reduce(Vector2(0, 8), 1.0, 0.5)
	field.reduce(Vector2(63, 15), 1.0, 0.5)
	_sync(view)
	_check("旧线性边缘的跨行依赖同步失效", right != view._terrain_chunk(Vector2i(7, 0))
			and left != view._terrain_chunk(Vector2i(0, 2)))
	for spot in [Vector2(7, 7), Vector2(8, 8), Vector2(31, 31), Vector2(63, 63)]:
		field.reduce(spot, 0.55, 3.0)
	_sync(view)
	_check("多次跨页及边缘清理后仍逐格一致", _same_tiles(view))
	view.free()


func _read_contract(cfg: Dictionary) -> void:
	var sim := Simulation.new()
	var field := _field(sim, cfg)
	var present := sim.has_method("pollution_page") and sim.has_method("pollution_updates")
	_check("模拟提供独立增量与只读页接口", present)
	if not present:
		return
	var first: Dictionary = sim.call("pollution_updates", 0, -1)
	var page: Dictionary = sim.call("pollution_page", Vector2i.ZERO)
	_check("首订阅要求全刷新；单页只复制 100+64 个浮点", first.full and first.version == field.version
			and page.samples.size() == 100 and page.baseline.size() == 64)
	page.samples[11] = 0
	page.baseline[0] = 0
	_check("修改返回页不影响权威值与基线", field.value_at(0, 0) == 1.0 and field.baseline_at(0, 0) == 1.0)
	_check("拒绝越界页", sim.call("pollution_page", Vector2i(-1, 0)).is_empty()
			and sim.call("pollution_page", Vector2i(0, -1)).is_empty()
			and sim.call("pollution_page", Vector2i(8, 0)).is_empty()
			and sim.call("pollution_page", Vector2i(0, 8)).is_empty())
	_check("未来游标不漏刷", sim.call("pollution_updates", first.source, first.version + 1).full)
	_check("同版本订阅不回传历史页", sim.call("pollution_updates", first.source, first.version).is_empty())
	field.setup(11, 9)
	_check("同一场更换地图尺寸，旧游标必须全刷新", sim.call("pollution_updates", first.source, first.version).full)
	field.stamp(Vector2(10, 8), 0.75, 0.5)
	field.mark_baseline()
	var edge: Dictionary = sim.call("pollution_page", Vector2i.ONE)
	_check("非整页尺寸尾页：合法样本精确、未覆盖基线补零", edge.baseline[2] == 0.75 and edge.samples[13] == 0.75
			and edge.baseline[3] == 0.0 and edge.baseline[8] == 0.0)
	_check("非整页地图也拒绝越界页", sim.call("pollution_page", Vector2i(2, 1)).is_empty()
			and sim.call("pollution_page", Vector2i(1, 2)).is_empty())


func _persistence(cfg: Dictionary) -> void:
	var sim := Simulation.new()
	sim.setup(cfg)
	var view := _view(sim, cfg)
	var id: String = sim.state.wastes.keys()[0]
	var taken := sim.state.take_one_waste(id)
	var initial := sim.snapshot()
	var data := JSON.stringify(initial, "", true, true)
	_sync(view)
	_pages(view)
	_check("实际拾取后视图查询不改变存档字节", taken and initial.schema_version == WorldState.SCHEMA_VERSION
			and JSON.stringify(sim.snapshot(), "", true, true) == data)
	var ok: bool = sim.restore(JSON.parse_string(data)).ok
	_sync(view)
	_check("重开后已收物不重生、稀疏污染不变、图像可重建", ok and not sim.state.wastes.has(id)
			and sim.snapshot().pollution == initial.pollution and _same_tiles(view))
	view.free()


func _init() -> void:
	SaveManager.use_test_directory()
	var cfg := ConfigLoader.load_level_config(0)
	_subscribers(cfg)
	_resets(cfg)
	_parity(cfg)
	_read_contract(cfg)
	_persistence(cfg)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
