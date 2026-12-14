extends SceneTree

## 06.1 河岸种群绘制。用隔离夹具准备清理和周转金，投放走正式命令。
## 图形验收：--script res://tests/test_habitat_visuals.gd -- --capture
const EXPECTED := 17
const TICKS := preload("res://data/collection_rules.gd").STEPS_PER_SECOND
const STOCK := {"fiber_grass": 6, "starflower": 4, "meadow_butterfly": 4}
var passed := 0
var failed := 0
var marks := {}


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _setup(view: WorldView, index: int, seed: int) -> Simulation:
	var cfg := ConfigLoader.load_level_config(index, seed)
	var sim := Simulation.new()
	sim.setup(cfg)
	view.setup(sim, cfg)
	return sim


func _valid_sites(view: WorldView, bed: Variant) -> bool:
	var grass: Array = bed.grass
	var flowers: Array = bed.flowers
	var seen := {}
	for cell: Vector2i in grass + flowers:
		if seen.has(cell) or view._blocked_cells.has(cell) or view._terrain_rows[cell.y][cell.x] != "g" \
				or view._world_config.terrain_rows[cell.y][cell.x] != "g":
			return false
		seen[cell] = true
	return grass.size() == 12 and flowers.size() == 8


func _sites(view: WorldView, bed: Variant) -> void:
	for i in 2:
		_setup(view, i, 2024)
		_check("河岸 %d 有 20 个无重复、无水岩的草坡位置" % (i + 1), bed.active and _valid_sites(view, bed))
		var before: Array = bed.grass + bed.flowers
		_setup(view, i, 2024)
		_check("河岸 %d 读档不重排植株" % (i + 1), before == bed.grass + bed.flowers)
		_setup(view, i, 117)
		_check("河岸 %d 变更世界种子仍不越界" % (i + 1), _valid_sites(view, bed))
	_check("显示数量不超承载量", bed.counts({"fiber_grass": 1234, "starflower": 98,
		"meadow_butterfly": 999}) == Vector3i(12, 8, 6))
	_check("负数、缺少宿主与未知物种不能生成精灵", bed.counts({"fiber_grass": -2,
		"meadow_butterfly": 3, "other": 5}) == Vector3i.ZERO)
	_setup(view, 2, 2024)
	_check("换区清空位置，工业区保留原地表装饰", not bed.active and bed.grass.is_empty()
		and bed.flowers.is_empty() and bed.counts(STOCK) == Vector3i.ZERO)


func _command(sim: Simulation, name: StringName) -> bool:
	for species in STOCK:
		var result := sim.submit({"type": name, "payload": {"world_seed": sim.state.world_seed,
			"level_id": sim.state.level_id, "species": species, "quantity": STOCK[species]}})
		if not result.ok:
			return false
	return true


func _shot(view: WorldView, label: String) -> void:
	if not OS.get_cmdline_user_args().has("--capture"):
		return
	if DisplayServer.get_name() == "headless":
		_check("截图必须在图形模式运行", false)
		return
	view.queue_redraw()
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	marks[label] = hash(frame.get_data())
	var path := "res://dist/habitat-%s-%d.png" % [label, frame.get_width()]
	if frame.save_png(path) != OK:
		_check("截图写入 " + path, false)


func _play(view: WorldView, bed: Variant) -> void:
	var sim := _setup(view, 0, 2024)
	sim.state.industry.coins = 200
	for id in sim.state.wastes.keys():
		sim.state.take_one_waste(id)
	sim.advance_to(sim.state.tick + 1)
	var clear := sim.query({"kind": "collection"})
	_check("清理完毕也不能自动复生", clear.has("populations") and bed.counts(clear.populations) == Vector3i.ZERO)
	_check("单纯购买不会长出作物", _command(sim, &"buy_specimen")
		and bed.counts(sim.query({"kind": "collection"}).populations) == Vector3i.ZERO)
	await _shot(view, "empty")
	var before: Array = bed.grass + bed.flowers
	_check("实际播种和放归，数量来自只读采集视图", _command(sim, &"introduce_species")
		and bed.counts(sim.query({"kind": "collection"}).populations) == Vector3i(6, 4, 4))
	var saved := sim.snapshot()
	await _shot(view, "introduced")
	_check("绘制不改变存档", saved == sim.snapshot())
	sim.advance_to(sim.state.tick + 90 * TICKS)
	_check("生长时新增位置不挪动原有植株", bed.counts(sim.query({"kind": "collection"}).populations)
		== Vector3i(9, 5, 5) and before == bed.grass + bed.flowers)
	await _shot(view, "grown")
	var harvest := sim.submit({"type": &"harvest_fiber", "payload": {"world_seed": sim.state.world_seed,
		"level_id": sim.state.level_id, "species": "fiber_grass", "quantity": 3}})
	_check("实际收割只减少草株，不移走花蝶", harvest.ok
		and bed.counts(sim.query({"kind": "collection"}).populations) == Vector3i(6, 5, 5))
	await _shot(view, "harvest")
	# 两组同 tick、同镜头且关闭动画的对照，防止有统计却漏掉实际绘制。
	if not marks.is_empty() and (marks.empty == marks.introduced or marks.grown == marks.harvest):
		_check("种群变化须反映到画面", false)
	var preview := WorldView.new()
	preview.preview_only = true
	var other := _setup(preview, 0, 2024)
	_check("同号区域共用地表素材但不串种群", preview._art == view._art
		and preview.get("_habitat").counts(other.query({"kind": "collection"}).populations) == Vector3i.ZERO)
	preview.free()


func _run() -> void:
	var view := WorldView.new()
	root.add_child(view)
	view.set_process(false)
	var camera := Camera2D.new()
	camera.position = Vector2(50.5, 54) * WorldView.TILE
	root.add_child(camera)
	await process_frame
	var bed = view.get("_habitat")
	_check("WorldView 具有独立的栖息地绘制器", bed != null)
	if bed != null:
		_sites(view, bed)
		await _play(view, bed)
	view.free()
	camera.free()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))
