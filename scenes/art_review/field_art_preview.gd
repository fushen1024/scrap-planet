extends Control

const DATA = preload("res://scenes/art_review/field_art_data.gd")
const PURCHASE = preload("res://scenes/art_review/market_purchase_preview.gd")
const MODES := ["区域废品", "种子货架", "小动物"]
const SEED_STAGES := ["货架包装", "开包样本", "初生", "生长", "成熟"]
const BG := Color("#293642")
const PANEL := Color("#324853")
const EDGE := Color("#668084")
const PAPER := Color("#f1e5c4")
const MUTED := Color("#bbcbc9")

var _mode := 0
var _biome := 0
var _entries: Array = []
var _selected := 0
var _art: Array[Texture2D] = []
var _ground: Texture2D
var _detail: Texture2D
var _props: Array[Texture2D] = []
var _cleared := false
var _playing := true
var _reaction := false
var _elapsed := 0.0
var _frame := 0

@onready var _region: OptionButton = $Region
@onready var _item: OptionButton = $Item
@onready var _action: Button = $Action
@onready var _shop: TextureButton = $OpenMarket
@onready var _growers: Button = $OpenGrowers
@onready var _reaction_button: Button = $Reaction
@onready var _purchase: PURCHASE = $MarketPurchase


func _ready() -> void:
	for index in MODES.size():
		var mode: Button = get_node("Mode%d" % index)
		mode.pressed.connect(_set_mode.bind(index))
	_region.item_selected.connect(_set_region)
	_item.item_selected.connect(_set_item)
	_action.pressed.connect(_toggle_stage)
	_reaction_button.pressed.connect(_show_reaction)
	_shop.pressed.connect(_open_shop.bind(0))
	_growers.pressed.connect(_open_shop.bind(1))
	$Waterways.pressed.connect(_open_waterways)
	$LandRecovery.pressed.connect(_open_land_recovery)
	_set_mode(0)


func _process(delta: float) -> void:
	if _mode != 2 or not _playing or not is_visible_in_tree() or _purchase.visible:
		return
	_elapsed += delta
	var next := floori(_elapsed / 0.24) % 3
	if next != _frame:
		_frame = next
		queue_redraw()


func _set_mode(mode: int) -> void:
	_mode = mode
	for index in MODES.size():
		get_node("Mode%d" % index).set_pressed_no_signal(index == mode)
	_region.clear()
	if mode == 2:
		for biome: int in DATA.ANIMAL_BIOMES:
			_region.add_item(DATA.BIOMES[biome], biome)
	elif mode == 1:
		for biome in [0, 1, 2, 4, 5]:
			_region.add_item(DATA.BIOMES[biome], biome)
	else:
		for biome in DATA.BIOMES.size():
			_region.add_item(DATA.BIOMES[biome], biome)
	_set_region(0)


func _set_region(index: int) -> void:
	_region.select(index)
	_biome = _region.get_item_id(index)
	_ground = DATA.texture(DATA.GROUNDS[_biome])
	_detail = DATA.texture(DATA.GROUND_DETAILS[_biome])
	_props.clear()
	for prop: String in DATA.HABITAT_PROPS[_biome]:
		_props.append(DATA.texture(prop))
	match _mode:
		1:
			_entries = []
			for seed_index in DATA.SEEDS.size():
				if DATA.SEEDS[seed_index][2] == _biome:
					_entries.append([DATA.SEEDS[seed_index][0], DATA.SEEDS[seed_index][1], seed_index])
		2: _entries = DATA.ANIMALS[index]
		_: _entries = DATA.WASTE[_biome]
	_item.clear()
	for entry: Array in _entries:
		_item.add_item(entry[0])
	_set_item(0)


func _set_item(index: int) -> void:
	_selected = index
	_item.select(index)
	_cleared = false
	_playing = true
	_reaction = false
	_frame = 0
	_elapsed = 0.0
	var entry: Array = _entries[index]
	_art.clear()
	match _mode:
		1:
			for stage in ["pack", "loose", "growth"]:
				_art.append(DATA.texture(DATA.seed_path(entry[1], stage)))
			_shop.disabled = not DATA.MALL_SEEDS.has(entry[2])
			_shop.modulate = Color("#7e9294") if _shop.disabled else Color.WHITE
			_shop.tooltip_text = "此物品由园艺商会供应" if _shop.disabled else "打开星际商城"
			_growers.disabled = not DATA.GROWER_SEEDS.has(entry[2])
		2:
			_art.append(DATA.texture("wildlife/" + entry[1]))
		_:
			for waste: Array in _entries:
				_art.append(DATA.texture("waste/" + waste[1]))
	_shop.visible = _mode == 1
	_growers.visible = _mode == 1
	_action.visible = _mode != 1
	_reaction_button.visible = _mode == 2 and entry[2] == 4
	_action.text = "暂停动作" if _mode == 2 else "清理对照"
	queue_redraw()


func _open_waterways() -> void:
	get_tree().change_scene_to_file("res://scenes/art_review/waterway_art_review.tscn")


func _open_land_recovery() -> void:
	get_tree().change_scene_to_file("res://scenes/art_review/land_recovery_art_review.tscn")


func _toggle_stage() -> void:
	if _mode == 0:
		_cleared = not _cleared
		_action.text = "查看清理前" if _cleared else "清理对照"
	else:
		_playing = not _playing
		_reaction = false
		_action.text = "暂停动作" if _playing else "播放动作"
	queue_redraw()


func _show_reaction() -> void:
	_reaction = true
	_playing = false
	_action.text = "播放动作"
	queue_redraw()


func _open_shop(seller: int) -> void:
	_purchase.open_shop(seller, _entries[_selected][1])


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BG)
	if _art.is_empty():
		return
	match _mode:
		1: _draw_seeds()
		2: _draw_animals()
		_: _draw_waste()


func _draw_seeds() -> void:
	for index in SEED_STAGES.size():
		var x := 8 + index * 61
		var area := Rect2(x, 53, 58, 64)
		draw_rect(area, PANEL)
		draw_rect(area, EDGE, false)
		var visual := Rect2(x + 5, 57, 48, 48)
		if index < 2:
			draw_texture_rect(_art[index], visual, false)
		else:
			draw_texture_rect_region(_art[2], visual, Rect2(24 * (index - 2), 0, 24, 24))
		_caption(Vector2(x + 9, 113), SEED_STAGES[index], 8)
	var entry: Array = _entries[_selected]
	_caption(Vector2(60, 135), entry[0] + " · " + DATA.BIOMES[_biome], 10)
	if not _shop.disabled:
		_caption(Vector2(60, 154), "星际商城有售", 8, MUTED)
	else:
		_caption(Vector2(60, 154), "园艺商会货架", 8, MUTED)


func _draw_waste() -> void:
	_draw_terrain()
	if not _cleared:
		for index in _art.size():
			var point := Vector2(27 + index * 40, 65 + (index % 2) * 27)
			draw_texture(_art[index], point)
			if index == _selected:
				draw_rect(Rect2(point + Vector2(-1, -1), Vector2(26, 26)),
						Color("#f1d38f"), false)
	_draw_detail(_art[_selected], _entries[_selected][2])
	_caption(Vector2(114, 152), "清理后 · 地表保留" if _cleared else "采集前 · 地图区块", 9, MUTED)


func _draw_animals() -> void:
	_draw_terrain()
	var entry: Array = _entries[_selected]
	var frame_count: int = entry[2]
	var pixels := Vector2(_art[0].get_width() / frame_count, _art[0].get_height())
	var frame := 3 if _reaction else _frame
	var view := Rect2(Vector2(frame * pixels.x, 0), pixels)
	var offset := (frame * 4) if _playing else 0
	draw_texture_rect_region(_art[0], Rect2(Vector2(58 + offset, 83), pixels), view)
	var plate := Rect2(152, 53, 160, 77)
	draw_rect(plate, PANEL)
	draw_rect(plate, EDGE, false)
	draw_texture_rect_region(_art[0], Rect2(Vector2(232, 83) - pixels * 1.5, pixels * 3), view)
	_caption(Vector2(160, 67), entry[0], 10)
	_caption(Vector2(160, 124), entry[3], 8, MUTED)


func _draw_terrain() -> void:
	for col in 8:
		for row in 4:
			var tile := _detail if (col * 13 + row * 7) % 5 == 2 else _ground
			draw_texture(tile, Vector2(8 + col * 16, 57 + row * 16))
	for index in _props.size():
		var prop := _props[index]
		var scale := minf(1.0, 25.0 / maxf(prop.get_width(), prop.get_height()))
		var pixels := (prop.get_size() * scale).round()
		var anchor := Vector2(13, 61) if index == 0 else Vector2(132, 117) - pixels
		draw_texture_rect(prop, Rect2(anchor, pixels), false)
	draw_rect(Rect2(8, 57, 128, 64), EDGE, false)


func _draw_detail(art: Texture2D, hint: String) -> void:
	var plate := Rect2(152, 53, 160, 77)
	draw_rect(plate, PANEL)
	draw_rect(plate, EDGE, false)
	draw_texture_rect(art, Rect2(212, 65, 48, 48), false)
	_caption(Vector2(160, 67), _entries[_selected][0], 10)
	_caption(Vector2(160, 124), hint, 8, MUTED)


func _caption(point: Vector2, message: String, font_size: int, color: Color = PAPER) -> void:
	draw_string(get_theme_default_font(), point, message, HORIZONTAL_ALIGNMENT_LEFT,
			-1, font_size, color)
