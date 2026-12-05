extends Control

const DATA = preload("res://scenes/art_review/item_art_data.gd")
const CONTEXTS := ["背包图标", "制造出料", "交易货台", "地图摆放"]
const TRACKS := [
	Color("#a7b2ac"), Color("#a1bc81"), Color("#79bbc8"),
	Color("#c0a4c1"), Color("#e8bd76"),
]
const BACKGROUND := Color("#293642")
const PLATE := Color("#293e49")
const EDGE := Color("#5b747a")
const PAPER := Color("#eee3c2")
const MOUNTED := ["wide_intake", "expanded_cargo", "reinforced_treads"]
const OUTPUT_BELT := preload("res://assets/effects/sorting_belt.png")
const MARKET := preload("res://assets/industry/market_terminal.png")
const GROUND := preload("res://assets/ground/sand_plain.png")
const GRASS := preload("res://assets/ground/meadow_field.png")
const WATER := preload("res://assets/ground/river_base.png")
const WATER_ITEMS := ["water_skimmer", "float_module", "dive_module", "water_filter_float",
	"algae_harvest_head", "coral_mount"]

var _mode := 0
var _group := 0
var _item := 0
var _selected := 0
var _textures: Array[Texture2D] = []
var _gray_cache: Dictionary = {}
var _mount_cache: Dictionary = {}
var _labels := PackedStringArray()
var _grade_buttons: Array[Button] = []
var _elapsed := 0.0
var _playing := false

@onready var _category: OptionButton = $Category
@onready var _items: OptionButton = $Item
@onready var _context: OptionButton = $Context
@onready var _gray: Button = $Gray
@onready var _native: Button = $Native
@onready var _play: Button = $Play


func _ready() -> void:
	for index in 3:
		var mode: Button = get_node("Mode%d" % index)
		mode.pressed.connect(_set_mode.bind(index))
	for index in DATA.GRADES.size():
		var button := Button.new()
		button.name = "Shape%d" % index
		button.position = Vector2(8 + index * 61, 103)
		button.size = Vector2(59, 18)
		button.toggle_mode = true
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		button.add_theme_font_size_override("font_size", 9)
		button.pressed.connect(_select_shape.bind(index))
		_grade_buttons.append(button)
		add_child(button)
	for caption in CONTEXTS:
		_context.add_item(caption)
	_category.item_selected.connect(_select_group)
	_items.item_selected.connect(_select_item)
	_context.item_selected.connect(_refresh_preview)
	_gray.pressed.connect(queue_redraw)
	_native.pressed.connect(queue_redraw)
	_play.pressed.connect(_start_animation)
	_set_mode(0)
	_select_item(1)


func _process(delta: float) -> void:
	if not _playing or not is_visible_in_tree():
		return
	_elapsed += delta
	if _elapsed < 0.55:
		return
	_elapsed = 0.0
	_selected += 1
	if _selected >= _textures.size() - 1:
		_playing = false
		_play.text = "重播状态"
	_refresh_buttons()
	queue_redraw()


func _set_mode(mode: int) -> void:
	_mode = mode
	for index in 3:
		get_node("Mode%d" % index).set_pressed_no_signal(index == mode)
	var group_names: Array = [DATA.QUALITY_GROUPS, DATA.STATE_GROUPS, DATA.MATERIAL_GROUPS][mode]
	_category.clear()
	for caption in group_names:
		_category.add_item(caption)
	_context.visible = mode == 0
	_gray.visible = mode == 0
	_native.visible = mode != 2
	_play.visible = mode == 1
	_select_group(0)


func _entries() -> Array:
	match _mode:
		1: return DATA.STATES[_group]
		2: return DATA.MATERIALS[_group]
		_: return DATA.quality_entries(_group)


func _select_group(group: int) -> void:
	_group = group
	_category.select(group)
	_items.clear()
	for item: Array in _entries():
		_items.add_item(item[0])
	_select_item(0)


func _select_item(index: int) -> void:
	_item = index
	_items.select(index)
	_selected = 0
	_playing = false
	_play.text = "播放状态"
	_play.disabled = _mode == 1 and _group == 0
	var entry: Array = _entries()[index]
	var paths := PackedStringArray([entry[1]])
	_labels.clear()
	if _mode == 0:
		_labels = PackedStringArray(DATA.GRADES)
		paths.clear()
		for grade in DATA.GRADES.size():
			paths.append(DATA.quality_path(entry[1], grade))
	elif _mode == 1:
		_labels = PackedStringArray(entry[3])
		paths = DATA.state_paths(_group, entry)
	_textures.clear()
	for path in paths:
		_textures.append(load("res://assets/%s.png" % path) as Texture2D)
	_refresh_buttons()
	queue_redraw()


func _select_shape(index: int) -> void:
	_selected = index
	_playing = false
	_play.text = "播放状态"
	_refresh_buttons()
	queue_redraw()


func _start_animation() -> void:
	_select_shape(0)
	_elapsed = 0.0
	_playing = true
	_play.text = "重新播放"


func _refresh_buttons() -> void:
	for index in _grade_buttons.size():
		var button := _grade_buttons[index]
		button.visible = index < _labels.size()
		if button.visible:
			button.text = _labels[index]
			button.set_pressed_no_signal(index == _selected)


func _refresh_preview(_context_index: int) -> void:
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BACKGROUND)
	if _textures.is_empty():
		return
	if _mode == 2:
		_draw_material()
		return
	for index in _textures.size():
		var rect := Rect2(8 + index * 61, 51, 58, 51)
		var cue := EDGE
		if _mode == 0 and not _gray.button_pressed:
			cue = TRACKS[index]
		draw_rect(rect, PLATE.lightened(0.11) if index == _selected else PLATE)
		draw_rect(rect, cue, false)
		_draw_pixel_sprite(_compare_texture(_textures[index]), rect.position + rect.size / 2.0,
				Vector2(56, 48), _native.button_pressed)
	_draw_preview_strip()


func _draw_material() -> void:
	var entry: Array = _entries()[_item]
	var rect := Rect2(8, 51, 304, 109)
	draw_rect(rect, PLATE)
	draw_rect(rect, EDGE, false)
	_draw_pixel_sprite(_textures[0], Vector2(74, 104), Vector2(85, 85), false, 3)
	_draw_pixel_sprite(_textures[0], Vector2(206, 98), Vector2(54, 47), true)
	_write(Vector2(162, 126), entry[2] + "  ·  原像素", 9)
	_write(Vector2(39, 149), entry[0], 10)


func _draw_preview_strip() -> void:
	var rect := Rect2(110, 127, 202, 38)
	draw_rect(rect, Color("#344c53"))
	draw_rect(rect, EDGE, false)
	var sprite := _textures[_selected]
	var entry: Array = _entries()[_item]
	var note: String = entry[0] + "  ·  " + _labels[_selected]
	if _mode == 0:
		var context := _context.selected
		match context:
			1:
				draw_texture_rect_region(OUTPUT_BELT, Rect2(119, 145, 58, 10),
						Rect2(Vector2.ZERO, Vector2(OUTPUT_BELT.get_width() / 4.0, OUTPUT_BELT.get_height())))
			2:
				_draw_pixel_sprite(MARKET, Vector2(132, 147), Vector2(36, 30), true)
			3:
				var product: String = str(entry[1]).get_file()
				var ground := GROUND
				if _group == 5:
					ground = GRASS
				if WATER_ITEMS.has(product):
					ground = WATER
				for index in 4:
					draw_texture(ground, Vector2(114 + index * 16, 143))
				if MOUNTED.has(product):
					var mounted_path := DATA.mount_path(product, DATA.GRADE_PATHS[_selected])
					if not _mount_cache.has(mounted_path):
						_mount_cache[mounted_path] = load("res://assets/%s.png" % mounted_path)
					sprite = _mount_cache[mounted_path]
		_write(Vector2(188, 156), entry[3], 7)
	else:
		_write(Vector2(188, 156), DATA.STATE_GROUPS[_group], 8)
	_draw_pixel_sprite(_compare_texture(sprite), Vector2(147, 143), Vector2(66, 31), true)
	_write(Vector2(188, 141), note, 9)


func _compare_texture(texture: Texture2D) -> Texture2D:
	if _mode != 0 or not _gray.button_pressed:
		return texture
	var path := texture.resource_path
	if _gray_cache.has(path):
		return _gray_cache[path]
	var bitmap := texture.get_image()
	bitmap.convert(Image.FORMAT_RGBA8)
	for y in bitmap.get_height():
		for x in bitmap.get_width():
			var pixel := bitmap.get_pixel(x, y)
			var luma := pixel.get_luminance()
			bitmap.set_pixel(x, y, Color(luma, luma, luma, pixel.a))
	var converted := ImageTexture.create_from_image(bitmap)
	_gray_cache[path] = converted
	return converted


func _draw_pixel_sprite(texture: Texture2D, center: Vector2, available: Vector2,
		native: bool, max_scale: int = 2) -> void:
	var pixels := texture.get_size()
	var scale := mini(max_scale, floori(minf(available.x / pixels.x, available.y / pixels.y)))
	if scale < 1:
		# Mounted facility sprites are larger than a single comparison cell.
		var fit := minf(available.x / pixels.x, available.y / pixels.y)
		var fit_size := (pixels * fit).floor()
		draw_texture_rect(texture, Rect2((center - fit_size / 2.0).floor(), fit_size), false)
		return
	var display_size := pixels * (1 if native else scale)
	draw_texture_rect(texture, Rect2((center - display_size / 2.0).floor(), display_size), false)


func _write(at: Vector2, caption: String, font_size: int) -> void:
	draw_string(get_theme_default_font(), at, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, PAPER)
