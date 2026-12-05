extends Control

signal exit_requested

const REGIONS: Array[String] = ["林地", "工业用地", "近海"]
const BEFORE: Array[Texture2D] = [
	preload("res://assets/ui/map_archive/woodland_before.png"),
	preload("res://assets/ui/map_archive/industrial_before.png"),
	preload("res://assets/ui/map_archive/coast_before.png"),
]
const AFTER: Array[Texture2D] = [
	preload("res://assets/ui/map_archive/woodland_after.png"),
	preload("res://assets/ui/map_archive/industrial_after.png"),
	preload("res://assets/ui/map_archive/coast_after.png"),
]
const CAPTIONS := [
	["采伐空地、树桩和残木", "林冠长成，溪岸复绿"],
	["旧蓄水池淤积，地面散落废料", "排水渠复通，池边长出芦苇"],
	["断栈桥外有浮油和漂浮废品", "海水转清，海藻与鱼群回归"],
]
const PANEL := Color("#2d434e")
const EDGE := Color("#587079")
const LIGHT := Color("#eee6cd")
const MUTED := Color("#b8c9c9")
const DRY := Color("#dbad81")
const GREEN := Color("#9cdbb6")

var _region := 0
var _region_buttons: Array[Button] = []


func _ready() -> void:
	for index in REGIONS.size():
		var button := _add_button("Region%d" % index, REGIONS[index], Rect2(8 + index * 70, 8, 66, 22))
		button.toggle_mode = true
		button.pressed.connect(select_region.bind(index))
		_region_buttons.append(button)
	_add_button("Return", "返回结局档案", Rect2(221, 8, 91, 22)).pressed.connect(_return_to_archive)
	select_region(0)


func select_region(index: int) -> void:
	_region = index
	for button_index in _region_buttons.size():
		_region_buttons[button_index].set_pressed_no_signal(button_index == index)
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("#293642"))
	_draw_card(Vector2(8, 39), BEFORE[_region], "恢复前", CAPTIONS[_region][0], DRY)
	_draw_card(Vector2(164, 39), AFTER[_region], "恢复后", CAPTIONS[_region][1], GREEN)


func _draw_card(at: Vector2, thumbnail: Texture2D, caption: String, detail: String, accent: Color) -> void:
	draw_rect(Rect2(at, Vector2(148, 137)), PANEL)
	draw_rect(Rect2(at, Vector2(148, 137)), EDGE, false)
	draw_rect(Rect2(at + Vector2(1, 1), Vector2(146, 2)), accent)
	var font := get_theme_default_font()
	draw_string(font, at + Vector2(8, 17), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, LIGHT)
	draw_texture(thumbnail, at + Vector2(2, 22))
	draw_string(font, at + Vector2(8, 131), detail, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, MUTED)


func _add_button(id: String, caption: String, bounds: Rect2) -> Button:
	var button := Button.new()
	button.name = id
	button.text = caption
	add_child(button)
	button.position = bounds.position
	button.size = bounds.size
	return button


func _return_to_archive() -> void:
	if exit_requested.has_connections():
		exit_requested.emit()
		return
	var gallery := (load("res://scenes/art_review/release_one_art_review.tscn") as PackedScene).instantiate()
	var tabs: TabContainer = gallery.get_node("ArtTabs")
	tabs.current_tab = tabs.get_tab_idx_from_control(tabs.get_node("EndingArchive"))
	get_tree().change_scene_to_node(gallery)
