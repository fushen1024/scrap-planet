extends SceneTree

## 真实旧档为 L（8911584）test_refinery_journey 无注资旅程，38157，28299 步，测试时钟。
## 只在隔离目录复制。西水首达的独立边界测试另用 near_end 夹具，不作为旅程证据。
const Legacy := "res://tests/fixtures/kelp_v25.json"
const Digest := "44730425bd9af70a83ec61ded792d4d02432df98690c96c687341958c710bf49"
const Fixture := preload("res://tests/test_planet_integration.gd")
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const SEED := 38157
const START := 1700000000
const KELP := "kelp_biomass"
const VERSION := WorldState.SCHEMA_VERSION
const WEST := "west_water"
const EXPECTED := 35
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _reject(sim: Simulation, raw: Dictionary, expected := &"invalid_save") -> bool:
	var original := sim.snapshot()
	var denied := sim.restore(raw)
	if denied.ok:
		sim.restore(original)
		return false
	return denied.code == expected and denied.events.is_empty() and sim.snapshot() == original


func _added(raw: Dictionary, quantity: Variant) -> Dictionary:
	var changed := raw.duplicate(true)
	changed.materials.append({"id": KELP, "quantity": quantity})
	return changed


func _settle(seconds: int) -> Dictionary:
	var job := Settlement.new()
	var result := job.begin(1, START + seconds)
	for frame in 200:
		if result.phase != &"running":
			break
		result = job.pump()
	return result


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_legacy()
	_guards()
	_ending()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == EXPECTED else 1)


func _legacy() -> void:
	var path := SaveManager.path(SaveManager.SAVE)
	if not _check("只复制真正 v25 在途测试档，逐字校验", FileAccess.get_sha256(Legacy) == Digest
			and DirAccess.copy_absolute(ProjectSettings.globalize_path(Legacy), ProjectSettings.globalize_path(path)) == OK
			and FileAccess.get_sha256(path) == Digest):
		return
	var before := SaveManager._read(1, SaveManager.SAVE)
	var loaded := SaveManager.start_slot(1, "continue")
	if not _check("v25 首岸旧档不经备份恢复", before.schema_version == 25 and loaded.ok and not SaveManager.recovered):
		return
	var sim: Simulation = loaded.simulation
	var line := sim.query({"kind": "refinery"})
	_check("升级至 v26 或更新，不增藻料或丢失运输进度", VERSION >= 26 and sim.snapshot().schema_version == VERSION
		and sim.state.tick == 28299
		and sim.state.world_seed == SEED and sim.state.industry.coins == 8 and not sim.state.materials.has(KELP)
		and line.remaining == 15 and line.packet == 3 and sim.state.material_count("bio_resin") == 6)
	_check("v25 连显式零藻料也不收", _reject(sim, _added(before, 0)) and _reject(sim, _added(before, 1)))
	_check("无潜水、清场和西水种群的 v26 档也不能带藻料", _reject(sim, _added(before.merged({"schema_version": 26}, true), 1)))
	_check("未知的下一版本仍受未来档保护", _reject(sim, before.merged({"schema_version": SaveManager.Migration.SWEEPER_SCHEMA + 1}, true),
		&"unsupported_save_version"))
	var continued := _settle(1)
	if not _check("离线三十步旧车只送一次，不能计为采收或卖货", continued.phase == &"done"
			and continued.report.refinery_deliveries == 1 and continued.report.harvested == 0 and continued.report.sold == 0):
		return
	var current := SaveManager._read(1, SaveManager.SAVE)
	_check("迁移原子写回当前版本后树脂九、纤维九，无新藻料", current.schema_version == VERSION and current.tick == 28329
		and continued.simulation.state.material_count("bio_resin") == 9
		and continued.simulation.state.material_count("plant_fiber") == 9 and not continued.simulation.state.materials.has(KELP))
	_check("旧输入原件不变，同刻续档不重报", FileAccess.get_sha256(Legacy) == Digest and _settle(1).report.is_empty())

func _visit(sim: Simulation, level: int) -> bool:
	return sim.load_level(ConfigLoader.load_level_config(level - 1, SEED)).ok


func _counts(sim: Simulation) -> int:
	return sim.state.ecology.sample_counts(WEST, sim.state.tick).get("coastal_kelp", 0)


func _introduce(sim: Simulation, species: String, n: int) -> bool:
	var args := {"world_seed": SEED, "level_id": 1, "zone": WEST, "species": species, "quantity": n}
	return sim.submit({"type": "buy_specimen", "payload": args}).ok and \
		sim.submit({"type": "introduce_species", "payload": args}).ok


func _cut(sim: Simulation) -> bool:
	# 仅设置位置，必须是实际近海目标；报价、收割、种群和库存均走权威命令。
	var view := sim.query({"kind": "kelp"})
	if not view.get("target") is Vector2 or not view.target.is_finite() or view.target.x >= 0:
		return false
	sim.state.robot.pos = view.target
	var quote: Dictionary = sim.query({"kind": "kelp"}).get("quote", {})
	return not quote.is_empty() and sim.submit({"type": "harvest_kelp", "payload": quote}).ok


func _ready(sim: Simulation, leave_one := false, plant := true) -> bool:
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	sim.state.industry.coins = 400
	sim.state.add_materials({"metal": 17, "plastic": 11, "organic": 4})
	for module in ["float", "dive"]:
		if not sim.submit({"type": "water_module", "payload": {"module": module}}).ok:
			return false
	for key in sim.state.water.finds:
		if leave_one and sim.state.water.taken.size() + 1 == sim.state.water.finds.size():
			break
		sim.state.water.taken[key] = true
	if not sim.state.ecology.advance(sim.state, {}):
		return false
	return not plant or (_introduce(sim, "coastal_kelp", 8) and _introduce(sim, "floating_leaf", 4)
		and _introduce(sim, "reef_fish", 4))


## 合成旧地理夹具只转换存档形状，保留实物、种群和首通记录；实际旧档原件另有 SHA 校验。
func _legacy_shape(data: Dictionary, version: int, access: int) -> Dictionary:
	var old := data.duplicate(true)
	old.schema_version = version
	old.unlocked_level = access
	old.erase("visited")
	old.erase("waypoints")
	old.water.erase("diving")
	return old


func _guards() -> void:
	var sim := Simulation.new()
	if not _check("西水完成装备、清单及三种投放后首次真实采收", _ready(sim) and _cut(sim)
			and sim.state.material_count(KELP) == 1 and _counts(sim) == 7):
		return
	var good := _legacy_shape(sim.snapshot(), 26, 2)  # 首个支持藻料版本与旧通行资格。
	var row: Dictionary = good.materials.back()
	if not _check("仅写普通材料行，不存报价和交易令牌", row == {"id": KELP, "quantity": 1}
			and sim.restore(JSON.parse_string(JSON.stringify(good, "", true, true))).ok
			and sim.query({"kind": "visited"}) == {1: true}
			and sim.query({"kind": "waypoints"}) == {1: true, 2: true}):
		return
	_check("已达西水条件仍不允许把新料带回旧档", _reject(sim, good.merged({"schema_version": 25}, true)))
	var clean := good.duplicate(true)
	clean.materials.pop_back()
	var malformed := true
	for n in [0, -1, 0.5, 2147483648, INF, NAN, false, "1", null]:
		malformed = _reject(sim, _added(clean, n)) and malformed
	_check("零件、负数、分数、越界、非有限值与异型藻料无效", malformed)
	var extra := good.duplicate(true)
	extra.materials.back().price = 99
	_check("重复行和虚构价格不能注入", _reject(sim, _added(good, 1)) and _reject(sim, extra))
	var check := Simulation.new()
	# 重新构造尚未全清的真实引种收据；不能删掉已经在日志盖章的水货。
	var alternate := Simulation.new()
	var short := {}
	_check("仅差一件原生水货：同一世界可读，无权携藻", _ready(alternate, true)
		and check.restore(alternate.snapshot()).ok and _reject(sim, _added(alternate.snapshot(), 1)))
	for species in ["coastal_kelp", "floating_leaf", "reef_fish"]:
		short = clean.duplicate(true)
		short.ecology.plots[WEST].populations[species] = 5 if species == "coastal_kelp" else 3
		_check("保护线以下不得带藻：" + species, check.restore(short).ok and _reject(sim, _added(short, 1)))
	alternate = Simulation.new()
	_check("全清水货但西域未引种不能持有藻料", _ready(alternate, false, false)
		and check.restore(alternate.snapshot()).ok and _reject(sim, _added(alternate.snapshot(), 1)))
	short = alternate.snapshot()
	short.water.equipment = 1
	_check("浅水模块不能冒充已潜水", _reject(sim, _added(short, 1)))
	if not _check("携藻离开首区后仍可重开，不能异地采收", _visit(sim, 2) and sim.restore(sim.snapshot()).ok
			and sim.state.level_id == 2 and sim.state.material_count(KELP) == 1 and not _cut(sim)):
		return
	var nested := sim.snapshot()
	nested.regions["1"].materials = [{"id": KELP, "quantity": 1}]
	_check("分区无权单独保存藻料", _reject(sim, nested))
	if not _check("返回首区再取手卖报价", _visit(sim, 1) and not sim.query({"kind": "kelp"}).sale_offer.quote.is_empty()):
		return
	var stale: Dictionary = sim.query({"kind": "kelp"}).sale_offer.quote
	_check("同刻读档使未成交旧报价失效", sim.restore(sim.snapshot()).ok
		and not sim.submit({"type": "merchant_sale", "payload": stale}).ok and sim.state.material_count(KELP) == 1)
	var fresh: Dictionary = sim.query({"kind": "kelp"}).sale_offer.quote
	_check("售罄删除材料键，空账可重开", sim.submit({"type": "merchant_sale", "payload": fresh}).ok
		and not sim.state.materials.has(KELP) and sim.restore(sim.snapshot()).ok and not sim.state.materials.has(KELP))


func _ending() -> void:
	SaveManager.use_test_directory()
	var source := Fixture.near_end("filter")
	if not _check("真实 20 区临界夹具在首达前将藻床补至 12", source != null and _visit(source, 1)
			and _introduce(source, "coastal_kelp", 6) and _counts(source) == 12 and _visit(source, 16)
			and SaveManager.save(source)):
		return
	var opened := SaveManager.start_slot(1, "continue")
	if not _check("临界态从真实测试槽激活", opened.ok):
		return
	var sim: Simulation = opened.simulation
	var quote := sim.query({"kind": "remediation_quote", "filter": "filter/0"})
	var result := sim.submit({"type": "install_filter", "payload": quote})
	var events: Array = result.events.filter(func(e): return e.type == &"planet_restored")
	if not _check("最后滤芯只触发一次真实首通", result.ok and events.size() == 1):
		return
	var receipt := SaveManager.confirm_ending(sim, events[0])
	if not _check("已落盘首通记录 12 株西水海藻", receipt.ok and receipt.archive.regions[WEST].populations.coastal_kelp == 12):
		return
	var ok := _visit(sim, 1)
	for i in 6:
		ok = ok and _cut(sim)
	if not _check("采六留六，首通状态与 12 株原档不变", ok and _counts(sim) == 6 and sim.state.material_count(KELP) == 6
			and sim.query({"kind": "planet"}).complete and sim.query({"kind": "planet_archive"}) == receipt.archive
			and SaveManager.save(sim)):
		return
	var raw := sim.snapshot()
	var false_archive := raw.duplicate(true)
	false_archive.planet.archive.regions[WEST].populations.coastal_kelp = 13
	_check("历史上限仍为12，旧版没有西水采后回落特权", _reject(sim, false_archive)
		and _reject(sim, _legacy_shape(_without_stock(raw), 25, 20)))
	var reopened := _settle(0)
	if not _check("同刻重开不重播，仍为西水六株与六份实物", reopened.phase == &"done" and reopened.archive.is_empty()
			and _counts(reopened.simulation) == 6 and reopened.simulation.state.material_count(KELP) == 6
			and reopened.simulation.query({"kind": "planet_archive"}) == receipt.archive):
		return
	var before := sim.state.industry.coins
	var sixty := _settle(60)
	if not _check("离线两轮自然生长：六到八，未采未卖", sixty.phase == &"done" and sixty.archive.is_empty()
			and _counts(sixty.simulation) == 8 and sixty.simulation.state.material_count(KELP) == 6
			and sixty.simulation.state.industry.coins == before and sixty.simulation.state.robot.pos == sim.state.robot.pos):
		return
	_check("离线报告不冒认手动产出与手卖", sixty.report.harvested == 0 and sixty.report.sold == 0
		and sixty.report.coin_delta == 0 and not sixty.report.material_delta.has(KELP))
	var again := _settle(60)
	_check("再次打开不补采、不重报、100% 及首通历史仍可读", again.phase == &"done" and again.report.is_empty()
		and again.archive.is_empty() and _counts(again.simulation) == 8 and again.simulation.state.material_count(KELP) == 6
		and again.simulation.query({"kind": "planet"}).complete
		and again.simulation.query({"kind": "planet_archive"}) == receipt.archive)


func _without_stock(data: Dictionary) -> Dictionary:
	var out := data.duplicate(true)
	out.materials = out.materials.filter(func(row): return row.id != KELP)
	return out
