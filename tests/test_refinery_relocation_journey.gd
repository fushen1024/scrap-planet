extends "res://tests/test_refinery_journey.gd"

## AN · 沿用 L 无注入首岸旅程，实产、实付、交货和手动断线后迁的是精炼站，不是仓。
func _test_refinery() -> bool:
	if not await _workshop_stock() or not await _depot() or not await _harvest() or not await _placement():
		return false
	if not await _operate() or not await _paid() or not await _delivery():
		return false
	if not _check("空站实付旧线后明确断开，留量九仍生效，现可迁", _field().get("move_reason") == &"ok"
			and _field().enabled and _field().keep == 9 and _field().output == 0 and _field().packet == 0
			and _stock(0, 9, 9) and _distinct()):
		return false
	if not _walk(Vector2(7.5, 28.5)) or not await _panel_site():
		return false
	var q := {}
	for x in [6, 7, 8]:
		for y in [31, 30, 29, 28]:
			var point := Vector2(x + 0.5, y + 0.5)
			q = game.sim.query({"kind": "refinery_move_quote", "position": point})
			if not q.is_empty():
				break
		if not q.is_empty():
			break
	var origin := game.sim.snapshot()
	if not _check("同区本地可搬，保留稀有套件，未扣任何费用", not q.is_empty() and q["from"] == _site
			and q.kit == KIT and q.price == 0 and _stock(0, 9, 9)):
		return false
	await _panel(190, 135)
	await _aim(q.position)
	if not _check("真实地图预览后账本仍一致", game._placing and game._pending_layout.get("payload") == q
			and game.sim.snapshot() == origin):
		return false
	await _accept(true)
	_site = q.position
	if not _check("原站迁到新口，保留优秀备用套件和普通仓线", _distinct() and _field().enabled and _field().keep == 9
			and _field().output == 0 and _field().route.is_empty() and _stock(0, 9, 9)):
		return false
	var wire := game.sim.query({"kind": "refinery_route", "index": 0})
	print("AN MOVED ", q["from"], " -> ", _site, " reconnect=", wire.get("price"), " wallet=", cash)
	await _panel(250, 135)
	if not _check("重接须重新预览完整新路，不沿用旧线五币", not wire.is_empty() and wire.path.front() == q.port
			and wire.path.back() == SITE and wire.price == wire.path.size() - 1 and wire.price != 5 and wire.price <= cash
			and game._pending_layout.get("payload") == wire):
		return false
	await _accept(true)
	await _close()
	cash -= wire.price
	return _check("新址新线续玩，专线只扣一次，原仓线和实物不动", _reopen() and _distinct()
		and _field().route.path == wire.path and _stock(0, 9, 9) and _field().keep == 9 and _field().enabled)
