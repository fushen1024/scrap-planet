extends SceneTree

## Synthetic funding, prior visit and standing position; the map, factory command,
## route, active-slot transaction, receipt and v44 reader are real.
const Codec := preload("res://systems/progress/save_codec.gd")
const SEED := 38157
const SIZE := Vector2i(512, 256)
const TARGET := 12
const FROM := Vector2(19.5, 63.5)
const TO := Vector2i(19, 2)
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


func _finish() -> void:
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))


func _run() -> void:
	var opened := SaveManager.start_slot(1, "new", SEED, 4, SIZE)
	if not _check("新建 v42 连续世界合成档", opened.ok):
		_finish()
		return
	var sim: Simulation = opened.simulation
	sim.state.robot.pos = sim.state.facilities.values()[0].pos
	sim.state.add_materials({"metal": 40, "plastic": 30})
	var craft := sim.submit({"type": &"craft_device", "payload": {}})
	if not _check("真实首次制造清扫机并授予里程碑", craft.ok
			and sim.snapshot().journal.entries.has("device_crafted") and sim.state.devices.has("dev_0")):
		_finish()
		return
	# Staged exploration only. The destination region contents remain untouched.
	var destination := WorldState.new()
	destination.setup(ConfigLoader.load_level_config(TARGET - 1, SEED, 4, SIZE))
	sim.state.visited[TARGET] = true
	sim._waypoints[TARGET] = true
	sim._regions[str(TARGET)] = destination.region_save()
	sim.state.devices.dev_0.pos = FROM
	if not _check("起始 v42 存档佐证第一台清扫机", SaveManager.save(sim)):
		_finish()
		return
	var point: Vector2i = sim.state.water.geo.absolute(TARGET, TO)
	var quote := sim.begin_sweeper_quote("dev_0", point)
	while quote.phase == &"pending":
		quote = sim.pump_sweeper_quote()
		await process_frame
	if not _check("以实地形得到连续四格的跨区路线", quote.phase == &"ready" and quote.route.size() == 4):
		_finish()
		return
	var dispatch := SaveManager.commit_sweeper_dispatch(sim, quote.payload)
	if not _check("只有首台机器也能通过 v44 存档事务出发", dispatch.ok and sim.storage_schema() == 44
			and sim.state.devices.is_empty() and sim._sweeper_transit.contains("dev_0")):
		_finish()
		return
	var disk := SaveManager._read(1, SaveManager.SAVE)
	var restored := Simulation.new()
	_check("v44 读回同机同造机章且仍只有在途所有权", SaveManager.load_into(restored)
		and restored.storage_schema() == 44 and restored.state.devices.is_empty()
		and restored._sweeper_transit.contains("dev_0") and restored.snapshot().journal == sim.snapshot().journal)
	var no_device := disk.duplicate(true)
	no_device.erase("sweeper_transit")
	_check("无实体不能冒领造机章", Codec.inspect_storage(no_device).is_empty())
	var false_trip := disk.duplicate(true)
	false_trip.sweeper_transit[0].target_x += 1.0
	_check("格式完整但终点不符的在途机不能冒领造机章", Codec.inspect_storage(false_trip).is_empty())
	_finish()
