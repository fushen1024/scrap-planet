extends "res://tests/test_industry_journey.gd"

const AtlasDriver := preload("res://tests/world42_atlas_driver.gd")

## 05.4 / 10.1 真实选种、交料、商人界面及重开。仅用只读查询交叉核价；
## 故意重发过期报价走命令入口，正常成交只用触屏确认按钮。
const M := preload("res://data/merchant_rules.gd")
const HAUL := "salvage_union"
const SITE_SEED := 38157
const OTHER_SEED := 1024


func _pick_slot(slot: int, world_seed: int, version := ConfigLoader.GLOBAL_GENERATOR_VERSION) -> bool:
	if not game._slots.visible:
		return false
	if version == ConfigLoader.CONTINUITY_GENERATOR_VERSION:
		_tap(game._slots.seed_rect(slot))
		for digit in str(world_seed):
			_tap(game._slots.digit_rect(int(digit)))
		_tap(game._slots.seed_confirm_rect())
	elif version != ConfigLoader.GLOBAL_GENERATOR_VERSION or not _new_historical_ring(slot, world_seed):
		return false
	var w := game.sim.state
	if w.generator_version != version:
		return false
	if game._slots.visible or w.world_seed != world_seed or SaveManager.active_slot != slot \
			or w.industry.coins != 0 or not w.materials.is_empty() or not w.industry.products.is_empty():
		return false
	if not await _gather():
		return false
	print("STOCK slot=", slot, " seed=", w.world_seed, " tick=", w.tick, " ", w.materials)
	return true


func _switch_menu() -> bool:
	for i in 2:
		if not game._workshop.visible:
			break
		game.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
		await _draw_frame()
	if game._workshop.visible:
		return false
	var hud := game._hud
	_touch(Vector2(hud.size.x - 26, 62))
	if not hud.is_region_open():
		return false
	if not await AtlasDriver.settings(hud) or not await AtlasDriver.action(hud, &"slots"):
		return false
	await _draw_frame()
	return game._slots.visible


func _price(quantity := 1) -> Dictionary:
	return game.sim.query({"kind": "merchant_quote", "merchant_id": HAUL, "id": "metal", "quantity": quantity})


func _reject(old: Dictionary) -> bool:
	var original := game.sim.snapshot()
	var result := game.sim.submit({"type": "merchant_sale", "payload": old})
	return not result.ok and result.events.is_empty() and result.code == &"quote_changed" and game.sim.snapshot() == original


func _run() -> void:
	_boot()
	await _story()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _enter() -> bool:
	if not game._workshop.visible:
		_touch(game._hud.workshop_rect().get_center())
		await _draw_frame()
	await _panel(109, 16)
	await _panel(254, 167)
	var panel = game._workshop
	return panel.visible and panel.data.get("market", {}).get("merchants", []).size() == 2 \
			and panel.merchant.pending.is_empty()


func _quote(quantity := 1) -> Dictionary:
	for i in quantity - 1:
		await _panel(160, 112)
	await _panel(261, 112, true)
	return game._workshop.merchant.pending.duplicate(true)


func _capture(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/merchant-journey-" + key + ".png")


func _story() -> void:
	if not _check("第一档无注资回收，进入工坊", await _pick_slot(1, SITE_SEED, ConfigLoader.CONTINUITY_GENERATOR_VERSION)):
		return
	var initial := _price()
	if not _check("只读商会报价包含当前材料和需求", initial.get("available") == game.sim.state.material_count("metal")
			and initial.has("quote_id") and initial.get("remaining") == 12 and initial.available >= 10):
		return
	var home := game.sim.snapshot()
	if not _check("从常驻商城进商人，默认没有待成交请求", await _enter()):
		return
	var first := await _quote()
	if not _check("核对价为6，双点不会直接成交", first.get("price") == 6 and home == game.sim.snapshot()):
		return
	if not _check("带待确认报价离开工坊，局内切入相同种子第二档", await _switch_menu() and await _pick_slot(2, SITE_SEED, ConfigLoader.CONTINUITY_GENERATOR_VERSION)):
		return
	var peer := game.sim.snapshot()
	if not _check("同种同库存同需求不同档，不能执行第一档旧报价", _price().get("available") == first.available
			and _price().get("remaining") == first.remaining and _reject(first)):
		return
	if not _check("第二档商人页没有继承报价", await _enter()):
		return
	var second := await _quote()
	if not _check("异种第三档同样从零采集", not second.is_empty() and await _switch_menu() and await _pick_slot(3, OTHER_SEED, ConfigLoader.CONTINUITY_GENERATOR_VERSION)):
		return
	if not _check("世界变化后旧报价不可执行，界面无旧确认", _reject(second) and await _enter()):
		return
	if not _check("从商人页再次打开局内选档", await _switch_menu()):
		return
	_tap(game._slots.slot_rect(1))
	if not _check("第一档原状态完整，重载前报价已失效", SaveManager.active_slot == 1
			and game.sim.snapshot() == home and _reject(first) and await _enter()):
		return
	await _capture("market")
	var offer := await _quote(9)
	if not _check("九件金属按三档报价43，核价未扣货", offer.get("price") == 43 and offer.quantity == 9
			and offer.first_price == 6 and offer.last_price == 3 and game.sim.snapshot() == home):
		print("实际报价 ", offer)
		return
	await _capture("confirm")
	await _panel(140, 135, true)
	if not _check("同帧双指确认只扣九件，货款和剩余需求只更新一次", game.sim.state.industry.coins == 43
			and game.sim.state.material_count("metal") == first.available - 9 and _price().get("remaining") == 3
			and game._workshop.merchant.pending.is_empty()):
		return
	var sold := game.sim.snapshot()
	var leftover := _price()
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.free()
	_boot()
	_tap(game._slots.slot_rect(1))
	if not _check("退出重进，账款、需求、余货不变，拒绝旧会话报价", not SaveManager.recovered
			and sold == game.sim.snapshot() and _price().get("remaining") == 3 and _reject(leftover) and await _enter()):
		return
	var expiring := await _quote()
	if not _check("本轮降价仍生效，剩余3件每件3币", expiring.get("price") == 3 and expiring.remaining == 3):
		return
	for i in M.VISIT_TICKS - game.sim.state.tick % M.VISIT_TICKS:
		_step(Vector2.ZERO)
	var rotated := game.sim.snapshot()
	await _panel(140, 135)
	if not _check("旧确认点击跨轮不成交，底层拒绝相同过期报价", rotated == game.sim.snapshot()
			and _reject(expiring) and game._workshop.merchant.pending.is_empty()):
		return
	var remote := _price()
	if not _check("原商人转远程，恢复需求且重新报价", remote.get("epoch") == expiring.epoch + 1
			and remote.remaining == 12 and remote.price == 5):
		return
	await _panel(80, 45)
	var approved := await _quote()
	if not _check("远程也必须重新核价确认", approved.get("price") == 5 and game.sim.snapshot() == rotated):
		print("远程核价 ", approved)
		return
	await _panel(140, 135)
	if not _check("重新报价后远程只收一件，累计48币", game.sim.state.industry.coins == 48
			and game.sim.state.material_count("metal") == first.available - 10 and _price().get("remaining") == 11):
		return
	if not _check("成交后可退出，不遗留摇杆输入", await _switch_menu() and game.sim._move_input == Vector2.ZERO):
		return
	_tap(game._slots.slot_rect(2))
	_check("回第二档，金属、商会需求与余额均独立", game.sim.snapshot() == peer and _price().get("remaining") == 12)
