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


func _init() -> void:
	SaveManager.use_test_directory()
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, 38157))
	var view := sim.query({"kind": "sorting"})
	_expect("首区分拣视图由真实处理口组成", view.get("supported") == true \
		and view.get("sources", {}).has("normal") and view.get("sources", {}).has("wet"))
	_expect("未连线时没有凭空生成的货物与箱口", view.get("lines") == [] and view.get("bins") == {})
	_expect("新存档缺省不序列化空分拣账", not sim.snapshot().has("ports"))
	_expect("没有实际仓位时不能报价", sim.query({"kind": "sorting_quote", "request": {"action": "connect", \
		"source": "normal", "index": 0, "id": "metal", "priority": 1, "keep": 0}}) == {})
	_expect("错误请求形状不生成报价", sim.query({"kind": "sorting_quote", "request": true}) == {})
	var balance := sim.state.industry.coins
	var stock := sim.state.materials.duplicate()
	var invalid := sim.submit({"type": "sorting", "payload": {"action": "commit"}})
	_expect("拒绝非权威单据且资源不变", not invalid.ok and balance == sim.state.industry.coins \
		and stock == sim.state.materials and view.get("lines") == [])
	sim._preview_level = 1
	_expect("预览副本隐藏分拣状态和报价", sim.query({"kind": "sorting"}) == {} \
		and sim.query({"kind": "sorting_quote", "request": {"action": "collect", "index": 0}}) == {})
	var ghost := sim.submit({"type": "sorting", "payload": {}})
	_expect("预览不执行任意分拣命令", not ghost.ok and ghost.code == Simulation.ERR_INVALID_COMMAND)
	_legacy_pipeline()
	print("通过 ", passed, " 项，失败 ", failed, " 项")
	quit(0 if failed == 0 and passed == 13 else 1)


## 定向库存夹具只用于验证旧包装运；真实采料、两新仓和钱另有独立旅程。
func _legacy_pipeline() -> void:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, 38157))
	var world := sim.state
	world.add_materials({"metal": 3, "plastic": 2})
	world.industry.coins = 40
	var built := sim.submit({"type": "depot", "payload": {"position": Vector2(4.5, 28.5)}})
	var quote := world.logistics.quote(world, sim.map, 0)
	var connected := sim.submit({"type": "connect_depot", "payload": quote})
	_expect("旧线仍能实际付费连接", built.ok and connected.ok and world.industry.coins == 40 - quote.get("price", 0))
	if not connected.ok:
		return
	var f: Dictionary = world.facilities.values()[0]
	var l: Dictionary = world.logistics.depots[0]
	var events: Array = []
	f.output = {"metal": 2}
	world.logistics.step(world, events)
	var duration: int = l.remaining
	_expect("改接收策略前旧线上已有真实一包", duration > 0 and l.packet == {"metal": 2} \
		and f.output.is_empty() and world.material_count("metal") == 0)
	f.output = {"metal": 3, "plastic": 3}
	for tick in range(duration):
		world.tick += 1
		world.logistics.step(world, events, {"metal": true})
	_expect("启用同料分拣时旧有包照样入全球一次", world.material_count("metal") == 2 \
		and events.size() == 1 and events[0].payload.materials == {"metal": 2})
	_expect("旧线只暂停新接管货，不争抢保留量或无关料", f.output == {"metal": 3} and l.packet == {"plastic": 3})
	var plastic_remaining: int = l.remaining
	for tick in range(plastic_remaining):
		world.tick += 1
		world.logistics.step(world, events, {} if tick + 1 == plastic_remaining else {"metal": true})
	_expect("同料分拣全部停用后旧线恢复装载", world.material_count("plastic") == 3 \
		and l.packet == {"metal": 3} and f.output.is_empty() and events.size() == 2)
