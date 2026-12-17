extends SceneTree

var passed := 0
var failed := 0


func _expect(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _init() -> void:
	SaveManager.use_test_directory()
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, 38157))
	var direct := sim.query({"kind": "kelp"})
	var wet: Dictionary = sim.query({"kind": "industry"}).ecology.west_water
	_expect("西水视图标识是实际海藻资源", direct.get("zone") == "west_water" \
		and direct.get("material") == "kelp_biomass" and direct.get("population") == 0)
	_expect("生态园与独立查询使用同一份海藻视图", wet.get("kelp") == direct)
	_expect("未启用潜水，不发采收凭据", direct.get("ready") == false and direct.get("quote") == {})
	_expect("未持实物，不发出售凭据", direct.get("sale_offer", {}).get("quote") == {})
	var stock_before := sim.state.material_count("kelp_biomass")
	var balance_before := sim.state.industry.coins
	var malformed := sim.submit({"type": "harvest_kelp", "payload": {"quantity": 0}})
	_expect("错误请求不扣种群、不产物或增发交易", not malformed.ok \
		and sim.query({"kind": "kelp"}).get("population") == 0 \
		and stock_before == sim.state.material_count("kelp_biomass") and balance_before == sim.state.industry.coins)
	sim._preview_level = 1
	_expect("预览副本隐藏海藻直接查询", sim.query({"kind": "kelp"}) == {})
	_expect("预览副本隐藏海藻生态园查询", not sim.query({"kind": "ecology"}).west_water.has("kelp"))
	var ghost_harvest := sim.submit({"type": "harvest_kelp", "payload": direct.get("quote", {})})
	var ghost_sale := sim.submit({"type": "merchant_sale", "payload": {"id": "kelp_biomass"}})
	_expect("预览副本拒绝采收", not ghost_harvest.ok and ghost_harvest.code == Simulation.ERR_INVALID_COMMAND)
	_expect("预览副本拒绝藻材交易", not ghost_sale.ok and ghost_sale.code == Simulation.ERR_INVALID_COMMAND)
	_expect("预览失败不改真实全局库存或余额", stock_before == sim.state.material_count("kelp_biomass") \
		and balance_before == sim.state.industry.coins)
	print("通过 ", passed, " 项，失败 ", failed, " 项")
	quit(0 if failed == 0 and passed == 10 else 1)
