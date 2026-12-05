extends Control

const DATA = preload("res://scenes/art_review/habitat_actions_data.gd")
const CANVAS = preload("res://scenes/art_review/habitat_actions_canvas.gd")
const REED_ICON := preload("res://assets/flora/river_reed_pack.png")
const KIT_ICON := preload("res://assets/equipment/purification_construction_kit.png")
const CONDITIONS := ["河岸潮湿地", "浅水岸", "保留岸线"]
const CONFIRM_LABELS := ["确认落种", "确认放归", "确认建造"]
const READY := Color("#a0dbb6")
const BLOCKED := Color("#ef9d87")
const WARM := Color("#ebc184")

var _activity := DATA.Activity.PLANT
var _species := 0
var _habitat := DATA.RIVER
var _paused := false
var _clock := 0.0
var _candidate: DATA.Placement
var _records: Dictionary[int, DATA.Placement] = {}
var _editing := true
var _problem := ""

@onready var _map: CANVAS = $Map
@onready var _basin = $BasinView/Artwork/Basin
@onready var _species_menu: OptionButton = $Species
@onready var _confirm: Button = $Confirm
@onready var _rotate: Button = $Rotate
@onready var _pause: Button = $Pause
@onready var _next: Button = $Next
@onready var _replay: Button = $Replay
@onready var _headline: Label = $Headline
@onready var _stage_label: Label = $Stage
@onready var _status: Label = $Status
@onready var _progress: ColorRect = $Progress/Fill


func _ready() -> void:
	_basin.set_stage(2)
	_basin.get_node("WaterFlow").hide()
	_basin.get_node("Planting/RecoveryProps").hide()
	for index in DATA.TITLES.size():
		get_node("Mode%d" % index).pressed.connect(_choose_activity.bind(index))
	for animal: Array in DATA.ANIMALS:
		_species_menu.add_item(animal[0])
	_species_menu.item_selected.connect(_choose_species)
	_confirm.pressed.connect(_confirm_site)
	_rotate.pressed.connect(_rotate_site)
	_pause.pressed.connect(_toggle_pause)
	_next.pressed.connect(_step)
	_replay.pressed.connect(_restart)
	$Return.pressed.connect(_return_to_review)
	_map.cell_picked.connect(_choose_cell)
	_choose_activity(DATA.Activity.PLANT)


func _process(delta: float) -> void:
	if _paused or not is_visible_in_tree():
		return
	_clock += delta
	var record := _active_record()
	if record != null and not _editing:
		record.elapsed = minf(record.elapsed + delta, _duration())
	_update_review()


func _choose_activity(activity: DATA.Activity) -> void:
	_activity = activity
	for index in DATA.TITLES.size():
		get_node("Mode%d" % index).set_pressed_no_signal(_activity == index)
	_species_menu.visible = _activity == DATA.Activity.RELEASE
	_headline.visible = not _species_menu.visible
	_headline.text = DATA.SUBJECTS[_activity]
	$SubjectIcon.visible = _headline.visible
	$SubjectIcon.texture = KIT_ICON if _activity == DATA.Activity.BUILD else REED_ICON
	_rotate.visible = _activity == DATA.Activity.BUILD
	_confirm.text = CONFIRM_LABELS[_activity]
	_prepare_candidate()


func _choose_species(index: int) -> void:
	_species = index
	_species_menu.select(index)
	_prepare_candidate()


func _prepare_candidate() -> void:
	var former := _active_record()
	var anchor := Vector2i(11, 3)
	var turn := 0
	var habitat := DATA.RIVER
	if _activity == DATA.Activity.RELEASE:
		var animal: Array = DATA.ANIMALS[_species]
		anchor = animal[6]
		habitat = animal[3]
	elif _activity == DATA.Activity.BUILD:
		anchor = Vector2i(10, 0)
		turn = 2
	if former != null:
		anchor = former.cell
		turn = former.direction
	if habitat != _habitat:
		_habitat = habitat
		$BasinView.visible = _habitat == DATA.RIVER
		_map.set_habitat(_habitat)
	_candidate = DATA.Placement.new(_activity, _species, _habitat, anchor, turn)
	_editing = former == null
	_check_site()


func _active_key() -> int:
	return 100 + _species if _activity == DATA.Activity.RELEASE else int(_activity)


func _active_record() -> DATA.Placement:
	return _records.get(_active_key())


func _choose_cell(cell: Vector2i) -> void:
	var record := _active_record()
	if record != null and not _editing and record.elapsed < _duration():
		return
	_editing = true
	_candidate.cell = cell
	_check_site()


func _rotate_site() -> void:
	_editing = true
	_candidate.direction = (_candidate.direction + 1) % 4
	_check_site()


func _check_site() -> void:
	var footprint := DATA.footprint(_activity, _candidate.direction)
	var area := Rect2i(_candidate.cell, footprint)
	_problem = _site_problem(area)
	_update_review()


func _site_problem(area: Rect2i) -> String:
	if not Rect2i(Vector2i.ZERO, DATA.GRID).encloses(area):
		return "超出地图边界"
	var obstacles := DATA.LANDMARKS if _habitat == DATA.RIVER else DATA.FIELD_BLOCKERS
	for obstacle: Rect2i in obstacles:
		if obstacle.intersects(area):
			return "旧设施占用" if _habitat == DATA.RIVER else "地表道具占用"
	for key: int in _records:
		var other: DATA.Placement = _records[key]
		if key == _active_key() or other.habitat != _habitat:
			continue
		if Rect2i(other.cell, DATA.footprint(other.activity, other.direction)).intersects(area):
			return "已有摆放占用"
	var touches_bank := false
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var surface := _map.surface_at(Vector2i(x, y))
			touches_bank = touches_bank or surface == DATA.Surface.BANK
			if _activity == DATA.Activity.BUILD and not touches_bank:
				for offset: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
					if _map.surface_at(Vector2i(x, y) + offset) == DATA.Surface.BANK:
						touches_bank = true
						break
			match _activity:
				DATA.Activity.PLANT:
					if surface != DATA.Surface.BANK:
						return "芦苇需要潮湿岸边"
				DATA.Activity.RELEASE:
					if surface != DATA.ANIMALS[_species][4]:
						return "需要" + str(DATA.ANIMALS[_species][7])
				DATA.Activity.BUILD:
					if surface == DATA.Surface.WATER:
						return "净水站占地须在岸上"
	if _activity == DATA.Activity.BUILD and not touches_bank:
		return "净水站需要靠近河岸"
	return ""


func _confirm_site() -> void:
	if not _editing or not _problem.is_empty():
		return
	_records[_active_key()] = DATA.Placement.new(_activity, _species, _habitat,
			_candidate.cell, _candidate.direction)
	_editing = false
	_paused = false
	_update_review()


func _toggle_pause() -> void:
	_paused = not _paused
	_update_review()


func _step() -> void:
	var record := _active_record()
	if record == null or _editing:
		return
	var next := DATA.phase(_activity, record.elapsed) + 1
	record.elapsed = DATA.STAGE_TIMES[_activity][next]
	_paused = true
	_update_review()


func _restart() -> void:
	var record := _active_record()
	if record != null:
		record.elapsed = 0.0
		_editing = false
		_paused = false
		_update_review()


func _duration() -> float:
	return DATA.STAGE_TIMES[_activity][3]


func _update_review() -> void:
	var record := _active_record()
	var playing := record != null and not _editing and record.elapsed < _duration()
	_confirm.disabled = not _editing or not _problem.is_empty()
	_rotate.disabled = not _editing
	_pause.text = "继续" if _paused else "暂停"
	_next.disabled = not playing
	_replay.disabled = record == null
	var valid := _problem.is_empty()
	if _editing:
		_stage_label.text = "✓ 可放置" if valid else "× 位置不适合"
		_stage_label.modulate = READY if valid else BLOCKED
		_status.text = _selection_hint() if valid else _problem
		_progress.size.x = 0.0
	else:
		var phase := DATA.phase(_activity, record.elapsed)
		_stage_label.text = DATA.STAGE_NAMES[_activity][phase]
		_stage_label.modulate = WARM if playing else READY
		_status.text = "点击地图可重选" if not playing else "已暂停" if _paused else "演示进行中"
		_progress.size.x = roundf(record.elapsed / _duration() * 304)
	_map.show_actions(_records.values(), _candidate if _editing else null, valid, _clock)


func _selection_hint() -> String:
	if _activity == DATA.Activity.BUILD:
		return "点击选址 · 蓝进水，绿出水"
	if _activity == DATA.Activity.RELEASE:
		return "点击选址 · " + str(DATA.ANIMALS[_species][7])
	return "点击选址 · " + CONDITIONS[_activity]


func _return_to_review() -> void:
	get_tree().change_scene_to_file("res://scenes/art_review/phase_six_art_review.tscn")
