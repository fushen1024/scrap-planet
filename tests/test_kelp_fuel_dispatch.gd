extends SceneTree

var passed := 0
var failed := 0


func _expect(description: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", description)
	else:
		failed += 1
		print("  [FAIL] ", description)


func _fuel(sim: Simulation, mode: String, patch := {}) -> Dictionary:
	var p := {"world_seed": 38157, "level_id": 1, "source_id": "region_01", "fuel_id": mode}
	p.merge(patch, true)
	return sim.submit({"type": "set_biomass_fuel", "payload": p})


func _init() -> void:
	SaveManager.use_test_directory()
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, 38157))
	# 调度契约夹具。真实付费藻床、制造及供电另有整条正式旅程。
	sim.state.add_materials({"metal": 6, "plastic": 4, "organic": 5})
	var buy := sim.submit({"type": "power_install", "payload": {"world_seed": 38157,
		"level_id": 1, "kind": "biomass"}})
	_expect("真实安装仍扣3金2塑", buy.ok and sim.state.material_count("metal") == 3 \
		and sim.state.material_count("plastic") == 2)
	var site: Dictionary = sim.query({"kind": "power"}).installed
	_expect("新机默认有机，下炉与当炉分开", site.get("fuel_id") == "organic" \
		and site.get("active_fuel_id") == "" and site.get("fuel_left") == 0)
	var switched := _fuel(sim, "kelp_biomass")
	_expect("无藻库存也可设下次配方，不产生试烧", switched.ok \
		and sim.query({"kind": "power"}).installed.get("fuel_id") == "kelp_biomass" \
		and sim.query({"kind": "power"}).installed.get("fuel_left") == 0 \
		and sim.state.material_count("organic") == 5 and not sim.state.materials.has("kelp_biomass"))
	_expect("下炉控制回执准确且不冒充发电完成", switched.events.size() == 1 \
		and switched.events[0].type == &"power_changed" and switched.events[0].payload.fuel_id == "kelp_biomass")
	_expect("非法料、站点或世界不能改模式", not _fuel(sim, "plastic").ok \
		and not _fuel(sim, "organic", {"level_id": 2}).ok \
		and not _fuel(sim, "organic", {"world_seed": 0}).ok \
		and not _fuel(sim, "organic", {"source_id": "starter"}).ok)
	_expect("重复选同种不生成指令回执", not _fuel(sim, "kelp_biomass").ok)
	var stored := sim.snapshot()
	_expect("仅在新版写下非默认燃料", stored.schema_version >= 28 \
		and stored.power.sites["1"].get("fuel_id") == "kelp_biomass")
	sim._preview_level = 1
	var ghost := _fuel(sim, "organic")
	_expect("预览副本不能修改机组下炉", not ghost.ok and ghost.code == Simulation.ERR_INVALID_COMMAND)
	sim._preview_level = 0
	var restored := Simulation.new()
	_expect("没买藻的下炉模式是真设置且可合法读档", restored.restore(stored).ok \
		and restored.query({"kind": "power"}).installed.get("fuel_id") == "kelp_biomass")
	_expect("改回有机可执行，默认站点恢复旧字段形状", _fuel(restored, "organic").ok \
		and restored.snapshot().power.sites["1"] == {"kind": "biomass", "enabled": true})
	print("通过 ", passed, " 项，失败 ", failed, " 项")
	quit(0 if failed == 0 and passed == 10 else 1)
