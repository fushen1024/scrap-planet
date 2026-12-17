extends "res://tests/test_auxiliary_storage.gd"

## BV2 隔离领域夹具：套件、星币、原料为标明的测试数据，建台/加工/运输/拆台走正式命令。
const REQ := {"action": "retire"}


func _row(sim: Simulation) -> Dictionary:
	return sim.query({"kind": "auxiliary"})


func _quote(sim: Simulation, request := REQ) -> Dictionary:
	return sim.query({"kind": "auxiliary_quote", "request": request})


func _send(sim: Simulation, q: Dictionary) -> Dictionary:
	return sim.submit({"type": "auxiliary", "payload": q})


func _fresh(kits: int, coins := 0) -> Simulation:
	SaveManager.use_test_directory()
	# 历史通行权只通过真实旧档解码导入隔离空槽，不给活跃会话凭空加权限。
	var seed_world := Simulation.new()
	seed_world.setup(ConfigLoader.load_level_config(0, SEED))
	if not HistoryFixture.legacy_fixture_access(seed_world, 2) \
			or not seed_world.submit({"type": &"set_guide", "payload": {"world_seed": SEED, "enabled": true}}).ok \
			or not SaveManager.save(seed_world):
		return null
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok:
		return null
	var sim: Simulation = opened.simulation
	sim.state.industry.discovered["factory_kit"] = true
	sim.state.industry.products[KIT] = kits
	sim.state.industry.coins = coins
	return sim


func _construct(sim: Simulation, point: Vector2) -> bool:
	return point.is_finite() and _action(sim, {"action": "build", "position": point, "kit": KIT})


func _pair() -> Array:
	return [FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)),
		FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP))]


func _deny(sim: Simulation, payload: Dictionary, code := &"quote_changed") -> bool:
	var before := sim.snapshot()
	var aux := sim.state.auxiliary
	var serial := aux._revision.duplicate()
	var holds := sim.state._reservations.keys()
	var pending := aux._pending.duplicate()
	var denied := _send(sim, payload)
	return not denied.ok and denied.code == code and denied.events.is_empty() and denied.data.is_empty() \
		and sim.snapshot() == before and aux._revision == serial \
		and sim.state._reservations.keys() == holds and aux._pending == pending


func _blocked(sim: Simulation, reason: StringName, payload := REQ) -> bool:
	# 没有旧票时仅尝试无票请求，不构造新签名。
	return _deny(sim, payload) and _quote(sim).is_empty() \
		and _row(sim).get("retire_reason") == reason and _row(sim).get("retire_quote", {}).is_empty()


func _without(before: Dictionary, level: String) -> Dictionary:
	var expected := before.duplicate(true)
	expected.auxiliaries.sites.erase(level)
	if expected.auxiliaries.sites.is_empty():
		expected.erase("auxiliaries")
	return expected


func _open_and_remove() -> void:
	var sim := _built(1, true)
	if not _check("正式建台后有待处理货物，仓与精炼站共存", sim != null and _row(sim).input == 1):
		return
	_check("断线却有入料必须拒绝拆台", _blocked(sim, &"processing"))
	if not _check("停电时真实未完成批次仍留一件与 60 步", sim.submit({"type": "set_power",
			"payload": {"source_id": "starter", "enabled": false}}).ok):
		return
	sim.advance_to(1)
	_check("断电在制不可拆，真实剩余时间不动", _row(sim).remaining == 60 and _blocked(sim, &"processing"))
	if not _check("恢复供电后正常完工", sim.submit({"type": "set_power",
			"payload": {"source_id": "starter", "enabled": true}}).ok):
		return
	sim.advance_to(61)
	_check("唯有出料时也须先领取", _row(sim).output == {"organic": 2} and _blocked(sim, &"output"))
	if not _check("现场从台口实际领出两份成品", _action(sim, {"action": "collect"})
			and sim.state.material_count("organic") == 2 and _row(sim).used == 0):
		return
	var w := sim.state
	var row := _row(sim)
	var here: Vector2 = row.position
	w.robot.pos = w.facilities.values()[0].pos + Vector2.DOWN
	var before := sim.snapshot()
	var q := _quote(sim)
	if not _check("无线空台可拆：已离台口，统一查询、面板与领域给出同一份报价", q.get("action") == "retire"
			and not _row(sim).within_range and q == _row(sim).retire_quote
			and q == sim.query({"kind": "industry", "auxiliary": true}).auxiliary.retire_quote
			and q == w.auxiliary.quote(w, sim.map, REQ) and before == sim.snapshot()):
		return
	sim.advance_to(w.tick + 30)
	_check("前台读单一秒，不因普通走时丢报价", _quote(sim) == q and _row(sim).retire_quote == q)
	before = sim.snapshot()
	var s: Dictionary = w.auxiliary._sites["1"]
	_check("无成本报价指向确切区域、台址、台口、品质、建造时刻和零退款", q.size() == 12
		and q.world_seed == SEED and q.level_id == 1 and q.facility_id == row.id and q.position == here
		and q.port == Sites.port(here) and q.kit == KIT and q.built_tick == s.built_tick
		and q.policy == "no_refund" and is_same(q.refund_coins, 0) and is_same(q.refund_kits, 0)
		and q.quote_id is String and q.quote_id.length() == 64 and not Sites.validate_field(w, sim.map, here))
	var invalid := _quote(sim, {"action": "retire", "position": here}).is_empty() \
		and _quote(sim, {"action": "retire", "facility_id": row.id}).is_empty()
	for changes in [{"position": here + Vector2.RIGHT}, {"port": q.position}, {"facility_id": "other"},
			{"kit": "factory_kit/4"}, {"built_tick": int(q.built_tick) + 1}, {"level_id": 2}, {"world_seed": 2},
			{"policy": "refund"}, {"refund_kits": 1}, {"refund_coins": 0.0}, {"extra": false}, {"quote_id": "old"}]:
		var differs: bool = changes.keys().any(func(k): return not q.has(k) or not is_same(changes[k], q[k]))
		invalid = differs and _deny(sim, q.merged(changes, true)) and invalid
	_check("请求仅接受 action，订单字段、类型、签名与站址重验", invalid and before == sim.snapshot())
	var src := {"tangled_net": 1}
	var held := w.reserve_batch(src, s)
	_check("真实预留票占台位，库存看似空也须拒绝旧单", held.ticket > 0 and _blocked(sim, &"reserved", q)
		and w._reservations.has(held.ticket) and src == {"tangled_net": 1})
	w.cancel_batch(held.ticket)
	if not _check("先保存有台的原样快照，解除预留后报价仍有效", _quote(sim) == q and SaveManager.save(sim)):
		return
	var r := _send(sim, q)
	var expected := _without(before, "1")
	var data := {"facility_id": row.id, "level_id": 1, "position": here, "kit": KIT,
		"refund_coins": 0, "refund_kits": 0}
	if not _check("一条退台回执，唯一本区记录被删除，存档其余字段皆保持", r.ok
			and r.events == [{"type": &"auxiliary_retired", "tick": w.tick, "payload": data}]
			and r.data == data and sim.snapshot() == expected):
		return
	_check("释放原楼和台口，仍无备用套件，不可免费重建", w.auxiliary.position_for(1) == Vector2.INF
		and _row(sim).port == Vector2.INF and Sites.validate_field(w, sim.map, here)
		and _quote(sim, {"action": "build", "position": here, "kit": KIT}).is_empty() and _deny(sim, q))
	if not _check("退台写盘成功，主档使用当前格式且无显式空辅助账", SaveManager.save(sim)
			and SaveManager._read(1, SaveManager.SAVE).schema_version == WorldState.SCHEMA_VERSION
			and FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE)).count("\"schema_version\":%d," % WorldState.SCHEMA_VERSION) == 1
			and not SaveManager._read(1, SaveManager.SAVE).has("auxiliaries")):
		return
	var reopen := SaveManager.start_slot(1, "continue")
	_check("正式重开保持原址可用与持久字段，不接受旧退台单", reopen.ok and reopen.simulation.snapshot() == expected
		and _deny(reopen.simulation, q) and Sites.validate_field(reopen.simulation.state, reopen.simulation.map, here))


func _same_tick() -> void:
	var sim := _fresh(3, 400)
	if not _check("同 tick 夹具通过正常建台消耗一件套件", sim != null and _construct(sim, _at(sim))):
		return
	var w := sim.state
	var original := _row(sim)
	var point: Vector2 = original.position
	var q := _quote(sim)
	if not _check("空台两向均未接线，可单独签物理退役", q.get("action") == "retire" \
			and not original.link.quote.is_empty() and original.link.path.size() > 1):
		return
	var n: int = w.industry.products[KIT]
	if not _check("原址同品质同一步重建另付套件，不继承旧记录", _send(sim, q).ok
			and _construct(sim, point) and w.industry.products[KIT] == n - 1
			and _row(sim).id == original.id and _row(sim).kit == original.kit and _row(sim).used == 0):
		return
	var fresh := _quote(sim)
	_check("重建保留既有 ID 策略，旧退台及接线单都失效", fresh.get("built_tick") == q.built_tick
		and fresh.get("quote_id") != q.quote_id and _deny(sim, q) and _deny(sim, original.link.quote))
	if not _check("读档后可给同一空台重新签单，原报价已失效", SaveManager.save(sim)):
		return
	var opened := SaveManager.start_slot(1, "continue")
	if not _check("同址同品质冷重开，签名仍绑定新的世界", opened.ok and _deny(opened.simulation, fresh)
			and _quote(opened.simulation).get("quote_id") != fresh.quote_id):
		return
	sim = opened.simulation
	w = sim.state
	fresh = _quote(sim)
	var before := sim.snapshot()
	var disk := _pair()
	var failure := SaveManager.path(SaveManager.TEMP)
	if not _check("写盘失败夹具只阻隔离档的临时文件", SaveManager.is_test_directory()
			and DirAccess.make_dir_absolute(failure) == OK):
		return
	var staged: bool = _send(sim, fresh).ok and not SaveManager.save(sim)
	var rolled: bool = staged and SaveManager.rollback_unwritten(sim, before)
	var removed := DirAccess.remove_absolute(failure) == OK
	if not _check("恢复原台及主备，回滚前的签名不再生效", rolled and removed and sim.snapshot() == before
			and _pair() == disk and _deny(sim, fresh) and _quote(sim).get("quote_id") != fresh.quote_id):
		return
	w = sim.state
	if not _check("回滚后重新签单，确认可再次退役", _action(sim, REQ)):
		return
	var moved := Vector2.INF
	for y in range(10, 40):
		for x in range(8, 45):
			var site := Vector2(x, y) + Vector2.ONE * 0.5
			if point != site and Sites.validate_auxiliary(w, sim.map, site):
				moved = site
				break
		if moved.is_finite():
			break
	if not _check("新址重建消耗最后一件套件；没有继承原线或旧库存", _construct(sim, moved)
			and w.industry.products.is_empty() and not _row(sim).link.connected and not w.auxiliary.has_buffered()):
		return
	var line: Dictionary = _row(sim).link
	# 用现场物流的独立路径入口对照新端点，不用辅助台缓存作为预期。
	var path := w.logistics.route_from(Sites.terrain(w), w.facilities.values()[0].pos, Sites.port(moved))
	_check("新线路端点、长度及费用按新址全算，不能沿用旧缓存", path.size() > 1 and line.path == path
		and line.quote.origin == path.front() and line.quote.port == path.back() and line.price == path.size() - 1
		and _deny(sim, original.link.quote))


func _empty_link_and_phase() -> void:
	var sim := _fresh(1, 400)
	if not _check("空台架设用于拆线和阶段隔离检查", sim != null and _construct(sim, _at(sim))):
		return
	var q := _quote(sim)
	if not _check("正式接线成功，线路打开却两端都空", _action(sim, {"action": "connect"})
			and _row(sim).link.feed.count == 0 and _row(sim).link.back.count == 0):
		return
	_check("即便两向空箱，已连接仍不可退役", _blocked(sim, &"connected", q))
	if not _check("暂停后仍占用专线两端", _action(sim, {"action": "pause"}) and not _row(sim).link.enabled):
		return
	_check("暂停空线也不能替代显式拆线", _blocked(sim, &"connected", q))
	var coins := sim.state.industry.coins
	var line_removed := _send(sim, _row(sim).link.remove_quote)
	_check("旧 remove 只去线、不退币，保留实际台位", line_removed.ok
		and line_removed.events[0].type == &"auxiliary_route" and line_removed.events[0].payload.action == "remove"
		and not _row(sim).link.connected and _row(sim).installed and sim.state.industry.coins == coins)
	q = _quote(sim)
	var w := sim.state
	w.tick += 1
	if not _check("无线空台进入一次真实未结算的零工位准备阶段", w.auxiliary.prepare(w) == 0
			and w.auxiliary._ready and w.auxiliary._pending.is_empty()):
		return
	_check("未结算阶段不可退役，即便没有任何线路或台内货物", _blocked(sim, &"processing", q))
	var grant := w.power.step(w, 0, 0, 0, 0, 0)
	_check("原功率阶段结清后新报价可见", grant.ok and w.auxiliary.consume(w, grant.work_units, [])
		and _quote(sim).get("action") == "retire")


func _feed_main(sim: Simulation, amount: int) -> bool:
	var w := sim.state
	var main: Dictionary = w.facilities.values()[0]
	w.robot.pos = main.pos + Vector2.DOWN
	w.add_cargo("tangled_net", amount)
	return sim.submit({"type": "unload_cargo", "payload": {"facility_id": main.id}}).ok and w.cargo.is_empty()


func _packets() -> void:
	var full := _built(24)
	if not _check("无线实箱夹具：共交二十四份废网", full != null):
		return
	full.advance_to(181)
	_check("不接线也有满箱产能堵塞，产出优先指引领取", _row(full).blocked and _row(full).used == 36
		and _row(full).input == 6 and _blocked(full, &"output"))
	# 先用满载、无电的台真实堵住入站整包，而非注入 lane.packet。
	var sim := _built(24)
	if not _check("进料堵塞夹具：实际交满二十四格", sim != null):
		return
	sim.state.industry.coins = 500
	var off := {"type": "set_power", "payload": {"source_id": "starter", "enabled": false}}
	if not _check("真实卸主场、接线并切断基础供电", sim.submit(off).ok and _feed_main(sim, 12)
			and _action(sim, {"action": "connect"})):
		return
	sim.advance_to(1)
	var line: Dictionary = _row(sim).link
	if not _check("在途废品由正式分流发车，退役和拆线均拒绝", line.feed.count == 6
			and line.feed.remaining > 0 and line.remove_quote.is_empty() and _blocked(sim, &"connected")
			and _action(sim, {"action": "pause"})):
		return
	sim.advance_to(1 + int(line.ticks))
	line = _row(sim).link
	_check("暂停中的进料到站阻塞仍保留六件及真实在制，拒绝不吞包", line.feed.blocked
		and line.feed.remaining == 0 and line.feed.count == 6 and not line.enabled
		and _row(sim).remaining == 60 and _blocked(sim, &"connected") and line.remove_quote.is_empty())
	sim = _built(12)
	if not _check("回运堵塞夹具：两端实交共二十四份废网", sim != null):
		return
	sim.state.industry.coins = 500
	if not _check("正式卸主场及付费接线", _feed_main(sim, 12) and _action(sim, {"action": "connect"})):
		return
	sim.advance_to(60)
	line = _row(sim).link
	_check("第一份回运确实发车，途中同样不能拆", line.back.remaining > 0 and line.back.count == 6
		and _blocked(sim, &"connected"))
	sim.advance_to(1800)
	line = _row(sim).link
	_check("回运至满仓剩零步仍在途，旧拆线与物理拆台都不可用", line.back.blocked
		and line.back.remaining == 0 and line.back.count == 6 and line.remove_quote.is_empty()
		and _blocked(sim, &"connected") and _action(sim, {"action": "pause"}) \
		and _row(sim).link.back.count == 6 and _blocked(sim, &"connected"))


func _remote_site() -> void:
	var sim := _fresh(2, 500)
	if not _check("跨区夹具：原区独立台、在料及连接均由正规操作建立", sim != null
			and _construct(sim, _at(sim)) and _action(sim, {"action": "connect"})):
		return
	sim.state.robot.pos = _row(sim).port
	if not _check("原区开始加工，转场后有活跃远区端点", _supply(sim, 6) and _move(sim, 2)
			and sim._remote.running.has("1") and _construct(sim, _at(sim))):
		return
	var before := sim.snapshot()
	var q := _quote(sim)
	if not _check("只退役二区，一区工位、线路、待处理件和远端点保持原样", q.get("level_id") == 2
			and _send(sim, q).ok and sim.snapshot() == _without(before, "2") and sim._remote.running.has("1")
			and sim.state.auxiliary.connected_levels() == ["1"] and SaveManager.save(sim)):
		return
	var settled := _cold(20)
	if not _check("继续新会话，真实远区加工和回运过盘，二区不会复现", settled.phase == &"done"
			and settled.simulation.snapshot().auxiliaries.sites.keys() == ["1"]
			and settled.simulation.snapshot().regions["1"].facilities[0].output == {"organic": 12}):
		return
	var resumed: Simulation = settled.simulation
	_check("回一区的老台仍存在，二区旧退台不能作用于一区", _move(resumed, 1)
		and _row(resumed).installed and _row(resumed).link.connected and _deny(resumed, q))


func _init() -> void:
	_open_and_remove()
	_same_tick()
	_empty_link_and_phase()
	_packets()
	_remote_site()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
