extends SceneTree

## Synthetic persistence-envelope tests; no traversal or dispatch command is simulated here.
const Codec := preload("res://systems/progress/save_codec.gd")
const Upgrade := preload("res://systems/progress/depot_line_upgrade.gd")
const NOW := 1700000000
var passed := 0
var failed := 0


func _init() -> void:
	call_deferred("_run")


func ck(name: String, ok: bool) -> void:
	print("[PASS] " if ok else "[FAIL] ", name)
	passed += int(ok)
	failed += int(not ok)


func _new_g4() -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, 38157, ConfigLoader.CONTINUITY_GENERATOR_VERSION,
		ConfigLoader.COMPACT_WORLD_SIZE))
	return sim


func _connected(sim: Simulation) -> bool:
	var world := sim.state
	var depot := world.logistics
	world.add_materials({"metal": 30, "plastic": 30, "organic": 30})
	world.industry.coins = 1000
	var base: Vector2 = world.facilities.values()[0].pos
	for step in range(2, 9):
		for delta in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
			var where: Vector2 = base + delta * step
			if depot.preview(world, sim.map, where).is_empty():
				continue
			if depot.build(world, sim.map, where) != &"":
				return false
			var quote := depot.quote(world, sim.map, 0)
			return not quote.is_empty() and depot.connect_depot(world, sim.map, quote) == &""
	return false


func _disk(raw: Dictionary, schema: int, when: int = NOW) -> Dictionary:
	return raw.merged({"schema_version": schema, "last_wall_time": when, "saved_at": when}, true)


func _run() -> void:
	SaveManager.use_test_directory()
	var sim := _new_g4()
	var base := sim.snapshot()
	var old := Codec.decode(base)
	var older := Codec.decode(base.merged({"schema_version": 43}, true))
	ck("unchanged default 42, existing neutral 43 parses", base.schema_version == 42
		and old.get("storage_schema") == 42 and older.get("storage_schema") == 43)
	var accepted := _disk(base, 44)
	ck("neutral v44 round-trips full modern v44 without changing globe", Codec.valid_checkpoint(accepted)
		and not Codec.unknown_version(accepted) and Codec.decode(accepted).get("storage_schema") == 44
		and Codec.decode_session(accepted).get("storage_schema") == 44)
	var too_new := _disk(base, 45)
	ck("v45 future protects before clock validity and never decodes", Codec.unknown_version(too_new)
		and not Codec.valid_checkpoint(too_new) and Codec.decode(too_new).is_empty())
	for version in [42, 43, 44]:
		var spoof := _disk(base, version)
		spoof["extra"] = {"sweeper_transit": [{"id":"dev_0"}]}
		ck("misplaced transit cannot disappear on restore v%d" % version, Codec.decode(spoof).is_empty())
		for blob in [null, {}, [], [null]]:
			var malformed := _disk(base, version)
			malformed["sweeper_transit"] = blob
			ck("malformed root transit rejected v%d" % version, Codec.decode(malformed).is_empty())
	ck("legal ordinary depot fixture", _connected(sim))
	if not sim.state.logistics.depots.is_empty():
		var marked := sim.snapshot()
		marked.depots[0]["draining"] = true
		var v43 := Codec.decode(_disk(marked, 43))
		var v44 := Codec.decode(_disk(marked, 44))
		ck("v42 cannot acquire a saved stopped depot", Codec.decode(_disk(marked, 42)).is_empty())
		ck("v43 stopped depot remains exact", not v43.is_empty() and v43.world.logistics.snapshot()[0].get("draining") == true)
		ck("v44 retains v43 stopped depot", not v44.is_empty() and v44.world.logistics.snapshot()[0].get("draining") == true)
		var foreign := _disk(marked, 44); foreign.depots[0].draining = false
		ck("v44 does not permit explicit false depot marker", Codec.decode(foreign).is_empty())
		print("v44 synthetic envelope checks=%d failures=%d" % [passed, failed])
	quit(0 if failed == 0 else 1)
