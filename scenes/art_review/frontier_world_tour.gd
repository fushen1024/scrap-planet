extends ColorRect

const CHUNK_SEAM_VIEW := Vector2(512, 312)

var _dragging := false
var _last_mouse_position := Vector2.ZERO
var _tour_location := ""

@onready var _panorama: SubViewportContainer = $Panorama
@onready var _camera: Camera2D = $Panorama/Artwork/ArtCamera
@onready var _location: Label = $LocationBadge/Location
@onready var _playback: Button = $PlaybackButton
@onready var _pan_hint: Label = $PanHint
@onready var _preview: AnimationPlayer = $PreviewAnimation
@onready var _surface_preview = $Panorama/Artwork/SurfacePreview
@onready var _terrain_robot: Sprite2D = $Panorama/Artwork/SurfacePreview/TerrainRobot
@onready var _weather_button: Button = $WeatherButton
@onready var _form_badge: Label = $FormBadge


func _ready() -> void:
	_playback.pressed.connect(_toggle_playback)
	$SeamButton.pressed.connect(_show_chunk_seam)
	$RobotMotionButton.pressed.connect(_open_robot_motion)
	_panorama.gui_input.connect(_handle_pan_input)
	_weather_button.toggled.connect(_show_weather)
	_surface_preview.form_changed.connect(_show_form)
	get_window().focus_exited.connect(_stop_drag)
	visibility_changed.connect(_stop_drag)


func _process(_delta: float) -> void:
	var robot_center := _terrain_robot.get_global_transform_with_canvas().origin
	_form_badge.visible = _camera.get_viewport_rect().has_point(robot_center)


func _open_robot_motion() -> void:
	get_tree().change_scene_to_file("res://scenes/art_review/robot_motion_art_review.tscn")


func _toggle_playback() -> void:
	if _preview.is_playing():
		_pause_tour()
		return
	_preview.play(&"preview")
	_location.text = _tour_location
	_preview.advance(0.0)
	_playback.text = "暂停镜头"
	_pan_hint.hide()
	_stop_drag()


func _pause_tour() -> void:
	if _preview.is_playing():
		_tour_location = _location.text
		_preview.pause()
	_playback.text = "继续播放"
	_pan_hint.show()
	_stop_drag()


func _show_chunk_seam() -> void:
	_pause_tour()
	_camera.position = CHUNK_SEAM_VIEW
	_location.text = "区块交界"


func _show_weather(raining: bool) -> void:
	_surface_preview.set_raining(raining)
	_weather_button.text = "天气 雨" if raining else "天气 晴"


func _show_form(form_name: String) -> void:
	_form_badge.text = "机器人 · " + form_name


func _handle_pan_input(event: InputEvent) -> void:
	if _preview.is_playing():
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_dragging = true
			_last_mouse_position = event.position
			_panorama.mouse_default_cursor_shape = Control.CURSOR_MOVE
		else:
			_stop_drag()
		_panorama.accept_event()
	elif event is InputEventMouseMotion and _dragging:
		var offset: Vector2 = (_last_mouse_position - event.position) / _camera.zoom
		_last_mouse_position = event.position
		var half_view := _camera.get_viewport_rect().size / (2.0 * _camera.zoom)
		var minimum := Vector2(_camera.limit_left, _camera.limit_top) + half_view
		var maximum := Vector2(_camera.limit_right, _camera.limit_bottom) - half_view
		_camera.position = (_camera.position + offset).clamp(minimum, maximum)
		_location.text = "手动查看"
		_panorama.accept_event()


func _stop_drag() -> void:
	_dragging = false
	_panorama.mouse_default_cursor_shape = Control.CURSOR_ARROW if _preview.is_playing() else Control.CURSOR_DRAG
