extends Control

signal exit_requested

const ART := preload("res://scenes/art_review/life_cycle_art_canvas.gd")
const MODES := ["河岸鱼群", "草地蝶群"]
const STEPS := [
	["浅滩卵点", "稚鱼初游", "跟上成鱼", "随群转向", "稳定随行"],
	["沿叶爬行", "枝下倒挂", "形成蛹壳", "裂壳羽化", "出蛹悬挂", "缓慢展翅", "振翅离枝"],
]
const ORIGIN := Vector2(8, 38)
const BG := Color("#293642")
const PANEL := Color("#324853")
const EDGE := Color("#647e81")
const MUTED := Color("#b5c8c4")
const MINT := Color("#a0dbc4")

var _mode := 0
var _stage := 0
var _time := 0.0
var _playing := false
var _modes: Array[Button] = []
var _play: Button
var _step: Button


func _ready() -> void:
	for index in MODES.size():
		var button := _button("Mode%d" % index, MODES[index], Rect2(8 + index * 106, 5, 100, 21))
		button.toggle_mode = true
		button.pressed.connect(select_mode.bind(index))
		_modes.append(button)
	_button("Return", "返回物种页", Rect2(227, 5, 85, 21)).pressed.connect(_return_to_habitat)
	_play = _button("Play", "播放动作", Rect2(8, 158, 98, 23))
	_play.pressed.connect(_toggle)
	_step = _button("Step", "下一段", Rect2(111, 158, 98, 23))
	_step.pressed.connect(_next)
	_button("Replay", "重播", Rect2(214, 158, 98, 23)).pressed.connect(_restart)
	select_mode(0)


func select_mode(index: int) -> void:
	_mode = index
	_time = 0.0
	_stage = 0
	_playing = false
	for choice in _modes.size():
		_modes[choice].set_pressed_no_signal(index == choice)
	_refresh()


func _process(delta: float) -> void:
	if not _playing:
		return
	var previous := _stage
	var ending := ART.end(_mode)
	_time = minf(_time + delta, ending)
	_stage = ART.stage_at(_mode, _time)
	_playing = _time < ending
	if previous != _stage or not _playing:
		_refresh()
	else:
		queue_redraw()


func _toggle() -> void:
	if not _playing and _time >= ART.end(_mode):
		_restart()
		return
	_playing = not _playing
	_refresh()


func _next() -> void:
	_playing = false
	var checkpoints := ART.inspections(_mode)
	_stage = mini(_stage + 1, checkpoints.size() - 1)
	_time = checkpoints[_stage]
	_refresh()


func _restart() -> void:
	_time = 0.0
	_stage = 0
	_playing = true
	_refresh()


func _refresh() -> void:
	_step.disabled = _stage >= ART.inspections(_mode).size() - 1
	if _playing:
		_play.text = "暂停"
	elif _time > 0.0 and _time < ART.end(_mode):
		_play.text = "继续播放"
	else:
		_play.text = "播放动作"
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BG)
	draw_rect(Rect2(ORIGIN - Vector2.ONE, ART.SIZE + Vector2(2, 2)), EDGE)
	ART.paint(self, ORIGIN, _mode, _time)
	var card := Rect2(227, 37, 85, 106)
	draw_rect(card, PANEL)
	draw_rect(card, EDGE, false)
	var stages: Array = STEPS[_mode]
	for index in stages.size():
		var y := 41 + index * 13
		var active := index == _stage
		var tone := MINT if active else MUTED
		if active:
			draw_rect(Rect2(229, y, 81, 13), Color("#40616a"))
		draw_rect(Rect2(234, y + 5, 3, 3), tone)
		draw_string(get_theme_default_font(), Vector2(244, y + 10), stages[index],
				HORIZONTAL_ALIGNMENT_LEFT, -1, 9, tone)
	draw_rect(Rect2(233, 136, 73, 2), EDGE)
	draw_rect(Rect2(233, 136, roundf(73 * _time / ART.end(_mode)), 2), MINT)


func _button(id: String, label: String, bounds: Rect2) -> Button:
	var item := Button.new()
	item.name = id
	item.text = label
	item.add_theme_font_size_override("font_size", 9)
	add_child(item)
	item.position = bounds.position
	item.size = bounds.size
	return item


func _return_to_habitat() -> void:
	if exit_requested.has_connections():
		exit_requested.emit()
	else:
		var gallery := (load("res://scenes/art_review/phase_six_art_review.tscn") as PackedScene).instantiate()
		var tabs: TabContainer = gallery.get_node("ArtTabs")
		tabs.current_tab = tabs.get_tab_idx_from_control(tabs.get_node("Habitat"))
		get_tree().change_scene_to_node(gallery)
