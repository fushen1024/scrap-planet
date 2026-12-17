extends "res://tests/test_kelp_farm_journey.gd"


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	var sim := _commission()
	if not sim or failed or not _send(sim, "set_power", {"source_id": "starter", "enabled": true}):
		quit(1)
		return
	sim.state.materials[KELP] = 9
	SaveManager.set_test_time(int(Time.get_unix_time_from_system()))
	var reopened := Simulation.new()
	if not SaveManager.save(sim) or not SaveManager.load_into(reopened) or _farm(reopened).stored != 9 \
			or _farm(reopened).sale.enabled or _farm(reopened).enabled:
		quit(1)
		return
	quit(DirAccess.copy_absolute(ProjectSettings.globalize_path(SaveManager.path(SaveManager.SAVE)),
		ProjectSettings.globalize_path("res://dist/ab-demo.json")))
