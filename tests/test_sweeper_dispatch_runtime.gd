extends SceneTree

const TRANSIT := "res://systems/world/sweeper_dispatch.gd"
const SIZE := Vector2i(16, 8)
const ID := "dev_7"
const RATE := 2.6 / 30.0
var passed := 0
var failed := 0
var adopted: Array = []
var ready := false


func _check(note: String, condition: bool) -> void:
	if condition:
		passed += 1
		print("PASS ", note)
	else:
		failed += 1
		printerr("FAIL ", note)


func _adopt(row: Dictionary) -> bool:
	if not ready:
		return false
	adopted.append(row)
	return true


func _init() -> void:
	_check("independent sweeper transit runtime is available", ResourceLoader.exists(TRANSIT))
	if failed != 0:
		quit(1)
		return
	var script := load(TRANSIT) as GDScript
	_check("module parses", script != null and script.can_instantiate())
	if failed != 0:
		quit(1)
		return
	var flight = script.new()
	var origin := {"id": ID, "grade": 0, "capacity": 4, "cargo": {}, "cargo_used": 0,
		"paused": false, "zones": {"1": {"x": 3.0, "y": 3.0}}}
	var trip := {"from_id": 1, "to_id": 2, "from_local": Vector2(2.5, 4.5),
		"to_local": Vector2(5.5, 4.5), "cells": PackedVector2Array([Vector2(15, 4),
			Vector2(0, 4), Vector2(1, 4)])}
	flight.bind_tick(99)
	_check("takes ownership exactly once and names destination keep", flight.add(origin, trip, SIZE)
		and not flight.add(origin, trip, SIZE) and flight.contains(ID) and flight.needed() == ["2"])
	origin.zones["1"].x = 30.0
	_check("source aliases do not modify recorded state", flight.snapshot()[0].zones["1"].x == 3.0)
	var position: Vector2 = flight.marker(ID, SIZE).world_position
	_check("launch marker is not teleported", position.is_equal_approx(Vector2(15.5, 4.5)))
	var events: Array = flight.step(100, SIZE, _adopt)
	position = flight.marker(ID, SIZE).world_position
	_check("one real grade-limited tick", events.is_empty() and is_equal_approx(position.x, 15.5 + RATE))
	flight.step(100, SIZE, _adopt)
	_check("duplicate automation tick does not move again", flight.marker(ID, SIZE).world_position == position)
	for tick in range(101, 107):
		flight.step(tick, SIZE, _adopt)
	_check("real horizontal meridian cross; latitude unchanged", flight.marker(ID, SIZE).world_position.x < 1.0
		and is_equal_approx(flight.marker(ID, SIZE).world_position.y, 4.5))
	var rows: Array = JSON.parse_string(JSON.stringify(flight.snapshot(), "", true, true))
	var restored = script.new()
	_check("JSON rows normalize to the same transit after cold reconstruction", restored.restore_rows(rows, SIZE, 106)
		and restored.snapshot() == flight.snapshot())
	var bad := rows.duplicate(true)
	bad[0].cells = [79, 64, 79]
	_check("reject loop/repeated canonical cells atomically", not restored.restore_rows(bad, SIZE, 106)
		and restored.snapshot() == flight.snapshot())
	bad = rows.duplicate(true)
	bad[0].cells = [79, 65]
	_check("reject non-cardinal jumps", not restored.restore_rows(bad, SIZE, 106))
	bad = rows.duplicate(true)
	bad[0].cargo = {"metal_scrap": 1}
	_check("reject impossible cargo in empty-only dispatch", not restored.restore_rows(bad, SIZE, 106))
	bad = rows.duplicate(true)
	bad[0].blocked = true
	_check("cannot block before arrival", not restored.restore_rows(bad, SIZE, 106))
	for tick in range(107, 125):
		flight.step(tick, SIZE, _adopt)
		restored.step(tick, SIZE, _adopt)
	_check("arrival cannot lose a device when destination is unavailable", flight.contains(ID)
		and flight.marker(ID, SIZE).blocked and flight.snapshot() == restored.snapshot()
		and adopted.is_empty())
	ready = true
	events = flight.step(125, SIZE, _adopt)
	_check("next tick adopts once at exact selected place", events.size() == 1 and adopted.size() == 1
		and adopted[0].target_x == 5.5 and not flight.contains(ID) and flight.needed().is_empty())
	_check("arrival and receipt do not repeat", flight.step(125, SIZE, _adopt).is_empty()
		and flight.step(126, SIZE, _adopt).is_empty() and adopted.size() == 1)
	_remote_handoff()
	print("sweeper runtime: %d passed, %d failed" % [passed, failed])
	quit(0 if failed == 0 else 1)

## 合成远端已经因网络打开，但还没有本地机队或工作器。
func _remote_handoff() -> void:
	var sim_script := load("res://core/simulation.gd") as GDScript
	var sim = sim_script.new()
	var cfg := ConfigLoader.load_level_config(0, 38157, 4, Vector2i(512, 256))
	sim.setup(cfg)
	var other := WorldState.new()
	var destination := ConfigLoader.load_level_config(1, 38157, 4, Vector2i(512, 256))
	other.setup(destination)
	sim.state.visited[2] = true
	sim._regions["2"] = other.region_save()
	_check("synthetic previously awakened destination has no worker", sim._remote.ensure("2", sim._regions)
		and sim._remote.running.has("2") and not sim._remote._workers.has("2"))
	_check("coordinator has an explicit arrival handoff", sim.has_method("_adopt_sweeper"))
	if not sim.has_method("_adopt_sweeper"):
		return
	var goal: Vector2 = other.facilities.values()[0].pos
	var row := {"id": ID, "source": 1, "target": 2, "grade": 0, "capacity": 4, "paused": true,
		"zones": {"1": {"x": 3.0, "y": 3.0}}, "target_x": goal.x, "target_y": goal.y}
	var invalid := row.merged({"target_x": 128.0}, true)
	_check("bad native target cannot create a resident or worker", not sim._adopt_sweeper(invalid)
		and sim._remote.running["2"].devices.is_empty() and not sim._remote._workers.has("2"))
	_check("handoff creates the previously missing worker, not a duplicate active device", sim._adopt_sweeper(row)
		and sim._remote._workers.has("2") and not sim.state.devices.has(ID) and sim._parked.has(ID))
	if not sim._remote.running["2"].devices.has(ID):
		return
	var adopted_device: Dictionary = sim._remote.running["2"].devices[ID]
	_check("adopt uses exact destination coordinates, same ID and preserved paused state", adopted_device.pos == goal
		and adopted_device.stationed and adopted_device.paused and adopted_device.cargo.is_empty()
		and adopted_device.zones["2"] == {"x": goal.x, "y": goal.y} and adopted_device.zones["1"] == row.zones["1"])
	_check("remote snapshot has only one native resident and repeated handoff is denied", not sim._adopt_sweeper(row)
		and sim.snapshot().regions["2"].residents.size() == 1 and sim.snapshot().devices.is_empty())
