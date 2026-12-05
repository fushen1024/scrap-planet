extends Control

const ART := preload("res://scenes/art_review/land_recovery_art_canvas.gd")
const ORIGIN := Vector2(8, 32)
const REGIONS := ["草原", "林地", "荒漠", "工业废墟"]
const STAGES := [
	["荒置", "定植", "草地成片", "采后短茎", "返青"],
	["荒置", "幼苗定植", "林带成形"],
	["荒置", "耐旱定植", "旱生斑块", "采后空荚"],
	["荒置硬地", "改良土壤", "绿带成形"],
]
const FEATURES := [
	["旧车辙", "定植带", "纤维草"],
	["倒塌木棚", "林下幼树", "针阔混合林带"],
	["废旧维修点", "开放沙地", "油荚灌木"],
	["破损硬地", "改良地块", "保留作业面"],
]
const BG := Color("#293642")
const TEXT := Color("#c4d1c8")
const EDGE := Color("#627d80")
const FRAME_INTERVAL := 1.0 / 24.0

var _region := 0
var _stage := 0
var _time := 0.0
var _elapsed := 0.0
var _playing := true
var _regions: Array[Button] = []
var _stages: Array[Button] = []
var _motion: Button


func _ready() -> void:
	for index in REGIONS.size():
		var mode := _button("Mode%d" % index, REGIONS[index], Rect2(8 + index * 61, 5, 57, 20))
		mode.toggle_mode = true
		mode.pressed.connect(_select_region.bind(index))
		_regions.append(mode)
	_button("Return", "返回图鉴", Rect2(252, 5, 60, 20)).pressed.connect(_return_to_field)
	for index in 5:
		var button := _button("Stage%d" % index, "", Rect2(8 + index * 51, 149, 47, 21))
		button.toggle_mode = true
		button.pressed.connect(_select_stage.bind(index))
		_stages.append(button)
	_motion = _button("Motion", "暂停动态", Rect2(263, 149, 49, 21))
	_motion.pressed.connect(_toggle_motion)
	_select_region(0)


func _process(delta: float) -> void:
	if not _playing or not _motion.visible:
		return
	_elapsed += delta
	if _elapsed >= FRAME_INTERVAL:
		_time += _elapsed
		_elapsed = 0.0
		queue_redraw()


func _select_region(index: int) -> void:
	_region = index
	for option in _regions.size():
		_regions[option].set_pressed_no_signal(option == index)
	_select_stage(0)


func _select_stage(index: int) -> void:
	_stage = index
	var labels: Array = STAGES[_region]
	for option in _stages.size():
		var button := _stages[option]
		button.visible = option < labels.size()
		if button.visible:
			button.text = labels[option]
			button.set_pressed_no_signal(option == index)
	_motion.visible = _region == 2 or (_region != 1 and _stage > 0)
	queue_redraw()


func _toggle_motion() -> void:
	_playing = not _playing
	_motion.text = "暂停动态" if _playing else "继续动态"


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BG)
	draw_rect(Rect2(ORIGIN - Vector2.ONE, ART.SIZE + Vector2(2, 2)), EDGE)
	ART.paint(self, ORIGIN, _region, _stage, _time)
	var detail: Array = FEATURES[_region]
	for index in detail.size():
		var at := Vector2(10 + index * 102, 178)
		draw_rect(Rect2(at, Vector2(3, 3)), EDGE)
		draw_string(get_theme_default_font(), at + Vector2(9, 7), detail[index],
				HORIZONTAL_ALIGNMENT_LEFT, -1, 9, TEXT)


func _button(id: String, title: String, bounds: Rect2) -> Button:
	var button := Button.new()
	button.name = id
	button.text = title
	button.add_theme_font_size_override("font_size", 9)
	add_child(button)
	button.position = bounds.position
	button.size = bounds.size
	return button


func _return_to_field() -> void:
	get_tree().change_scene_to_file("res://scenes/art_review/field_art_review.tscn")
