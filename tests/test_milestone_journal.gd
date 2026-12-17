extends SceneTree

## 10.2 仅测真实收据的归档边界，合成区域和时钟夹具不作为游玩进度。
const JOURNAL := "res://systems/progress/milestone_journal.gd"
const EXPECTED := 26
const WEST := 1 << 20
const Rules := preload("res://data/milestone_rules.gd")
const Fixture := preload("res://tests/test_planet_integration.gd")
const HistoryFixture := preload("res://tests/test_journal_integration.gd")
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _init() -> void:
	SaveManager.use_test_directory()
	_check("里程碑账可用", ResourceLoader.exists(JOURNAL))
	if not failed:
		_guide()
		_observe()
		_masks()
		_decode()
		_boundary()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))


func _fresh(index := 0) -> WorldState:
	var w := WorldState.new()
	w.setup(ConfigLoader.load_level_config(index))
	return w


func _guide() -> void:
	var w := _fresh()
	var j = w.get("journal")
	var start: Dictionary = j.snapshot()
	_check("尚未正式选新档时不抢教学", start == {"version": 1, "world_seed": w.world_seed,
			"guide_enabled": false, "entries": {}, "first_mask": 0})
	var good := {"world_seed": w.world_seed, "enabled": true}
	var refused := true
	for p in [{}, good.merged({"amount": 1}), {"enabled": true, "world_seed": float(w.world_seed)},
			{"enabled": 1, "world_seed": w.world_seed}, {"enabled": true, "world_seed": w.world_seed + 1}]:
		if j.set_guide(w, p).ok or j.snapshot() != start:
			refused = false
	_check("指令严格绑定世界和绝对开关", refused and not j.set_guide(_fresh(), good).ok)
	var result: Dictionary = j.set_guide(w, good)
	_check("命令只有一条设置事件，不会发币发物或激活徽章", result.ok and result.events.size() == 1
			and result.events[0].type == &"guide_changed" and result.events[0].payload == {"enabled": true}
			and j.guide(w).guide_enabled and j.guide(w).earned.is_empty() and w.industry.coins == 0 and w.materials.is_empty())
	_check("重复开启不是切换，跳过可恢复", j.set_guide(w, good).code == &"unchanged"
			and j.set_guide(w, {"world_seed": w.world_seed, "enabled": false}).ok
			and j.snapshot() == start and j.set_guide(w, good).ok)


func _batch(w: WorldState, station := "facility_starter") -> Dictionary:
	return {"type": &"batch_completed", "tick": w.tick, "payload": {"facility_id": station, "materials": {"metal": 2}}}


func _observe() -> void:
	var w := _fresh()
	var j = w.get("journal")
	w.tick = 150
	w.materials = {"metal": 4}
	var sale: Dictionary = w.industry.trade(w, {"action": "sell", "id": "metal"})
	var setting: Dictionary = j.set_guide(w, {"world_seed": w.world_seed, "enabled": true})
	var before: Dictionary = j.snapshot()
	var ignored := [null, {}, setting.events[0], {"type": &"level_cleared", "tick": w.tick, "payload": {}},
			{"type": &"planet_restored", "tick": w.tick, "payload": {"world_seed": w.world_seed}},
			_batch(w).merged({"tick": 150.0}, true), _batch(w).merged({"tick": 149}, true),
			_batch(w).merged({"tick": 151}, true), _batch(w).merged({"payload": {}}, true)]
	j.observe(w, {}, {}, ignored)
	j.observe(w, {}, {}, sale.events, 0, true)
	_check("不从库存、引导、闸口、假档案、旧步或离线手卖推断成就", j.snapshot() == before and j.view(w).archive.is_empty())
	var events := [sale.events[0], _batch(w)]
	var unchanged := events.duplicate(true)
	j.observe(w, {}, {}, events, 1, true)
	_check("只归档新切片、允许离线批次，原事件序列不变", j.snapshot().entries.keys() == ["batch_completed"]
			and events == unchanged)
	var stamp: Dictionary = j.snapshot().entries.batch_completed
	_check("首区初始地表只标记到访，陆水分开", stamp == {"level_id": 1, "tick": 150, "visited_mask": 1, "cleared_mask": 0})
	j.set_guide(w, {"world_seed": w.world_seed, "enabled": false})
	var money := w.industry.coins
	j.observe(w, {}, {}, sale.events)
	_check("跳过引导也记真实手卖，荣誉不另给钱", j.snapshot().entries.manual_sale.level_id == 0
			and w.industry.coins == money and not j.guide(w).guide_enabled)
	w.tick += 1
	for id in w.wastes.keys():
		w.take_one_waste(id)
	j.observe(w, {}, {}, [_batch(w), _batch(w)])
	_check("跨步重复回执不能篡改已存清理缩略图", j.snapshot().entries.batch_completed == stamp and j.guide(w).earned.size() == 2)
	var query: Dictionary = j.view(w)
	query.entries.batch_completed.tick = -1
	query.archive["tick"] = 0
	var quick: Dictionary = j.guide(w)
	quick.earned.clear()
	_check("普通、快速查询都是只读副本", j.view(w).entries.batch_completed == stamp and j.guide(w).earned.size() == 2
			and j.view(w).archive.is_empty())


func _masks() -> void:
	var w := _fresh()
	w.tick = 20
	var j = w.get("journal")
	var other := _fresh(1)
	var regions := {"2": other.region_save()}
	for id in other.wastes.keys():
		other.take_one_waste(id)
	var remote := _batch(w)
	remote.payload.level_id = 2
	j.observe(w, regions, {"2": other}, [remote], 0, true)
	_check("真实远区优先于旧冻结行，指向实际生产地", j.snapshot().entries.batch_completed ==
			{"level_id": 2, "tick": 20, "visited_mask": 3, "cleared_mask": 2})
	var wet := _fresh()
	wet.tick = 22
	wet.water.equipment = WorldState.Water.DEEP
	for id in wet.water.finds:
		wet.water.taken[id] = true
	var journal = wet.get("journal")
	journal.observe(wet, {}, {}, [_batch(wet, WorldState.Water.WET)], 0, true)
	_check("西水是独立的第 21 位而非整个首区", journal.snapshot().entries.batch_completed ==
			{"level_id": 21, "tick": 22, "visited_mask": 1 | WEST, "cleared_mask": WEST})


func _decode() -> void:
	var w := _fresh()
	var j = w.get("journal")
	w.tick = 150
	j.observe(w, {}, {}, [_batch(w)])
	w.materials = {"metal": 4}
	w.tick = 151
	j.observe(w, {}, {}, w.industry.trade(w, {"action": "sell", "id": "metal"}).events)
	var sample: Dictionary = j.snapshot()
	var copy := _fresh()
	copy.tick = w.tick
	var receiver = copy.get("journal")
	_check("JSON 数字严格归一，恢复不生成领奖事件", receiver.restore(copy, JSON.parse_string(JSON.stringify(sample)), 22, {})
			and receiver.snapshot() == sample and not receiver.restore(copy, sample, 22, {}))
	var old := _fresh()
	var legacy = old.get("journal")
	_check("旧世界不追补徽章、进度或教程", legacy.restore(old, null, 21, {}) and legacy.guide(old).earned.is_empty()
			and not legacy.guide(old).guide_enabled)
	var fresh := _fresh()
	fresh.tick = 151
	var r = fresh.get("journal")
	var empty: Dictionary = r.snapshot()
	_check("旧版非空历史或新版本缺账不能混入", not r.restore(fresh, sample, 21, {}) and not r.restore(fresh, null, 22, {})
			and not r.restore(fresh, sample, WorldState.SCHEMA_VERSION + 1, {}) and r.snapshot() == empty)
	var invalid := true
	for kind in ["seed", "future", "bool", "extra", "type", "unknown", "negative", "ahead", "fraction", "visit",
			"cleared", "overflow", "global", "local", "row", "inverted"]:
		var bad := sample.duplicate(true)
		var row: Dictionary = bad.entries.batch_completed
		match kind:
			"seed": bad.world_seed += 1
			"future": bad.version = 2
			"bool": bad.guide_enabled = 1
			"extra": bad.money = 9
			"type": bad.entries = []
			"unknown": bad.entries.planet_restored = row
			"negative": row.tick = -1
			"ahead": row.tick = 152
			"fraction": row.tick = 1.99
			"visit": row.visited_mask = 2
			"cleared": row.cleared_mask = 1
			"overflow": row.visited_mask = 1 << 21
			"global": bad.entries.manual_sale.level_id = 1
			"local": row.level_id = 0
			"row": row.art = "unsafe"
			"inverted": row.visited_mask = 3
		var regions := {"2": _fresh(1).region_save()} if kind == "inverted" else {}
		if r.restore(fresh, bad, 22, regions) or r.snapshot() != empty:
			print("未拒绝的失真样本：", kind)
			invalid = false
	_check("篡改世界、时序、地块、缩略图和成就 ID 均原子拒绝", invalid)

	var forged := false
	for id in ["device_crafted", "filter_installed", "species_introduced", "manufactured", "auto_finished"]:
		var bad := sample.duplicate(true)
		var proof: Dictionary = bad.entries.batch_completed.duplicate()
		if id in ["manufactured", "auto_finished"]:
			proof.level_id = 0
		bad.entries[id] = proof
		var candidate := _fresh()
		candidate.tick = 151
		var check = candidate.get("journal")
		if check.restore(candidate, bad, 22, {}) or check.snapshot() != empty:
			print("不存在的实物证据：", id)
			forged = true
	_check("已入账不可逆成就必须有真实设备、治理站、配方或种群", not forged)
	var remote := _fresh(1)
	remote.add_device("dev_1", Vector2(32.5, 28.5), 4)
	remote.devices.dev_1.stationed = true
	var parked := {"2": remote.region_save()}
	var stamps := empty.duplicate(true)
	stamps.entries["device_crafted"] = {"level_id": 1, "tick": 150, "visited_mask": 1, "cleared_mask": 0}
	var proof_world := _fresh()
	proof_world.tick = 151
	var checked = proof_world.get("journal")
	_check("机器已异区驻留，也能核实原地制造记录", checked.restore(proof_world, stamps, 22, parked)
			and checked.snapshot() == stamps)


func _boundary() -> void:
	var sim := Fixture.near_end("filter")
	if sim == null:
		_check("真实初次通关边界夹具", false)
		return
	var before := HistoryFixture.legacy_v21_without_journal(sim.snapshot())
	var sell := {"type": "trade", "payload": {"action": "sell", "id": "metal"}}
	var built := 1 << Rules.ORDER.find("manufactured")
	var filtered := 1 << Rules.ORDER.find("filter_installed")
	var sold := 1 << Rules.ORDER.find("manual_sale")
	_check("v21 临界世界不追补，先手工制造一件", sim.restore(before).ok and sim.submit({
			"type": "manufacture", "payload": {"amounts": [2, 1, 0]}}).ok)
	var early := sim.snapshot()
	early.journal["first_mask"] = built
	_check("没有首通不可提前写入回顾", not Simulation.new().restore(early).ok)
	var done := Fixture._install(sim)
	var later := sim.submit(sell)
	var book := sim.query({"kind": "journal"})
	_check("同一步先制作、治理触发首通、再卖出：只回顾前两项", done.ok and later.ok
			and done.events[0].type == &"filter_installed" and done.events[1].type == &"planet_restored"
			and book.entries.size() == 3 and book.entries.manual_sale.tick == book.archive.tick
			and book.get("first_mask") == (built | filtered))
	var saved := sim.snapshot()
	var clone := Simulation.new()
	_check("JSON 重开固定首通事件边界；旧回执重放也不能扩大", clone.restore(JSON.parse_string(JSON.stringify(saved))).ok
			and clone.snapshot().journal == saved.journal and clone.query({"kind": "journal"}).get("first_mask") == (built | filtered))
	clone.state.journal.observe(clone.state, clone._regions, {}, done.events)
	_check("终章重复流入不追记事后交易", clone.snapshot().journal.get("first_mask") == (built | filtered))
	var legacy := HistoryFixture.legacy_v21_without_journal(saved)
	_check("真实 v21 已获终章同一步再交易只记新实绩，不倒填回顾", sim.restore(legacy).ok and sim.submit(sell).ok
			and sim.query({"kind": "journal"}).entries.keys() == ["manual_sale"]
			and sim.snapshot().journal.get("first_mask") == 0 and sim.restore(sim.snapshot()).ok
			and sim.query({"kind": "journal"}).get("first_mask") == 0)
	var invalid := true
	for mask in [true, -1, 0.1, 4096, 1, built | filtered | sold]:
		var broken := saved.duplicate(true)
		broken.journal["first_mask"] = mask
		# 该夹具的完整通关档不改时钟。最后一例在继续经营后单独检查。
		if mask is int and mask == (built | filtered | sold):
			clone.advance_to(1)
			broken = clone.snapshot()
			broken.journal["first_mask"] = mask
			broken.journal.entries.manual_sale.tick = 1
		if Simulation.new().restore(broken).ok:
			invalid = false
	_check("首通掩码拒绝越界、未持有、首通后新增或错误类型", invalid)
