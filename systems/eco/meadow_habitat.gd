extends RefCounted

## 06.1 陆地和西部水道的区域级种群模型，每个区域独立一份。不创建场景实体，仅从实际采收事务发放再生资源。
## 物种 ID 与 field_art_data.gd 一致。数值为首轮模拟参数，不把美术演示的样例当作存档。
const RemoteLand := preload("res://systems/world/remote_land.gd")
const TICKS := preload("res://data/collection_rules.gd").STEPS_PER_SECOND
const MAX_COUNT := 2147483647
const Rules := preload("res://data/biome_habitat_rules.gd")
const TYPES := Rules.TYPES
const WEST := "west_water"
const KELP := "coastal_kelp"
const BIOMASS := "kelp_biomass"
const HOST_FLOWERS := 3
const QUALITY_GOAL := 9000

var _seed := -1
var _size := Vector2i.ZERO
var _generator := 0
var _level := -1
var _descriptor := {}
var _source_seed := -1
var _total := 0
var profile := ""
var species := []
var goals := {}
var host := ""
var _map_id := ""
var _clean := 0
var _region := ""
var _tick := 0
var _quality := 0
var _load := 0
var _populations := {}
var _elapsed := {}
var changed := false


static func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and value >= low and value <= high and int(value) == value


## 规则表只决定适配物种。地图、废品清单和环境从经验证的世界重建，不采信保存的目标或速率。
func setup(world: WorldState, industrial_load: Variant) -> bool:
	if _seed >= 0 or world == null or not _integer(industrial_load, 0, MAX_COUNT) \
			or not _integer(world.tick, 0, MAX_COUNT) or world.initial_waste_count <= 0:
		return false
	if world.water._remote_key.z >= 0:
		_descriptor = RemoteLand.habitat(world)
	elif ConfigLoader.is_global(world.generator_version):
		_descriptor = RemoteLand.globe_habitat(world)
	else:
		var cfg := ConfigLoader.load_level_config(world.level_id - 1, world.world_seed, world.generator_version, world.world_size)
		if cfg.get("level_id") != world.level_id or cfg.get("map_id") != world.map_id \
				or cfg.get("generator_version") != world.generator_version or cfg.get("seed") != world.seed_value \
				or cfg.wastes.size() != world.initial_waste_count:
			return false
		_descriptor = Rules.profile(cfg)
	if not _assign(_descriptor.get("profile", "")):
		return false
	_seed = world.world_seed
	_generator = world.generator_version
	_size = world.world_size
	_level = world.level_id
	_source_seed = world.seed_value
	_map_id = world.map_id
	_region = "region_%d" % _level
	_total = world.initial_waste_count
	_tick = world.tick
	_clean = _cleanliness(world)
	_quality = _environment(world)
	_load = int(industrial_load)
	return true


## 离开首区后，水域仍是同一个经 SaveCodec 验证的全局对象。异区只用于重建，不能远程投放。
func setup_water(world: WorldState) -> bool:
	if _seed >= 0 or world == null or not _integer(world.tick, 0, MAX_COUNT) \
			or world.water.world_seed != world.world_seed or world.water.finds.is_empty():
		return false
	if world.water.active:
		_descriptor = Rules.west_water(world)
		if _descriptor.get("profile") != WEST:
			return false
	if not _assign(WEST):
		return false
	var cfg := ConfigLoader.load_level_config(0, world.world_seed, world.generator_version, world.world_size)
	if cfg.is_empty():
		return false
	_seed = world.world_seed
	_generator = world.generator_version
	_size = world.world_size
	_level = cfg.level_id
	_source_seed = cfg.seed
	_map_id = cfg.map_id
	_region = WEST
	_total = world.water.finds.size()
	_tick = world.tick
	_clean = _wet_quality(world)
	_quality = _clean
	return true


func _assign(key: String) -> bool:
	if not Rules.PROFILES.has(key) or Rules.PROFILES[key].is_empty():
		return false
	profile = key
	species = Rules.PROFILES[key]
	for id in species:
		goals[id] = TYPES[id].goal
	host = species[0] if profile in ["coast", WEST] else species[1]
	return true


func _matches(world: WorldState) -> bool:
	if world == null or _seed < 0 or world.world_seed != _seed \
			or world.generator_version != _generator or world.world_size != _size:
		return false
	if profile == WEST:
		return world.water.active and world.level_id == _level and world.map_id == _map_id \
				and world.seed_value == _source_seed and world.water.world_seed == _seed and world.water.finds.size() == _total
	return world.level_id == _level and world.map_id == _map_id and world.seed_value == _source_seed \
			and world.initial_waste_count == _total


func _wet_quality(world: WorldState) -> int:
	return floori(10000.0 * world.water.taken.size() / _total)


func required_gear(id: String) -> int:
	if profile != WEST:
		return 0
	return WorldState.Water.DEEP if TYPES[id].action == "release" else WorldState.Water.SURFACE


## 污染恢复与真实清理两者取低。重叠污染圈即便提前消失，也不当作地面已清空。
static func _cleanliness(world: WorldState) -> int:
	var removed := world.initial_waste_count - world.wastes.size()
	return clampi(floori(10000.0 * removed / world.initial_waste_count), 0, 10000)


static func _environment(world: WorldState) -> int:
	var restored := world.pollution.restoration()
	# Float32 污染圈叠加/扣减后可能残留约十亿分之几。只修正原废已清空的本区传感值。
	if world.wastes.is_empty() and 1.0 - restored <= 0.0000001:
		return 10000
	return mini(_cleanliness(world), floori(restored * 10000))


func _suitable(id: String) -> bool:
	return _load == 0 and _quality >= TYPES[id].quality \
		and (TYPES[id].action != "release" or _populations.get(host, 0) >= HOST_FLOWERS)


static func _error(code: StringName) -> Dictionary:
	return {"ok": false, "code": code}


## 仅供核心模拟调用。stock 是上游已购入且可用的种子/个体库存（按物种 ID 计数）。
## 不代替商城；每次提交只从实有库存扣除当次投放量，校验失败不扣除也不引种。
func introduce(world: WorldState, request: Dictionary, stock: Dictionary) -> Dictionary:
	if not _matches(world) or world.tick != _tick or request.get("region") != _region:
		return _error(&"habitat_mismatch")
	var selected = request.get("species")
	var quantity = request.get("quantity")
	if selected not in species or request.get("action") != TYPES[selected].action \
			or not quantity is int or quantity < 1:
		return _error(&"invalid_payload")
	var id := str(selected)
	if profile == WEST and (not world.water.active or world.water.equipment < required_gear(id)):
		return _error(&"equipment_required")
	if not _suitable(id) or _quality != (_wet_quality(world) if profile == WEST else _environment(world)):
		return _error(&"unsuitable_habitat")
	var current := int(_populations.get(id, 0))
	if quantity > TYPES[id].limit - current:
		return _error(&"population_limit")
	var available = stock.get(id)
	if stock.is_read_only() or not available is int or available < quantity or available > MAX_COUNT:
		return _error(&"insufficient_specimens")
	if available == quantity:
		stock.erase(id)
	else:
		stock[id] = available - quantity
	_populations[id] = current + quantity
	if current == 0 or _populations[id] == TYPES[id].limit:
		_elapsed[id] = 0
	return {"ok": true, "code": &"ok"}


## 在每次环境改变、投放或存储前同步到 world.tick。先按上一个区间结算，再采样新区间；
## 刚恢复供给不能补发过去的生长，暂停期间保留半周期。没有初始种群时绝不自发生成。
func advance(world: WorldState, industrial_load: Variant) -> bool:
	return world != null and advance_sample(world.tick, world, industrial_load)


func accepts_sample(tick: int, sample: WorldState) -> bool:
	return _seed >= 0 and tick >= _tick and tick <= MAX_COUNT and (sample == null or _matches(sample))


## 远区驻留清扫机的时钟归全局调度，冻结区域无权预借环境改善，沿用最近一次权威采样。
func advance_sample(tick: int, sample: WorldState, industrial_load: Variant) -> bool:
	if not accepts_sample(tick, sample) or not _integer(industrial_load, 0, MAX_COUNT):
		return false
	changed = false
	var ticks := tick - _tick
	for id in _populations:
		var rule: Dictionary = TYPES[id]
		var count := int(_populations[id])
		if count == rule.limit or not _suitable(id) or (rule.action == "release" and count < 2):
			continue
		var accrued := int(_elapsed[id]) + ticks
		var grown := floori(float(accrued) / rule.period)
		if grown > 0:
			changed = true
		_populations[id] = mini(rule.limit, count + grown)
		_elapsed[id] = 0 if _populations[id] == rule.limit else accrued % int(rule.period)
	_tick = tick
	if sample != null:
		var old_quality := _quality
		_clean = _wet_quality(sample) if profile == WEST else _cleanliness(sample)
		_quality = _clean if profile == WEST else _environment(sample)
		changed = changed or old_quality != _quality or _load != industrial_load
		_load = int(industrial_load)
	return true


func populations() -> Dictionary:
	return _populations.duplicate()


func introduce_reason(id: String, stock: Dictionary, quantity := 1, gear := 0) -> StringName:
	if id not in species:
		return &"habitat_mismatch"
	if gear < required_gear(id):
		return &"equipment_required"
	if _load > 0:
		return &"industrial_load"
	if _quality < TYPES[id].quality:
		return &"unsuitable_habitat"
	if TYPES[id].action == "release" and _populations.get(host, 0) < HOST_FLOWERS:
		return &"host_missing"
	if quantity > TYPES[id].limit - _populations.get(id, 0):
		return &"population_limit"
	if quantity > stock.get(id, 0):
		return &"insufficient_specimens"
	return &"ok"


## 先核对栖地本步真实样本。远区已由 Ecology.advance 同步采样；world 仅提供全局库存与时钟。
func sampled_readiness(world: WorldState) -> StringName:
	if profile != "meadow" or world.world_seed != _seed or world.tick != _tick:
		return &"habitat_mismatch"
	if _clean != 10000:
		return &"cleanup_required"
	if _load > 0:
		return &"industrial_load"
	if _quality < QUALITY_GOAL:
		return &"unsuitable_habitat"
	for id in goals:
		if _populations.get(id, 0) < goals[id]:
			return &"ecology_incomplete"
	return &"ok"


func sampled_harvest_reason(world: WorldState, quantity: int, keep: int) -> StringName:
	var reason := sampled_readiness(world)
	if reason != &"ok":
		return reason
	if quantity < 1 or quantity > _populations.fiber_grass - maxi(keep, goals.fiber_grass):
		return &"no_surplus"
	if world.materials.is_read_only() or world.material_count("plant_fiber") > MAX_COUNT - quantity:
		return &"output_full"
	return &"ok"


func harvest_reason(world: WorldState, quantity := 1) -> StringName:
	if profile != "meadow" or not _matches(world) or world.tick != _tick:
		return &"habitat_mismatch"
	if not world.wastes.is_empty():
		return &"cleanup_required"
	if _quality != _environment(world):
		return &"unsuitable_habitat"
	return sampled_harvest_reason(world, quantity, goals.fiber_grass)


## 手动与采收机共用同一落仓事务。未满生长周期保留，满载期间不积攒补发。
func _deposit(world: WorldState, quantity: int, reason: StringName) -> StringName:
	if reason == &"ok":
		_populations.fiber_grass -= quantity
		world.add_materials({"plant_fiber": quantity})
	return reason


func harvest(world: WorldState, quantity: int) -> StringName:
	return _deposit(world, quantity, harvest_reason(world, quantity))


func harvest_one(world: WorldState, keep: int) -> StringName:
	return _deposit(world, 1, sampled_harvest_reason(world, 1, keep))


## 采收与存档共用的真实西水保护线。允许异区只读验货；现场与单次报价由 Ecology 复验。
func kelp_readiness(world: WorldState) -> StringName:
	var sea := world.water
	if profile != WEST or _seed != world.world_seed or _tick != world.tick or sea.world_seed != _seed \
			or world.generator_version != _generator or world.world_size != _size:
		return &"habitat_mismatch"
	if sea.equipment != WorldState.Water.DEEP:
		return &"equipment_required"
	if _total <= 0 or sea.finds.size() != _total or sea.taken.size() != _total:
		return &"cleanup_required"
	for key in sea.finds:
		if not is_same(sea.taken.get(key), true):
			return &"cleanup_required"
	if _load != 0 or _quality != 10000 or _clean != 10000:
		return &"unsuitable_habitat"
	for id in Rules.PROFILES[WEST]:
		var n = _populations.get(id)
		if not n is int or n < TYPES[id].goal or n > TYPES[id].limit:
			return &"ecology_incomplete"
	return &"ok"


func kelp_harvest_reason(world: WorldState) -> StringName:
	var guard := kelp_readiness(world)
	if guard != &"ok":
		return guard
	if _populations[KELP] <= TYPES[KELP].goal:
		return &"no_surplus"
	var holding = world.materials.get(BIOMASS, 0)
	if world.materials.is_read_only() or _populations.is_read_only() or not holding is int or holding < 0 or holding >= MAX_COUNT:
		return &"output_full"
	return &"ok"


## 仅在本步现场报价与位置均通过时调用。只移除末株，不改变另两种数量、已累计生长时间或陆地海藻。
func _cut_kelp(world: WorldState) -> StringName:
	if not _matches(world):
		return &"habitat_mismatch"
	var reason := kelp_harvest_reason(world)
	if reason == &"ok":
		_populations[KELP] -= 1
		world.add_materials({BIOMASS: 1})
	return reason


## 只提供本栖息地的 PlanetRecovery 输入。其他区域未提供事实时不得补全为健康。
func view() -> Dictionary:
	if _seed < 0:
		return {}
	return {"region": _region, "tick": _tick,
		"goals": {"quality": QUALITY_GOAL, "species": goals.duplicate()},
		"facts": {"quality": _quality, "industrial_load": _load, "populations": _populations.duplicate()}}


## 环境和工业负荷在重开时从世界重建；记录部分周期而非墙钟时间。
func snapshot() -> Dictionary:
	if _seed < 0:
		return {}
	return {"version": 1, "world_seed": _seed, "region": _region, "tick": _tick,
		"populations": _populations.duplicate(), "elapsed": _elapsed.duplicate()}


## 仅在刚对已校验世界 setup 后恢复。JSON 数值可为浮点形式的整数。
func restore(data: Dictionary, gear := 0) -> bool:
	if _seed < 0 or not _populations.is_empty() or data.get("version") != 1 \
			or data.get("world_seed") != _seed or data.get("region") != _region or data.get("tick") != _tick:
		return false
	if not data.get("populations") is Dictionary or not data.get("elapsed") is Dictionary \
			or data.populations.size() != data.elapsed.size():
		return false
	var populations := {}
	var elapsed := {}
	for id in data.populations:
		if not id is String or id not in species or gear < required_gear(id):
			return false
		var rule: Dictionary = TYPES[id]
		# 原生废品不会再生。质量可回落，但历史上不可能在清理不足时完成引种。
		if _clean < rule.quality:
			return false
		var quantity = data.populations[id]
		var clock = data.elapsed.get(id)
		if not _integer(quantity, 1, rule.limit) or not _integer(clock, 0, mini(_tick, rule.period - 1)):
			return false
		if clock > 0 and (quantity == rule.limit or (rule.action == "release" and quantity < 2)):
			return false
		populations[str(id)] = int(quantity)
		elapsed[str(id)] = int(clock)
	for id in populations:
		if TYPES[id].action == "release" and populations.get(host, 0) < HOST_FLOWERS:
			return false
	_populations = populations
	_elapsed = elapsed
	return true
