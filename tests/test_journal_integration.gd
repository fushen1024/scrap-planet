extends SceneTree

## 只在隔离目录用真实指令和模拟时钟验证事件边界；库存是合成夹具，不冒充玩家流程。
const Fixture := preload("res://tests/test_planet_integration.gd")
const SEED := 38157
const HAUL := "salvage_union"
const EMPTY := {"version": 1, "world_seed": SEED, "guide_enabled": false, "entries": {}, "first_mask": 0}
const EXPECTED := 36
var passed := 0
var failed := 0
var sim: Simulation


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _new() -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))


func _cmd(action: String, payload: Dictionary) -> Dictionary:
	return sim.submit({"type": action, "payload": payload})


func _view() -> Dictionary:
	return sim.query({"kind": "journal"})


func _reject(data: Dictionary, expected := &"invalid_save") -> bool:
	var original := sim.snapshot()
	var result := sim.restore(data)
	return not result.ok and result.code == expected and not result.events and sim.snapshot() == original


## v21 有星球档案却还没有里程碑与 v42 探索字段；沿用当时按区配置的容量。
static func legacy_v21_without_journal(raw: Dictionary) -> Dictionary:
	var old := raw.duplicate(true)
	var land := ConfigLoader.load_level_config(int(old.level_id) - 1, int(old.world_seed))
	if not SaveManager.is_test_directory() or land.is_empty() or old.has("world_size"):
		return {}
	old.schema_version = 21
	for field in ["journal", "recovery", "visited", "waypoints"]:
		old.erase(field)
	old.water.erase("diving")
	old.base_capacity = int(land.cargo_capacity)
	old.cargo_capacity = old.base_capacity + Simulation.Rules.CAPACITY_PER_LEVEL * int(old.upgrades.get("capacity", 0))
	return old


func _versions() -> void:
	var comparable := Fixture.legacy_fixture_access(sim, 1)
	var raw := sim.snapshot()
	var missing := raw.duplicate(true)
	missing.erase("journal")
	_check("v22 缺必填账、显式空值不接受", comparable and _reject(missing) and _reject(raw.merged({"journal": null}, true)))
	var future := raw.duplicate(true)
	future.journal.version = 2
	_check("单独未来历程版本锁档", _reject(future, &"unsupported_save_version"))
	var old := legacy_v21_without_journal(raw)
	_check("v21 无历程默认关闭，显式默认空账经 JSON 可回读", sim.restore(old).ok and sim.snapshot().journal == EMPTY
		and sim.restore(JSON.parse_string(JSON.stringify(old.merged({"journal": EMPTY}), "", true, true))).ok)
	_check("旧档显式 null、伪造教学开启、错种子均不接受", _reject(old.merged({"journal": null}))
		and _reject(old.merged({"journal": EMPTY.merged({"guide_enabled": true}, true)}))
		and _reject(raw.merged({"journal": EMPTY.merged({"world_seed": SEED + 1}, true)}, true)))
	var modified := _view()
	modified.guide_enabled = true
	modified.entries["manual_sale"] = {"tick": 0}
	modified.abilities.clear()
	_check("空档查看和修改副本不产生实绩", sim.snapshot() == raw and _view().entries.is_empty()
		and not _view().guide_enabled and _view().world_seed == SEED)
	var valid := {"world_seed": SEED, "enabled": true}
	var failed_safely := true
	for payload in [{"world_seed": true, "enabled": true}, {"enabled": true}, valid.merged({"world_seed": SEED + 1}, true),
			valid.merged({"enabled": 1}, true), valid.merged({"enabled": "true"}, true), valid.merged({"other": 1})]:
		var rejected := _cmd("set_guide", payload)
		failed_safely = failed_safely and not rejected.ok and rejected.events.is_empty() and sim.snapshot() == raw
	_check("跨世界、缺键、多键及非布尔开关不改档", failed_safely)
	var enabled := _cmd("set_guide", valid)
	var toggled := raw.duplicate(true)
	toggled.journal.guide_enabled = true
	_check("开启只改教学，不发成就事件；重复确认无效", enabled.ok and enabled.events.size() == 1
		and enabled.events[0].type == &"guide_changed" and enabled.events[0].payload.enabled
		and not _cmd("set_guide", valid).ok and _view().guide_enabled and sim.snapshot() == toggled)
	_check("手动折叠在重开后保留", _cmd("set_guide", {"world_seed": SEED, "enabled": false}).ok
		and sim.restore(sim.snapshot()).ok and sim.snapshot() == raw and not _view().guide_enabled)


func _quote() -> Dictionary:
	return sim.query({"kind": "merchant_quote", "merchant_id": HAUL, "id": "metal", "quantity": 1})


func _commands() -> void:
	_new()
	if not Fixture.legacy_fixture_access(sim, 2):
		return
	sim.state.add_materials({"metal": 9, "plastic": 2})
	var quote := _quote()
	var raw := sim.snapshot()
	_check("无效交易不会先盖章", not _cmd("merchant_sale", quote.merged({"price": 0}, true)).ok and sim.snapshot() == raw)
	var receipt := _cmd("merchant_sale", quote)
	var entry: Dictionary = _view().entries.get("manual_sale", {})
	if not _check("关闭教学也记真实首卖；保留单回执和全球坐标", receipt.ok and receipt.events.size() == 1
			and receipt.events[0].type == &"traded" and entry.get("tick") == 0 and entry.get("level_id") == 0):
		return
	var initial := sim.snapshot()
	entry.tick = 33
	receipt.events[0].tick = 99
	_check("修改回执或查询记录均不影响真实首卖", sim.snapshot() == initial and _view().entries.manual_sale.tick == 0)
	sim.advance_to(2)
	_check("晚一笔不覆盖首次，也不从逐步队列重发", _cmd("merchant_sale", _quote()).ok
		and sim.advance_to(3).is_empty() and sim.snapshot().journal == initial.journal)
	var order := sim.query({"kind": "merchant_order_quote", "merchant_id": HAUL})
	var done := _cmd("merchant_order", order)
	_check("订单另记一条；拒绝重放不增加回执", done.ok and done.events.size() == 1
		and _view().entries.get("order", {}).get("tick") == 3 and not _cmd("merchant_order", order).ok)
	var previous: Object = sim.state.get("journal")
	var shared: Dictionary = sim.snapshot().journal
	if not _check("切区沿用同一全局历程，无区域重复账", sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok
			and sim.state.get("journal") == previous and sim.snapshot().journal == shared and not sim.snapshot().regions["1"].has("journal")):
		return
	var crossed := sim.snapshot()
	var nested := crossed.duplicate(true)
	nested.regions["1"].journal = EMPTY
	var clean_legacy := legacy_v21_without_journal(crossed)
	_check("拒绝分区账与旧版夹带非空新账", _reject(nested) and Simulation.new().restore(clean_legacy).ok
		and _reject(clean_legacy.merged({"journal": crossed.journal})))
	var adjacent := sim.query({"kind": "neighbor", "id": 1})
	if _check("可从邻区预览首区", adjacent.has("simulation")):
		var preview: Simulation = adjacent.simulation
		_check("邻区无历程视图、无开关，不会写主世界", preview.query({"kind": "journal"}).is_empty()
			and not preview.submit({"type": "set_guide", "payload": {"world_seed": SEED, "enabled": true}}).ok
			and sim.snapshot() == crossed)
	_check("重开保留完整历史但换独立实例", sim.restore(JSON.parse_string(JSON.stringify(crossed, "", true, true))).ok
		and sim.state.get("journal") != previous and sim.snapshot() == crossed)
	var rejected := true
	for invalid in [{"tick": 4}, {"level_id": 22}, {"visited_mask": 1 << 21}, {"cleared_mask": true}]:
		var wrong := crossed.duplicate(true)
		wrong.journal.entries.order.merge(invalid, true)
		rejected = rejected and _reject(wrong)
	_check("拒绝晚于当前步的章、假坐标、越界位与布尔掩码", rejected)


func _auto() -> void:
	_new()
	sim.state.add_materials({"metal": 6})
	var rule := {"world_seed": SEED, "id": "metal", "enabled": true, "min_price": 5, "keep": 1, "priority": HAUL}
	if not _check("设自动规则并非成交", _cmd("set_auto_sale", rule).ok and _view().entries.is_empty()):
		return
	var start := sim.snapshot()
	var events := sim.advance_to(150)
	var reference := sim.snapshot()
	if not _check("在线第 150 步自动成交，不冒充手卖", events.size() == 1 and events[0].type == &"traded"
			and reference.journal.entries.size() == 1 and reference.journal.entries.get("auto_sale", {}).get("tick") == 150):
		return
	sim.restore(start)
	var idle := sim._advance_idle(0, 150)
	_check("离线待机交易边界同章同价同事件", idle.ok and idle.events == events and sim.snapshot().journal == reference.journal
		and sim.state.industry.coins == reference.industry.coins)
	sim.restore(start)
	var early := sim._advance_idle(0, 145)
	if not _check("提前 5 步无成交无实绩", early.ok and early.events.is_empty() and _view().entries.is_empty()):
		return
	var active := sim._advance_automation(145, 153)
	_check("离线逐步切片只看本步新事件，不把首达记在片尾", active.ok and active.events == events
		and sim.snapshot().journal == reference.journal and _view().entries.auto_sale.tick == 150)
	_new()
	var pos: Vector2 = sim.state.wastes.values()[0].pos
	sim.state.robot.pos = pos
	var before := sim.snapshot()
	_check("离线不代玩家吸附，不给拾取章", sim._advance_automation(0, 2).ok and _view().entries.is_empty())
	sim.restore(before)
	var pickups := sim.advance_to(1)
	var row: Dictionary = _view().entries.get("waste_collected", {})
	_check("在线同格多件按首步和当地记一次，无额外事件", not pickups.is_empty() and row.get("level_id") == 1
		and row.get("tick") == 1 and _view().entries.size() == 1 and pickups.all(func(e): return e.type == &"waste_collected"))


func _remote() -> void:
	_new()
	if not Fixture.legacy_fixture_access(sim, 2):
		return
	var f: Dictionary = sim.state.facilities.values()[0]
	f.input = {"crushed_can": 1}
	sim.state.add_device("dev_0", f.pos, 4)
	if not _check("首区驻留机暂停并转入第二区", _cmd("device", {"action": "station", "id": "dev_0"}).ok
			and _cmd("device", {"action": "pause", "id": "dev_0"}).ok
			and sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok):
		return
	var before := sim.snapshot()
	_check("异区有驻留机，仅拥有能力，不倒推制造章", sim.state.devices.is_empty() and _view().abilities.mechanics
		and _view().entries.is_empty() and sim.snapshot() == before)
	var early := sim._advance_automation(0, 30)
	var slice := sim._advance_automation(30, 62)
	var remote: Dictionary = _view().entries.get("batch_completed", {})
	_check("离线远区回收归属于首区，非当前区或片尾", early.ok and slice.ok and slice.events.size() == 1
		and slice.events[0].type == &"batch_completed" and slice.events[0].payload.level_id == 1
		and remote == {"tick": 60, "level_id": 1, "visited_mask": 3, "cleared_mask": 0})
	var after := sim.snapshot()
	_check("重开后远区资格与轻量提示保留，无完整档案拷贝", sim.restore(after).ok and _view().abilities.mechanics
		and sim.query({"kind": "guide"}) == {"world_seed": SEED, "guide_enabled": false, "earned": ["batch_completed"]})
	_check("同档在线同一批只记同一首步", sim.restore(before).ok and sim.advance_to(62) == slice.events
		and sim.snapshot().journal == after.journal)


func _legacy_archive() -> void:
	sim = Fixture.near_end("filter")
	if not _check("真实二十区待治理夹具", sim != null):
		return
	var quote := sim.query({"kind": "remediation_quote", "filter": "filter/0"})
	var result := _cmd("install_filter", quote)
	var old := sim.snapshot()
	_check("治理和首通回执数不变，记录首个真实工业区", result.ok and result.events.size() == 2
		and result.events[1].type == &"planet_restored" and _view().entries.get("filter_installed", {}).get("level_id") == 3)
	old = legacy_v21_without_journal(old)
	var previous: Dictionary = old.planet.archive
	_check("旧版真实首通归档仍可查看，不强制教学或追补成就", sim.restore(old).ok
		and sim.snapshot().journal == EMPTY and _view().archive == previous and not previous.is_empty())
	_view().archive.clear()
	_check("历史只读，首通不重发", sim.query({"kind": "planet_archive"}) == previous and _view().archive == previous
		and sim.advance_to(1).all(func(e): return e.type != &"planet_restored") and _view().entries.is_empty())


func _init() -> void:
	SaveManager.use_test_directory()
	_new()
	var raw := sim.snapshot()
	if _check("新格式有唯一世界历程；内核独立建档不强制开教程", raw.schema_version == WorldState.SCHEMA_VERSION
			and raw.schema_version >= 22 and raw.get("journal") == EMPTY):
		_versions()
		_commands()
		_auto()
		_remote()
		_legacy_archive()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if passed == EXPECTED and failed == 0 else 1)
