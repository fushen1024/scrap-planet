extends RefCounted

const BIOMES := ["草原", "森林", "荒漠", "工业废墟", "淡水岸", "近海"]
const GROUNDS := [
	"ground/grassland_base", "ground/forest_base", "ground/desert_base",
	"ground/ruin_base", "ground/river_base", "ground/sea_base",
]
const GROUND_DETAILS := [
	"ground/grassland_detail", "ground/forest_detail", "ground/desert_detail",
	"ground/ruin_detail", "ground/river_detail", "ground/sea_detail",
]
const HABITAT_PROPS := [
	["props/meadow_reeds", "props/meadow_flowers"],
	["props/frontier_conifer", "props/forest_stump"],
	["props/dry_scrub", "props/desert_boulder"],
	["props/ruin_broken_wall", "props/concrete_barrier"],
	["props/river_reeds", "props/wetland_reedbed"],
	["props/coast_buoy", "props/coastal_shipwreck"],
]
const WASTE := [
	[
		["皱箔包装", "foil_pouch", "褪色红标与起皱银边"],
		["缺角路锥", "broken_road_cone", "断开的反光带"],
		["破野餐箱", "smashed_picnic_cooler", "掀裂的冷藏箱盖"],
	],
	[
		["锈提灯", "rusted_lantern", "圆提环与裂玻璃"],
		["弯齿耙", "bent_rake", "旧木柄与弯曲耙齿"],
		["裂陶花盆", "broken_planter", "豁口与散落陶片"],
	],
	[
		["碎光伏板", "shattered_solar_panel", "碎裂的蓝色电池格"],
		["凹油壶", "dented_oil_can", "退色外壳与侧面凹痕"],
		["废车仪表台", "wreck_dashboard", "双表盘与垂线"],
	],
	[
		["漏液电池", "leaking_battery", "外露极柱与残液"],
		["断通风管", "split_vent_duct", "扁管口和截断接缝"],
		["裂屏终端", "cracked_display", "黑屏与分叉裂纹"],
	],
	[
		["沉边铁桶", "broken_pail", "斜露出水的桶口"],
		["断塑料浮环", "loose_plastic_ring", "缺口与环形水纹"],
		["泡水浮板", "soaked_float_board", "半浸的黄板与磨痕"],
	],
	[
		["断桨叶", "broken_propeller", "不齐的桨叶和锈轴"],
		["塌蟹笼", "collapsed_lobster_pot", "变形网格与压扁笼口"],
		["破警示浮筒", "torn_warning_buoy", "半沉的红白浮筒"],
	],
]
const SEEDS := [
	["纤维草种", "fiber_grass", 0, 8],
	["星点花种", "starflower", 0, 10],
	["铜枝松种", "copper_pine", 1, 22],
	["银皮桦种", "silver_birch", 1, 20],
	["油荚灌木种", "oilpod_shrub", 2, 14],
	["沙生麦草种", "dune_grass", 2, 9],
	["河岸芦苇种", "river_reed", 4, 12],
	["浮叶草种", "floating_leaf", 4, 16],
	["近海海藻苗", "coastal_kelp", 5, 24],
]
const MALL_SEEDS := [0, 1, 4, 5, 6]
const GROWER_SEEDS := [1, 2, 3, 4, 6, 7, 8]
const ANIMAL_BIOMES := [0, 1, 2, 4, 5]
const ANIMALS := [
	[
		["田鼠", "field_mouse", 4, "灌丛下短跑，受惊时缩身"],
		["草原野兔", "meadow_hare", 4, "长耳与蹬腿跳跃"],
		["草地蝴蝶", "meadow_butterfly", 3, "贴近开花草面飞行"],
	],
	[
		["林地松鼠", "forest_squirrel", 4, "弯尾与树下短跑"],
		["刺猬", "hedgehog", 4, "受惊时蜷成刺球"],
	],
	[
		["荒漠蜥蜴", "dune_lizard", 4, "低身快爬，长尾扫过沙面"],
		["沙地跳鼠", "desert_jerboa", 4, "细尾长耳，后腿弹跳"],
	],
	[
		["河岸蛙", "river_frog", 4, "伏在浅岸，伸腿跳水"],
		["河岸鱼", "stream_fish", 3, "随水流摆尾"],
		["湿地水鸟", "wetland_wader", 3, "长腿踩过浅滩"],
	],
	[
		["岸蟹", "shore_crab", 4, "横行并举螯"],
		["礁区小鱼", "reef_fish", 4, "橙色条带与扇形鱼尾"],
	],
]


static func texture(path: String) -> Texture2D:
	return load("res://assets/%s.png" % path) as Texture2D


static func seed_path(key: String, stage: String) -> String:
	return "flora/%s_%s" % [key, stage]
