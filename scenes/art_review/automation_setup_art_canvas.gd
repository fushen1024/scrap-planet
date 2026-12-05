extends RefCounted

const SIZE := Vector2(304, 112)
const DEPOT := preload("res://assets/automation/return_dock.png")
const STORE := preload("res://assets/industry/logistics_storehouse.png")
const CRATE := preload("res://assets/logistics/shipment_crate.png")
const LOAD := preload("res://assets/automation/cargo_pack.png")
const SCRAP := preload("res://assets/waste/scrap_metal.png")
const GLASS := preload("res://assets/waste/glass_bottle.png")
const TIRE := preload("res://assets/waste/old_tire.png")
const KIT := preload("res://assets/materials/factory_kit.png")
const ROCK := preload("res://assets/props/basalt_rocks.png")
const SCRUB := preload("res://assets/props/dry_scrub.png")
const FENCE := preload("res://assets/props/fence_broken.png")
const GROUND: Array[Texture2D] = [
	preload("res://assets/ground/sand_worn.png"),
	preload("res://assets/ground/sand_plain.png"),
	preload("res://assets/ground/sand_gravel.png"),
	preload("res://assets/ground/sand_cracked.png"),
]
const COLLECTOR: Array[Texture2D] = [
	preload("res://assets/automation/field_collector_east.png"),
	preload("res://assets/automation/field_collector_south.png"),
	preload("res://assets/automation/field_collector_west.png"),
	preload("res://assets/automation/field_collector_north.png"),
]
const WARM := Color("#f0c17c")
const MINT := Color("#8de5bf")
const INK := Color("#2c4854")
const PAD := Color("#a4a79a")
const PAD_EDGE := Color("#677c75")
const BED := Color("#56636b")
const CUES: Array[float] = [0.0, 1.0, 3.2, 4.6, 6.25, 8.0, 12.2]
const INSPECTIONS: Array[float] = [0.60, 2.08, 4.12, 5.90, 7.72, 9.88, 14.18]
const END := 15.80
const PICKUP := 10.16
const HOME := Vector2(167, 72)
const TARGET := Vector2(91, 48)
const DOCK_SITE := Rect2(137, 47, 58, 28)
const WAREHOUSE_SITE := Rect2(220, 37, 71, 28)
const ZONE := Rect2(21, 12, 115, 60)
const TRIP: Array[Vector2] = [HOME, Vector2(146, 72), Vector2(123, 55), Vector2(99, 48)]
const LINK: Array[Vector2] = [Vector2(177, 74), Vector2(190, 88), Vector2(238, 88),
	Vector2(251, 75), Vector2(251, 58)]


static func stage_at(time: float) -> int:
	for index in range(CUES.size() - 1, 0, -1):
		if time >= CUES[index]:
			return index
	return 0


static func device_position(time: float) -> Vector2:
	if time < CUES[5]:
		return Vector2(185, 76).lerp(HOME, smoothstep(3.48, 4.46, time))
	var outbound := smoothstep(8.02, 9.70, time)
	var returning := smoothstep(10.34, 12.0, time)
	return _point_at(TRIP, outbound * (1.0 - returning))


static func crate_position(time: float) -> Vector2:
	return _point_at(LINK, smoothstep(12.40, 15.28, time))


static func paint(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	_draw_yard(canvas, origin)
	_draw_sites(canvas, origin, time)
	_draw_work_area(canvas, origin, time)
	_draw_link(canvas, origin, time)
	var site_setup := smoothstep(1.30, 2.95, time)
	_draw_facility(canvas, origin + Vector2(140, 31), DEPOT, site_setup)
	_draw_facility(canvas, origin + Vector2(224, 15), STORE, site_setup)
	_draw_equipment(canvas, origin, time)


static func _draw_yard(canvas: CanvasItem, origin: Vector2) -> void:
	for y in 7:
		for x in 19:
			var seed := posmod(x * 29 + y * 37 + x * y * 7, 23)
			var style := 1 if seed < 13 else 0
			if seed >= 19:
				style = 2 + seed % 2
			canvas.draw_texture(GROUND[style], origin + Vector2(x * 16, y * 16))
	canvas.draw_rect(Rect2(origin + Vector2(0, 85), Vector2(304, 21)), INK)
	canvas.draw_rect(Rect2(origin + Vector2(0, 86), Vector2(304, 17)), BED)
	canvas.draw_rect(Rect2(origin + Vector2(0, 87), Vector2(304, 1)), Color("#bba988"))
	canvas.draw_rect(Rect2(origin + Vector2(0, 102), Vector2(304, 1)), Color("#92a094"))
	for x in range(5, 301, 17):
		canvas.draw_rect(Rect2(origin + Vector2(x, 95), Vector2(8, 1)), Color(WARM, 0.56))
	_stamp(canvas, origin + Vector2(13, 79), ROCK, Vector2(19, 13))
	_stamp(canvas, origin + Vector2(10, 25), SCRUB, Vector2(14, 14))
	_stamp(canvas, origin + Vector2(117, 13), FENCE, Vector2(34, 11))
	_stamp(canvas, origin + Vector2(297, 30), SCRUB, Vector2(12, 12))
	_stamp(canvas, origin + Vector2(207, 40), ROCK, Vector2(16, 11))


static func _draw_sites(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	var progress := smoothstep(1.02, 1.76, time)
	for site: Rect2 in [DOCK_SITE, WAREHOUSE_SITE]:
		var rect := Rect2(site.position + origin, site.size)
		var preview := 1.0 - progress
		canvas.draw_rect(rect, Color("#a77445", 0.16 * preview))
		canvas.draw_rect(rect, Color("#8a643f", 0.58 * preview), false)
		canvas.draw_rect(rect, Color(PAD, 0.87 * progress))
		canvas.draw_rect(rect, Color(PAD_EDGE, 0.90 * progress), false)
		_corners(canvas, rect, Color(WARM.lerp(MINT, progress), 0.90 - progress * 0.32), 6)
		for at: Vector2 in [rect.position + Vector2(4, 4), rect.end - Vector2(6, 5)]:
			canvas.draw_rect(Rect2(at, Vector2(3, 2)), Color(PAD_EDGE, progress))
	if time > 1.0 and time < 2.93:
		var kit := Vector2(290, 77).lerp(Vector2(211, 69), smoothstep(1.05, 1.83, time))
		_stamp(canvas, origin + kit, KIT, Vector2(18, 15), 1.0 - smoothstep(2.26, 2.93, time))


static func _draw_facility(canvas: CanvasItem, at: Vector2, texture: Texture2D, progress: float) -> void:
	if progress <= 0.0:
		return
	var full_size := texture.get_size()
	var visible_height := floorf(full_size.y * progress)
	var crop := Rect2(Vector2(0, full_size.y - visible_height), Vector2(full_size.x, visible_height))
	if visible_height > 0.0:
		canvas.draw_texture_rect_region(texture, Rect2(at + crop.position, crop.size), crop)
	var scaffolding := smoothstep(0.0, 0.19, progress) * (1.0 - smoothstep(0.74, 1.0, progress))
	if scaffolding <= 0.0:
		return
	var top := at.y + maxf(8.0, crop.position.y - 2.0)
	var color := Color("#9a8060", scaffolding)
	var posts := PackedVector2Array([
		Vector2(at.x + 3, at.y + full_size.y - 1), Vector2(at.x + 3, top),
		Vector2(at.x + full_size.x - 5, top), at + full_size - Vector2(5, 1),
	])
	canvas.draw_polyline(posts, color, 2.0)
	for x in range(int(posts[1].x) + 6, int(posts[2].x), 10):
		canvas.draw_rect(Rect2(Vector2(x, top - 1), Vector2(3, 2)), Color(WARM, scaffolding))


static func _draw_work_area(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	var amount := smoothstep(4.62, 5.83, time)
	if amount <= 0.0:
		return
	var confirmed := smoothstep(5.85, 6.12, time)
	var area := Rect2(origin + ZONE.position, (ZONE.size * amount).round())
	var tint := WARM.lerp(MINT, confirmed)
	var base := Color("#a8794c").lerp(Color("#52a991"), confirmed)
	canvas.draw_rect(area, Color(base, 0.21))
	canvas.draw_rect(area, Color("#435a59", 0.53), false)
	_corners(canvas, area, tint, 7)
	if confirmed < 1.0:
		canvas.draw_circle(area.end, 2.0, tint)


static func _draw_link(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	var preview := smoothstep(6.25, 7.25, time)
	if preview <= 0.0:
		return
	var confirmed := smoothstep(7.27, 7.85, time)
	var color := WARM.lerp(MINT, confirmed)
	for index in 26:
		var phase := index / 26.0
		if phase >= preview:
			break
		var a := _point_at(LINK, phase)
		var b := _point_at(LINK, phase + lerpf(0.021, 0.039, confirmed))
		canvas.draw_line(origin + a.round(), origin + b.round(), Color(INK, 0.70), 3.0)
		canvas.draw_line(origin + a.round(), origin + b.round(), Color(color, 0.88), 1.0)
	if confirmed >= 0.65:
		for index in 4:
			var phase := fposmod(time * 0.17 + index * 0.26, 1.0)
			var arrow := origin + _point_at(LINK, phase).round()
			canvas.draw_rect(Rect2(arrow - Vector2.ONE, Vector2(3, 2)), Color(color, 0.92))


static func _draw_equipment(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	_stamp(canvas, origin + Vector2(39, 61), TIRE, Vector2(14, 14))
	_stamp(canvas, origin + Vector2(111, 28), GLASS, Vector2(14, 14))
	var pickup := smoothstep(9.82, PICKUP, time)
	_stamp(canvas, origin + TARGET, SCRAP, Vector2(21, 21), 1.0 - pickup)
	if time >= 8.93 and time < PICKUP:
		_corners(canvas, Rect2(origin + TARGET - Vector2(9, 9), Vector2(18, 18)), MINT, 4)
	if time >= CUES[2]:
		var center := device_position(time)
		var step := device_position(time + 0.055) - device_position(time - 0.055)
		var heading := 2 if time < 10.25 else 0
		if step.length_squared() > 0.045:
			heading = posmod(roundi(step.angle() / (PI * 0.5)), COLLECTOR.size())
		_stamp(canvas, origin + center, COLLECTOR[heading], Vector2(20, 20))
		var load := pickup * (1.0 - smoothstep(11.88, 12.38, time))
		_stamp(canvas, origin + center - Vector2(0, 6), LOAD, Vector2(10, 7), load)
	if time >= CUES[4]:
		_lamp(canvas, origin + Vector2(179, 58), WARM.lerp(MINT, smoothstep(7.27, 7.85, time)))
	if time >= CUES[6]:
		var gate := smoothstep(14.12, 14.50, time) * (1.0 - smoothstep(15.32, 15.72, time))
		var opening := Rect2(origin + Vector2(244, 47), Vector2(15, roundf(gate * 9.0)))
		canvas.draw_rect(opening, Color("#273e49"))
		var opacity := smoothstep(12.22, 12.60, time) * (1.0 - smoothstep(14.94, 15.28, time))
		_stamp(canvas, origin + crate_position(time), CRATE, Vector2(15, 13), opacity)
		_lamp(canvas, origin + Vector2(270, 54), WARM.lerp(MINT, smoothstep(15.16, 15.47, time)))


static func _point_at(path: Array[Vector2], fraction: float) -> Vector2:
	var length := 0.0
	for index in range(1, path.size()):
		length += path[index - 1].distance_to(path[index])
	var remaining := clampf(fraction, 0.0, 1.0) * length
	for index in range(1, path.size()):
		var segment := path[index - 1].distance_to(path[index])
		if remaining <= segment:
			return path[index - 1].lerp(path[index], remaining / segment)
		remaining -= segment
	return path.back()


static func _corners(canvas: CanvasItem, rect: Rect2, color: Color, length: int) -> void:
	var leg := minf(float(length), minf(rect.size.x, rect.size.y) * 0.5)
	for corner: Vector2 in [Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN, Vector2.ONE]:
		var at := rect.position + corner * rect.size
		var sign_at := Vector2.ONE - corner * 2.0
		var horizontal := at + Vector2(sign_at.x * leg, 0)
		var vertical := at + Vector2(0, sign_at.y * leg)
		var outline := Color("#4e493c", color.a * 0.90)
		canvas.draw_line(at, horizontal, outline, 3.0)
		canvas.draw_line(at, vertical, outline, 3.0)
		canvas.draw_line(at, horizontal, color)
		canvas.draw_line(at, vertical, color)


static func _stamp(canvas: CanvasItem, center: Vector2, texture: Texture2D, extent: Vector2, alpha := 1.0) -> void:
	if alpha > 0.0:
		canvas.draw_texture_rect(texture, Rect2((center - extent * 0.5).round(), extent), false,
			Color(1.0, 1.0, 1.0, alpha))


static func _lamp(canvas: CanvasItem, at: Vector2, tint: Color) -> void:
	canvas.draw_rect(Rect2(at - Vector2.ONE, Vector2(5, 4)), INK)
	canvas.draw_rect(Rect2(at, Vector2(3, 2)), tint)
