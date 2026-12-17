extends SceneTree

## 从正式入口开新档，不修改坐标、库存和解锁进度。自动驾驶只输出移动方向。
const SEED_A := 38157
var game: GameRoot
var passed := 0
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
		print("  [FAIL] ", label)
	return ok


func _boot() -> void:
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)


func _tap(rect: Rect2) -> void:
	var event := InputEventScreenTouch.new()
	event.position = game._slots.get_transform() * rect.get_center()
	event.pressed = true
	game._input(event)
	event.pressed = false
	game._input(event)
	game._audio_enabled = false
	game._vibration_enabled = false


func _step(direction: Vector2) -> void:
	game._on_joystick_changed(direction)
	game._process(1.0 / Simulation.STEPS_PER_SECOND)


func _follow(points: Array, _legacy_gate := false) -> bool:
	for point in points:
		for tick in 100:
			var delta: Vector2 = point - game.sim.state.robot.pos
			if delta.length() < 0.075:
				break
			if tick == 99:
				print("无法到达 ", point, "，当前位置 ", game.sim.state.robot.pos,
						"，区域菜单 ", game._hud.is_region_open(), "，tick ", game.sim.state.tick)
				return false
			_step((delta * 4.0).limit_length())
	_step(Vector2.ZERO)
	return true


func _walk(goal: Vector2, _legacy_gate := false) -> bool:
	var start := Vector2i(game.sim.state.robot.pos)
	var nav := game.sim.state.water.navigation_map(game.sim.map)
	var cells := nav.find_path(start, Vector2i(goal), false)
	if cells.is_empty() and start != Vector2i(goal):
		return false
	var points := [Vector2(start) + Vector2.ONE * 0.5]
	for cell in cells:
		points.append(Vector2(cell) + Vector2.ONE * 0.5)
	return _follow(points)


func _pick_nearest() -> bool:
	var world := game.sim.state
	var nearest := INF
	var goal := Vector2.ZERO
	for waste in world.wastes.values():
		if world.unit_of(waste.item_id) > world.remaining_capacity():
			continue
		var distance: float = world.robot.pos.distance_to(waste.pos)
		if distance < nearest:
			nearest = distance
			goal = waste.pos
	if nearest == INF:
		return false
	if not _walk(goal):
		return false
	for i in 280:
		if not world.active_buffs.has("jam"):
			break
		_step(Vector2.ZERO)
	return true


func _clear_first() -> bool:
	var world := game.sim.state
	var base: Dictionary = world.facilities.values()[0]
	for attempt in world.initial_waste_count * 3:
		if world.wastes.is_empty() and world.cargo.is_empty():
			break
		if _pick_nearest():
			continue
		if world.cargo.is_empty() or not _walk(base.pos):
			return false
		game._on_unload_requested()
		for i in 3600:
			if base.input.is_empty() and base.output.is_empty():
				break
			_step(Vector2.ZERO)
			if not base.output.is_empty():
				var claim := game.sim.submit({"type": "collect_output", "payload": {"facility_id": base.id}})
				if not claim.ok:
					return false
				game._dispatch_events(claim.events)
	# 清场只显示结果。真实去邻岸靠驾驶；此前地图可引路，但无快移权。
	var before := game.sim.snapshot()
	var blocked := game.sim.submit({"type": &"fast_travel", "payload": {"id": 2}})
	return game.sim.is_gate_active() and not game._hud.is_region_open() and world.wastes.is_empty() \
			and world.cargo.is_empty() and base.input.is_empty() and base.job.is_empty() and base.output.is_empty() \
			and blocked.code == &"level_locked" and game.sim.snapshot() == before \
			and game.sim.query({"kind": &"visited"}) == {1: true} \
			and game.sim.query({"kind": &"waypoints"}) == {1: true}


## 照着新版整条导航逐格开。当真正跨缝时，只把尚未走完的导航复制到新坐标系，
## 绝不移动玩家位置或替它持有快移许可。GameRoot 仍按自己的事件更新视口。
func _cross_global(target: int, path: Array) -> bool:
	var geo := game.sim.state.water.geo
	var shift := Vector2.ZERO
	var seen_preview := false
	var sampled := Vector2.INF
	var start_id := game.sim.state.level_id
	for raw_point in path:
		var arrived := false
		for step in 100:
			var id := game.sim.state.level_id
			var prior: Vector2 = game.sim.state.robot.pos
			var d: Vector2 = raw_point + shift - prior
			if not seen_preview and (not sampled.is_finite() or prior.distance_to(sampled) >= 2.0):
				# 手动步进的无头主场景没有壁钟相机缓动；按真实车位请求正式相机更新。
				game._update_camera(true)
				sampled = prior
			var preview: WorldView = game._centers.get(target)
			if id != target and preview != null and preview.sim != null:
				seen_preview = seen_preview or (preview.sim.state.world_seed == SEED_A
						and preview.sim.state.level_id == target)
			if d.length() < 0.075:
				arrived = true
				break
			var stride := Simulation.ROBOT_SPEED * game.sim.state.buff_mult("speed") / float(Simulation.STEPS_PER_SECOND)
			_step((d * 4.0).limit_length())
			var next_id := game.sim.state.level_id
			if next_id != id:
				var moved: Vector2 = game.sim.state.robot.pos - prior
				var correction := Vector2(geo.anchor(id) - geo.anchor(next_id))
				correction.x += roundf((moved.x - correction.x) / geo.world_size.x) * geo.world_size.x
				if (moved - correction).length() > stride + 0.002 \
						or not geo.owns_position(next_id, game.sim.state.robot.pos):
					return false
				shift += correction
		if not arrived:
			print("无法到达全球路径点 ", raw_point + shift, "，当前位置 ", game.sim.state.robot.pos)
			return false
	_step(Vector2.ZERO)
	return seen_preview and game.sim.state.level_id != start_id and game.sim.state.level_id == target \
			and game._level_index == target - 1 and game.world_config.get("world_seed") == SEED_A \
			and game.sim.query({"kind": &"visited"}).has(target) and game.sim.query({"kind": &"waypoints"}).has(target)


func _cross(target: int, direction: Vector2) -> bool:
	var path: Array = game.sim.query({"kind": "directions", "id": target}).get("path", [])
	if path.is_empty():
		return false
	if game.sim.state.water.geo != null:
		return _cross_global(target, path)
	if not _follow(path):
		return false
	if game._neighbor_id != target or game._neighbor_config.get("world_seed") != SEED_A:
		return false
	for tick in 30:
		_step(direction)
		if game.sim.state.level_id == target:
			_step(Vector2.ZERO)
			return game.world_config.get("world_seed") == SEED_A and game._level_index == target - 1 \
					and game.sim.query({"kind": &"visited"}).has(target) \
					and game.sim.query({"kind": &"waypoints"}).has(target)
	return false


func _journey() -> void:
	_boot()
	_tap(game._slots.slot_rect(1))
	game._open_slots()
	var prior := SaveManager.path(SaveManager.SAVE)
	var digest := FileAccess.get_sha256(prior)
	if not _check("主场景一键开默认档", not digest.is_empty() and SaveManager.slots()[0].get("world_seed") == 2024):
		return
	var menu = game._slots
	_tap(menu.seed_rect(2))
	for digit in str(SEED_A):
		_tap(menu.digit_rect(int(digit)))
	_tap(menu.seed_confirm_rect())
	if not _check("触摸选种后进入另一个世界", not menu.visible and SaveManager.active_slot == 2
			and game.sim.snapshot().get("world_seed") == SEED_A and game.world_config.get("world_seed") == SEED_A):
		return
	if not _check("摇杆清理首区并交料，不自动解锁未访邻岸", _clear_first()):
		return
	var materials := game.sim.state.materials.duplicate()
	if not _check("沿自然边缘预览后驾入邻区", _cross(2, Vector2.RIGHT)):
		return
	if not _check("邻区实采带货", _pick_nearest() and game.sim.state.used_capacity() > 0):
		return
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	var snap := game.sim.snapshot()
	game._process(60.0)
	_check("暂停不推进", game.sim.snapshot() == snap)
	game.free()
	_boot()
	_tap(game._slots.slot_rect(2))
	if not _check("重建主场景后恢复原世界、位置、货物及进度", not game._slots.visible
			and not SaveManager.recovered and game.sim.snapshot() == snap):
		return
	var cargo := game.sim.state.cargo.duplicate()
	var before_return := game.sim.snapshot()
	var rejected := game.sim.submit({"type": &"fast_travel", "payload": {"id": 1}})
	if not _check("带货拒绝快移，实驶沿岸返回首区", rejected.code == &"cargo_not_empty" \
			and game.sim.snapshot() == before_return and _cross(1, Vector2.LEFT)):
		return
	_check("回访已清区域不重生、不丢货、不重复结算", game.sim.state.wastes.is_empty()
			and game.sim.state.cargo == cargo and game.sim.state.materials == materials)
	game._open_slots()
	_tap(game._slots.slot_rect(1))
	_check("默认档字节未变，仍为独立开局", FileAccess.get_sha256(prior) == digest
			and SaveManager.active_slot == 1 and game.sim.query({"kind": &"visited"}) == {1: true}
			and game.sim.query({"kind": &"waypoints"}) == {1: true}
			and game.sim.snapshot().get("world_seed") == 2024 and game.sim.state.wastes.size() == 36)


func _run() -> void:
	_journey()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
