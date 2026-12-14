extends SceneTree

## 只用隔离模拟；不在无头模式把区块内容检查当作像素测试。
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _refresh(view: WorldView) -> void:
	view._refresh_pollution(view.sim.query({"kind": &"collection"}))


func _init() -> void:
	SaveManager.use_test_directory()
	if OS.get_cmdline_user_args().has("--pixels"):
		if DisplayServer.get_name() == "headless":
			push_error("--pixels 需要图形窗口")
			quit(1)
			return
		call_deferred("_pixels")
		return
	var cfg := ConfigLoader.load_level_config(0)
	var sim := Simulation.new()
	sim.setup(cfg)
	var field := sim.state.pollution
	var full := []
	full.resize(4096)
	full.fill(1.0)
	field.from_array(full)
	field.mark_baseline()
	var view := WorldView.new()
	view.setup(sim, cfg)
	_refresh(view)
	_check("进入地图时不预生成地表区块", view.get("_terrain_chunks") is Dictionary
		and view.get("_terrain_chunks").is_empty())
	if failed == 0:
		_test_chunks(view, cfg)
	view.free()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _test_chunks(view: Variant, cfg: Dictionary) -> void:
	view._draw_terrain(Rect2(-320, 0, 256, 192))
	_check("西侧海域不生成越界陆地区块", view._terrain_chunks.is_empty())
	var corner = view._terrain_chunk(Vector2i.ZERO)
	_check("首次取用仅加载一个区块", view._terrain_chunks.size() == 1
		and corner.surfaces.size() == 64 and corner.surfaces[63] != null)
	var diagonal = view._terrain_chunk(Vector2i.ONE)
	_refresh(view)
	_check("未清理时反复经过同一块无需重算", view._terrain_chunk(Vector2i.ZERO) == corner
		and corner.recovery[63] == 0.0 and diagonal.recovery[0] == 0.0)

	# 只清一格；3×3 平滑核把中心的 4/12 和相邻区块角的 1/12 都带入下一帧。
	view.sim.state.pollution.reduce(Vector2(7, 7), 1.0, 0.5)
	_refresh(view)
	var clean = view._terrain_chunk(Vector2i.ZERO)
	var adjacent = view._terrain_chunk(Vector2i.ONE)
	_check("清理后不复用旧地表", is_equal_approx(clean.recovery[63], 1.0 / 3.0))
	_check("对角区块也能读取一格外的污染变化", is_equal_approx(adjacent.recovery[0], 1.0 / 12.0))

	var other := Simulation.new()
	other.setup(cfg)
	var preview := WorldView.new()
	preview.preview_only = true
	preview.setup(other, cfg)
	_refresh(preview)
	var id: String = other.state.wastes.keys()[0]
	var pos := Vector2i(other.state.wastes[id].pos)
	var key := Vector2i(pos.x >> 3, pos.y >> 3)
	var idx := (pos.y % 8) * 8 + pos.x % 8
	var before = preview.call("_terrain_chunk", key)
	var collected := other.state.take_one_waste(id)
	_refresh(preview)
	var after = preview.call("_terrain_chunk", key)
	_check("邻区驻留机拾取后地表恢复", collected and after.recovery[idx] > before.recovery[idx])
	_check("邻区变化不污染同编号主视图", view._terrain_chunk(Vector2i.ZERO) == clean)
	preview.free()

	view.setup(other, cfg)
	_check("切档重建时清空旧世界地表", view._terrain_chunks.is_empty())
	_refresh(view)
	var active = view._terrain_chunk(Vector2i.ZERO)
	var stale: WeakRef = weakref(view._terrain_chunk(Vector2i.RIGHT))
	var peak := 0
	for y in 8:
		for x in 8:
			view._terrain_chunk(Vector2i(x, y))
			view._terrain_chunk(Vector2i.ZERO)
			peak = maxi(peak, view._terrain_chunks.size())
	_check("遍历地图后驻留不超过 24 块并释放旧块", peak <= 24 and stale.get_ref() == null)
	_check("最近反复使用的区块不被淘汰", view._terrain_chunk(Vector2i.ZERO) == active)


## 图形模式以相同 GPU 和窗口运行修改前后版本：--script res://tests/test_render_chunks.gd -- --pixels
## 关掉视图动画并保持时钟不动，仅改变镜头和测试污染场。
func _pixels() -> void:
	var active := WorldView.new()
	var neighbor := WorldView.new()
	var camera := Camera2D.new()
	for i in 2:
		var view: WorldView = active if i == 0 else neighbor
		var cfg := ConfigLoader.load_level_config(i)
		var sim := Simulation.new()
		sim.setup(cfg)
		view.preview_only = i == 1
		view.position.x = i * 64 * WorldView.TILE
		view.z_index = -i
		root.add_child(view)
		view.set_process(false)
		view.setup(sim, cfg)
	root.add_child(camera)
	await process_frame
	var marks := []
	var points := [Vector2(-8.5, 32.5), Vector2(63.5, 19.5), Vector2(64.5, 19.5),
		Vector2(16.5, 6.0), Vector2(8, 8), Vector2(8, 8), Vector2(8, 8)]
	for i in points.size():
		if i == 4:
			var full := []
			full.resize(4096)
			full.fill(1.0)
			active.sim.state.pollution.from_array(full)
			active.sim.state.pollution.mark_baseline()
		if i == 5:
			active.sim.state.pollution.reduce(Vector2(7, 7), 1.0, 0.5)
		if i == 6:
			var empty := []
			empty.resize(4096)
			empty.fill(0.0)
			active.sim.state.pollution.from_array(empty)
		camera.position = points[i] * WorldView.TILE
		camera.force_update_scroll()
		active.queue_redraw()
		neighbor.queue_redraw()
		await RenderingServer.frame_post_draw
		var mark := hash(root.get_texture().get_image().get_data())
		print("pixels ", i, " ", points[i], " = ", mark)
		marks.append(mark)
	_check("相同镜头下污染状态变化能反映在画面上", marks[4] != marks[5] and marks[5] != marks[6])
	neighbor.queue_free()
	active.queue_free()
	camera.queue_free()
	await process_frame
	quit(0 if failed == 0 else 1)
