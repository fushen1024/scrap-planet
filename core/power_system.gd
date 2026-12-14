extends RefCounted

## G08 全局唯一账本。每区普通处理场附带一个固定机位，随原场迁址。
## 站点按地区编号保存，电源 ID 派生自地区；不同区的同名处理场不会合并。
const R := preload("res://data/power_rules.gd")
const Grid := preload("res://core/power_grid.gd")
var _grid := Grid.new()
var _starter := true
var _sites := {}
var _sources := []
var _last := {}
var _active_id := 0
var _fuel_totals := {Grid.FUEL: 0, Grid.KELP: 0}


## 只绑定已激活的世界；异区切换沿用同一电网和消耗流水。
func bind_active(world: WorldState) -> void:
	if world != null and world.power == self:
		_active_id = world.get_instance_id()


## 报告用本次运行前后之差；仅计入新启炉的实际扣料，不写入存档。
func fuel_totals() -> Dictionary:
	return _fuel_totals.duplicate()


func has_paid_kelp() -> bool:
	return _grid.has_paid_kelp()


## 只改本区机位的下一炉选料。缺料允许预选，不改已付炉时，也不预扣库存。
func set_biomass_fuel(world, payload: Variant) -> Dictionary:
	if not payload is Dictionary or payload.size() != 4 or not payload.get("world_seed") is int \
			or not payload.get("level_id") is int or not payload.get("source_id") is String \
			or not payload.get("fuel_id") is String or payload.fuel_id not in R.FUELS:
		return _fail(&"invalid_payload")
	for key in payload:
		if not key is String:
			return _fail(&"invalid_payload")
	if world == null or world.power != self or _active_id != world.get_instance_id() \
			or payload.world_seed != world.world_seed or payload.level_id != world.level_id \
			or payload.source_id != _id(world.level_id):
		return _fail(&"invalid_payload")
	if kind_at(world.level_id) != "biomass":
		return _fail(&"unknown_entity")
	var site: Dictionary = _sites[str(world.level_id)]
	if site.get("fuel_id", Grid.FUEL) == payload.fuel_id:
		return _fail(&"unchanged")
	if payload.fuel_id == Grid.FUEL:
		site.erase("fuel_id")
	else:
		site["fuel_id"] = payload.fuel_id
	return _changed(world, {"action": "set_biomass_fuel", "level_id": world.level_id,
		"source_id": payload.source_id, "fuel_id": payload.fuel_id}, true)


## 按实际装机查询治理义务。停机不等于已拆除，不把开关或负荷误当作出力。
func kind_at(level_id: int) -> String:
	var key := str(level_id)
	return _sites[key].kind if _sites.has(key) else ""


static func _id(level: int) -> String:
	return "region_%02d" % level


## 额定功率、燃料时长、地形只从配置获取。关机保留机位与已经付费的炉时。
static func _compile(sites: Dictionary) -> Array:
	var result := []
	var keys := sites.keys()
	keys.sort_custom(func(a, b): return int(a) < int(b))
	for key in keys:
		var site: Dictionary = sites[key]
		var kind: String = site.kind
		var row := {"id": _id(int(key)), "kind": kind, "output": R.TYPES[kind].output,
			"terrain_permille": R.permille(kind, R.biome(int(key))) if site.enabled else 0}
		if kind == "biomass":
			row.fuel_ticks = R.TYPES[kind].fuel_ticks
			if site.has("fuel_id"):
				row["fuel_id"] = site.fuel_id
		result.append(row)
	return result


## 每步在加工/制造预留之后调用一次。不接触机器人、货车、物料领取或游戏时钟。
func step(world, active_lines: Variant, harvester_lines: Variant = 0, refinery_lines: Variant = 0,
		auxiliary_lines: Variant = 0, kelp_lines: Variant = 0) -> Dictionary:
	# 各类负载独立限额。额外设备只认本步准备清单；停电时仍应如实统计需求。
	if _active_id != 0 and (world == null or world.power != self or _active_id != world.get_instance_id()):
		return {"ok": false, "code": &"invalid_load", "work_units": 0}
	var prepared: int = world.harvesters.prepared_count(world) if world != null else 0
	var busy: int = world.refineries.prepared_count(world) if world != null else 0
	var extra: int = world.auxiliary.prepared_count(world) if world != null else 0
	var sea: int = world.kelp_farm.prepared_count(world) if world != null else 0
	if not active_lines is int or active_lines < 0 or active_lines > R.max_lines() \
			or not harvester_lines is int or harvester_lines < 0 or harvester_lines > R.max_harvesters() \
			or not refinery_lines is int or refinery_lines < 0 or refinery_lines > R.max_refineries() \
			or not auxiliary_lines is int or auxiliary_lines < 0 or auxiliary_lines > R.max_auxiliary() \
			or not kelp_lines is int or kelp_lines != sea \
			or harvester_lines != prepared or refinery_lines != busy or auxiliary_lines != extra \
			or ((harvester_lines > 0 or refinery_lines > 0 or auxiliary_lines > 0 or kelp_lines > 0) and world.power != self):
		return {"ok": false, "code": &"invalid_load", "work_units": 0}
	var total: int = active_lines + harvester_lines + refinery_lines + auxiliary_lines + kelp_lines
	var grant := _grid.step(world, total * R.PER_LINE, R.STARTER if _starter else 0, _sources)
	if not grant.ok:
		grant.work_units = 0
		return grant
	grant.lines = total
	grant.harvester_lines = harvester_lines
	grant.kelp_lines = kelp_lines
	grant.refinery_lines = refinery_lines
	grant.auxiliary_lines = auxiliary_lines
	for id in grant.fuel_cost:
		_fuel_totals[id] += grant.fuel_cost[id]
	_last = grant.duplicate(true)
	_last.tick = world.tick
	return grant


func kelp_grant(tick: int, lines: int, units: int) -> bool:
	return not _last.is_empty() and tick == _last.tick and lines == _last.kelp_lines and units == _last.work_units


## 采纤只消费本步已经批准的统一份额，不能用客户端读数或重载前的旧调度代替。
func harvester_grant(tick: Variant, lines: Variant, units: Variant) -> bool:
	return not _last.is_empty() and is_same(tick, _last.tick) \
		and is_same(lines, _last.harvester_lines) and is_same(units, _last.work_units)


## 精炼在制才可取本步统一工作量；运输中的树脂不占一条生产线。
func refinery_grant(tick: Variant, lines: Variant, units: Variant) -> bool:
	return not _last.is_empty() and is_same(tick, _last.tick) \
		and is_same(lines, _last.refinery_lines) and is_same(units, _last.work_units)


## 辅助处理台不凭占地、空台或成品箱领电，只核对本步统一调度。
func auxiliary_grant(tick: Variant, lines: Variant, units: Variant) -> bool:
	return not _last.is_empty() and is_same(tick, _last.tick) \
		and is_same(lines, _last.auxiliary_lines) and is_same(units, _last.work_units)


## 仅供 Simulation 核实所有区域、在途和交易边界后调用。world.tick 已指向区间终点；
## 本层只复核本地消费者与电网账，不负责推进世界、补交物料或判定远区可否休眠。
func advance_idle(world: WorldState, from_tick: Variant) -> bool:
	if world == null or world.power != self or not world.industry.production.can_idle_skip(world):
		return false
	if _active_id != 0 and _active_id != world.get_instance_id():
		return false
	# 独立旧世界尚未激活，仍须审查辅助台的待加工输入、准备清单与在制任务。
	if not world.refineries.can_idle_skip() or world.harvesters.prepared_count(world) > 0 \
			or not world.auxiliary.can_idle_skip(world if _active_id != 0 else null) \
			or not world.water.station.job.is_empty():
		return false
	for f in world.facilities.values():
		if not f.job.is_empty():
			return false
	if not _grid.advance_idle(world, from_tick, R.STARTER if _starter else 0, _sources):
		return false
	_last.clear()  # 等价于最后一步零需求：只显示已启用的被动电源。
	return true


static func _fail(code: StringName) -> Dictionary:
	return {"ok": false, "code": code, "data": {}, "events": []}


func _changed(world, info: Dictionary, keep_dispatch := false) -> Dictionary:
	_sources = _compile(_sites)
	# 下炉选料不改变已经完成的本步调度。装机或开关才按原规则刷新被动供电。
	if not keep_dispatch:
		_last.clear()
	return {"ok": true, "code": &"ok", "data": info,
		"events": [{"type": &"power_changed", "tick": world.tick, "payload": info.duplicate(true)}]}


func install(world, payload: Variant) -> Dictionary:
	if not payload is Dictionary or payload.size() != 3 or not payload.get("world_seed") is int \
			or not payload.get("level_id") is int or not payload.get("kind") is String:
		return _fail(&"invalid_payload")
	if payload.world_seed != world.world_seed or payload.level_id != world.level_id:
		return _fail(&"invalid_payload")
	var kind: String = payload.kind
	var level: int = world.level_id
	var key := str(level)
	if not R.TYPES.has(kind) or world.facilities.is_empty():
		return _fail(&"unknown_entity")
	if _sites.has(key):
		return _fail(&"site_occupied")
	if R.permille(kind, R.biome(level)) <= 0:
		return _fail(&"terrain_forbidden")
	var cost: Dictionary = R.TYPES[kind].cost
	if not world.spend_materials(cost):
		return _fail(&"insufficient_materials")
	_sites[key] = {"kind": kind, "enabled": true}
	return _changed(world, {"action": "install", "level_id": level, "source_id": _id(level),
		"kind": kind, "enabled": true, "cost": cost.duplicate()})


func set_enabled(world, payload: Variant) -> Dictionary:
	if not payload is Dictionary or payload.size() != 2 or not payload.get("source_id") is String \
			or not payload.get("enabled") is bool:
		return _fail(&"invalid_payload")
	var id: String = payload.source_id
	var enabled: bool = payload.enabled
	if id == "starter":
		if _starter == enabled:
			return _fail(&"unchanged")
		_starter = enabled
	else:
		var key := ""
		for k in _sites:
			if id == _id(int(k)):
				key = k
				break
		if key.is_empty():
			return _fail(&"unknown_entity")
		if _sites[key].enabled == enabled:
			return _fail(&"unchanged")
		_sites[key].enabled = enabled
	return _changed(world, {"action": "set_enabled", "source_id": id, "enabled": enabled})


static func _rating(kind: String, terrain: String) -> Dictionary:
	var spec: Dictionary = R.TYPES[kind]
	var factor := R.permille(kind, terrain)
	return {"kind": kind, "name": spec.name, "output": spec.output, "terrain_permille": factor,
		"power": float(spec.output * factor) / 1000.0, "fuel_ticks": spec.get("fuel_ticks", 0)}


## 装机、开关与读档后，首次调度前只显示被动电源；面板不能预支燃料或推进任务。
func view(world) -> Dictionary:
	var level: int = world.level_id
	var terrain := R.biome(level)
	var offers := []
	for kind in R.KINDS:
		var offer := _rating(kind, terrain)
		offer.cost = R.TYPES[kind].cost.duplicate()
		offer.allowed = offer.terrain_permille > 0
		offer.affordable = world.can_afford(offer.cost)
		offers.append(offer)
	var base := R.STARTER if _starter else 0
	var passive := base * 1000
	var fuel: Dictionary = _grid.snapshot().fuel
	var stocks := {}
	for id in R.FUELS:
		stocks[id] = world.material_count(id) - world.industry.production.reserved(id)
	var rows := []
	var installed := {}
	for src in _sources:
		var region := int(src.id.trim_prefix("region_"))
		var site: Dictionary = _sites[str(region)]
		var row := _rating(site.kind, R.biome(region))
		row.source_id = src.id
		row.level_id = region
		row.enabled = site.enabled
		row.fuel_left = fuel.get(src.id, 0)
		if src.kind == "biomass":
			row.fuel_id = site.get("fuel_id", Grid.FUEL)
			row.active_fuel_id = _grid.active_fuel_id(src.id)
			row.fuel_available = stocks[row.fuel_id]
		else:
			passive += int(src.output) * int(src.terrain_permille)
		if region == level:
			installed = row.duplicate()
		rows.append(row)
	var supply: int = _last.get("supply_milli", passive)
	return {"world_seed": world.world_seed, "level_id": level, "biome": terrain,
		"starter_enabled": _starter, "base_supply": base, "offers": offers, "sites": rows, "installed": installed,
		"supply_milli": supply, "supply": float(supply) / 1000.0, "lines": _last.get("lines", 0),
		"harvester_lines": _last.get("harvester_lines", 0), "refinery_lines": _last.get("refinery_lines", 0),
		"auxiliary_lines": _last.get("auxiliary_lines", 0), "kelp_lines": _last.get("kelp_lines", 0),
		"demand": _last.get("demand", 0), "efficiency": _last.get("efficiency", 1.0),
		"fuel_starved": _last.get("fuel_starved", false),
		"fuel_available": stocks[Grid.FUEL], "fuel_stocks": stocks}


func snapshot() -> Dictionary:
	return {"starter_enabled": _starter, "sites": _sites.duplicate(true), "grid": _grid.snapshot()}


## 仅接收已经校验的区域表。候选站点、付费炉时与模拟步全部通过后才替换。
func restore(raw: Variant, tick: int, level_id: int, regions: Dictionary, version: int) -> bool:
	if version < 3 or tick < 0 or tick > Grid.LIMIT or R.biome(level_id).is_empty():
		return false
	if version < 15 and raw == null:
		raw = {"starter_enabled": true, "sites": {},
			"grid": {"last_tick": tick, "fuel": {}, "remainder": 0, "divisor": 1}}
	if not raw is Dictionary or raw.size() != 3 or not raw.get("starter_enabled") is bool:
		return false
	if not raw.get("sites") is Dictionary or raw.sites.size() > regions.size() + 1:
		return false
	if version < 28 and raw.get("grid") is Dictionary and raw.grid.has("kelp_paid"):
		return false
	var sites := {}
	for key in raw.sites:
		if not key is String or not key.is_valid_int() or key.length() > 9 or key != str(int(key)):
			return false
		var region := int(key)
		if region != level_id and (not regions.get(key) is Dictionary or regions[key].get("level_id") != region):
			return false
		var row = raw.sites[key]
		if not row is Dictionary or not row.get("enabled") is bool or not row.get("kind") is String:
			return false
		if R.permille(row.kind, R.biome(region)) <= 0:
			return false
		sites[key] = {"kind": row.kind, "enabled": row.enabled}
		# 默认有机不存键。唯一的扩展是 v28 生物质机组下一炉预选藻材。
		if row.has("fuel_id"):
			if version < 28 or row.kind != "biomass" or row.size() != 3 or not is_same(row.fuel_id, Grid.KELP):
				return false
			sites[key]["fuel_id"] = Grid.KELP
		elif row.size() != 2:
			return false
	var grid := Grid.new()
	var sources := _compile(sites)
	if not grid.restore(raw.get("grid"), tick, sources):
		return false
	# 旧格式只允许等价默认值；不能通过改版本清掉真实停电、发电站或已累计的工作量。
	if version < 15 and (not raw.starter_enabled or not sites.is_empty() or raw.grid.remainder != 0):
		return false
	_grid = grid
	_starter = raw.starter_enabled
	_sites = sites
	_sources = sources
	_active_id = 0
	_fuel_totals = {Grid.FUEL: 0, Grid.KELP: 0}
	_last = {}
	return true
