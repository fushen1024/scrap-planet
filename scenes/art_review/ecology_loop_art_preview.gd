extends ColorRect

const AMBER := Color("#edb467")
const MINT := Color("#93dac3")
const WARN := Color("#eb9b78")
const DARK_PLANET := preload("res://assets/ui/planet_early.png")
const GREEN_PLANET := preload("res://assets/ui/planet_restored.png")
const REFINERY := preload("res://assets/industry/renewable_refiner.png")
const RETROFIT := preload("res://assets/industry/eco_retrofit_station.png")
const LIFE_CYCLE := preload("res://scenes/art_review/life_cycle_art_review.tscn")
const RIVER_MIST := preload("res://scenes/art_review/river_mist_art_review.tscn")
const RECOVERY_STAGES := ["未清理 · 泵站河岸", "已清理 · 河床露出", "种植期 · 水道复通", "生态稳定 · 继续经营"]
const SPECIES := ["河岸鱼群", "湿地水鸟", "草地蝶群"]
const CONDITIONS := ["清水河道 · 缓流", "浅水滩 · 芦苇带", "草坡 · 连片野花"]
const POPULATIONS := [[2, 4, 6], [1, 3, 4], [2, 5, 6]]
const HABITAT_EDGE_INDEX := [1, 0, 2]
const VIEWS := [0, 2, 3]
const ARCHIVES := ["档案 · 最初荒地", "档案 · 河岸复绿", "档案 · 生态闭环"]
const ANIMALS := [
	preload("res://assets/wildlife/stream_fish.png"),
	preload("res://assets/wildlife/wetland_wader.png"),
	preload("res://assets/wildlife/meadow_butterfly.png"),
]
const HABITAT_FLOORS := [
	preload("res://assets/ground/water_recovered.png"),
	preload("res://assets/ground/marsh_margin.png"),
	preload("res://assets/ground/riparian_grass_bloom.png"),
]
const HABITAT_DETAILS := [
	preload("res://assets/props/wetland_reedbed.png"),
	preload("res://assets/props/wetland_reedbed.png"),
	preload("res://assets/props/flower_strip.png"),
]

var _survey: Tween
var _species := 0
var _time := 0.0
var _creatures: Array[Sprite2D] = []
var _creature_origins: Array[Vector2] = []

@onready var _tabs: TabContainer = $ArtTabs
@onready var _recovery: Control = $ArtTabs/Recovery
@onready var _basin = $ArtTabs/Recovery/BasinView/Artwork/Basin
@onready var _habitat: Control = $ArtTabs/Habitat
@onready var _circular: Control = $ArtTabs/CircularProduction
@onready var _globe: Control = $ArtTabs/GlobalEcology
@onready var _history: Control = $ArtTabs/History
@onready var _archive_basin = $ArtTabs/History/ArchiveView/Artwork/Basin


func _ready() -> void:
	for index in RECOVERY_STAGES.size():
		_recovery.get_node("Stage%d" % index).pressed.connect(_choose_stage.bind(index))
	_recovery.get_node("ShowRestoration").pressed.connect(_play_restoration)
	_recovery.get_node("OpenPlacement").pressed.connect(_open_placement_review)
	_recovery.get_node("OpenMist").pressed.connect(_open_mist_review)
	_habitat.get_node("LifeCycle").pressed.connect(_open_life_cycle)
	for index in SPECIES.size():
		_habitat.get_node("Species%d" % index).pressed.connect(_show_species.bind(index))
		_habitat.get_node("Population%d" % index).pressed.connect(_show_population.bind(index))
	for index in range(6):
		var animal: Sprite2D = _habitat.get_node("Creature%d" % index)
		_creatures.append(animal)
		_creature_origins.append(animal.position)
	_circular.get_node("OldPlant").pressed.connect(_show_retrofit.bind(false))
	_circular.get_node("NewPlant").pressed.connect(_show_retrofit.bind(true))
	_globe.get_node("Near").pressed.connect(_show_global_status.bind(false))
	_globe.get_node("Done").pressed.connect(_show_global_status.bind(true))
	_globe.get_node("VisitHistory").pressed.connect(_open_history)
	for index in ARCHIVES.size():
		_history.get_node("Archive%d" % index).pressed.connect(_show_archive.bind(index))
	_history.get_node("Continue").pressed.connect(_continue_management)
	_tabs.tab_changed.connect(_on_tab_changed)
	_show_species(0)
	_show_global_status(false)


func _process(delta: float) -> void:
	_time += delta
	match _tabs.current_tab:
		1:
			for index in _creatures.size():
				var phase := _time * (3.5 if _species == 2 else 1.9) + 0.92 * index
				var motion := Vector2(roundf(sin(phase) * 5.0), roundf(cos(phase) * 3.0))
				_creatures[index].position = _creature_origins[index] + motion
				_creatures[index].frame = floori(_time * 6.0 + index) % 3
		2:
			_circular.get_node("FiberPacket").position.x = 83.0 + roundf(fposmod(_time * 19.0, 58.0))
			_circular.get_node("ResinPacket").position.x = 207.0 + roundf(fposmod(_time * 17.0, 53.0))
			_circular.get_node("Exhaust").frame = floori(_time * 4.0) % 4


func _choose_stage(index: int) -> void:
	if _survey and _survey.is_valid():
		_survey.kill()
	_end_restoration()
	_show_stage(index)


func _show_stage(index: int) -> void:
	_basin.set_stage(index)
	_recovery.get_node("RecoveryStage").text = RECOVERY_STAGES[index]
	_recovery.get_node("RecoveryMark").color = MINT if index > 1 else AMBER
	_recovery.get_node("Cleanup").text = "清理进度  0%" if index == 0 else "清理进度  100%"
	for stage in RECOVERY_STAGES.size():
		_recovery.get_node("Stage%d" % stage).set_pressed_no_signal(index == stage)


func _play_restoration() -> void:
	_show_stage(0)
	_recovery.get_node("ShowRestoration").disabled = true
	_recovery.get_node("ShowRestoration").text = "演示中"
	_survey = create_tween()
	for stage in range(1, RECOVERY_STAGES.size()):
		_survey.tween_interval(1.45)
		_survey.tween_callback(_show_stage.bind(stage))
	_survey.tween_callback(_end_restoration)


func _end_restoration() -> void:
	_recovery.get_node("ShowRestoration").disabled = false
	_recovery.get_node("ShowRestoration").text = "演示恢复"


func _open_placement_review() -> void:
	get_tree().change_scene_to_file("res://scenes/art_review/habitat_actions_review.tscn")


func _open_mist_review() -> void:
	if _survey and _survey.is_valid():
		_survey.pause()
	var preview := RIVER_MIST.instantiate()
	_tabs.hide()
	add_child(preview)
	preview.get_node("Motion").grab_focus()
	preview.exit_requested.connect(_close_mist_review.bind(preview))


func _close_mist_review(preview: Control) -> void:
	preview.queue_free()
	_tabs.show()
	_recovery.get_node("OpenMist").grab_focus()
	if _survey and _survey.is_valid():
		_survey.play()


func _open_life_cycle() -> void:
	var preview := LIFE_CYCLE.instantiate()
	add_child(preview)
	preview.select_mode(1 if _species == 2 else 0)
	preview.exit_requested.connect(_close_life_cycle.bind(preview))
	_tabs.hide()


func _close_life_cycle(preview: Control) -> void:
	preview.hide()
	preview.queue_free()
	_tabs.show()


func _on_tab_changed(index: int) -> void:
	if _survey and _survey.is_valid():
		if index == 0:
			_survey.play()
		else:
			_survey.pause()


func _show_species(index: int) -> void:
	_species = index
	_habitat.get_node("HabitatName").text = SPECIES[index]
	_habitat.get_node("Conditions").text = CONDITIONS[index]
	_habitat.get_node("HabitatFloor").texture = HABITAT_FLOORS[index]
	_habitat.get_node("HabitatEdge").texture = HABITAT_FLOORS[HABITAT_EDGE_INDEX[index]]
	for choice in SPECIES.size():
		_habitat.get_node("Species%d" % choice).set_pressed_no_signal(index == choice)
		_habitat.get_node("HabitatProp%d" % choice).texture = HABITAT_DETAILS[index]
	for specimen in _creatures:
		specimen.texture = ANIMALS[index]
	_show_population(1)


func _show_population(index: int) -> void:
	var counts: Array = POPULATIONS[_species]
	var count: int = counts[index]
	var limit: int = counts.back()
	_habitat.get_node("PopulationValue").text = "样例种群  %d / %d" % [count, limit]
	_habitat.get_node("PopulationFill").size.x = roundf(94.0 * count / limit)
	for choice in 3:
		_habitat.get_node("Population%d" % choice).set_pressed_no_signal(index == choice)
	for specimen in _creatures.size():
		_creatures[specimen].visible = specimen < count


func _show_retrofit(updated: bool) -> void:
	var load_label: Label = _circular.get_node("Load")
	_circular.get_node("OldPlant").set_pressed_no_signal(not updated)
	_circular.get_node("NewPlant").set_pressed_no_signal(updated)
	_circular.get_node("RenewableStation").texture = RETROFIT if updated else REFINERY
	_circular.get_node("Exhaust").visible = not updated
	_circular.get_node("LoadFill").size.x = 0.0 if updated else 74.0
	load_label.text = "工业负荷  0" if updated else "工业负荷  24"
	load_label.add_theme_color_override("font_color", MINT if updated else WARN)


func _show_global_status(complete: bool) -> void:
	var highlight := MINT if complete else AMBER
	var percent: Label = _globe.get_node("GlobalPercent")
	var status: Label = _globe.get_node("GlobalStatus")
	var goal: Label = _globe.get_node("GoalState1")
	var fill: ColorRect = _globe.get_node("GlobalFill")
	_globe.get_node("Near").set_pressed_no_signal(not complete)
	_globe.get_node("Done").set_pressed_no_signal(complete)
	percent.text = "100%" if complete else "99.8%"
	percent.add_theme_color_override("font_color", highlight)
	status.text = "生态达标 · 可查看回顾" if complete else "还差一项生态条件"
	status.add_theme_color_override("font_color", highlight)
	goal.text = "达标" if complete else "待达标"
	goal.add_theme_color_override("font_color", highlight)
	_globe.get_node("GoalLamp1").color = highlight
	fill.color = highlight
	fill.size.x = 117.0 if complete else 116.0
	_globe.get_node("VisitHistory").disabled = not complete


func _open_history() -> void:
	_show_archive(0)
	_tabs.current_tab = 4


func _show_archive(index: int) -> void:
	_archive_basin.set_stage(VIEWS[index])
	_history.get_node("ArchiveTitle").text = ARCHIVES[index]
	_history.get_node("ArchiveMark").color = MINT if index == 2 else AMBER
	_history.get_node("ArchivePlanet").texture = DARK_PLANET if index == 0 else GREEN_PLANET
	for archive in ARCHIVES.size():
		_history.get_node("Archive%d" % archive).set_pressed_no_signal(index == archive)


func _continue_management() -> void:
	_choose_stage(3)
	_tabs.current_tab = 0
