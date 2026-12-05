extends Control

signal backpack_changed(total: int)

enum Stage { BAG, HELD, GROWING, SPROUT }

const DATA = preload("res://scenes/art_review/field_art_data.gd")
const SATCHEL := preload("res://assets/ui/demo_seed_satchel.png")
const DRY_BED := preload("res://assets/ground/demo_seed_bed_dry.png")
const MOIST_BED := preload("res://assets/ground/demo_seed_bed_moist.png")
const KELP_ANCHOR := preload("res://assets/ground/demo_kelp_anchor.png")
const RIVER_SOIL := preload("res://assets/ground/riparian_soil.png")
const ROBOT := preload("res://assets/robot/collector_east.png")
const DIVE_ROBOT := preload("res://assets/robot/collector_dive_east.png")
const BAG_BG := Color("#293642")
const PANEL := Color("#324853")
const EDGE := Color("#678084")
const PAPER := Color("#f1e5c4")
const MUTED := Color("#bbcbc9")
const MINT := Color("#a0d6af")
const AMBER := Color("#edc68b")
const FRAME := Rect2(134, 66, 160, 64)
const HAND := Vector2(184, 99)
const BED := Vector2(245, 109)
const FALL_END := 0.24
const GERMINATION_START := 0.47
const DURATION := 1.8

var _quantities: Dictionary[int, int] = {}
var _selected := -1
var _stage := Stage.BAG
var _biome := 0
var _progress := 0.0
var _take_progress := 1.0
var _take_tween: Tween
var _growth_tween: Tween
var _pack: Texture2D
var _loose: Texture2D
var _growth: Texture2D
var _ground: Texture2D
var _detail: Texture2D
var _props: Array[Texture2D] = []

@onready var _source: OptionButton = $Seed
@onready var _action: Button = $Action
@onready var _replay: Button = $Replay
@onready var _return: Button = $Return


func _ready() -> void:
	_source.item_selected.connect(_choose_seed)
	_action.pressed.connect(_advance)
	_replay.pressed.connect(_play_growth)
	_return.pressed.connect(_return_to_shop)


func reset() -> void:
	if _take_tween:
		_take_tween.kill()
	if _growth_tween:
		_growth_tween.kill()
	_quantities.clear()
	_selected = -1
	_set_stage(Stage.BAG)
	_update_backpack()
	hide()


func receive_seed(seed: int, quantity: int) -> void:
	_quantities[seed] = int(_quantities.get(seed, 0)) + quantity
	_select_seed(seed)
	_set_stage(Stage.BAG)
	_update_backpack()


func open_backpack() -> void:
	if _selected >= 0:
		show()
		_source.grab_focus()


func _choose_seed(index: int) -> void:
	_select_seed(_source.get_item_id(index))
	_set_stage(Stage.BAG)


func _select_seed(seed: int) -> void:
	var entry: Array = DATA.SEEDS[seed]
	_selected = seed
	_biome = entry[2]
	_pack = DATA.texture(DATA.seed_path(entry[1], "pack"))
	_loose = DATA.texture(DATA.seed_path(entry[1], "loose"))
	_growth = DATA.texture(DATA.seed_path(entry[1], "growth"))
	_ground = DATA.texture(DATA.GROUNDS[_biome])
	_detail = DATA.texture(DATA.GROUND_DETAILS[_biome])
	_props.clear()
	for path: String in DATA.HABITAT_PROPS[_biome]:
		_props.append(DATA.texture(path))


func _update_backpack() -> void:
	_source.clear()
	var total := 0
	for seed: int in _quantities:
		var quantity := _quantities[seed]
		_source.add_item("%s ×%d" % [DATA.SEEDS[seed][0], quantity], seed)
		total += quantity
		if seed == _selected:
			_source.select(_source.item_count - 1)
	backpack_changed.emit(total)
	queue_redraw()


func _advance() -> void:
	if _action.disabled:
		return
	match _stage:
		Stage.BAG, Stage.SPROUT:
			if _quantities[_selected] > 0:
				_quantities[_selected] -= 1
				_update_backpack()
				_take_progress = 0.0
				_set_stage(Stage.HELD)
				_take_tween = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
				_take_tween.tween_method(_update_take, 0.0, 1.0, 0.44)
		Stage.HELD:
			_play_growth()


func _play_growth() -> void:
	_set_stage(Stage.GROWING)
	_update_growth(0.0)
	_growth_tween = create_tween()
	_growth_tween.tween_method(_update_growth, 0.0, 1.0, DURATION)
	_growth_tween.finished.connect(_set_stage.bind(Stage.SPROUT))


func _update_take(progress: float) -> void:
	_take_progress = progress
	_action.disabled = progress < 1.0
	queue_redraw()


func _update_growth(progress: float) -> void:
	_progress = progress
	queue_redraw()


func _set_stage(stage: Stage) -> void:
	_stage = stage
	var growing := stage == Stage.GROWING
	_source.disabled = growing or stage == Stage.HELD
	_return.disabled = growing
	_replay.visible = stage == Stage.SPROUT
	var taking := stage == Stage.HELD and _take_progress < 1.0
	var empty := stage != Stage.HELD and int(_quantities.get(_selected, 0)) == 0
	_action.disabled = growing or taking or empty
	var captions := ["取出一份", "安放藻苗" if _biome == 5 else "种下", "观察发芽", "再取一份"]
	_action.text = captions[stage]
	if growing and _biome == 5:
		_action.text = "观察新叶"
	queue_redraw()


func _return_to_shop() -> void:
	if _stage == Stage.HELD:
		if _take_tween:
			_take_tween.kill()
		_quantities[_selected] += 1
		_update_backpack()
		_set_stage(Stage.BAG)
	hide()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BAG_BG)
	draw_rect(Rect2(6, 6, 308, 158), EDGE, false)
	draw_texture_rect(SATCHEL, Rect2(13, 8, 18, 18), false)
	_caption(Vector2(35, 21), "种子背包 · 播种演示", 12)
	draw_rect(Rect2(14, 28, 290, 1), EDGE)
	if _selected < 0:
		return
	_draw_steps()
	_draw_seed_card()
	_draw_plot()
	if _stage == Stage.HELD:
		var point := Vector2(68, 88).lerp(HAND, _take_progress)
		point.y -= sin(_take_progress * PI) * 12.0
		_draw_loose(point)
	_caption(Vector2(14, 150), _status(), 9, MINT if _stage == Stage.SPROUT else MUTED)


func _draw_steps() -> void:
	var captions := ["取出", "安放" if _biome == 5 else "种下", "新叶" if _biome == 5 else "发芽"]
	var reached := _stage
	if _stage == Stage.GROWING and _progress >= GERMINATION_START:
		reached = Stage.SPROUT
	for index in captions.size():
		var x := 132 + index * 58
		var active := index + 1 <= reached
		draw_rect(Rect2(x, 37, 55, 18), PANEL)
		draw_rect(Rect2(x, 54, 55, 1), MINT if active else EDGE)
		_caption(Vector2(x + 17, 49), captions[index], 9, MINT if active else MUTED)


func _draw_seed_card() -> void:
	draw_rect(Rect2(14, 62, 109, 68), PANEL)
	draw_rect(Rect2(14, 62, 109, 68), EDGE, false)
	var art := _loose if _stage == Stage.HELD or _stage == Stage.GROWING else _pack
	draw_texture_rect(art, Rect2(45, 64, 48, 48), false)
	var label := "背包剩余 ×%d" % _quantities[_selected]
	if _stage == Stage.HELD:
		label = "已取出 ×1"
	_caption(Vector2(24, 122), label, 9)


func _draw_plot() -> void:
	draw_rect(FRAME.grow(4), PANEL)
	for col in 10:
		for row in 4:
			var tile := _detail if (col * 13 + row * 7) % 5 == 2 else _ground
			if _biome == 4 and row >= 2:
				tile = RIVER_SOIL
			draw_texture(tile, FRAME.position + Vector2(col * 16, row * 16))
	_draw_prop(_props[0], Vector2(140, 67))
	_draw_prop(_props[1], Vector2(264, 68))
	var damp := _stage == Stage.SPROUT or (_stage == Stage.GROWING and _progress >= FALL_END)
	var soil := MOIST_BED if damp else DRY_BED
	if _biome == 5:
		soil = KELP_ANCHOR
	draw_texture(soil, BED - Vector2(12, 15))
	draw_texture(DIVE_ROBOT if _biome == 5 else ROBOT, Vector2(147, 89))
	draw_rect(FRAME.grow(1), EDGE, false)
	if _stage == Stage.GROWING:
		_draw_growth_motion()
	elif _stage == Stage.SPROUT:
		_draw_sprout(1.0)


func _draw_prop(texture: Texture2D, at: Vector2) -> void:
	var pixels := texture.get_size()
	var factor := minf(1.0, 27.0 / maxf(pixels.x, pixels.y))
	draw_texture_rect(texture, Rect2(at, (pixels * factor).round()), false)


func _draw_loose(at: Vector2) -> void:
	draw_texture(_loose, (at - Vector2(12, 12)).round())


func _draw_growth_motion() -> void:
	if _progress < FALL_END:
		var drop := _progress / FALL_END
		var point := HAND.lerp(BED - Vector2(0, 2), drop)
		point.y -= sin(drop * PI) * 10.0
		_draw_loose(point)
	elif _progress < GERMINATION_START:
		var spread := roundf(lerpf(4.0, 10.0, (_progress - FALL_END) / 0.23))
		for side: float in [-1.0, 1.0]:
			var dot := BED + Vector2(spread * side, -2)
			draw_rect(Rect2(dot.round(), Vector2(2, 1)), MINT if _biome == 5 else AMBER)
	else:
		_draw_sprout(smoothstep(GERMINATION_START, 0.86, _progress))
		if _progress > 0.72 and _progress < 0.96:
			var sparkle := BED + Vector2(13, -27)
			draw_line(sparkle - Vector2(0, 2), sparkle + Vector2(0, 2), PAPER)
			draw_line(sparkle - Vector2(2, 0), sparkle + Vector2(2, 0), PAPER)


func _draw_sprout(amount: float) -> void:
	var reveal := maxi(1, roundi(24.0 * amount))
	var first_row := 24 - reveal
	var crop := Rect2(0, first_row, 24, reveal)
	var place := Rect2(BED.x - 24, BED.y - 38 + first_row * 2, 48, reveal * 2)
	draw_texture_rect_region(_growth, place, crop)


func _status() -> String:
	match _stage:
		Stage.HELD:
			return "种苗在手上" if _biome == 5 else "已开包，准备落种"
		Stage.GROWING:
			if _progress < FALL_END:
				return "藻苗靠近附着石" if _biome == 5 else "种粒落向苗床"
			if _progress < GERMINATION_START:
				return "藻苗已安放" if _biome == 5 else "苗床湿润，种粒入土"
			return "新叶逐渐展开" if _biome == 5 else "幼芽正在出土"
		Stage.SPROUT:
			return "新叶已展开" if _biome == 5 else "幼芽已出土"
		_:
			return "种植位置 · " + str(DATA.BIOMES[_biome])


func _caption(point: Vector2, message: String, font_size: int, color: Color = PAPER) -> void:
	draw_string(get_theme_default_font(), point, message, HORIZONTAL_ALIGNMENT_LEFT,
			-1, font_size, color)
