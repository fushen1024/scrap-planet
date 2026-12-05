extends ColorRect

const LESSONS := [
	"拖动摇杆，把机器人移到废品旁。",
	"进入吸附范围，废品会被吸入货舱。",
	"回到处理场，将货舱里的废品卸入进料口。",
]
const CAPABILITIES := ["拾荒", "机械", "工业", "生态", "重生"]
const CAPABILITY_LINES := [
	["近距离收集与卸载", "在废弃场地建立起点"],
	["回收、制造和模块升级", "扩展机器人与工具的用途"],
	["自动化、能源和星际贸易", "让分布式基地接力生产"],
	["恢复栖息地与再生采收", "用再生原料继续生产"],
	["全球生态达标与历史回顾", "保留场地，可继续经营"],
]
const ARCHIVE_STAGES := [0, 2, 3]
const ARCHIVE_NAMES := ["档案 · 最初荒地", "档案 · 河岸复绿", "档案 · 重生时刻"]
const ARCHIVE_STATES := ["历史回顾", "水道复通", "生态恢复 100%"]
const MAP_ARCHIVE := preload("res://scenes/art_review/map_archive_art_review.tscn")
const MEDIA_TITLES := ["发布横幅", "荒地探索", "工业贸易", "河岸回绿"]
const MEDIA_IMAGES := [
	preload("res://assets/release/feature_graphic_1024x500.png"),
	preload("res://assets/release/screenshot_exploration_1280x720.png"),
	preload("res://assets/release/screenshot_industry_1280x720.png"),
	preload("res://assets/release/screenshot_recovery_1280x720.png"),
]

var _step := 0
var _boot_tween: Tween
var _lesson_tween: Tween
var _toast_tween: Tween
var _beacon_tween: Tween

@onready var _tabs: TabContainer = $ArtTabs
@onready var _title: Control = $ArtTabs/LaunchTitle
@onready var _intro: Control = $ArtTabs/Onboarding
@onready var _capability: Control = $ArtTabs/Capabilities
@onready var _archive: Control = $ArtTabs/EndingArchive
@onready var _media: Control = $ArtTabs/LaunchMedia
@onready var _riverbank: ShaderMaterial = $ArtTabs/LaunchTitle/TitleTerrain.material
@onready var _title_art: Array[CanvasItem] = [
	$ArtTabs/LaunchTitle/GameTitleShadow, $ArtTabs/LaunchTitle/GameTitle, $ArtTabs/LaunchTitle/TitleRule,
]
@onready var _title_controls: Array[Button] = [$ArtTabs/LaunchTitle/StartDemo, $ArtTabs/LaunchTitle/ReplayBoot]
@onready var _robot: TextureRect = $ArtTabs/Onboarding/Collector
@onready var _waste: TextureRect = $ArtTabs/Onboarding/Waste
@onready var _thumb: TextureRect = $ArtTabs/Onboarding/JoystickThumb
@onready var _collect_cue: AnimatedSprite2D = $ArtTabs/Onboarding/CollectCue
@onready var _unload_cue: AnimatedSprite2D = $ArtTabs/Onboarding/UnloadCue
@onready var _archive_basin = $ArtTabs/EndingArchive/ArchiveView/Artwork/Basin
@onready var _easter: ColorRect = $ArtTabs/EndingArchive/Easter


func _ready() -> void:
	_title.get_node("StartDemo").pressed.connect(_start_onboarding)
	_title.get_node("ReplayBoot").pressed.connect(_play_boot)
	_intro.get_node("Previous").pressed.connect(_previous_step)
	_intro.get_node("Next").pressed.connect(_next_step)
	_intro.get_node("ReplayStep").pressed.connect(_play_step)
	_intro.get_node("Skip").pressed.connect(_open_capabilities)
	_collect_cue.animation_finished.connect(_collect_cue.hide)
	_unload_cue.animation_finished.connect(_unload_cue.hide)
	for index in CAPABILITIES.size():
		_capability.get_node("Capability%d" % index).pressed.connect(_select_capability.bind(index))
	_capability.get_node("ShowAchievement").pressed.connect(_show_achievement)
	for index in ARCHIVE_STAGES.size():
		_archive.get_node("Archive%d" % index).pressed.connect(_select_archive.bind(index))
	_archive.get_node("EasterToggle").toggled.connect(_show_easter)
	_archive.get_node("Continue").pressed.connect(_continue_management)
	_archive.get_node("MapArchive").pressed.connect(_open_map_archive)
	for index in MEDIA_IMAGES.size():
		_media.get_node("Media%d" % index).pressed.connect(_select_media.bind(index))
	_tabs.tab_changed.connect(_on_tab_changed)
	_select_capability(0)
	_select_archive(0)
	_select_media(0)
	_play_boot()


func _play_boot() -> void:
	if _boot_tween:
		_boot_tween.kill()
	_set_restoration(0.0)
	_set_title_opacity(0.0)
	for button in _title_controls:
		button.hide()
	_boot_tween = create_tween()
	_boot_tween.tween_interval(0.85)
	_boot_tween.tween_method(_set_restoration, 0.0, 1.0, 1.55).set_trans(Tween.TRANS_SINE)
	_boot_tween.tween_interval(0.40)
	_boot_tween.tween_method(_set_restoration, 1.0, 2.0, 1.90).set_trans(Tween.TRANS_SINE)
	_boot_tween.tween_interval(0.40)
	_boot_tween.tween_method(_set_title_opacity, 0.0, 1.0, 0.78).set_trans(Tween.TRANS_SINE)
	_boot_tween.tween_callback(_show_title)


func _set_restoration(amount: float) -> void:
	_riverbank.set_shader_parameter(&"restoration", amount)


func _set_title_opacity(amount: float) -> void:
	for part in _title_art:
		part.modulate.a = amount


func _show_title() -> void:
	_set_restoration(2.0)
	_set_title_opacity(1.0)
	for button in _title_controls:
		button.show()


func _start_onboarding() -> void:
	_step = 0
	_tabs.current_tab = 1


func _previous_step() -> void:
	_step = maxi(0, _step - 1)
	_play_step()


func _next_step() -> void:
	if _step == LESSONS.size() - 1:
		_open_capabilities()
		return
	_step += 1
	_play_step()


func _open_capabilities() -> void:
	_tabs.current_tab = 2


func _on_tab_changed(index: int) -> void:
	if index != 0 and _boot_tween and _boot_tween.is_valid():
		_boot_tween.kill()
		_show_title()
	if index == 1:
		_play_step()
	elif _lesson_tween:
		_lesson_tween.kill()
	if index != 3:
		_archive.get_node("EasterToggle").set_pressed_no_signal(false)
		_show_easter(false)


func _play_step() -> void:
	if _lesson_tween:
		_lesson_tween.kill()
	_collect_cue.stop()
	_unload_cue.stop()
	_collect_cue.hide()
	_unload_cue.hide()
	_intro.get_node("StepCount").text = "%d / %d" % [_step + 1, LESSONS.size()]
	_intro.get_node("Instruction").text = LESSONS[_step]
	_intro.get_node("Previous").disabled = _step == 0
	_intro.get_node("Next").text = "完成引导" if _step == 2 else "下一步"
	var arrow: Label = _intro.get_node("Direction")
	arrow.position.x = [91.0, 125.0, 171.0][_step]
	arrow.text = "←" if _step == 1 else "→"
	_robot.position.x = 58.0 if _step == 0 else 108.0
	_thumb.position.x = 31.0
	_waste.position = Vector2(146, 67)
	_waste.visible = _step < 2
	_lesson_tween = create_tween().set_trans(Tween.TRANS_SINE)
	_lesson_tween.tween_interval(0.24)
	match _step:
		0:
			_lesson_tween.tween_property(_robot, "position:x", 108.0, 0.85)
			_lesson_tween.parallel().tween_property(_thumb, "position:x", 37.0, 0.24)
			_lesson_tween.tween_property(_thumb, "position:x", 31.0, 0.12)
		1:
			_lesson_tween.tween_property(_waste, "position:x", 116.0, 0.45)
			_lesson_tween.tween_callback(_finish_collection)
		2:
			_lesson_tween.tween_property(_robot, "position:x", 212.0, 1.05)
			_lesson_tween.tween_callback(_finish_unload)


func _finish_collection() -> void:
	_waste.hide()
	_collect_cue.show()
	_collect_cue.play(&"collect")


func _finish_unload() -> void:
	_unload_cue.show()
	_unload_cue.play(&"unload")


func _select_capability(index: int) -> void:
	for choice in CAPABILITIES.size():
		_capability.get_node("Capability%d" % choice).set_pressed_no_signal(choice == index)
	_capability.get_node("CapabilityTitle").text = CAPABILITIES[index]
	_capability.get_node("CapabilityLine1").text = CAPABILITY_LINES[index][0]
	_capability.get_node("CapabilityLine2").text = CAPABILITY_LINES[index][1]


func _show_achievement() -> void:
	var toast: ColorRect = _capability.get_node("Toast")
	if _toast_tween:
		_toast_tween.kill()
	toast.modulate.a = 1.0
	toast.show()
	_toast_tween = create_tween()
	_toast_tween.tween_interval(1.7)
	_toast_tween.tween_property(toast, "modulate:a", 0.0, 0.32)
	_toast_tween.tween_callback(toast.hide)


func _select_archive(index: int) -> void:
	_archive_basin.set_stage(ARCHIVE_STAGES[index])
	_archive.get_node("ArchiveName").text = ARCHIVE_NAMES[index]
	_archive.get_node("ArchiveState").text = ARCHIVE_STATES[index]
	_archive.get_node("EasterToggle").set_pressed_no_signal(false)
	_show_easter(false)
	for choice in ARCHIVE_STAGES.size():
		_archive.get_node("Archive%d" % choice).set_pressed_no_signal(choice == index)


func _show_easter(enabled: bool) -> void:
	if _beacon_tween:
		_beacon_tween.kill()
	_easter.visible = enabled
	if enabled:
		var halo: ColorRect = _easter.get_node("BeaconHalo")
		halo.modulate.a = 0.45
		_beacon_tween = create_tween().set_loops().set_trans(Tween.TRANS_SINE)
		_beacon_tween.tween_property(halo, "modulate:a", 1.0, 0.62)
		_beacon_tween.tween_property(halo, "modulate:a", 0.45, 0.62)


func _continue_management() -> void:
	_select_archive(2)
	_archive.get_node("ArchiveState").text = "继续经营"


func _open_map_archive() -> void:
	var map_archive := MAP_ARCHIVE.instantiate()
	_tabs.hide()
	add_child(map_archive)
	map_archive.get_node("Region0").grab_focus()
	map_archive.exit_requested.connect(_close_map_archive.bind(map_archive))


func _close_map_archive(map_archive: Control) -> void:
	map_archive.queue_free()
	_tabs.show()
	_archive.get_node("MapArchive").grab_focus()


func _select_media(index: int) -> void:
	_media.get_node("MediaTitle").text = MEDIA_TITLES[index]
	_media.get_node("MediaSize").text = "1024 × 500" if index == 0 else "1280 × 720"
	_media.get_node("MediaImage").texture = MEDIA_IMAGES[index]
	for choice in MEDIA_IMAGES.size():
		_media.get_node("Media%d" % choice).set_pressed_no_signal(choice == index)
