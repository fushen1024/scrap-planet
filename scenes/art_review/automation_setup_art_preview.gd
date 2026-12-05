extends Control

signal exit_requested

const FIELD_ART := preload("res://scenes/art_review/automation_setup_art_canvas.gd")
const CRAFTING_ART := preload("res://scenes/art_review/collector_crafting_art_canvas.gd")
const ORIGIN := Vector2(8, 28)
const EDGE := Color("#587079")
const LIGHT := Color("#eee6cd")
const MUTED := Color("#bdcccd")
const NAMES: Array[String] = ["选址", "设施搭建", "设备部署", "划定作业区", "接通运输线", "试运行", "首箱入库"]
const DETAILS: Array[String] = [
	"标出返航泊位和仓储站的占地。",
	"基座铺好，泊位和仓储站逐层组装。",
	"采集机就位，停在泊位前待命。",
	"拖出范围框，确认后转为青绿。",
	"黄虚线预览，确认后点亮运输线。",
	"采集机预约废品，取货后返航卸料。",
	"货箱沿确认的路线进入仓储站。",
]
const CRAFTING_NAMES: Array[String] = ["选择图纸", "备料", "安装底盘", "装控制芯", "装壳与采集头", "通电自检", "成品离台"]
const CRAFTING_DETAILS: Array[String] = [
	"确认自动化采集器图纸。",
	"准备金属件、电路和驱动件。",
	"夹具抓起底盘，落在装配工位。",
	"将控制芯装到底盘上。",
	"合上机壳，再扣入前端采集头。",
	"上电扫描，指示灯按顺序亮起。",
	"整机驶离装配台，可查看部署作业。",
]

@export var start_with_crafting := false
@export var return_caption := "返回自动采集"

var _art: GDScript = FIELD_ART
var _names := NAMES
var _details := DETAILS
var _time := 0.0
var _stage := 0
var _playing := false
var _play: Button
var _previous: Button
var _next: Button
var _modes: Array[Button] = []


func _ready() -> void:
	for index in 2:
		var title := "制作采集器" if index == 0 else "部署与作业"
		var mode := _add_button("Mode%d" % index, title, Rect2(8 + index * 93, 4, 88, 20))
		mode.toggle_mode = true
		mode.pressed.connect(select_mode.bind(index))
		_modes.append(mode)
	_add_button("Return", return_caption, Rect2(235, 4, 77, 20)).pressed.connect(_return_to_phase_three)
	_play = _add_button("Play", "演示搭建", Rect2(8, 170, 84, 19))
	_play.pressed.connect(_toggle)
	_previous = _add_button("Previous", "上一段", Rect2(97, 170, 66, 19))
	_previous.pressed.connect(_step.bind(-1))
	_next = _add_button("Next", "下一段", Rect2(168, 170, 66, 19))
	_next.pressed.connect(_step.bind(1))
	_add_button("Replay", "重播", Rect2(239, 170, 73, 19)).pressed.connect(_restart)
	select_mode(0 if start_with_crafting else 1)


func select_mode(index: int) -> void:
	_art = CRAFTING_ART if index == 0 else FIELD_ART
	_names = CRAFTING_NAMES if index == 0 else NAMES
	_details = CRAFTING_DETAILS if index == 0 else DETAILS
	_time = 0.0
	_stage = 0
	_playing = false
	for option in _modes.size():
		_modes[option].set_pressed_no_signal(index == option)
	_refresh()


func _process(delta: float) -> void:
	var old_stage := _stage
	_time = minf(_time + delta, _art.END)
	_stage = _art.stage_at(_time)
	_playing = _time < _art.END
	if old_stage != _stage or not _playing:
		_refresh()
	else:
		queue_redraw()


func _step(direction: int) -> void:
	_stage = clampi(_stage + direction, 0, _names.size() - 1)
	_time = _art.INSPECTIONS[_stage]
	_playing = false
	_refresh()


func _toggle() -> void:
	if _time >= _art.END:
		_restart()
		return
	_playing = not _playing
	_refresh()


func _restart() -> void:
	_time = 0.0
	_stage = 0
	_playing = true
	_refresh()


func _refresh() -> void:
	set_process(_playing)
	_previous.disabled = _stage == 0
	_next.disabled = _stage == _names.size() - 1
	if _playing:
		_play.text = "暂停"
	elif _time == 0.0 or _time >= _art.END:
		_play.text = "演示制作" if _art == CRAFTING_ART else "演示搭建"
	else:
		_play.text = "继续播放"
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("#293642"))
	var font := get_theme_default_font()
	draw_rect(Rect2(ORIGIN - Vector2.ONE, _art.SIZE + Vector2(2, 2)), EDGE)
	_art.paint(self, ORIGIN, _time)
	draw_string(font, Vector2(8, 154), _names[_stage], HORIZONTAL_ALIGNMENT_LEFT, -1, 10, LIGHT)
	draw_string(font, Vector2(86, 154), _details[_stage], HORIZONTAL_ALIGNMENT_LEFT, -1, 9, MUTED)
	for index in _names.size():
		var color: Color = _art.MINT if index <= _stage else EDGE
		draw_rect(Rect2(8 + index * 44, 160, 40, 2), color)


func _add_button(id: String, caption: String, bounds: Rect2) -> Button:
	var button := Button.new()
	button.name = id
	button.text = caption
	button.add_theme_font_size_override(&"font_size", 9)
	add_child(button)
	button.position = bounds.position
	button.size = bounds.size
	return button


func _return_to_phase_three() -> void:
	if exit_requested.has_connections():
		exit_requested.emit()
		return
	var gallery := (load("res://scenes/art_review/phase_three_art_review.tscn") as PackedScene).instantiate()
	var tabs: TabContainer = gallery.get_node("ArtTabs")
	tabs.current_tab = tabs.get_tab_idx_from_control(tabs.get_node("AutomationCollectionSamples"))
	get_tree().change_scene_to_node(gallery)
