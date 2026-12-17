extends SceneTree

## 预置一个已划区、暂时待命的清扫机，让玩家亲手启动第一趟。
func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory() or not SaveManager.set_test_time(int(Time.get_unix_time_from_system())):
		quit(1)
		return
	quit(0 if _prepare() else 1)


func _prepare() -> bool:
	var opened := SaveManager.start_slot(1, "new", 38157)
	if not opened.ok:
		return false
	var sim: Simulation = opened.simulation
	var w := sim.state
	w.industry.coins = 80
	w.robot.pos = w.facilities.values()[0].pos
	var q := sim.query({"kind": "field_station_quote", "request": {"action": "build", "position": Vector2(12.5, 31.5)}})
	if q.is_empty() or not sim.submit({"type": "field_station", "payload": q}).ok:
		return false
	w.add_materials(sim.current_craft_cost(Simulation.RECIPE_SWEEPER))
	if not sim.submit({"type": "craft_device", "payload": {"position": q.port}}).ok:
		return false
	var id: String = w.devices.keys()[0]
	for action in ["zone", "station", "pause"]:
		var payload := {"id": id, "action": action}
		if action == "zone":
			payload["position"] = q.port
		if not sim.submit({"type": "device", "payload": payload}).ok:
			return false
	w.robot.pos = Vector2(7.5, 29.5)
	if not SaveManager.save(sim):
		return false
	var restored := SaveManager.start_slot(1, "continue")
	if not restored.ok:
		return false
	var play: Simulation = restored.simulation
	if not play.submit({"type": "device", "payload": {"id": id, "action": "pause"}}).ok:
		return false
	var count := 0
	for e in play.advance_to(2400):
		if e.type == &"field_station_delivery" or e.type == &"device_deposit":
			print(e.tick, " ", e.type, " ", e.payload)
		if e.type == &"field_station_delivery":
			count += 1
	if count == 0:
		return false
	return DirAccess.copy_absolute(SaveManager.path(SaveManager.SAVE), "res://dist/z-demo.json") == OK
