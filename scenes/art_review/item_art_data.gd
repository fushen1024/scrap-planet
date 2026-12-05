extends RefCounted

const CATALOG = preload("res://scenes/art_review/world_asset_catalog_data.gd")
const GRADES := ["普通", "优秀", "稀有", "史诗", "传说"]
const GRADE_PATHS := ["ordinary", "fine", "rare", "epic", "legendary"]
const QUALITY_GROUPS := [
	"工业零件", "自动设备", "主机模块", "地形模块", "工业装备", "生态装备", "贸易货品", "候选样稿",
]
const COMPONENTS := [
	["合金坯", "materials/alloy_blank", "", "平坯、压槽、双层坯与加厚顶脊"],
	["精密转子", "materials/precision_rotor", "", "环形轮毂、稳定爪与分离式外环"],
	["制造台套件", "materials/factory_kit", "", "护角、加固舱与分层封装"],
	["生物树脂", "materials/bio_resin", "", "料团、密封罐与侧置容器"],
]
const CANDIDATES := [
	["生物矿物触点", "equipment/biomineral_contact", "", "矿物触点和绝缘封装"],
	["再生电路基片", "equipment/bio_circuit_substrate", "", "导线轮廓与接脚布局"],
	["传动齿轮", "equipment/transmission_gear", "", "齿缘与轮毂结构"],
	["密封轴承", "equipment/sealed_bearing", "", "中空内圈、加强框与外壳"],
	["压力阀", "equipment/pressure_valve", "", "阀杆、法兰与加强架"],
	["防水连接器", "equipment/waterproof_connector", "", "插头护套与接线端"],
	["土壤改良器", "equipment/soil_conditioner", "", "料仓、耙齿与场地罩壳"],
	["藻床采收头", "equipment/algae_harvest_head", "", "采收格栅及工作端分仓"],
	["珊瑚附着基座", "equipment/coral_mount", "", "底盘支撑与枝状附着位"],
]
const MATERIAL_GROUPS := ["材料与采样", "区域废品"]
const MATERIALS := [
	[
		["电极片", "materials/recovered_electrodes", "回收材料"],
		["电池粉料", "materials/battery_powder", "回收材料"],
		["森林树脂", "materials/forest_resin", "再生资源"],
		["树干渗脂点", "materials/resin_tapping", "场景采集点"],
		["淡水样本", "materials/freshwater", "再生资源"],
		["淡水取样标记", "materials/water_sampling_marker", "场景采集点"],
		["拆开的组件", "materials/dismantled_housing", "设备拆解"],
		["拆解回收零件", "materials/salvaged_parts", "设备拆解"],
	],
	[
		["坏椅架", "waste/broken_chair", "森林废家具"],
		["破抽屉", "waste/broken_drawer", "森林废家具"],
		["旧木板堆", "waste/forest_offcuts", "森林废家具"],
		["废旧电脑", "waste/obsolete_computer", "工业电子废品"],
		["失灵仪表", "waste/broken_meter", "工业电子废品"],
		["漂浮泡沫箱", "waste/floating_foam_box", "水域漂浮废品"],
		["破塑料浮桶", "waste/floating_drum", "水域漂浮废品"],
		["海底断锚", "waste/broken_anchor", "水下废品"],
		["沉船货物", "waste/sunken_cargo", "水下废品"],
	],
]
const STATE_GROUPS := ["主机装配", "设备作业", "货品装卸", "拆解与打捞"]
const STATES := [
	[
		["装上宽口吸附器", "equipment/wide_intake", "wide_intake", GRADES],
		["装上扩容货舱", "equipment/expanded_cargo", "expanded_cargo", GRADES],
		["装上加固履带", "equipment/reinforced_treads", "reinforced_treads", GRADES],
	],
	[
		["磁选组件", "equipment/magnetic_sorter_core", "magnetic_sorter_core", ["单件", "已安装", "运转"]],
		["工业动力单元", "equipment/industrial_power_unit", "industrial_power_unit", ["单件", "已安装", "通电"]],
		["除尘滤组", "equipment/dust_filter_pack", "dust_filter_pack", ["单件", "已安装", "运转"]],
		["播种器", "equipment/seed_spreader", "seed_spreader", ["待用", "开口", "撒料", "散落"]],
		["净水浮筒", "equipment/water_filter_float", "water_filter_float", ["待用", "吸入", "过滤", "排水"]],
		["栖息箱", "equipment/habitat_box", "habitat_box", ["待用", "开缝", "打开", "开放"]],
		["育苗盘", "equipment/seedling_tray", "seedling_tray", ["空盘", "播种", "出苗", "幼苗"]],
		["移动分拣机", "equipment/sorter_rover", "sorter_rover", ["待机", "抬筛", "翻筛", "分流"]],
		["货运履带车", "equipment/freight_carrier", "freight_carrier", ["待机", "抬斗", "倾倒", "卸货"]],
		["重废吊运机", "equipment/scrap_lifter", "scrap_lifter", ["待机", "夹持", "吊运", "下放"]],
		["水面撇收机", "equipment/water_skimmer", "water_skimmer", ["待机", "接收", "输送", "入仓"]],
	],
	[
		["密封回收货箱", "equipment/sealed_recovery_crate", "sealed_recovery_crate", ["密封", "开缝", "开盖", "全开", "交付"]],
		["种苗运输箱", "equipment/seed_transport_case", "seed_transport_case", ["密封", "开缝", "开盖", "全开", "交付"]],
	],
	[
		["设备拆解", "equipment/industrial_power_unit", "dismantle", ["设备", "拆解", "零件"]],
		["海底断锚", "waste/broken_anchor", "broken_anchor", ["沉底", "打捞"]],
		["沉船货物", "waste/sunken_cargo", "sunken_cargo", ["沉底", "打捞"]],
	],
]


static func quality_entries(group: int) -> Array:
	if group == 0:
		return COMPONENTS
	if group == QUALITY_GROUPS.size() - 1:
		return CANDIDATES
	return CATALOG.EQUIPMENT[group - 1]


static func quality_path(base_path: String, grade: int) -> String:
	if grade == 0:
		return base_path
	return "equipment/quality/%s/%s" % [base_path.get_file(), GRADE_PATHS[grade]]


static func state_paths(group: int, entry: Array) -> PackedStringArray:
	var base: String = entry[1]
	var key: String = entry[2]
	if group == 0:
		var mounts := PackedStringArray()
		for grade in GRADE_PATHS:
			mounts.append(mount_path(key, grade))
		return mounts
	if key == "dismantle":
		return PackedStringArray([base, "materials/dismantled_housing", "materials/salvaged_parts"])
	if group == 3:
		return PackedStringArray([base, "equipment/states/%s_lifted" % key])
	if entry[3].size() == 3:
		return PackedStringArray([base, "equipment/states/%s_installed_0" % key,
				"equipment/states/%s_installed_1" % key])
	var paths := PackedStringArray([base])
	for frame in range(1, 4):
		paths.append("equipment/states/%s_work_%d" % [key, frame])
	if group == 2:
		paths.append("equipment/states/delivery_seal")
	return paths


static func mount_path(product: String, grade: String) -> String:
	return "equipment/states/%s_mounted_%s" % [product, grade]
