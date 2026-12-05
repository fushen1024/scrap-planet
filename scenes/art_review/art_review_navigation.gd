extends Node

const DIRECTORY := "res://scenes/art_review/art_review_index.tscn"
const SCENE_DIRECTORY := "res://scenes/art_review/"
const SECTIONS: Array[String] = ["阶段验收", "物品与设施", "地形与生态"]
const ENTRIES := [
	[
		{ "title": "V0.1 · 场地与收集", "detail": "场地、全图、机器人与废品", "scene": "phase_one_art_review" },
		{ "title": "V0.2 · 回收与制造", "detail": "回收处理、制造研究、商城", "scene": "phase_two_art_review" },
		{ "title": "V0.3 · 自动化", "detail": "图纸、采集器制作与运输", "scene": "phase_three_art_review" },
		{ "title": "V0.4 · 跨区探索", "detail": "地貌、水道与机器人形态", "scene": "phase_four_art_review" },
		{ "title": "V0.5 · 工业与贸易", "detail": "多级制造、能源、星际贸易", "scene": "phase_five_art_review" },
		{ "title": "V0.6 · 生态闭环", "detail": "区域恢复、繁殖、历史回顾", "scene": "phase_six_art_review" },
		{ "title": "V0.7 · 测试版界面", "detail": "离线报告、存档与操作反馈", "scene": "phase_seven_art_review" },
		{ "title": "V1.0 · 首发画面", "detail": "启动、引导、成就、结局档案", "scene": "release_one_art_review" },
	],
	[
		{ "title": "世界素材图鉴", "detail": "星际商人、建筑与装备", "scene": "world_asset_art_review" },
		{ "title": "物品美术", "detail": "五档品质、状态和废品", "scene": "catalog_item_art" },
		{ "title": "建筑专题", "detail": "等级、作业、迁移与拆除", "scene": "facility_art_review" },
		{ "title": "机器人形态动作", "detail": "履带、浮航、潜水和重载", "scene": "robot_motion_art_review" },
		{ "title": "贸易美术", "detail": "放货、传送带与拾取", "scene": "trade_handoff_art_review" },
		{ "title": "配方结果", "detail": "缺料、发现配方与定向研究", "scene": "recipe_result_art_review" },
		{ "title": "跨区巡览", "detail": "区块接缝、天气与地图反馈", "scene": "frontier_world_tour" },
		{ "title": "深海处理设施", "detail": "水下收料、转运和出料", "scene": "deep_sea_art_review" },
	],
	[
		{ "title": "野外与生态", "detail": "地区废品、种子和动物", "scene": "field_art_review" },
		{ "title": "陆地恢复", "detail": "定植、成片、采后和返青", "scene": "land_recovery_art_review" },
		{ "title": "水域地形", "detail": "湖岸、河口、近海和藻床", "scene": "waterway_art_review" },
		{ "title": "珊瑚群", "detail": "六种轮廓与三种密度", "scene": "coral_reef_art_review" },
		{ "title": "种植、放归与建造", "detail": "查看选址及各段动作", "scene": "habitat_actions_review" },
		{ "title": "繁殖动作", "detail": "稚鱼随群与蝴蝶羽化", "scene": "life_cycle_art_review" },
		{ "title": "河岸晨雾", "detail": "水渠漂移与湿岸雾带", "scene": "river_mist_art_review" },
		{ "title": "地图档案", "detail": "林地、工业用地和近海对照", "scene": "map_archive_art_review" },
	],
]

var section := 0
var entry := 0


func open_entry(section_index: int, entry_index: int) -> void:
	var page: Dictionary = ENTRIES[section_index][entry_index]
	if _change_scene(SCENE_DIRECTORY + page.scene + ".tscn"):
		section = section_index
		entry = entry_index


func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if not key or not key.pressed or key.echo:
		return
	var scene := get_tree().current_scene
	if not scene or scene.scene_file_path == DIRECTORY:
		return
	if key.keycode == KEY_F9:
		get_viewport().set_input_as_handled()
		_change_scene(DIRECTORY)
	elif key.keycode == KEY_F10 and section == 0:
		get_viewport().set_input_as_handled()
		if entry + 1 < ENTRIES[0].size():
			open_entry(0, entry + 1)
		else:
			_change_scene(DIRECTORY)


func _change_scene(path: String) -> bool:
	var result := get_tree().change_scene_to_file(path)
	if result != OK:
		push_error("Could not open art review scene %s: %s" % [path, error_string(result)])
	return result == OK
