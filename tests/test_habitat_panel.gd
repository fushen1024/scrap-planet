extends "res://tests/test_ecology_ui.gd"

## 正常摇杆采集、卸货及跨接壤区。不设置坐标、币、库存、种群或通关状态。
const GROUPS := {
	9: ["copper_pine", "silver_birch", "forest_squirrel"],
	11: ["river_reed", "floating_leaf", "river_frog"],
	17: ["coastal_kelp", "shore_crab"],
}


func _picture(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	var filename := SaveManager.path("habitat-panel-" + key + "-" + str(DisplayServer.window_get_size().x) + ".png")
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _view() -> Dictionary:
	return panel.ecology.context(panel.data)


func _select_species(index: int) -> void:
	await _tap((81 + 147 * index) if _view().rows.size() == 2 else (55 + 98 * index), 61)


func _sell() -> void:
	await _shop()
	await _tap(254, 167)
	for i in 2:
		if i == 1:
			await _tap(288, 71)
		await _tap(196, 112)
		await _tap(261, 112)
		await _tap(140, 135)
	await _tap(42, 167)


func _equipment() -> void:
	await _sell()
	await _tap(24, 16)
	await _tap(175, 93)
	await _tap(247, 46)
	await _tap(109, 16)
	await _tap(42, 167)
	await _tap(266, 39)
	_check(panel.ecology.west and _view().profile == "west_water" and panel.data.water.gear == 1
		and _view().quality == 0 and panel.data.ecology.quality >= 9000, "真实浮航解锁西水页，陆地清完不替水域计分")
	await _select_species(2)
	var row: Dictionary = _view().rows[2]
	var before := sim.snapshot()
	await _tap(248, 105)
	_check(row.species == "reef_fish" and row.action == "release" and row.required_gear == 2
		and not row.can_introduce and sim.snapshot() == before, "浮航不冒充潜水，不代放礁鱼")
	await _tap(266, 167)
	await _picture("reef")
	await _tap(266, 39)
	_check(not panel.ecology.west and not panel.ecology.details and _view().profile == "meadow"
		and panel.ecology._selected == 0, "返回河岸重新选择本区物种")
	await _tap(284, 16)
	var at_shore := _walk(WorldState.Water.SHORE, 0.12)
	for i in 60:
		if sim.state.robot.pos.x < 0.5:
			break
		_step(Vector2.LEFT)
	_step(Vector2.ZERO)
	await _shop()
	await _tap(42, 167)
	_check(at_shore and sim.state.robot.pos.x < 1 and panel.data.water.form == WorldState.Water.SURFACE
		and panel.ecology.west and _view().profile == "west_water", "从西岸驶入真实水面后默认显示西部水域")
	await _picture("water-auto")
	await _tap(284, 16)
	for i in 60:
		if sim.state.robot.pos.x >= 2.0:
			break
		_step(Vector2.RIGHT)
	_step(Vector2.ZERO)


func _industrial() -> void:
	await _shop()
	await _tap(42, 167)
	var before := sim.snapshot()
	await _tap(74, 105)
	await _tap(144, 105)
	await _tap(248, 105)
	await _tap(159, 135)
	_check(not _view().supported and _view().profile == "industrial" and _view().coins > 0
		and before == sim.snapshot(), "工业地待治理，仍有余额也不会误购、投放或采收草地物种")
	await _picture("industrial")
	await _tap(284, 16)


func _habitat(index: int) -> bool:
	await _sell()
	await _tap(42, 167)
	var ids := []
	for row in _view().rows:
		ids.append(row.species)
	var label := "%02d 区 " % index
	_check(_view().supported and ids == GROUPS[index] and _view().quality >= 9000
		and _view().west_water.is_empty(), label + "按真实生境列出可选物种，不把首区西水带入异区")
	if ids != GROUPS[index]:
		return false
	var animal := ids.size() - 1
	await _select_species(animal)
	var row: Dictionary = _view().rows[animal]
	var before := sim.snapshot()
	await _tap(266, 167)
	await _tap(144, 105)
	await _tap(248, 105)
	_check(panel.ecology.details and panel.ecology._selected == animal and before == sim.snapshot()
		and row.required_host > 0 and row.host_name != "" and row.pair_min >= 2,
		label + "物种卡说明宿主与成对繁殖，原购买位置不穿透")
	await _picture(_view().profile + "-card")
	await _tap(266, 167)
	for i in row.pair_min - 1:
		await _tap(74, 105)
	var balance: int = _view().coins
	await _tap(144, 105, true)
	before = sim.snapshot()
	await _tap(248, 105)
	_check(_view().coins == balance - row.price * row.pair_min and _stock(animal) == row.pair_min
		and sim.snapshot() == before and _count(animal) == 0, label + "按单价购买一次，宿主未达标保留实物")
	var host := -1
	for i in _view().rows.size():
		if _view().rows[i].name == row.host_name:
			host = i
	if host < 0:
		_check(false, label + "本地必须可培育宿主")
		return false
	await _select_species(host)
	for i in row.required_host - 1:
		await _tap(74, 105)
	await _tap(144, 105)
	await _tap(248, 105, true)
	_check(_count(host) == row.required_host and _stock(host) == 0, label + "种植指定宿主，用量准确")
	await _select_species(animal)
	for i in row.pair_min - 1:
		await _tap(74, 105)
	await _tap(248, 105, true)
	_check(_count(animal) == row.pair_min and _stock(animal) == 0 and panel.notice.contains("放归"),
		label + "双指放归不重复扣除，动物不显示种植")
	before = sim.snapshot()
	await _tap(159, 135)
	_check(before == sim.snapshot(), label + "不拿非河岸植物产出纤维")
	await _picture(_view().profile)
	await _tap(284, 16)
	return true


## 单独检查保底图的标题，不改正在推进的世界或地图缓存。
func _fallback_caption() -> void:
	var cfg := ConfigLoader.load_level_config(11, 38157).duplicate(true)
	cfg.merge(ConfigLoader._normalize_generated(RegionGenerator._fallback({"seed": cfg.seed})), true)
	var sample := preload("res://data/biome_habitat_rules.gd").profile(cfg)
	sample.merge({"level_id": cfg.level_id, "quality": 0, "cleanliness": 0, "label": "旱地"})
	_check(sample.get("profile") == "dry" and panel.ecology._caption(sample).contains("替代·旱地"),
		"湿地保底图按可达沙砾采用旱地时，标题明确标注替代")


## 从实地导航到合法边，按真实方向跨入，再走到目的地的原生地面。
## 前导与清区沿用父脚本的输入；过界后把原事件交给主场景更新视图。
func _drive_to_panel(target: int) -> bool:
	var edge := {}
	for road in sim.state.water.roads:
		if road.target == target:
			edge = road
			break
	if edge.is_empty():
		return false
	var direction := Vector2(edge.dir)
	var aim := Vector2(edge.center) - direction * 2.0
	if not _walk(aim, 0.08) or not sim.submit({"type": &"set_move_input", "payload": {"direction": direction}}).ok:
		return false
	for i in 100:
		var events := sim.advance_to(sim.state.tick + 1)
		if sim.state.level_id != target:
			continue
		sim.reset_move_input()
		last_dir = Vector2.ZERO
		velocity = Vector2.ZERO
		game._dispatch_events(events)
		return game._level_index == target - 1 and sim.state.visited.has(target) and _settle_inside()
	print("真实接边未到达 ", target, " from ", sim.state.level_id, " @ ", sim.state.robot.pos, " ", sim.state.water.hint)
	return false


func _settle_inside() -> bool:
	var nav := sim.state.water.navigation_map(sim.map)
	var here := Vector2i(sim.state.robot.pos.floor())
	var base: Vector2 = sim._first_facility().pos
	var cells := nav.find_path(here, Vector2i(base.floor()), false)
	cells.push_front(here)
	for cell in cells:
		var point := Vector2(cell) + Vector2.ONE * 0.5
		var reached := false
		for step in 100:
			var slack: Vector2 = point - sim.state.robot.pos
			if slack.length() < 0.065:
				_step(Vector2.ZERO)
				reached = true
				break
			_step((slack * 4.0).limit_length())
		if not reached:
			return false
		if sim.map.can_stand(sim.state.robot.pos, sim.state.robot.radius):
			return true
	return false


func _flow() -> void:
	await _shop()
	await _tap(42, 167)
	var compatible: bool = panel.ecology.has_method("context") and panel.data.ecology.has("profile")
	_check(compatible, "原生态园可按实地切换物种与栖地条件")
	if not compatible:
		return
	_fallback_caption()
	await _tap(266, 39)
	_check(not panel.ecology.west and _view().profile == "meadow", "尚未装备浮航时不显示水域交易")
	await _tap(284, 16)
	var physical_arrivals := 0
	for id in range(1, 18):
		if sim.state.level_id != id or not _run_region(false, true):
			_check(false, "真实清理 %02d 区" % id)
			return
		if id == 1:
			await _equipment()
		elif id == 3:
			await _industrial()
		elif GROUPS.has(id):
			if not await _habitat(id):
				return
		if id < 17:
			var baseline := sim.snapshot()
			var jump := sim.submit({"type": &"fast_travel", "payload": {"id": id + 1}})
			if jump.code != &"level_locked" or sim.snapshot() != baseline or not _drive_to_panel(id + 1):
				_check(false, "清理不授予快移，必须实际越界到 %02d 区" % (id + 1))
				return
			physical_arrivals += 1
	_check(physical_arrivals == 16 and sim.state.level_id == 17 and sim.state.visited.size() == 17,
		"沿正式规则从首区抵达海岸，全程不注资、不替换世界数据")
	var loaded := Simulation.new()
	_check(SaveManager.save(sim) and SaveManager.load_into(loaded) and loaded.state.level_id == 17
		and loaded.state.visited == sim.state.visited and loaded.state.ecology.snapshot() == sim.state.ecology.snapshot(),
		"重开保留真实到访、跨区域种群和各地已花费的苗种")
