extends "res://tests/test_renewable_industry.gd"

## T：只在夹具内预置发现与库存，航行、拾取、移交、加工仍走公开命令及共享调度。
const BASIC := "casing/0"
const BEST := "casing/4"
const FIRST := "water_-3_26"


func _fresh(seed_value := 38157) -> void:
	sim.setup(ConfigLoader.load_level_config(0, seed_value))
	sim.state.industry.discovered = {"casing": true}
	sim.state.industry.products = {BASIC: 1, BEST: 1}
	sim.state.water.equipment = Water.SURFACE
	sim.state.robot.pos = Water.SHORE


func _view() -> Dictionary:
	return sim.query({"kind": "skimmer"})


func _offer(request: Dictionary) -> Dictionary:
	return sim.query({"kind": "skimmer_quote", "request": request})


func _build(key := BASIC) -> Dictionary:
	return _offer({"action": "build", "casing": key})


func _power_boat(on: bool) -> bool:
	var q := _offer({"action": "set_working", "working": on})
	return not q.is_empty() and _command("skimmer", q).ok


func _launch(seed_value := 38157, key := BASIC) -> bool:
	_fresh(seed_value)
	return _command("skimmer", _build(key)).ok and _power_boat(true)


func _advance(n: int) -> Array:
	var events := []
	while n > 0:
		var step := mini(16, n)
		var data := sim._advance_automation(sim.state.tick, sim.state.tick + step)
		if not data.ok:
			_check(false, "水艇调度完整到达目标步")
			break
		events.append_array(data.events.filter(func(e): return e.type in [&"skimmer_collected", &"skimmer_unloaded"]))
		n -= step
	return events


func _roundtrip() -> bool:
	var original := sim.snapshot()
	return sim.restore(JSON.parse_string(JSON.stringify(original, "", true, true))).ok and sim.snapshot() == original


func _strict(q: Dictionary) -> bool:
	if q.is_empty() or not _reject("skimmer", q.merged({"other": 1})):
		return false
	for field in q:
		var bad := q.duplicate()
		bad.erase(field)
		if not _reject("skimmer", bad):
			return false
		bad[field] = float(q[field]) if q[field] is int else null
		if not _reject("skimmer", bad):
			return false
	return true


func _construction() -> void:
	_fresh()
	var w := sim.state
	var q := _build()
	_check(_view().casings == {BASIC: 1, BEST: 1} and not _view().installed and w.skimmer.cargo().is_empty(),
		"仅展示实有且未预留外壳，不赠送设备")
	var snap := sim.snapshot()
	_check(not q.is_empty() and _build() == q and snap == sim.snapshot() and _strict(q), "报价不改状态，逐字段验型")
	_check(_build("casing/00").is_empty() and _build("casing/5").is_empty() and _build("filter/0").is_empty()
		and _offer({"action": "build", "casing": BASIC, "price": 0}).is_empty(), "拒错误产品、越界品级和附加参数")
	w.water.equipment = 0
	_check(_build().is_empty() and _reject("skimmer", q), "未浮航不能安装，旧报价不能越权")
	w.water.equipment = Water.SURFACE
	w.robot.pos = Water.SHORE + Vector2.RIGHT * 1.81
	_check(_build().is_empty() and _reject("skimmer", q), "离开首区实站范围报价失效")
	w.robot.pos = Water.SHORE
	w.industry.production.job = {"parts": {BASIC: 1}}
	_check(not _view().casings.has(BASIC) and _build().is_empty() and _reject("skimmer", q), "生产预留阻断同品外壳支出")
	w.industry.production.job = {}
	w.industry.products[BASIC] += 1
	_check(_reject("skimmer", q), "实存量改变后不能提交旧报价")
	w.industry.products[BASIC] -= 1
	var result := _command("skimmer", q)
	_check(result.ok and result.events.size() == 1 and result.events[0].type == &"skimmer_built"
		and w.industry.products == {BEST: 1} and w.industry.coins == 0 and not _view().working
		and _view().position == Vector2(0.5, 26.5) and _view().remaining == 15, "确扣一件，停于真实水面泊口，深水不纳入")
	_check(_reject("skimmer", q) and _build(BEST).is_empty() and w.skimmer.can_idle_skip(w), "禁止重复施工，未出航可快进")
	var on: Dictionary = _view().working_quote
	_check(_strict(on) and _command("skimmer", on).ok and _reject("skimmer", on)
		and not w.skimmer.can_idle_skip(w) and _power_boat(false) and _reject("skimmer", on), "同指令不双发，重开工也需新报价")
	_check(_offer({"action": "set_working", "working": 1}).is_empty() and _power_boat(true)
		and _reject("skimmer", on), "启停只认布尔值，拒历史会话令牌")


func _voyage() -> void:
	if not _check(_launch(), "首区实装后显式开机"):
		return
	var w := sim.state
	_check(_advance(12).is_empty() and _view().position == Vector2(-0.5, 26.5) and _view().target_id == FIRST
		and _view().phase == "outbound" and w.water.taken.is_empty(), "首格实航，负坐标与首桶一致，不提前标记")
	_check(_advance(24).is_empty() and _view().position == w.water.finds[FIRST].position
		and _view().phase == "picking" and _advance(14).is_empty() and w.water.taken.is_empty(), "到点再作业，最后一拾取步前不减地面")
	var events := _advance(1)
	_check(events.size() == 1 and events[0].type == &"skimmer_collected" and events[0].payload.waste_id == FIRST
		and _view().cargo == {"wet_drum": 1} and w.skimmer.has_buffered() and w.water.taken == {FIRST: true}
		and w.water.station.input.is_empty() and w.cargo.is_empty() and w.materials.is_empty(), "第51步移交完整一件到独立艇舱")
	var sample := w.skimmer.cargo()
	sample.clear()
	var view := _view()
	view.cargo.clear()
	_check(w.skimmer.cargo() == {"wet_drum": 1} and w.skimmer.totals() == {"collected": 1, "unloaded": 0},
		"外部改视图和库存副本不能篡改艇舱")
	_check(_power_boat(false) and _advance(35).is_empty() and w.water.station.input.is_empty()
		and _view().phase == "returning" and not _view().working, "停机仍需带货走完返程，不远程入库")
	events = _advance(1)
	_check(events.size() == 1 and events[0].type == &"skimmer_unloaded" and events[0].payload.position == _view().dock
		and events[0].payload.waste_id == FIRST and _view().phase == "idle" and w.water.station.input == {"wet_drum": 1}
		and not w.skimmer.has_buffered() and w.skimmer.totals() == {"collected": 1, "unloaded": 1}, "第87步靠泊才交给真实水站")
	_check(_advance(60).is_empty() and w.water.station.output == {"metal": 1, "plastic": 2} and w.materials.is_empty()
		and w.water.taken.size() == 1, "水站按供电拆解并留在本地，关闭后不再起航")


func _race() -> void:
	if not _launch():
		_check(false, "同物冲突夹具正常")
		return
	var w := sim.state
	_advance(50)
	w.robot.pos = w.water.finds[FIRST].position
	var both := sim.advance_to(51)
	_check(both.filter(func(e): return e.type == &"waste_collected" and e.payload.waste_id == FIRST).size() == 1
		and w.cargo == {"wet_drum": 1} and w.water.taken == {FIRST: true}
		and _view().phase == "returning" and not w.skimmer.has_buffered(), "玩家同拍先拾，艇无权重复认领")
	var snap := sim.snapshot()
	_check(not w.skimmer.step(w, []) and sim.snapshot() == snap, "同一拍不能二次调度或重复卸舱")
	_check(_roundtrip() and _advance(35).is_empty() and _view().phase == "idle"
		and sim.state.water.station.input.is_empty() and _view().position == _view().dock, "空舱原路返泊，重开后也是一件")
	_check(_advance(1).is_empty() and _view().target_id == "water_-6_26", "再出发只选真实剩余目标")
	var stop: Dictionary = _view().working_quote
	_check(_roundtrip() and _reject("skimmer", stop) and _power_boat(false) and _advance(1).is_empty()
		and _view().phase == "idle", "同一世界读档后旧指令无效，中途停机按离岸距离返航")
	_launch()
	_advance(47)
	_check(_power_boat(false) and _view().phase == "returning" and _power_boat(true) and _roundtrip()
		and _advance(36).is_empty() and sim.state.water.taken.is_empty() and _view().phase == "idle",
		"停机取消未完成作业，重复启用不带走半件、不截断返航")


func _busy() -> void:
	if not _launch():
		_check(false, "预留竞争夹具正常")
		return
	var w := sim.state
	_advance(86)
	var other := {"wet_wreck": 2}
	var held := w.reserve_batch(other, w.water.station)
	_check(held.ticket != 0 and _advance(1).is_empty() and w.water.station.input.is_empty()
		and w.skimmer.cargo() == {"wet_drum": 1} and _view().phase == "blocked" and _view().position == _view().dock,
		"有预留就等位，不绕开真实交接和容量")
	w.cancel_batch(held.ticket)
	_check(_advance(1).size() == 1 and w.water.station.input == {"wet_drum": 1}
		and w.skimmer.cargo().is_empty() and other == {"wet_wreck": 2}, "释放预留后只移交一次，另舱货物未碰")
	_launch()
	_check(_command("set_power", {"source_id": "starter", "enabled": false}).ok
		and _advance(900).size() == 7 and _view().phase == "blocked" and sim.state.water.taken.size() == 4
		and sim.state.facility_input_used(sim.state.water.station) == 6 and sim.state.water.station.output.is_empty(),
		"断电仍航行，三件原料塞满真实队列，第四件等泊")
	_check(_power_boat(false) and _roundtrip() and _advance(180).is_empty() and _view().phase == "blocked"
		and sim.state.skimmer.has_buffered() and not sim.state.skimmer.can_idle_skip(sim.state), "停机、重载继续等位，不能吞货或跳过阻塞")
	_check(_command("set_power", {"source_id": "starter", "enabled": true}).ok
		and _advance(60).is_empty() and _view().phase == "blocked" and _advance(1).size() == 1
		and _advance(120).is_empty() and _view().phase == "idle" and sim.state.water.taken.size() == 4
		and sim.state.water.station.output == {"metal": 4, "plastic": 8}, "先前在制释放后下一拍才可卸，停机请求不丢第四桶")


func _profile(seed_value: int, key: String, edge: int, pick: int) -> bool:
	_fresh(seed_value)
	var w := sim.state
	w.water.equipment = Water.DEEP
	w.industry.products = {key: 1}
	var q := _build(key)
	if q.is_empty() or q.edge_ticks != edge or q.pick_ticks != pick or not _command("skimmer", q).ok or not _power_boat(true):
		return false
	var seen := {}
	var cargo_id := ""
	var last: Vector2 = w.water.skimmer_dock()
	var first_tick := 0
	var last_tick := 0
	for tick in range(1, 12001):
		var data := sim._advance_automation(tick - 1, tick)
		if not data.ok:
			return false
		var m := w.skimmer.marker(w)
		var pos: Vector2 = m.position
		var delta := pos - last
		if not w.water.skimmer_cell(Vector2i(pos.floor())) or delta.length() > 1.0 / edge + 0.00001 or (delta.x != 0 and delta.y != 0):
			return false
		last = pos
		for e in data.events:
			var p: Dictionary = e.payload
			if e.type == &"skimmer_collected":
				if not cargo_id.is_empty() or seen.has(p.waste_id) or p.position != pos or p.quantity != 1 \
						or w.water.finds[p.waste_id].position != pos or p.item_id != w.water.finds[p.waste_id].item_id \
						or m.cargo != {p.item_id: 1} or not w.water.taken.has(p.waste_id):
					return false
				cargo_id = p.waste_id
				seen[cargo_id] = true
				if first_tick == 0:
					first_tick = tick
			elif e.type == &"skimmer_unloaded":
				if cargo_id != p.waste_id or pos != m.dock or p.position != pos or p.quantity != 1 or not m.cargo.is_empty():
					return false
				cargo_id = ""
				if last_tick == 0:
					last_tick = tick
		if w.water.taken.size() != seen.size() or w.skimmer.has_buffered() != (cargo_id != ""):
			return false
		if seen.size() == 15 and cargo_id.is_empty():
			break
	if first_tick != 3 * edge + pick or last_tick != 6 * edge + pick:
		return false
	if seen.size() != 15 or w.skimmer.totals() != {"collected": 15, "unloaded": 15} or not w.skimmer.can_idle_skip(w):
		return false
	for id in w.water.finds:
		if seen.has(id) != (w.water.finds[id].item_id != "wet_wreck"):
			return false
	if not w.materials.is_empty() or not _command("collect_output", {"facility_id": Water.WET}).ok:
		return false
	return _advance(60).is_empty() and _command("collect_output", {"facility_id": Water.WET}).ok \
		and w.materials == {"metal": 7, "plastic": 22, "organic": 16} and w.water.taken.size() == 15 \
		and w.water.station.input.is_empty() and _view().remaining == 0 and _roundtrip()


func _profiles() -> void:
	for i in 5:
		var seed_value: int = [0, 2024, 38157, ConfigLoader.MAX_WORLD_SEED, 1][i]
		_check(_profile(seed_value, "casing/%d" % i, [12, 10, 9, 8, 7][i], [15, 12, 9, 6, 3][i]),
			"种子%d/品质%d 逐步四邻航行，15件各装卸一次、深8不动，最终7/22/16" % [seed_value, i])


func _forged_route() -> void:
	if not _launch():
		_check(false, "异常航线夹具正常")
		return
	_advance(12)
	var out := sim.snapshot()
	var swapped := out.duplicate(true)
	swapped.skimmer.target_id = "water_-6_26"
	_check(not Simulation.new().restore(swapped).ok and sim.snapshot() == out,
		"不能伪造为第二桶航线跳过未拾近邻")
	var impossible := out.duplicate(true)
	impossible.skimmer.merge({"phase": "returning", "cargo": {"wet_drum": 1}, "progress": 1, "picked": 15}, true)
	impossible.water.taken = [FIRST]
	_check(not Simulation.new().restore(impossible).ok and sim.snapshot() == out,
		"即使海图已扣一件，航时不足也不得伪造载货返航")


func _init() -> void:
	SaveManager.use_test_directory()
	_fresh()
	if _check(not _build().is_empty(), "实际浮航、靠岸且有明确防水外壳才可装配"):
		_construction()
		_voyage()
		_race()
		_busy()
		_profiles()
		_forged_route()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
