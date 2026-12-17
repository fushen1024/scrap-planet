extends SceneTree

## G07 / 03.3: paid real packets, only starting supplies are synthetic.
const Fixture := preload("res://tests/test_refinery_integration.gd")
const CMD := "return_refinery_delivery"
const SEED := Fixture.SEED
const KIT := Fixture.KIT
const DEST := Vector2(3.5, 31.5)
const START := 1700000000
const EXPECTED := 34
var sim: Simulation
var delay := 0
var passed := 0
var failed := 0


func _init() -> void:
	_main()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if passed == EXPECTED and failed == 0 else 1)


func ck(label: String, ok: bool) -> bool:
	passed += int(ok)
	failed += int(not ok)
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _cmd(kind: String, args: Dictionary, owner: Simulation = null) -> Dictionary:
	var active := sim if owner == null else owner
	return active.submit({"type": kind, "payload": args})


func _view(owner: Simulation = null) -> Dictionary:
	return (sim if owner == null else owner).query({"kind": "refinery"})


func _quote(owner: Simulation = null) -> Dictionary:
	return _view(owner).get("return_quote", {})


func _deny(q: Dictionary, owner: Simulation = null) -> bool:
	var active := sim if owner == null else owner
	var before := active.snapshot()
	var result := _cmd(CMD, q, active)
	return not result.ok and result.events.is_empty() and result.data.is_empty() and active.snapshot() == before


func _configure(enabled: bool, keep: int) -> bool:
	return _cmd("set_refinery", {"world_seed": SEED, "level_id": sim.state.level_id,
		"enabled": enabled, "keep": keep}).ok


func _travel(id: int) -> bool:
	return _cmd("fast_travel", {"id": id}).ok and sim.state.level_id == id


func _build() -> bool:
	var quote := Fixture.locate(sim, KIT)
	return not quote.is_empty() and _cmd("build_refinery", quote).ok


func _fixture(stock: int, other := false, keep := 9) -> bool:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		return false
	sim = Fixture.supplied()
	if sim == null:
		return false
	var w := sim.state
	w.add_materials({"metal": 8, "plastic": 4, "bio_resin": stock})
	if other:
		w.industry.products[KIT] = 2
		w.add_materials({"plant_fiber": 12})
	if not _build() or not _cmd("depot", {"position": Fixture.DEPOT}).ok:
		return false
	var route := sim.query({"kind": "refinery_route", "index": 0})
	if route.is_empty() or not _cmd("connect_refinery", route).ok \
			or not _configure(true, 21 if other else keep):
		return false
	delay = route.ticks
	if other and not (_travel(2) and _build() and _configure(true, 18) and _travel(1)):
		return false
	if not SaveManager.save(sim):
		return false
	var active := SaveManager.start_slot(1, "continue")
	if not active.ok or SaveManager.recovered or not SaveManager.owns_active_session(active.simulation):
		return false
	sim = active.simulation
	return true


func _restore_unowned() -> void:
	var actual := sim.snapshot()
	var independent := Simulation.new()
	var loaded := independent.restore(actual)
	var own_quote := _quote(independent)
	var refused := _cmd(CMD, own_quote, independent)
	var owns := SaveManager.owns_active_session(independent)
	print("RETURN_AUTHORITY restored=", loaded.ok, " owns_slot=", owns,
		" minted_quote=", not own_quote.is_empty(), " accepted=", refused.ok)
	ck("独立模拟可读合法原包快照，但不能现签、确认或绕过正式槽",
		loaded.ok and not owns and _view(independent).blocked and _view(independent).packet == 3
		and own_quote.is_empty() and not refused.ok and refused.code == &"invalid_command"
		and refused.events.is_empty() and independent.snapshot() == actual
		and SaveManager.owns_active_session(sim) and not _quote().is_empty() and sim.snapshot() == actual)


func _disk_hashes() -> Array:
	return [FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)),
		FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP))]


func _main() -> void:
	if not ck("真实建两区站、接首区付费线，不预造包裹", _fixture(99, true)):
		return
	var disconnected: Dictionary = _view().disconnect_quote
	if not ck("空车无退回单，普通断线原本可用", _quote().is_empty() and not disconnected.is_empty()):
		return
	var dispatch := sim.advance_to(90)
	var departures := dispatch.filter(func(ev): return ev.type == &"refinery_sent")
	if not ck("真实完成首批并派出3份，只在途中不可退回", departures.size() == 1 and departures[0].tick == 90
			and _view().remaining == delay and _view().packet == 3 and _quote().is_empty() and _deny({})):
		return
	sim.advance_to(90 + delay)
	if not ck("99份总库让真实包到站停留；仍开机不出票", _view().blocked and _view().remaining == 0
			and _view().enabled and _view().output == 0 and _quote().is_empty()):
		return
	if not ck("关机后普通断线、迁址和重接仍不能跳过原包", _configure(false, 21)
			and _view().job.is_empty() and _view().blocked and _view().disconnect_quote.is_empty()
			and sim.query({"kind":"refinery_move_quote","position":DEST}).is_empty()
			and sim.query({"kind":"refinery_route","index":0}).is_empty()):
		return
	if not ck("到站原包装盘并由正式槽位恢复成为当前会话", SaveManager.save(sim)):
		return
	var loaded := SaveManager.start_slot(1, "continue")
	if not ck("正式槽位无回退，无补料、无时间推进", loaded.ok and not SaveManager.recovered
			and SaveManager.owns_active_session(loaded.simulation) and loaded.simulation.state.tick == 90 + delay):
		return
	sim = loaded.simulation
	var before := sim.snapshot()
	var offered := _quote()
	if not ck("停机、零步堵收，唯一显式退回报价为原三树脂且零退款", not offered.is_empty()
			and offered.get("quantity") == 3 and offered.get("id") == "bio_resin" and offered.get("refund") == 0
			and offered.get("sent_tick") == 90 and offered.get("index") == 0
			and offered == sim.query({"kind":"industry","refinery":true}).refinery.return_quote
			and sim.snapshot() == before):
		print("RETURN_RED occupied=", _view().packet, " remaining=", _view().remaining, " total=", sim.state.material_count("bio_resin"),
			" stopped=", not _view().enabled, " local=", _view().output, " proposed_call_code=", _cmd(CMD, {}).code)
		return
	_restore_unowned()
	var tampered := true
	for change in [{"refund":1},{"quantity":2},{"quantity":3.0},{"id":"metal"},{"sent_tick":89},
			{"index":1},{"position":Vector2.INF},{"to":DEST},{"extra":true}]:
		tampered = _deny(offered.merged(change,true)) and tampered
	ck("数量、退款、位置、仓、原派发步和字段全量复验", tampered and _quote() == offered)
	var pending := SaveManager.prepare_continue(1,START + 1)
	if not ck("离线候选、领域直调都不能退包", pending.ok and _quote(pending.simulation).is_empty()
			and _deny(offered,pending.simulation)
			and not pending.simulation.state.refineries.return_delivery(pending.simulation.state, offered, pending.simulation).ok):
		return
	var lease := SaveManager.suspend(sim)
	if not ck("挂起会话禁报价和确认，取消后未动原包", lease.ok and _quote().is_empty() and _deny(offered)
			and SaveManager.cancel_suspend(sim,lease.lease) and _view().packet == 3):
		return
	var prior := sim.state
	if not ck("跨区与旧WorldState、邻区预览都不能退包", _travel(2) and _deny(offered)
			and not prior.refineries.return_delivery(prior, offered, sim).ok):
		return
	var preview: Simulation = sim.query({"kind":"neighbor","id":1}).get("simulation")
	if not ck("邻区预览不出票，回到原站仍须重签", preview != null and _quote(preview).is_empty()
			and _deny(offered, preview) and _travel(1) and _deny(offered) and not _quote().is_empty()):
		return
	offered = _quote()
	var held_q := offered
	if not ck("开关改回原样也必须重新报价，旧单不能 ABA 复活",
			_configure(true, 21) and _quote().is_empty() and _configure(false, 21)
			and _deny(held_q) and not _quote().is_empty()):
		return
	offered = _quote()
	var disk_before := _disk_hashes()
	var blocked_temp := SaveManager.path(SaveManager.TEMP)
	if not ck("启用隔离测试槽的真实安全写入失败", DirAccess.make_dir_absolute(blocked_temp) == OK):
		return
	var uncommitted := _cmd(CMD, offered)
	var save_failed := not SaveManager.save(sim)
	var rolled_back := SaveManager.rollback_unwritten(sim, before)
	var unblocked := DirAccess.remove_absolute(blocked_temp) == OK
	if not ck("无法写临时文件时回滚原包及路线，磁盘不变，旧票作废",
			uncommitted.ok and save_failed and rolled_back and unblocked
			and _disk_hashes() == disk_before and sim.snapshot() == before
			and _view().packet == 3 and _view().output == 0 and not _view().route.is_empty()
			and _deny(offered) and not _quote().is_empty()):
		return
	offered = _quote()
	before = sim.snapshot()
	var sibling: Dictionary = before.refineries.sites["2"].duplicate(true)
	var expected := before.duplicate(true)
	expected.refineries.sites["1"].output = 3
	expected.refineries.sites["1"].link = {}
	var result := _cmd(CMD, offered)
	if not ck("原包精确回本站并原子断线，事件不是入总库，另一站原样",
			result.ok and result.events.size() == 1 and result.events[0].type == &"refinery_delivery_returned"
			and result.events[0].payload.materials == {"bio_resin":3} and result.events[0].payload.sent_tick == 90
			and result.events[0].payload.refund == 0 and sim.snapshot() == expected
			and sim.snapshot().refineries.sites["2"] == sibling and sibling.output == 3
			and sim.state.material_count("bio_resin") == 99):
		return
	if not ck("本区路线缓存和占仓已解除，旧退单不能重放；出料未领仍不能迁", _view().packet == 0
			and _view().route.is_empty() and sim.state.refineries.bound_depot(1) == -1 and _deny(offered)
			and sim.query({"kind":"refinery_move_quote","position":DEST}).is_empty()):
		return
	if not ck("退包后正式落盘，保持旧包不存在", SaveManager.save(sim)):
		return
	var primary := _disk_hashes()
	var again := SaveManager.start_slot(1,"continue")
	if not ck("独立仅读会话不得借旧票，重开保留箱/仓/另一站", again.ok and not SaveManager.recovered
			and _deny(offered) and _quote(sim).is_empty() and again.simulation.snapshot() == expected
			and _disk_hashes() == primary):
		return
	sim = again.simulation
	if not ck("重开后旧报价无效、推进无重复发货或收益", _deny(offered) and _quote().is_empty()
			and sim.advance_to(sim.state.tick + 1).all(func(e): return e.type not in [&"refinery_arrived",&"refinery_sent"])
			and _view().output == 3 and sim.state.material_count("bio_resin") == 99):
		return
	var claim: Dictionary = _view().collect_quote
	if not ck("手领按原规则确收一次：99→102，非退回时入总库", _cmd("collect_refinery", claim).ok
			and not _cmd("collect_refinery", claim).ok and sim.state.material_count("bio_resin") == 102):
		return
	var move := sim.query({"kind":"refinery_move_quote","position":DEST})
	if not ck("清空后按原身份免费迁址，仓新线另行询价",
			not move.is_empty() and _cmd("move_refinery",move).ok and _view().position == DEST
			and sim.state.industry.coins == before.industry.coins and sim.state.industry.products == before.industry.products
			and not sim.query({"kind":"refinery_route","index":0}).is_empty()):
		return
	_normal_delivery()
	_full_crate()
	_busy_station()


func _normal_delivery() -> void:
	if not ck("另开96份总库的合法对照", _fixture(96)):
		return
	sim.advance_to(90)
	if not ck("对照停止生产，运输仍运行且未到站不出票", _configure(false,9)
			and _view().packet == 3 and _quote().is_empty()):
		return
	var settled := sim.advance_to(90 + delay)
	ck("96能整包便照常到账一次，禁止借退回绕过原收货", _view().packet == 0 and _view().output == 0
		and _quote().is_empty() and sim.state.material_count("bio_resin") == 99
		and settled.filter(func(e): return e.type == &"refinery_arrived").size() == 1)


func _full_crate() -> void:
	if not ck("另开99份总库，合法加工积满6份本站箱", _fixture(99, false, 0)):
		return
	sim.advance_to(maxi(270,90 + delay))
	if not ck("退回会溢出时不出票、不移包、不发币", _configure(false,0) and _view().job.is_empty()
			and _view().output == 6 and _view().blocked and _view().packet == 3 and _quote().is_empty() and _deny({})):
		return
	ck("手领原箱后同一原包才具备可退条件", _cmd("collect_refinery",_view().collect_quote).ok
		and sim.state.material_count("bio_resin") == 105 and _view().output == 0
		and _view().packet == 3 and not _quote().is_empty())


func _busy_station() -> void:
	if not ck("另开真实连续加工，原包到站但第二批尚未完成", _fixture(99, false, 0)):
		return
	sim.advance_to(90 + delay)
	if not ck("停机但有在制品不能退回到站原包", not _view().job.is_empty()
			and _configure(false, 0) and _view().blocked and _quote().is_empty() and _deny({})):
		return
	if not _configure(true, 0):
		return
	sim.advance_to(180)
	if not _configure(false, 0) or _quote().is_empty() or not SaveManager.save(sim):
		return
	# 拆分真实调度的准备与结算调用，核对期间不允许手工退包。
	sim.state.tick += 1
	if not ck("已准备而未结算的同一步不能插入退包", sim.state.refineries.prepare(sim.state) == 0
			and _quote().is_empty() and _deny({})):
		return
	var loaded := SaveManager.start_slot(1, "continue")
	if not loaded.ok or SaveManager.recovered or not SaveManager.owns_active_session(loaded.simulation):
		return
	sim = loaded.simulation
	var invoice := _quote()
	var expected := sim.snapshot()
	expected.refineries.sites["1"].output = 6
	expected.refineries.sites["1"].link = {}
	var returned := _cmd(CMD, invoice)
	ck("箱有三份时仍整包退至六份、没有任何额外库存或币", invoice.get("output") == 3
		and invoice.get("quantity") == 3 and returned.ok and returned.events.size() == 1
		and returned.events[0].payload.materials == {"bio_resin":3} and sim.snapshot() == expected
		and _view().output == 6 and _view().packet == 0 and _view().route.is_empty() and _deny(invoice))
