extends RefCounted

## G11 / 10.2。徽章就是首次收据，不发放库存、星际币、科技点或新的结算指令。
## 1..20 为正式陆区，21 为西水。单一制造线与商会记 0（全局），不借用玩家当前地点。
const Rules := preload("res://data/milestone_rules.gd")
const VERSION := 1
const WEST := 21
const MASK := (1 << WEST) - 1
const GLOBAL := ["manufactured", "auto_finished", "manual_sale", "auto_sale", "order"]
const AUTONOMOUS := ["batch_completed", "auto_finished", "auto_sale"]
const WATER := ["waste_collected", "cargo_unloaded", "batch_completed", "output_collected", "species_introduced"]
var _seed := -1
var _enabled := false
var _entries := {}
var _restored := false
var _first_mask := 0
var _first_locked := false


func setup(world_seed: int) -> bool:
	if _seed >= 0 or world_seed < 0 or world_seed > ConfigLoader.MAX_WORLD_SEED:
		return false
	_seed = world_seed
	return true


func _owns(world: WorldState) -> bool:
	return world != null and world.journal == self and world.world_seed == _seed and _seed >= 0


static func _fail(code: StringName) -> Dictionary:
	return {"ok": false, "code": code, "events": [], "data": {}}


func set_guide(world: WorldState, payload: Dictionary) -> Dictionary:
	if not _owns(world) or payload.size() != 2 or not payload.get("world_seed") is int or not payload.get("enabled") is bool:
		return _fail(&"invalid_payload")
	if payload.world_seed != _seed:
		return _fail(&"quote_changed")
	if payload.enabled == _enabled:
		return _fail(&"unchanged")
	_enabled = payload.enabled
	return {"ok": true, "code": &"ok", "data": {"enabled": _enabled}, "events": [
			{"type": &"guide_changed", "tick": world.tick, "payload": {"enabled": _enabled}}]}


func guide(world: WorldState) -> Dictionary:
	if not _owns(world):
		return {}
	return {"world_seed": _seed, "guide_enabled": _enabled, "earned": _entries.keys()}


func view(world: WorldState, has_remote := false) -> Dictionary:
	if not _owns(world):
		return {}
	var out := snapshot()
	out.abilities = Rules.abilities(world, has_remote).duplicate(true)
	# v21 的首通凭据只读展示，不把旧档其它当前状态倒推成历史首次。
	out.archive = world.planet.snapshot().archive
	return out


func snapshot() -> Dictionary:
	return {"version": VERSION, "world_seed": _seed, "guide_enabled": _enabled,
			"entries": _entries.duplicate(true), "first_mask": _first_mask}


## 缩略图记录当时已到访与已清空原生清单的地块，不等同于生态达标。
## 西部水域有独立取货凭据才亮起。远区正在运行时，不能读取尚未回写的冻结行。
static func _masks(world: WorldState, regions: Dictionary, running: Dictionary) -> Vector2i:
	if world.level_id < 1 or world.level_id >= WEST or world.map_id == "test_map_64":
		return Vector2i.ZERO
	# 环形世界荒野切换只改变坐标归属。经营中心必须亲自抵达，不能凭冷区记录授予掩码。
	var global_map := ConfigLoader.is_global(world.generator_version)
	var seen := 0
	if not global_map or is_same(world.visited.get(world.level_id), true):
		seen = 1 << (world.level_id - 1)
	var clean := seen if world.initial_waste_count > 0 and world.wastes.is_empty() else 0
	for key in regions:
		var region: Dictionary = regions[key]
		var level := int(region.level_id)
		if level < 1 or level >= WEST or level == world.level_id or str(level) != key:
			return Vector2i.ZERO
		if global_map and not is_same(world.visited.get(level), true):
			continue
		var bit := 1 << (level - 1)
		seen |= bit
		var active: WorldState = running.get(key)
		var empty: bool = active.wastes.is_empty() if active != null else region.waste.is_empty()
		if empty and region.initial_waste_count > 0:
			clean |= bit
	if (seen & 1) and not world.water.taken.is_empty():
		seen |= 1 << (WEST - 1)
		if world.water.taken.size() == world.water.finds.size():
			clean |= 1 << (WEST - 1)
	return Vector2i(seen, clean)


## 野外第一件也能获得「第一件收藏」，但不能据此点亮任意中心。
## 0 只表示无中心归属，不匹配西水；必须有当前世界内实际领取的普通原生件。
static func _field_item(world: WorldState, key: Variant) -> Dictionary:
	if not ConfigLoader.is_global(world.generator_version) or world.water.geo == null \
			or not key is String or not is_same(world.field_taken.get(key), true):
		return {}
	var native := world.water.geo.field_item(key)
	if native.is_empty() or not world.item_units.has(native.item_id) or WorldState.Water.GOODS.has(native.item_id):
		return {}
	return native


static func _location(world: WorldState, id: String, data: Dictionary) -> int:
	if id in GLOBAL:
		return 0
	if id == "waste_collected" and data.has("field"):
		var native := _field_item(world, data.get("waste_id"))
		if native.is_empty() or not is_same(data.field, true) or native.owner != world.level_id \
				or data.get("level_id") != native.owner or data.get("position") != native.position \
				or data.get("item_id") != native.item_id or data.get("quantity") != 1:
			return -1
		return 0
	if data.get("zone") == "west_water" or data.get("facility_id") == WorldState.Water.WET \
			or (id == "waste_collected" and world.water.taken.has(data.get("waste_id"))):
		return WEST
	var level = data.get("level_id", world.level_id)
	if not level is int or (level != world.level_id and id != "batch_completed"):
		return -1
	return level


static func _plausible(id: String, tick: int, level: int, seen: int) -> bool:
	if id not in Rules.ORDER or tick < 0 or level < 0 or level > WEST:
		return false
	if tick == 0 and (id == "waste_collected" or id in AUTONOMOUS):
		return false
	if id == "auto_sale" and tick % WorldState.Merchants.AUTO_TICKS != 0:
		return false
	if id in GLOBAL or (level == 0 and id == "waste_collected"):
		# 野外收据在观察时由 _location、读回时由 _has_evidence 查验。
		return level == 0
	return level > 0 and (level != WEST or id in WATER) and (seen & (1 << (level - 1))) != 0


## 仅模拟边界提交真实成功事件。离线候选与已启用存档分离，不发弹窗事件。
func observe(world: WorldState, regions: Dictionary, running: Dictionary, events: Array,
		first := 0, offline := false) -> void:
	if not _owns(world) or first < 0 or first >= events.size() or (_first_locked and _entries.size() >= Rules.ORDER.size()):
		return
	var masks := Vector2i.ZERO
	for i in range(first, events.size()):
		var event = events[i]
		if not event is Dictionary or not event.get("tick") is int or event.tick != world.tick \
				or not event.get("payload") is Dictionary:
			continue
		# 同步命令可在同一 tick 连续发生。严格在首通收据所在位置封存，不能用 tick <= 回推。
		if event.get("type") == &"planet_restored":
			if not _first_locked and event.payload.get("world_seed") == _seed and world.planet.completed_tick == world.tick:
				for earned in _entries:
					_first_mask |= 1 << Rules.ORDER.find(earned)
				_first_locked = true
			continue
		var id := Rules.for_event(event)
		if id.is_empty() or _entries.has(id) or (offline and id not in AUTONOMOUS):
			continue
		var level := _location(world, id, event.payload)
		if masks.x == 0:
			masks = _masks(world, regions, running)
		if masks.x != 0 and _plausible(id, world.tick, level, masks.x):
			_entries[id] = {"tick": world.tick, "level_id": level, "visited_mask": masks.x, "cleared_mask": masks.y}


## JSON 可能读回整数型浮点值，但不能把布尔、小数、非有限值或越界数字当成合法记录。
static func _uint(n: Variant, bound: int) -> bool:
	return (n is int or n is float) and n >= 0 and n <= bound and n == int(n)


static func _subset(a: Dictionary, b: Dictionary) -> bool:
	return (a.visited_mask & b.visited_mask) == a.visited_mask and (a.cleared_mask & b.cleared_mask) == a.cleared_mask


static func _row(id: String, data: Variant, now: int, actual: Vector2i) -> Dictionary:
	if not data is Dictionary or data.size() != 4 or not _uint(data.get("tick"), now) or not _uint(data.get("level_id"), WEST) \
			or not _uint(data.get("visited_mask"), MASK) or not _uint(data.get("cleared_mask"), MASK):
		return {}
	var tick := int(data.tick)
	var level := int(data.level_id)
	var seen := int(data.visited_mask)
	var clean := int(data.cleared_mask)
	if not _plausible(id, tick, level, seen) or seen == 0 or (seen & actual.x) != seen or (clean & actual.y) != clean \
			or (seen & clean) != clean or ((seen & (1 << (WEST - 1))) != 0 and (seen & 1) == 0):
		return {}
	return {"tick": tick, "level_id": level, "visited_mask": seen, "cleared_mask": clean}


## 只做反证：v22 下不可逆的实体仍应存在。不能反向用这些实体给旧世界补章。
static func _has_evidence(world: WorldState, regions: Dictionary, id: String, level: int,
		has_sweeper_in_transit: bool) -> bool:
	match id:
		"waste_collected":
			if level == 0:
				for key in world.field_taken:
					if not _field_item(world, key).is_empty():
						return true
				return false
		"species_introduced":
			var zone := "west_water" if level == WEST else str(level)
			return not world.ecology.sample_counts(zone, world.tick).is_empty()
		"filter_installed":
			return world.remediation.installed_for(level)
		"manufactured", "auto_finished":
			return not world.industry.discovered.is_empty()
		"device_crafted":
			if has_sweeper_in_transit or not world.devices.is_empty():
				return true
			for key in regions:
				if not regions[key].get("residents", []).is_empty():
					return true
			return false
	return true


func restore(world: WorldState, raw: Variant, version: int, regions: Dictionary,
		has_sweeper_in_transit := false) -> bool:
	if not _owns(world) or _restored or _enabled or not _entries.is_empty() or version < 3 or version > WorldState.SCHEMA_VERSION:
		return false
	var ending := world.planet.completed_tick
	if raw == null and version < 22:
		# v21 的历史只有首通凭据；其后才有的里程碑不能进入旧回顾。
		_first_locked = ending >= 0
		_restored = true
		return true
	if not raw is Dictionary or raw.size() != 5 or raw.get("version") != VERSION or raw.get("world_seed") != _seed \
			or not raw.get("guide_enabled") is bool or not raw.get("entries") is Dictionary \
			or not _uint(raw.get("first_mask"), (1 << Rules.ORDER.size()) - 1) \
			or raw.entries.size() > Rules.ORDER.size() or (version < 22 and (raw.guide_enabled or not raw.entries.is_empty())):
		return false
	var rows := {}
	var first := int(raw.first_mask)
	var possible := 0
	var actual := _masks(world, regions, {}) if not raw.entries.is_empty() else Vector2i.ZERO
	for id in raw.entries:
		if not id is String or id not in Rules.ORDER:
			return false
		var row := _row(id, raw.entries[id], world.tick, actual)
		if row.is_empty() or not _has_evidence(world, regions, id, row.level_id, has_sweeper_in_transit):
			return false
		var bit := 1 << Rules.ORDER.find(id)
		if row.tick <= ending:
			possible |= bit
			if row.tick < ending and (first & bit) == 0:
				return false
		# 同一步也可能经由菜单切区。历史上的到访和原生清空只能增加，不能倒退。
		for previous in rows.values():
			if not ((row.tick <= previous.tick and _subset(row, previous)) \
					or (previous.tick <= row.tick and _subset(previous, row))):
				return false
		rows[id] = row
	if (first & possible) != first:
		return false
	_entries = rows
	_first_mask = first
	_first_locked = ending >= 0
	_enabled = raw.guide_enabled
	_restored = true
	return true
