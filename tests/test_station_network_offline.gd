extends "res://tests/test_station_network.gd"

## 已发车后暂停偶数区，跨区对照 60 秒离线与在线结算。
func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	var sim := _new_network_world()
	if sim == null:
		printerr("隔离 v41 站网档未能恢复")
		quit(2)
		return
	sim.state.industry.coins = 10000
	for level in range(1, 21):
		if not _fill_region(sim, level):
			quit(2)
			return
	var dispatch_tick := sim.state.tick + 1
	sim.advance_to(dispatch_tick)
	for row in _rows(sim):
		if row.id % 2 == 0 and not _control(sim, row.toggle).ok:
			quit(3)
			return
	if not SaveManager.save(sim):
		quit(4)
		return
	var job := Settlement.new()
	var result := job.begin(1, START + 60)
	for _frame in 2000:
		if result.phase != &"running":
			break
		result = job.pump()
	print("OFFLINE ", result.phase, " ", result.get("code"))
	if result.phase != &"done":
		quit(5)
		return
	var target := dispatch_tick + 60 * Simulation.STEPS_PER_SECOND
	sim.advance_to(target)
	var after: Dictionary = result.simulation.snapshot()
	var expected := sim.snapshot()
	for key in ["tick", "field_stations", "devices", "regions", "facilities", "materials"]:
		_check("线上与离线一致 " + key, after[key] == expected[key])
	var second := _cold(60)
	_check("同刻重开不重复入账", second.phase == &"done" and second.report.is_empty() and second.simulation.state.tick == target)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == 7 else 6)
