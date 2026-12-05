extends Control

signal exit_requested

const BED := preload("res://assets/flora/coral/reef_bed.png")
const FISH := preload("res://assets/wildlife/reef_fish.png")
const CORALS: Array[Texture2D] = [
	preload("res://assets/flora/coral/antler.png"),
	preload("res://assets/flora/coral/fan.png"),
	preload("res://assets/flora/coral/table.png"),
	preload("res://assets/flora/coral/finger.png"),
	preload("res://assets/flora/coral/mound.png"),
	preload("res://assets/flora/coral/lamella.png"),
]
const CORAL_NAMES: Array[String] = ["鹿角形", "扇形", "桌形", "指形", "团块形", "层片形"]
const DENSITIES: Array[String] = ["稀疏礁带", "混生礁带", "成片礁群"]
const ORIGIN := Vector2(8, 32)
const EDGE := Color("#587079")
const MUTED := Color("#b8c9c9")
const CELL := Vector2(24, 24)

# Position, silhouette and first visible density, in back-to-front order.
const COLONIES: Array[Vector4i] = [
	Vector4i(208, 25, 4, 1), Vector4i(255, 28, 0, 0), Vector4i(282, 32, 1, 2),
	Vector4i(230, 35, 5, 2), Vector4i(272, 41, 3, 1), Vector4i(195, 42, 2, 2),
	Vector4i(245, 47, 2, 1), Vector4i(223, 49, 1, 0), Vector4i(285, 52, 4, 2),
	Vector4i(91, 56, 5, 2), Vector4i(262, 56, 0, 2), Vector4i(64, 62, 4, 1),
	Vector4i(108, 65, 0, 0), Vector4i(41, 66, 1, 2), Vector4i(230, 66, 4, 1),
	Vector4i(286, 68, 3, 2), Vector4i(81, 70, 3, 2), Vector4i(20, 72, 2, 1),
	Vector4i(123, 74, 4, 2), Vector4i(260, 75, 5, 0), Vector4i(48, 78, 3, 0),
	Vector4i(279, 80, 0, 1), Vector4i(28, 81, 5, 2), Vector4i(96, 84, 2, 1),
	Vector4i(245, 86, 2, 2), Vector4i(68, 89, 1, 0), Vector4i(286, 93, 4, 1),
	Vector4i(112, 95, 5, 1), Vector4i(16, 96, 0, 2), Vector4i(140, 96, 4, 0),
	Vector4i(266, 99, 3, 2), Vector4i(44, 100, 2, 2), Vector4i(88, 103, 0, 2),
	Vector4i(241, 104, 1, 2), Vector4i(285, 105, 5, 2), Vector4i(126, 107, 3, 2),
]

var _density := 0
var _time := 0.0
var _density_buttons: Array[Button] = []
var _motion: Button


func _ready() -> void:
	for index in DENSITIES.size():
		var button := _add_button("Density%d" % index, DENSITIES[index], Rect2(8 + index * 60, 5, 57, 21))
		button.toggle_mode = true
		button.pressed.connect(select_density.bind(index))
		_density_buttons.append(button)
	_motion = _add_button("Motion", "暂停水流", Rect2(189, 5, 57, 21))
	_motion.pressed.connect(_toggle_motion)
	_add_button("Return", "返回水域", Rect2(249, 5, 63, 21)).pressed.connect(_return_to_waterway)
	select_density(0)


func select_density(index: int) -> void:
	_density = index
	for option in _density_buttons.size():
		_density_buttons[option].set_pressed_no_signal(option == index)
	queue_redraw()


func _toggle_motion() -> void:
	set_process(not is_processing())
	_motion.text = "暂停水流" if is_processing() else "继续水流"


func _process(delta: float) -> void:
	_time += delta
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("#293642"))
	draw_rect(Rect2(ORIGIN - Vector2.ONE, BED.get_size() + Vector2(2, 2)), EDGE)
	draw_texture(BED, ORIGIN)
	_draw_current()
	for colony in COLONIES:
		if colony.w <= _density:
			_draw_colony(colony)
	_draw_fish()
	_draw_silhouettes()


func _draw_colony(colony: Vector4i) -> void:
	var extent := 20 + floori(colony.y / 15.0) * 2 + (colony.x % 4)
	var sprite_size := Vector2.ONE * extent
	var anchor := Vector2(colony.x, colony.y)
	var at := (ORIGIN + anchor - sprite_size * Vector2(0.5, 0.94)).round()
	var tone := Color("#dce9e3") if colony.y < 50 else Color.WHITE
	draw_texture_rect(CORALS[colony.z], Rect2(at, sprite_size), false, tone)


func _draw_current() -> void:
	for index in 29:
		var px := 5 + floorf(fposmod(index * 47.0 + _time * 6.2, 288.0))
		var py := 4 + posmod(index * 19, 101)
		var pulse := 0.08 + 0.16 * pow(sin(_time * 1.3 + index * 0.91), 2)
		draw_rect(Rect2(ORIGIN + Vector2(px, py), Vector2(3 + index % 6, 1)), Color("#b6d2c3", pulse))


func _draw_fish() -> void:
	for index in 4:
		var phase := fposmod(_time * (0.075 + 0.008 * index) + index * 0.24, 1.0)
		var px := lerpf(111.0, 202.0, phase)
		var py := 34 + index * 13 + sin(phase * TAU + index) * 8.0
		var frame := posmod(floori(_time * 7.0) + index, 4)
		var alpha := 0.78 * sin(phase * PI)
		draw_texture_rect_region(FISH, Rect2(ORIGIN + Vector2(px, py).round(), Vector2.ONE * 13),
			Rect2(Vector2(frame * 24, 0), CELL), Color(1, 1, 1, alpha))


func _draw_silhouettes() -> void:
	var font := get_theme_default_font()
	for index in CORALS.size():
		var at := Vector2(8 + index * 51, 148)
		draw_rect(Rect2(at, Vector2(49, 38)), Color("#2e434e"))
		draw_texture_rect(CORALS[index], Rect2(at + Vector2(12, 0), Vector2.ONE * 25), false)
		draw_string(font, at + Vector2(0, 34), CORAL_NAMES[index], HORIZONTAL_ALIGNMENT_CENTER, 49, 9, MUTED)


func _add_button(id: String, title: String, bounds: Rect2) -> Button:
	var button := Button.new()
	button.name = id
	button.text = title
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
