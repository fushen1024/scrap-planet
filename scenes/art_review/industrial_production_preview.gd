extends Node2D

const WORK_TIMES := [1.10, 1.25, 2.70]
const BAYS := [Vector2(51, 69), Vector2(159, 69), Vector2(259, 69)]
const IDLE := Color("#b5c4c6")
const AMBER := Color("#edb467")
const MINT := Color("#93dac3")
const PLATE_IDLE := Color("#334956")
const PLATE_ACTIVE := Color("#594e44")

var _timeline: Tween
var _working_station := -1
var _effect_time := 0.0
var _statuses: Array[Label] = []
var _nameplates: Array[ColorRect] = []
var _outputs: Array[TextureRect] = []
var _arrows: Array[Label] = []

@onready var _page := get_parent() as Control
@onready var _button: Button = $"../DemoProduction"
@onready var _token: Sprite2D = $Token


func _ready() -> void:
	for index in WORK_TIMES.size():
		_statuses.append(_page.get_node("Stage%d" % index) as Label)
		_nameplates.append(_page.get_node("NamePlate%d" % index) as ColorRect)
		_outputs.append(_page.get_node("Output%d" % index) as TextureRect)
	_arrows.append(_page.get_node("Arrow0") as Label)
	_arrows.append(_page.get_node("Arrow1") as Label)
	_button.pressed.connect(_play_demo)
	visibility_changed.connect(_sync_visibility)
	set_process(false)


func _process(delta: float) -> void:
	_effect_time += delta
	queue_redraw()


func _draw() -> void:
	match _working_station:
		0:
			var flicker := floori(_effect_time * 9.0) % 3
			draw_rect(Rect2(45, 71, 12, 3), Color("#d27a48"))
			draw_rect(Rect2(47, 71 - flicker, 8, 2), Color("#f7d18a"))
			draw_rect(Rect2(57, 67 - flicker * 2, 2, 1), AMBER)
			draw_rect(Rect2(64, 43 - flicker, 2, 2), Color("#e6cda5"))
		1:
			var stroke := roundf(absf(sin(_effect_time * 9.0)) * 4.0)
			draw_rect(Rect2(156, 65, 6, 7), Color("#344653"))
			draw_rect(Rect2(157, 65, 4, 4 + stroke), Color("#a4b2ab"))
			draw_rect(Rect2(156, 67 + stroke, 6, 2), Color("#dfd9b8"))
			if stroke >= 3.0:
				draw_rect(Rect2(165, 71, 2, 2), AMBER)
		2:
			_draw_fabricator()
	if is_instance_valid(_token) and _token.visible:
		var corner := _token.position.round() - Vector2(8, 8)
		draw_rect(Rect2(corner, Vector2(16, 16)), Color("#293642dd"))
		draw_rect(Rect2(corner, Vector2(16, 1)), MINT)


func _draw_fabricator() -> void:
	var release_time := _effect_time - WORK_TIMES[2]
	var open_amount := smoothstep(0.0, 0.80, _effect_time)
	open_amount *= 1.0 - smoothstep(0.54, 0.91, release_time)
	draw_rect(Rect2(249, 61, 23, 17), Color("#26343d"))
	draw_rect(Rect2(250, 75, 21, 3), Color("#556e7d"))
	draw_rect(Rect2(250, 62, 20, 2), Color("#82979b"))
	var assembly := clampf((_effect_time - 0.50) / 1.82, 0.0, 1.0)
	var carriage := 253.0 + roundf(sin(PI * assembly) * 12.0)
	var stroke := roundf(sin(PI * assembly) * 3.0 + absf(sin(TAU * assembly)) * 4.0)
	draw_rect(Rect2(carriage - 3, 63, 8, 3), AMBER)
	draw_rect(Rect2(carriage - 1, 65, 4, 2 + stroke), Color("#a4b2ab"))
	draw_rect(Rect2(carriage - 3, 67 + stroke, 8, 2), AMBER)
	draw_rect(Rect2(carriage - 3, 69 + stroke, 2, 2), Color("#dfd9b8"))
	draw_rect(Rect2(carriage + 3, 69 + stroke, 2, 2), Color("#dfd9b8"))
	if stroke >= 6.0 and int(_effect_time * 15.0) % 3 == 0:
		draw_rect(Rect2(carriage + 6, 71, 2, 1), AMBER)
		draw_rect(Rect2(carriage - 5, 72, 1, 2), MINT)
	var door_height := roundi(16.0 * (1.0 - open_amount))
	if door_height > 0:
		draw_rect(Rect2(249, 61, 23, door_height), Color("#556e7d"))
		for row in range(1, door_height, 4):
			draw_rect(Rect2(250, 61 + row, 21, 1), Color("#82979b"))
		draw_rect(Rect2(249, 60 + door_height, 23, 1), AMBER)
	draw_rect(Rect2(281, 71, 5, 3), AMBER if release_time < 0.0 else MINT)
	if open_amount > 0.68:
		_draw_discharge_belt(0.0 if release_time < 0.0 else release_time)


func _draw_discharge_belt(elapsed: float) -> void:
	draw_colored_polygon(
		PackedVector2Array([Vector2(251, 75), Vector2(269, 75), Vector2(272, 85), Vector2(248, 85)]),
		Color("#344653")
	)
	draw_line(Vector2(251, 76), Vector2(249, 84), Color("#a4b2ab"))
	draw_line(Vector2(269, 76), Vector2(271, 84), Color("#a4b2ab"))
	var advance := floori(elapsed * 10.0) % 3
	for row in range(77 + advance, 85, 3):
		draw_rect(Rect2(252, row, 16, 1), Color("#82979b"))


func _play_demo() -> void:
	_button.disabled = true
	_button.text = "演示中"
	for index in _statuses.size():
		_set_state(index, "待机", IDLE)
		_outputs[index].modulate.a = 0.45
	_token.hide()
	set_process(true)
	_timeline = create_tween()
	for index in WORK_TIMES.size():
		var slot := _outputs[index].get_rect().get_center()
		_timeline.tween_callback(_start_machine.bind(index))
		_timeline.tween_interval(WORK_TIMES[index])
		_timeline.tween_callback(_discharge.bind(index))
		if index == BAYS.size() - 1:
			_timeline.tween_property(_token, "position", Vector2(BAYS[index].x, 84), 0.32)
			_timeline.tween_property(_token, "position", slot, 0.32).set_trans(Tween.TRANS_SINE)
		else:
			_timeline.tween_property(_token, "position", slot, 0.40).set_trans(Tween.TRANS_SINE)
		_timeline.tween_interval(0.28)
		if index < BAYS.size() - 1:
			var gap_x := _arrows[index].get_rect().get_center().x
			_timeline.tween_callback(_start_transfer.bind(index))
			_timeline.tween_property(_token, "position", Vector2(gap_x, 85), 0.27)
			_timeline.tween_property(_token, "position", Vector2(gap_x, 59), 0.35)
			_timeline.tween_property(_token, "position", BAYS[index + 1], 0.38)
		_timeline.tween_callback(_finish_machine.bind(index))
	_timeline.tween_callback(_finish_demo)


func _start_machine(index: int) -> void:
	_working_station = index
	_effect_time = 0.0
	_set_state(index, "运行", AMBER, PLATE_ACTIVE)


func _discharge(index: int) -> void:
	if index < BAYS.size() - 1:
		_working_station = -1
	_set_state(index, "出料", MINT, PLATE_ACTIVE)
	_token.texture = _outputs[index].texture
	_token.position = BAYS[index]
	_token.show()


func _start_transfer(index: int) -> void:
	_set_state(index, "转运", MINT, PLATE_ACTIVE)
	_outputs[index].modulate.a = 1.0
	_arrows[index].add_theme_color_override("font_color", MINT)


func _finish_machine(index: int) -> void:
	_working_station = -1
	_token.hide()
	_set_state(index, "完成", MINT)
	_outputs[index].modulate.a = 1.0
	if index < _arrows.size():
		_arrows[index].add_theme_color_override("font_color", AMBER)


func _finish_demo() -> void:
	_button.disabled = false
	_button.text = "再演示一次"
	set_process(false)
	queue_redraw()


func _set_state(index: int, caption: String, color: Color, plate := PLATE_IDLE) -> void:
	_statuses[index].text = caption
	_statuses[index].add_theme_color_override("font_color", color)
	_nameplates[index].color = plate


func _sync_visibility() -> void:
	if not _timeline or not _timeline.is_valid():
		return
	if is_visible_in_tree():
		_timeline.play()
		set_process(true)
	else:
		_timeline.pause()
		set_process(false)
