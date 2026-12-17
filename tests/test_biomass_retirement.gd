extends "res://tests/test_kelp_power_system.gd"

## AL / 05.3 与 06.2。这里用隔离夹具探查命令和调度边界，不充当玩家旅程。
const RETIRE := "retire_biomass"
const Terminal := preload("res://tests/test_planet_integration.gd")


## 由正式 codec 导入夹具的历史快移资格，不写实际到访表。
func _retirement_fixture() -> Simulation:
	var s := Simulation.new()
	s.setup(ConfigLoader.load_level_config(0, SEED))
	return s if Terminal.legacy_fixture_access(s, 3) else null


func _offer(s: Simulation) -> Dictionary:
	return s.query({"kind": "power"}).get("retire_quote", {})


func _retire(s: Simulation, q: Dictionary) -> Dictionary:
	return s.submit({"type": RETIRE, "payload": q})


func _reject(s: Simulation, q: Dictionary) -> bool:
	var before := s.snapshot()
	var action := _retire(s, q)
	return not action.ok and action.events.is_empty() and action.data.is_empty() and s.snapshot() == before


func _switch(s: Simulation, on: bool) -> bool:
	return s.submit({"type": "set_power", "payload": {"source_id": "region_%02d" % s.state.level_id, "enabled": on}}).ok


func _local() -> bool:
	var s := _retirement_fixture()
	if not _check("空位与停用的太阳能机均无报废入口", s != null and _offer(s).is_empty() and _plant(s.state, "solar")
			and _switch(s, false) and _offer(s).is_empty() and _reject(s, {})):
		return false
	s = _retirement_fixture()
	if not _check("在运机组不能报废，停机仍保留环保义务", _plant(s.state) and _offer(s).is_empty()
			and _switch(s, false) and s.query({"kind": "remediation"}).industrial_load == 1):
		return false
	var before := s.snapshot()
	var q := _offer(s)
	if not _check("报价只读且可重复获取", not q.is_empty() and q == _offer(s)
			and q == s.query({"kind": "industry"}).power.retire_quote and s.snapshot() == before):
		return false
	var exact := true
	for key in q:
		var less := q.duplicate()
		less.erase(key)
		exact = exact and _reject(s, less) and _reject(s, q.merged({key: null}, true))
	for change in [{"source_id": "region_02"}, {"source_id": &"region_01"}, {"level_id": 1.0},
			{"world_seed": 7}, {"refund": 100}, {"fuel_left": 299}, {"active_fuel_id": KELP},
			{"fuel_id": KELP}, {"quote_id": "fake"}, {"site": Vector2.INF}]:
		exact = exact and _reject(s, q.merged(change, true))
	_check("拒绝缺键、多键、同值异型、越区及伪造炉时，失败原子", exact)
	var copy := Simulation.new()
	_check("重开同一快照后旧凭证失效", copy.restore(before).ok and _reject(copy, q) and not _offer(copy).is_empty())
	_check("启用再停机亦须重选", _switch(s, true) and _reject(s, q) and _switch(s, false) and _reject(s, q))
	q = _offer(s)
	_check("换下炉再切回仍不能沿用旧凭证", s.state.power.set_biomass_fuel(s.state, _request(s.state)).ok
		and s.state.power.set_biomass_fuel(s.state, _request(s.state, ORGANIC)).ok and _reject(s, q))
	q = _offer(s)
	var old := s.state
	_check("换区后一律不允许异区或旧引用代拆", s.load_level(ConfigLoader.load_level_config(1, SEED)).ok
		and _reject(s, q) and not old.power.retire_biomass(old, q).ok
		and s.load_level(ConfigLoader.load_level_config(0, SEED)).ok and _reject(s, q))
	q = _offer(s)
	var done := _retire(s, q)
	_check("一条真实电网事件，删除后不能再领或重放", done.ok and done.events.size() == 1
		and done.events[0].type == &"power_changed" and done.data.action == RETIRE and _reject(s, q))
	_check("同一步重装相同机型也不能复用旧报价", _plant(s.state) and _switch(s, false) and _reject(s, q))
	q = _offer(s)
	s.state.add_materials({"plastic": 1, "organic": 2})
	var make := s.submit({"type": "manufacture", "payload": {"amounts": [0, 1, 2]}})
	if not make.ok:
		return false
	var filter := s.query({"kind": "remediation_quote", "filter": "filter/%d" % make.data.grade})
	return _check("装入整站滤芯后阻止报废，旧报价不产生孤立治理数据",
		s.submit({"type": "install_filter", "payload": filter}).ok and _offer(s).is_empty() and _reject(s, q)
		and s.query({"kind": "remediation"}).installed)


func _furnaces() -> bool:
	var s := _retirement_fixture()
	if s == null or not _plant(s.state) or not s.state.power.set_biomass_fuel(s.state, _request(s.state)).ok \
			or not s.load_level(ConfigLoader.load_level_config(1, SEED)).ok or not _plant(s.state):
		return false
	var w := s.state
	w.add_materials({ORGANIC: 2, KELP: 1})
	var p := w.power
	if not _check("两区真实启炉，分别支付一份藻与有机", _next(w, 10).fuel_spent == 2
			and p.fuel_totals() == {KELP: 1, ORGANIC: 1} and _switch(s, false)):
		return false
	var old := p.snapshot()
	var consumed := p.fuel_totals()
	var materials := w.materials.duplicate()
	var offer := _offer(s)
	var action := _retire(s, offer)
	var current := p.snapshot()
	if not _check("仅本地有机余炉作废，异地藻炉余时、标签与已耗流水均保留",
			action.ok and action.data.fuel_left == 299 and action.data.active_fuel_id == ORGANIC
			and current.grid.fuel == {"region_01": 299} and current.grid.kelp_paid == old.grid.kelp_paid
			and current.grid.remainder == old.grid.remainder and current.grid.divisor == old.grid.divisor
			and current.grid.last_tick == old.grid.last_tick and w.materials == materials
			and p.fuel_totals() == consumed and current.sites == {"1": old.sites["1"]}):
		return false
	return _check("后续供电只用剩余机组，不重复点火或重置工作量",
		_next(w, 10).fuel_spent == 0 and p.snapshot().grid.fuel == {"region_01": 298}
		and p.fuel_totals() == consumed and w.materials == materials)


func _industrial() -> bool:
	var s := _retirement_fixture()
	if s == null or not s.load_level(ConfigLoader.load_level_config(2, SEED)).ok or not _plant(s.state) or not _switch(s, false):
		return false
	var q := _offer(s)
	var before := s.query({"kind": "remediation"})
	if not _check("工业地预览只承诺移除机组本身的负荷", before.industrial_load == 2
			and q.get("remaining_load") == 1 and _retire(s, q).ok):
		return false
	var local := s.query({"kind": "remediation"})
	return _check("移走机组不赠滤芯、不消除原生工业负荷", local.sources == ["industrial"]
		and not local.installed and local.industrial_load == 1 and _offer(s).is_empty())


func _init() -> void:
	SaveManager.use_test_directory()
	_check("本地确认与多机守恒", SaveManager.is_test_directory() and _local() and _furnaces() and _industrial())
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
