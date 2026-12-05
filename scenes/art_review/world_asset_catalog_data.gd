extends RefCounted

# Each card stores the full name, texture path under assets, short title and visual detail.
const BUILDINGS := [
	[
		["初始回收站", "industry/starter_recycling_station", "回收站", "橙色进料斗"],
		["材料分拣站", "industry/material_sorter", "分拣站", "分拣带与输出格"],
		["重型废料场", "industry/heavy_salvage_bay", "重废料场", "重载收料口"],
		["水域回收站", "industry/wet_recovery_station", "水域站", "青色水域标记"],
		["复合废物处理厂", "industry/advanced_recovery_plant", "复合处理", "三色分流料口"],
	],
	[
		["制造工作台", "industry/fabrication_workbench", "制造台", "开放式工作面"],
		["自动装配台", "industry/assembly_press", "装配台", "装配压头"],
		["合金冶炼炉", "industry/alloy_foundry", "冶炼炉", "炉口与排气筒"],
		["精密压装机", "industry/precision_parts_press", "压装机", "中央压装窗口"],
		["工业制造台", "industry/industrial_fabricator", "工业台", "升降舱门"],
		["模块装配所", "industry/module_assembly_lab", "模块所", "机械臂与控制屏"],
	],
	[
		["物流仓储站", "industry/logistics_storehouse", "仓储站", "货物入库口"],
		["货运中转站", "industry/freight_transfer_hub", "中转站", "双卷闸装卸口"],
		["返航泊位", "automation/return_dock", "返航泊位", "低矮泊位标记"],
	],
	[
		["基础商城终端", "industry/market_terminal", "商城终端", "蓝色交易屏"],
		["星际停泊坪", "trade/merchant_landing_pad", "停泊坪", "黄灯着陆边线"],
		["星际贸易站", "industry/interstellar_trade_office", "贸易站", "窗台与识别灯"],
	],
	[
		["栖息地苗圃", "industry/habitat_nursery", "苗圃", "透明育苗顶棚"],
		["河岸净水站", "industry/river_purification_station", "净水站", "双滤罐与水口"],
		["野生动物放归站", "industry/wildlife_release_station", "放归站", "左棚与右栏"],
	],
	[
		["再生加工站", "industry/renewable_refiner", "再生站", "再生料罐"],
		["环保改造站", "industry/eco_retrofit_station", "改造站", "环保滤罐"],
		["生物材料工坊", "industry/biomaterial_plant", "材料工坊", "育材窗与储罐"],
	],
	[
		["太阳能板", "industry/solar_array", "太阳能板", "斜面光伏板"],
		["阵列式太阳能站", "industry/solar_farm_array", "太阳能阵", "四组斜面阵列"],
		["风力发电机", "industry/wind_turbine_base", "风力机", "塔身与风叶"],
		["水力发电站", "industry/hydro_generator", "水力站", "水口与闸格"],
		["生物质发电站", "industry/biomass_generator", "生物质站", "双罐与炉口"],
	],
]

const EQUIPMENT := [
	[
		["自动采集机", "automation/field_collector_east", "采集机", "小型履带车体"],
		["河岸采收机", "industry/riparian_harvester", "采收机", "绿色前置采收头"],
		["移动分拣机", "equipment/sorter_rover", "分拣机", "顶筛与侧卸料口"],
		["货运履带车", "equipment/freight_carrier", "履带货车", "开放货斗"],
		["重废吊运机", "equipment/scrap_lifter", "吊运机", "外伸臂与钩爪"],
		["水面撇收机", "equipment/water_skimmer", "撇收机", "浮航底座与撇口"],
	],
	[
		["吸附模块", "modules/intake_module", "吸附模块", "基础橙色吸口"],
		["货舱模块", "modules/cargo_module", "货舱模块", "基础货舱框"],
		["行走模块", "modules/drive_module", "行走模块", "基础走行组件"],
		["宽口吸附器", "equipment/wide_intake", "宽口吸附", "扩展进料格栅"],
		["扩容货舱", "equipment/expanded_cargo", "扩容货舱", "加强宽箱体"],
		["加固履带", "equipment/reinforced_treads", "加固履带", "加厚履带节"],
		["返航信标", "equipment/return_beacon", "返航信标", "伸杆与青色灯"],
	],
	[
		["沙地底盘", "modules/sand_chassis", "沙地底盘", "沙地承重滑板"],
		["重载抓臂", "modules/heavy_gripper", "重载抓臂", "工业废墟抓取"],
		["浮航模块", "modules/float_module", "浮航模块", "水面双浮筒"],
		["潜水模块", "modules/dive_module", "潜水模块", "密封潜航单元"],
	],
	[
		["装配机械臂", "equipment/assembly_manipulator", "装配臂", "转座和双指夹头"],
		["磁选组件", "equipment/magnetic_sorter_core", "磁选组件", "马蹄形磁芯"],
		["工业动力单元", "equipment/industrial_power_unit", "动力单元", "双端子与能量标记"],
		["除尘滤组", "equipment/dust_filter_pack", "除尘滤组", "筒身与平行滤格"],
	],
	[
		["播种器", "equipment/seed_spreader", "播种器", "种筒与撒播口"],
		["净水浮筒", "equipment/water_filter_float", "净水浮筒", "水面浮座与滤芯"],
		["野生动物栖息箱", "equipment/habitat_box", "栖息箱", "尖顶与圆巢口"],
		["育苗盘", "equipment/seedling_tray", "育苗盘", "并排幼苗格"],
	],
	[
		["密封回收货箱", "equipment/sealed_recovery_crate", "回收货箱", "加固条与货运标记"],
		["精密零件匣", "equipment/precision_parts_case", "零件匣", "蓝灰内衬与分槽"],
		["再生树脂桶", "equipment/biopolymer_cask", "树脂桶", "密封环与青绿桶身"],
		["种苗运输箱", "equipment/seed_transport_case", "种苗箱", "浅绿种苗观察窗"],
	],
]
