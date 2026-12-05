extends ColorRect

const NAVIGATION := preload("res://scenes/art_review/art_review_navigation.gd")
const NAVIGATION_NAME := &"ArtReviewNavigation"
const LIGHT := Color("#eee6cd")
const MUTED := Color("#bbc9c7")
const EDGE := Color("#5d7480")

var _navigation: NAVIGATION
var _sections: Array[Button] = []
var _cards: Array[Button] = []
var _details: Array[Label] = []
var _selected_section := 0


func _ready() -> void:
	var root := get_tree().root
	_navigation = root.get_node_or_null(NodePath(NAVIGATION_NAME)) as NAVIGATION
	if not _navigation:
		# Keep directory navigation available when an existing review changes scenes.
		_navigation = NAVIGATION.new()
		_navigation.name = NAVIGATION_NAME
		root.add_child.call_deferred(_navigation)

	for index in NAVIGATION.SECTIONS.size():
		var button := _add_button("Section%d" % index, Rect2(8 + index * 103, 27, 98, 20))
		button.text = NAVIGATION.SECTIONS[index]
		button.toggle_mode = true
		button.pressed.connect(_select_section.bind(index))
		_sections.append(button)

	var normal := _card_style(Color("#304653"), EDGE)
	var hover := _card_style(Color("#405b67"), Color("#d7b17c"))
	for index in NAVIGATION.ENTRIES[0].size():
		var bounds := Rect2(8 + (index % 2) * 156, 53 + floori(index / 2.0) * 29, 148, 25)
		var button := _add_button("Entry%d" % index, bounds)
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.add_theme_stylebox_override(&"normal", normal)
		button.add_theme_stylebox_override(&"hover", hover)
		button.add_theme_stylebox_override(&"pressed", hover)
		button.pressed.connect(_open_entry.bind(index))
		_cards.append(button)
		var detail := Label.new()
		detail.position = Vector2(9, 14)
		detail.add_theme_font_size_override(&"font_size", 8)
		detail.add_theme_color_override(&"font_color", MUTED)
		detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(detail)
		_details.append(detail)

	_select_section(_navigation.section)
	_cards[_navigation.entry].grab_focus()


func _select_section(index: int) -> void:
	_selected_section = index
	for option in _sections.size():
		_sections[option].set_pressed_no_signal(option == index)
	var pages: Array = NAVIGATION.ENTRIES[index]
	for card in _cards.size():
		var page: Dictionary = pages[card]
		_cards[card].text = page.title
		_details[card].text = page.detail


func _open_entry(index: int) -> void:
	_navigation.open_entry(_selected_section, index)


func _draw() -> void:
	var font := get_theme_default_font()
	draw_string(font, Vector2(8, 18), "废物星球 · 美术总验收", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, LIGHT)
	draw_rect(Rect2(8, 172, 304, 1), EDGE)
	draw_string(font, Vector2(8, 185), "F9 返回总验收     F10 下一阶段", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, MUTED)


func _add_button(id: String, bounds: Rect2) -> Button:
	var button := Button.new()
	button.name = id
	button.add_theme_font_size_override(&"font_size", 9)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	add_child(button)
	button.position = bounds.position
	button.size = bounds.size
	return button


func _card_style(fill: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.border_width_bottom = 1
	style.content_margin_left = 9
	style.content_margin_top = 0
	style.content_margin_bottom = 10
	return style
