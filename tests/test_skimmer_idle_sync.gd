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


func _fixture() -> Simulation:
	# 假设已实测 T 水面15件均已取；生产和远程守恒由正式旅程另行验证。
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, 38157))
	sim.state.add_materials(WorldState.Water.FLOAT)
	sim.submit({"type": "water_module", "payload": {"module": "float"}})
	for id in sim.state.water.finds:
		if sim.state.water.finds[id].item_id != "wet_wreck":
			sim.state.water.taken[id] = true
	var wet: Dictionary = sim.state.water.station
	wet.input = {"wet_drum": 1, "wet_net": 2}
	wet.output = {"metal": 6, "plastic": 18, "organic": 12}
	return sim


func _init() -> void:
	SaveManager.use_test_directory()
	var sim := _fixture()
	_expect("新版存档不写不存在的艇", sim.snapshot().schema_version >= 31 and not sim.snapshot().has("skimmer"))
	_expect("真实堵塞标志还没产生，不能直接跳整窗", sim._automation_idle_until(91) == 0)
	sim.advance_to(1)
	var wet: Dictionary = sim.state.water.station
	_expect("一次真实调度判定整批装不下，且不虚假发任务", wet.blocked and wet.job.is_empty())
	_expect("无其他解堵系统可推进到90步以后", sim._automation_idle_until(91) == 91)
	var a := sim.snapshot()
	var ended := sim._advance_idle(1, 91)
	_expect("90步空等只有时钟与生态调度，货物及余额原样", ended.ok and sim.state.tick == 91 \
		and sim.state.water.snapshot() == a.water and sim.snapshot().industry.coins == a.industry.coins)
	var b := _fixture()
	b.advance_to(1)
	var slow_ok := true
	while b.state.tick < 91:
		var first := b.state.tick
		var piece := b._advance_automation(first, mini(91, first + Simulation.OFFLINE_SLICE))
		if not piece.ok:
			slow_ok = false
			break
	var fast := sim.snapshot()
	var stepped := b.snapshot()
	if fast != stepped:
		for key in fast:
			if fast[key] != stepped.get(key):
				print("  DIFF ", key, " fast=", fast[key], " stepped=", stepped.get(key))
	_expect("快进与离线逐步实跑同一个真实终态", slow_ok and fast == stepped)
	var paused := _fixture()
	paused.state.water.station.output.clear()
	paused.submit({"type": "set_power", "payload": {"source_id": "starter", "enabled": false}})
	paused.advance_to(1)
	_expect("停电但仍有在制预约不能跳作零负荷", not paused.state.water.station.job.is_empty() \
		and paused._automation_idle_until(91) == 1)
	var wing := _fixture()
	wing.state.add_materials({"metal": 3, "plastic": 2})
	wing.state.industry.coins = 20
	var built := wing.submit({"type": "depot", "payload": {"position": Vector2(4.5, 28.5)}})
	var bid := wing.query({"kind": "sorting_quote", "request": {"action": "connect", "source": "wet", \
		"index": 0, "id": "plastic", "priority": 1, "keep": 0}})
	var linked := wing.submit({"type": "sorting", "payload": bid})
	wing.advance_to(1)
	_expect("一条真实水站塑料分拣正在发货，必须逐步不能把36格死当不变", built.ok and linked.ok \
		and wing._automation_idle_until(91) == 1 \
		and wing.state.water.station.output.get("plastic", 18) < 18)
	print("通过 ", passed, " 项，失败 ", failed, " 项")
	quit(0 if failed == 0 and passed == 8 else 1)
