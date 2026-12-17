extends SceneTree

## L（8911584）隔离旅程原件仍按旧精炼车语义送入全局；分拣箱则必须另行领取。
const LEGACY := "res://tests/fixtures/kelp_v25.json"
const DIGEST := "44730425bd9af70a83ec61ded792d4d02432df98690c96c687341958c710bf49"
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const Report := preload("res://systems/progress/offline_report.gd")
const Policy := preload("res://systems/progress/offline_policy.gd")
const LegacyFixture := preload("res://tests/test_planet_integration.gd")
const START := 1700000000
const SEED := 38157
const EMPTY := {"version": 1, "world_seed": SEED, "lines": [], "bins": {}, "keeps": {}}
const EXPECTED := 30
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _reject(data: Dictionary, expected := &"invalid_save") -> bool:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	var before := sim.snapshot()
	var result := sim.restore(data)
	return not result.ok and result.code == expected and result.events.is_empty() and sim.snapshot() == before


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
	_genuine_n()
	_network()
	_layout()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == EXPECTED else 1)


func _legacy() -> void:
	var path := SaveManager.path(SaveManager.SAVE)
	if not _check("只复制 v25 精炼旅程的原始测试档", FileAccess.get_sha256(LEGACY) == DIGEST
			and DirAccess.copy_absolute(ProjectSettings.globalize_path(LEGACY), ProjectSettings.globalize_path(path)) == OK
			and FileAccess.get_sha256(path) == DIGEST):
		return
	var before := SaveManager._read(1, SaveManager.SAVE)
	var result := _settle(1)
	if not _check("旧精炼车余15步送树脂三份到全局，未伪造成分拣", result.phase == &"done"
			and result.report.refinery_deliveries == 1 and result.report.shipped == 1
			and not result.report.has("sorted_deliveries") and result.simulation.state.material_count("bio_resin") == 9):
		return
	var after := SaveManager._read(1, SaveManager.SAVE)
	_check("旧档升新版不造新账、不重领", before.schema_version == 25 and after.schema_version >= 27
		and after.schema_version == WorldState.SCHEMA_VERSION and not after.has("ports") and _settle(1).report.is_empty())
	_check("v25 及 v26 不能夹带空账或空值", _reject(before.merged({"ports": EMPTY}, true))
		and _reject(before.merged({"schema_version": 26, "ports": EMPTY}, true))
		and _reject(before.merged({"schema_version": 26, "ports": null}, true)))
	var clean := Simulation.new()
	clean.setup(ConfigLoader.load_level_config(0, SEED))
	var raw := clean.snapshot()
	_check("当前无网络不序列化分拣，显式 null 或错误结构不收", not raw.has("ports")
		and _reject(raw.merged({"ports": null}, true)) and _reject(raw.merged({"ports": []}, true)))
	var future := EMPTY.merged({"version": 2}, true)
	_check("未知网络子版本锁档", _reject(raw.merged({"ports": future}, true), &"unsupported_save_version"))
	if not _check("历史首区快移许可经 v41 恢复后，真实转至第二区", LegacyFixture.legacy_fixture_access(clean, 2)
			and clean.load_level(ConfigLoader.load_level_config(1, SEED)).ok):
		return
	var remote := clean.snapshot()
	remote.regions["1"].ports = EMPTY
	_check("分区无权夹带第二份网络账", _reject(remote))

func _genuine_n() -> void:
	# 可选外部验收：只读来自 N 旧 M 旅程迁移的固定 SHA 样本，不扫描任何用户目录。
	var args := OS.get_cmdline_user_args()
	if not args.has("--verify-genuine-v26"):
		return
	var file := "res://dist/qa-stage-n/qa-ofmyuxu9/M-to-N-960/genuine25/floor.json"
	var digest := "018457fd99cf5c1b4746579d2998c83f5b4360f9b9b3cd4a6a92b53aee664b9c"
	SaveManager.use_test_directory()
	var path := SaveManager.path(SaveManager.SAVE)
	if FileAccess.get_sha256(file) != digest or DirAccess.copy_absolute(ProjectSettings.globalize_path(file),
			ProjectSettings.globalize_path(path)) != OK or FileAccess.get_sha256(path) != digest:
		failed += 1
		printerr("[FAIL] v26 样本未通过验签")
		return
	var raw := SaveManager._read(1, SaveManager.SAVE)
	var result := _settle(1)
	if raw.schema_version != 26 or result.phase != &"done" or result.simulation.state.world_seed != 2024 \
			or result.simulation.state.tick != 226236 or result.simulation.state.industry.coins != 3448 \
			or result.simulation.state.material_count("kelp_biomass") != 6 or not result.archive.is_empty() \
			or result.simulation.snapshot().has("ports") or result.report.has("sorted_deliveries") \
			or result.simulation.state.planet.completed_tick != 225169 or FileAccess.get_sha256(file) != digest:
		failed += 1
		printerr("[FAIL] v26 实档迁移")
	else:
		print("V26 JOURNEY OK")


func _sort(sim: Simulation, request: Dictionary) -> bool:
	var q := sim.query({"kind": "sorting_quote", "request": request})
	return not q.is_empty() and sim.submit({"type": "sorting", "payload": q}).ok


func _connect(sim: Simulation, source: String, index: int, id: String, priority: int) -> bool:
	return _sort(sim, {"action": "connect", "source": source, "index": index, "id": id, "priority": priority, "keep": 0})


func _built(sim: Simulation) -> bool:
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	if not LegacyFixture.legacy_fixture_access(sim, 2):
		return false
	var w := sim.state
	w.add_materials({"metal": 12, "plastic": 8, "organic": 2})
	for pos in [Vector2(4.5, 28.5), Vector2(9.5, 29.5)]:
		if not sim.submit({"type": "depot", "payload": {"position": pos}}).ok:
			return false
	if not sim.submit({"type": "water_module", "payload": {"module": "float"}}).ok:
		return false
	# 只准备待运物资和费用。两源三线、仓位、计费、路线、运输与手取均由真实命令推进。
	w.industry.coins = 100
	w.facilities.values()[0].output = {"metal": 8}
	w.water.station.output = {"plastic": 4}
	return _connect(sim, "normal", 0, "metal", 1) and _connect(sim, "normal", 1, "metal", 2) \
		and _connect(sim, "wet", 0, "plastic", 1)


func _guards(data: Dictionary) -> void:
	var probe := Simulation.new()
	if not _check("异区 JSON 重开仍按真实首区仓路和出料复核", probe.restore(data).ok
			and probe.restore(JSON.parse_string(JSON.stringify(data, "", true, true))).ok):
		return
	_check("v26 不得改用真实新网络", _reject(data.merged({"schema_version": 26}, true)))
	var bad := data.duplicate(true)
	bad.ports.bins["0"].x += 1
	_check("相同分区缓存不能绕过全局仓坐标", _reject(bad))
	bad = data.duplicate(true)
	bad.ports.lines[0].from_x += 1
	_check("首区出厂端点不可替换", _reject(bad))
	bad = data.duplicate(true)
	bad.ports.lines.append(bad.ports.lines[0].duplicate(true))
	_check("不得克隆一条已发的线", _reject(bad))
	bad = data.duplicate(true)
	bad.ports.lines[0].packet.n = 7
	_check("不得扩大在途包裹", _reject(bad))
	bad = data.duplicate(true)
	bad.ports.bins["0"].stock = {"metal": 12}
	_check("仓实物与全部预约合计不可越界", _reject(bad))
	bad = data.duplicate(true)
	bad.regions.erase("1")
	_check("不能拿当前区替代遗失的首区", _reject(bad))


func _report(sim: Simulation, start: Dictionary) -> void:
	var ledger := Report.new()
	var invalid := Report.new()
	var plan := Policy.plan(START, START + 2, sim.state.tick)
	ledger.begin(sim, plan)
	invalid.begin(sim, plan)
	var generated := sim.advance_to(plan.target_tick)
	var mixed := []
	for e in generated:
		if e.type not in [&"sorting_sent", &"sorting_arrived"]:
			continue
		var copy: Dictionary = e.duplicate(true)
		copy.payload.automatic = false
		mixed.append(copy)
		mixed.append(e)
		mixed.append(e.duplicate(true))
	ledger.record(mixed)
	ledger.record(mixed)
	var report := ledger.finish(sim)
	_check("同帧两仓到件各一次，重复、手取与旧片均不追计", report.get("sorted_deliveries") == 3
		and report.shipped == 0 and report.material_delta.is_empty())
	var fake := []
	for row in mixed:
		var changed: Dictionary = row.duplicate(true)
		changed.payload.index = 5
		fake.append(changed)
	invalid.record(fake)
	_check("未绑定的仓号不报到箱", not invalid.finish(sim).has("sorted_deliveries"))
	_check("重开测试源不携带报告残留", sim.restore(start).ok and sim.snapshot().ports == start.ports)


func _network() -> void:
	SaveManager.use_test_directory()
	var sim := Simulation.new()
	if not _check("实建两仓，普通双线和西水一线逐格扣费", _built(sim) and sim.state.industry.coins == 86):
		return
	_report(sim, sim.snapshot())
	var stock := sim.state.materials.duplicate()
	var dispatch := sim.advance_to(1)
	if not _check("两源首步三个包只扣源料，未进全局", dispatch.filter(func(e): return e.type == &"sorting_sent").size() == 3
			and sim.state.facilities.values()[0].output.is_empty() and sim.state.water.station.output.is_empty()
			and sim.state.materials == stock):
		return
	if not _check("仅停一条已发线，携网络换区后原样保存", _sort(sim, {"action": "configure", "source": "normal",
			"index": 1, "priority": 2, "keep": 0, "enabled": false})
			and sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok and SaveManager.save(sim)):
		return
	var start := sim.snapshot()
	_guards(start)
	var before := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	var job := Settlement.new()
	var begin := job.begin(1, START + 1)
	_check("取消不发货不写档", begin.phase == &"running" and job.cancel().report.is_empty()
		and FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) == before)
	var real := _settle(1)
	if not _check("异区离线照送停发旧包，仅计入分拣箱三趟", real.phase == &"done"
			and real.report.get("sorted_deliveries") == 3 and real.report.shipped == 0
			and real.report.material_delta.is_empty() and real.simulation.state.materials == stock):
		return
	sim.advance_to(31)
	var arrived := sim.snapshot()
	_check("在线离线相同，三份在途清空，仓内金属六加二、塑料四", arrived.ports == real.simulation.snapshot().ports
		and arrived.ports.lines.all(func(row): return row.packet.is_empty())
		and arrived.ports.bins["0"].stock == {"metal": 6, "plastic": 4} and arrived.ports.bins["1"].stock == {"metal": 2})
	var repeat := _settle(1)
	_check("同一墙钟不重报，未手取货留原箱", repeat.phase == &"done" and repeat.report.is_empty()
		and repeat.simulation.snapshot().ports == arrived.ports)
	var reopened := _settle(2)
	if not _check("再过一秒没有新发车，回访不产生第二批", reopened.phase == &"done"
			and not reopened.report.has("sorted_deliveries") and reopened.simulation.load_level(ConfigLoader.load_level_config(0, SEED)).ok
			and reopened.simulation.snapshot().ports == arrived.ports):
		return
	var home: Simulation = reopened.simulation
	home.state.robot.pos = Vector2(4.5, 28.5)
	var request := {"action": "collect", "index": 0}
	_check("现场只收第一箱，旧包不重入账", _sort(home, request) and not _sort(home, request)
		and home.state.material_count("metal") == int(stock.get("metal", 0)) + 6
		and home.state.material_count("plastic") == int(stock.get("plastic", 0)) + 4
		and home.snapshot().ports.bins["1"].stock == {"metal": 2}
		and SaveManager.save(home))


func _layout() -> void:
	var model = preload("res://scenes/game/offline_report_panel.gd").new()
	var summary := {"credited_seconds": 43200, "capped": true, "material_delta": {}, "product_delta": {}, "shipped": 0}
	model.show_report(summary)
	if not _check("无到箱时保留原封顶摘要", model.has_method("_caption")
			and model._caption() == "计入 12:00:00  ·  已达 12 小时上限"
			and model.has_method("_shipment") and model._shipment() == "到货 0 趟"):
		return
	summary.sorted_deliveries = 5184000
	model.show_report(summary)
	var label: String = model._caption()
	var face: FontFile = preload("res://assets/fonts/fusion-pixel-12px-zh_hans.ttf")
	_check("极端趟数仍提示到箱需现场领取，原行内显示，不冒充库存", label.contains("5184000")
		and label.contains("需现场领取") and label.contains("12:00:00") and model._shipment() == "总库入账 0 趟"
		and face.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x <= 282)
