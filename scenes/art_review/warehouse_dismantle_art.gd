extends RefCounted

const YARD_ART = preload("res://scenes/art_review/warehouse_move_art.gd")
const END := 15.62
const STAGE_STARTS := [0.0, 0.80, 3.56, 8.59, 12.47, 14.10]
const INSPECTION_TIMES := [0.0, 2.17, 5.28, 11.72, 13.22, END]
const YARD := preload("res://assets/industry/operation/warehouse_dismantle_yard.png")
const GANTRY := preload("res://assets/industry/operation/warehouse_dismantle_gantry.png")
const PIECES: Array[Texture2D] = [
	preload("res://assets/industry/operation/warehouse_roof_section.png"),
	preload("res://assets/industry/operation/warehouse_left_wall_section.png"),
	preload("res://assets/industry/operation/warehouse_right_wall_section.png"),
]
const ORIGINAL := [Vector2(13, 20), Vector2(13, 43), Vector2(44, 43)]
const SORTING_BAY := [Vector2(91, 21), Vector2(89, 39), Vector2(125, 40)]
const DECK := [Vector2(84, 21), Vector2(86, 38), Vector2(109, 36)]
const REMOVAL := [[1.12, 1.66, 2.97, 3.38], [4.24, 4.60, 5.79, 6.05], [6.73, 7.05, 8.13, 8.43]]
const LOADING := [[11.22, 11.45, 11.84, 12.13], [8.87, 9.07, 9.37, 9.53], [9.96, 10.16, 10.52, 10.76]]
# Entries follow the order in which the trolley picks up each piece.
const LIFTS := [Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0),
	Vector2i(1, 1), Vector2i(2, 1), Vector2i(0, 1)]
const PARKED_X := 82.0
const GROUND_OUTLINE := Color("#516570")


static func stage_at(time: float) -> int:
	var stage := 0
	for index in range(1, STAGE_STARTS.size()):
		if time >= STAGE_STARTS[index]:
			stage = index
	return stage


static func truck_x(time: float) -> float:
	if time < 12.47:
		return lerpf(-92.0, PARKED_X, smoothstep(5.4, 8.80, time))
	return lerpf(PARKED_X, 204.0, smoothstep(12.47, 14.08, time))


static func piece_position(piece: int, time: float) -> Vector2:
	var lift: Array = LOADING[piece]
	if time < lift[0]:
		return _transfer(ORIGINAL[piece], SORTING_BAY[piece], REMOVAL[piece], time)
	var position := _transfer(SORTING_BAY[piece], DECK[piece], lift, time)
	return position + Vector2(maxf(0.0, truck_x(time) - PARKED_X), 0.0)


static func old_marking_at(time: float) -> float:
	return 1.0 - smoothstep(14.12, 15.44, time)


static func _packing_scale(piece: int, time: float) -> float:
	var load: Array = LOADING[piece]
	var packing := smoothstep(load[2], load[3], time)
	return lerpf(1.0, 0.58 if piece == 0 else 0.68, packing)


static func _transfer(start: Vector2, end: Vector2, limits: Array, time: float) -> Vector2:
	var raised := minf(start.y, end.y) - 9.0
	var x := lerpf(start.x, end.x, smoothstep(limits[1], limits[2], time))
	var y := lerpf(start.y, raised, smoothstep(limits[0], limits[1], time))
	if time >= limits[2]:
		y = lerpf(raised, end.y, smoothstep(limits[2], limits[3], time))
	return Vector2(x, y)


static func paint(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	canvas.draw_texture(YARD, origin)
	var marking := old_marking_at(time)
	YARD_ART.paint_layer(canvas, origin, YARD_ART.TRACES, Vector2(11, 17), 1.0 - marking)
	YARD_ART.paint_layer(canvas, origin, YARD_ART.OLD_PAD, Vector2.ZERO, marking)
	var rig := smoothstep(0.64, 0.96, time) * (1.0 - smoothstep(12.34, 12.95, time))
	YARD_ART.paint_layer(canvas, origin, GANTRY, Vector2(5, 2), rig)
	var truck := Vector2(truck_x(time), 54.0).round()
	YARD_ART.paint_truck(canvas, origin, truck)
	for piece in [2, 1, 0]:
		var position := piece_position(piece, time).round()
		YARD_ART.paint_layer(canvas, origin, PIECES[piece], position, 1.0, _packing_scale(piece, time))
	_draw_hoist(canvas, origin, time, rig)
	_draw_load_ties(canvas, origin, truck, time)
	_draw_cleaning(canvas, origin, time)


static func _draw_hoist(canvas: CanvasItem, origin: Vector2, time: float, opacity: float) -> void:
	if opacity <= 0.0:
		return
	var trolley := 45.0
	var previous_time := 0.65
	var active := -1
	var extension := 0.0
	for lift: Vector2i in LIFTS:
		var piece := lift.x
		var limits: Array = REMOVAL[piece] if lift.y == 0 else LOADING[piece]
		var source: Vector2 = ORIGINAL[piece] if lift.y == 0 else SORTING_BAY[piece]
		var dest: Vector2 = SORTING_BAY[piece] if lift.y == 0 else DECK[piece]
		var width := PIECES[piece].get_width()
		var start: float = limits[0]
		var finish: float = limits[3]
		if time < start - 0.16:
			trolley = lerpf(trolley, source.x + width / 2.0,
					smoothstep(previous_time, maxf(previous_time + 0.02, start - 0.16), time))
			break
		if time < finish + 0.16:
			active = piece
			trolley = piece_position(piece, time).x + width / 2.0
			extension = smoothstep(start - 0.16, start, time) * (1.0 - smoothstep(finish, finish + 0.16, time))
			break
		trolley = dest.x + width / 2.0
		previous_time = finish + 0.16
	var head := Vector2(roundf(trolley), 12)
	canvas.draw_rect(Rect2(origin + head - Vector2(4, 3), Vector2(9, 6)),
			Color(YARD_ART.SHADE, opacity))
	canvas.draw_rect(Rect2(origin + head - Vector2(2, 1), Vector2(5, 2)),
			Color(YARD_ART.STRAP, opacity))
	if active < 0:
		return
	var piece := piece_position(active, time).round()
	var scale := _packing_scale(active, time)
	var height := float(PIECES[active].get_height())
	var cargo_top := piece.y + height - roundf(height * scale) + (10.0 if active == 0 else 2.0) * scale
	var hook := Vector2(head.x, roundf(lerpf(16.0, cargo_top - 2.0, extension)))
	canvas.draw_line(origin + head, origin + hook, Color(YARD_ART.SHADE, opacity), 2.0)
	canvas.draw_rect(Rect2(origin + hook - Vector2(1, 0), Vector2(3, 2)),
			Color(YARD_ART.STRAP, opacity))
	var grip := smoothstep(0.72, 1.0, extension) * opacity
	if grip > 0.0:
		var width := PIECES[active].get_width()
		for edge in [width * 0.24, width * 0.76]:
			var joint := Vector2(roundf(piece.x + edge), cargo_top + 1)
			canvas.draw_line(origin + hook, origin + joint, Color(YARD_ART.CABLE, grip))


static func _draw_load_ties(canvas: CanvasItem, origin: Vector2, truck: Vector2, time: float) -> void:
	var opacity := smoothstep(12.16, 12.42, time)
	if opacity <= 0.0:
		return
	for x in [15, 46]:
		var foot := truck + Vector2(x, 10)
		var cargo := truck + Vector2(x + 3, -19)
		if YARD_ART.SPACE.grow(-2).has_point(foot):
			canvas.draw_line(origin + foot, origin + cargo, Color(YARD_ART.STRAP_EDGE, opacity), 3.0)
			canvas.draw_line(origin + foot, origin + cargo, Color(YARD_ART.STRAP, opacity))
			canvas.draw_rect(Rect2(origin + foot - Vector2(1, 1), Vector2(3, 2)),
					Color(YARD_ART.LOCKED, opacity))


static func _draw_cleaning(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	if time < 14.10 or time > 15.48:
		return
	var move := smoothstep(14.10, 15.44, time)
	var opacity := smoothstep(14.10, 14.34, time) * (1.0 - smoothstep(15.23, 15.48, time))
	var site := Vector2(lerpf(-10.0, 72.0, move), 46.0).round()
	YARD_ART.paint_layer(canvas, origin, YARD_ART.CLEANER, site, opacity)
	for index in 4:
		var raked := Vector2(site.x - 2 - index * 4, site.y + 17 - index % 2).round()
		if YARD_ART.SPACE.has_point(raked):
			canvas.draw_rect(Rect2(origin + raked, Vector2(2, 1)),
					Color(GROUND_OUTLINE, opacity * 0.35))
