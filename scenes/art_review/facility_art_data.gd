extends RefCounted

const CATALOG := preload("res://scenes/art_review/world_asset_catalog_data.gd")

const LEVELS := [
	["初始回收站", "starter_recycling_station", ["单料斗", "加宽进料口", "双料斗分流"]],
	["制造工作台", "fabrication_workbench", ["开放工作面", "封闭装配舱", "装配与检测双舱"]],
	["物流仓储站", "logistics_storehouse", ["单仓门", "双装卸口", "三仓门与值守层"]],
]
const WORK := [
	["物流仓储站", "warehouse_loading", ["关门待机", "仓门上升", "货箱到站", "货箱入库", "仓位堆满"], "ground/asphalt_plain", false],
	["栖息地苗圃", "nursery_transfer", ["育苗棚关闭", "棚门开启", "苗盘出棚", "推车搬运", "运到棚外"], "ground/riparian_grass", false],
	["野生动物放归站", "release_gate", ["围栏关闭", "打开围栏", "野兔出栏", "跑向草地", "放归完成"], "ground/meadow_field", false],
	["水力发电站", "hydro_gate", ["闸门关闭", "闸门上升", "水流过闸", "水轮转动", "持续通水"], "ground/water_recovered", true],
	["生物质发电站", "biomass_feed", ["炉膛待机", "纤维进料", "炉内点火", "火苗升起", "稳定燃烧"], "ground/asphalt_loading_strip", true],
]
const RETROFITS := [
	["初始回收站", "starter_recycling_station", "外接集尘管、双滤罐和检修屏"],
	["制造工作台", "fabrication_workbench", "装配舱侧接净化管路"],
]
const SITE_CHANGES := [
	["仓储站迁移", ["标记原址与新址", "整站挂钩起吊", "落车固定", "整站随车转运", "新址缓慢落位", "原址清理"]],
	["仓储站拆除", ["标记作业区", "吊离屋顶", "移走墙体", "组件装车", "载车离场", "清理空地"]],
]
const WAREHOUSE_PATH := "industry/logistics_storehouse"


static func texture(path: String) -> Texture2D:
	return load("res://assets/%s.png" % path) as Texture2D


static func site_changes() -> Array:
	var entries := SITE_CHANGES.duplicate()
	for group: Array in CATALOG.BUILDINGS:
		for entry: Array in group:
			if entry[1] != WAREHOUSE_PATH:
				entries.append(["%s迁移" % entry[0], SITE_CHANGES[0][1], entry[1]])
	return entries
