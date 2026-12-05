extends ColorRect

enum PreviewState { PROCESSING, OUTPUT_FULL, RESUMED }

const START_FRACTION := 0.56
const FILL_SECONDS := 4.0
const BATCH_HOLD_SECONDS := 0.8
const WARNING_CYCLE_SECONDS := 1.2
const WARNING_LIT_SECONDS := 0.75
const PROGRESS_COLORS := [Color("#edb467"), Color("#bb7463"), Color("#93dac3")]
const OUTPUT_SAMPLES := [Vector3i(4, 2, 2), Vector3i(6, 3, 3), Vector3i(4, 2, 2)]

var _state := PreviewState.PROCESSING
var _batch_elapsed := 0.0
var _warning_elapsed := 0.0

@onready var _belt: AnimatedSprite2D = $SortingBelt
@onready var _lamp: Sprite2D = $StatusLamp
@onready var _progress_track: ColorRect = $ProgressTrack
@onready var _progress_fill: ColorRect = $ProgressFill
@onready var _progress_amount: Label = $ProgressAmount
@onready var _output_capacity: Label = $OutputBin/Capacity
@onready var _output_units: Array[Label] = [$OutputBin/Units0, $OutputBin/Units1, $OutputBin/Units2]


func _ready() -> void:
	$ProcessingButton.pressed.connect(_show_state.bind(PreviewState.PROCESSING))
	$OutputFullButton.pressed.connect(_show_state.bind(PreviewState.OUTPUT_FULL))
	$ResumeButton.pressed.connect(_show_state.bind(PreviewState.RESUMED))
	_show_state(PreviewState.PROCESSING)
	_draw_progress()


func _process(delta: float) -> void:
	if _state == PreviewState.OUTPUT_FULL:
		_warning_elapsed = fposmod(_warning_elapsed + delta, WARNING_CYCLE_SECONDS)
		_lamp.frame = 1 if _warning_elapsed < WARNING_LIT_SECONDS else 3
		return

	_batch_elapsed = fposmod(_batch_elapsed + delta, FILL_SECONDS + BATCH_HOLD_SECONDS)
	_draw_progress()


func _show_state(next_state: PreviewState) -> void:
	_state = next_state
	_warning_elapsed = 0.0
	_lamp.frame = _state
	_progress_fill.color = PROGRESS_COLORS[_state]

	var output: Vector3i = OUTPUT_SAMPLES[_state]
	_output_capacity.text = "%d / 12" % (output.x + output.y + output.z)
	for index in _output_units.size():
		_output_units[index].text = str(output[index])

	if _state == PreviewState.OUTPUT_FULL:
		_belt.pause()
	else:
		_belt.play()


func _draw_progress() -> void:
	var batch_fraction := minf(_batch_elapsed / FILL_SECONDS, 1.0)
	var displayed_fraction := lerpf(START_FRACTION, 1.0, batch_fraction)
	_progress_fill.size.x = roundi((_progress_track.size.x - 2.0) * displayed_fraction)
	_progress_amount.text = "%d%%" % roundi(displayed_fraction * 100.0)
