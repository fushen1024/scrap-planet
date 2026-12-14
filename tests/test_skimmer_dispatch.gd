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


func _quote(sim: Simulation, request: Dictionary) -> Dictionary:
	return sim.query({"kind": "skimmer_quote", "request": request})


func _init() -> void:
	SaveManager.use_test_directory()
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, 38157))
	# 管线单元测试仅预置建造材料/岸站位置，正式无注资旅程另有实测。
	var world := sim.state
	world.robot.pos = world.water.SHORE
	world.industry.discovered["casing"] = true
	world.industry.products["casing/1"] = 1
	var build := {"action": "build", "casing": "casing/1"}
	var run := {"action": "set_working", "working": true}
	_expect("没有造船的新版存档不写空船账", sim.snapshot().schema_version >= 30 \
		and not sim.snapshot().has("skimmer"))
	_expect("没有浮航能力时不报价", _quote(sim, build).is_empty())
	world.add_materials(WorldState.Water.FLOAT)
	var module := sim.submit({"type": "water_module", "payload": {"module": "float"}})
	_expect("浮航仍必须按原价格真实取得", module.ok and world.water.equipment == WorldState.Water.SURFACE)
	var q := _quote(sim, build)
	var installed := sim.submit({"type": "skimmer", "payload": q})
	_expect("真实凭据只扣所选品质的一个外壳", not q.is_empty() and installed.ok \
		and not world.industry.products.has("casing/1"))
	_expect("新艇实际入存档，但不假装已有货", sim.snapshot().has("skimmer") and world.water.taken.is_empty())
	_expect("旧建造票不会再造艇", not sim.submit({"type": "skimmer", "payload": q}).ok)
	var stock_before := world.materials.duplicate()
	var interval := world.tick + 120
	sim.advance_to(interval)
	_expect("未启用的真艇待命，不虚假采收", world.tick == interval and world.water.taken.is_empty())
	var start := _quote(sim, run)
	sim._preview_level = 1
	_expect("览图副本不发艇指令或启动艇", sim.query({"kind":"skimmer"}) == {} \
		and _quote(sim, run) == {} and not sim.submit({"type":"skimmer", "payload":start}).ok)
	sim._preview_level = 0
	var begun := sim.submit({"type":"skimmer", "payload":start})
	_expect("真实启用成功，但同一命令不能重复", begun.ok and not sim.submit({"type":"skimmer", "payload":start}).ok)
	var marker: Dictionary = sim.query({"kind": "collection"}).get("skimmer", {})
	_expect("地图实体在真负/零西岸水域", marker.get("position", Vector2.INF).x < 1.0)
	sim.advance_to(world.tick + 12)
	_expect("刚启航不瞬移拾货或自动入全球", world.water.taken.is_empty() and world.materials == stock_before)
	var restored := Simulation.new()
	_expect("真实在途片段 v30 同刻重开不捏造库存", restored.restore(sim.snapshot()).ok \
		and restored.state.water.taken == world.water.taken and restored.state.tick == world.tick)
	print("通过 ", passed, " 项，失败 ", failed, " 项")
	quit(0 if failed == 0 and passed == 12 else 1)
