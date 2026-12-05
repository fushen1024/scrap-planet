extends Control

signal exit_requested

const ART := preload("res://scenes/art_review/deep_sea_art_canvas.gd")
const STAGES: Array[String] = ["待机", "水下收料", "管道转运", "岸上出料", "出料停稳"]
const ORIGIN := Vector2(8, 28)
const EDGE := Color("#587079")
const LIGHT := Color("#eee6cd")
const MUTED := Color("#b8c9c9")

var _time := 0.0
var _stage := 0
var _playing := false
var _play: Button
var _next: Button
var _stages: Array[Button] = []


func _ready() -> void:
	_add_button("Return", "返回水域", Rect2(238, 4, 74, 20)).pressed.connect(_return_to_waterway)
	for index in STAGES.size():
		var button := _add_button("Stage%d" % index, STAGES[index], Rect2(8 + index * 61, 145, 60, 19))
		button.toggle_mode = true
		button.pressed.connect(_select_stage.bind(index))
		_stages.append(button)
	_play = _add_button("Play", "播放整段", Rect2(8, 169, 98, 19))
	_play.pressed.connect(_toggle)
	_next = _add_button("Next", "下一段", Rect2(111, 169, 98, 19))
	_next.pressed.connect(func() -> void: _select_stage(mini(_stage + 1, STAGES.size() - 1)))
	_add_button("Replay", "重播", Rect2(214, 169, 98, 19)).pressed.connect(_replay)
	_select_stage(0)


func _select_stage(index: int) -> void:
	_time = ART.INSPECTIONS[index]
	_playing = false
	_stage = index
	_refresh()


func _toggle() -> void:
	if _time >= ART.INSPECTIONS.back():
		_replay()
		return
	_playing = not _playing
	_refresh()


func _replay() -> void:
	_time = 0.0
	_stage = 0
	_playing = true
	_refresh()


func _process(delta: float) -> void:
	var last_stage := _stage
	var end: float = ART.INSPECTIONS.back()
	_time = minf(_time + delta, end)
	_stage = ART.stage_at(_time)
	_playing = _time < end
	if _stage != last_stage or not _playing:
		_refresh()
	else:
		queue_redraw()


func _refresh() -> void:
	set_process(_playing)
	for index in _stages.size():
		_stages[index].set_pressed_no_signal(index == _stage)
	_next.disabled = _stage == STAGES.size() - 1
	_play.text = "播放整段"
	if _playing:
		_play.text = "暂停"
	elif _time > 0.0 and _time < ART.INSPECTIONS.back():
		_play.text = "继续播放"
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("#293642"))
	draw_string(get_theme_default_font(), Vector2(8, 18), "深海废品处理设施", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, LIGHT)
	draw_rect(Rect2(ORIGIN - Vector2.ONE, ART.SIZE + Vector2(2, 2)), EDGE)
	ART.paint(self, ORIGIN, _time)
	_caption(Vector2(15, 34), "水下收料口")
	_caption(Vector2(190, 34), "岸上出料平台")


func _caption(at: Vector2, text: String) -> void:
	draw_rect(Rect2(at, Vector2(69, 15)), Color("#263f4c", 0.91))
	draw_string(get_theme_default_font(), at + Vector2(4, 11), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, MUTED)


func _add_button(id: String, caption: String, bounds: Rect2) -> Button:
	var button := Button.new()
	button.name = id
	button.text = caption
	button.add_theme_font_size_override("font_size", 9)
	add_child(button)
	button.position = bounds.position
	button.size = bounds.size
	return button


func _return_to_waterway() -> void:
	if exit_requested.has_connections():
		exit_requested.emit()
		return
	var waterway := (load("res://scenes/art_review/waterway_art_review.tscn") as PackedScene).instantiate()
	waterway.ready.connect(waterway.select_coast, CONNECT_ONE_SHOT)
	get_tree().change_scene_to_node(waterway)
