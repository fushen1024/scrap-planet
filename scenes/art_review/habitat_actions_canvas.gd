extends Control

signal cell_picked(cell: Vector2i)

const DATA = preload("res://scenes/art_review/habitat_actions_data.gd")
const FIELD = DATA.FIELD
const REED_PACK := preload("res://assets/flora/river_reed_pack.png")
const REED_SEEDS := preload("res://assets/flora/river_reed_loose.png")
const REED_GROWTH := preload("res://assets/flora/river_reed_growth.png")
const BED := preload("res://assets/ground/demo_seed_bed_dry.png")
const WET_BED := preload("res://assets/ground/demo_seed_bed_moist.png")
const ROBOT := preload("res://assets/robot/collector_east.png")
const KIT := preload("res://assets/equipment/purification_construction_kit.png")
const COAST_SAND := preload("res://assets/ground/sand_worn.png")
const COAST_GRAVEL := preload("res://assets/ground/sand_gravel.png")
const COAST_ROCK := preload("res://assets/props/basalt_rocks.png")
const COAST_WATER := preload("res://assets/ground/sea_base.png")
const COAST_SURFACE := preload("res://assets/ground/sea_detail.png")
const WADER_FLIGHT := preload("res://assets/wildlife/wetland_wader_flight.png")
const CRATES: Array[Texture2D] = [
	preload("res://assets/wildlife/release_transport_crate.png"),
	preload("res://assets/wildlife/release_water_crate.png"),
]
const STATION: Array[Texture2D] = [
	preload("res://assets/industry/river_purification_station.png"),
	preload("res://assets/industry/river_purification_station_side.png"),
]
const FOUNDATIONS := [
	preload("res://assets/industry/purification_foundation_horizontal.png"),
	preload("res://assets/industry/purification_foundation_vertical.png"),
]
const FRAMES := [
	preload("res://assets/industry/purification_frame_horizontal.png"),
	preload("res://assets/industry/purification_frame_vertical.png"),
]
const DIRECTIONS := [Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT, Vector2.UP]
const MINT := Color("#98e6bf")
const BLUE := Color("#88c6dd")
const AMBER := Color("#edc487")
const WARN := Color("#f29d83")
const INK := Color("#253744")

var _habitat := DATA.RIVER
var _water_cells: Array[Vector2i] = []
var _ground: Texture2D
var _variation: Texture2D
var _props: Array[Texture2D] = []
var _animals: Array[Texture2D] = []
var _traces: Array[Texture2D] = []
var _records: Array = []
var _preview: DATA.Placement
var _valid := true
var _clock := 0.0
var _hover := Vector2i(-1, -1)

@onready var _river_terrain: TileMapLayer = $"../BasinView/Artwork/Basin/Planting/Terrain"


func _ready() -> void:
	for entry: Array in DATA.ANIMALS:
		_animals.append(FIELD.texture("wildlife/" + entry[1]))
	for path in ["props/ruin_broken_wall", "props/weathered_crates", "waste/old_tire", "props/dry_scrub"]:
		_traces.append(FIELD.texture(path))
	mouse_exited.connect(_clear_hover)
	set_habitat(DATA.RIVER)


func set_habitat(habitat: int) -> void:
	_habitat = habitat
	if habitat != DATA.RIVER:
		_ground = FIELD.texture(FIELD.GROUNDS[habitat])
		_variation = FIELD.texture(FIELD.GROUND_DETAILS[habitat])
		_props.clear()
		for path: String in FIELD.HABITAT_PROPS[habitat]:
			_props.append(FIELD.texture(path))
	_water_cells.clear()
	for y in DATA.GRID.y:
		for x in DATA.GRID.x:
			var cell := Vector2i(x, y)
			if _water_at(cell):
				_water_cells.append(cell)
	queue_redraw()


func show_actions(records: Array, candidate: DATA.Placement, valid: bool, clock: float) -> void:
	_records = records
	_preview = candidate
	_valid = valid
	_clock = clock
	queue_redraw()


func surface_at(cell: Vector2i) -> DATA.Surface:
	if _water_at(cell):
		return DATA.Surface.WATER
	for dir: Vector2 in DIRECTIONS:
		if _water_at(cell + Vector2i(dir)):
			return DATA.Surface.BANK
	return DATA.Surface.GROUND


func _water_at(cell: Vector2i) -> bool:
	if not Rect2i(Vector2i.ZERO, DATA.GRID).has_point(cell):
		return false
	if _habitat == DATA.RIVER:
		return _river_terrain.get_cell_source_id(cell) == 11
	return _habitat == DATA.COAST and cell.x >= (13 if cell.y in [2, 3, 4] else 14)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_hover = Vector2i((event.position / DATA.CELL).floor())
		queue_redraw()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		cell_picked.emit(Vector2i((event.position / DATA.CELL).floor()))
		accept_event()
	elif event is InputEventScreenTouch and event.pressed:
		cell_picked.emit(Vector2i((event.position / DATA.CELL).floor()))
		accept_event()


func _clear_hover() -> void:
	_hover = Vector2i(-1, -1)
	queue_redraw()


func _draw() -> void:
	if _traces.is_empty():
		return
	if _habitat == DATA.RIVER:
		_draw_centered(_traces[0], Vector2(166, 92))
		_draw_centered(_traces[1], Vector2(40, 94))
		_draw_centered(_traces[2], Vector2(110, 108))
		_draw_centered(_traces[3], Vector2(39, 51))
	else:
		_draw_field()
	_draw_water()
	for record: DATA.Placement in _records:
		if record.habitat != _habitat:
			continue
		match record.activity:
			DATA.Activity.PLANT: _draw_plant(record)
			DATA.Activity.RELEASE: _draw_release(record)
			DATA.Activity.BUILD: _draw_building(record)
	if _preview != null:
		_draw_site()


func _draw_field() -> void:
	for y in DATA.GRID.y:
		for x in DATA.GRID.x:
			var cell := Vector2i(x, y)
			var detail := (x * 5 + y * 9) % 8 < 2
			var texture := _variation if detail else _ground
			if _water_at(cell):
				texture = COAST_SURFACE if detail else COAST_WATER
			elif _habitat == DATA.COAST:
				texture = COAST_GRAVEL if detail else COAST_SAND
			draw_texture(texture, Vector2(cell * DATA.CELL))
	if _habitat == DATA.COAST:
		_draw_centered(_props[0], Vector2(273, 38))
		_draw_centered(_props[1], Vector2(285, 102))
		_draw_centered(COAST_ROCK, Vector2(167, 42))
		_draw_centered(COAST_ROCK, Vector2(53, 94))
		for cell in _water_cells:
			if not _water_at(cell + Vector2i.LEFT):
				var edge := Vector2(cell * 16) + Vector2(2, 0)
				draw_polyline(PackedVector2Array([edge, edge + Vector2(-2, 5),
						edge + Vector2(1, 10), edge + Vector2(-1, 15)]), Color("#bbd0b1"))
		return
	for point in [Vector2(26, 46), Vector2(80, 107), Vector2(91, 53), Vector2(162, 102)]:
		_draw_centered(_props[0], point)
	for point in [Vector2(53, 105), Vector2(142, 53), Vector2(282, 87)]:
		_draw_centered(_props[1], point)


func _draw_water() -> void:
	for cell: Vector2i in _water_cells:
		if (cell.x + cell.y * 3) % 3 != 0:
			continue
		var tick := floori(_clock * 11.0 + cell.y * 3 + cell.x * 7)
		var at := Vector2(cell * 16) + Vector2(2 + tick % 8, 3 + floori(tick * 0.5) % 9)
		draw_line(at, at + Vector2(3, 0), Color("#97d1ce7f"))


func _draw_site() -> void:
	var site := _footprint_rect(_preview)
	var hover_center := Vector2(_hover * DATA.CELL) + Vector2(8, 8)
	if Rect2i(Vector2i.ZERO, DATA.GRID).has_point(_hover) and not site.has_point(hover_center):
		draw_rect(Rect2(Vector2(_hover * DATA.CELL), Vector2(16, 16)).grow(-1), Color("#e3e6af88"), false)
	var accent := MINT if _valid else WARN
	draw_rect(site, Color(accent, 0.29))
	draw_rect(site.grow(-0.5), accent, false)
	if _preview.activity == DATA.Activity.BUILD:
		_draw_station(_preview, site, 0.57)
		_draw_ports(_preview, site, false)
	elif _preview.activity == DATA.Activity.RELEASE:
		_draw_range(site.get_center(), accent)
	var p := site.position + Vector2(6, 6)
	draw_rect(Rect2(p - Vector2(5, 5), Vector2(10, 10)), INK)
	_mark(p, accent, _valid)


func _mark(at: Vector2, color: Color, valid: bool) -> void:
	if valid:
		draw_polyline(PackedVector2Array([at + Vector2(-3, 0), at + Vector2(-1, 2),
				at + Vector2(3, -2)]), color)
	else:
		draw_line(at - Vector2(3, 3), at + Vector2(3, 3), color)
		draw_line(at + Vector2(-3, 3), at + Vector2(3, -3), color)


func _draw_range(center: Vector2, line_color: Color) -> void:
	var inner := Color(line_color, 0.24)
	draw_circle(center, 18.0, inner, false, 1.0)
	for point in [Vector2(0, -18), Vector2(18, 0), Vector2(0, 18), Vector2(-18, 0)]:
		draw_rect(Rect2(center + point - Vector2.ONE, Vector2(2, 2)), line_color)


func _draw_plant(record: DATA.Placement) -> void:
	var center := _footprint_rect(record).get_center()
	var elapsed := record.elapsed
	_draw_centered(BED if elapsed < 0.68 else WET_BED, center)
	if elapsed < 0.68:
		_draw_centered(ROBOT, center + Vector2(-20, 2))
		var p := DATA.progress(0.12, 0.68, elapsed)
		var offset := Vector2(-17, -10).lerp(Vector2(0, -4), p)
		_draw_centered(REED_PACK if elapsed < 0.18 else REED_SEEDS, center + offset)
		return
	var stage := 0 if elapsed < 1.4 else 1 if elapsed < 1.95 else 2
	var reveal := lerpf(7.0, 24.0, DATA.progress(0.71, 1.11, elapsed))
	var cut := 0 if stage > 0 else 24 - roundi(reveal)
	if cut < 24:
		var origin := center + Vector2(-12, -16 + cut)
		draw_texture_rect_region(REED_GROWTH, Rect2(origin, Vector2(24, 24 - cut)),
				Rect2(stage * 24, cut, 24, 24 - cut))
	if elapsed >= 1.96:
		_ripple(center + Vector2(9, 4), _clock, MINT)


func _draw_release(record: DATA.Placement) -> void:
	var center := _footprint_rect(record).get_center()
	var entry: Array = DATA.ANIMALS[record.specimen]
	var age := record.elapsed
	var floating: bool = entry[4] == DATA.Surface.WATER
	var box := CRATES[1 if floating else 0]
	if age < 2.55:
		var offset := Vector2(-13, 7).lerp(Vector2(-5, 3), DATA.progress(0.0, 0.64, age))
		var gate := 0 if age < 0.66 else 1 if age < 1.05 else 2
		var rect := Rect2((center + offset - Vector2(12, 12)).round(), Vector2(24, 24))
		draw_texture_rect_region(box, rect, Rect2(gate * 24, 0, 24, 24))
	if age < 1.03:
		return
	var route := Vector2.RIGHT if center.x < 283 else Vector2.LEFT
	var motion: int = entry[5]
	if entry[4] == DATA.Surface.BANK and _water_at(record.cell + Vector2i.LEFT):
		route = Vector2.LEFT
	if motion == DATA.Motion.WADE or motion == DATA.Motion.SCUTTLE or (floating and _habitat == DATA.RIVER):
		route = Vector2.DOWN if center.y < 90 else Vector2.UP
	var completion := smoothstep(1.03, 2.8, age)
	var point := center + route * (3.0 + completion * 15.0)
	var movement := _clock * 4.5
	if age >= 2.8:
		point += Vector2(sin(movement * 0.64) * 4.0, sin(movement * 0.42) * 2.0)
	var flying_wader := motion == DATA.Motion.WADE and age < 1.97
	match motion:
		DATA.Motion.HOP:
			point.y -= absf(sin(movement * 1.7)) * (7.0 if age < 2.8 else 4.0)
		DATA.Motion.FLY:
			point.y -= 12.0 * completion + sin(movement) * 3.0
		DATA.Motion.SWIM:
			point.y += sin(movement * 0.8) * 3.0
		DATA.Motion.SCUTTLE:
			point.x += sin(movement * 2.0) * 3.0
		DATA.Motion.WADE:
			if flying_wader:
				point.y -= sin(DATA.progress(1.03, 1.97, age) * PI) * 12.0
	var shallow: bool = entry[4] == DATA.Surface.BANK
	if floating or (shallow and not flying_wader):
		_ripple(point + Vector2(0, 5), _clock, BLUE)
	var art := WADER_FLIGHT if flying_wader else _animals[record.specimen]
	var columns: int = 3 if flying_wader else entry[2]
	var pixels := Vector2(art.get_width() / float(columns), art.get_height())
	var frame := floori(_clock * 8.0) % columns
	point = point.clamp(pixels / 2.0, size - pixels / 2.0)
	draw_texture_rect_region(art, Rect2((point - pixels / 2.0).round(), pixels),
			Rect2(Vector2(frame * pixels.x, 0), pixels))


func _draw_building(record: DATA.Placement) -> void:
	var site := _footprint_rect(record)
	var aspect := record.direction % 2
	var age := record.elapsed
	var center := site.get_center()
	_draw_centered(FOUNDATIONS[aspect], center)
	if age < 0.46:
		var near := Vector2(-16, 4).lerp(Vector2.ZERO, DATA.progress(0.0, 0.46, age))
		_draw_centered(KIT, center + near)
	if age >= 0.82 and age < 1.96:
		_draw_centered(FRAMES[aspect], center)
		var work := floori(age * 19.0) % 14
		draw_rect(Rect2(center + Vector2(work - 7, -8 - work % 5), Vector2(2, 2)), AMBER)
	elif age >= 1.96:
		_draw_station(record, site, 1.0)
		_draw_ports(record, site, true)
		var lit := Color("#a5edb4") if floori(_clock * 3.0) % 3 != 0 else Color("#7aa084")
		draw_rect(Rect2(center + Vector2(1, -8), Vector2(3, 2)), lit)


func _draw_station(record: DATA.Placement, site: Rect2, opacity: float) -> void:
	var art := STATION[record.direction % 2]
	var available := site.size - Vector2(2, 2)
	var scale := minf(available.x / art.get_width(), available.y / art.get_height())
	var pixels := (art.get_size() * scale).round()
	var flip := 1.0 if record.direction < 2 else -1.0
	draw_set_transform(site.get_center(), 0.0, Vector2(flip, 1))
	draw_texture_rect(art, Rect2((-pixels / 2.0).round(), pixels), false, Color(1, 1, 1, opacity))
	draw_set_transform(Vector2.ZERO)


func _draw_ports(record: DATA.Placement, site: Rect2, running: bool) -> void:
	var direction: Vector2 = DIRECTIONS[record.direction]
	var reach := absf(direction.dot(site.size / 2.0))
	var pivot := site.get_center().round()
	for side: float in [-1.0, 1.0]:
		var port := pivot + side * direction * (reach - 2.0)
		var tint := BLUE if side < 0 else MINT
		if not running:
			draw_rect(Rect2(port - Vector2(2, 2), Vector2(4, 4)), tint)
			draw_line(port, port + side * direction * 6, tint)
		else:
			for index in 3:
				var offset := fposmod(_clock * 18 + index * 4, 12)
				if side < 0:
					offset = 12.0 - offset
				draw_line(port + side * direction * offset,
						port + side * direction * (offset + 2), tint)


func _ripple(point: Vector2, clock: float, tint: Color) -> void:
	var width := float(floori(clock * 10.0) % 6 + 3)
	var center := point.round()
	draw_line(center + Vector2(-width, 1), center + Vector2(-2, 1), tint)
	draw_line(center + Vector2(2, 1), center + Vector2(width, 1), tint)


func _footprint_rect(record: DATA.Placement) -> Rect2:
	return Rect2(Vector2(record.cell * DATA.CELL),
			Vector2(DATA.footprint(record.activity, record.direction) * DATA.CELL))


func _draw_centered(art: Texture2D, center: Vector2) -> void:
	draw_texture(art, (center - art.get_size() / 2.0).round())
