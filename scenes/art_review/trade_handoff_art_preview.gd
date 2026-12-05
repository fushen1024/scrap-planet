extends Control

signal exit_requested

const HANDOFF := preload("res://scenes/art_review/trade_handoff_canvas.gd")
const CHOICES := ["货运同盟", "园艺商会", "自动销售规则"]
const STEPS := [
	["货箱待交", "托起货箱", "放上传送带", "传送带运送", "到位停带", "夹爪拾取", "持稳货箱"],
	["运输箱闭合", "开箱取苗", "苗盘上带", "传送带运送", "到位停带", "夹爪拾取", "托稳苗盘"],
]
const RULE_NAMES := ["最低价格", "保留库存", "优先商人", "品质筛选"]
const RULES := [
	["最低价 20 星币", "报价 24 星币", "报价 18 星币", "达到最低价", "低于最低价"],
	["保留 6 件", "出售后剩余 8 件", "出售后剩余 4 件", "保留量充足", "保留量不足"],
	["优先园艺商会", "园艺商会有报价", "优先商人暂无报价", "优先报价已匹配", "优先报价待匹配"],
	["限稀有及以上", "物品品质 · 稀有", "物品品质 · 普通", "品质符合筛选", "品质低于要求"],
]
const ICONS := [
	preload("res://assets/ui/trade/minimum_price.png"),
	preload("res://assets/ui/trade/reserved_stock.png"),
	preload("res://assets/ui/trade/preferred_merchant.png"),
	preload("res://assets/ui/trade/quality_filter.png"),
]
const BG := Color("#293642")
const PANEL := Color("#324853")
const WELL := Color("#263943")
const EDGE := Color("#647e81")
const TEXT := Color("#e7dcc1")
const MUTED := Color("#b5c8c4")
const MINT := Color("#a0dbc4")
const AMBER := Color("#ecc089")
const ORIGIN := Vector2(8, 38)

var _section := 0
var _rule := 0
var _blocked := false
var _time := 0.0
var _stage := 0
var _playing := false
var _tabs: Array[Button] = []
var _rule_buttons: Array[Button] = []
var _play: Button
var _step: Button
var _replay: Button
var _pass: Button
var _hold: Button


func _ready() -> void:
	for index in CHOICES.size():
		var left := 8 + index * 72
		var width := 67 if index < 2 else 91
		var tab := _button("Tab%d" % index, CHOICES[index], Rect2(left, 5, width, 21))
		tab.toggle_mode = true
		tab.pressed.connect(select_section.bind(index))
		_tabs.append(tab)
	_button("Return", "返回贸易", Rect2(249, 5, 63, 21)).pressed.connect(_return_to_trade)
	for index in RULE_NAMES.size():
		var rule := _button("Rule%d" % index, RULE_NAMES[index], Rect2(8 + index * 77, 74, 73, 20))
		rule.toggle_mode = true
		rule.pressed.connect(_select_rule.bind(index))
		_rule_buttons.append(rule)
	_play = _button("Play", "播放交接", Rect2(8, 158, 98, 23))
	_play.pressed.connect(_toggle_play)
	_step = _button("Step", "下一段", Rect2(111, 158, 98, 23))
	_step.pressed.connect(_next_stage)
	_replay = _button("Replay", "重播", Rect2(214, 158, 98, 23))
	_replay.pressed.connect(_restart)
	_pass = _button("Allowed", "条件满足", Rect2(8, 157, 111, 23))
	_pass.toggle_mode = true
	_pass.pressed.connect(_select_example.bind(false))
	_hold = _button("Blocked", "触发限制", Rect2(123, 157, 111, 23))
	_hold.toggle_mode = true
	_hold.pressed.connect(_select_example.bind(true))
	select_section(0)


func select_section(index: int) -> void:
	_section = index
	for choice in _tabs.size():
		_tabs[choice].set_pressed_no_signal(index == choice)
	_time = 0.0
	_stage = 0
	_playing = false
	_refresh()


func _process(delta: float) -> void:
	if not _playing:
		return
	var previous := _stage
	_time = minf(_time + delta, HANDOFF.END)
	_stage = HANDOFF.stage_at(_time)
	_playing = _time < HANDOFF.END
	if previous != _stage or not _playing:
		_refresh()
	else:
		queue_redraw()


func _toggle_play() -> void:
	if not _playing and _time >= HANDOFF.END:
		_restart()
		return
	_playing = not _playing
	_refresh()


func _next_stage() -> void:
	_playing = false
	_stage = mini(_stage + 1, HANDOFF.INSPECTION.size() - 1)
	_time = HANDOFF.INSPECTION[_stage]
	_refresh()


func _restart() -> void:
	_time = 0.0
	_stage = 0
	_playing = true
	_refresh()


func _select_rule(index: int) -> void:
	_rule = index
	_select_example(false)


func _select_example(blocked: bool) -> void:
	_blocked = blocked
	_refresh()


func _refresh() -> void:
	var is_rules := _section == 2
	for button in [_play, _step, _replay]:
		button.visible = not is_rules
	for index in _rule_buttons.size():
		_rule_buttons[index].visible = is_rules
		_rule_buttons[index].set_pressed_no_signal(_rule == index)
	_pass.visible = is_rules
	_hold.visible = is_rules
	_pass.set_pressed_no_signal(not _blocked)
	_hold.set_pressed_no_signal(_blocked)
	_step.disabled = _stage >= HANDOFF.CUES.size() - 1
	if _playing:
		_play.text = "暂停"
	elif _time == 0.0 or _time >= HANDOFF.END:
		_play.text = "播放交接"
	else:
		_play.text = "继续播放"
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BG)
	if _section == 2:
		_draw_rules()
	else:
		_draw_handoff()


func _draw_handoff() -> void:
	draw_rect(Rect2(ORIGIN - Vector2.ONE, HANDOFF.SIZE + Vector2(2, 2)), EDGE)
	HANDOFF.paint(self, ORIGIN, _section, _time)
	_panel(Rect2(227, 37, 85, 106))
	var labels: Array = STEPS[_section]
	for index in labels.size():
		var y := 40 + index * 13
		var active := index == _stage
		var tone := MINT if active else MUTED
		if active:
			draw_rect(Rect2(229, y, 81, 12), Color("#40616a"))
		draw_rect(Rect2(234, y + 5, 3, 3), tone)
		_caption(labels[index], Vector2(244, y + 10), tone)
	draw_rect(Rect2(233, 136, 73, 2), EDGE)
	draw_rect(Rect2(233, 136, roundf(73 * _time / HANDOFF.END), 2), MINT)


func _draw_rules() -> void:
	for index in RULE_NAMES.size():
		var at := Vector2(8 + index * 77, 35)
		_panel(Rect2(at, Vector2(73, 36)))
		if index == _rule:
			draw_rect(Rect2(at + Vector2(1, 1), Vector2(71, 34)), Color("#426068"))
		draw_texture(ICONS[index], at + Vector2(24, 6))
	var example: Array = RULES[_rule]
	var tone := AMBER if _blocked else MINT
	_panel(Rect2(8, 102, 304, 45))
	draw_rect(Rect2(13, 107, 33, 34), WELL)
	draw_texture(ICONS[_rule], Vector2(18, 112))
	_caption(example[0], Vector2(54, 116), TEXT)
	_caption(example[2 if _blocked else 1], Vector2(54, 134), MUTED)
	draw_rect(Rect2(187, 110, 118, 28), WELL)
	draw_rect(Rect2(192, 121, 3, 3), tone)
	_caption(example[4 if _blocked else 3], Vector2(200, 127), tone)


func _panel(bounds: Rect2) -> void:
	draw_rect(bounds, PANEL)
	draw_rect(bounds, EDGE, false)


func _caption(message: String, at: Vector2, tint: Color) -> void:
	draw_string(get_theme_default_font(), at, message, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, tint)


func _button(id: String, label: String, bounds: Rect2) -> Button:
	var button := Button.new()
	button.name = id
	button.text = label
	button.add_theme_font_size_override("font_size", 9)
	add_child(button)
	button.position = bounds.position
	button.size = bounds.size
	return button


func _return_to_trade() -> void:
	if exit_requested.has_connections():
		exit_requested.emit()
	else:
		var gallery := (load("res://scenes/art_review/phase_five_art_review.tscn") as PackedScene).instantiate()
		var tabs: TabContainer = gallery.get_node("ArtTabs")
		tabs.current_tab = tabs.get_tab_idx_from_control(tabs.get_node("InterstellarTrade"))
		get_tree().change_scene_to_node(gallery)
