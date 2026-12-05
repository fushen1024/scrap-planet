extends Control

const ART := preload("res://scenes/art_review/waterway_art_canvas.gd")
const DEEP_SEA_REVIEW := preload("res://scenes/art_review/deep_sea_art_review.tscn")
const CORAL_REVIEW := preload("res://scenes/art_review/coral_reef_art_review.tscn")
const ORIGIN := Vector2(8, 32)
const REGIONS := ["湖岸", "河口", "近海"]
const STAGES := [
	["稀疏藻床", "成熟藻床", "采收后"],
	["浑浊河口", "沉积浅滩", "水道复通"],
	["清理前", "浅滩回清", "海藻床"],
]
const LEGENDS := [
	[["湿润岸线", "#a69570"], ["湖岸浅滩", "#679d8b"], ["湖心深水", "#42778a"]],
	[["潮湿泥沙", "#9b8a68"], ["河口沉积", "#b3ac80"], ["外海水道", "#3b8097"]],
	[["潮间浅滩", "#84b7a3"], ["近岸海水", "#56a5ae"], ["外海深水", "#388090"]],
]
const BELOW_LEGEND := [["潮间浅滩", "#85a5a0"], ["沙底与沉积", "#477c85"], ["礁石", "#56828c"]]
const BG := Color("#293642")
const TEXT := Color("#c4d1c8")
const EDGE := Color("#627d80")
const FRAME_INTERVAL := 1.0 / 24.0

var _art := ART.new()
var _region := 0
var _stage := 0
var _time := 0.0
var _elapsed := 0.0
var _playing := true
var _underwater := false
var _region_buttons: Array[Button] = []
var _stage_buttons: Array[Button] = []
var _water_view: Button
var _motion: Button
var _deep_sea_entry: Button
var _coral_entry: Button
var _visible_controls: Array[Control] = []


func _ready() -> void:
	for index in REGIONS.size():
		var mode := _add_button("Mode%d" % index, REGIONS[index], Rect2(8 + index * 77, 5, 72, 20))
		mode.toggle_mode = true
		mode.pressed.connect(_select_region.bind(index))
		_region_buttons.append(mode)
	_add_button("Return", "返回图鉴", Rect2(239, 5, 73, 20)).pressed.connect(_return_to_field)
	for index in 3:
		var stage := _add_button("Stage%d" % index, "", Rect2(8 + index * 62, 149, 58, 21))
		stage.toggle_mode = true
		stage.pressed.connect(_select_stage.bind(index))
		_stage_buttons.append(stage)
	_water_view = _add_button("WaterView", "看水下", Rect2(194, 149, 55, 21))
	_water_view.pressed.connect(_toggle_view)
	_motion = _add_button("Motion", "暂停水流", Rect2(253, 149, 59, 21))
	_motion.pressed.connect(_toggle_motion)
	_deep_sea_entry = _add_button("DeepSeaSite", "深海处理设施", Rect2(230, 37, 76, 19))
	_deep_sea_entry.pressed.connect(_open_showcase.bind(DEEP_SEA_REVIEW, "Play", _deep_sea_entry))
	_coral_entry = _add_button("CoralReef", "珊瑚群", Rect2(161, 37, 65, 19))
	_coral_entry.pressed.connect(_open_showcase.bind(CORAL_REVIEW, "Density0", _coral_entry))
	_select_region(0)


func _process(delta: float) -> void:
	if not _playing:
		return
	_elapsed += delta
	if _elapsed >= FRAME_INTERVAL:
		_time += _elapsed
		_elapsed = 0.0
		queue_redraw()


func _select_region(index: int) -> void:
	_region = index
	_underwater = false
	for option in _region_buttons.size():
		_region_buttons[option].set_pressed_no_signal(option == index)
	_select_stage(0)


func select_coast() -> void:
	_select_region(2)


func _select_stage(index: int) -> void:
	_stage = index
	for option in _stage_buttons.size():
		_stage_buttons[option].text = STAGES[_region][option]
		_stage_buttons[option].set_pressed_no_signal(option == index)
	_water_view.visible = _region == 2
	_water_view.text = "看水面" if _underwater else "看水下"
	_deep_sea_entry.visible = _region == 2
	_coral_entry.visible = _region == 2
	queue_redraw()


func _toggle_view() -> void:
	_underwater = not _underwater
	_select_stage(_stage)


func _toggle_motion() -> void:
	_playing = not _playing
	_motion.text = "暂停水流" if _playing else "继续水流"


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BG)
	draw_rect(Rect2(ORIGIN - Vector2.ONE, Vector2(ART.SIZE) + Vector2(2, 2)), EDGE)
	_art.paint(self, ORIGIN, _region, _stage, _underwater, _time)
	var legend: Array = BELOW_LEGEND if _underwater else LEGENDS[_region]
	for index in legend.size():
		var at := Vector2(10 + index * 100, 178)
		draw_rect(Rect2(at, Vector2(6, 6)), Color(legend[index][1]))
		draw_string(get_theme_default_font(), at + Vector2(11, 7), legend[index][0],
				HORIZONTAL_ALIGNMENT_LEFT, -1, 9, TEXT)


func _add_button(button_name: String, title: String, bounds: Rect2) -> Button:
	var button := Button.new()
	button.name = button_name
	button.text = title
	button.add_theme_font_size_override("font_size", 9)
	add_child(button)
	button.position = bounds.position
	button.size = bounds.size
	return button


func _return_to_field() -> void:
	get_tree().change_scene_to_file("res://scenes/art_review/field_art_review.tscn")


func _open_showcase(scene: PackedScene, initial_button: String, entry: Button) -> void:
	for control: Control in get_children():
		if control.visible:
			_visible_controls.append(control)
			control.hide()
	set_process(false)
	var review := scene.instantiate()
	add_child(review)
	review.get_node(initial_button).grab_focus()
	review.exit_requested.connect(_close_showcase.bind(review, entry))


func _close_showcase(review: Control, entry: Button) -> void:
	review.queue_free()
	for control in _visible_controls:
		control.show()
	_visible_controls.clear()
	set_process(true)
	entry.grab_focus()
