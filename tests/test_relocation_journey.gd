extends "res://tests/test_seed_journey.gd"

## 从主场景新档出发，不注资、不清空地图、不跳区。复用选种旅程的摇杆与过界手势。
func _commit(kind: String, payload: Dictionary) -> bool:
	var result := game.sim.submit({"type": kind, "payload": payload})
	if not result.ok:
		print("提交失败 ", kind, " ", result.code)
		return false
	game._dispatch_events(result.events)
	return true


func _offer(target: String, origin: Vector2) -> Dictionary:
	for r in range(3, 8):
		for direction in [Vector2.UP, Vector2.DOWN, Vector2.RIGHT, Vector2.LEFT]:
			var pos: Vector2 = origin + direction * r
			var quote := game.sim.query({"kind": "relocation", "target": target, "index": 0, "position": pos})
			if quote.get("position") == pos:
				return quote
	return {}


func _journey() -> void:
	_boot()
	_tap(game._slots.slot_rect(1))
	game._open_slots()
	var original := SaveManager.path(SaveManager.SAVE)
	var digest := FileAccess.get_sha256(original)
	_tap(game._slots.seed_rect(2))
	for digit in str(SEED_A):
		_tap(game._slots.digit_rect(int(digit)))
	_tap(game._slots.seed_confirm_rect())
	var sim := game.sim
	if not _check("独立选种档，无注资开局", SaveManager.active_slot == 2 and not digest.is_empty()
			and sim.state.world_seed == SEED_A and sim.state.industry.coins == 0):
		return
	var facility: Dictionary = sim.state.facilities.values()[0]
	var old: Vector2 = facility.pos
	var offer := _offer("facility", old)
	if not _check("首区未接线即可免费迁场", not offer.is_empty() and offer.price == 0
			and _commit("move_facility", offer) and facility.pos == offer.position):
		return
	var site: Vector2 = offer.position
	if not _check("摇杆拾取后回到旧场址", _pick_nearest() and _walk(old) and not sim.state.cargo.is_empty()):
		return
	var held := sim.state.cargo.duplicate()
	var unload := sim.submit({"type": "unload_cargo", "payload": {"facility_id": facility.id}})
	if not _check("旧址已不能卸货且货物不变", not unload.ok and unload.code == &"out_of_range" and sim.state.cargo == held):
		return
	var nav: Array = sim.query({"kind": "directions", "id": 1}).get("path", [])
	if not _check("本区导航抵达新址", not nav.is_empty() and nav.back() == site and _follow(nav)):
		return
	game._on_unload_requested()
	if not _check("新址现场交料，清场不授予未访邻岸快移", not facility.input.is_empty() and _clear_first()):
		return
	# 只用清理首区的收益，先建一座仓，再卖料接线并迁移。
	if not _check("在腾出的旧场址建仓", _commit("depot", {"position": old})):
		return
	var quote := sim.query({"kind": "route", "index": 0})
	var sale := {"action": "sell", "id": "metal", "quantity": 6}
	if not _check("真实出售原料后接通新场和仓库", not quote.is_empty() and quote.path[0] == site
			and quote.path.back() == old and _commit("trade", sale) and _commit("connect_depot", quote)):
		return
	var move := _offer("depot", site)
	var balance := sim.state.industry.coins
	if not _check("迁仓按新线路扣费", not move.is_empty() and move.price > 0 and _commit("move_depot", move)
			and sim.state.industry.coins == balance - move.price):
		return
	var inventory := sim.state.materials.duplicate()
	var coins := sim.state.industry.coins
	if not _check("迁建后从正常边界驶入邻区并拾取", _cross(2, Vector2.RIGHT) and _pick_nearest()):
		return
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	var saved := sim.snapshot()
	game.free()
	_boot()
	_tap(game._slots.slot_rect(2))
	if not _check("重启原档，远区迁建及货物无差异", not SaveManager.recovered and game.sim.snapshot() == saved):
		return
	var cargo := game.sim.state.cargo.duplicate()
	var before_return := game.sim.snapshot()
	var blocked := game.sim.submit({"type": &"fast_travel", "payload": {"id": 1}})
	if not _check("带货拒绝快移，实驶返回且迁后仓场仍连接", not cargo.is_empty()
			and blocked.code == &"cargo_not_empty" and game.sim.snapshot() == before_return \
			and _cross(1, Vector2.LEFT)
			and cargo.keys().all(func(id): return game.sim.state.cargo.get(id, 0) >= cargo[id])
			and game.sim.state.facilities.values()[0].pos == site and game.sim.state.logistics.depots.size() == 1
			and game.sim.state.logistics.depots[0].connected and game.sim.state.logistics.depots[0].pos == move.position
			and game.sim.state.logistics.depots[0].path == move.path):
		return
	_check("没有重扣或复制收益，默认档未改写", game.sim.state.materials == inventory and game.sim.state.industry.coins == coins
			and not game.sim.state.cargo.is_empty() and FileAccess.get_sha256(original) == digest)
