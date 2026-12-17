extends "res://tests/test_planet_journey.gd"

## 10.1：另一个实际生成世界。只复用摇杆、下潜、交易和投种命令，不调用 UI 夹具或改档。
var audit_seed := 38157


func _move(id: int) -> bool:
	return sim.state.level_id == id or (sim.state.visited.has(id) and sim.state.cargo.is_empty()
		and _command("fast_travel", {"id": id}).ok and sim.state.level_id == id)


## 第一次只能真实驾驶。记录清场后的拒绝，再用父脚本的真实接边和落脚。
func _first_visit(id: int) -> bool:
	var before := sim.snapshot()
	var crossing_from := sim.state.level_id
	var denied := _command("fast_travel", {"id": id})
	if denied.ok or denied.code != &"level_locked" or not denied.events.is_empty() or sim.snapshot() != before:
		return false
	if not _drive_to_adjacent(id) or sim.state.level_id != id or not sim.state.visited.has(id):
		return false
	print("FIRST ROAD ", crossing_from, " -> ", id, " arrived_pickups=", _arrived_pickups, " tick=", sim.state.tick)
	return true


func _clear_native_region(id: int) -> bool:
	return sim.state.level_id == id and sim.state.visited.has(id) and _run_region(false, true) \
		and clears == 1 and gates == 0 and items + _arrived_pickups == sim.state.initial_waste_count \
		and sim.state.cargo.is_empty() and sim._first_facility().input.is_empty() \
		and sim._first_facility().job.is_empty() and sim._first_facility().output.is_empty()


func _clear_second() -> bool:
	sim.setup(ConfigLoader.load_level_config(0, audit_seed))
	if not _check(sim.state.world_seed == audit_seed and sim.state.generator_version == 2 and sim.state.materials.is_empty()
			and sim.state.industry.coins == 0 and sim.state.visited == {1: true} and sim.query({"kind": "waypoints"}) == {1: true}, "非默认生成器从空档首区开始"):
		return false
	var count := 0
	var crossed := 0
	_arrived_pickups = 0
	for level in range(1, 21):
		if not _clear_native_region(level):
			print("SEED BLOCK ", audit_seed, " region=", level, " robot=", sim.state.robot.pos, " left=", sim.state.wastes.size())
			return false
		count += items + _arrived_pickups
		if level < 20:
			if not _first_visit(level + 1):
				return false
			crossed += 1
	if not _check(count == 1312 and crossed == 19 and sim.state.visited.size() == 20
			and _move(1) and _drain_water() and _depleted() and sim.state.water.taken.size() == 23,
			"十九次真实驾驶接边，二十区与西侧水域原生货归零"):
		return false
	var w := sim.state
	print("SEED CLEARED ", audit_seed, " land=", count, " west=", w.water.taken.size(), " tick=", w.tick, " raw=", w.materials)
	for id in IndustryRules.MATERIALS:
		while w.material_count(id) > 0:
			var qty := mini(999, w.material_count(id))
			if not _command("trade", {"action": "sell", "id": id, "quantity": qty}).ok:
				return false
	var empty := _planet()
	return _check(w.materials.is_empty() and w.industry.coins >= 3213 and not empty.complete
		and empty.remaining == 0 and empty.total == count + w.water.taken.size(),
		"耗尽不是通关，实售余额可回购五个滤芯原料和全种群")


func _second() -> bool:
	if not _clear_second():
		return false
	var income := sim.state.industry.coins
	if not _check(_make_filters(5) and _cultivate(BUTTERFLY) and sim.snapshot().ecology.stock.is_empty(),
			"制造五滤芯，十六处实际投种，留一只蝴蝶走自然繁殖"):
		return false
	for id in ZONES:
		if not _move(id) or not _install_command():
			return false
	var start := sim.state.tick
	var paid := income - sim.state.industry.coins
	var events := sim.advance_to(start + 2699)
	var near := _planet()
	if not _check(paid == 3201 and not near.complete and near.completed_tick == -1
			and near.regions.region_20.populations[BUTTERFLY] == 3 and not events.any(func(e): return e.type == &"planet_restored"),
			"滤芯与苗种支付准确，尚差一步不会提前达标"):
		return false
	events = sim.advance_to(start + 2700)
	var report := _planet()
	print("SEED END ", audit_seed, " income=", income, " paid=", paid, " left=", sim.state.industry.coins,
		" tick=", report.completed_tick, " percent=", report.display_basis_points)
	if not _check(report.complete and report.display_basis_points == 10000 and report.completed_tick == start + 2700
			and report.archive.regions.size() == 21 and events.filter(func(e): return e.type == &"planet_restored").size() == 1,
			"第二个真实种子二十一区达标，仅记录一次"):
		return false
	var replay := Simulation.new()
	if not replay.restore(JSON.parse_string(JSON.stringify(sim.snapshot()))).ok:
		return false
	sim = replay
	return _check(sim.state.world_seed == audit_seed and _planet().archive == report.archive and _move(1)
		and not sim.advance_to(sim.state.tick + 30).any(func(e): return e.type == &"planet_restored")
		and _command("harvest_fiber", _species("fiber_grass", 3)).ok and _command("refine_fiber", {"batches": 1}).ok
		and _planet().complete and _planet().archive == report.archive,
		"重开不重发，采收三留六制成树脂且保持达标")


func _init() -> void:
	if OS.get_cmdline_user_args().has("--audit-zero"):
		audit_seed = 0
	elif OS.get_cmdline_user_args().has("--audit-max"):
		audit_seed = ConfigLoader.MAX_WORLD_SEED
	_check(_second(), "第二世界无注资通关后可持续生产")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
