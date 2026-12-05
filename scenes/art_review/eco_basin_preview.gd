extends Node2D

const WATER_TILE_SOURCE := 11
const SURFACE_SHADER = preload("res://scenes/art_review/frontier_water_preview.gdshader")

var _stage := 0
var _time := 0.0
var _base_positions: Array[Vector2] = []
var _flow: ColorRect

@onready var _views: Array[Node2D] = [$Abandoned, $Cleared, $Planting, $Recovered]
@onready var _animals := $Recovered/Life.get_children()


func _ready() -> void:
	for animal: Sprite2D in _animals:
		_base_positions.append(animal.position)
	_add_water_surface()
	set_stage(0)


func _process(delta: float) -> void:
	_time += delta
	for index in _animals.size():
		var animal: Sprite2D = _animals[index]
		var phase := _time * 2.0 + index * 1.17
		animal.position = _base_positions[index] + Vector2(roundf(sin(phase) * 4.0), roundf(cos(phase) * 2.0))
		animal.frame = floori(_time * 5.0 + index) % 3


func set_stage(index: int) -> void:
	_stage = clampi(index, 0, _views.size() - 1)
	for view in _views.size():
		_views[view].visible = view == _stage
	_flow.visible = _stage >= 2
	set_process(_stage == 3)


func _add_water_surface() -> void:
	var ground: TileMapLayer = $Recovered/Terrain
	var extent := ground.get_used_rect().size
	var mask := Image.create_empty(extent.x, extent.y, false, Image.FORMAT_RGB8)
	for cell in ground.get_used_cells_by_id(WATER_TILE_SOURCE):
		mask.set_pixelv(cell, Color.RED)
	var pixel_extent := Vector2(extent * ground.tile_set.tile_size)
	var surface := ShaderMaterial.new()
	surface.shader = SURFACE_SHADER
	surface.set_shader_parameter(&"map_size", pixel_extent)
	surface.set_shader_parameter(&"terrain_mask", ImageTexture.create_from_image(mask))
	_flow = ColorRect.new()
	_flow.name = &"WaterFlow"
	_flow.size = pixel_extent
	_flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flow.material = surface
	add_child(_flow)
