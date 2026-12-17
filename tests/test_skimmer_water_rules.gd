extends SceneTree

## 只在隔离世界检查西岸浅水接驳、离线收据与玩家原导航互不干扰。
const W := WorldState.Water
const BERTH := Vector2(0.5, 26.5)
const SEED := 38157
const Near := preload("res://tests/test_planet_integration.gd")
const EXPECTED := 34
const Report := preload("res://systems/progress/offline_report.gd")
const Policy := preload("res://systems/progress/offline_policy.gd")
const ReportPanel := preload("res://scenes/game/offline_report_panel.gd")
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _geometry() -> void:
	var water := W.new()
	var cell := Callable(water, "skimmer_cell")
	var dock := Callable(water, "skimmer_dock")
	if not _check("未生成的西水没有航格或可用岸门", cell.is_valid() and dock.is_valid()
			and not cell.call(Vector2i(0, 26)) and dock.call() == Vector2.INF):
		return
	var surface := true
	var reachable := true
	var stable := true
	var remote := true
	for seed_id in [2024, SEED, 0, 2147483647]:
		var cfg := ConfigLoader.load_level_config(0, seed_id)
		water.bind_map(cfg)
		var original := water.snapshot()
		var rows := water.rows.duplicate(true)
		var tiles := water.tiles.duplicate()
		var touched := {Vector2i(BERTH): true}
		var queue := [Vector2i(BERTH)]
		var head := 0
		while head < queue.size():
			var here: Vector2i = queue[head]
			head += 1
			for dir in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				var next: Vector2i = here + dir
				if cell.call(next) and not touched.has(next):
					touched[next] = true
					queue.append(next)
		var counts := {}
		for row in water.finds.values():
			if touched.has(Vector2i(row.position.floor())):
				counts[row.item_id] = int(counts.get(row.item_id, 0)) + 1
		reachable = reachable and counts == {"wet_drum": 7, "wet_net": 8} and water.finds.size() == 23
		for y in range(-1, 65):
			for x in range(-W.WIDTH - 1, 3):
				var at := Vector2i(x, y)
				var expected := x <= 0 and water.terrain(at) == W.SURFACE
				surface = surface and cell.call(at) == expected
		stable = stable and water.active and water.equipment == 0 and dock.call() == BERTH \
			and tiles == water.tiles and rows == water.rows and original == water.snapshot()
		water.bind_map(ConfigLoader.load_level_config(1, seed_id))
		remote = remote and not water.active and dock.call() == BERTH and cell.call(Vector2i(0, 26)) \
			and not cell.call(Vector2i(-35, 26)) and water.snapshot() == original and tiles == water.tiles
	_check("四个世界逐格比对，深水、礁石、陆地与边界都禁航", surface)
	_check("四邻格从岸口连通 7 桶 8 网，不跨入 8 处深水残骸", reachable)
	_check("查询无改装、无拾取、不改玩家原图和装备", stable)
	_check("人在异区仍只用原西水，不读取当前大陆通行格", remote)
	water.station.pos = W.SHORE + Vector2.UP
	_check("实际水站不在岸门时拒绝停靠", dock.call() == Vector2.INF)
	water.station.pos = W.SHORE
	water.station.id = "facility_starter"
	_check("普通处理场不能冒充接驳站", dock.call() == Vector2.INF)
	water.station.id = W.WET
	water.tiles[26 * (W.WIDTH + 1)] = W.REEF
	_check("泊位成礁石则拒绝靠岸", dock.call() == Vector2.INF and not cell.call(Vector2i(0, 26)))
	water.tiles.resize(1)
	_check("损坏的格网直接拒绝，不越界取值", dock.call() == Vector2.INF and not cell.call(Vector2i(-3, 26)))


func _fixture() -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	# 隔离历史通行证可兼顾本例的精确航时，二区仍不是提前到访。
	if not Near.legacy_fixture_access(sim, 2):
		return null
	var w := sim.state
	w.add_materials(W.FLOAT)
	w.robot.pos = W.SHORE
	if not sim.submit({"type": "water_module", "payload": {"module": "float"}}).ok:
		return null
	w.industry.discovered = {"casing": true}
	w.industry.products = {"casing/4": 1}
	for request in [{"action": "build", "casing": "casing/4"}, {"action": "set_working", "working": true}]:
		var quote := sim.query({"kind": "skimmer_quote", "request": request})
		if quote.is_empty() or not sim.submit({"type": "skimmer", "payload": quote}).ok:
			return null
	return sim


func _report(sim: Simulation, seconds := 1) -> Report:
	var note := Report.new()
	note.begin(sim, Policy.plan(1, 1 + seconds, sim.state.tick))
	return note


func _slice(sim: Simulation) -> Array:
	var row := sim._advance_automation(sim.state.tick, sim.state.tick + 30)
	return row.events if row.ok else []


func _none(row: Dictionary) -> bool:
	return not row.is_empty() and not row.has("skimmer_collected") and not row.has("skimmer_unloaded")


func _reports() -> void:
	var blank := Simulation.new()
	blank.setup(ConfigLoader.load_level_config(0, SEED))
	var spoof := _report(blank)
	var fake := {"type": &"skimmer_collected", "tick": 24, "payload": {"level_id": 1, "facility_id": W.WET,
		"waste_id": "water_-3_26", "item_id": "wet_drum", "quantity": 1, "position": Vector2(-2.5, 26.5), "automatic": true}}
	spoof.record([fake])
	_slice(blank)
	_check("无船档注入同形事件，不新增水机统计", _none(spoof.finish(blank)))
	var sim := _fixture()
	if not _check("只预置浮航所需材料和一件机壳，正式建造并启用", sim != null):
		return
	var note := _report(sim)
	var cancel := _report(sim)
	var damaged := _report(sim)
	var missing := _report(sim)
	var mixed := _report(sim)
	var events := _slice(sim)
	if not _check("第一片仅成功捞起浮桶，仍在唯一艇舱", events.size() == 1
			and events[0].type == &"skimmer_collected" and sim.state.skimmer.cargo() == {"wet_drum": 1}):
		return
	cancel.record(events)
	cancel.cancel()
	_check("已拾取后取消，报告也必须作废", cancel.finish(sim).is_empty())
	var wrong := []
	for patch in [{"automatic": 1}, {"quantity": 1.0}, {"quantity": true}, {"level_id": 1.0},
			{"facility_id": "facility_starter"}, {"waste_id": "water_-35_26"}, {"item_id": "wet_net"},
			{"position": W.SHORE}]:
		var entry: Dictionary = events[0].duplicate(true)
		entry.payload.merge(patch, true)
		wrong.append(entry)
	damaged.record(wrong)
	_check("漏收据或错型、错货、跨层、错位置时不从余额猜产出", _none(missing.finish(sim)) and _none(damaged.finish(sim)))
	mixed.record([events[0].merged({"type": &"waste_collected"}, true),
		events[0].merged({"type": &"device_collected"}, true)])
	_check("玩家手扫和旧陆机拾取不是水机收据", _none(mixed.finish(sim)))
	note.record(wrong + events + events)
	note.record(events)
	var first := note.finish(sim)
	_check("重复行和重放整片只记一次拾取，不虚报到站、批次或进总库", first.get("skimmer_collected") == 1
		and not first.has("skimmer_unloaded") and first.processed == 0 and first.shipped == 0
		and first.material_delta == {} and note.finish(sim).is_empty())
	if not _check("载货时转到二区，首区艇舱仍持有同一浮桶", sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok
			and sim.state.skimmer.cargo() == {"wet_drum": 1}):
		return
	var arrival := _report(sim)
	var lost := _report(sim)
	var sent := _slice(sim)
	if not _check("下一片异区送站，不再记作采集，水站尚未加工完成", sent.size() == 1
			and sent[0].type == &"skimmer_unloaded" and sim.state.water.station.input == {"wet_drum": 1}):
		return
	var other: Dictionary = sent[0].duplicate(true)
	other.payload.waste_id = "water_-6_26"
	lost.record([other])
	_check("同种不同 ID 的卸货回执不能替代原有艇舱", _none(lost.finish(sim)))
	arrival.record([other] + sent + sent)
	arrival.record(sent)
	var second := arrival.finish(sim)
	_check("只统计水站实收一件，既非处理批次也非运输入库", second.get("skimmer_unloaded") == 1
		and not second.has("skimmer_collected") and second.processed == 0 and second.shipped == 0
		and second.material_delta == {} and sim.state.skimmer.cargo().is_empty())
	var more := _report(sim, 6)
	var counts := sim.state.skimmer.totals()
	for i in 6:
		more.record(_slice(sim))
	var third := more.finish(sim)
	var final := sim.state.skimmer.totals()
	_check("后续多个事件片核对同一水机真实增量，水站加工单列且未入库",
		third.get("skimmer_collected") == final.collected - counts.collected
		and third.get("skimmer_unloaded") == final.unloaded - counts.unloaded
		and third.processed > 0 and third.material_delta == {} and third.shipped == 0)


func _gate() -> void:
	var shore := W.new()
	var home := ConfigLoader.load_level_config(0, SEED)
	shore.bind_map(home)
	if not _check("真实泊口与原交货站相差两格，不能沿用玩家卸货半径", shore.skimmer_dock() == BERTH
			and BERTH.distance_to(shore.SHORE) == 2.0):
		return
	var blocked := true
	for x in [1, 2]:
		var broken := home.duplicate(true)
		broken.blocked_cells.append([x, 26])
		shore.bind_map(broken)
		blocked = blocked and shore.skimmer_dock() == Vector2.INF
	_check("同种子重新绑定时，岸桥或站脚任一实格受阻拒接驳", blocked)
	var flooded := home.duplicate(true)
	var row: String = flooded.terrain_rows[26]
	flooded.terrain_rows[26] = row.left(1) + "w" + row.substr(2)
	shore.bind_map(flooded)
	_check("无碰撞但已淹没的陆桥不用于接驳", shore.skimmer_dock() == Vector2.INF)
	shore.bind_map(home)
	var away := ConfigLoader.load_level_config(1, SEED)
	away.blocked_cells.append([1, 26])
	shore.bind_map(away)
	_check("异区同坐标阻塞不改变首岸泊口", not shore.active and shore.skimmer_dock() == BERTH)


func _busy() -> void:
	var sim := _fixture()
	if sim == null:
		return
	var w := sim.state
	var manual := []
	for row in w.water.finds.values():
		if row.item_id == "wet_net" and manual.size() < 3:
			w.robot.pos = row.position
			w.water.collect(w, 0.1, manual)
	w.robot.pos = W.SHORE
	if not _check("玩家实交三网共六格，水站满载", manual.size() == 3
			and sim.submit({"type": "unload_cargo", "payload": {"facility_id": W.WET}}).ok
			and w.facility_input_used(w.water.station) == 6):
		return
	var report := _report(sim, 2)
	report.record(_slice(sim))
	report.record(_slice(sim))
	var held := report.finish(sim)
	_check("返航等待时不虚报卸货，玩家旧批次只计加工", held.get("skimmer_collected") == 1
		and not held.has("skimmer_unloaded") and held.processed == 1 and held.shipped == 0
		and w.skimmer.cargo() == {"wet_drum": 1} and w.water.station.input.is_empty())
	var received := _report(sim)
	received.record(_slice(sim))
	var delivered := received.finish(sim)
	_check("释放水站槽位后单计一件送入，不再次打捞", delivered.get("skimmer_unloaded") == 1
		and not delivered.has("skimmer_collected") and delivered.processed == 0 and delivered.shipped == 0
		and w.skimmer.cargo().is_empty() and w.water.station.input == {"wet_drum": 1})


func _identity() -> void:
	var sim := _fixture()
	var other := _fixture()
	if sim == null or other == null:
		return
	var w := sim.state
	var source := w.skimmer
	var first := _report(sim)
	var second := _report(sim)
	var events := _slice(sim)
	first.record(events)
	second.record(events)
	_slice(other)
	w.skimmer = other.state.skimmer
	_check("同种同量但更换候选的水机拒出报告", first.finish(sim).is_empty())
	w.skimmer = source
	w.water = other.state.water
	_check("同种同量但更换原西水也拒出报告", second.finish(sim).is_empty())


func _panel() -> void:
	var ui := ReportPanel.new()
	var original := {"credited_seconds": 1, "capped": false, "material_delta": {}, "product_delta": {}}
	var old := true
	for wrong in [{}, {"skimmer_collected": 0}, {"skimmer_collected": 1.0}, {"skimmer_unloaded": true}]:
		ui.show_report(original.merged(wrong))
		old = old and ui._pages() == 0
	_check("旧报告、零值和伪数不新增空页", old)
	ui.show_report(original.merged({"skimmer_collected": 1}))
	_check("只有拾取也有独立页，未到站不出现送达数字", ui._pages() == 1
		and ui._next_label() == "水面清扫 >" and not ui.report.has("skimmer_unloaded"))
	var joined := original.merged({"material_delta": {"organic": -1}, "fuel_used": {"organic": 1},
		"refined": 1, "skimmer_unloaded": 1}, true)
	ui.show_report(joined)
	var labels := []
	for i in 5:
		labels.append(ui._next_label())
		ui.turn(1)
	_check("库存、燃料、精炼顺序不变；仅最后追加水机页，下一页回原概览",
		ui._pages() == 4 and labels == ["库存明细 >", "点火耗材 >", "精炼专线 >", "水面清扫 >", "回概览"]
		and ui.page == 0 and ui.report == joined)
	ui.reset()
	_check("重置后不沿用上一候选报告", ui.report.is_empty() and ui._pages() == 0)


func _init() -> void:
	SaveManager.use_test_directory()
	_geometry()
	_gate()
	_reports()
	_busy()
	_identity()
	_panel()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if passed == EXPECTED and failed == 0 else 1)
