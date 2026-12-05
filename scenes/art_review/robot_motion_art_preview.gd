extends Control

const ART := preload("res://scenes/art_review/robot_motion_art_canvas.gd")
const TITLES := ["沙地底盘", "水面浮航", "近海潜水", "重载抓取"]
const FACING := ["东", "南", "西", "北"]
const ACTIONS := [
	[["沙地行走", "sand_drive"], ["履带展开", "sand_open"], ["履带收回", "sand_close"]],
	[["水面浮航", "float_sail"], ["展开浮筒入水", "float_enter"], ["离水收拢浮筒", "float_exit"]],
	[["水下推进", "dive_swim"], ["下潜", "dive_down"], ["上浮", "dive_up"], ["顺时针转向", "dive_turn"]],
	[["抓取废柜", "grip_cycle"]],
]
const GRIP_POSES := ["抓臂收起", "伸臂", "对准废柜", "夹紧", "抬离地面", "稳住废柜", "缓落", "松爪", "收臂"]
const TURN_POSES := ["起始朝向", "斜向转身", "斜向过渡", "转向就位", "完成转向"]
const ORIGIN := Vector2(8, 54)
const PREVIEW := Rect2(228, 54, 84, 96)
const BG := Color("#293642")
const PANEL := Color("#324853")
const EDGE := Color("#627d80")
const TEXT := Color("#e7dcc1")
const MUTED := Color("#b5c8c4")

var _form := 0
var _direction := 0
var _action := 0
var _time := 0.0
var _frame := 0
var _playing := false
var _form_buttons: Array[Button] = []
var _direction_buttons: Array[Button] = []
var _actions: OptionButton
var _play: Button
var _step: Button


func _ready() -> void:
	for index in TITLES.size():
		var item := _button("Form%d" % index, TITLES[index], Rect2(8 + index * 61, 5, 57, 20))
		item.toggle_mode = true
		item.pressed.connect(_select_form.bind(index))
		_form_buttons.append(item)
	_button("Return", "返回巡览", Rect2(252, 5, 60, 20)).pressed.connect(_return_to_tour)
	for index in FACING.size():
		var item := _button("Direction%d" % index, FACING[index], Rect2(8 + index * 29, 30, 26, 18))
		item.toggle_mode = true
		item.pressed.connect(_select_direction.bind(index))
		_direction_buttons.append(item)
	_actions = OptionButton.new()
	_actions.name = "Action"
	_actions.fit_to_longest_item = false
	_actions.add_theme_font_size_override("font_size", 9)
	_actions.item_selected.connect(_select_action)
	add_child(_actions)
	_actions.position = Vector2(127, 29)
	_actions.size = Vector2(185, 20)
	_play = _button("Play", "播放动作", Rect2(8, 160, 98, 22))
	_play.pressed.connect(_toggle)
	_step = _button("Step", "下一帧", Rect2(111, 160, 98, 22))
	_step.pressed.connect(_next_frame)
	_button("Replay", "重播", Rect2(214, 160, 98, 22)).pressed.connect(_replay)
	_select_direction(0)
	_select_form(0)


func _process(delta: float) -> void:
	if not _playing:
		return
	_time = minf(_time + delta, _frame_count() / _fps())
	_frame = mini(floori(_time * _fps()), _frame_count() - 1)
	if _time >= _frame_count() / _fps():
		_playing = false
	_refresh()


func _select_form(index: int) -> void:
	_form = index
	for option in _form_buttons.size():
		_form_buttons[option].set_pressed_no_signal(option == index)
	_actions.clear()
	for entry: Array in ACTIONS[index]:
		_actions.add_item(entry[0])
	_select_action(0)


func _select_action(index: int) -> void:
	_action = index
	_actions.select(index)
	_time = 0.0
	_frame = 0
	_playing = false
	_refresh()


func _select_direction(index: int) -> void:
	_direction = index
	for option in _direction_buttons.size():
		_direction_buttons[option].set_pressed_no_signal(option == index)
	queue_redraw()


func _toggle() -> void:
	if not _playing and _frame == _frame_count() - 1:
		_replay()
		return
	_playing = not _playing
	_refresh()


func _next_frame() -> void:
	_playing = false
	_frame = mini(_frame + 1, _frame_count() - 1)
	_time = _frame / _fps()
	_refresh()


func _replay() -> void:
	_frame = 0
	_time = 0.0
	_playing = true
	_refresh()


func _refresh() -> void:
	_step.disabled = _frame >= _frame_count() - 1
	if _playing:
		_play.text = "暂停"
	elif _frame == 0 or _step.disabled:
		_play.text = "播放动作"
	else:
		_play.text = "继续播放"
	queue_redraw()


func _clip() -> String:
	return ACTIONS[_form][_action][1]


func _animation() -> StringName:
	return ART.animation(_clip(), _direction)


func _fps() -> float:
	return ART.MOTIONS.get_animation_speed(_animation())


func _frame_count() -> int:
	return ART.MOTIONS.get_frame_count(_animation())


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BG)
	draw_rect(Rect2(ORIGIN - Vector2.ONE, ART.SIZE + Vector2(2, 2)), EDGE)
	var progress := clampf(_time * _fps() / (_frame_count() - 1), 0.0, 1.0)
	ART.paint(self, ORIGIN, _form, _clip(), _direction, _frame, progress, _time)
	_draw_native_preview()


func _draw_native_preview() -> void:
	draw_rect(PREVIEW, PANEL)
	draw_rect(PREVIEW, EDGE, false)
	var angle: String = "朝%s" % FACING[_direction]
	if _clip() == "dive_turn":
		angle = "%s转%s" % [FACING[_direction], FACING[(_direction + 1) % FACING.size()]]
	_centered_text(angle + " · 1×", PREVIEW.position.y + 15, MUTED)
	var tex := ART.frame_art(_clip(), _direction, _frame)
	var center := PREVIEW.position + Vector2(PREVIEW.size.x * 0.5, 46)
	draw_texture(tex, (center - tex.get_size() * 0.5).round())
	var caption := "%d / %d 帧" % [_frame + 1, _frame_count()]
	if _clip() == "grip_cycle":
		var pose := floori(float(_frame) / ART.GRIP_POSE_SPACING)
		caption = GRIP_POSES[pose] + " · " + str(_frame + 1)
	elif _clip() == "dive_turn":
		caption = TURN_POSES[_frame] + " · " + str(_frame + 1)
	_centered_text(caption, PREVIEW.end.y - 10, TEXT)


func _centered_text(message: String, y: float, tint: Color) -> void:
	draw_string(get_theme_default_font(), Vector2(PREVIEW.position.x, y), message,
			HORIZONTAL_ALIGNMENT_CENTER, PREVIEW.size.x, 9, tint)


func _button(id: String, title: String, bounds: Rect2) -> Button:
	var item := Button.new()
	item.name = id
	item.text = title
	item.add_theme_font_size_override("font_size", 9)
	add_child(item)
	item.position = bounds.position
	item.size = bounds.size
	return item


func _return_to_tour() -> void:
	get_tree().change_scene_to_file("res://scenes/art_review/phase_four_art_review.tscn")
