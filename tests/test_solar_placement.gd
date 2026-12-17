extends SceneTree

## BF 规则夹具：只放入明示材料，位置由原图找出。触控实走另验。
const Sites := preload("res://core/refinery_sites.gd")
const Base := preload("res://core/base_construction.gd")
const SEED := 38157
const COST := {"metal": 3, "plastic": 2}
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	print("  [PASS] " if ok else "  [FAIL] ", label)
	if ok:
		passed += 1
	else:
		failed += 1
	return ok


func _fresh() -> Simulation:
	var s := Simulation.new()
	s.setup(ConfigLoader.load_level_config(0, SEED))
	s.state.add_materials({"metal": 12, "plastic": 8, "organic": 4})
	return s


func _site(s: Simulation, avoid := Vector2.INF) -> Vector2:
	var w := s.state
	for y in range(12, 55):
		for x in range(4, 58):
			var p := Vector2(x + 0.5, y + 0.5)
			if p.distance_to(avoid) > 6 and Sites.validate_field(w, s.map, p) \
					and Base.valid_depot_site(w, s.map, p) and Base.validate_site(w, s.map, p):
				return p
	return Vector2.INF


func _ask(s: Simulation, pos: Variant) -> Dictionary:
	var q := s.query({"kind": "solar_site_quote", "position": pos})
	return q if q.has("quote_id") else {}


func _place(s: Simulation, quote: Dictionary) -> Dictionary:
	return s.submit({"type": "place_solar", "payload": quote})


func _reject(s: Simulation, q: Dictionary) -> bool:
	var old := s.snapshot()
	var out := _place(s, q)
	return not out.ok and out.events.is_empty() and old == s.snapshot()


func _fixed(s: Simulation) -> Dictionary:
	return {"world_seed": s.state.world_seed, "level_id": s.state.level_id, "kind": "solar"}


func _contract() -> void:
	var s := _fresh()
	var w := s.state
	var p := _site(s)
	var before := s.snapshot()
	var q := _ask(s, p)
	if not _check("可达 3×3 空地有真实太阳能报价，查询不改世界", p.is_finite() and not q.is_empty() and before == s.snapshot()):
		return
	_check("唯一机位，无电线费，按本区实配额定功率", q.position == p and q.kind == "solar"
		and q.level_id == 1 and q.world_seed == SEED and q.cost == COST and q.power == 24
		and not q.has("path") and not q.has("price"))
	var invalid := true
	for bad in [null, Vector2.INF, Vector2(NAN, 1), Vector2(-0.5, 5.5), p + Vector2(0.1, 0),
			Vector2i(12, 14), Vector2(1.5, 0.5), s._first_facility().pos, w.robot.pos, w.water.SHORE]:
		invalid = invalid and _ask(s, bad).is_empty()
	_check("拒绝出界、非格心、角色、岸点或主场重叠", invalid)
	invalid = true
	for fake in [{"position": _site(s, p)}, {"level_id": 2}, {"power": 250}, {"world_seed": 0},
			{"cost": {"metal": 3.0, "plastic": 2}}, {"cost": {}}, {"extra": 1}, {"quote_id": "x"}]:
		invalid = invalid and _reject(s, q.merged(fake, true))
	_check("逐键拒伪造站址、类型、负担、额定和过期封签", invalid)
	var peer := _fresh()
	_check("不能跨同种会话或经附场三键夹带位置", _reject(peer, q)
		and not peer.submit({"type": "power_install", "payload": _fixed(peer).merged({"position": p})}).ok)
	var keep: Vector2 = w.robot.pos
	w.robot.pos = Sites.port(p)
	_check("选址后入口刚被占用也要拒绝", _ask(s, p).is_empty() and _reject(s, q))
	w.robot.pos = keep
	w.materials.metal -= 1
	_check("余料变动即使仍足够也须重核", _reject(s, q))
	w.materials.metal = 2
	_check("不足无单，不能先占地", _ask(s, p).is_empty() and _reject(s, q))
	w.materials.metal = 12
	q = _ask(s, p)
	var out := _place(s, q)
	if not _check("扣料一次，单个电源回执，重复拒绝", out.ok and out.events.size() == 1
			and out.events[0].type == &"power_changed" and _reject(s, q)):
		return
	var power: Dictionary = s.query({"kind": "power"})
	_check("供电增加 24，不扣币不改生产余额", power.sites.size() == 1 and power.supply == 120
		and power.installed.position == p and w.materials == {"metal": 9, "plastic": 6, "organic": 4}
		and w.industry.coins == 0 and before.production == s.snapshot().production)
	_check("地面机组占用本区唯一机位", _ask(s, _site(s, p)).is_empty()
		and not s.submit({"type": "power_install", "payload": _fixed(s)}).ok)
	_check("已建机组与主场、仓、三座站的控制区双向互斥", not Base.valid_depot_site(w, s.map, p)
		and not Base.validate_site(w, s.map, p) and not Sites.validate(w, s.map, p)
		and not Sites.validate_auxiliary(w, s.map, p) and not Sites.validate_field(w, s.map, p)
		and not Base.valid_depot_site(w, s.map, Sites.port(p)))
	_check("另一空地仍合法，不封锁整图", _site(s, p).is_finite())
	var other := _fresh()
	var stale := _ask(other, p)
	_check("先装原机位不占新格但锁定本区", other.submit({"type": "power_install", "payload": _fixed(other)}).ok
		and _reject(other, stale) and _ask(other, p).is_empty() and Base.valid_depot_site(other.state, other.map, p))
	var storage := _fresh()
	_check("先建仓也不能叠装", storage.submit({"type": "depot", "payload": {"position": p}}).ok
		and _ask(storage, p).is_empty() and _ask(storage, p + Vector2.UP).is_empty())
	var reserved := _fresh()
	reserved.state.materials.metal = 6
	if not _check("正式自动批次开工并预留两金一塑", reserved.submit({"type": "manufacture", "payload": {"amounts": [2, 1, 0]}}).ok
			and reserved.submit({"type": "blueprint", "payload": {"action": "save"}}).ok
			and reserved.submit({"type": "blueprint", "payload": {"action": "start", "id": "plan_1", "rev": 1}}).ok):
		return
	var open := _ask(reserved, p)
	reserved.advance_to(1)
	_check("四金已预留二金时不能挪来建站", not open.is_empty() and reserved.state.industry.production.reserved("metal") == 2
		and _reject(reserved, open) and _ask(reserved, p).is_empty())


func _reserve_site(s: Simulation, kind: String, p: Vector2) -> Dictionary:
	match kind:
		"move_facility":
			return s.query({"kind": "relocation", "target": "facility", "index": 0, "position": p})
		"field_station":
			return s.query({"kind": "field_station_quote", "request": {"action": "build", "position": p}})
		"auxiliary":
			return s.query({"kind": "auxiliary_quote", "request": {"action": "build", "position": p, "kit": "factory_kit/0"}})
		"build_refinery":
			return s.query({"kind": "refinery_build_quote", "position": p, "kit": "factory_kit/0"})
	return {}


## 合成套件和星币；主场迁址、站点建设、支付和回读全部走正式命令。
func _exclusion(kind: String, solar_first: bool) -> bool:
	var s := _fresh()
	s.state.industry.discovered["factory_kit"] = true
	s.state.industry.products["factory_kit/0"] = 1
	s.state.industry.coins = 100
	var p := _site(s)
	var other := _reserve_site(s, kind, p)
	var solar := _ask(s, p)
	if other.is_empty() or solar.is_empty():
		return false
	var receipt := {"type": kind, "payload": other}
	if solar_first:
		if not _place(s, solar).ok or not _reserve_site(s, kind, p).is_empty():
			return false
		var before := s.snapshot()
		if s.submit(receipt).ok or before != s.snapshot():
			return false
		if kind == "move_facility":
			var free := _site(s, p)
			if not s.submit({"type": kind, "payload": _reserve_site(s, kind, free)}).ok \
					or s._first_facility().pos != free:
				return false
	else:
		if not s.submit(receipt).ok or not _ask(s, p).is_empty() or not _reject(s, solar):
			return false
		p = _site(s, p)
		if not _place(s, _ask(s, p)).ok:
			return false
	var clone := Simulation.new()
	return clone.restore(s.snapshot()).ok and clone.query({"kind": "power"}).installed.position == p \
		and clone.snapshot() == s.snapshot()


func _init() -> void:
	SaveManager.use_test_directory()
	_contract()
	for kind in ["move_facility", "field_station", "auxiliary", "build_refinery"]:
		_check("太阳能先占地，旧建设单失效且独立机组不随场走 " + kind, _exclusion(kind, true))
		_check("其他设施先占地，机组只能另择新址 " + kind, _exclusion(kind, false))
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed != 0))
