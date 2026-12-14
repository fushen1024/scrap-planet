extends SceneTree

const Sites := preload("res://core/refinery_sites.gd")
const Base := preload("res://core/base_construction.gd")
var passed := 0
var failed := 0


func _expect(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)
	return ok


func _candidate(sim: Simulation, find: Callable) -> Vector2:
	for y in range(6, 60):
		for x in range(4, 60):
			var p := Vector2(x, y) + Vector2.ONE * 0.5
			if find.call(sim.state, sim.map, p):
				return p
	return Vector2.INF


func _init() -> void:
	SaveManager.use_test_directory()
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, 38157))
	var find := Callable(Sites, "validate_auxiliary")
	if not _expect("辅助台实地选址入口就绪", find.is_valid()):
		quit(1)
		return
	var before := sim.snapshot()
	_expect("空地图没有假辅助台，新档不写空账", not before.has("auxiliaries") and before.schema_version >= 29)
	var first := _candidate(sim, find)
	if not _expect("真实初始地图可合法建设辅助台", first.is_finite()):
		quit(1)
		return
	_expect("岸边水站与非半格不准建", not find.call(sim.state, sim.map, sim.state.water.SHORE) \
		and not find.call(sim.state, sim.map, first + Vector2(0.01, 0)))
	# 单元夹具只预置两个套件；完整无注资制造由真实旅程独立验收。
	sim.state.industry.products["factory_kit/0"] = 2
	sim.state.industry.discovered["factory_kit"] = true
	var r := sim.query({"kind": "refinery_build_quote", "position": first, "kit": "factory_kit/0"})
	var built := sim.submit({"type": "build_refinery", "payload": r})
	_expect("同址已有真实精炼站时辅助台拒落位", built.ok and not find.call(sim.state, sim.map, first))
	var next := _candidate(sim, find)
	_expect("换到另一合法位置仍可报价", next.is_finite() and first != next)
	var d := sim.query({"kind": "auxiliary_quote", "request": {"action": "build",
		"position": next, "kit": "factory_kit/0"}})
	var output := sim.submit({"type": "auxiliary", "payload": d})
	_expect("独立辅助台扣掉最后一件套件", output.ok \
		and int(sim.state.industry.products.get("factory_kit/0", 0)) == 0)
	_expect("旧厂维持唯一普通设施与旧查询口", sim.state.facilities.size() == 1 \
		and not sim.state.get_facility("facility_starter").is_empty() and sim.state.get_facility("aux_01").is_empty())
	_expect("原地上不准再盖精炼、迁主场或建仓", not Sites.validate(sim.state, sim.map, next) \
		and not Base.validate_site(sim.state, sim.map, next) and not Base.valid_depot_site(sim.state, sim.map, next))
	var shown: Dictionary = sim.query({"kind": "collection"}).get("auxiliary", {})
	_expect("正式地图只画确实付费已建位置", shown.get("position") == next and shown.get("port") == Sites.port(next))
	_expect("一场两台从候选快照安全复开", sim.restore(sim.snapshot()).ok \
		and sim.query({"kind": "collection"}).get("auxiliary", {}).get("position") == next)
	sim._preview_level = 1
	var ghost := sim.submit({"type": "auxiliary", "payload": d})
	_expect("览图副本不发建造、交易或手提单", sim.query({"kind": "auxiliary"}) == {} \
		and sim.query({"kind": "auxiliary_quote", "request": {"action":"collect"}}) == {} \
		and not ghost.ok and ghost.code == Simulation.ERR_INVALID_COMMAND)
	print("通过 ", passed, " 项，失败 ", failed, " 项")
	quit(0 if failed == 0 and passed == 12 else 1)
