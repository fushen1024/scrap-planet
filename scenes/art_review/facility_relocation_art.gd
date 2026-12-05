extends RefCounted

const MOTION := preload("res://scenes/art_review/warehouse_move_art.gd")
const CARGO := preload("res://scenes/art_review/facility_relocation_load.gd")
const YARD := preload("res://assets/industry/operation/facility_relocation_yard.png")
const OLD_CENTER := MOTION.OLD_X + 33.0
const NEW_CENTER := MOTION.NEW_X + 33.0
const YARD_OFFSET := 7.0
const PAD_Y := MOTION.PAD_Y + YARD_OFFSET
const DECK_Y := MOTION.DECK_Y + YARD_OFFSET
const BEAM_Y := 12.0
const SAND := Color("#c7b283")
const CEMENT := Color("#ad987a")
const CEMENT_EDGE := Color("#897b66")
const RUST := Color("#8e634b")
const AMBER := Color("#d5a565")
const GOLD := Color("#eed391")


static func cargo_position(time: float, size: Vector2) -> Vector2:
	var at := MOTION.load_position(time, size.y)
	return (at + Vector2(33.0 - floorf(size.x * 0.5), YARD_OFFSET)).round()


static func bed_extension(width: float) -> int:
	return maxi(0, ceili((width - 56.0) * 0.5) * 2)


static func paint(canvas: CanvasItem, origin: Vector2, time: float, cargo: CARGO) -> void:
	canvas.draw_texture(YARD, origin)
	var size := cargo.texture.get_size()
	var half := floorf(size.x * 0.5)
	var marking := MOTION.old_marking_at(time)
	_draw_pad(canvas, origin, OLD_CENTER, half, GOLD, marking)
	_draw_pad(canvas, origin, NEW_CENTER, half, MOTION.LOCKED, 1.0)
	var old_rig := MOTION.old_rig_at(time)
	var new_rig := MOTION.new_rig_at(time)
	_draw_gantry(canvas, origin, OLD_CENTER, half, old_rig)
	_draw_gantry(canvas, origin, NEW_CENTER, half, new_rig)

	var extra := bed_extension(size.x)
	var truck := Vector2(MOTION.truck_x(time, extra), MOTION.TRUCK_Y + YARD_OFFSET).round()
	MOTION.paint_truck(canvas, origin, truck, extra)
	var building := cargo_position(time, size)
	var tension := MOTION.straps_at(time)
	var straps: Array[PackedVector2Array] = []
	for points in cargo.strap_points:
		var path := PackedVector2Array([Vector2(building.x + points[0].x, DECK_Y + 4)])
		for point in points:
			path.append(building + point)
		straps.append(path)
	MOTION.paint_rear_straps(canvas, origin, straps, tension)
	MOTION.paint_layer(canvas, origin, cargo.texture, building)
	var attachments := PackedVector2Array()
	for point in cargo.lift_points:
		attachments.append(building + point)
	_draw_sling(canvas, origin, OLD_CENTER, attachments, MOTION.old_hook_at(time), old_rig)
	_draw_sling(canvas, origin, NEW_CENTER, attachments, MOTION.new_hook_at(time), new_rig)
	MOTION.paint_straps(canvas, origin, straps, tension)
	MOTION.paint_cleaning(canvas, origin, time, OLD_CENTER + half - 10, YARD_OFFSET)


static func _draw_sling(canvas: CanvasItem, origin: Vector2, center: float,
		attachments: PackedVector2Array, extension: float, opacity: float) -> void:
	var height := maxf(BEAM_Y + 1.0, minf(attachments[0].y, attachments[1].y) - 5.0)
	MOTION.paint_hook(canvas, origin, Vector2(center, BEAM_Y), Vector2(center, height),
			attachments, extension, opacity)


static func _draw_pad(canvas: CanvasItem, origin: Vector2, center: float, half: float,
		accent: Color, marking: float) -> void:
	var left := center - half - 4.0
	var right := center + half + 3.0
	var outline := PackedVector2Array([
		origin + Vector2(left + 6, 36), origin + Vector2(right - 6, 36),
		origin + Vector2(right, 42), origin + Vector2(right, PAD_Y - 4),
		origin + Vector2(right - 5, PAD_Y + 1), origin + Vector2(left + 5, PAD_Y + 1),
		origin + Vector2(left, PAD_Y - 4), origin + Vector2(left, 42),
	])
	canvas.draw_colored_polygon(outline, SAND.lerp(CEMENT, marking))
	var seam := PackedVector2Array(outline)
	seam.append(outline[0])
	canvas.draw_polyline(seam, Color(CEMENT_EDGE, 0.45 + 0.55 * marking))
	for x in [left + 7, right - 9]:
		canvas.draw_rect(Rect2(origin + Vector2(x, 44), Vector2(3, 2)), CEMENT_EDGE)
		canvas.draw_rect(Rect2(origin + Vector2(x, PAD_Y - 7), Vector2(3, 2)), CEMENT_EDGE)
	var trace := Color(CEMENT_EDGE, (1.0 - marking) * 0.72)
	for x in [left + 9, center + 3]:
		canvas.draw_rect(Rect2(origin + Vector2(x, PAD_Y - 10), Vector2(maxf(4.0, half - 13.0), 1)), trace)
	if marking <= 0.0:
		return
	for x in range(int(left + 6), int(right - 3), 8):
		canvas.draw_rect(Rect2(origin + Vector2(x, 38), Vector2(3, 1)), Color(accent, marking))
		canvas.draw_rect(Rect2(origin + Vector2(x, PAD_Y - 3), Vector2(3, 1)), Color(accent, marking))
	canvas.draw_rect(Rect2(origin + Vector2(center - half, PAD_Y), Vector2(half * 2 + 1, 2)),
			Color("#64594e", marking))
	canvas.draw_rect(Rect2(origin + Vector2(center - half + 1, PAD_Y + 1),
			Vector2(half * 2 - 1, 1)), Color("#a49673", marking))


static func _draw_gantry(canvas: CanvasItem, origin: Vector2, center: float, half: float,
		opacity: float) -> void:
	if opacity <= 0.0:
		return
	var span := half + 3.0
	var left := center - span
	var right := center + span - 1.0
	for x in [left, right]:
		canvas.draw_rect(Rect2(origin + Vector2(x - 2, 7), Vector2(5, PAD_Y - 8)),
				Color(MOTION.SHADE, opacity))
		canvas.draw_rect(Rect2(origin + Vector2(x - 1, 8), Vector2(3, PAD_Y - 10)), Color(RUST, opacity))
		canvas.draw_rect(Rect2(origin + Vector2(x - 1, 9), Vector2(1, PAD_Y - 13)), Color(AMBER, opacity))
		canvas.draw_rect(Rect2(origin + Vector2(x - 3, PAD_Y - 3), Vector2(7, 5)),
				Color(MOTION.SHADE, opacity))
		canvas.draw_rect(Rect2(origin + Vector2(x - 2, PAD_Y - 3), Vector2(5, 1)), Color("#829697", opacity))
	var beam := PackedVector2Array([
		origin + Vector2(left - 3, 7), origin + Vector2(left + 1, 3),
		origin + Vector2(right - 1, 3), origin + Vector2(right + 3, 7),
		origin + Vector2(right + 2, 9), origin + Vector2(left - 2, 9),
	])
	canvas.draw_colored_polygon(beam, Color(AMBER, opacity))
	canvas.draw_line(origin + Vector2(left + 2, 4), origin + Vector2(right - 2, 4), Color(GOLD, opacity))
	canvas.draw_line(origin + Vector2(left, 8), origin + Vector2(right, 8), Color(RUST, opacity))
	canvas.draw_rect(Rect2(origin + Vector2(center - 5, 8), Vector2(10, 4)), Color(MOTION.SHADE, opacity))
	canvas.draw_rect(Rect2(origin + Vector2(center - 3, 9), Vector2(5, 1)), Color("#8eaeb2", opacity))
