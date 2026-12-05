extends Control

const MODE_LABELS := ["探索 · 河岸", "建设 · 河岸", "管理 · 河岸"]
const MODE_SUMMARIES := ["货舱  7 / 12", "建筑预览", "基地总览"]
const MODE_ICONS := [
	preload("res://assets/ui/mode_explore.png"),
	preload("res://assets/ui/mode_build.png"),
	preload("res://assets/ui/mode_manage.png"),
]
const RESTING_THUMB := Vector2(11, 11)

var _dragging := false
var _collected := false

@onready var _safe: Control = $SafeField
@onready var _summaries: Label = $SafeField/Readout/Summary
@onready var _mode_layers: Array[Control] = [$SafeField/Explore, $SafeField/Build, $SafeField/Manage]
@onready var _joystick: TextureRect = $SafeField/Explore/Joystick
@onready var _thumb: TextureRect = $SafeField/Explore/Joystick/Thumb


func _ready() -> void:
	$Landscape/Basin.set_stage(3)
	_joystick.gui_input.connect(_handle_joystick)
	$SafeField/Explore/Gather.pressed.connect(_show_collection_sample)
	visibility_changed.connect(_reset_thumb)
	set_mode(0)
	set_safe_area(8.0, 7.0, false)


func set_mode(index: int) -> void:
	_reset_thumb()
	for layer in _mode_layers.size():
		_mode_layers[layer].visible = layer == index
	$SafeField/ModeLabel.text = MODE_LABELS[index]
	$SafeField/ModeIcon.texture = MODE_ICONS[index]
	_summaries.text = "货舱  8 / 12" if index == 0 and _collected else MODE_SUMMARIES[index]


func set_safe_area(horizontal: float, vertical: float, show_border: bool) -> void:
	_safe.offset_left = horizontal
	_safe.offset_right = -horizontal
	_safe.offset_top = vertical
	_safe.offset_bottom = -vertical
	$SafeField/InsetGuide.visible = show_border


func _handle_joystick(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
		if _dragging:
			_move_thumb(event.position)
		else:
			_reset_thumb()
		_joystick.accept_event()
	elif event is InputEventMouseMotion and _dragging:
		_move_thumb(event.position)
		_joystick.accept_event()


func _move_thumb(point: Vector2) -> void:
	var direction := (point - _joystick.size * 0.5).limit_length(10.0)
	_thumb.position = RESTING_THUMB + direction.round()


func _reset_thumb() -> void:
	_dragging = false
	_thumb.position = RESTING_THUMB


func _show_collection_sample() -> void:
	_collected = not _collected
	_summaries.text = "货舱  8 / 12" if _collected else "货舱  7 / 12"
