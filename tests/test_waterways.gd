extends "res://tests/test_regions.gd"

const W := preload("res://systems/world/waterways.gd")
const WET := {"facility_id": W.WET}
var game: GameRoot
var passed := 0
const CARDINAL := [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label, " ", sim.state.robot.get("pos"), " ", sim.state.cargo)
	return ok


func _send(kind: String, data: Dictionary) -> Dictionary:
	return sim.submit({"type": kind, "payload": data})


func _sail(goal: Vector2) -> bool:
	for n in 650:
		var offset: Vector2 = goal - sim.state.robot.pos
		if offset.length() < 0.09:
			_step(Vector2.ZERO)
			return true
		_step((offset * 4.0).limit_length())
	return false


func _frame() -> void:
	await process_frame
	await process_frame


func _shot(key: String) -> void:
	# 手动推进模拟时给渲染两帧感知形态变化，录图与无头检查保持完全相同的模拟时间。
	await _frame()
	if key in ["sea", "river", "estuary"]:
		sim.advance_to(sim.state.tick + 13)
	game._hud.refresh(sim.query())
	game._update_camera(true)
	game._camera.force_update_scroll()
	await _frame()
	if DisplayServer.get_name() != "headless" and OS.get_cmdline_user_args().has("--capture"):
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://dist/android/v04-" + key + ".png")


func _tap(x: int, y: int) -> void:
	game._press(game._workshop._origin() + Vector2(x, y), 2)
	await _frame()


func _menu() -> void:
	game._press(game._hud.workshop_rect().get_center(), 1)
	await _frame()
	await _tap(175, 93)


func _generate() -> bool:
	var sea := W.new()
	sea.active = true
	var variants := {}
	for seed_value in 64:
		sea.generate(seed_value)
		var copy := sea.tiles.duplicate()
		sea.generate(seed_value)
		if copy != sea.tiles:
			return false
		variants[hash(copy)] = true
		for grade in [1, 2]:
			var start := Vector2i(0, 26)
			var queue := [start]
			var seen := {start: true}
			var i := 0
			while i < queue.size():
				var cell: Vector2i = queue[i]
				i += 1
				for dir in CARDINAL:
					var next: Vector2i = cell + dir
					if next.x <= 0 and not seen.has(next) and W.WestPages.can_cross(sea.terrain(next), grade >= W.SURFACE):
						seen[next] = true
						queue.append(next)
			for row in sea.finds.values():
				var reachable := seen.has(Vector2i(row.position.floor()))
				if not reachable:
					return false
				var layer := W.item_layer(row.item_id)
				if sea.find_layer(row.id) != layer or (layer <= grade) != (row.item_id != "wet_wreck" or grade == W.DEEP):
					return false
	return variants.size() >= 60


func _unload() -> bool:
	while not sim.state.cargo.is_empty():
		if not _send("unload_cargo", WET).ok:
			return false
		sim.advance_to(sim.state.tick + 60)
		if not _send("collect_output", WET).ok:
			return false
	return true


func _old_shores() -> bool:
	var covered := 0
	for index in range(3, 20):
		var cfg := ConfigLoader.load_level_config(index)
		var section := Simulation.new()
		section.setup(cfg)
		var water := section.state.water
		var checked := false
		for y in range(1, 63):
			for x in range(1, 63):
				var tile := Vector2i(x, y)
				if water.terrain(tile) != W.SURFACE:
					continue
				var point := Vector2(tile) + Vector2.ONE * 0.5
				if water.can_stand(section.map, point, 0.4) or section.map.can_stand(point, 0.4):
					return false
				section.state.add_materials(W.FLOAT)
				if not section.submit({"type": "water_module", "payload": {"module": "float"}}).ok:
					return false
				if not water.can_stand(section.map, point, 0.4) or section.can_place_device(point):
					return false
				covered += 1
				checked = true
				break
			if checked:
				break
	print("原生成区域内陆水格覆盖 ", covered)
	return covered > 0


func _remote_test() -> void:
	var base := Simulation.new()
	base.setup(ConfigLoader.load_level_config(0))
	# 保留旧场景的精确调度时间和快移资格，但用候选实际 v41 迁移注入历史资格。
	# 不能把编号 2 伪造为已到访，否则会绕过兼容读写的正向证据。
	var legacy := base.snapshot()
	legacy.schema_version = 41
	legacy.unlocked_level = 2
	legacy.erase("visited")
	legacy.erase("waypoints")
	legacy.water.erase("diving")
	if not _check("旧档资格允许快移但不算提前到访", base.restore(legacy).ok
			and base.query({"kind": "waypoints"}).has(2) and not base.query({"kind": "visited"}).has(2)):
		return
	base.state.add_materials({"metal": 3, "plastic": 2})
	base.state.industry.coins = 10
	base.state.robot.pos = Vector2(7.5, 27.5)
	base.state.add_cargo("crushed_can", 4)
	_check("初始基地送入四罐", base.submit({"type":"unload_cargo", "payload":{"facility_id":"facility_starter"}}).ok)
	_check("铺设跨区供应所需本地线路", base.submit({"type":"depot", "payload":{"position":Vector2(4.5,28.5)}}).ok
		and base.submit({"type":"connect_depot","payload":base.query({"kind":"route","index":0})}).ok)
	base.advance_to(10)
	if not _check("离开在制基地", base.load_level(ConfigLoader.load_level_config(1)).ok
			and base.query({"kind":"industry"}).remote == ["1"]):
		return
	base.advance_to(72)
	var snapshot := base.snapshot()
	var old: Dictionary = snapshot.regions.get("1", {})
	var depots: Array = old.get("depots", [])
	_check("远区拆解并发车", depots.size() == 1 and depots[0].packet == {"metal":4}
			and base.state.material_count("metal") == 0)
	var clone := Simulation.new()
	if not _check("远区货物写盘恢复", SaveManager.save(base) and SaveManager.load_into(clone)):
		return
	var events := base.advance_to(100)
	_check("一次到货，读档及原时间线一致", events == clone.advance_to(100) and events.size() == 1 and events[0].payload.level_id == 1 and clone.state.material_count("metal") == 4)
	_check("无任务的远区停止调度", clone.query({"kind":"industry"}).remote.is_empty())
	# load_into 是同代只读影子，不接管现场。回访必须让正式继续取得活动写权限。
	var shadow_before := clone.snapshot()
	_check("同代影子不得越权快移或改账", not clone.load_level(ConfigLoader.load_level_config(0)).ok
			and shadow_before == clone.snapshot())
	var resumed := SaveManager.start_slot(SaveManager.active_slot, "continue")
	if not _check("正式继续接管当前槽的调度与移动权", resumed.ok
			and SaveManager.owns_active_session(resumed.get("simulation"))):
		return
	var active: Simulation = resumed.simulation
	_check("回访只保留一份货物", active.advance_to(100) == events
			and active.load_level(ConfigLoader.load_level_config(0)).ok
			and active.advance_to(195).is_empty() and active.state.material_count("metal") == 4)


## 使用与地图同源的接边路线，格心后继续推到实际越界，不拨动内部权限。
func _cross_east() -> bool:
	var nav := sim.query({"kind":"directions", "id":2})
	var path: Array = nav.get("path", [])
	if path.is_empty():
		return false
	for point: Vector2 in path:
		if not _sail(point):
			return false
	for i in 20:
		_step(Vector2.RIGHT)
		if sim.state.level_id == 2:
			_step(Vector2.ZERO)
			return true
	return false


func _run() -> void:
	# 上一步的独立远区回收档不能与从头摇杆航行的世界互相覆盖。
	_remote_test()
	SaveManager.use_test_directory()
	game = load("res://scenes/game/game.tscn").instantiate()
	root.add_child(game)
	game.set_process(false)
	game._audio_enabled = false
	sim = game.sim
	if OS.get_cmdline_user_args().has("--capture"):
		for frame in 230:
			await process_frame
	await _frame()
	_check("既有地图内陆水格仅装备后开放，清扫机不能下水", _old_shores())
	_check("64 个种子重建、水面全程可达和水货层级资格", _generate())
	_check("无材料不可制作", not _send("water_module", {"module":"float"}).ok)
	_check("不能越级安装", not _send("water_module", {"module":"dive"}).ok)
	_check("摇杆采集首区，开旧清理地标但不凭空允许快移", _run_region(false, true)
			and not sim.query({"kind":"waypoints"}).has(2))
	print("LAND ", sim.state.materials)
	_check("原地图可达西岸", _walk(W.SHORE, 0.12))
	_step(Vector2.ZERO)
	for i in 36:
		_step(Vector2.LEFT)
	_check("无装备停在岸上且未吸附", sim.state.robot.pos.x >= 1.39 and sim.state.water.taken.is_empty() and not sim.state.water.hint.is_empty())
	await _shot("shore")
	_step(Vector2.ZERO)
	await _menu()
	_check("正式工坊入口", game._workshop.visible and game._workshop.tab == 9)
	await _shot("gear")
	var metal := sim.state.material_count("metal")
	await _tap(247, 46)
	_check("浮航制作扣取陆地库存", sim.state.water.equipment == 1 and sim.state.material_count("metal") == metal - 6)
	_check("重复安装不扣料", not _send("water_module", {"module":"float"}).ok and sim.state.material_count("metal") == metal - 6)
	await _tap(284, 15)
	var branch := sim.state.water.lake_x + 0.5
	_check("西行入河并浮航", _sail(Vector2(-5.5,26.5)) and sim.state.water.form(sim.state.robot.pos) == 1)
	await _shot("river")
	_check("转弯进入镜湖", _sail(Vector2(branch,26.5)) and _sail(Vector2(branch,12.5)) and sim.state.cargo.has("wet_net"))
	await _shot("lake")
	_check("湖面货舱已满", sim.state.remaining_capacity() == 0)
	var before := sim.snapshot()
	var bad := before.duplicate(true)
	bad.water.equipment = 0
	_check("水面无装备档拒绝且不改变状态", not sim.restore(bad).ok and sim.snapshot() == before)
	var other := Simulation.new()
	_check("水上写盘重启保留位置和货舱", SaveManager.save(sim) and SaveManager.load_into(other) and other.state.robot.pos.is_equal_approx(sim.state.robot.pos) and other.state.cargo == sim.state.cargo and other.state.water.taken == sim.state.water.taken)
	_check("满载原路返回，自动切换履带", _sail(Vector2(branch,26.5)) and _sail(Vector2(7.5,26.5)) and sim.state.water.form(sim.state.robot.pos) == 0)
	var load_before := sim.state.cargo.duplicate()
	_check("普通场拒收并保留专属件", _send("unload_cargo", {"facility_id":"facility_starter"}).code == &"wet_only" and sim.state.cargo == load_before)
	var went_to_water := _sail(Vector2(0.82, 26.5))
	var float_pos: Vector2 = sim.state.robot.pos
	_check("水中虽进原交互半径也不可交接，货物不变", went_to_water
			and float_pos.distance_to(W.SHORE) <= Simulation.UNLOAD_RANGE
			and sim.state.water.form(float_pos) == W.SURFACE
			and not sim.query({"kind": "water_route"}).get("arrived", false)
			and not _send("unload_cargo", WET).ok and sim.state.cargo == load_before)
	_check("回到水域站", _sail(W.SHORE) and sim.state.water.station_access(sim.state.robot.pos))
	game._hud.refresh(sim.query())
	game._press(game._hud.button_rect().get_center(), 1)
	_check("卸货按钮送入水域站且只收六格整件", sim.state.used_capacity() == 6 and sim.state.facility_input_used(sim.state.water.station) == 6)
	_check("站满拒绝且不吞货", not _send("unload_cargo", WET).ok and sim.state.used_capacity() == 6)
	await _frame()
	sim.advance_to(sim.state.tick + 30)
	await _shot("dock")
	_check("在制水域批次写盘", SaveManager.save(sim) and SaveManager.load_into(other) and other.state.water.station.job.remaining == 30)
	sim.advance_to(sim.state.tick + 30)
	other.advance_to(other.state.tick + 30)
	_check("恢复后产出一致", not sim.state.water.station.output.is_empty() and sim.state.water.station.output == other.state.water.station.output)
	await _menu()
	await _tap(250,114)
	_check("面板成功收取且不可重复取", sim.state.water.station.output.is_empty() and not _send("collect_output", WET).ok)
	await _tap(284,15)
	_check("剩余货物可继续拆解", _unload())
	_check("航行到近海", _sail(Vector2(-29.5,26.5)))
	for i in 75:
		_step(Vector2.LEFT)
	_check("浮航过实际深海水面，不能在此层吸附底部残骸",
			sim.state.water.terrain(Vector2i(Vector2(sim.state.robot.pos).floor())) == W.DEEP
			and sim.state.water.form(sim.state.robot.pos) == W.SURFACE and not sim.state.cargo.has("wet_wreck")
			and _send("water_layer", {"diving": true}).code == &"needs_dive")
	await _shot("estuary")
	_step(Vector2.ZERO)
	_check("返岸卸空", _sail(W.SHORE) and _unload())
	await _menu()
	await _tap(246,80)
	await _tap(284,15)
	_check("完成潜水模块", sim.state.water.equipment == 2)
	_check("进入深水后仍浮航，不能自动拾取", _sail(Vector2(-37.5,26.5))
			and sim.state.water.form(sim.state.robot.pos) == W.SURFACE and not sim.state.cargo.has("wet_wreck"))
	var take_before := sim.state.water.taken.size()
	_check("在实际海床主动下潜", _send("water_layer", {"diving": true}).ok)
	_step(Vector2.ZERO)
	_check("海床吸附合法残骸，并记录唯一原生 ID", sim.state.water.form(sim.state.robot.pos) == W.DEEP
			and sim.state.cargo.has("wet_wreck") and sim.state.water.taken.has("water_-38_26")
			and sim.state.water.taken.size() == take_before + 1)
	await _shot("sea")
	var deep_snapshot := sim.snapshot()
	var invalid := deep_snapshot.duplicate(true)
	invalid.water.equipment = W.SURFACE
	_check("装备与潜航记录不一致的深海档拒绝，且原档未变", not sim.restore(invalid).ok
			and sim.snapshot() == deep_snapshot)
	var reef := sim.state.water.tiles.find(W.REEF)
	var reef_point := Vector2(-(reef % (W.WIDTH + 1)), floori(float(reef) / (W.WIDTH + 1))) + Vector2.ONE * 0.5
	_check("潜水模块不可穿透礁石或越界", reef >= 0 and not sim.state.water.can_stand(sim.map, reef_point, 0.4) and not sim.state.water.can_stand(sim.map, Vector2(-49,26), 0.4))
	_check("海床存档", SaveManager.save(sim) and SaveManager.load_into(other) and other.state.water.form(other.state.robot.pos) == 2)
	_check("潜水上浮再上岸", _sail(W.SHORE) and _unload())
	var cleared := sim.state.water.taken.duplicate()
	_check("返航后仍可到旧闸口，但不会因地标自动授予到访", _walk(sim.gate_position(), 1.4)
			and not sim.query({"kind":"waypoints"}).has(2))
	_check("真实驾驶首访后才登记且异区保留水件记录", _cross_east()
			and sim.state.visited.has(2) and sim.state.water.taken == cleared)
	_check("切区再回访不重复生成", sim.load_level(ConfigLoader.load_level_config(0)).ok
			and sim.state.water.taken == cleared and sim.state.water.equipment == W.DEEP)
	print("WATER ", cleared.size(), " ", sim.state.materials)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
