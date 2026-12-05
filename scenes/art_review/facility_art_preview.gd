extends Control

const DATA = preload("res://scenes/art_review/facility_art_data.gd")
const RELOCATION = preload("res://scenes/art_review/warehouse_move_art.gd")
const FACILITY_RELOCATION := preload("res://scenes/art_review/facility_relocation_art.gd")
const RELOCATION_LOAD := preload("res://scenes/art_review/facility_relocation_load.gd")
const DISMANTLING = preload("res://scenes/art_review/warehouse_dismantle_art.gd")
const SAND := preload("res://assets/ground/sand_gravel.png")
const CURB := preload("res://assets/ground/curb_horizontal.png")
const BG := Color("#293641")
const PANEL := Color("#324853")
const EDGE := Color("#627c80")
const WARM := Color("#d0bc88")
const PAPER := Color("#f1e5c4")
const MUTED := Color("#b6c7c5")
const MINT := Color("#a1d6b3")
const AMBER := Color("#efc489")
const FRAMES := 5
const STEP_DURATION := 0.68

var _mode := 0
var _selected := 0
var _frame := 0
var _running_frame := 2
var _elapsed := 0.0
var _site_time := 0.0
var _site_art: GDScript = RELOCATION
var _site_entries := DATA.site_changes()
var _relocation_load: RELOCATION_LOAD
var _playing := false
var _previews: Array[Texture2D] = []
var _backdrop: Texture2D

@onready var _subjects: OptionButton = $Subject
@onready var _play: Button = $Play
@onready var _step: Button = $Step
@onready var _replay: Button = $Replay


func _ready() -> void:
	for index in 4:
		get_node("Mode%d" % index).pressed.connect(_select_mode.bind(index))
	_subjects.item_selected.connect(_select_subject)
	_play.pressed.connect(_toggle_play)
	_step.pressed.connect(_next_frame)
	_replay.pressed.connect(_restart)
	$Return.pressed.connect(_return_to_catalog)
	_select_mode(0)


func _select_mode(mode: int) -> void:
	_mode = mode
	for index in 4:
		get_node("Mode%d" % index).set_pressed_no_signal(index == mode)
	_subjects.clear()
	for entry: Array in _entries():
		_subjects.add_item(entry[0])
	_select_subject(0)


func _entries() -> Array:
	return [DATA.LEVELS, DATA.WORK, DATA.RETROFITS, _site_entries][_mode]


func _select_subject(index: int) -> void:
	_selected = index
	_subjects.select(index)
	var entry: Array = _entries()[index]
	_previews.clear()
	_relocation_load = null
	match _mode:
		0:
			_previews.append(DATA.texture("industry/%s" % entry[1]))
			for level in [2, 3]:
				_previews.append(DATA.texture("industry/levels/%s_%d" % [entry[1], level]))
		1:
			_previews.append(DATA.texture("industry/operation/%s" % entry[1]))
			_backdrop = DATA.texture(entry[3])
		2:
			_previews.append(DATA.texture("industry/%s" % entry[1]))
			_previews.append(DATA.texture("industry/retrofit/%s_filtered" % entry[1]))
		3:
			_site_art = DISMANTLING if index == 1 else RELOCATION
			if entry.size() > 2:
				var path: String = entry[2]
				_relocation_load = RELOCATION_LOAD.new(DATA.texture(path), path)
	_frame = 0
	_running_frame = 2
	_elapsed = 0.0
	_site_time = 0.0
	_playing = false
	_refresh_controls()


func _process(delta: float) -> void:
	if not _playing or not is_visible_in_tree():
		return
	if _mode == 3:
		_advance_site(delta)
		return
	_elapsed += delta
	var interval := 0.21 if _frame == FRAMES - 1 and _loops_at_end() else STEP_DURATION
	if _elapsed >= interval:
		_elapsed = 0.0
		if _frame < FRAMES - 1:
			_frame += 1
			_running_frame = _frame
			if _frame == FRAMES - 1 and not _loops_at_end():
				_playing = false
		elif _loops_at_end():
			_running_frame = 2 + (_running_frame - 1) % 3
		else:
			_elapsed = interval
			_playing = false
		_refresh_controls()


func _toggle_play() -> void:
	if not _playing and _at_end():
		_restart()
		return
	_playing = not _playing
	_refresh_controls()


func _next_frame() -> void:
	_playing = false
	if _mode == 3:
		_frame = mini(_frame + 1, _site_art.STAGE_STARTS.size() - 1)
		_site_time = _site_art.INSPECTION_TIMES[_frame]
		_refresh_controls()
		return
	_frame = mini(_frame + 1, FRAMES - 1)
	_running_frame = _frame
	_elapsed = 0.0
	_refresh_controls()


func _restart() -> void:
	_frame = 0
	_running_frame = 2
	_elapsed = 0.0
	_site_time = 0.0
	_playing = true
	_refresh_controls()


func _loops_at_end() -> bool:
	return _mode == 1 and DATA.WORK[_selected][4]


func _at_end() -> bool:
	if _mode == 3:
		return _site_time >= _site_art.END
	return _frame == FRAMES - 1 and not _loops_at_end()


func _advance_site(delta: float) -> void:
	var former := _frame
	_site_time = minf(_site_time + delta, _site_art.END)
	_frame = _site_art.stage_at(_site_time)
	if _at_end():
		_playing = false
	if _frame != former or not _playing:
		_refresh_controls()
	else:
		queue_redraw()


func _refresh_controls() -> void:
	var animated := _mode == 1 or _mode == 3
	_play.visible = animated
	_step.visible = animated
	_replay.visible = animated
	var final_step: int = _site_art.STAGE_STARTS.size() - 1 if _mode == 3 else FRAMES - 1
	_step.disabled = _frame == final_step
	_step.text = "下一段" if _mode == 3 else "下一帧"
	var text := "播放作业" if _frame == 0 else "继续播放"
	if _playing:
		text = "暂停"
	elif _at_end():
		text = "重新播放"
	_play.text = text
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BG)
	if _previews.is_empty() and _mode != 3:
		return
	match _mode:
		0: _draw_levels()
		1, 3: _draw_operation()
		2: _draw_retrofit()


func _draw_levels() -> void:
	var entry: Array = DATA.LEVELS[_selected]
	for index in 3:
		var x := 8 + 102 * index
		var card := Rect2(x, 54, 100, 102)
		_plate(card)
		_caption(Vector2(x + 9, 68), "等级 %d" % (index + 1), 10, AMBER)
		draw_rect(Rect2(x + 3, 73, 94, 67), WARM)
		_draw_centered(_previews[index], Vector2(x + 50, 107))
		_caption(Vector2(x + 9, 150), entry[2][index], 9)
	_caption(Vector2(8, 178), "同一比例对照建筑轮廓、接口和作业口", 9, MUTED)


func _draw_operation() -> void:
	var area := Rect2(8, 52, 201, 109)
	_plate(area)
	if _mode == 3:
		if _relocation_load:
			FACILITY_RELOCATION.paint(self, Vector2(11, 66), _site_time, _relocation_load)
		else:
			_site_art.paint(self, Vector2(11, 66), _site_time)
	else:
		_draw_operation_strip()
	_draw_operation_steps()


func _draw_operation_strip() -> void:
	_draw_operation_ground()
	var source := _previews[0]
	var frame_width := source.get_width() / float(FRAMES)
	var pixels := Vector2(frame_width, source.get_height())
	var rendered := _visible_pose()
	var art := Rect2(109 - pixels.x, 160 - pixels.y * 2.0, pixels.x * 2.0, pixels.y * 2.0)
	draw_texture_rect_region(source, art, Rect2(rendered * frame_width, 0, pixels.x, pixels.y))


func _draw_operation_steps() -> void:
	_plate(Rect2(216, 52, 96, 109))
	var labels: Array = _site_entries[_selected][1] if _mode == 3 else DATA.WORK[_selected][2]
	var gap := 16 if _mode == 3 else 19
	for index in labels.size():
		var y := 55 + index * gap if _mode == 3 else 58 + index * gap
		var color := MINT if index == _frame else MUTED
		if index == _frame:
			draw_rect(Rect2(219, y, 90, gap - 2), Color("#40616a"))
		draw_rect(Rect2(223, y + 6, 3, 3), color)
		_caption(Vector2(232, y + 12), labels[index], 9, color)
	if _mode == 3:
		draw_rect(Rect2(222, 154, 84, 2), EDGE)
		draw_rect(Rect2(222, 154, roundf(84 * _site_time / _site_art.END), 2), MINT)


func _draw_operation_ground() -> void:
	var is_power: bool = DATA.WORK[_selected][4]
	for i in 12:
		draw_texture(SAND if is_power else _backdrop, Vector2(13 + i * 16, 101))
		draw_texture(_backdrop, Vector2(13 + i * 16, 117))
		draw_texture(_backdrop, Vector2(13 + i * 16, 133))
		if not is_power:
			draw_texture(CURB, Vector2(13 + i * 16, 142))


func _visible_pose() -> int:
	return _running_frame if _frame == FRAMES - 1 and _loops_at_end() else _frame


func _draw_retrofit() -> void:
	for index in 2:
		var x := 8 + index * 154
		var card := Rect2(x, 54, 150, 104)
		_plate(card)
		_caption(Vector2(x + 10, 70), "改造前" if index == 0 else "改造后", 10, AMBER if index == 0 else MINT)
		draw_rect(Rect2(x + 4, 76, 142, 76), WARM)
		_draw_centered(_previews[index], Vector2(x + 75, 113))
	_caption(Vector2(10, 178), DATA.RETROFITS[_selected][2], 9, MUTED)


func _plate(area: Rect2) -> void:
	draw_rect(area, PANEL)
	draw_rect(area, EDGE, false)


func _draw_centered(texture: Texture2D, center: Vector2) -> void:
	draw_texture(texture, (center - texture.get_size() / 2.0).round())


func _caption(point: Vector2, message: String, font_size: int, color: Color = PAPER) -> void:
	draw_string(get_theme_default_font(), point, message, HORIZONTAL_ALIGNMENT_LEFT, -1,
			font_size, color)


func _return_to_catalog() -> void:
	get_tree().change_scene_to_file("res://scenes/art_review/world_asset_art_review.tscn")
