extends ColorRect

const MINT := Color("#93dac3")
const AMBER := Color("#edb467")
const MUTED := Color("#b5c4c6")
const WARN := Color("#eb9b78")
const RETURN_ICONS := [
	preload("res://assets/ui/return_idle.png"),
	preload("res://assets/ui/return_clock.png"),
	preload("res://assets/ui/return_cap.png"),
	preload("res://assets/ui/return_clock_reset.png"),
]
const SAVE_ICONS := [
	preload("res://assets/ui/save_verified.png"),
	preload("res://assets/ui/save_upgrade.png"),
	preload("res://assets/ui/save_backup.png"),
]
const RETURN_TIMES := ["0 小时", "12 小时", "16 小时", "时间回拨"]
const RETURN_MESSAGES := [
	"离线时间为零，暂无新增产出",
	"仓储达到上限，部分加工批次等待转运",
	"离线结算按 12 小时上限展示",
	"检测到时间回拨，本次结算 0 小时",
]
const SAVE_STATES := ["载入完成", "旧档迁移完成", "已从有效备份恢复"]
const SAVE_DETAILS := ["已读取最新快照", "版本 01 已迁移至 02", "当前档校验失败，使用上次有效快照"]
const SAVE_NOTES := ["示例存档 · 河岸基地", "旧档版本 01 · 转换后版本 02", "恢复来源 · 上一有效备份"]
const WASTE_AT_REST := Vector2(96, 59)

var _wide := false
var _feedback_tween: Tween

@onready var _tabs: TabContainer = $ArtTabs
@onready var _report: Control = $ArtTabs/ReturnReport
@onready var _save: Control = $ArtTabs/SaveStates
@onready var _modes: Control = $ArtTabs/HudModes
@onready var _feedback: Control = $ArtTabs/InputFeedback
@onready var _aspect: Control = $ArtTabs/ScreenAspect
@onready var _mode_hud = $ArtTabs/HudModes/ModeFrame/PreviewScreen/Hud
@onready var _aspect_hud = $ArtTabs/ScreenAspect/AspectFrame/PreviewScreen/Hud
@onready var _waste: TextureRect = $ArtTabs/InputFeedback/LooseWaste
@onready var _collect: AnimatedSprite2D = $ArtTabs/InputFeedback/CollectFlash
@onready var _unload: AnimatedSprite2D = $ArtTabs/InputFeedback/UnloadBurst


func _ready() -> void:
	for index in RETURN_TIMES.size():
		_report.get_node("ReturnCase%d" % index).pressed.connect(_show_report.bind(index))
	_report.get_node("BackToHub").pressed.connect(_open_hud)
	for index in 3:
		_save.get_node("SaveMode%d" % index).pressed.connect(_show_save.bind(index))
		_modes.get_node("Mode%d" % index).pressed.connect(_show_mode.bind(index))
		_feedback.get_node("Feedback%d" % index).pressed.connect(_play_feedback.bind(index))
	_feedback.get_node("Sound").toggled.connect(_set_feedback_switch.bind("Sound", "声音"))
	_feedback.get_node("Vibe").toggled.connect(_set_feedback_switch.bind("Vibe", "震动"))
	_collect.animation_finished.connect(_collect.hide)
	_unload.animation_finished.connect(_unload.hide)
	_aspect.get_node("StandardAspect").pressed.connect(_show_aspect.bind(false))
	_aspect.get_node("WideAspect").pressed.connect(_show_aspect.bind(true))
	_aspect.get_node("SafeToggle").toggled.connect(_set_safe_border)
	_show_report(1)
	_show_save(0)
	_show_mode(0)
	_show_aspect(false)


func _show_report(index: int) -> void:
	for option in RETURN_TIMES.size():
		_report.get_node("ReturnCase%d" % option).set_pressed_no_signal(option == index)
	var paid := index == 1 or index == 2
	_report.get_node("ReportIcon").texture = RETURN_ICONS[index]
	_report.get_node("Away").text = "时钟变化  回拨" if index == 3 else "离开  " + RETURN_TIMES[index]
	_report.get_node("Settled").text = "结算  12 小时" if paid else "结算  0 小时"
	_report.get_node("OutputValue").text = "+36" if paid else "0"
	_report.get_node("CreditsValue").text = "+84" if paid else "0"
	_report.get_node("ShipmentValue").text = "+12" if paid else "0"
	_report.get_node("Notice").text = RETURN_MESSAGES[index]
	_report.get_node("NoticeBar").color = AMBER if index > 0 else MUTED


func _show_save(index: int) -> void:
	for option in SAVE_STATES.size():
		_save.get_node("SaveMode%d" % option).set_pressed_no_signal(option == index)
	_save.get_node("SaveStateIcon").texture = SAVE_ICONS[index]
	_save.get_node("SaveState").text = SAVE_STATES[index]
	_save.get_node("SaveDetails").text = SAVE_DETAILS[index]
	_save.get_node("MainTitle").text = "迁移前存档" if index == 1 else "当前存档"
	_save.get_node("MainVersion").text = "版本 01" if index == 1 else "版本 02"
	_save.get_node("MainValidity").text = "校验失败" if index == 2 else "已迁移" if index == 1 else "完整"
	_save.get_node("MainValidity").add_theme_color_override("font_color", WARN if index == 2 else MINT)
	_save.get_node("BackupTitle").text = "迁移后存档" if index == 1 else "上一有效备份"
	_save.get_node("BackupValidity").text = "通过校验" if index == 1 else "已恢复" if index == 2 else "可恢复"
	_save.get_node("SaveNote").text = SAVE_NOTES[index]
	_save.get_node("SaveFill").color = AMBER if index == 1 else MINT


func _open_hud() -> void:
	_show_mode(0)
	_tabs.current_tab = 2


func _show_mode(index: int) -> void:
	_mode_hud.set_mode(index)
	for option in 3:
		_modes.get_node("Mode%d" % option).set_pressed_no_signal(option == index)


func _play_feedback(index: int) -> void:
	if _feedback_tween:
		_feedback_tween.kill()
	_collect.stop()
	_unload.stop()
	_collect.hide()
	_unload.hide()
	_waste.position = WASTE_AT_REST
	_waste.show()
	match index:
		0:
			_set_feedback("吸附中", "货舱  7 / 12", MINT)
			_feedback_tween = create_tween().set_trans(Tween.TRANS_SINE)
			_feedback_tween.tween_property(_waste, "position", Vector2(57, 53), 0.42)
			_feedback_tween.tween_callback(_finish_collection)
		1:
			_set_feedback("货舱已满", "货舱  12 / 12", AMBER)
		2:
			_set_feedback("卸载中", "货舱  7 / 12", MINT)
			_feedback_tween = create_tween().set_trans(Tween.TRANS_SINE)
			_feedback_tween.tween_property(_waste, "position", Vector2(151, 62), 0.55)
			_feedback_tween.tween_callback(_finish_unload)


func _finish_collection() -> void:
	_waste.hide()
	_collect.show()
	_collect.play(&"collect")
	_set_feedback("吸附完成", "货舱  8 / 12", MINT)


func _finish_unload() -> void:
	_waste.hide()
	_unload.show()
	_unload.play(&"unload")
	_set_feedback("卸载完成", "货舱  0 / 12", MINT)


func _set_feedback(state: String, cargo: String, tint: Color) -> void:
	_feedback.get_node("FeedbackState").text = state
	_feedback.get_node("FeedbackState").add_theme_color_override("font_color", tint)
	_feedback.get_node("Load").text = cargo


func _set_feedback_switch(enabled: bool, id: String, caption: String) -> void:
	_feedback.get_node(id).text = caption + (" 开" if enabled else " 关")


func _show_aspect(wide: bool) -> void:
	_wide = wide
	var frame: SubViewportContainer = _aspect.get_node("AspectFrame")
	frame.position = Vector2(10, 7) if wide else Vector2(32, 2)
	frame.size = Vector2(300, 135) if wide else Vector2(256, 144)
	_aspect.get_node("Ratio").text = "300 × 135" if wide else "256 × 144"
	_aspect.get_node("WideAspect").set_pressed_no_signal(wide)
	_aspect.get_node("StandardAspect").set_pressed_no_signal(not wide)
	_set_safe_border(_aspect.get_node("SafeToggle").button_pressed)


func _set_safe_border(show_border: bool) -> void:
	_aspect_hud.set_safe_area(22.0 if _wide else 8.0, 7.0, show_border)
