extends ColorRect

@onready var _current_revision: Label = $RunningBatch/Revision
@onready var _next_revision: Label = $NextBatch/Revision
@onready var _batch_animation: AnimationPlayer = $PreviewAnimation
@onready var _progress_track: ColorRect = $ProgressTrack
@onready var _progress_fill: ColorRect = $AssemblyFill
@onready var _progress_amount: Label = $ProgressAmount


func _ready() -> void:
	$VersionOneButton.pressed.connect(_queue_revision.bind("V1"))
	$VersionTwoButton.pressed.connect(_queue_revision.bind("V2"))
	$AdvanceBatchButton.pressed.connect(_advance_preview_batch)
	_progress_fill.resized.connect(_sync_progress_amount)
	_progress_track.resized.connect(_sync_progress_amount)
	_sync_progress_amount()


func _queue_revision(revision: String) -> void:
	_next_revision.text = revision


func _advance_preview_batch() -> void:
	_current_revision.text = _next_revision.text
	_batch_animation.seek(0.0, true)


func _sync_progress_amount() -> void:
	var inner_width := maxf(_progress_track.size.x - 2.0, 1.0)
	var fraction := clampf(_progress_fill.size.x / inner_width, 0.0, 1.0)
	_progress_amount.text = "%d%%" % roundi(fraction * 100.0)
