extends SceneTree

## Only synthetic storage envelopes. The files and Windows locks are real; no simulated dispatch or manually fabricated journal.
const Upgrade := preload("res://systems/progress/depot_line_upgrade.gd")
const START := 1700000000
const SEED := 38157
var passed := 0
var failed := 0


func _init() -> void:
	call_deferred("_run")


func ck(name: String, ok: bool) -> bool:
	print("[PASS] " if ok else "[FAIL] ", name)
	passed += int(ok)
	failed += int(not ok)
	return ok


func sha(name: String) -> String:
	var path := SaveManager._file(1, name)
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "-"


func _case(source_schema: int, locked: bool) -> void:
	SaveManager.use_test_directory()
	var label := "v%d→44/%s: " % [source_schema, "real-main-lock" if locked else "control"]
	var opened := SaveManager.start_slot(1, "new", SEED, ConfigLoader.CONTINUITY_GENERATOR_VERSION, ConfigLoader.COMPACT_WORLD_SIZE)
	if not ck(label + "synthetic g4 v42 slot created", SaveManager.is_test_directory() and opened.ok):
		print("fixture rejection: ", opened.get("error", "unknown"))
		return
	var ticket := SaveManager.prepare_continuity_restart(1)
	if not ck(label + "explicit same-gen restart offers archive", ticket.ok):
		return
	opened = SaveManager.start_slot(1, "replace", SEED, ConfigLoader.CONTINUITY_GENERATOR_VERSION,
		ConfigLoader.COMPACT_WORLD_SIZE, ticket.source)
	if not ck(label + "authentic archive retained", opened.ok and sha(SaveManager.PREVIOUS) != "-"):
		return
	var sim: Simulation = opened.simulation
	sim.state.add_materials({"metal": 2})
	if not ck(label + "saved valid preimage", SaveManager.set_test_time(START + 1) and SaveManager.save(sim)):
		return
	if source_schema == 43:
		if not ck(label + "accepted v43 backup-first fixture", _upgrade_bytes(sim, 43) == &"committed"):
			return
		opened = SaveManager.start_slot(1, "continue")
		if not ck(label + "fixture is cold restored v43", opened.ok and opened.simulation.storage_schema() == 43):
			return
		sim = opened.simulation
	var prior := sha(SaveManager.SAVE)
	var archive := sha(SaveManager.PREVIOUS)
	var old_floor := sha("v43_committed.json")
	var previous_copy := SaveManager.directory.path_join("pre_migration").path_join(prior + ".json")
	var held: FileAccess = FileAccess.open(SaveManager.path(SaveManager.SAVE), FileAccess.READ) if locked else null
	if not ck(label + "real lock installed if selected", not locked or held != null):
		return
	var result := _upgrade_bytes(sim, 44)
	if locked:
		ck(label + "new-format backup is physically present while locked 42/43 main remains", result == &"pending_finalize"
			and SaveManager._read(1, SaveManager.SAVE).get("schema_version") == source_schema
			and SaveManager._read(1, SaveManager.BACKUP).get("schema_version") == 44
			and FileAccess.get_sha256(previous_copy) == prior and sha(SaveManager.PREVIOUS) == archive)
		ck(label + "no fallback/normal save/replace while pending", SaveManager.slots()[0].status == "upgrade_pending"
			and not SaveManager.load_into(Simulation.new()) and not SaveManager.save(sim)
			and not SaveManager.start_slot(1, "replace").ok)
		held.close()
	else:
		ck(label + "both v44 copies are committed", result == &"committed")
	var resumed := SaveManager.start_slot(1, "continue")
	ck(label + "explicit continue proves finalized v44 pair and unchanged old floor/archive", resumed.ok
		and resumed.simulation.storage_schema() == 44
		and SaveManager._read(1, SaveManager.SAVE).get("schema_version") == 44
		and SaveManager._read(1, SaveManager.BACKUP).get("schema_version") == 44
		and sha(SaveManager.PREVIOUS) == archive and sha("v43_committed.json") == old_floor
		and FileAccess.get_sha256(previous_copy) == prior)
	if not resumed.ok or resumed.simulation.storage_schema() != 44:
		return
	var live: Simulation = resumed.simulation
	live.state.add_materials({"metal": 1})
	ck(label + "ordinary v44 save preserves exact preimage independently of rotating backup", SaveManager.set_test_time(START+3)
		and SaveManager.save(live) and FileAccess.get_sha256(previous_copy) == prior
		and SaveManager._read(1, SaveManager.BACKUP).get("schema_version") == 44)
	var real_main := SaveManager.path(SaveManager.SAVE)
	var parked := SaveManager.directory.path_join("synthetic-test-saved-primary.json")
	ck(label + "backup-only still opens v44, no automatic older fallback", DirAccess.rename_absolute(real_main, parked) == OK
		and SaveManager.slots()[0].status == "backup" and SaveManager.load_into(Simulation.new())
		and SaveManager.recovered)
	ck(label + "restore original primary after backup-only probe", DirAccess.rename_absolute(parked, real_main) == OK)


func _upgrade_bytes(sim: Simulation, version: int) -> StringName:
	var roles := {SaveManager.SAVE: sha(SaveManager.SAVE), SaveManager.BACKUP: sha(SaveManager.BACKUP),
		SaveManager.PREVIOUS: sha(SaveManager.PREVIOUS)}
	if not SaveManager._preserve_original(1, SaveManager.SAVE, roles[SaveManager.SAVE]):
		return &"fixture_failed"
	var raw := sim.snapshot().merged({"schema_version": version, "saved_at": START + 2,
		"last_wall_time": START + 2}, true)
	return Upgrade.begin(SaveManager.directory, 1, roles, JSON.stringify(raw, "", true, true))


func _run() -> void:
	for version in [42, 43]:
		_case(version, false)
		if OS.get_name() == "Windows":
			_case(version, true)
	print("v44 physical journal checks=%d failures=%d" % [passed, failed])
	quit(0 if failed == 0 else 1)
