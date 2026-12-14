extends SceneTree

## 仅生成独立体验档。场景来自已复育的西岸测试快照，进货、装机和配额走游戏命令。
const SOURCE := "res://tests/fixtures/kelp_fuel_v27.json"
const DEST := "res://dist/x-demo"
const ROTOR := "precision_rotor/4"


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory() or not SaveManager.set_test_time(int(Time.get_unix_time_from_system())):
		quit(1)
		return
	for slot in [1, 2]:
		if not _example(slot):
			push_error("生成采藻示例失败，槽位 %d" % slot)
			quit(1)
			return
	quit(0)


func _send(sim: Simulation, action: String, q: Dictionary) -> bool:
	return sim.submit({"type": action, "payload": q}).ok


func _example(slot: int) -> bool:
	var path := SaveManager._file(slot, SaveManager.SAVE)
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK or DirAccess.copy_absolute(SOURCE, path) != OK:
		return false
	var opened := SaveManager.start_slot(slot, "continue")
	if not opened.ok:
		return false
	var sim: Simulation = opened.simulation
	var w := sim.state
	w.industry.coins = 60
	w.industry.discovered["precision_rotor"] = true
	w.industry.products[ROTOR] = 1
	if not _send(sim, "blueprint", {"action": "stop"}) or not _send(sim, "set_power", {"source_id": "starter", "enabled": true}):
		return false
	if slot == 1:
		w.industry.products["precision_rotor/0"] = 1
		w.industry.products["precision_rotor/2"] = 1
	else:
		if not _send(sim, "merchant_buy", sim.query({"kind": "kelp_farm"}).blueprint.quote):
			return false
		if not _send(sim, "install_kelp_farm", sim.query({"kind": "kelp_farm"}).quotes[ROTOR]):
			return false
		if not _send(sim, "set_kelp_farm", {"world_seed": w.world_seed, "level_id": 1, "enabled": false, "keep": 7, "quota": 3}):
			return false
	if not SaveManager.save(sim):
		return false
	var check := SaveManager.start_slot(slot, "continue")
	if not check.ok:
		return false
	var row: Dictionary = check.simulation.query({"kind": "kelp_farm"})
	if row.installed != (slot == 2) or row.enabled or row.population != 8 or row.blueprint.owned != row.installed:
		return false
	var folder := DEST if slot == 1 else DEST.path_join("slot_2")
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		return false
	print("DEMO ", slot, " coins=", w.industry.coins, " installed=", row.installed, " keep=", row.keep, " quota=", row.quota)
	return DirAccess.copy_absolute(path, folder.path_join(SaveManager.SAVE)) == OK
