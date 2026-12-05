extends ColorRect

signal exit_requested

var _time := 0.0
var _mist: ShaderMaterial

@onready var _basin: Node2D = $BasinView/Artwork/Basin
@onready var _fog: ColorRect = $BasinView/Artwork/Basin/Fog
@onready var _toggle_button: Button = $FogToggle
@onready var _motion_button: Button = $Motion


func _ready() -> void:
	_basin.set_stage(3)
	_basin.set_process(false)
	_basin.get_node("WaterFlow").hide()
	var ground: TileMapLayer = _basin.get_node("Recovered/Terrain")
	_mist = _fog.material.duplicate() as ShaderMaterial
	_mist.set_shader_parameter(&"shoreline_mask", ImageTexture.create_from_image(_shoreline_image(ground)))
	_fog.material = _mist
	_toggle_button.pressed.connect(_toggle_fog)
	_motion_button.pressed.connect(_toggle_motion)
	$Replay.pressed.connect(_replay)
	$Return.pressed.connect(_return_to_recovery)


func _process(delta: float) -> void:
	_time += delta
	_mist.set_shader_parameter(&"mist_time", _time)


func _toggle_fog() -> void:
	_fog.visible = not _fog.visible
	_toggle_button.text = "隐藏薄雾" if _fog.visible else "显示薄雾"


func _toggle_motion() -> void:
	set_process(not is_processing())
	_motion_button.text = "暂停薄雾" if is_processing() else "继续薄雾"


func _replay() -> void:
	_time = 0.0
	_mist.set_shader_parameter(&"mist_time", _time)
	_fog.show()
	_toggle_button.text = "隐藏薄雾"
	set_process(true)
	_motion_button.text = "暂停薄雾"


func _shoreline_image(ground: TileMapLayer) -> Image:
	var tile_size := ground.tile_set.tile_size
	var water_source: int = _basin.WATER_TILE_SOURCE
	var bounds: Array[Vector2] = []
	for row in ground.get_used_rect().size.y:
		var left := int(_fog.size.x)
		var right := 0
		for column in ground.get_used_rect().size.x:
			if ground.get_cell_source_id(Vector2i(column, row)) == water_source:
				left = mini(left, column * tile_size.x)
				right = maxi(right, (column + 1) * tile_size.x)
		bounds.append(Vector2(left, right))

	var mask := Image.create_empty(int(_fog.size.x), int(_fog.size.y), false, Image.FORMAT_RGB8)
	for y in mask.get_height():
		var edges := bounds[floori(float(y) / tile_size.y)]
		if edges.x >= edges.y:
			continue
		var along := clampf((y + 0.5) / tile_size.y - 0.5, 0.0, bounds.size() - 1.0)
		var first := bounds[floori(along)]
		var next := bounds[ceili(along)]
		if first.x >= first.y:
			first = edges
		if next.x >= next.y:
			next = edges
		var drift_center := lerpf((first.x + first.y) * 0.5, (next.x + next.y) * 0.5, fposmod(along, 1.0))
		for x in range(maxi(0, int(edges.x) - 11), mini(mask.get_width(), int(edges.y) + 11)):
			var pixel := x + 0.5
			var distance_from_water := maxf(maxf(edges.x - pixel, pixel - edges.y), 0.0)
			var bank_distance := minf(absf(pixel - edges.x), absf(pixel - edges.y))
			var water := 1.0 - smoothstep(0.0, 3.0, distance_from_water)
			var bank := 1.0 - smoothstep(2.5, 11.0, bank_distance)
			var cross_channel := clampf(0.5 + (pixel - drift_center) / 96.0, 0.0, 1.0)
			mask.set_pixel(x, y, Color(water, bank, cross_channel))
	return mask


func _return_to_recovery() -> void:
	if exit_requested.has_connections():
		exit_requested.emit()
	else:
		get_tree().change_scene_to_file("res://scenes/art_review/phase_six_art_review.tscn")
