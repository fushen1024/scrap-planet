extends SceneTree

## 五站示例。预置许可、资金与铁罐。二区起停发，等待玩家亲自远程恢复。
const Sites := preload("res://core/refinery_sites.gd")
const HistoryFixture := preload("res://tests/test_planet_integration.gd")


## 示例先由历史 codec 生成，再写入全空隔离槽。不能在已落盘的正常 v42 局里改历史资格。
static func open_example() -> Dictionary:
	if not SaveManager.is_test_directory() or SaveManager.has_save():
		return {}
	var source := Simulation.new()
	source.setup(ConfigLoader.load_level_config(0, 38157))
	if not HistoryFixture.legacy_fixture_access(source, 5) or not SaveManager.save(source):
		return {}
	return SaveManager.start_slot(1, "continue")


static func prepare_example(sim: Simulation) -> bool:
	if not SaveManager.is_test_directory() or not SaveManager.owns_active_session(sim):
		return false
	sim.state.industry.coins = 600
	for level in range(1, 6):
		if level > 1 and not sim.load_level(ConfigLoader.load_level_config(level - 1, 38157)).ok:
			return false
		var w := sim.state
		var plan := _plan(sim)
		if plan.is_empty() or not sim.submit({"type":"field_station", "payload":plan}).ok:
			return false
		w.robot.pos = plan.port
		w.add_cargo("crushed_can", 12)
		if not sim.submit({"type":"field_station", "payload":sim.query({"kind":"field_station"}).unload_quote}).ok:
			return false
		if level > 1 and not sim.submit({"type":"field_station", "payload":sim.query({"kind":"field_station"}).toggle_quote}).ok:
			return false
	if not sim.load_level(ConfigLoader.load_level_config(0, 38157)).ok:
		return false
	sim.state.robot.pos = sim._first_facility().pos
	sim.advance_to(1)
	return SaveManager.save(sim)


static func _plan(sim: Simulation) -> Dictionary:
	for y in range(6, 60):
		for x in range(4, 60):
			var spot := Vector2(x + 0.5, y + 0.5)
			if Sites.validate_field(sim.state, sim.map, spot):
				return sim.query({"kind": "field_station_quote", "request": {"action": "build", "position": spot}})
	return {}


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory() or not SaveManager.set_test_time(int(Time.get_unix_time_from_system())):
		quit(1)
		return
	var opened := open_example()
	if not opened.get("ok", false) or not prepare_example(opened.simulation):
		quit(1)
		return
	var saved := Simulation.new()
	if not SaveManager.load_into(saved):
		quit(1)
		return
	var rows: Array = saved.query({"kind":"industry", "station_network":true}).station_network
	if rows.size() != 5 or rows[1].enabled or rows[1].used != 12:
		quit(1)
		return
	print("DEMO 5 stations, region 02 ready")
	quit(DirAccess.copy_absolute(SaveManager.path(SaveManager.SAVE), "res://dist/aa-demo.json"))
