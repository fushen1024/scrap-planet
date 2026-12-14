extends RefCounted

## G08 首轮平衡值。功率以整点计，地区系数用千分数；不读取界面状态或现实时间。
const STARTER := 96
const PER_LINE := 24
# 机组显式选择下一份原料；两种同用生物质机额定功率与燃烧时长。
const FUELS := ["organic", "kelp_biomass"]
const KINDS := ["solar", "wind", "hydro", "biomass"]
const TYPES := {
	"solar": {"name": "太阳能", "output": 24, "cost": {"metal": 3, "plastic": 2}},
	"wind": {"name": "风力", "output": 24, "cost": {"metal": 4, "plastic": 2}},
	"hydro": {"name": "水力", "output": 36, "cost": {"metal": 5, "plastic": 3}},
	"biomass": {"name": "生物质", "output": 48, "cost": {"metal": 3, "plastic": 2}, "fuel_ticks": 300},
}
static var _biomes := {}


## 地域与设施一一对应。已访问区域即使不运行产线，其装机仍属于共享电源。
static func biome(level_id: int) -> String:
	if _biomes.is_empty():
		for region in ConfigLoader.load_level_list():
			_biomes[region.id] = region.biome
	return _biomes.get(level_id, "")


static func _regions() -> int:
	if _biomes.is_empty():
		biome(1)
	return _biomes.size()


static func max_lines() -> int:
	# 每区一座普通处理场，另有全局水域站和自动制造线各一条。
	return _regions() + 2


static func max_harvesters() -> int:
	# 每个陆地生境至多一台；适用地形、登记状态和本次实际负载由采纤系统判断。
	return _regions()


static func max_refineries() -> int:
	# 每区一座独立精炼站；仓与专线不耗加工功率。
	return _regions()


static func max_auxiliary() -> int:
	# 每个真实地区一座辅助处理台，不挤占普通场、水站或制造线的名额。
	return _regions()


static func permille(kind: String, terrain: String) -> int:
	if terrain.is_empty() or not TYPES.has(kind):
		return 0
	match kind:
		"solar":
			if terrain in ["desert", "drybed", "saltflat"]:
				return 1500
			if terrain in ["forest", "snowforest"]:
				return 750
		"wind":
			if terrain in ["hills", "snowridge", "coast", "tidal"]:
				return 1500
			if terrain in ["forest", "urban"]:
				return 750
		"hydro":
			if terrain not in ["river", "wetland", "reedmarsh", "coast", "tidal", "dock"]:
				return 0
		"biomass":
			if terrain in ["forest", "greenhouse", "reedmarsh"]:
				return 1250
	return 1000
