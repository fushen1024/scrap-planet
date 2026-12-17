extends SceneTree

## 本地桌面试玩夹具，只写入隔离测试目录与 dist/w-demo，永远不读写玩家槽位。
const Sites := preload("res://core/refinery_sites.gd")
const KIT := "factory_kit/0"
const DIR := "res://dist/w-demo"


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	var now := int(Time.get_unix_time_from_system())
	if not SaveManager.set_test_time(now) or not _example(1) or not _example(2):
		quit(1)
		return
	for slot in [1, 2]:
		var loaded := SaveManager.start_slot(slot, "continue")
		if not loaded.ok:
			quit(1)
			return
		var sim: Simulation = loaded.simulation
		var row := sim.query({"kind": "auxiliary"})
		print("DEMO ", slot, " price=", row.link.price, " pos=", row.position,
			" cargo=", sim.state.cargo, " output=", row.output, " connected=", row.link.connected)
		if not row.installed or row.link.connected != (slot == 2) or row.link.enabled \
				or row.used != 24 or sim.state.used_capacity() != 12 or row.link.quote.is_empty():
			quit(1)
			return
	quit(0)


func _command(sim: Simulation, order: Dictionary) -> bool:
	return not order.is_empty() and sim.submit({"type": "auxiliary", "payload": order}).ok


func _example(slot: int) -> bool:
	var opened := SaveManager.start_slot(slot, "new", 38157)
	if not opened.ok:
		push_error("辅助台试玩示例生成失败 · 开档")
		return false
	var sim: Simulation = opened.simulation
	var w := sim.state
	w.industry.discovered["factory_kit"] = true
	w.industry.products[KIT] = 1
	w.industry.coins = 48
	w.robot.pos = Vector2(7.5, 29.5)
	var position := Vector2.INF
	for y in [28, 29, 30, 31, 32, 27, 33, 26]:
		var tile := Vector2(12.5, y + 0.5)
		if Sites.validate_auxiliary(w, sim.map, tile):
			position = tile
			break
	if not position.is_finite():
		push_error("辅助台试玩示例生成失败 · 选址")
		return false
	var q := sim.query({"kind": "auxiliary_quote", "request": {"action": "build", "position": position, "kit": KIT}})
	if not _command(sim, q):
		push_error("辅助台试玩示例生成失败 · 建台")
		return false
	w.robot.pos = Sites.port(position)
	w.add_cargo("tangled_net", 12)
	if not _command(sim, sim.query({"kind": "auxiliary"}).unload_quote):
		push_error("辅助台试玩示例生成失败 · 交料")
		return false
	sim.advance_to(120)
	if sim.query({"kind": "auxiliary"}).used != 24:
		push_error("辅助台试玩示例生成失败 · 加工")
		return false
	if slot == 2:
		for action in ["connect", "pause"]:
			var quote: Dictionary = sim.query({"kind": "auxiliary"}).link.quote
			if quote.get("action") != action or not _command(sim, quote):
				push_error("辅助台试玩示例生成失败 · 接线")
				return false
	w.robot.pos = w.facilities.values()[0].pos + Vector2.DOWN
	w.add_cargo("tangled_net", 12)
	if not SaveManager.save(sim):
		push_error("辅助台试玩示例生成失败 · 存档")
		return false
	var folder := DIR if slot == 1 else DIR.path_join("slot_2")
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		push_error("辅助台试玩示例生成失败 · 示例目录")
		return false
	return DirAccess.copy_absolute(SaveManager.path(SaveManager.SAVE), folder.path_join(SaveManager.SAVE)) == OK
