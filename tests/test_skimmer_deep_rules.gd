extends SceneTree

## 深水层、堵仓和报告验证。只在独立测试世界注入少量材料、机件与容量边界。
const W := WorldState.Water
const Report := preload("res://systems/progress/offline_report.gd")
const Policy := preload("res://systems/progress/offline_policy.gd")
const SEED := 38157
const Near := preload("res://tests/test_planet_integration.gd")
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


func _depths() -> void:
	var water := W.new()
	var depth := Callable(water, "skimmer_depth")
	if not _check("西水未生成时不能凭坐标获得水深", depth.is_valid() and depth.call(Vector2i(-35, 26)) == W.ROCK):
		return
	var actual := true
	var all := true
	var shallow := true
	var away := true
	for seed_id in [2024, SEED, 1, 0, 2147483647]:
		water.bind_map(ConfigLoader.load_level_config(0, seed_id))
		var before := water.tiles.duplicate()
		var dock := water.skimmer_dock()
		var reached := {Vector2i(dock): true}
		var queue := [Vector2i(dock)]
		var index := 0
		while index < queue.size():
			var here: Vector2i = queue[index]
			index += 1
			for dir in [Vector2i.LEFT, Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN]:
				var next: Vector2i = here + dir
				if not reached.has(next) and depth.call(next) in [W.SURFACE, W.DEEP]:
					reached[next] = true
					queue.append(next)
		var wrecks := 0
		for row in water.finds.values():
			var cell := Vector2i(row.position.floor())
			var wreck: bool = row.item_id == "wet_wreck"
			wrecks += int(wreck)
			all = all and reached.has(cell) and depth.call(cell) == (W.DEEP if wreck else W.SURFACE)
		all = all and wrecks == 8 and water.finds.size() == 23
		for y in range(-1, 65):
			for x in range(-W.WIDTH - 1, 4):
				var cell := Vector2i(x, y)
				var terrain := water.terrain(cell)
				var expected := terrain if x <= 0 and terrain in [W.SURFACE, W.DEEP] else W.ROCK
				actual = actual and depth.call(cell) == expected
				shallow = shallow and water.skimmer_cell(cell) == (expected == W.SURFACE)
		water.bind_map(ConfigLoader.load_level_config(1, seed_id))
		away = away and not water.active and water.skimmer_dock() == dock and water.tiles == before \
			and depth.call(Vector2i(-35, 26)) == W.DEEP and not water.skimmer_cell(Vector2i(-35, 26)) \
			and depth.call(Vector2i(-3, 26)) == W.SURFACE
	_check("五种子逐格比对，非西水、礁石与越界一律禁航", actual)
	_check("旧水面接口始终不放开深水", shallow)
	_check("五组图各八处沉船只能从真实深水抵达，连通量共 23", all)
	_check("切区后水深和泊位仍是共享首岸原图", away)
	water.tiles[26 * (W.WIDTH + 1) + 35] = 255
	var bad: bool = depth.call(Vector2i(-35, 26)) == W.ROCK
	water.tiles.resize(1)
	_check("未知地形码和损坏格网拒放行", bad and depth.call(Vector2i(-35, 26)) == W.ROCK)


func _fixture() -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	# 隔离历史通行证可兼顾本例的精确航时，二区仍不是提前到访。
	if not Near.legacy_fixture_access(sim, 2):
		return null
	var w := sim.state
	w.robot.pos = W.SHORE
	w.add_materials(W.FLOAT)
	w.add_materials(W.DIVE)
	for kind in ["float", "dive"]:
		if not sim.submit({"type": "water_module", "payload": {"module": kind}}).ok:
			return null
	return sim


func _load(sim: Simulation, n: int) -> bool:
	var w := sim.state
	var picked := []
	for row in w.water.finds.values():
		if row.item_id == "wet_wreck" and picked.size() < n:
			# 位置是容量夹具；作业层必须通过正式命令切换。
			w.robot.pos = row.position
			if not sim.submit({"type": "water_layer", "payload": {"diving": true}}).ok:
				return false
			w.water.collect(w, 0.1, picked)
			if not sim.submit({"type": "water_layer", "payload": {"diving": false}}).ok:
				return false
	w.robot.pos = W.SHORE
	return picked.size() == n and sim.submit({"type": "unload_cargo", "payload": {"facility_id": W.WET}}).ok


func _stalled() -> void:
	var sim := _fixture()
	if sim == null:
		return
	var w := sim.state
	var water := w.water
	var box := water.station
	_check("空仓不是阻塞态", not water.skimmer_station_stalled(w))
	box.output = {"metal": 27}
	if not _check("两件沉船实际卸满六格，未试启动时仍不可跳过", _load(sim, 2)
			and not water.skimmer_station_stalled(w) and not water.prepare(w) and box.blocked):
		return
	var before := water.snapshot()
	_check("真实产出十份，余九格不够；只读复核不改原存储结构", water.skimmer_station_stalled(w)
		and water.snapshot() == before and not before.has("blocked"))
	var other := _fixture()
	_check("同种另一个世界和空世界没有该水站的空跳权限", other != null
		and not water.skimmer_station_stalled(other.state) and not water.skimmer_station_stalled(null))
	box.blocked = 1
	_check("整数一不能代替实际堵仓标记", not water.skimmer_station_stalled(w))
	box.blocked = true
	box.id = "facility_starter"
	_check("普通站不能冒充已阻塞的水域站", not water.skimmer_station_stalled(w))
	box.id = W.WET
	box.pos = W.SHORE + Vector2.UP
	_check("岸门错位拒绝空跳", not water.skimmer_station_stalled(w))
	box.pos = W.SHORE
	if not _check("切到二区后真实水站仍是同一个，满载与玩家所在区无关",
			sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok and sim.state.water == water
			and water.skimmer_station_stalled(sim.state)):
		return
	w = sim.state
	box.output.metal = 26
	_check("恰剩十格可启动，旧 blocked 不足以跳过工作", not water.skimmer_station_stalled(w))
	box.blocked = false
	var events := []
	var ready := water.prepare(w)
	water.consume(w, events, 0)
	_check("断电中已预留的批次仍是实作，不当作静止满仓", ready and events.is_empty()
		and box.job.remaining == 60 and not water.skimmer_station_stalled(w))


func _bonus() -> void:
	var sim := _fixture()
	if sim == null or not _load(sim, 1):
		return
	var w := sim.state
	var box := w.water.station
	box.output = {"metal": 31}
	w.apply_buff("yield")
	w.active_buffs["yield"] = 1
	_check("三倍产量最后一步仍装不下，不能提前算作基础产量", sim._advance_automation(0, 1).ok
		and box.blocked and box.job.is_empty() and not w.active_buffs.has("yield")
		and not w.water.skimmer_station_stalled(w))
	if not _check("增益过期释放五格需求，旧堵仓标志不再永久锁住水站",
			sim._advance_automation(1, 2).ok and not box.blocked and box.job.get("mult") == 1
			and box.job.remaining == 59 and w.power.view(w).demand == 24):
		return
	var events := sim.advance_to(61)
	_check("整批六十步后仅一次产物，不追补增益或直入总库", box.input.is_empty()
		and box.output == {"metal": 35, "plastic": 1} and w.material_count("metal") == 0
		and events.filter(func(e): return e.type == &"batch_completed" and e.payload.facility_id == W.WET).size() == 1)


func _command(sim: Simulation, request: Dictionary) -> bool:
	var q := sim.query({"kind": "skimmer_quote", "request": request})
	return not q.is_empty() and sim.submit({"type": "skimmer", "payload": q}).ok


func _boat() -> Simulation:
	var sim := _fixture()
	if sim == null:
		return null
	var w := sim.state
	# 只预置此前已捞完的浅水范围。八处深水保持原样，转子与机壳经正常报价和扣件。
	for id in w.water.finds:
		if w.water.finds[id].item_id != "wet_wreck":
			w.water.taken[id] = true
	w.industry.discovered = {"casing": true, "precision_rotor": true}
	w.industry.products = {"casing/0": 1, "precision_rotor/4": 1}
	return sim if _command(sim, {"action": "build", "casing": "casing/0"}) else null


func _begin(sim: Simulation, seconds: int) -> Report:
	var note := Report.new()
	note.begin(sim, Policy.plan(100, 100 + seconds, sim.state.tick))
	return note


func _slice(sim: Simulation) -> Array:
	var row := sim._advance_automation(sim.state.tick, sim.state.tick + 30)
	return row.events if row.ok else []


func _absent(summary: Dictionary) -> bool:
	return not summary.is_empty() and not summary.has("skimmer_collected") and not summary.has("skimmer_unloaded")


func _reports() -> void:
	var sim := _boat()
	if not _check("已有玩家潜水模块和水面艇，船体本身仍未深潜改装", sim != null
			and sim.state.water.equipment == W.DEEP and not sim.state.skimmer.snapshot().has("deep")):
		return
	var before := _begin(sim, 9)
	if not _check("消耗最高品质精密转子后启动，一艘艇一个舱", _command(sim, {"action":"upgrade","rotor":"precision_rotor/4"})
			and _command(sim, {"action": "set_working", "working": true})
			and sim.state.industry.products.get("precision_rotor/4", 0) == 0):
		return
	var w := sim.state
	w.water.equipment = W.SURFACE
	var no_gear := _begin(sim, 9)
	w.water.equipment = W.DEEP
	var inbound := _begin(sim, 9)
	var wrong := _begin(sim, 9)
	var dropped := _begin(sim, 9)
	var missing := _begin(sim, 9)
	var all := _begin(sim, 19)
	var received := []
	for i in 9:
		var events := _slice(sim)
		inbound.record(events + events)
		inbound.record(events)
		before.record(events)
		no_gear.record(events)
		dropped.record(events)
		all.record(events)
		received.append_array(events)
	if not _check("西水外海首趟真正捞起一件沉船，货在返航艇舱", received.size() == 1
			and received[0].type == &"skimmer_collected" and received[0].payload.item_id == "wet_wreck"
			and w.skimmer.cargo() == {"wet_wreck": 1} and w.water.taken.size() == 16):
		return
	var fake: Dictionary = received[0].duplicate(true)
	fake.payload.item_id = "wet_net"
	wrong.record([fake])
	_check("窗口起点无改装或无潜水许可，后补同形回执也不计入", _absent(before.finish(sim))
		and _absent(no_gear.finish(sim)))
	_check("缺收据或把沉船换成浅水物品，不能依艇舱增量补数", _absent(missing.finish(sim)) and _absent(wrong.finish(sim)))
	w.water.equipment = W.SURFACE
	var denied := dropped.finish(sim)
	w.water.equipment = W.DEEP
	_check("候选结束时潜水证据消失，不显示深水收益", _absent(denied))
	var first := inbound.finish(sim)
	_check("深水重复行和重放整片只记一次拾取，不预记卸货、入库或加工",
		first.get("skimmer_collected") == 1 and not first.has("skimmer_unloaded") and first.get("deep_skimmer") == true
		and first.material_delta == {} and first.processed == 0 and first.shipped == 0)
	var arrival := _begin(sim, 8)
	var swapped := _begin(sim, 8)
	received.clear()
	for i in 8:
		var events := _slice(sim)
		received.append_array(events)
		arrival.record(events + events)
		all.record(events)
	if not _check("从带货的深潜艇继续，原艇舱实交三格沉船入料", received.size() == 1
			and received[0].type == &"skimmer_unloaded" and w.skimmer.cargo().is_empty()
			and w.water.station.input == {"wet_wreck": 1} and w.facility_input_used(w.water.station) == 3):
		return
	fake = received[0].duplicate(true)
	fake.payload.waste_id = "water_-38_26"
	swapped.record([fake])
	_check("同类另一编号不能冒领初始艇舱的移交", _absent(swapped.finish(sim)))
	var second := arrival.finish(sim)
	_check("跨统计窗口交站一次，不再记拾取，也不是到总库", second.get("skimmer_unloaded") == 1
		and not second.has("skimmer_collected") and second.processed == 0 and second.shipped == 0)
	for i in 2:
		all.record(_slice(sim))
	var completed := all.finish(sim)
	_check("完整窗口一捞、一送、一批；四金属一塑料只入水站输出箱", completed.get("skimmer_collected") == 1
		and completed.get("skimmer_unloaded") == 1 and completed.processed == 1 and completed.shipped == 0
		and completed.material_delta == {} and w.water.station.output == {"metal": 4, "plastic": 1})


func _init() -> void:
	SaveManager.use_test_directory()
	_depths()
	_stalled()
	_bonus()
	_reports()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if passed == EXPECTED and failed == 0 else 1)
