extends SceneTree

## Y · 38157 号种子，独立存档预置星币与普通废品，按当前实际地形报价建站。
const DEST := "res://dist/y-demo"
const COINS := 80
const GOODS := 12


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory() or not SaveManager.set_test_time(int(Time.get_unix_time_from_system())):
		quit(1)
		return
	for slot in [1, 2]:
		if not _example(slot):
			push_error("集运站试玩档 %d 生成或重开核验失败" % slot)
			quit(1)
			return
	quit(0)


func _offer(sim: Simulation) -> Dictionary:
	for x in [12, 13, 14, 4]:
		for y in [28, 29, 30, 31, 32, 27]:
			var point := Vector2(x + 0.5, y + 0.5)
			var quote := sim.query({"kind": "field_station_quote", "request": {"action": "build", "position": point}})
			if not quote.is_empty() and quote.price <= COINS:
				return quote
	return {}


func _example(slot: int) -> bool:
	var opened := SaveManager.start_slot(slot, "new", 38157)
	if not opened.ok:
		return false
	var sim: Simulation = opened.simulation
	sim.state.industry.coins = COINS
	sim.state.robot.pos = Vector2(7.5, 29.5)
	sim.state.add_cargo("crushed_can", GOODS)
	var offer := _offer(sim)
	if offer.is_empty():
		return false
	var expected := COINS
	if slot == 2:
		if not sim.submit({"type": "field_station", "payload": offer}).ok:
			return false
		sim.state.robot.pos = offer.position + Vector2.DOWN
		expected -= int(offer.price)
	if not SaveManager.save(sim):
		return false
	var check := SaveManager.start_slot(slot, "continue")
	if not check.ok:
		return false
	var saved: Simulation = check.simulation
	var row := saved.query({"kind": "field_station"})
	if row.installed != (slot == 2) or row.coins != expected or saved.state.used_capacity() != GOODS:
		return false
	if slot == 2 and (not row.enabled or not row.within_range or row.unload_quote.is_empty() or row.position != offer.position):
		return false
	if slot == 1:
		var fresh := _offer(saved)
		if fresh.is_empty() or fresh.position != offer.position or fresh.path != offer.path or fresh.price != offer.price:
			return false
	var folder := DEST if slot == 1 else DEST.path_join("slot_2")
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		return false
	print("DEMO ", slot, " coins=", row.coins, " spot=", offer.position, " cargo=", saved.state.cargo, " installed=", row.installed)
	return DirAccess.copy_absolute(SaveManager.path(SaveManager.SAVE), folder.path_join(SaveManager.SAVE)) == OK
