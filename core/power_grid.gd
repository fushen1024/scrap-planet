extends RefCounted

## G08 / 05.3：全局一份调度器。每个模拟步先汇总各区产线需求，再统一调度一次。
## 调用方只把 work_units 应用到本步参与用电的在制任务，不门控玩家、输入或世界时钟。
const WORK_SCALE := 1000000
const LIMIT := 2147483647
const MAX_GENERATORS := 4096
const MAX_TERRAIN_PERMILLE := 10000
const R := preload("res://data/power_rules.gd")
const FUEL: String = R.FUELS[0]
const KELP: String = R.FUELS[1]
const KINDS := R.KINDS
var _last_tick := -1
var _fuel := {}  # 发电机 ID -> 上一份已付燃料还可发电几步
var _kelp_paid := {}  # _fuel 中仅上一次实际扣藻的子集，与下一份的选择无关
var _remainder := 0
var _divisor := 1


## base_supply 是全局基地基础功率（只加一次）。每个电源由核心按建筑和地形配置提供
## {id, kind, output, terrain_permille}；生物质另需 fuel_ticks，fuel_id 省略即有机。
## 禁止将 UI 请求或库存数量作为发电配置。首步可从迁移后的任意合法步开始，此后连续推进。
func step(world: WorldState, demand: Variant, base_supply: Variant, generators: Variant) -> Dictionary:
	if world == null or world.tick < 0 or world.tick > LIMIT or (_last_tick >= 0 and world.tick != _last_tick + 1):
		return {"ok": false, "code": &"invalid_tick"}
	if not _integer(demand, 0, LIMIT) or not _integer(base_supply, 0, LIMIT):
		return {"ok": false, "code": &"invalid_power"}
	var sources := _sources(int(base_supply), generators)
	if sources.is_empty():
		return {"ok": false, "code": &"invalid_generator"}
	var available := _available(world)
	if available.is_empty():
		return {"ok": false, "code": &"invalid_stock"}

	var required := int(demand) * 1000
	var dispatch := _dispatch(sources, required, available)
	if dispatch.is_empty():
		return {"ok": false, "code": &"invalid_fuel"}
	# 所有检查先完成，合并为一次真实扣料。失败不消耗炉时、工作量余数或步号。
	if dispatch.spent > 0:
		if world.materials.is_read_only() or not world.spend_materials(dispatch.cost):
			return {"ok": false, "code": &"insufficient_materials"}
		# 海藻入库即要求正数；最后一份付清与商会售罄同样删键。
		if dispatch.cost.has(KELP) and world.material_count(KELP) == 0:
			world.materials.erase(KELP)
	_fuel = dispatch.fuel
	_kelp_paid = dispatch.kelp_paid
	_last_tick = world.tick
	var supplied: int = dispatch.supply
	return {
		"ok": true, "code": &"ok", "supply_milli": supplied, "demand": int(demand),
		"work_units": _work_units(supplied, int(demand)),
		# 浮点值仅供显示；不反推剩余工作量。
		"supply": float(supplied) / 1000.0,
		"efficiency": 1.0 if required == 0 else minf(1.0, float(supplied) / required),
		"fuel_spent": dispatch.spent, "fuel_cost": dispatch.cost, "fuel_starved": dispatch.starved,
	}


## 只使用共享库存，先扣除生产预留；两种燃料都不能借用另一种的额度。
static func _available(world: WorldState, idle := false) -> Dictionary:
	var available := {}
	for id in R.FUELS:
		var stock = world.materials.get(id, 0)
		var reserved: int = world.industry.production.reserved(id)
		if not _integer(stock, 0, LIMIT) or reserved < 0 or reserved > stock or (idle and reserved > 0):
			return {}
		available[id] = int(stock) - reserved
	return available


## G11 / 07.1：仅由 PowerSystem 在模拟层证明整个区间零负载后调用。
## 等价于 (from_tick, world.tick] 内重复 step(..., 0, ...)，不返回任何可分配工作量。
func advance_idle(world: WorldState, from_tick: Variant, base_supply: Variant, generators: Variant) -> bool:
	if world == null or not from_tick is int or from_tick < 0 or world.tick <= from_tick or world.tick > LIMIT:
		return false
	if _last_tick != from_tick and not (_last_tick == -1 and from_tick == 0):
		return false
	if not _integer(base_supply, 0, LIMIT):
		return false
	var sources := _sources(int(base_supply), generators)
	var available := _available(world, true)
	if sources.is_empty() or available.is_empty():
		return false
	# 零需求只使用被动电源，不能清除悬空炉时、扣料，或重置已累计工作分数。
	var idle := _dispatch(sources, 0, available)
	if idle.is_empty() or idle.spent != 0 or idle.fuel != _fuel or idle.kelp_paid != _kelp_paid:
		return false
	_last_tick = world.tick
	return true


## 任务初始工作量为满速所需步数 × WORK_SCALE。断电保留余量，完成时不产生负数。
static func remaining(work_left: int, work_units: int) -> int:
	if work_left < 0 or work_left > LIMIT * WORK_SCALE or work_units < 0 or work_units > WORK_SCALE:
		return -1
	return maxi(0, work_left - work_units)


func has_paid_kelp() -> bool:
	return not _kelp_paid.is_empty()


func active_fuel_id(source_id: Variant) -> String:
	if not source_id is String or not _fuel.has(source_id):
		return ""
	return KELP if _kelp_paid.has(source_id) else FUEL


## 只序列化调度器本身。调用方须与同一时刻的材料、各任务剩余工作量一起保存。
func snapshot() -> Dictionary:
	var data := {"last_tick": _last_tick, "fuel": _fuel.duplicate(), "remainder": _remainder, "divisor": _divisor}
	if has_paid_kelp():
		data["kelp_paid"] = _kelp_paid.duplicate()
	return data


func restore(raw: Variant, tick: int, generators: Variant) -> bool:
	if not raw is Dictionary or raw.size() != 4 + int(raw.has("kelp_paid")) or tick < 0 or tick > LIMIT:
		return false
	if not _integer(raw.get("last_tick"), -1, LIMIT) or not _integer(raw.get("divisor"), 1, LIMIT):
		return false
	if not _integer(raw.get("remainder"), 0, int(raw.divisor) - 1):
		return false
	if _gcd(int(raw.remainder), int(raw.divisor)) != 1 or not raw.get("fuel") is Dictionary:
		return false
	if raw.last_tick != tick and not (tick == 0 and raw.last_tick == -1 and raw.fuel.is_empty() and raw.remainder == 0):
		return false
	var sources := _sources(0, generators)
	if sources.is_empty() or raw.fuel.size() > sources.biomass.size():
		return false
	var fuel := {}
	for id in raw.fuel:
		if not id is String or not sources.biomass.has(id):
			return false
		# 扣料当步已用去一次，不可能剩下一整份炉时。
		if not _integer(raw.fuel[id], 1, sources.biomass[id].duration - 1):
			return false
		fuel[id] = int(raw.fuel[id])
	var paid := {}
	if raw.has("kelp_paid"):
		if not raw.kelp_paid is Dictionary or raw.kelp_paid.is_empty() or raw.kelp_paid.size() > fuel.size():
			return false
		for id in raw.kelp_paid:
			if not id is String or not fuel.has(id) or not is_same(raw.kelp_paid[id], true):
				return false
			paid[id] = true
	_kelp_paid = paid
	_last_tick = int(raw.last_tick)
	_divisor = int(raw.divisor)
	_remainder = int(raw.remainder)
	_fuel = fuel
	return true


static func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and is_finite(float(value)) \
		and value >= low and value <= high and int(value) == value


## 千分之一功率为最小单位，不逐台向下截断。先查额定总量上限，再做任何扣料。
static func _sources(base: int, generators: Variant) -> Dictionary:
	if not generators is Array or generators.size() > MAX_GENERATORS:
		return {}
	var ids := {}
	var biomass := {}
	var passive := base * 1000
	var total := passive
	for row in generators:
		if not row is Dictionary or not row.get("id") is String or not row.get("kind") is String:
			return {}
		if row.id.strip_edges().is_empty() or row.id.length() > 128 or ids.has(row.id) or row.kind not in KINDS:
			return {}
		ids[row.id] = true
		if not _integer(row.get("output"), 1, LIMIT) or not _integer(row.get("terrain_permille"), 0, MAX_TERRAIN_PERMILLE):
			return {}
		var power := int(row.output) * int(row.terrain_permille)
		total += power
		if total > LIMIT * 1000:
			return {}
		if row.kind == "biomass":
			var mode = row.get("fuel_id", FUEL)
			if row.size() != 5 + int(row.has("fuel_id")) or not _integer(row.get("fuel_ticks"), 1, LIMIT) \
					or not mode is String or mode not in R.FUELS:
				return {}
			biomass[row.id] = {"power": power, "duration": int(row.fuel_ticks), "fuel_id": mode}
		else:
			if row.size() != 4:
				return {}
			passive += power
	return {"passive": passive, "biomass": biomass}


## 被动电源 → 已付费炉时 → 按 ID 新启炉。拆除后剩余炉时作废，不返料。
func _dispatch(sources: Dictionary, required: int, available: Dictionary) -> Dictionary:
	var supply: int = sources.passive
	var furnaces: Dictionary = sources.biomass
	var ids := furnaces.keys()
	ids.sort()
	var fuel := {}
	var paid := {}
	var cost := {}
	var spent := 0
	var starved := false
	for id in ids:
		if not _fuel.has(id):
			continue
		var left: int = _fuel[id]
		var row: Dictionary = furnaces[id]
		if left >= row.duration:
			return {}
		if supply < required and row.power > 0:
			supply += row.power
			left -= 1
		if left > 0:
			fuel[id] = left
			if _kelp_paid.has(id):
				paid[id] = true
	for id in ids:
		if supply >= required:
			break
		var row: Dictionary = furnaces[id]
		if _fuel.has(id) or row.power == 0:
			continue
		var mode: String = row.fuel_id
		var used: int = cost.get(mode, 0)
		if used >= available[mode]:
			# 本机不擅自换料；其他机组仍可能以其自己的燃料补足缺口。
			starved = true
			continue
		cost[mode] = used + 1
		spent += 1
		supply += row.power
		if row.duration > 1:
			fuel[id] = row.duration - 1
			if mode == KELP:
				paid[id] = true
	return {"supply": supply, "fuel": fuel, "kelp_paid": paid, "spent": spent,
		"cost": cost, "starved": starved and supply < required}


## 每个工作单位以下的余数用真分数保存。两个分母均 ≤ 2^31−1，因此通分相加不越过 int64。
## 约分后仍超限才向下截到本步分母，单次舍去不足一个工作单位，绝不进位创造产量。
@warning_ignore("integer_division")
func _work_units(supplied: int, demand: int) -> int:
	if demand == 0 or supplied >= demand * 1000:
		return WORK_SCALE
	var scaled := supplied * (WORK_SCALE / 1000)
	var units := scaled / demand
	var tail := scaled % demand
	if tail == 0:
		return units
	var numerator := _remainder * demand + tail * _divisor
	var denominator := _divisor * demand
	if numerator >= denominator:
		units += 1
		numerator -= denominator
	var factor := _gcd(numerator, denominator)
	if denominator / factor > LIMIT:
		numerator = numerator / _divisor
		denominator = demand
		factor = _gcd(numerator, denominator)
	_remainder = numerator / factor
	_divisor = denominator / factor
	return units


static func _gcd(a: int, b: int) -> int:
	while b != 0:
		var next := a % b
		a = b
		b = next
	return a
