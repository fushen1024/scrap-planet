extends RefCounted

const TILES := preload("res://assets/ground/waterways/waterway_tiles.tres")
const DETAILS := preload("res://assets/ground/waterways/shore_details.png")
const ALGAE := preload("res://assets/flora/lake_algae_bed.png")
const KELP := preload("res://assets/flora/kelp_sway.png")
const CATTAILS := preload("res://assets/props/river_reeds.png")
const CELL := 16
const GRID := Vector2i(19, 7)
const SIZE := GRID * CELL
const STAMP := Vector2(24, 24)
const PATCHES := [
	[Vector2(86, 67), Vector2(106, 76), Vector2(125, 68), Vector2(147, 74),
		Vector2(177, 71), Vector2(196, 74), Vector2(212, 63), Vector2(189, 87), Vector2(164, 55)],
	[],
	[Vector2(139, 79), Vector2(155, 95), Vector2(173, 76), Vector2(184, 94),
		Vector2(205, 80), Vector2(220, 64), Vector2(237, 82), Vector2(251, 95), Vector2(268, 77)],
]

var _banks: Array[PackedVector2Array] = [
	PackedVector2Array([Vector2(42, 54), Vector2(63, 31), Vector2(99, 17), Vector2(124, 24),
		Vector2(151, 12), Vector2(198, 14), Vector2(217, 28), Vector2(249, 25), Vector2(269, 53),
		Vector2(257, 79), Vector2(228, 83), Vector2(209, 100), Vector2(164, 100),
		Vector2(145, 88), Vector2(103, 97), Vector2(73, 88), Vector2(49, 76)]),
	PackedVector2Array([Vector2(-20, 42), Vector2(25, 43), Vector2(56, 24), Vector2(94, 20),
		Vector2(122, 40), Vector2(162, 43), Vector2(179, 31), Vector2(216, 25), Vector2(249, -12),
		Vector2(324, -12), Vector2(324, 124), Vector2(217, 124), Vector2(197, 98),
		Vector2(175, 82), Vector2(141, 89), Vector2(109, 73), Vector2(79, 58),
		Vector2(52, 64), Vector2(30, 82), Vector2(-20, 78)]),
	PackedVector2Array([Vector2(182, -13), Vector2(169, 19), Vector2(145, 34), Vector2(130, 32),
		Vector2(110, 50), Vector2(114, 63), Vector2(95, 77), Vector2(68, 82), Vector2(47, 101),
		Vector2(38, 123), Vector2(322, 123), Vector2(322, -13)]),
]
var _masks: Array[PackedByteArray] = []
var _surf := PackedVector2Array()


func _init() -> void:
	for bank in _banks:
		var masks := PackedByteArray()
		for y in GRID.y:
			for x in GRID.x:
				var mask := 0
				for corner in 4:
					var p := Vector2(x + (corner & 1), y + (corner >> 1)) * CELL
					if not Geometry2D.is_point_in_polygon(p, bank):
						mask |= 1 << corner
				masks.append(mask)
		_masks.append(masks)
	for y in range(4, SIZE.y - 3, 3):
		for x in range(40, 200):
			var point := Vector2(x, y)
			if _in_water(2, point):
				_surf.append(point)
				break


func paint(canvas: CanvasItem, origin: Vector2, area: int, stage: int, underwater: bool, time: float) -> void:
	var row := 0
	if area > 0 and stage > 0:
		row = 4
	if underwater:
		row = 8
	_draw_ground(canvas, origin, area, row, underwater)
	match area:
		0: _draw_lake(canvas, origin, stage, time)
		1: _draw_estuary(canvas, origin, stage, time)
		2: _draw_coast(canvas, origin, stage, underwater, time)
	_draw_current(canvas, origin, area, time, underwater)


func _draw_ground(canvas: CanvasItem, origin: Vector2, area: int, row: int, underwater: bool) -> void:
	var source := TILES.get_source(area) as TileSetAtlasSource
	var bottom := TILES.get_source(3) as TileSetAtlasSource
	for y in GRID.y:
		for x in GRID.x:
			var mask := _masks[area][y * GRID.x + x]
			var variation := (x * 23 + y * 11 + x * y * 7) % 4
			var position := origin + Vector2(x, y) * CELL
			var atlas := Vector2i(mask, row + variation)
			if underwater and mask == 0:
				var seabed := Vector2i((x * 23 + y * 11 + x * y * 7) % 8, 0)
				canvas.draw_texture_rect_region(bottom.texture, Rect2(position, Vector2(CELL, CELL)),
						bottom.get_tile_texture_region(seabed))
			else:
				canvas.draw_texture_rect_region(source.texture, Rect2(position, Vector2(CELL, CELL)),
						source.get_tile_texture_region(atlas))


func _draw_lake(canvas: CanvasItem, origin: Vector2, stage: int, time: float) -> void:
	_stamp(canvas, origin + Vector2(90, 19), DETAILS, 1)
	_stamp(canvas, origin + Vector2(37, 41), DETAILS, 2)
	_stamp(canvas, origin + Vector2(14, 70), DETAILS, 5)
	_stamp(canvas, origin + Vector2(247, 62), DETAILS, 2)
	_stamp(canvas, origin + Vector2(263, 82), DETAILS, 5)
	_stamp(canvas, origin + Vector2(157, 2), DETAILS, 5)
	_stamp(canvas, origin + Vector2(224, 19), DETAILS, 5)
	_stamp(canvas, origin + Vector2(80, 86), DETAILS, 5)
	_stamp(canvas, origin + Vector2(183, 86), DETAILS, 5)
	canvas.draw_texture(CATTAILS, origin + Vector2(123, 74))
	canvas.draw_texture(CATTAILS, origin + Vector2(219, 73))
	var count := 5 if stage == 0 else PATCHES[0].size()
	for index in count:
		_plant(canvas, origin, PATCHES[0][index], ALGAE, stage, time, index)


func _draw_estuary(canvas: CanvasItem, origin: Vector2, stage: int, time: float) -> void:
	# The fan and scattered sandbars follow the widened part of the channel.
	var fan_color := Color("#a59a70") if stage == 0 else Color("#b3ac80")
	var opacity := [0.84, 0.52, 0.27]
	var fan := PackedVector2Array([
		origin + Vector2(140, 57), origin + Vector2(161, 54), origin + Vector2(185, 50),
		origin + Vector2(211, 42), origin + Vector2(237, 49), origin + Vector2(247, 54),
		origin + Vector2(231, 59), origin + Vector2(199, 60), origin + Vector2(187, 66),
		origin + Vector2(160, 65),
	])
	canvas.draw_colored_polygon(fan, Color(fan_color, opacity[stage]))
	for i in 9:
		var point := Vector2(158 + i * 8, 59 - roundf(i * 0.85))
		canvas.draw_rect(Rect2(origin + point, Vector2(5 + i % 3, 1)), Color("#dcc295", opacity[stage] * 0.65))
	var bar := PackedVector2Array([
		origin + Vector2(173, 76), origin + Vector2(195, 68), origin + Vector2(219, 68),
		origin + Vector2(229, 73), origin + Vector2(217, 77), origin + Vector2(201, 75),
		origin + Vector2(183, 80),
	])
	canvas.draw_colored_polygon(bar, Color("#c0b081", 0.72))
	for index in 6:
		var point := Vector2(192 + index * 7 + fposmod(time * 3 + index * 2, 6.0), 55 + index % 3).round()
		canvas.draw_rect(Rect2(origin + point, Vector2(3, 1)), Color("#e0c693", 0.7))
	_stamp(canvas, origin + Vector2(18, 23), DETAILS, 0)
	_stamp(canvas, origin + Vector2(79, 57), DETAILS, 2)
	_stamp(canvas, origin + Vector2(116, 78), DETAILS, 5)
	_stamp(canvas, origin + Vector2(213, 10), DETAILS, 5)
	_stamp(canvas, origin + Vector2(197, 86), DETAILS, 7)
	if stage == 0:
		_stamp(canvas, origin + Vector2(84, 23), DETAILS, 6)
		_stamp(canvas, origin + Vector2(133, 47), DETAILS, 6)


func _draw_coast(canvas: CanvasItem, origin: Vector2, stage: int, underwater: bool, time: float) -> void:
	_stamp(canvas, origin + Vector2(118, 8), DETAILS, 1)
	_stamp(canvas, origin + Vector2(103, 12), DETAILS, 7)
	_stamp(canvas, origin + Vector2(72, 52), DETAILS, 0)
	_stamp(canvas, origin + Vector2(25, 55), DETAILS, 2)
	_stamp(canvas, origin + Vector2(39, 65), DETAILS, 5)
	if stage == 0:
		for i in 4:
			var size := Vector2(76 - i * 7, 21 - i * 3)
			var p := Vector2(111 + i * 27, 54 - i * 9)
			_draw_slick(canvas, origin + p, size, i)
		for point: Vector2 in [Vector2(134, 47), Vector2(149, 63), Vector2(117, 70), Vector2(199, 51), Vector2(209, 76)]:
			_stamp(canvas, origin + point, DETAILS, 6)
	if underwater:
		for point: Vector2 in [Vector2(157, 33), Vector2(178, 51), Vector2(228, 40), Vector2(266, 48),
				Vector2(121, 88), Vector2(207, 89), Vector2(266, 83)]:
			_stamp(canvas, origin + point, DETAILS, 4 if point.x > 195 else 3)
	if stage > 0:
		var count := 3 if stage == 1 else PATCHES[2].size()
		var row := 0 if stage == 1 else 1
		var opacity := 1.0 if underwater else 0.52
		for index in count:
			_plant(canvas, origin, PATCHES[2][index], KELP, row, time, index, opacity)
	if not underwater:
		_draw_surf(canvas, origin, time)


func _draw_slick(canvas: CanvasItem, origin: Vector2, size: Vector2, index: int) -> void:
	var shape := PackedVector2Array()
	for fraction: Vector2 in [Vector2(0, 0.3), Vector2(0.21, 0.11), Vector2(0.48, 0.19),
			Vector2(0.79, 0), Vector2(1, 0.18), Vector2(0.84, 0.45),
			Vector2(0.99, 0.60), Vector2(0.61, 0.78), Vector2(0.30, 0.88), Vector2(0.07, 1)]:
		shape.append(origin + (fraction * size).round())
	canvas.draw_colored_polygon(shape, Color("#413c50", 0.58))
	for i in 4:
		var point := origin + Vector2(10 + i * 11, 4 + (i + index) % 3)
		canvas.draw_rect(Rect2(point, Vector2(6, 1)), Color("#aa967e", 0.45))


func _draw_surf(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	for index in _surf.size():
		var pulse := fposmod(time * 0.7 - index * 0.045, 1.0)
		var p := _surf[index] + Vector2(roundf((1.0 - pulse) * 7.0), 0)
		var alpha := sin(pulse * PI) * 0.56
		canvas.draw_rect(Rect2(origin + p, Vector2(3 + index % 3, 1)), Color("#d5e1c3", alpha))


func _draw_current(canvas: CanvasItem, origin: Vector2, area: int, time: float, underwater: bool) -> void:
	var base_color := Color("#a3d9d0", 0.55)
	if underwater:
		base_color = Color("#8cbeb4", 0.32)
	var velocity: float = [6.0, 20.0, 12.0][area]
	for i in 62:
		var x := fposmod(i * 61 + time * velocity, SIZE.x - 12.0) + 3.0
		var y := fposmod(i * 31 + (x * 0.12 if area == 1 else 0.0), SIZE.y - 12.0) + 5.0
		var p := Vector2(floorf(x), floorf(y))
		var length := 3 + (i * 7) % 8
		if _in_water(area, p) and _in_water(area, p + Vector2(length, 0)):
			var fade := 0.45 + 0.52 * sin(time * 1.65 + i) * sin(time * 1.65 + i)
			canvas.draw_rect(Rect2(origin + p, Vector2(length, 1)), Color(base_color, base_color.a * fade))
			if area == 2 and i % 3 == 0:
				canvas.draw_rect(Rect2(origin + p + Vector2(2, 1), Vector2(length - 2, 1)),
						Color(base_color, base_color.a * fade * 0.5))


func _in_water(area: int, p: Vector2) -> bool:
	var x := floori(p.x / CELL)
	var y := floori(p.y / CELL)
	if x < 0 or y < 0 or x >= GRID.x or y >= GRID.y:
		return false
	var mask := _masks[area][y * GRID.x + x]
	var u := fposmod(p.x, CELL) / CELL
	var v := fposmod(p.y, CELL) / CELL
	var top := lerpf(float(mask & 1), float((mask >> 1) & 1), u)
	var bottom := lerpf(float((mask >> 2) & 1), float((mask >> 3) & 1), u)
	return lerpf(top, bottom, v) < 0.37


func _plant(canvas: CanvasItem, origin: Vector2, anchor: Vector2, texture: Texture2D,
		stage: int, time: float, index: int, opacity: float = 1.0) -> void:
	var frame := posmod(floori(time * 7.5 + index * 1.7), 6)
	_stamp(canvas, origin + anchor - Vector2(12, 21), texture, frame, stage, opacity)


func _stamp(canvas: CanvasItem, at: Vector2, texture: Texture2D,
		column: int, row: int = 0, opacity: float = 1.0) -> void:
	canvas.draw_texture_rect_region(texture, Rect2(at, STAMP),
			Rect2(Vector2(column, row) * STAMP, STAMP), Color(1, 1, 1, opacity))
