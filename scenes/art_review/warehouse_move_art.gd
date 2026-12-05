extends RefCounted

const END := 9.72
const DRIVE_START := 3.88
const DRIVE_END := 5.76
const STAGE_STARTS := [0.0, 0.80, 2.64, DRIVE_START, DRIVE_END, 8.48]
const INSPECTION_TIMES := [0.0, 1.98, 3.61, 4.78, 7.56, END]
const SPACE := Rect2(0, 0, 196, 94)
const OLD_X := 13.0
const NEW_X := 118.0
const TRUCK_OFFSET_X := 1.0
const TRUCK_Y := 54.0
const DECK_Y := TRUCK_Y + 7.0
const PAD_Y := 62.0
const LIFT_Y := 9.0
const YARD := preload("res://assets/industry/operation/warehouse_relocation_yard.png")
const OLD_PAD := preload("res://assets/industry/operation/warehouse_relocation_old_pad.png")
const GANTRY := preload("res://assets/industry/operation/warehouse_relocation_gantry.png")
const TRACES := preload("res://assets/industry/operation/warehouse_foundation_traces.png")
const BUILDING := preload("res://assets/industry/operation/warehouse_relocation_body.png")
const TRUCK := preload("res://assets/industry/operation/warehouse_lowbed.png")
const CLEANER := preload("res://assets/automation/field_collector_east.png")
const SHADE := Color("#26343b")
const CABLE := Color("#e4dfc4")
const STRAP := Color("#efc27b")
const STRAP_EDGE := Color("#6e4f38")
const LOCKED := Color("#a8d9b1")


static func stage_at(time: float) -> int:
	var stage := 0
	for index in range(1, STAGE_STARTS.size()):
		if time >= STAGE_STARTS[index]:
			stage = index
	return stage


static func truck_x(time: float, extra_clearance: float = 0.0) -> float:
	if time < DRIVE_START:
		return lerpf(-92.0 - extra_clearance, OLD_X + TRUCK_OFFSET_X, smoothstep(1.20, 2.59, time))
	if time < 6.83:
		return lerpf(OLD_X, NEW_X, smoothstep(DRIVE_START, DRIVE_END, time)) + TRUCK_OFFSET_X
	return lerpf(NEW_X + TRUCK_OFFSET_X, 205.0 + extra_clearance, smoothstep(6.83, 7.86, time))


static func warehouse_position(time: float) -> Vector2:
	return load_position(time, BUILDING.get_height())


static func load_position(time: float, height: float) -> Vector2:
	var x := OLD_X if time < DRIVE_START else NEW_X
	if time >= DRIVE_START and time < DRIVE_END:
		x = truck_x(time) - TRUCK_OFFSET_X
	var ground_height := PAD_Y - height
	var deck_height := DECK_Y - height
	var lifted_height := LIFT_Y + BUILDING.get_height() - height
	var y: float
	if time < 2.64:
		y = lerpf(ground_height, lifted_height, smoothstep(1.28, 2.39, time))
	elif time < 6.46:
		y = lerpf(lifted_height, deck_height, smoothstep(2.64, 3.18, time))
	elif time < 7.12:
		y = lerpf(deck_height, lifted_height, smoothstep(6.46, 6.82, time))
	else:
		y = lerpf(lifted_height, ground_height, smoothstep(7.12, 8.27, time))
	return Vector2(x, y)


static func old_hook_at(time: float) -> float:
	return smoothstep(0.82, 1.26, time) * (1.0 - smoothstep(3.24, 3.65, time))


static func new_hook_at(time: float) -> float:
	return smoothstep(5.79, 6.12, time) * (1.0 - smoothstep(8.31, 8.57, time))


static func old_rig_at(time: float) -> float:
	return smoothstep(0.68, 0.92, time) * (1.0 - smoothstep(3.91, 4.35, time))


static func new_rig_at(time: float) -> float:
	return smoothstep(5.37, 5.76, time) * (1.0 - smoothstep(8.57, 9.05, time))


static func straps_at(time: float) -> float:
	return smoothstep(3.19, 3.63, time) * (1.0 - smoothstep(6.12, 6.42, time))


static func old_marking_at(time: float) -> float:
	return 1.0 - smoothstep(8.49, 9.53, time)


static func paint(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	canvas.draw_texture(YARD, origin)
	var marking := old_marking_at(time)
	paint_layer(canvas, origin, TRACES, Vector2(OLD_X - 2.0, 17.0), 1.0 - marking)
	paint_layer(canvas, origin, OLD_PAD, Vector2.ZERO, marking)
	_draw_landing_strip(canvas, origin, OLD_X, marking)
	_draw_landing_strip(canvas, origin, NEW_X, 1.0)
	var old_rig := old_rig_at(time)
	var new_rig := new_rig_at(time)
	paint_layer(canvas, origin, GANTRY, Vector2(OLD_X - 5, 0), old_rig)
	paint_layer(canvas, origin, GANTRY, Vector2(NEW_X - 5, 0), new_rig)
	var truck := Vector2(truck_x(time), TRUCK_Y).round()
	paint_truck(canvas, origin, truck)
	var building := warehouse_position(time).round()
	var tension := straps_at(time)
	var straps: Array[PackedVector2Array] = [strap_path(truck, building, 0), strap_path(truck, building, 1)]
	paint_rear_straps(canvas, origin, straps, tension)
	paint_layer(canvas, origin, BUILDING, building)
	_draw_hook(canvas, origin, building, OLD_X, old_hook_at(time), old_rig)
	_draw_hook(canvas, origin, building, NEW_X, new_hook_at(time), new_rig)
	paint_straps(canvas, origin, straps, tension)
	paint_cleaning(canvas, origin, time)


static func _draw_landing_strip(canvas: CanvasItem, origin: Vector2, x: float, opacity: float) -> void:
	var point := origin + Vector2(x + 7.0, PAD_Y)
	canvas.draw_rect(Rect2(point, Vector2(52, 2)), Color("#64594e", opacity))
	canvas.draw_rect(Rect2(point + Vector2(1, 1), Vector2(50, 1)), Color("#a49673", opacity))


static func _draw_hook(canvas: CanvasItem, origin: Vector2, building: Vector2,
		anchor: float, extension: float, visible_amount: float) -> void:
	var top := Vector2(anchor + 33.0, 12.0)
	var contact := Vector2(anchor + 33.0, building.y + 5.0)
	var attachments := PackedVector2Array([building + Vector2(12, 10), building + Vector2(53, 10)])
	paint_hook(canvas, origin, top, contact, attachments, extension, visible_amount)


static func paint_hook(canvas: CanvasItem, origin: Vector2, top: Vector2, contact: Vector2,
		attachments: PackedVector2Array, extension: float, visible_amount: float) -> void:
	if extension <= 0.0 or visible_amount <= 0.0:
		return
	var hook := top.lerp(contact, extension).round()
	canvas.draw_line(origin + top, origin + hook, Color(SHADE, visible_amount), 3.0)
	canvas.draw_line(origin + top, origin + hook, Color(CABLE, visible_amount))
	canvas.draw_rect(Rect2(origin + hook - Vector2(2, 0), Vector2(4, 2)),
			Color(STRAP, visible_amount))
	var grip := smoothstep(0.72, 1.0, extension) * visible_amount
	if grip > 0.0:
		for end in attachments:
			canvas.draw_line(origin + hook + Vector2(0, 1), origin + end, Color(SHADE, grip), 3.0)
			canvas.draw_line(origin + hook + Vector2(0, 1), origin + end, Color(CABLE, grip))
			canvas.draw_rect(Rect2(origin + end - Vector2.ONE, Vector2(2, 2)), Color(SHADE, grip))


static func paint_straps(canvas: CanvasItem, origin: Vector2,
		paths: Array[PackedVector2Array], tension: float) -> void:
	if tension <= 0.0:
		return
	for path in paths:
		var stroke := _pulled_path(path, origin, tension)
		if stroke.size() > 1:
			canvas.draw_polyline(stroke, STRAP_EDGE, 3.0)
			canvas.draw_polyline(stroke, STRAP, 1.0)
		var foot := origin + path[0]
		canvas.draw_rect(Rect2(foot - Vector2(2, 1), Vector2(5, 3)), SHADE)
		canvas.draw_rect(Rect2(foot - Vector2(1, 1), Vector2(3, 1)),
				LOCKED if tension > 0.99 else STRAP)


static func strap_path(truck: Vector2, building: Vector2, belt: int) -> PackedVector2Array:
	var x := 13.0 if belt == 0 else 52.0
	return PackedVector2Array([
		truck + Vector2(x - 1.0, 11.0),
		building + Vector2(x, 43), building + Vector2(x, 22),
		building + Vector2(x + 2.0, 16), building + Vector2(x + 6.0, 9),
	])


static func paint_rear_straps(canvas: CanvasItem, origin: Vector2,
		paths: Array[PackedVector2Array], tension: float) -> void:
	if tension <= 0.0:
		return
	for path in paths:
		var far_edge := path[path.size() - 1]
		var rear_foot := path[0] + Vector2(7, -4)
		var reached := rear_foot.lerp(far_edge, tension).round()
		canvas.draw_line(origin + rear_foot, origin + reached, STRAP_EDGE, 3.0)
		canvas.draw_line(origin + rear_foot, origin + reached, STRAP)
		if tension > 0.99:
			canvas.draw_rect(Rect2(origin + far_edge - Vector2(1, 1), Vector2(3, 3)), STRAP_EDGE)


static func _pulled_path(path: PackedVector2Array, origin: Vector2, amount: float) -> PackedVector2Array:
	var total := 0.0
	for index in range(1, path.size()):
		total += path[index - 1].distance_to(path[index])
	var remaining := total * amount
	var stroke := PackedVector2Array([origin + path[0]])
	for index in range(1, path.size()):
		var previous := path[index - 1]
		var distance := previous.distance_to(path[index])
		if remaining < distance:
			stroke.append(origin + previous.lerp(path[index], remaining / distance).round())
			break
		stroke.append(origin + path[index])
		remaining -= distance
	return stroke


static func paint_truck(canvas: CanvasItem, origin: Vector2, truck: Vector2, extra_width: int = 0) -> void:
	var left := truck - Vector2(extra_width * 0.5, 0)
	if extra_width == 0:
		paint_layer(canvas, origin, TRUCK, truck)
	else:
		# Extend a flat part of the bed while leaving the chassis ends and wheels at native size.
		var height := float(TRUCK.get_height())
		var left_part := Rect2(0, 0, 37, height)
		var middle := Rect2(37, 0, 7, height)
		var right_part := Rect2(44, 0, TRUCK.get_width() - 44, height)
		_paint_region(canvas, origin, TRUCK, Rect2(left, left_part.size), left_part)
		_paint_region(canvas, origin, TRUCK,
				Rect2(left + Vector2(37, 0), Vector2(7 + extra_width, height)), middle)
		_paint_region(canvas, origin, TRUCK,
				Rect2(left + Vector2(44 + extra_width, 0), right_part.size), right_part)
	var axis := [Vector2(0, -1), Vector2(1, 0), Vector2(0, 1), Vector2(-1, 0)]
	var spoke: Vector2 = axis[posmod(floori(truck.x / 3.0), axis.size())]
	for x in [13, 30, 56, 79]:
		var hub := left + Vector2(x + extra_width if x >= 44 else x, 20)
		if SPACE.grow(-2).has_point(hub):
			canvas.draw_line(origin + hub, origin + hub + spoke, CABLE)


static func paint_cleaning(canvas: CanvasItem, origin: Vector2, time: float,
		end_x: float = 66.0, vertical_offset: float = 0.0) -> void:
	if time <= 8.50 or time >= 9.55:
		return
	var travel := smoothstep(8.50, 9.52, time)
	var fade := smoothstep(8.50, 8.72, time) * (1.0 - smoothstep(9.25, 9.55, time))
	var spot := Vector2(lerpf(-10.0, end_x, travel), 46.0 + vertical_offset).round()
	paint_layer(canvas, origin, CLEANER, spot, fade)
	for index in 3:
		var dust := (spot + Vector2(-2 - index * 4, 17 - index % 2)).round()
		if SPACE.has_point(dust):
			canvas.draw_rect(Rect2(origin + dust, Vector2(2, 1)), Color(CABLE, fade * 0.64))


static func paint_layer(canvas: CanvasItem, origin: Vector2, art: Texture2D,
		at: Vector2, opacity: float = 1.0, height_scale: float = 1.0) -> void:
	if opacity <= 0.0:
		return
	var native := art.get_size()
	var scaled_height := maxf(1.0, roundf(native.y * height_scale))
	var position := at.round() + Vector2(0, native.y - scaled_height)
	var box := Rect2(position, Vector2(native.x, scaled_height))
	_paint_region(canvas, origin, art, box, Rect2(Vector2.ZERO, native), opacity)


static func _paint_region(canvas: CanvasItem, origin: Vector2, art: Texture2D,
		box: Rect2, source: Rect2, opacity: float = 1.0) -> void:
	var clip := box.intersection(SPACE)
	if not clip.has_area():
		return
	var sampling := source.size / box.size
	var region := Rect2(source.position + (clip.position - box.position) * sampling, clip.size * sampling)
	canvas.draw_texture_rect_region(art, Rect2(origin + clip.position, clip.size), region,
			Color(1, 1, 1, opacity))
