extends "res://tests/test_skimmer_ecology.gd"

## U：隔离领域夹具，不是无注资旅程。复用 J 的已清20区与已购潜水模块；
## 预置成品/星币仅供受控验收，建艇、改装、航行、交货、投种、治理均走真实命令。
const WRECK := "water_-35_26"
const ROTOR := "precision_rotor/0"
const FISH := "reef_fish"
const PICK := 35 * 12 + 15
const RETURN := PICK + 35 * 12
const COUNT := 27


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_deep_hold()
	_ending()
	_paid_habitat()
	_almost_full()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != COUNT))


func _reserve_wrecks(all_eight := false) -> bool:
	sim = Exhausted.exhausted()
	if sim == null or sim.state.water.finds[WRECK].item_id != "wet_wreck":
		return false
	var raw := sim.snapshot()
	for id in sim.state.water.finds:
		if id == WRECK or (all_eight and sim.state.water.finds[id].item_id == "wet_wreck"):
			raw.water.taken.erase(id)
	return sim.restore(raw).ok and sim.state.water.taken.size() == (15 if all_eight else 22)


func _launch() -> bool:
	var w := sim.state
	w.robot.pos = W.SHORE
	w.industry.discovered["casing"] = true
	w.industry.discovered["precision_rotor"] = true
	w.industry.products["casing/0"] = 1
	w.industry.products[ROTOR] = 1
	return _request({"action": "build", "casing": "casing/0"}) and not w.industry.products.has("casing/0") \
			and _request({"action": "upgrade", "rotor": ROTOR}) and not w.industry.products.has(ROTOR) \
			and _request({"action": "set_working", "working": true})


func _deep_hold() -> void:
	if not _check("已清20区，只留真实的首艘沉船", _reserve_wrecks()
			and _order().reason == &"insufficient_cleanup" and not sim.state.water.taken.has(WRECK)):
		return
	if not _check("实付普通外壳与普通精密转子后异区开航", _launch() and _move(2)):
		return
	sim.advance_to(PICK - 1)
	_check("预约及打捞未完成时没有实货或虚拟资产", sim.state.water.taken.size() == 22
			and not sim.state.skimmer.has_buffered() and _order().assets == 0 and _order().reason == &"insufficient_cleanup")
	sim.advance_to(PICK)
	var w := sim.state
	_check("第435步只有艇舱持有残骸，异区的委托视图与提交都拒绝", w.water.taken.has(WRECK)
			and w.skimmer.cargo() == {"wet_wreck": 1} and w.cargo.is_empty()
			and w.water.station.input.is_empty() and w.water.station.output.is_empty() and _pending())
	_check("载货中重开、返回首岸仍不能藏货", _reopen() and _pending() and _move(1) and _pending())
	sim.advance_to(RETURN)
	_check("第855步仅一次转入水站，实料加工中仍拒绝", not sim.state.skimmer.has_buffered()
			and sim.state.water.station.input == {"wet_wreck": 1} and sim.state.water.station.job.remaining == 59 and _pending())
	sim.advance_to(RETURN + 59)
	_check("待领4金属1塑料，重开后不提前卖出或解锁救助", sim.state.water.station.output == {"metal": 4, "plastic": 1}
			and _pending() and _reopen() and _pending())
	sim.state.robot.pos = W.SHORE
	_check("玩家手领后只计14，空艇与未来生产不锁勘测", _submit("collect_output", {"facility_id": W.WET}).ok
			and _order().available and _order().assets == 14 and not _submit("collect_output", {"facility_id": W.WET}).ok)
	sim.state.robot.pos = _order().target
	_check("真正到点可开始勘测，不会代发种苗或恢复全星", _submit("survey_recovery", _order().quote).ok
			and _order().stage == 1 and sim.snapshot().ecology.stock.is_empty() and not sim.query({"kind": "planet"}).complete)


## 同一世界，两种有意义的临界态：是否真实投放了西水种群。
func _prepare_end(seeded: bool) -> bool:
	if not _reserve_wrecks():
		return false
	sim.state.industry.coins = 20000
	sim.state.industry.discovered["filter"] = true
	sim.state.industry.products["filter/0"] = 5
	for level in range(1, 21):
		if level > 1 and not _move(level):
			return false
		if level in Near.FACTORIES:
			if not Near._install(sim).ok:
				return false
			continue
		var view := sim.query({"kind": "ecology"})
		if not Near._introduce(sim, view, false, false):
			return false
		if seeded and level == 1:
			if not Near._introduce(sim, view.west_water, true, false) or not _plant("buy_specimen", KELP, 1) \
					or not _plant("introduce_species", KELP, 1):
				return false
	return _move(1) and _launch() and _move(2)


## 与正式候选共用的自动系统，不代替 SaveManager 落盘或 UI 验收。
func _auto_until(tick: int) -> bool:
	while sim.state.tick < tick:
		var step := sim._advance_automation(sim.state.tick, mini(tick, sim.state.tick + Simulation.OFFLINE_SLICE))
		if not step.ok or not _only_first(step.events).is_empty():
			return false
	return true


func _ending() -> void:
	if not _check("已付费投种及治理：22/23 的末件仍阻挡首达", _prepare_end(true)
			and _sample(9565, 7, 0) and not sim.state.ecology.kelp_evidence(sim.state)
			and sim.query({"kind": "planet_archive"}).is_empty()):
		return
	_check("离线候选先走434步，深水拾取只差一步，西水未清且未领奖", _auto_until(PICK - 1)
			and _sample(9565, 7, PICK - 1) and not sim.state.water.taken.has(WRECK)
			and sim.query({"kind": "planet"}).remaining == 1 and _reopen())
	var result := sim._advance_automation(PICK - 1, PICK)
	var first := _only_first(result.events)
	var history := sim.query({"kind": "planet_archive"})
	var w := sim.state
	_check("异区深潜捞到实物，同步清洁且不多算生长，恰好一次达成", result.ok
			and w.skimmer.cargo() == {"wet_wreck": 1} and w.water.taken.has(WRECK) and _sample(10000, 7, PICK)
			and first.size() == 1 and first[0].tick == PICK and history.get("tick") == PICK
			and history.regions.west_water.quality == 10000 and history.regions.west_water.populations[KELP] == 7)
	_check("确有定殖才具备西水采藻凭证，异区不可远程采收", w.ecology.kelp_evidence(w)
			and not sim.query({"kind": "kelp"}).supported and w.material_count("kelp_biomass") == 0)
	var mask: int = w.journal.snapshot().first_mask
	_check("重开后返航和第900步自然长藻不追发、不能回写首达", mask != 0 and _reopen()
			and _auto_until(900) and _sample(10000, 8, 0) and _reopen() and sim.state.journal.snapshot().first_mask == mask
			and sim.query({"kind": "planet_archive"}) == history and sim.state.material_count("kelp_biomass") == 0)
	_check("回岸仍见唯一档案；可前往但不能在岸上直接割藻", _move(1) and sim.query({"kind": "kelp"}).available
			and not sim.query({"kind": "kelp"}).ready and _only_first(sim.advance_to(960)).is_empty()
			and sim.query({"kind": "planet_archive"}) == history)


func _paid_habitat() -> void:
	if not _check("另一个世界仅西水未投种，潜航清完23件不等于复育", _prepare_end(false)
			and _only_first(sim.advance_to(PICK)).is_empty() and sim.state.water.taken.size() == 23):
		return
	var report := sim.query({"kind": "planet"})
	_check("五工业区均治理、全部实物清完仍缺西水三种群，不能假满", report.remaining == 0
			and report.regions.west_water.quality == 10000 and report.regions.west_water.populations.is_empty()
			and not report.complete and report.display_basis_points < 10000 and report.completed_tick == -1)
	_check("等满一个鱼群周期也不自发增殖，不代买苗种", _auto_until(2700) and _reopen() and _move(1)
			and sim.state.ecology.water_populations(sim.state).is_empty() and not sim.state.ecology.kelp_evidence(sim.state)
			and sim.query({"kind": "planet_archive"}).is_empty() and not _plant("introduce_species", KELP, 1))
	var balance := sim.state.industry.coins
	_check("真实购入6/4/4共256币，仅有库存不计定殖", _plant("buy_specimen", KELP, 6)
			and _plant("buy_specimen", LEAF, 4) and _plant("buy_specimen", FISH, 4)
			and balance - sim.state.industry.coins == 256 and not sim.query({"kind": "planet"}).complete)
	_check("先放鱼会缺宿主，种藻和浮叶后仍缺鱼", not _plant("introduce_species", FISH, 4)
			and _plant("introduce_species", KELP, 6) and _plant("introduce_species", LEAF, 4)
			and sim.query({"kind": "planet_archive"}).is_empty())
	var last := _submit("introduce_species", {"world_seed": SEED, "level_id": 1, "zone": WEST,
			"species": FISH, "quantity": 4})
	var history := sim.query({"kind": "planet_archive"})
	_check("缺项由实际放归补齐才发首达，重开后不重复", last.ok and _only_first(last.events).size() == 1
			and history.get("tick") == 2700 and _reopen() and _only_first(sim.advance_to(2759)).is_empty()
			and sim.query({"kind": "planet_archive"}) == history)


## 每一份产物来自实际水站拆解；留一个空位，不够下一整批的五份。
func _fill() -> bool:
	for id in sim.state.water.finds:
		if id == WRECK or sim.state.water.finds[id].item_id != "wet_wreck":
			continue
		sim.state.robot.pos = sim.state.water.finds[id].position
		if not _submit("water_layer", {"diving": true}).ok:
			return false
		var events := sim.advance_to(sim.state.tick + 1)
		var items := events.filter(func(e): return e.type == &"waste_collected" and e.payload.waste_id == id)
		if items.size() != 1 or not _submit("water_layer", {"diving": false}).ok:
			return false
		sim.state.robot.pos = W.SHORE
		if sim.state.cargo != {"wet_wreck": 1} or not _submit("unload_cargo", {"facility_id": W.WET}).ok:
			return false
		sim.advance_to(sim.state.tick + 60)
	return true


func _almost_full() -> void:
	var full := {"metal": 28, "plastic": 7}
	if not _check("人工定位、实际打捞加工七艘，35/36并无余货入账", _reserve_wrecks(true)
			and _fill() and sim.state.water.station.output == full and sim.state.water.taken.size() == 22
			and _order().assets == 0):
		return
	if not _check("实装潜航艇后异区捞回第八艘", _launch() and _move(2)
			and _auto_until(sim.state.tick + RETURN) and sim.state.water.taken.size() == 23):
		return
	var station := sim.state.water.station
	_check("35+5越界，留整件入料，不开工、不溢仓、不重复卡艇", station.input == {"wet_wreck": 1}
			and station.output == full and station.job.is_empty() and station.blocked
			and not sim.state.skimmer.has_buffered() and _pending())
	_check("堵仓重开后再过120步，原货和35份产物仍在", _reopen() and _auto_until(sim.state.tick + 120)
			and sim.state.water.station.input == {"wet_wreck": 1} and sim.state.water.station.output == full
			and sim.state.water.station.job.is_empty() and _pending() and _move(1))
	sim.state.robot.pos = W.SHORE
	_check("亲领35份后只解除堵仓，不瞬间完成最后一批", _submit("collect_output", {"facility_id": W.WET}).ok
			and sim.state.materials == {"metal": 28, "plastic": 7, "organic": 0} and sim.state.water.station.output.is_empty()
			and _auto_until(sim.state.tick + 59) and sim.state.water.station.job.remaining == 1)
	_check("第60步只出一批，八艘最终32金属8塑料，重开不能再领", _auto_until(sim.state.tick + 1)
			and sim.state.water.station.output == {"metal": 4, "plastic": 1}
			and _submit("collect_output", {"facility_id": W.WET}).ok and _reopen()
			and sim.state.materials == {"metal": 32, "plastic": 8, "organic": 0} and sim.state.water.station.input.is_empty()
			and not _submit("collect_output", {"facility_id": W.WET}).ok)
