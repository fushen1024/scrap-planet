extends "res://tests/test_auxiliary_journey.gd"

## AJ / G07 · 复用 S 实捡旅程到末批停电，继续恢复供电、领尾货、真地图迁址和读档。
## 全程不写坐标、解锁、库存、套件或余额，不跳过落盘边界。
func _run() -> void:
	_boot()
	var moved := await _story()
	if not moved and failed == 0:
		_check("旧档辅助台迁址必须完成同槽回访", false)
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(not moved or failed > 0))


func _story() -> bool:
	# 基类 _make_kit 创建独立 v3 新档并从真实选档页继续。AJ 只冻结这条迁址账本；
	# 基类独立运行另有 v4 拾取守恒，不在 AJ 重复整段旅程。
	if not await _make_kit():
		return false
	if not _check("迁址账本来自真实继续的 38157 v3 独立旧档", SaveManager.active_slot == 1
			and game.sim.state.world_seed == SEED_A
			and game.sim.state.generator_version == ConfigLoader.GLOBAL_GENERATOR_VERSION):
		return false
	if not await _erect() or not await _fill() or not await _both() or not await _claims():
		return false
	if not _check("停电保留八格在制，迁址仍锁定", _aux().get("move_reason") == &"processing"):
		return false
	await _energy()
	await _panel(258, 132)
	await _leave()
	if not _check("恢复供电，两批含尾货正常结清，待领仍不能搬", _idle(121)
			and _aux().input == 0 and _aux().output == home_gain and _aux().get("move_reason") == &"output"):
		return false
	if not _walk(PORT) or not await _entry():
		return false
	await _panel(230, 135)
	if not _check("台口领取尾货后实际可搬，全程无第二件套件", _aux().move_reason == &"ok"
			and _aux().used == 0 and game.sim.state.materials == _add(initial, home_gain)
			and game.sim.state.industry.products.is_empty()):
		return false
	await _leave()
	if not _walk(Vector2(7.5, 29.5)) or not await _entry():
		return false
	var q := {}
	for x in [4, 5, 6, 7, 8]:
		for y in [28, 29, 30, 31, 32]:
			var p := Vector2(x + 0.5, y + 0.5)
			q = game.sim.query({"kind": "auxiliary_quote", "request": {"action": "move", "position": p}})
			if not q.is_empty():
				break
		if not q.is_empty():
			break
	if not _check("零余额可选同区合法空地，不强制接线", not q.is_empty() and q.price == 0
			and game.sim.state.industry.coins == 0 and q["from"] == SITE):
		return false
	var before := game.sim.snapshot()
	var old := _aux()
	await _panel(155, 135)
	await _panel(155, 135)
	await _hit_map(q.position)
	if not _check("真触摸进入选址，展示同一报价", game._placing and game._pending_layout.get("payload") == q
			and before == game.sim.snapshot()):
		return false
	_touch(game._hud.confirm_rect().get_center())
	await _draw_frame()
	var after := _aux()
	print("AJ RELOCATED ", old.position, " -> ", after.position, " kit=", after.kit,
		" stocks=", game.sim.state.materials, " coins=", game.sim.state.industry.coins)
	if not _check("确认后同一稀有套件台换址，主场与账户无损", _shown() and after.id == old.id and after.kit == item_key
			and after.position == q.position and after.port == q.port and not after.link.connected
			and game.sim.snapshot().industry == before.industry and game.sim.snapshot().facilities == before.facilities):
		return false
	await _leave()
	return _check("同槽重开后实走新口可交领，旧台不复现", _reopen() and _aux().position == q.position
		and _walk(q.port) and _aux().within_range and game.sim.state.materials == _add(initial, home_gain))
