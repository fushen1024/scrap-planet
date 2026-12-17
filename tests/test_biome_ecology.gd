extends SceneTree

## 06.1 真实关卡与西部水道；用隔离夹具准备周转金和清场，非玩家开局旅程。
const Ecology := preload("res://systems/eco/ecology.gd")
const WEST := "west_water"
const BUY := &"buy_specimen"
const ADD := &"introduce_species"
const EXPECTED := 50
const INDUSTRY := ["industrial", "factory", "dock", "urban"]
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _init() -> void:
	SaveManager.use_test_directory()
	var w := _world(1)
	_check("新版生态账可显式区分陆地和西水域", w.ecology.snapshot().version == 2
			and w.ecology.has_method("water_populations"))
	if not failed:
		_land()
		_water()
		_legacy()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))


func _world(level: int, code := 2024) -> WorldState:
	var w := WorldState.new()
	w.setup(ConfigLoader.load_level_config(level - 1, code))
	w.industry.coins = 2000
	w.ecology.bind_active(w)
	return w


func _clean(w: WorldState) -> bool:
	for id in w.wastes.keys():
		while w.has_waste(id):
			w.take_one_waste(id)
	return w.ecology.advance(w, {})


func _cmd(w: WorldState, op: StringName, id: String, amount := 1, wet := false) -> Dictionary:
	var payload := {"world_seed": w.world_seed, "level_id": w.level_id, "species": id, "quantity": amount}
	if wet:
		payload.zone = WEST
	return w.ecology.command(w, op, payload)


func _deny(w: WorldState, op: StringName, id: String, wet := false, reason := &"") -> bool:
	var before := w.to_save()
	var result := _cmd(w, op, id, 1, wet)
	return not result.ok and result.events.is_empty() and (reason == &"" or result.code == reason) and w.to_save() == before


func _supports(w: WorldState, industrial: bool) -> bool:
	var e := w.ecology
	var row := e.view(w)
	if not e.can_idle_skip(w) or not e.populations(w).is_empty() or row.supported == industrial:
		return false
	if industrial:
		return row.profile == "industrial" and row.goals.species.is_empty() and _deny(w, ADD, "fiber_grass")
	if row.rows.size() not in [2, 3] or row.goals.species.size() != row.rows.size():
		return false
	var foreign := "fiber_grass" if row.profile != "meadow" else "dune_grass"
	if not _deny(w, BUY, foreign) or not _deny(w, ADD, foreign):
		return false
	var plant: Dictionary = row.rows[0]
	var animal: Dictionary = row.rows.back()
	if not _cmd(w, BUY, animal.species, 2).ok or not _deny(w, ADD, animal.species) or not _clean(w):
		return false
	if not _deny(w, ADD, animal.species, false, &"host_missing") or animal.required_host != 3 or animal.pair_min != 2:
		return false
	var cost: int = 2 * animal.price
	for item in row.rows:
		if item.action == "plant":
			cost += 3 * item.price
			if not _cmd(w, BUY, item.species, 3).ok or not _cmd(w, ADD, item.species, 3).ok:
				return false
	if w.industry.coins != 2000 - cost or not _cmd(w, ADD, animal.species).ok or e.can_idle_skip(w):
		return false
	w.tick = animal.period_ticks
	if not e.advance(w, {}) or e.populations(w)[animal.species] != 1 or not _cmd(w, ADD, animal.species).ok:
		return false
	w.tick += animal.period_ticks - 1
	if not e.advance(w, {}) or e.populations(w)[animal.species] != 2:
		return false
	w.tick += 1
	if not e.advance(w, {}) or e.populations(w)[animal.species] != 3:
		return false
	w.tick += 1296000
	if not e.advance(w, {}) or not w.materials.is_empty():
		return false
	for item in row.rows:
		if e.populations(w)[item.species] != item.limit or row.goals.species[item.species] != item.goal:
			return false
	if plant.species != "fiber_grass" and not _deny(w, &"harvest_fiber", "fiber_grass"):
		return false
	var clone := Ecology.new()
	return clone.restore(w, JSON.parse_string(JSON.stringify(e.snapshot())), 20, {}) and clone.snapshot() == e.snapshot()


func _land() -> void:
	var levels := ConfigLoader.load_level_list()
	for item in levels:
		var w := _world(item.id)
		_check("%02d %s %s 适生、扣款、配对、上限和重开" % [item.id, item.biome, w.ecology.view(w).profile],
				_supports(w, item.biome in INDUSTRY))
	for code in [0, 2147483647]:
		var valid := true
		for item in levels:
			var w := _world(item.id, code)
			var e := w.ecology
			var data := e.view(w)
			valid = valid and data.supported == (item.biome not in INDUSTRY) and e.can_idle_skip(w)
			w.tick = 1296000
			valid = valid and e.skip_idle(w, w.tick) and e.can_idle_skip(w) and e.snapshot().plots.is_empty()
		_check("极端种子 %d 无空生境漏判或幽灵种群" % code, valid)
	var dry := _world(5)
	var e := dry.ecology
	var data := e.view(dry)
	_check("视图显示实际生境和原始群系", data.get("biome") == "desert" and is_same(data.get("fallback"), false))
	var isolated := false
	if e.has_method("descriptor"):
		var info: Dictionary = e.call("descriptor", dry)
		info.anchors.clear()
		info.species.clear()
		var again: Dictionary = e.call("descriptor", dry)
		isolated = not again.anchors.is_empty() and not again.species.is_empty()
	_check("场景共享锚点副本，不可修改域配置", isolated)
	_check("沙地真种群", _clean(dry) and _cmd(dry, BUY, "dune_grass").ok and _cmd(dry, ADD, "dune_grass").ok)
	var away := _world(9)
	away.ecology = e
	e.bind_active(away)
	away.tick = 899
	_check("休眠旧区不串到林地", e.advance(away, {}) and e.populations(away).is_empty() and not e.can_idle_skip(away)
			and e.snapshot().plots["5"].elapsed.dune_grass == 899)
	var clone := Ecology.new()
	var saved := e.snapshot()
	_check("远区必须独立重建核实", not clone.restore(away, saved, 20, {})
			and clone.restore(away, saved, 20, {"5": dry}))
	away.tick += 1
	_check("重开后远区到点只长一次", clone.advance(away, {"5": dry}) and clone.advance(away, {})
			and clone.snapshot().plots["5"].populations.dune_grass == 2)
	var bad := saved.duplicate(true)
	bad.plots["5"].populations = {"copper_pine": 1}
	bad.plots["5"].elapsed = {"copper_pine": 899}
	away.tick -= 1
	_check("同一存档不能把沙地物种偷换成林地物种", not e.restore(away, bad, 20, {"5": dry}) and e.snapshot() == saved)


## 站位是合成阈值夹具，正式层命令和拾取回执仍须真实发生。
func _collect(sim: Simulation, count: int) -> bool:
	var w := sim.state
	for id in w.water.finds:
		if w.water.taken.size() >= count:
			break
		if w.water.taken.has(id):
			continue
		var row: Dictionary = w.water.finds[id]
		var layer := w.water.find_layer(id)
		if layer < WorldState.Water.SURFACE:
			return false
		if layer > w.water.equipment:
			continue
		w.robot.pos = row.position
		w.water.sync_layer(w.robot.pos)
		if layer == WorldState.Water.DEEP and not w.water.diving:
			if not sim.submit({"type": "water_layer", "payload": {"diving": true}}).ok:
				return false
		w.cargo.clear()
		var events := []
		w.water.collect(w, 0.1, events)
		if events.size() != 1 or events[0].type != &"waste_collected" \
				or events[0].payload.waste_id != id or w.cargo != {row.item_id: 1}:
			return false
		w.water.collect(w, 0.1, events)
		if events.size() != 1 or w.cargo != {row.item_id: 1}:
			return false
	w.cargo.clear()
	if w.water.diving and not sim.submit({"type": "water_layer", "payload": {"diving": false}}).ok:
		return false
	return w.water.taken.size() == count


func _water() -> void:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, 38157))
	var w := sim.state
	w.industry.coins = 2000
	var e := w.ecology
	_check("独立西部水域不借用陆地清理率", _clean(w) and e.view(w).quality == 10000 and e.view(w).west_water.quality == 0
			and not e.view(w).west_water.rows.is_empty() and _deny(w, BUY, "coastal_kelp"))
	_check("付费藻苗不等于持有浮航模块", _cmd(w, BUY, "coastal_kelp", 3, true).ok
			and _deny(w, ADD, "coastal_kelp", true, &"equipment_required"))
	w.materials = {"metal": 11, "plastic": 7, "organic": 4}
	_check("浮航后仍须水面清理", w.water.install(w, "float") == &""
			and _deny(w, ADD, "coastal_kelp", true, &"unsuitable_habitat"))
	_check("11/23 低于半数拒种", _collect(sim, 11) and e.advance(w, {}) and _deny(w, ADD, "coastal_kelp", true, &"unsuitable_habitat"))
	_check("12/23 海藻已适配而浮叶仍须等待", _collect(sim, 12) and e.advance(w, {}) and e.view(w).west_water.rows[0].can_introduce
			and e.view(w).west_water.rows[1].reason == &"unsuitable_habitat")
	_check("可浮航的十五件足以种藻和浮叶", _collect(sim, 15) and e.advance(w, {})
			and e.view(w).west_water.quality == 6521 and _cmd(w, ADD, "coastal_kelp", 3, true).ok
			and _cmd(w, BUY, "floating_leaf", 1, true).ok and _cmd(w, ADD, "floating_leaf", 1, true).ok)
	_check("礁鱼必须有潜水能力", _cmd(w, BUY, "reef_fish", 2, true).ok
			and _deny(w, ADD, "reef_fish", true, &"equipment_required"))
	_check("潜水不替代环境质量", w.water.install(w, "dive") == &""
			and _deny(w, ADD, "reef_fish", true, &"unsuitable_habitat"))
	_check("20/23 鱼群未达标", _collect(sim, 20) and e.advance(w, {}) and _deny(w, ADD, "reef_fish", true, &"unsuitable_habitat"))
	_check("21/23 能放鱼但并非完整清理", _collect(sim, 21) and e.advance(w, {}) and e.view(w).west_water.rows[2].can_introduce
			and e.view(w).west_water.cleanliness < 10000)
	_check("清理全部真实水域并放归，不污染首区陆地种群", _collect(sim, 23) and e.advance(w, {})
			and _cmd(w, ADD, "reef_fish", 2, true).ok and e.populations(w).is_empty()
			and e.water_populations(w) == {"coastal_kelp": 3, "floating_leaf": 1, "reef_fish": 2})
	var saved := e.snapshot()
	var bad := saved.duplicate(true)
	bad.plots[WEST].populations.coastal_kelp = 2
	_check("伪造缺宿主鱼群拒绝", not e.restore(w, bad, 20, {}) and saved == e.snapshot())
	var away := _world(2, 38157)
	away.water = w.water
	away.water.bind_map(ConfigLoader.load_level_config(1, w.world_seed))
	_check("非首区重开西水域仅保留真实存量", away.ecology.restore(away, saved, 20, {}) and not away.ecology.can_idle_skip(away)
			and away.ecology.water_populations(away).is_empty() and away.ecology.view(away).west_water.is_empty()
			and _deny(away, BUY, "coastal_kelp", true))
	away.tick += 2700
	_check("休眠水域按相同时钟复育", away.ecology.advance(away, {})
			and away.ecology.snapshot().plots[WEST].populations.reef_fish == 3)
	var home := _world(1, 38157)
	home.tick = away.tick
	home.water = away.water
	home.water.bind_map(ConfigLoader.load_level_config(0, home.world_seed))
	home.ecology = away.ecology
	home.ecology.bind_active(home)
	_check("西水域异地重开再回访，物种和渲染位置都可还原", home.ecology.water_populations(home).reef_fish == 3
			and home.ecology.descriptor(home, true) == e.descriptor(w, true))
	home.map_id = "test_map_64"
	_check("同级同种子的测试图不得沿用真实西水域", home.ecology.water_populations(home).is_empty()
			and _deny(home, BUY, "coastal_kelp", true))
	var dry := _world(1, 38157)
	_check("全新的水域不能加载既有鱼群", not dry.ecology.restore(dry, saved, 20, {}))


func _legacy() -> void:
	var w := _world(1)
	var e := w.ecology
	_clean(w)
	_cmd(w, BUY, "fiber_grass", 2)
	_cmd(w, ADD, "fiber_grass")
	w.tick = 899
	e.advance(w, {})
	var current := e.snapshot()
	var old := current.duplicate(true)
	old.version = 1
	var valid := true
	for version in range(16, 20):
		var clone := Ecology.new()
		valid = valid and clone.restore(w, JSON.parse_string(JSON.stringify(old)), version, {}) and clone.snapshot() == current
	_check("v16–19 已购库存和旧岸口半周期无损迁移", valid)
	old.stock = {"dune_grass": 1}
	_check("旧账不得夹带新种或降级新版有货账", not e.restore(w, old, 19, {}) and not e.restore(w, current, 19, {})
			and e.snapshot() == current)
	_check("新账不得接收未知版本、错图、伪造价格", not e.restore(w, current.merged({"version": 3}, true), 20, {})
			and not e.restore(w, current.merged({"prices": {}}), 20, {}) and e.snapshot() == current)
