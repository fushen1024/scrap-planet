extends SceneTree

## 双燃料离线事务。只在隔离目录造边界世界，初始材料、待处理料、清场和站位为夹具。
## 装机、投苗、藻材入库、制图、生产和炉料扣除均走真实命令；不从玩家目录取样。
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const Report := preload("res://systems/progress/offline_report.gd")
const Policy := preload("res://systems/progress/offline_policy.gd")
const Near := preload("res://tests/test_planet_integration.gd")
const ReportPanel := preload("res://scenes/game/offline_report_panel.gd")
const SEED := 38157
const START := 1700000000
const KELP := "kelp_biomass"
const LEGACY := "res://tests/fixtures/kelp_fuel_v27.json"
const DIGEST := "61aa0d4d94ff20dd6220e7ee76dab49c399019a5933d7278d3990dbc30821927"
const EXPECTED := 39
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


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
	SaveManager.use_test_directory()
	_guards()
	_organic()
	_mixed()
	_layout()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == EXPECTED else 1)


func _install(sim: Simulation) -> bool:
	return sim.submit({"type": "power_install", "payload": {"world_seed": SEED,
		"level_id": sim.state.level_id, "kind": "biomass"}}).ok


func _start(sim: Simulation) -> bool:
	return sim.submit({"type": "set_power", "payload": {"source_id": "starter", "enabled": false}}).ok


func _organic() -> void:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	sim.state.add_materials({"metal": 3, "plastic": 2, "organic": 1})
	sim.state.facilities.values()[0].input = {"crushed_can": 1}
	if not _check("真实装机，普通线有料且关闭基地电源", _install(sim) and _start(sim) and SaveManager.save(sim)):
		return
	var result := _settle(1)
	if not _check("首炉耗有机一份，净额另记，不按发电步数报耗量", result.phase == &"done"
			and result.report.get("fuel_used") == {"organic": 1} and result.report.material_delta == {"organic": -1}
			and result.simulation.snapshot().power.grid.fuel == {"region_01": 270}):
		return
	# 测试同一对象上新建观察窗口，不得把入窗前已消耗的燃料算进新账。
	var existing: Simulation = result.simulation
	var ledger := Report.new()
	ledger.begin(existing, Policy.plan(START + 1, START + 2, existing.state.tick))
	ledger.record([{"tick": 31, "type": &"fuel_burned", "payload": {"automatic": true, "materials": {KELP: 3}}}])
	var slice := existing._advance_automation(30, 60)
	ledger.record(slice.events)
	var next := ledger.finish(existing)
	_check("用量取同一电网的差值，不接受伪事件或窗前耗用", slice.ok and not next.is_empty() and not next.has("fuel_used"))
	var paid := _settle(2)
	_check("已付炉时继续消耗，未再点火就不再显示用料", paid.phase == &"done"
		and not paid.report.has("fuel_used") and paid.simulation.snapshot().power.grid.fuel == {"region_01": 240})


func _layout() -> void:
	var model := ReportPanel.new()
	var summary := {"credited_seconds": 1, "capped": false, "material_delta": {KELP: -1}, "product_delta": {}}
	model.show_report(summary)
	_check("海藻净变化使用材料中文名", model.rows.size() == 1 and model.rows[0].name == "海藻原料"
		and model._pages() == 1)
	summary.fuel_used = {"organic": 1, KELP: 1}
	model.show_report(summary)
	_check("点火耗材单列，不加两行重复库存", model.rows.size() == 1 and model._pages() == 2)
	summary.refined = 1
	model.show_report(summary)
	_check("库存、点火和原精炼明细各一页", model._pages() == 3 and model.report == summary)
	var labels := []
	for i in 4:
		labels.append(model._next_label())
		model.turn(1)
	_check("各页均可达、下一页菜单明确且末页回到概览", model.page == 0
		and labels == ["库存明细 >", "点火耗材 >", "精炼专线 >", "回概览"])
	summary.erase("refined")
	summary.material_delta = {}
	model.show_report(summary)
	_check("同批次收支抵销时仍能单独查看点火耗材", model._pages() == 1
		and model._next_label() == "点火耗材 >" and model.rows.is_empty())
	summary.fuel_used = {"organic": 0, KELP: 0}
	model.show_report(summary)
	_check("无实际耗材时不多出空白明细", model._pages() == 0)


func _reject(data: Dictionary) -> bool:
	var original := Simulation.new()
	original.setup(ConfigLoader.load_level_config(0, SEED))
	var before := original.snapshot()
	var result := original.restore(data)
	return not result.ok and result.code == &"invalid_save" and result.events.is_empty() and original.snapshot() == before


## 仅读这一旧地理的历史字段形状；现代到访、快移及主动潜水从不被倒写。
func _v27(data: Dictionary) -> Dictionary:
	var old := data.duplicate(true)
	old.schema_version = 27
	old.unlocked_level = 1
	old.erase("visited")
	old.erase("waypoints")
	old.water.erase("diving")
	return old


func _guards() -> void:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	sim.state.add_materials({"metal": 3, "plastic": 2, "organic": 1})
	sim.state.facilities.values()[0].input = {"crushed_can": 1}
	if not _check("普通模式先点火再选择下炉材料", _install(sim) and _start(sim)):
		return
	sim.advance_to(1)
	var raw := sim.snapshot()
	var copy := Simulation.new()
	var old := _v27(raw)
	_check("无新标签的旧有机炉保留原本余时", raw.power.grid.fuel == {"region_01": 299}
		and not raw.power.grid.has("kelp_paid") and copy.restore(old).ok and copy.snapshot().power == raw.power)
	var fake := raw.duplicate(true)
	fake.power.grid.kelp_paid = {"region_01": true}
	_check("无藻库存也要核对已燃海藻的西水凭证", _reject(fake))
	_check("旧版不得偷带新余炉来源", _reject(_v27(fake)))
	var choice := raw.duplicate(true)
	choice.power.sites["1"].fuel_id = KELP
	_check("未开西水可预选下次海藻炉，当前有机余炉不受影响", copy.restore(choice).ok
		and copy.snapshot().power == choice.power and not copy.state.power.has_paid_kelp())
	_check("旧版不能带下一炉海藻配置", _reject(_v27(choice)))


func _mix(sim: Simulation) -> bool:
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	# 保留双炉在同一步起燃的历史夹具，不能用它冒充已到访的二区。
	if not Near.legacy_fixture_access(sim, 2) or sim.query({"kind": "visited"}) != {1: true}:
		return false
	sim.state.industry.coins = 400
	sim.state.add_materials({"metal": 30, "plastic": 20, "organic": 9})
	for module in ["float", "dive"]:
		if not sim.submit({"type": "water_module", "payload": {"module": module}}).ok:
			return false
	for key in sim.state.water.finds:
		sim.state.water.taken[key] = true
	if not sim.state.ecology.advance(sim.state, {}):
		return false
	for id in ["coastal_kelp", "floating_leaf", "reef_fish"]:
		var args := {"world_seed": SEED, "level_id": 1, "zone": "west_water",
			"species": id, "quantity": 7 if id == "coastal_kelp" else 4}
		if not sim.submit({"type": "buy_specimen", "payload": args}).ok \
				or not sim.submit({"type": "introduce_species", "payload": args}).ok:
			return false
	var view := sim.query({"kind": "kelp"})
	if not view.available:
		return false
	sim.state.robot.pos = view.target
	if not sim.submit({"type": "harvest_kelp", "payload": sim.query({"kind": "kelp"}).quote}).ok \
			or not _install(sim) or not _start(sim):
		return false
	if not sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok \
			or sim.query({"kind": "visited"}) != {1: true, 2: true} or sim.state.tick != 0 or not _install(sim):
		return false
	sim.state.materials.organic = 5
	sim.state.facilities.values()[0].input = {"crushed_can": 1}
	sim.state.water.station.input = {"wet_drum": 1}
	return _select(sim, KELP) and sim.submit({"type": "manufacture", "payload": {"amounts": [0, 1, 2]}}).ok \
		and sim.submit({"type": "blueprint", "payload": {"action": "save"}}).ok \
		and sim.submit({"type": "blueprint", "payload": {"action": "start", "id": "plan_1", "rev": 1}}).ok


func _select(sim: Simulation, id: String) -> bool:
	return sim.submit({"type": "set_biomass_fuel", "payload": {"world_seed": SEED,
		"level_id": 2, "source_id": "region_02", "fuel_id": id}}).ok


func _mixed() -> void:
	SaveManager.use_test_directory()
	var sim := Simulation.new()
	if not _check("西水现场采一份，异区双炉和三条待产线同存", _mix(sim)
			and sim.state.material_count(KELP) == 1 and sim.state.material_count("organic") == 3
			and sim.state.ecology.kelp_evidence(sim.state) and SaveManager.save(sim)):
		return
	var before := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	var job := Settlement.new()
	_check("已点火后取消，候选不扣原档且不出耗材页", job.begin(1, START + 2).phase == &"running"
		and job.pump().completed_ticks > 0 and job.cancel().report.is_empty()
		and FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) == before)
	var dir := DirAccess.open(SaveManager.directory)
	if not _check("只对隔离事务模拟暂存受阻", SaveManager.is_test_directory() and dir.make_dir(SaveManager.TEMP) == OK):
		return
	var denied := _settle(1)
	if not _check("提交失败不显示耗材、不改档，解除阻塞可重试", denied.phase == &"failed"
			and denied.report.is_empty() and denied.simulation == null and FileAccess.get_sha256(SaveManager.path(
			SaveManager.SAVE)) == before and dir.remove(SaveManager.TEMP) == OK):
		return
	var real := _settle(1)
	if not _check("离线两台同刻各耗一份，不是采收、交易或手提", real.phase == &"done"
			and real.report.get("fuel_used") == {"organic": 1, KELP: 1}
			and real.report.material_delta == {"organic": -1, KELP: -1} and real.report.harvested == 0
			and real.report.sold == 0 and real.report.coin_delta == 0):
		print("MIXED ", real.get("code"), " ", real.report)
		return
	var active: Simulation = real.simulation
	var raw := active.snapshot()
	sim.advance_to(30)
	var w := active.state
	_check("在线离线相同，末份藻材清键，有机只剩预留二份", sim.snapshot().power == raw.power
		and sim.snapshot().production == raw.production and sim.state.materials == w.materials
		and w.material_count("organic") == 2 and w.industry.production.reserved("organic") == 2
		and not w.materials.has(KELP) and w.ecology.sample_counts("west_water", w.tick).coastal_kelp == 6)
	if not _check("首区有机、异区海藻各余270步，当前只标真实已付海藻", raw.power.grid.fuel
			== {"region_01": 270, "region_02": 270} and raw.power.grid.get("kelp_paid") == {"region_02": true}
			and w.power.has_paid_kelp() and raw.power.sites["2"].fuel_id == KELP):
		return
	var check := Simulation.new()
	_check("跨区带藻炉无库存也可 JSON 重开，用量计数不落盘", check.restore(JSON.parse_string(
		JSON.stringify(raw, "", true, true))).ok and check.snapshot().power == raw.power
		and check.state.power.fuel_totals() == {"organic": 0, KELP: 0})
	for species in ["coastal_kelp", "floating_leaf", "reef_fish"]:
		var bad := raw.duplicate(true)
		bad.ecology.plots.west_water.populations[species] = 5 if species == "coastal_kelp" else 3
		var witness := bad.duplicate(true)
		witness.power.grid.erase("kelp_paid")
		_check("仅改下炉选料不算凭证，已付藻炉须有保护线：" + species, check.restore(witness).ok and _reject(bad))
	_check("已付藻炉改回有机也不能改写本炉，保存后同刻不补扣", _select(active, "organic")
		and active.snapshot().power.grid == raw.power.grid and SaveManager.save(active) and _settle(1).report.is_empty())
	var next := _settle(3)
	_check("延续已付余炉，制造预留实际交割不算再点火", next.phase == &"done"
		and not next.report.has("fuel_used") and next.report.produced == 1
		and next.report.material_delta.get("organic") == -2 and next.simulation.state.material_count("organic") == 0
		and not next.simulation.state.materials.has(KELP) and next.simulation.state.power.has_paid_kelp())


## O（77549c0）隔离环境无注资旅程原件：38157 首岸，已付有机余 299，双电源均关。
## 原始 JSON 固定不重序列化，核验通过后才复制到模拟时钟下的独立槽位。
func _legacy() -> void:
	var path := SaveManager.path(SaveManager.SAVE)
	if not _check("只复制原始 v27 测试档，逐字核验", FileAccess.get_sha256(LEGACY) == DIGEST
			and DirAccess.copy_absolute(ProjectSettings.globalize_path(LEGACY), ProjectSettings.globalize_path(path)) == OK
			and FileAccess.get_sha256(path) == DIGEST):
		return
	var before := SaveManager._read(1, SaveManager.SAVE)
	var entry := _settle(0)
	if not _check("旧档继续不补时间、不出报告", before.schema_version == 27 and before.tick == 27749
			and entry.phase == &"done" and entry.report.is_empty() and not SaveManager.recovered):
		return
	var sim: Simulation = entry.simulation
	var grid := sim.query({"kind": "power"})
	if not _check("旧预付炉与下一炉均为有机，余时、物料和轴承排程原样保留",
			sim.state.world_seed == SEED and sim.state.tick == 27749 and not grid.starter_enabled
			and not grid.installed.enabled and grid.installed.fuel_id == "organic"
			and grid.installed.active_fuel_id == "organic" and grid.installed.fuel_left == 299
			and sim.state.material_count("organic") == 35 and sim.state.material_count(KELP) == 1
			and sim.state.industry.production.job.remaining == 89):
		return
	var request := {"world_seed": SEED, "level_id": 1, "source_id": "region_01", "fuel_id": KELP}
	if not _check("实档选择下炉海藻，重新启机后先保存，不追扣不兑换", sim.submit(
			{"type": "set_biomass_fuel", "payload": request}).ok and sim.submit({"type": "set_power",
			"payload": {"source_id": "region_01", "enabled": true}}).ok and SaveManager.save(sim)
			and sim.state.power.fuel_totals() == {"organic": 0, KELP: 0}):
		return
	var saved := SaveManager._read(1, SaveManager.SAVE)
	if not _check("迁移只写下炉标志，旧有机剩余时长未贴藻签", saved.schema_version == WorldState.SCHEMA_VERSION
			and saved.schema_version >= 28 and saved.power.grid == before.power.grid
			and saved.power.sites["1"].fuel_id == KELP):
		return
	_check("真实旧版即使具备藻场也不能夹带预选或已扣藻标签", _reject(_v27(saved))
		and _reject(_tagged(before)))
	sim.advance_to(27749 + 299)
	_check("真实在线第299步恰好用完旧有机余炉，海藻仍一份", sim.snapshot().power.grid.fuel.is_empty()
		and sim.state.material_count("organic") == 35 and sim.state.material_count(KELP) == 1)
	sim.advance_to(27749 + 300)
	var settled := _settle(10)
	if not _check("离线第300步才点一份藻材，三枚轴承，未手采卖", settled.phase == &"done"
			and settled.report.get("fuel_used") == {KELP: 1} and settled.report.material_delta == {
			"metal": -6, "plastic": -3, KELP: -1} and settled.report.produced == 3 and settled.report.sold == 0):
		print("V27 ", settled.code, " ", settled.report)
		return
	var online := sim.snapshot()
	var remote: Simulation = settled.simulation
	_check("同一真实起点，在线离线新余炉、库存和在制进度一致", online.power == remote.snapshot().power
		and online.production == remote.snapshot().production and sim.state.materials == remote.state.materials
		and online.power.grid.fuel == {"region_01": 299} and online.power.grid.kelp_paid == {"region_01": true}
		and not remote.state.materials.has(KELP))
	var again := _settle(10)
	_check("同钟重开无耗材回放，保留本炉，原件不变", again.phase == &"done" and again.report.is_empty()
		and again.simulation.snapshot().power == online.power and FileAccess.get_sha256(LEGACY) == DIGEST)


func _tagged(data: Dictionary) -> Dictionary:
	var bad := data.duplicate(true)
	bad.power.grid.kelp_paid = {"region_01": true}
	return bad
