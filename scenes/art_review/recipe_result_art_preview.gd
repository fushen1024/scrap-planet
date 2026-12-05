extends Control

signal exit_requested

const ARTWORK: Array[Texture2D] = [
	preload("res://assets/ui/recipe_results/insufficient_materials.png"),
	preload("res://assets/ui/recipe_results/new_recipe.png"),
	preload("res://assets/ui/recipe_results/targeted_research.png"),
]
const BUTTON_LABELS: Array[String] = ["材料不足", "发现新配方", "定向研究"]
const HEADINGS: Array[String] = ["材料条件不足", "发现新配方", "进入定向研究"]
const DETAILS: Array[String] = ["芯片槽缺件", "可保存为图纸", "校准已知产物"]
const FOOTNOTES: Array[String] = [
	"材料保留在投入槽，补齐后可再尝试。",
	"产物出料，图纸出现，等待玩家保存。",
	"目标已锁定，开始对照额外材料。",
]
const ROWS := [
	[["铁", "3 / 3"], ["塑料", "2 / 2"], ["芯片", "0 / 1"]],
	[["新产物", "吸附模块"], ["图纸", "待保存"]],
	[["已知产物", "吸附模块"], ["额外材料", "芯片 +1"]],
]
const ACCENTS: Array[Color] = [Color("#f0a187"), Color("#a5e2bc"), Color("#a5dce9")]
const ORIGIN := Vector2(8, 38)
const PANEL := Color("#2d434e")
const EDGE := Color("#587079")
const LIGHT := Color("#eee6cd")
const MUTED := Color("#b8c9c9")
const EFFECT_DURATION := 1.1

var _state_index := 0
var _effect_time := 0.0
var _state_buttons: Array[Button] = []


func _ready() -> void:
	for index in BUTTON_LABELS.size():
		var button := _add_button("State%d" % index, BUTTON_LABELS[index], Rect2(8 + 79 * index, 8, 75, 21))
		button.toggle_mode = true
		button.pressed.connect(select_state.bind(index))
		_state_buttons.append(button)
	_add_button("Return", "返回制造页", Rect2(245, 8, 67, 21)).pressed.connect(_return_to_fabrication)
	_add_button("Replay", "重播提示", Rect2(232, 157, 80, 23)).pressed.connect(_replay)
	select_state(0)


func select_state(index: int) -> void:
	_state_index = index
	for state in _state_buttons.size():
		_state_buttons[state].set_pressed_no_signal(state == index)
	_replay()


func _replay() -> void:
	_effect_time = 0.0
	set_process(true)
	queue_redraw()


func _process(delta: float) -> void:
	_effect_time = minf(_effect_time + delta, EFFECT_DURATION)
	set_process(_effect_time < EFFECT_DURATION)
	queue_redraw()


func _draw() -> void:
	var accent := ACCENTS[_state_index]
	draw_rect(Rect2(Vector2.ZERO, size), Color("#293642"))
	draw_rect(Rect2(ORIGIN - Vector2.ONE, Vector2(194, 110)), EDGE)
	draw_texture(ARTWORK[_state_index], ORIGIN)
	_draw_effect(accent)
	draw_rect(Rect2(208, 37, 104, 110), PANEL)
	draw_rect(Rect2(208, 37, 104, 110), EDGE, false)
	draw_rect(Rect2(209, 38, 102, 2), accent)
	var font := get_theme_default_font()
	draw_string(font, Vector2(216, 56), HEADINGS[_state_index], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, LIGHT)
	draw_string(font, Vector2(216, 72), DETAILS[_state_index], HORIZONTAL_ALIGNMENT_LEFT, -1, 9, accent)
	var rows: Array = ROWS[_state_index]
	for index in rows.size():
		var y := 80 + index * 20
		draw_rect(Rect2(213, y, 94, 18), Color("#263943"))
		draw_string(font, Vector2(218, y + 12), rows[index][0], HORIZONTAL_ALIGNMENT_LEFT, -1, 9, MUTED)
		var row_color := accent if _state_index != 0 or index == 2 else LIGHT
		draw_string(font, Vector2(254, y + 12), rows[index][1], HORIZONTAL_ALIGNMENT_RIGHT, 48, 9, row_color)
	draw_string(font, Vector2(8, 172), FOOTNOTES[_state_index], HORIZONTAL_ALIGNMENT_LEFT, -1, 10, MUTED)


func _draw_effect(accent: Color) -> void:
	var progress := _effect_time / EFFECT_DURATION
	var glow := sin(progress * PI)
	match _state_index:
		0:
			draw_rect(Rect2(ORIGIN + Vector2(84, 50), Vector2(26, 24)), Color(accent, glow * 0.83), false)
		1:
			var y := roundf(lerpf(48, 19, progress))
			draw_rect(Rect2(ORIGIN + Vector2(86, y), Vector2(39, 2)), Color(accent, glow * 0.65))
		2:
			var y := roundf(lerpf(49, 65, progress))
			draw_rect(Rect2(ORIGIN + Vector2(103, y), Vector2(27, 1)), Color(accent, glow * 0.89))


func _add_button(id: String, caption: String, bounds: Rect2) -> Button:
	var button := Button.new()
	button.name = id
	button.text = caption
	add_child(button)
	button.position = bounds.position
	button.size = bounds.size
	return button


func _return_to_fabrication() -> void:
	if exit_requested.has_connections():
		exit_requested.emit()
		return
	var gallery := (load("res://scenes/art_review/phase_two_art_review.tscn") as PackedScene).instantiate()
	var tabs: TabContainer = gallery.get_node("ArtTabs")
	tabs.current_tab = tabs.get_tab_idx_from_control(tabs.get_node("FabricationVisualSamples"))
	get_tree().change_scene_to_node(gallery)
