extends SceneTree

## 只计 WorldView.setup()。预先生成配置和模拟，分开测新预览节点与原节点换区。
## godot --headless --path . --script res://tests/bench_frontier.gd
const LEVELS := [1, 2, 11, 12]
const ROUNDS := 12


func _stats(samples: Array) -> String:
	samples.sort()
	return "p50=%.3f ms p95=%.3f ms" % [
		samples[samples.size() >> 1] / 1000.0, samples[ceili(samples.size() * 0.95) - 1] / 1000.0]


func _stamp(view: WorldView) -> int:
	var ornaments := []
	for item in view._frontier:
		ornaments.append([item[0].resource_path, item[1]])
	return hash([view._terrain_rows, view._blocked_cells, view._weather, view._ground_tint,
			view._scenery.size(), view._flora_tex.size(), view._wildlife_tex.size(), ornaments])


## 可选图形校验。固定相机和时钟，打印实际帧像素摘要，不改动档案。
func _pixels() -> void:
	var active := WorldView.new()
	root.add_child(active)
	active.set_process(false)
	var camera := Camera2D.new()
	root.add_child(camera)
	var centers := [Vector2(52, 20), Vector2(16.5, 6), Vector2(12, 20), Vector2(52, 20), Vector2(12, 20)]
	var ids := [1, 1, 2, 11, 12]
	for i in ids.size():
		var cfg := ConfigLoader.load_level_config(ids[i] - 1)
		var sim := Simulation.new()
		sim.setup(cfg)
		active.setup(sim, cfg)
		camera.position = centers[i] * WorldView.TILE
		camera.force_update_scroll()
		active.queue_redraw()
		await RenderingServer.frame_post_draw
		print("pixels %02d at %s = %s" % [ids[i], centers[i], hash(root.get_texture().get_image().get_data())])
	camera.queue_free()
	active.queue_free()
	await process_frame
	quit()


## 检查同一区号改装饰与水面时缓存失效，已有预览的旧几何不受污染。
func _check_cache(active: WorldView, first: Dictionary) -> bool:
	var other := WorldView.new()
	other.setup(first.sim, first.cfg)
	var count := other._scenery.size()
	var original := _stamp(other)
	var changed: Dictionary = first.cfg.duplicate(true)
	changed.decorations.append({"x": 11, "y": 12, "sprite": "props/river_reeds.png"})
	active.setup(first.sim, changed)
	var ok := active._scenery.size() == count + 1 and _stamp(other) == original
	var second := Simulation.new()
	second.setup(changed)
	active.setup(second, changed)
	var before := active._banks.size()
	var row := ".".repeat(64)
	second.state.water.rows.fill(row)
	active.setup(second, changed)
	ok = ok and active._banks.is_empty() and before > 0 and _stamp(other) == original
	other.free()
	for i in range(20):
		var cfg := ConfigLoader.load_level_config(i)
		var sim := Simulation.new()
		sim.setup(cfg)
		active.setup(sim, cfg)
		ok = ok and active._art.landscapes.size() <= WorldView.MAX_LANDSCAPES
		ok = ok and active._art.textures.size() <= WorldView.MAX_TEXTURES
	active.setup(first.sim, first.cfg)
	return ok and _stamp(active) == original


func _init() -> void:
	SaveManager.use_test_directory()
	if OS.get_cmdline_user_args().has("--pixels") and DisplayServer.get_name() != "headless":
		call_deferred("_pixels")
		return
	var fixtures := {}
	for id in LEVELS:
		var cfg := ConfigLoader.load_level_config(id - 1)
		var sim := Simulation.new()
		sim.setup(cfg)
		fixtures[id] = {"sim": sim, "cfg": cfg, "main": [], "preview": []}

	var active := WorldView.new()
	var ok := true
	for turn in ROUNDS + 1:
		for id in LEVELS:
			var row: Dictionary = fixtures[id]
			var preview := WorldView.new()
			preview.preview_only = true
			var start := Time.get_ticks_usec()
			preview.setup(row.sim, row.cfg)
			var mid := Time.get_ticks_usec()
			active.setup(row.sim, row.cfg)
			var end := Time.get_ticks_usec()
			if turn == 0:
				row.stamp = _stamp(active)
				print("first %02d preview=%.3f main=%.3f ms stamp=%s" % [
					id, (mid - start) / 1000.0, (end - mid) / 1000.0, row.stamp])
			else:
				row.preview.append(mid - start)
				row.main.append(end - mid)
			ok = ok and _stamp(active) == row.stamp and _stamp(preview) == row.stamp
			preview.free()
	ok = _check_cache(active, fixtures[1]) and ok
	var ownership: WeakRef = weakref(active._art)
	active.free()
	ok = ok and ownership.get_ref() == null
	for id in LEVELS:
		var row: Dictionary = fixtures[id]
		print("%02d preview %s | main %s" % [id, _stats(row.preview), _stats(row.main)])
	print("WorldView benchmark %s" % ("PASS" if ok else "FAIL"))
	quit(0 if ok else 1)
