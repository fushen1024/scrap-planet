extends Node2D

signal form_changed(form_name: String)

enum Form { LAND, SAND, FLOAT, DIVE }

const FORM_NAMES := ["陆地履带", "沙地底盘", "水面浮航", "近海潜水"]
const FORM_TEXTURES: Array[Texture2D] = [
	preload("res://assets/robot/collector_east.png"),
	preload("res://assets/robot/collector_sand_east.png"),
	preload("res://assets/robot/collector_float_east.png"),
	preload("res://assets/robot/collector_dive_east.png"),
]
const TRAIL_TEXTURES: Array[Texture2D] = [
	null,
	preload("res://assets/effects/sand_track_stamp.png"),
	preload("res://assets/effects/float_wake_stamp.png"),
	preload("res://assets/effects/dive_bubble_stamp.png"),
]
const TRAIL_INTERVALS := [0.0, 9.0, 12.0, 15.0]
const TRAIL_DURATIONS := [0.0, 0.95, 0.49, 0.67]

var _terrain_mask: Image
var _tile_size: Vector2i
var _form := Form.LAND
var _last_mark := Vector2.ZERO
var _last_position := Vector2.ZERO

@onready var _west: TileMapLayer = $"../FrontierWorldSamples/WestChunk"
@onready var _east: TileMapLayer = $"../FrontierWorldSamples/EastChunk"
@onready var _water: ColorRect = $Water
@onready var _rain: ColorRect = $Rain
@onready var _robot: Sprite2D = $TerrainRobot
@onready var _trail: Node2D = $TerrainTrail


func _ready() -> void:
	_tile_size = _west.tile_set.tile_size
	var map := _west.get_used_rect().merge(_east.get_used_rect())
	_terrain_mask = Image.create_empty(map.size.x, map.size.y, false, Image.FORMAT_RGB8)
	_stamp_terrain(_west)
	_stamp_terrain(_east)
	var mask_texture := ImageTexture.create_from_image(_terrain_mask)
	var map_size := Vector2(map.size * _tile_size)
	for surface in [_water, _rain]:
		surface.size = map_size
		var surface_material := surface.material as ShaderMaterial
		surface_material.set_shader_parameter(&"map_size", map_size)
		surface_material.set_shader_parameter(&"terrain_mask", mask_texture)
	_last_position = _robot.position
	_last_mark = _last_position


func _process(_delta: float) -> void:
	var point := _robot.position
	if point == _last_position:
		return
	var next_form := _form_for_tile(Vector2i(point) / _tile_size)
	if next_form != _form:
		_set_form(next_form)
		_last_mark = point
	if point.distance_to(_last_position) > 26.0:
		# The preview jumps when the tour loops or is scrubbed.
		for mark in _trail.get_children():
			mark.queue_free()
		_last_mark = point
	_last_position = point
	if _form != Form.LAND and point.distance_to(_last_mark) >= TRAIL_INTERVALS[_form]:
		_leave_mark(point)
		_last_mark = point


func set_raining(raining: bool) -> void:
	_rain.visible = raining
	var water_material := _water.material as ShaderMaterial
	water_material.set_shader_parameter(&"rain_splashes", raining)


func _stamp_terrain(layer: TileMapLayer) -> void:
	for cell in layer.get_used_cells_by_id(4) + layer.get_used_cells_by_id(5):
		_terrain_mask.set_pixelv(cell, Color.BLUE)
	for cell in layer.get_used_cells_by_id(8) + layer.get_used_cells_by_id(9):
		_terrain_mask.set_pixelv(cell, Color.RED)
	for cell in layer.get_used_cells_by_id(10) + layer.get_used_cells_by_id(11):
		_terrain_mask.set_pixelv(cell, Color(0.0, 1.0, 0.0))


func _form_for_tile(cell: Vector2i) -> Form:
	var terrain := _terrain_mask.get_pixelv(cell)
	if terrain.r > 0.5:
		return Form.FLOAT
	if terrain.g > 0.5:
		return Form.DIVE
	if terrain.b > 0.5:
		return Form.SAND
	return Form.LAND


func _set_form(next_form: Form) -> void:
	if next_form == _form:
		return
	_form = next_form
	_robot.texture = FORM_TEXTURES[_form]
	form_changed.emit(FORM_NAMES[_form])


func _leave_mark(point: Vector2) -> void:
	var mark := Sprite2D.new()
	mark.texture = TRAIL_TEXTURES[_form]
	var trail_offset := -12.0 if _form == Form.FLOAT else -7.0
	mark.position = point.round() + Vector2(trail_offset, 1.0)
	_trail.add_child(mark)
	var fade := mark.create_tween().set_parallel()
	fade.tween_property(mark, "modulate:a", 0.0, TRAIL_DURATIONS[_form]).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	if _form == Form.DIVE:
		fade.tween_property(mark, "position:y", mark.position.y - 7.0, TRAIL_DURATIONS[_form])
	fade.chain().tween_callback(mark.queue_free)
