extends "res://tests/test_water_skimmer.gd"

## U：域试验只在夹具内装入初始设备、指定品质和清理起点；所有改装、取件和移交经真实接口。
const ROTOR := "precision_rotor/0"
const FAST := "precision_rotor/4"
const WRECK := "water_-35_26"


func _at_shore(seed_value := 38157) -> bool:
	_fresh(seed_value)
	var w := sim.state
	w.water.equipment = Water.DEEP
	w.industry.discovered["precision_rotor"] = true
	w.industry.products[ROTOR] = 1
	w.industry.products[FAST] = 1
	return _command("skimmer", _build()).ok


func _upgrade(key := ROTOR) -> Dictionary:
	return _offer({"action": "upgrade", "rotor": key})


func _fixture(mark_shallows := false, seed_value := 38157, key := FAST) -> bool:
	if not _at_shore(seed_value):
		return false
	var w := sim.state
	if mark_shallows:
		for id in w.water.finds:
			if w.water.finds[id].item_id != "wet_wreck":
				w.water.taken[id] = true
		if not w.ecology.advance(w, {}):
			return false
	if not w.industry.products.has(key):
		w.industry.products[key] = 1
	return _command("skimmer", _upgrade(key)).ok and _power_boat(true)


func _contract() -> void:
	var w := sim.state
	var q := _upgrade()
	var snapshot := sim.snapshot()
	_check(_view().upgrade_reason == &"ok" and _view().rotors == {ROTOR: 1, FAST: 1}
		and not _view().upgraded and _strict(q) and sim.snapshot() == snapshot, "改装询价只读且逐字段严格复核")
	_check(_upgrade("precision_rotor/00").is_empty() and _upgrade("precision_rotor/5").is_empty()
		and _upgrade("casing/4").is_empty() and _upgrade("bearing/0").is_empty()
		and _offer({"action": "upgrade", "rotor": ROTOR, "price": 0}).is_empty(), "拒非精密转子、品质别名和附加字段")
	w.water.equipment = Water.SURFACE
	_check(_view().upgrade_reason == &"needs_dive" and _upgrade().is_empty() and _reject("skimmer", q),
		"有完整艇仍需玩家潜水能力")
	w.water.equipment = Water.DEEP
	w.robot.pos = Water.SHORE + Vector2.RIGHT * 1.81
	_check(_view().upgrade_reason == &"out_of_range" and _upgrade().is_empty() and _reject("skimmer", q), "远离水站不准改装")
	w.robot.pos = Water.SHORE
	w.industry.production.job = {"parts": {ROTOR: 1}}
	_check(not _view().rotors.has(ROTOR) and _upgrade().is_empty() and _reject("skimmer", q)
		and not _upgrade(FAST).is_empty(), "指定品质预留只能阻止同件扣款")
	w.industry.production.job = {}
	w.industry.discovered.erase("precision_rotor")
	_check(_upgrade().is_empty() and _reject("skimmer", q), "库存孤件不替代真实发现")
	w.industry.discovered["precision_rotor"] = true
	w.industry.products[ROTOR] += 1
	_check(_reject("skimmer", q), "库存与报价不符不改装")
	w.industry.products[ROTOR] -= 1
	_check(_power_boat(true) and _view().upgrade_reason == &"not_idle" and _upgrade().is_empty()
		and _advance(20).is_empty() and _power_boat(false) and _upgrade().is_empty() and _advance(20).is_empty()
		and _reject("skimmer", q), "已开机或空舱返航途中拒升级，回泊后不复用原票")
	var legacy := w.skimmer.snapshot()
	_check(legacy.size() == 10 and not legacy.has("deep") and _roundtrip(), "改装前原十字段可读写")
	q = _upgrade(FAST)
	var stale: Dictionary = _view().working_quote
	var result := _command("skimmer", q)
	_check(result.ok and result.events.size() == 1 and result.events[0].type == &"skimmer_upgraded"
		and sim.state.industry.products == {BEST: 1, ROTOR: 1} and sim.state.industry.coins == 0
		and sim.state.skimmer.snapshot() == legacy.merged({"deep": {"rotor": FAST, "upgraded_tick": 40}}),
		"只扣选中转子，沿用同一船壳和原建造时刻")
	_check(_view().upgraded and _view().upgrade_reason == &"already_upgraded"
		and _view().grade == 0 and _view().deep_grade == 4 and _view().edge_ticks == 12 and _view().deep_edge_ticks == 7
		and _view().pick_ticks == 15 and _view().deep_pick_ticks == 3 and _reject("skimmer", q)
		and _reject("skimmer", stale) and _upgrade().is_empty(), "两档用途分离，同一指令不双扣，原机票失效")
	_check(_power_boat(true) and _advance(50).is_empty() and not _view().target_deep and _view().target_id == FIRST
		and _advance(1).size() == 1 and _view().cargo == {"wet_drum": 1}
		and _advance(36).size() == 1, "先按原耗时及原路径清理首桶，不借用转子加速")


func _depth() -> void:
	if not _check(_fixture(true), "已清全部浅水且有合法潜航艇"):
		return
	var w := sim.state
	_check(_view().remaining == 0 and _view().deep_remaining == 8 and _advance(7).is_empty()
		and _view().target_id == WRECK and _view().position == Vector2(-0.5, 26.5) and _view().target_deep
		and not _view().submerged, "尚在真浅格，即使去打捞残骸也不提前显示潜入")
	_check(_advance(238).is_empty() and _view().submerged and _view().position == w.water.finds[WRECK].position
		and _view().phase == "picking" and _advance(2).is_empty() and not w.water.taken.has(WRECK),
		"转子35格真航行，临近完成仍不取件")
	var events := _advance(1)
	_check(events.size() == 1 and events[0].type == &"skimmer_collected" and events[0].payload.waste_id == WRECK
		and events[0].payload.position == _view().position and w.water.taken.size() == 16 and _view().cargo == {"wet_wreck": 1}
		and w.cargo.is_empty() and w.water.station.input.is_empty(), "248步后唯一完整残骸在艇，不先入站")
	_check(_power_boat(false) and _roundtrip() and _advance(244).is_empty() and not _view().submerged
		and _view().phase == "returning" and _view().target_deep and _view().cargo == {"wet_wreck": 1},
		"载货停机与读档不丢目标，过浅水时浮出")
	w = sim.state
	events = _advance(1)
	_check(events.size() == 1 and events[0].type == &"skimmer_unloaded" and events[0].payload.waste_id == WRECK
		and events[0].payload.position == _view().dock and w.facility_input_used(w.water.station) == 3
		and w.water.station.input == {"wet_wreck": 1} and _view().phase == "idle", "493步靠泊，实际输入占3格")
	_check(_advance(59).is_empty() and w.water.station.output == {"metal": 4, "plastic": 1} and w.materials.is_empty()
		and _view().remaining == 0 and _view().deep_remaining == 7 and _roundtrip(), "水站按供电批次拆解，不直接增益总库")


func _contested() -> void:
	if not _fixture(true, 2024, ROTOR):
		_check(false, "同件深潜夹具正常")
		return
	var w := sim.state
	_check(_advance(434).is_empty() and _view().phase == "picking" and not w.water.taken.has(WRECK)
		and not w.skimmer.can_idle_skip(w), "普通转子仍需35×12+15步")
	w.robot.pos = w.water.finds[WRECK].position
	var above := []
	w.water.collect(w, 0.1, above)
	var dove: bool = above.is_empty() and not w.water.taken.has(WRECK) and w.water.form(w.robot.pos) == Water.SURFACE \
		and _command("water_layer", {"diving": true}).ok
	var both := sim.advance_to(435)
	_check(dove and both.filter(func(e): return e.type == &"waste_collected" and e.payload.waste_id == WRECK).size() == 1
		and w.cargo == {"wet_wreck": 1} and w.water.taken.size() == 16 and not w.skimmer.has_buffered()
		and _view().phase == "returning", "玩家同拍优先取走真实深件，艇只空舱原路返航")
	_check(_roundtrip() and _advance(419).is_empty() and _view().phase == "idle" and sim.state.water.station.input.is_empty()
		and sim.state.skimmer.totals() == {"collected": 0, "unloaded": 0}, "空返可重开，不额外送货或充流水")
	if not _at_shore():
		return
	var q := _upgrade()
	var blocked := sim.state.water.tiles.duplicate()
	for y in range(1, 63):
		sim.state.water.tiles[y * (Water.WIDTH + 1) + 32] = Water.REEF
	_check(_reject("skimmer", q) and sim.state.industry.products[ROTOR] == 1 and not _view().upgraded,
		"切断深浅通路，确认阶段拒收转子，不为不可达目标发货")
	sim.state.water.tiles = blocked


func _stalled() -> void:
	if not _fixture(true):
		_check(false, "饱和夹具正常")
		return
	var w := sim.state
	_advance(492)
	var station := w.water.station
	station.output = {"plastic": 36}
	station.input = {"wet_drum": 2}
	_check(_advance(1).is_empty() and _view().phase == "blocked" and w.facility_input_used(station) == 4
		and w.skimmer.has_buffered() and station.blocked and station.job.is_empty()
		and w.skimmer.can_idle_skip(w), "真站仅余两格，不能拆分3格残骸，明确堵泊才静止")
	var snapshot := sim.snapshot()
	var counts := w.skimmer.totals()
	_check(not w.skimmer.advance_idle(w, w.tick) and not w.skimmer.advance_idle(w, w.tick - 1)
		and not w.skimmer.advance_idle(w, 0.0) and sim.snapshot() == snapshot, "无前进、错钟和浮点起点均不可快进")
	station.input["wet_drum"] = 1
	_check(not w.skimmer.can_idle_skip(w), "剩余空间足够实卸，不受站内 blocked 标记蒙蔽")
	station.input["wet_drum"] = 2
	station.blocked = false
	_check(not w.skimmer.can_idle_skip(w), "尚未实际尝试投产不得推断永久堵塞")
	station.blocked = true
	station.output["plastic"] = 28
	_check(not w.skimmer.can_idle_skip(w), "重算批次可生产时即使标记旧阻塞仍拒绝跳钟")
	station.output["plastic"] = 36
	_check(sim._advance_idle(w.tick, w.tick + 1296000).ok and w.skimmer.totals() == counts
		and w.skimmer.snapshot() == snapshot.skimmer and sim.snapshot().water == snapshot.water
		and w.skimmer.has_buffered() and _view().phase == "blocked", "十二小时静止推进只同步艇钟，不扣取或复制货物")
	_check(_command("collect_output", {"facility_id": Water.WET}).ok and not w.skimmer.can_idle_skip(w)
		and _advance(60).is_empty() and _view().phase == "blocked" and _advance(1).size() == 1
		and station.input == {"wet_wreck": 1} and w.skimmer.totals() == {"collected": 1, "unloaded": 1},
		"跳钟后先领箱，复工首拍即推进，60步后释放，下一拍只卸一次")


## 只在开局预置装机条件，真实图全空前不手动移除水废。逐步核对艇物理所在格和每次交接。
func _entire_sea(seed_value: int, rotor_grade: int) -> bool:
	if not _fixture(false, seed_value, "precision_rotor/%d" % rotor_grade):
		return false
	var w := sim.state
	var seen := {}
	var onboard := ""
	var last: Vector2 = w.water.skimmer_dock()
	var deep_count := 0
	var last_deep := false
	var saw_surface := false
	var saw_depth := false
	for tick in range(1, 20001):
		var data := sim._advance_automation(tick - 1, tick)
		if not data.ok:
			return false
		var m := w.skimmer.marker(w)
		var pos: Vector2 = m.position
		var cell := Vector2i(pos.floor())
		if cell.x > 0 or cell.x <= -Water.WIDTH or cell.y < 1 or cell.y >= 63:
			return false
		var depth: int = w.water.tiles[cell.y * (Water.WIDTH + 1) - cell.x]
		if depth not in [Water.SURFACE, Water.DEEP] or m.submerged != (depth == Water.DEEP):
			return false
		if m.submerged:
			if not m.target_deep:
				return false
			saw_depth = true
		elif m.target_deep:
			saw_surface = true
		if m.target_deep and m.remaining != 0:
			return false
		var delta := pos - last
		var speed: int = [12, 10, 9, 8, 7][rotor_grade] if m.target_deep or last_deep else 12
		if delta.length() > 1.0 / speed + 0.00001 or (delta.x != 0 and delta.y != 0):
			return false
		last = pos
		last_deep = m.target_deep
		for e in data.events:
			var p: Dictionary = e.payload
			if e.type == &"skimmer_collected":
				if not onboard.is_empty() or seen.has(p.waste_id) or p.position != pos or p.quantity != 1 \
						or w.water.finds[p.waste_id].position != pos or p.item_id != w.water.finds[p.waste_id].item_id \
						or m.cargo != {p.item_id: 1} or not w.water.taken.has(p.waste_id):
					return false
				if p.item_id == "wet_wreck":
					if seen.size() < 15 or not m.submerged or w.unit_of(p.item_id) != 3:
						return false
					deep_count += 1
				onboard = p.waste_id
				seen[onboard] = true
			elif e.type == &"skimmer_unloaded":
				if onboard != p.waste_id or pos != m.dock or p.position != pos or p.quantity != 1 or not m.cargo.is_empty():
					return false
				onboard = ""
		if w.water.taken.size() != seen.size() or w.skimmer.has_buffered() != (onboard != ""):
			return false
		if not w.water.station.output.is_empty() and not _command("collect_output", {"facility_id": Water.WET}).ok:
			return false
		if seen.size() == 23 and onboard.is_empty() and w.water.station.input.is_empty():
			break
	return seen.size() == 23 and deep_count == 8 and saw_surface and saw_depth and _view().remaining == 0 \
		and _view().deep_remaining == 0 and w.skimmer.totals() == {"collected": 23, "unloaded": 23} \
		and w.materials == {"metal": 39, "plastic": 30, "organic": 16} and w.skimmer.can_idle_skip(w) and _roundtrip()


func _init() -> void:
	SaveManager.use_test_directory()
	_check(_at_shore() and not _upgrade().is_empty(), "首区真泊口、潜水与已造转子允许改装")
	_check(sim.state.skimmer.has_method("advance_idle"), "静止艇有核验时钟的快进接口")
	_contract()
	_depth()
	_contested()
	_stalled()
	for i in 3:
		var seed_value: int = [0, 38157, ConfigLoader.MAX_WORLD_SEED][i]
		_check(_entire_sea(seed_value, i * 2), "种子%d 全23件先浅后深，逐格验证真海图、独舱、到站和39/30/16" % seed_value)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
