extends RefCounted

## 全局共用已购苗种，各区独立种群。零种群栖地仅为当前报价缓存，不写入存档。
const Policy := preload("res://systems/progress/offline_policy.gd")
const Meadow := preload("res://systems/eco/meadow_habitat.gd")
const IndustryRules := preload("res://data/industry_rules.gd")
const Rules := Meadow.Rules
const WEST := Meadow.WEST
const VERSION := 2
const KELP_RANGE := 1.0
const LABELS := {"meadow": "草地", "dry": "旱地", "forest": "林地", "marsh": "湿地",
	"coast": "潮岸", "industrial": "工业用地", WEST: "西部水域"}
var _plots := {}
var _stock := {}
var _active: Meadow
var _west: Meadow
var _land_info := {}
var _industrial := false
var revision := 0
var _kelp_receipt := 0


## 负荷指实际未治理的受管设施数量，不是污染扩散。远区仅从全局设施账取得负荷。
static func _load_for(world: WorldState) -> int:
	return world.remediation.load_for(world, world.level_id)


func plot_count() -> int:
	return _plots.size()


func sample_counts(key: String, tick: int) -> Dictionary:
	var plot: Meadow = _plots.get(key)
	return plot.populations() if plot != null and plot._tick == tick else {}


## 同步设备命令所在步的环境，不追溯增长。没有已引种地块的河岸缓存也需要同步。
func sync_load(world: WorldState) -> void:
	if _active != null:
		_active._load = _load_for(world)
	for key in _plots:
		if key != WEST:
			_plots[key]._load = world.remediation.load_for(world, int(key))
	revision += 1


func bind_active(world: WorldState) -> void:
	_active = _plots.get(str(world.level_id))
	if _active == null:
		var candidate := Meadow.new()
		if candidate.setup(world, _load_for(world)):
			_active = candidate
		_land_info = candidate._descriptor
	else:
		_land_info = _active._descriptor
	_industrial = _land_info.get("profile") == "industrial"
	_west = null
	if world.water.active and world.level_id == 1:
		_west = _plots.get(WEST)
		if _west == null:
			var water := Meadow.new()
			if water.setup_water(world):
				_west = water
		elif _west._descriptor.is_empty():
			# 异地恢复的西水域等到首次回访时才需要渲染锚点。
			_west._descriptor = Rules.west_water(world)
	sync_load(world)


## 离岸后仍由本局唯一水域记录原生件。清理数变化时才复核真实 ID 与深度，
## 不用异区地图的 form()，也不把投种、采收的现场权限放宽到这里。
static func _away_quality(world: WorldState, plot: Meadow) -> int:
	var sea := world.water
	if sea.active or plot.profile != WEST or sea.world_seed != plot._seed or world.world_seed != plot._seed \
			or world.generator_version != plot._generator or world.world_size != plot._size \
			or plot._total <= 0 or sea.finds.size() != plot._total or sea.taken.size() > plot._total:
		return -1
	var quality := plot._wet_quality(world)
	if quality == plot._quality:
		return quality
	if quality < plot._quality:
		return -1
	for id in sea.taken:
		if not sea.finds.has(id) or not is_same(sea.taken[id], true):
			return -1
		var layer := sea.find_layer(id)
		if layer < WorldState.Water.SURFACE or layer > sea.equipment:
			return -1
	return quality


## 统一采用模拟时钟；越界换区时本步的移动先于采样。休眠区域不补造 WorldState。
func advance(world: WorldState, running: Dictionary) -> bool:
	if world.tick < 0 or world.tick > Meadow.MAX_COUNT:
		return false
	# 预检所有样本，避免异区错配时只推进当前种群。
	var away_quality := -1
	if _west != null and not _west.accepts_sample(world.tick, world):
		return false
	for key in _plots:
		var candidate: Meadow = _plots[key]
		if candidate == _active or candidate == _west:
			continue
		if key == WEST:
			away_quality = _away_quality(world, candidate)
			if away_quality < 0 or not candidate.accepts_sample(world.tick, null):
				return false
			continue
		var remote = running.get(key)
		if (remote != null and not remote is WorldState) or not candidate.accepts_sample(world.tick, remote):
			return false
	if _active != null and not _active.advance(world, _active._load):
		return false
	if _west != null and not _west.advance(world, 0):
		return false
	if (_active != null and _active.changed) or (_west != null and _west.changed):
		revision += 1
	for key in _plots:
		var plot: Meadow = _plots[key]
		if plot == _active or plot == _west:
			continue
		var sample: WorldState = null if key == WEST else running.get(key)
		if not plot.advance_sample(world.tick, sample, plot._load):
			return false
		# 先按旧质量结算至本步，刚拾取的废品仅改善下一段，不能多领一个生长周期。
		if key == WEST and away_quality != plot._quality:
			plot._quality = away_quality
			plot._clean = away_quality
			plot.changed = true
		if plot.changed:
			revision += 1
	return true


## 只对已经过地图/存档校验的候选世界判定。_plots 含全部已引种栖地，休眠区也必须逐步推进。
## 苗种库存不等于已引种。空栖地缓存须对应本区、同一步，且负荷和当前环境均一致。
## 固定待治理项不自行改变。没有任何引种时，各自然栖地的保护线必定未达，不能跨过首通。
func _idle_at(world: WorldState, before: int) -> bool:
	if world == null or world.ecology != self or before < 0 or world.tick > Meadow.MAX_COUNT \
			or not _plots.is_empty():
		return false
	if _west != null:
		if not world.water.active or not _west._matches(world) or _west._tick != before or _west._load != 0 \
				or not _west._populations.is_empty() or not _west._elapsed.is_empty() \
				or _west._quality != _west._wet_quality(world):
			return false
	elif world.water.active:
		return false
	if _active == null:
		return _industrial
	# restoration() 会在版本失配时写缓存；资格探测只允许读最新采样，失配交给精确路径。
	if world.pollution._cached_version != world.pollution.version:
		return false
	return _active._matches(world) and _active._tick == before and _active._load == _load_for(world) \
			and _active._populations.is_empty() and _active._elapsed.is_empty() \
			and _active._clean == Meadow._cleanliness(world) and _active._quality == Meadow._environment(world)


func can_idle_skip(world: WorldState) -> bool:
	return world != null and _idle_at(world, world.tick)


## 只在候选世界主钟已前移后调用。重新验证起点；只对空缓存更新采样钟，不刷新环境、不补发资源。
func skip_idle(world: WorldState, ticks: Variant) -> bool:
	if world == null or not ticks is int or ticks < 1 or ticks > Policy.MAX_SECONDS * Meadow.TICKS \
			or world.tick < ticks or not _idle_at(world, world.tick - ticks):
		return false
	return (_active == null or _active.advance_sample(world.tick, null, _active._load)) \
			and (_west == null or _west.advance_sample(world.tick, null, 0))


## 场景初始化时取一次深副本，不重复搜索地形，不从渲染对象反推种群。
func descriptor(world: WorldState, wet := false) -> Dictionary:
	if wet:
		if _west == null or not world.water.active or not _west._matches(world):
			return {}
		return _west._descriptor.duplicate(true)
	if _active != null and not _active._matches(world):
		return {}
	return _land_info.duplicate(true)


func populations(world: WorldState) -> Dictionary:
	return _active.populations() if _active != null and _active._matches(world) else {}


func water_populations(world: WorldState) -> Dictionary:
	return _west.populations() if _west != null and world.water.active and _west._matches(world) else {}


static func _failure(reason: StringName) -> Dictionary:
	return {"ok": false, "code": reason, "events": [], "data": {}}


static func _success(world: WorldState, event: StringName, data: Dictionary) -> Dictionary:
	return {"ok": true, "code": &"ok", "data": data,
		"events": [{"type": event, "tick": world.tick, "payload": data.duplicate(true)}]}


func _purchase_reason(world: WorldState, id: String, n: int) -> StringName:
	if n > 2 * Meadow.TYPES[id].limit - _stock.get(id, 0):
		return &"stock_full"
	if world.industry.coins < n * Rules.TYPES[id].price:
		return &"insufficient_coins"
	return &"ok"


func command(world: WorldState, type: StringName, payload: Dictionary) -> Dictionary:
	if type == &"refine_fiber":
		if payload.size() != 1:
			return _failure(&"invalid_payload")
		return world.industry.refine_fiber(world, payload.get("batches"))
	var wet := payload.has("zone")
	if wet and (not payload.zone is String or payload.zone != WEST):
		return _failure(&"invalid_payload")
	if payload.size() != 4 + int(wet) or not payload.get("species") is String or not Rules.TYPES.has(payload.species) \
			or not payload.get("world_seed") is int or not payload.get("level_id") is int \
			or not payload.get("quantity") is int or payload.quantity < 1 or payload.quantity > Meadow.MAX_COUNT:
		return _failure(&"invalid_payload")
	if payload.world_seed != world.world_seed or payload.level_id != world.level_id:
		return _failure(&"habitat_mismatch")
	var id: String = payload.species
	var n: int = payload.quantity
	var plot := _west if wet else _active
	# 工业地块沿用旧版的草地苗种柜台，只能买，不能在厂区直接投放。
	if plot == null:
		if wet or not _industrial or type != &"buy_specimen" or id not in Rules.PROFILES.meadow:
			return _failure(&"habitat_mismatch")
	elif id not in plot.species or not plot._matches(world) or (wet and not world.water.active):
		return _failure(&"habitat_mismatch")
	var data := {"level_id": world.level_id, "species": id, "quantity": n}
	if wet:
		data.zone = WEST
	if type == &"buy_specimen":
		var reason := _purchase_reason(world, id, n)
		if reason != &"ok":
			return _failure(reason)
		data.price = n * Rules.TYPES[id].price
		world.industry.coins -= data.price
		_stock[id] = _stock.get(id, 0) + n
		return _success(world, &"specimen_bought", data)
	if plot == null or world.tick != plot._tick:
		return _failure(&"habitat_mismatch")
	if type == &"introduce_species":
		var protected := world.recovery.reserved_founders(world, id)
		if protected > 0 and n > int(_stock.get(id, 0)) - protected:
			return _failure(&"reserved_founders")
		var reason := plot.introduce_reason(id, _stock, n, world.water.equipment)
		if reason != &"ok":
			return _failure(reason)
		var result := plot.introduce(world, {"region": plot._region, "species": id,
			"action": Meadow.TYPES[id].action, "quantity": n}, _stock)
		if not result.ok:
			return _failure(result.code)
		_plots[WEST if wet else str(world.level_id)] = plot
		revision += 1
		return _success(world, &"species_introduced", data)
	if type == &"harvest_fiber" and id == "fiber_grass":
		var reason := plot.harvest(world, n)
		if reason != &"ok":
			return _failure(reason)
		revision += 1
		data.materials = {"plant_fiber": n}
		return _success(world, &"fiber_harvested", data)
	return _failure(&"invalid_payload")


func view(world: WorldState) -> Dictionary:
	var result := _view(world, _active)
	result.west_water = _view(world, _west) if _west != null and _west._matches(world) else {}
	return result


func _view(world: WorldState, plot: Meadow) -> Dictionary:
	var bank := plot != null and plot._matches(world)
	var profile := plot.profile if bank else ("industrial" if _industrial else "")
	var info := plot._descriptor if bank else _land_info
	var rows := []
	var counts := plot.populations() if bank else {}
	var ids: Array = plot.species if bank else Rules.PROFILES.meadow
	for id in ids:
		var rule: Dictionary = Rules.TYPES[id]
		var animal: bool = rule.action == "release"
		var buy := _purchase_reason(world, id, 1) if bank or _industrial else &"habitat_mismatch"
		var why := plot.introduce_reason(id, _stock, 1, world.water.equipment) if bank else &"habitat_mismatch"
		var protected := world.recovery.reserved_founders(world, id)
		if bank and protected > 0 and protected >= int(_stock.get(id, 0)):
			why = &"reserved_founders"
		rows.append({"species": id, "name": rule.name, "action": rule.action, "price": rule.price,
			"reserved_founders": protected,
			"stock": _stock.get(id, 0), "quantity": counts.get(id, 0), "limit": rule.limit, "goal": rule.goal,
			"stock_limit": 2 * rule.limit, "required_gear": plot.required_gear(id) if bank else 0,
			"host_name": Rules.TYPES[plot.host].name if bank and animal else "",
			"required_host": Meadow.HOST_FLOWERS if animal else 0, "pair_min": 2 if animal else 0,
			"required_quality": rule.quality, "period_ticks": rule.period,
			"elapsed": plot._elapsed.get(id, 0) if bank else 0,
			"can_buy": buy == &"ok", "buy_reason": buy, "can_introduce": why == &"ok", "reason": why})
	var harvest := plot.harvest_reason(world) if bank else &"habitat_mismatch"
	var fiber := world.material_count("plant_fiber")
	var resin := world.material_count("bio_resin")
	var surplus := 0
	if harvest == &"ok":
		surplus = mini(counts.fiber_grass - plot.goals.fiber_grass, Meadow.MAX_COUNT - fiber)
	var refine := &"ok"
	if resin > Meadow.MAX_COUNT - IndustryRules.REFINING_BATCH.bio_resin:
		refine = &"output_full"
	elif not world.can_afford({"plant_fiber": IndustryRules.REFINING_BATCH.plant_fiber}):
		refine = &"insufficient_materials"
	return {"world_seed": world.world_seed, "level_id": world.level_id, "supported": bank,
		"profile": profile, "label": LABELS.get(profile, "非生态地块"),
		"biome": info.get("biome", ""), "fallback": info.get("fallback", false),
		"goals": {"quality": Meadow.QUALITY_GOAL, "species": plot.goals.duplicate() if bank else {}},
		"quality": plot._quality if bank else 0, "cleanliness": plot._clean if bank else 0,
		"industrial_load": plot._load if bank else _load_for(world), "stock": _stock.duplicate(), "rows": rows,
		"harvestable": surplus, "harvest_reason": harvest, "can_refine": refine == &"ok", "refine_reason": refine,
		"plant_fiber": fiber, "bio_resin": resin, "coins": world.industry.coins}


func snapshot() -> Dictionary:
	var plots := {}
	for key in _plots:
		plots[key] = _plots[key].snapshot()
	return {"version": VERSION, "stock": _stock.duplicate(), "plots": plots}


## other_banks 仅由 SaveCodec 根据已验证过的世界重建；不从记录采信环境、价格或生长周期。
func restore(world: WorldState, raw: Variant, version: int, other_banks: Dictionary) -> bool:
	if version < 3 or version > WorldState.SCHEMA_VERSION or world.tick < 0 or world.tick > Meadow.MAX_COUNT:
		return false
	if version < 16 and raw == null:
		raw = {"version": 1, "stock": {}, "plots": {}}
	if not raw is Dictionary or raw.size() != 3 or not Meadow._integer(raw.get("version"), 1, VERSION) \
			or not raw.get("stock") is Dictionary or not raw.get("plots") is Dictionary \
			or raw.stock.size() > Rules.TYPES.size() or raw.plots.size() > ConfigLoader.load_level_list().size() + 1:
		return false
	# v3–15 无生态，v16–19 只有草地三种与两个岸口。旧档仅在账本完全为空时兼容新版空壳。
	var legacy := version < 20
	if not legacy and raw.version != VERSION:
		return false
	if (version < 16 or (legacy and raw.version != 1)) and (not raw.stock.is_empty() or not raw.plots.is_empty()):
		return false
	var stock := {}
	for id in raw.stock:
		if not id is String or not Rules.TYPES.has(id) or (legacy and id not in Rules.PROFILES.meadow) \
				or not Meadow._integer(raw.stock[id], 1, 2 * Rules.TYPES[id].limit):
			return false
		stock[id] = int(raw.stock[id])
	var plots := {}
	for key in raw.plots:
		if not key is String or (legacy and key not in ["1", "2"]):
			return false
		var record = raw.plots[key]
		if not record is Dictionary or record.size() != 6 or not record.get("populations") is Dictionary \
				or record.populations.is_empty() or record.get("tick") != world.tick:
			return false
		var candidate := Meadow.new()
		if key == WEST:
			if not candidate.setup_water(world) or not candidate.restore(record, world.water.equipment):
				return false
		else:
			var bank = world if key == str(world.level_id) else other_banks.get(key)
			if not bank is WorldState or bank.world_seed != world.world_seed or str(bank.level_id) != key \
					or bank.generator_version != world.generator_version or bank.world_size != world.world_size:
				return false
			var burden: int = world.remediation.load_for(world, int(key))
			if not candidate.setup(bank, burden) or not candidate.advance_sample(world.tick, bank, burden) \
					or not candidate.restore(record):
				return false
		plots[key] = candidate
	_stock = stock
	_plots = plots
	bind_active(world)
	return true


## 库存为全局账。仅核对真实已投放的西水种群，不要求当前处于首区或存在渲染锚点。
func kelp_evidence(world: WorldState) -> bool:
	var water: Meadow = _plots.get(WEST)
	return world != null and water != null and water.kelp_readiness(world) == &"ok"


## 浮航只是玩家当前层。深海上方也能浮航，但不能因此隔着海沟采收浅水海藻。
static func _kelp_cell(sea, cell: Vector2i) -> bool:
	return sea.skimmer_depth(cell) == sea.SURFACE and sea.terrain(cell) == sea.SURFACE


## 负坐标必须向下取整。与水域拣拾相同，视线每 1/4 格检查同水层；对角也不穿礁石或跨深浅水。
static func _can_reach_kelp(world: WorldState, grid: TestMap, target: Vector2) -> bool:
	var sea := world.water
	var p: Vector2 = world.robot.pos
	var radius: float = world.robot.radius
	if not p.is_finite() or p.x >= 0 or p.distance_to(target) > KELP_RANGE or sea.form(p) != sea.SURFACE \
			or not _kelp_cell(sea, Vector2i(p.floor())) or not sea.can_stand(grid, p, radius):
		return false
	var a := Vector2i(p.floor())
	var b := Vector2i(target.floor())
	if a.x != b.x and a.y != b.y:
		if not _kelp_cell(sea, Vector2i(a.x, b.y)) or not _kelp_cell(sea, Vector2i(b.x, a.y)):
			return false
	for i in range(1, 4):
		var point := p.lerp(target, i * 0.25)
		if not _kelp_cell(sea, Vector2i(point.floor())) or not sea.can_stand(grid, point, radius):
			return false
	return true


func kelp_view(world: WorldState, grid: TestMap) -> Dictionary:
	if world == null or world.ecology != self or grid == null:
		return {}
	var present := _west != null and _west.profile == WEST and _west._matches(world) and _west._tick == world.tick
	var n: int = _west._populations.get(Meadow.KELP, 0) if present else 0
	var keep: int = Rules.TYPES[Meadow.KELP].goal
	var view := {"world_seed": world.world_seed, "level_id": world.level_id, "zone": WEST,
		"species": Meadow.KELP, "supported": present, "population": n, "keep": keep,
		"material": Meadow.BIOMASS, "stored": world.material_count(Meadow.BIOMASS), "surplus": 0,
		"target": Vector2.ZERO, "range": KELP_RANGE, "available": false, "ready": false, "quote": {},
		"reason": &"habitat_mismatch"}
	if not present:
		return view
	view.reason = _west.kelp_harvest_reason(world)
	if view.reason != &"ok":
		return view
	var anchors: Array = _west._descriptor.get("anchors", {}).get(Meadow.KELP, [])
	if n <= keep or n > anchors.size() or not anchors[n - 1] is Vector2i or _plots.get(WEST) != _west:
		view.reason = &"habitat_mismatch"
		return view
	var target := Vector2(anchors[n - 1]) + Vector2.ONE * 0.5
	var sea := world.water
	if target.x >= 0 or sea.form(target) != sea.SURFACE or sea.area(target) != "近海" \
			or not _kelp_cell(sea, Vector2i(target.floor())) or not sea.can_stand(grid, target, world.robot.radius):
		view.reason = &"habitat_mismatch"
		return view
	view.target = target
	view.available = true
	view.surplus = mini(n - keep, Meadow.MAX_COUNT - int(view.stored))
	if not _can_reach_kelp(world, grid, target):
		view.reason = &"out_of_range"
		return view
	view.ready = true
	var quote := {"world_seed": world.world_seed, "level_id": world.level_id,
		"zone": WEST, "species": Meadow.KELP, "quantity": 1, "population": n, "target": target}
	# 不绑定世界步数；操控面板期间可自然前进。新世界对象或本次已核销的凭证不再有效。
	var scope := "%d:%d:%d:%d:" % [world.get_instance_id(), get_instance_id(), _kelp_receipt, view.stored]
	quote["quote_id"] = (scope + JSON.stringify(quote)).sha256_text()
	view.quote = quote
	return view


## 只有本步完成工单的设备调用。以首区已登记的种群为准，离岸时不重建另一片藻床。
func cut_for_machine(world: WorldState, keep: int) -> bool:
	var bed: Meadow = _plots.get(WEST)
	if world.ecology != self or bed == null or keep < 6 or keep > 11 \
			or bed.kelp_harvest_reason(world) != &"ok" or bed._populations[Meadow.KELP] <= keep:
		return false
	bed._populations[Meadow.KELP] -= 1
	world.add_materials({Meadow.BIOMASS: 1})
	_kelp_receipt += 1
	revision += 1
	return true


func harvest_kelp(world: WorldState, grid: TestMap, payload: Dictionary) -> Dictionary:
	if payload.size() != 8 or not payload.get("world_seed") is int or not payload.get("level_id") is int \
			or not payload.get("zone") is String or not payload.get("species") is String \
			or not is_same(payload.get("quantity"), 1) or not payload.get("population") is int \
			or not payload.get("target") is Vector2 or not payload.target.is_finite() or not payload.get("quote_id") is String:
		return _failure(&"invalid_payload")
	var current := kelp_view(world, grid)
	if not current.get("ready", false):
		return _failure(current.get("reason", &"habitat_mismatch"))
	if payload != current.quote:
		return _failure(&"quote_changed")
	var reason := _west._cut_kelp(world)
	if reason != &"ok":
		return _failure(reason)
	_kelp_receipt += 1
	revision += 1
	return _success(world, &"kelp_harvested", {"level_id": world.level_id, "zone": WEST, "species": Meadow.KELP,
		"quantity": 1, "target": current.target, "materials": {Meadow.BIOMASS: 1}})
