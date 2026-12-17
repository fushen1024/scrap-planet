extends SceneTree

## Real craft, native cleanup, transfer, persistence and player crossings.
## Staging: synthetic materials and player placed at the station, then beside the seam.
const SEED := 38157
const SIZE := Vector2i(512, 256)
const ID := "dev_0"
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> bool:
	print("  [PASS] " if ok else "  [FAIL] ", label)
	passed += int(ok)
	failed += int(not ok)
	return ok


func _craft(sim: Simulation) -> bool:
	sim.state.robot.pos = sim.state.facilities.values()[0].pos
	sim.state.add_materials({"metal": 6, "plastic": 4})
	return sim.submit({"type": &"craft_device", "payload": {}}).ok and sim.state.devices.keys() == [ID]


func _cross(sim: Simulation, direction: Vector2, to: int) -> bool:
	if not sim.submit({"type": &"set_move_input", "payload": {"direction": direction}}).ok:
		return false
	var crossings := 0
	for event in sim.advance_to(sim.state.tick + 7):
		if event.type == &"road_crossed" and event.payload.level_id == to:
			crossings += 1
	sim.reset_move_input()
	return crossings == 1 and sim.state.level_id == to


func _run() -> void:
	for version in [1, 2, 3]:
		var old := Simulation.new()
		old.setup(ConfigLoader.load_level_config(0, 2024 if version == 1 else SEED, version,
			SIZE if version == 3 else Vector2i.ZERO))
		_check("original g%d manufacturing still follows" % version, _craft(old)
			and old.state.generator_version == version and not old.state.devices[ID].stationed)
	_current()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))


func _current() -> void:
	var opened := SaveManager.start_slot(1, "new", SEED, 4, SIZE)
	if not _check("isolated g4 slot", opened.ok):
		return
	var sim: Simulation = opened.simulation
	if not _check("newly crafted g4 unit works from this region unless explicitly told to follow",
			_craft(sim) and sim.state.devices[ID].stationed and not sim.state.devices[ID].paused
			and sim.state.devices[ID].zones.is_empty()):
		return
	var facility: Dictionary = sim.state.facilities.values()[0]
	var collected := 0
	for i in 600:
		for event in sim.advance_to(sim.state.tick + 60):
			if event.type == &"device_collected":
				collected += 1
		if facility.blocked and not sim.submit({"type": &"collect_output", "payload": {"facility_id": facility.id}}).ok:
			break
		if sim.query({"kind": &"status"}).sweeper_area_cleared:
			break
	if not _check("collected %d items and returned empty, awaiting assignment" % collected,
			collected > 0 and sim.state.wastes.is_empty() and sim.state.devices[ID].cargo.is_empty()
			and sim.query({"kind": &"status"}).sweeper_area_cleared):
		return
	var docked: Vector2 = sim.state.devices[ID].pos
	sim.state.robot.pos = Vector2(19.5, 63.5)
	for cycle in range(2):
		if not _check("player drives 1 to 12, round %d" % (cycle + 1), _cross(sim, Vector2.DOWN, 12)):
			return
		var other := sim.snapshot()
		_check("no transfer or copy in the next region", sim.state.devices.is_empty()
			and other.regions["1"].residents.size() == 1 and other.regions["1"].residents[0].id == ID
			and sim._sweeper_transit.count() == 0)
		if not _check("player drives back to 1 to find the single idle unit",
				_cross(sim, Vector2.UP, 1) and sim.state.devices.keys() == [ID]
				and sim.state.devices[ID].pos == docked and sim.state.devices[ID].stationed
				and sim.query({"kind": &"status"}).sweeper_area_cleared):
			return
	if not _check("explicit follow action remains available", sim.submit({"type": &"device",
			"payload": {"action": "station", "id": ID}}).ok and not sim.state.devices[ID].stationed
			and SaveManager.save(sim) and sim.storage_schema() == 42):
		return
	var again := SaveManager.start_slot(1, "continue")
	if not _check("old stored g4 follow flag is not revised on load",
			again.ok and not again.simulation.state.devices[ID].stationed):
		return
	sim = again.simulation
	_check("explicitly following unit crosses with the player, leaving no resident copy",
		_cross(sim, Vector2.DOWN, 12) and sim.state.devices.keys() == [ID]
		and sim.snapshot().regions["1"].get("residents", []).is_empty())
