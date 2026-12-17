extends RefCounted

## G09 / 06.2。每区只有一座普通处理场，机位和附属制造台随场迁移。
## 负荷按尚未治理的设施项数计，不表示本步排气或功率。环保总管覆盖同站后接的设备。
const RemoteLand := preload("res://systems/world/remote_land.gd")
const PowerRules := preload("res://data/power_rules.gd")
const IndustryRules := preload("res://data/industry_rules.gd")
const INDUSTRIAL := ["industrial", "factory", "dock", "urban"]
const VERSION := 1
const FACILITY := "facility_starter"
var _sites := {}  # 区域字符串 -> 实际投入的滤芯 SKU，不保存可从世界重建的负荷或位置。
var _identity := {}  # 仅缓存本局地图标识，避免反复询价时复制地图。


func installed_for(level_id: int) -> bool:
	return _sites.has(str(level_id))


## 只能传入全局 WorldState；异区运行副本没有共用发电机或升级账。
## 未访问地块按原生用地保留目标，不能在访问前获取报价、提交或恢复已治理记录。
static func _sources(world, level_id: int) -> int:
	var biome := PowerRules.biome(level_id)
	if biome.is_empty():
		return 0
	var flags := int(biome in INDUSTRIAL)
	if level_id == 1 and world.industry.bench_level == 2:
		flags |= 2
	if world.power.kind_at(level_id) == "biomass":
		flags |= 4
	return flags


static func _count(flags: int) -> int:
	return (flags & 1) + ((flags >> 1) & 1) + ((flags >> 2) & 1)


func load_for(world, level_id: int) -> int:
	if installed_for(level_id):
		return 0
	return _count(_sources(world, level_id))


## 场址几何与合法移位由 Construction / SaveCodec 校验；这里只接受正式地图及其唯一普通站。
func _matches(world, level_id: int, map_id: String, seed_value: int) -> bool:
	if PowerRules.biome(level_id).is_empty() or (not ConfigLoader.is_global(world.generator_version) \
			and world.generator_version != ConfigLoader.generator_version(world.world_seed)):
		return false
	var key := "%d:%d:%dx%d:%d" % [world.world_seed, world.generator_version, world.world_size.x,
			world.world_size.y, level_id]
	if not _identity.has(key):
		var remote: bool = level_id >= 4 and level_id <= 20 \
				and (level_id != world.level_id or world.water._remote_key.z >= 0)
		var cfg := RemoteLand.identity(level_id, world.world_seed, world.generator_version, world.world_size) if remote \
				else ConfigLoader.load_level_config(level_id - 1, world.world_seed, world.generator_version, world.world_size)
		if cfg.get("level_id") != level_id or cfg.facilities.size() != 1 or cfg.facilities[0].id != FACILITY:
			return false
		_identity[key] = {"map_id": cfg.map_id, "seed": cfg.seed}
	var expected: Dictionary = _identity[key]
	return expected.map_id == map_id and expected.seed == seed_value


func _here(world) -> bool:
	if world == null or world.remediation != self or world.facilities.size() != 1:
		return false
	var row: Dictionary = world.facilities.get(FACILITY, {})
	return row.get("id") == FACILITY and row.get("pos") is Vector2 and row.pos.is_finite() \
		and _matches(world, world.level_id, world.map_id, world.seed_value)


static func _known(sku: Variant) -> bool:
	if not sku is String:
		return false
	for grade in IndustryRules.GRADES.size():
		if sku == "filter/%d" % grade:
			return true
	return false


func _offer(world, sku: String, flags: int) -> Dictionary:
	if flags == 0 or installed_for(world.level_id) or not world.industry.discovered.has("filter"):
		return {}
	var n: int = world.industry.products.get(sku, 0) - world.industry.production.reserved(sku)
	if n < 1:
		return {}
	var result := {"world_seed": world.world_seed, "level_id": world.level_id, "facility_id": FACILITY,
		"site": world.facilities[FACILITY].pos, "source_mask": flags, "filter": sku, "available": n}
	# 与制造台同样绑定运行实例。存取、切区、搬迁、来源变化和余量变化均需重新确认。
	var scope := "%d:%d:" % [world.get_instance_id(), get_instance_id()]
	result["quote_id"] = (scope + JSON.stringify(result)).sha256_text()
	return result


func quote(world, payload: Variant) -> Dictionary:
	if not payload is Dictionary or not _known(payload.get("filter")) or not _here(world):
		return {}
	return _offer(world, payload.filter, _sources(world, world.level_id))


func view(world) -> Dictionary:
	var supported := _here(world)
	var flags := _sources(world, world.level_id) if supported else 0
	var installed := supported and installed_for(world.level_id)
	var sources: Array[String] = []
	if flags & 1:
		sources.append("industrial")
	if flags & 2:
		sources.append("workbench")
	if flags & 4:
		sources.append("biomass")
	var quotes := {}
	if flags != 0 and not installed and world.industry.discovered.has("filter"):
		for grade in IndustryRules.GRADES.size():
			var sku := "filter/%d" % grade
			var offer := _offer(world, sku, flags)
			if not offer.is_empty():
				quotes[sku] = offer
	return {"world_seed": world.world_seed, "level_id": world.level_id, "supported": supported,
		"regulated": flags != 0, "site": world.facilities[FACILITY].pos if supported else Vector2.ZERO,
		"installed": installed, "filter": _sites[str(world.level_id)] if installed else "",
		"sources": sources, "industrial_load": 0 if installed else sources.size(), "quotes": quotes}


static func _fail(reason: StringName) -> Dictionary:
	return {"ok": false, "code": reason, "events": [], "data": {}}


func install(world, payload: Variant) -> Dictionary:
	var current := quote(world, payload)
	if current.is_empty():
		return _fail(&"quote_changed")
	if current.size() != payload.size():
		return _fail(&"invalid_payload")
	for key in payload:
		if not key is String or not current.has(key) or typeof(payload[key]) != typeof(current[key]):
			return _fail(&"invalid_payload")
		if payload[key] != current[key]:
			return _fail(&"quote_changed")
	# 校验全部完成才提交，不再向玩家收取原料或金币，不修改能源、批次、品质或成长钟。
	var products: Dictionary = world.industry.products
	products[current.filter] -= 1
	if products[current.filter] == 0:
		products.erase(current.filter)
	_sites[str(world.level_id)] = current.filter
	var result := {"level_id": world.level_id, "facility_id": FACILITY, "site": current.site,
		"filter": current.filter, "quantity": 1, "previous_load": _count(current.source_mask), "industrial_load": 0}
	return {"ok": true, "code": &"ok", "data": result,
		"events": [{"type": &"filter_installed", "tick": world.tick, "payload": result.duplicate()}]}


func snapshot() -> Dictionary:
	return {"version": VERSION, "sites": _sites.duplicate()}


func _exists(world, level_id: int, regions: Dictionary) -> bool:
	if level_id == world.level_id:
		return _here(world)
	var row = regions.get(str(level_id))
	if not row is Dictionary or row.get("world_seed") != world.world_seed or row.get("level_id") != level_id \
			or row.get("generator_version") != world.generator_version or not row.get("map_id") is String \
			or not row.get("seed") is int or not row.get("facilities") is Array or row.facilities.size() != 1:
		return false
	var facility = row.facilities[0]
	return facility is Dictionary and facility.get("id") == FACILITY and _matches(world, level_id, row.map_id, row.seed)


## 在全局工业、电源和所有规范化区域均通过 SaveCodec 校验后、生态重采样前调用。
func restore(world, raw: Variant, version: int, regions: Dictionary) -> bool:
	if world == null or world.remediation != self or not _sites.is_empty() or version < 3 or version > WorldState.SCHEMA_VERSION:
		return false
	if version < 21 and raw == null:
		return true
	if not raw is Dictionary or raw.size() != 2 or not (raw.get("version") is int or raw.get("version") is float) \
			or raw.version != VERSION or not raw.get("sites") is Dictionary or raw.sites.size() > regions.size() + 1:
		return false
	if not raw.sites.is_empty() and (version < 21 or not world.industry.discovered.has("filter")):
		return false
	var sites := {}
	for key in raw.sites:
		if not key is String or key.length() > 9 or not key.is_valid_int() or str(int(key)) != key or not _known(raw.sites[key]):
			return false
		var level := int(key)
		if _sources(world, level) == 0 or not _exists(world, level, regions):
			return false
		sites[key] = raw.sites[key]
	_sites = sites
	return true
