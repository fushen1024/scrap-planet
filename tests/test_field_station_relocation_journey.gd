extends "res://tests/test_relocation_journey.gd"

## AF。沿用正式选种档和摇杆旅程；建站、迁址、发车、入账均由游戏命令完成，不注入库存或许可。
func _station_quote(action: String) -> Dictionary:
	var best := {}
	var base: Vector2 = game.sim.state.facilities.values()[0].pos
	for y in range(-7, 8):
		for x in range(-7, 8):
			var p := base + Vector2(x, y)
			var q := game.sim.query({"kind": "field_station_quote", "request": {"action": action, "position": p}})
			if not q.is_empty() and (best.is_empty() or q.price < best.price):
				best = q
	return best


func _journey() -> void:
	_boot()
	_tap(game._slots.slot_rect(1))
	game._open_slots()
	var prior := SaveManager.path(SaveManager.SAVE)
	var digest := FileAccess.get_sha256(prior)
	_tap(game._slots.seed_rect(2))
	for digit in str(SEED_A):
		_tap(game._slots.digit_rect(int(digit)))
	_tap(game._slots.seed_confirm_rect())
	var sim := game.sim
	if not _check("空槽选种，初始余额为零", SaveManager.active_slot == 2 and not digest.is_empty()
			and sim.state.world_seed == SEED_A and sim.state.industry.coins == 0 and sim.state.materials.is_empty()):
		return
	if not _check("摇杆清理并拆解首区，未访二区仍不可快移", _clear_first()):
		return
	for id in ["metal", "plastic", "organic"]:
		var n := sim.state.material_count(id)
		if n > 0 and not _commit("trade", {"action": "sell", "id": id, "quantity": n}):
			_check("出售首区回收材料", false)
			return
	var budget := sim.state.industry.coins
	var build := _station_quote("build")
	if not _check("仅靠首区材料收入建站", budget > 0 and not build.is_empty() and _commit("field_station", build)
			and sim.state.industry.coins == budget - build.price):
		return
	var q := _station_quote("move")
	var station := sim.query({"kind": "field_station"})
	if not _check("合法空站迁址只支付新线全价", not q.is_empty() and q.price == q.cells and q.from == build.position
			and _commit("field_station", q) and sim.state.industry.coins == budget - build.price - q.price):
		return
	var moved := sim.query({"kind": "field_station"})
	print("AF 种子 ", SEED_A, " 卖料收入 ", budget, " 建站 ", build.position, " 花费 ", build.price,
		" 迁站 ", q.position, " 花费 ", q.price, " 余额 ", sim.state.industry.coins)
	if not _check("站号不变、新旧站口不同、专线指向主场", moved.toggle_quote.facility_id == station.toggle_quote.facility_id
			and moved.port == q.port and moved.port != build.port and moved.path == q.path
			and moved.path.back() == sim.state.facilities.values()[0].pos):
		return
	if not _check("从自然边界驶入二区并自主拾取", _cross(2, Vector2.RIGHT) and _pick_nearest()
			and sim.state.used_capacity() > 0):
		return
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	var saved := sim.snapshot()
	game.free()
	_boot()
	_tap(game._slots.slot_rect(2))
	sim = game.sim
	if not _check("重启后保留远区新址、原档和机舱", not SaveManager.recovered and sim.snapshot() == saved
			and FileAccess.get_sha256(prior) == digest):
		return
	if not _check("带货回到首区，从地面抵达新站口", _cross(1, Vector2.LEFT) and _walk(moved.port)):
		return
	var unload := sim.query({"kind": "field_station"})
	var quantity := sim.state.used_capacity()
	if not _check("新站口现场交货，不再收迁址款", unload.within_range and _commit("field_station", unload.unload_quote)
			and sim.state.cargo.is_empty() and sim.query({"kind": "field_station"}).used == quantity
			and sim.state.industry.coins == budget - build.price - q.price):
		return
	var delivered := {}
	var start_tick := sim.state.tick
	var first_tick := -1
	for step in range(moved.ticks * 2 + 3):
		var events := sim.advance_to(sim.state.tick + 1)
		for event in events:
			if event.type != &"field_station_delivery":
				continue
			if first_tick < 0:
				first_tick = event.tick
			for id in event.payload.items:
				delivered[id] = int(delivered.get(id, 0)) + int(event.payload.items[id]) * sim.state.unit_of(id)
		if step == moved.ticks:
			_check("首包在新线计算的抵达步交付", not delivered.is_empty()
				and first_tick == start_tick + 1 + moved.ticks)
	var count := 0
	for id in delivered:
		count += int(delivered[id])
	var final := sim.query({"kind": "field_station"})
	_check("新线全程货物守恒，原槽内容未变", count == quantity and final.count == 0 and final.used == 0
		and FileAccess.get_sha256(prior) == digest)
