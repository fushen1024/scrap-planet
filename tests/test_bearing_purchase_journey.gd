extends "res://tests/test_trade_journey.gd"

## AV / G04。成功操作全用正式触控；摇杆拾荒，不设库存、余额、品质、随机数或排程。
const SKU := "union_bearing"
const METAL := [3, 1, 0]


func _blocked_purchase() -> bool:
	var staging := SaveManager.path(SaveManager.TEMP)
	if not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(staging) != OK:
		return false
	var before := game.sim.snapshot()
	await _panel(140, 135, true)
	DirAccess.remove_absolute(staging)
	return game._workshop.notice.contains("保存失败") and _pending().is_empty() and before == game.sim.snapshot()


func _fits_controls() -> bool:
	var controls: Array = game._workshop._buttons
	for i in controls.size():
		var box: Rect2 = controls[i].rect
		if not Rect2(Vector2.ZERO, Vector2(312, 184)).encloses(box):
			return false
		for j in i:
			if box.intersects(controls[j].rect):
				return false
	return not controls.is_empty()


func _purchase_page() -> bool:
	if not _check("38157 真空档捡拾、处理、收取 13/6/6，余额零，无图纸与发现",
			await _pick_slot(1, SITE_SEED) and _balance(0, 13, 6, 6) and game.sim.state.tick == 1396
			and game.sim.state.industry.production.plans.is_empty() and game.sim.state.industry.discovered.is_empty()):
		return false
	await _panel(62, 16)
	await _panel(139, 134)
	await _panel(148, 48)
	await _panel(148, 48)
	await _panel(148, 76)
	await _panel(240, 134)
	if not _check("手投 2 金属、1 塑料试制首件，不赠图纸", _balance(0, 11, 5, 6)
			and _only_product("bearing") and game.sim.state.industry.production.plans.is_empty()):
		return false
	await _panel(109, 16)
	await _panel(246, 134)
	if not _check("首件普通轴承按常驻价卖 10 币", _balance(10, 11, 5, 6) and game.sim.state.industry.products.is_empty()):
		return false
	await _panel(254, 167)
	await _panel(159, 167)
	var before := game.sim.snapshot()
	await _panel(47, 136, true)
	var quote := _pending()
	if not _check("双触核对图名、定价和 3/1/0，不扣费", quote.get("id") == SKU and quote.price == 10
			and quote.recipe.amounts == METAL and game.sim.snapshot() == before and _fits_controls()):
		return false
	await _panel(248, 135)
	if not _check("取消不预扣星际币或占图纸槽", _pending().is_empty() and game.sim.snapshot() == before):
		return false
	await _panel(47, 136)
	if not _check("写盘失败不报成功，余额、图号、上次试制与随机数整档回滚", await _blocked_purchase()
			and _stale("merchant_buy", quote)):
		return false
	await _panel(47, 136)
	await _panel(140, 135, true)
	var p = game.sim.state.industry.production
	var panel = game._workshop
	if not _check("确认只扣 10，进入原图 V1，未抄上次配比或启动产线", _balance(0, 11, 5, 6)
			and panel.tab == 5 and panel.rev == 1 and panel._id() == "plan_1" and _fits_controls()
			and p.plans.plan_1.name == "同盟轴承" and p.plans.plan_1.versions[0].amounts == METAL
			and p.plans.plan_1.source == {"sku": SKU, "tick": 1396} and p.last == before.production.last
			and p.last.amounts == [2, 1, 0] and not p.running and p.job.is_empty() and game.sim.state.industry.products.is_empty()
			and game.sim.state.industry.rng == before.industry.rng):
		return false
	return true


func _research() -> bool:
	var panel = game._workshop
	await _panel(225, 131)
	var p = game.sim.state.industry.production
	if not _check("首版预留 3/1，开工 20 步剩 70", panel.tab == 6 and _until(1416)
			and p.job.rev == 1 and p.job.cost == {"metal": 3, "plastic": 1} and p.job.remaining == 70):
		return false
	await _panel(55, 131)
	var before := game.sim.snapshot()
	await _panel(241, 167)
	if not _check("从原图带入定向试制，只填原配方，不掷品质或扣资源", panel.tab == 1
			and panel.target == "bearing" and panel.amounts == METAL and panel.data.preview.ok
			and game.sim.snapshot() == before):
		return false
	var chance: Array = panel.data.preview.chances
	await _panel(148, 48)
	var next: Array = panel.data.preview.chances
	var rare := float(chance[2] + chance[3] + chance[4])
	var boosted := float(next[2] + next[3] + next[4])
	if not _check("定向增投 1 金属，稀有以上概率 20.2%→27.5%，不保底", is_equal_approx(rare, 0.2020487282)
			and is_equal_approx(boosted, 0.2751698371) and next[4] < 1.0 and game.sim.snapshot() == before):
		return false
	await _panel(240, 134, true)
	if not _check("手动扣 4/1 才能研究，同帧一次；原版仍在用", _balance(0, 7, 4, 6)
			and p.last.amounts == [4, 1, 0] and p.plans.plan_1.versions.size() == 1 and p.job.rev == 1):
		return false
	await _panel(192, 16)
	await _panel(277, 46)
	if not _check("更新追加 V2，未选用前下批仍是 V1", panel.tab == 5 and panel.rev == 2
			and p.plans.plan_1.versions[0].amounts == METAL and p.plans.plan_1.versions[1].amounts == [4, 1, 0]
			and p.selected.rev == 1 and p.job.remaining == 70):
		return false
	await _panel(225, 131)
	return _check("明确切换下批，已开工的 V1 仍锁旧消耗", p.selected.rev == 2 and p.job.rev == 1
		and p.job.cost == {"metal": 3, "plastic": 1} and _fits_controls())


func _trade_story() -> void:
	if not await _purchase_page() or not await _research():
		return
	if not _check("在制和下批同档重开，保留购买来源", _reopen_trade(1)
			and game.sim.state.industry.production.plans.plan_1.source == {"sku": SKU, "tick": 1396}):
		return
	var p = game.sim.state.industry.production
	if not _check("V1 到 90 步才扣 3/1；下步新开 V2 锁 4/1", _until(1485) and _balance(0, 7, 4, 6)
			and p.job.remaining == 1 and _until(1486) and _balance(0, 4, 3, 6) and p.job.is_empty()
			and _until(1487) and p.job.rev == 2 and p.job.cost == {"metal": 4, "plastic": 1}):
		return
	if not _check("V2 正常结算，后续无金属停等，无自动研究", _until(1577) and _balance(0, 0, 2, 6)
			and p.running and p.job.is_empty() and p.last.amounts == [4, 1, 0]
			and p.plans.plan_1.versions.size() == 2 and game.sim.query({"kind": "industry"}).used == 3):
		return
	print("AV FINISH tick=", game.sim.state.tick, " stock=", game.sim.state.materials, " goods=", game.sim.state.industry.products)
	_finished = _check("再次重开不重复发货或补款", _reopen_trade(1) and _balance(0, 0, 2, 6)
		and game.sim.query({"kind": "industry"}).used == 3)
