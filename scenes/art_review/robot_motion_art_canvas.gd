extends RefCounted

const MOTIONS := preload("res://assets/robot/terrain_motion/collector_terrain_motion.tres")
const GRIP := preload("res://scenes/art_review/robot_grip_art_anchors.gd")
const LOAD := preload("res://assets/waste/broken_cabinet.png")
const ROCK := preload("res://assets/props/desert_boulder.png")
const SCRUB := preload("res://assets/props/dry_scrub.png")
const REEDS := preload("res://assets/props/river_reeds.png")
const WALL := preload("res://assets/props/ruin_broken_wall.png")
const RIG := preload("res://assets/props/yard_bollard.png")
const BASES := [
	preload("res://assets/ground/desert_base.png"),
	preload("res://assets/ground/river_base.png"),
	preload("res://assets/ground/sea_base.png"),
	preload("res://assets/ground/ruin_base.png"),
]
const MARKS := [
	null,
	null,
	preload("res://assets/ground/sea_detail.png"),
	preload("res://assets/ground/ruin_detail.png"),
]
const DIRECTIONS := ["east", "south", "west", "north"]
const AXES := [Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT, Vector2.UP]
const SIZE := Vector2(212, 96)
const VIEW := Rect2(Vector2.ZERO, SIZE)
const SCALE := 2.0
const GRIP_POSE_SPACING := GRIP.POSE_SPACING
const SAND_PRESS := Color("#8b704c")
const SAND_RIM := Color("#e9c98a")
const SAND_RIPPLES := [
	Vector2(24, 30), Vector2(71, 17), Vector2(150, 15), Vector2(183, 29),
	Vector2(33, 68), Vector2(109, 78), Vector2(156, 69), Vector2(192, 56),
]
const WAKE_LIGHT := Color("#a5d2c5")
const WAKE_SHADE := Color("#397f81")


static func animation(clip: String, direction: int) -> StringName:
	return StringName("%s_%s" % [clip, DIRECTIONS[direction]])


static func frame_art(clip: String, direction: int, frame: int) -> Texture2D:
	return MOTIONS.get_frame_texture(animation(clip, direction), frame)


static func paint(canvas: CanvasItem, origin: Vector2, form: int, clip: String, direction: int,
		frame: int, progress: float, time: float) -> void:
	_draw_ground(canvas, origin, form)
	var axis: Vector2 = AXES[direction]
	var center := SIZE * 0.5
	var position := center
	var distance := 104.0 if axis.x != 0 else 42.0
	match form:
		0:
			_sprite(canvas, origin, ROCK, Vector2(18, 7))
			_sprite(canvas, origin, SCRUB, Vector2(176, 72))
			if clip == "sand_drive":
				position += axis * (progress - 0.5) * distance
				var start := center - axis * distance * 0.5
				_draw_sand_tracks(canvas, origin, start, axis, progress * distance)
		1:
			position = _draw_float_pass(canvas, origin, axis, clip, distance, progress, time)
		2:
			_draw_seabed(canvas, origin)
			if clip == "dive_swim":
				position += axis * (progress - 0.5) * distance
			elif clip == "dive_down" or clip == "dive_up":
				var depth := progress if clip == "dive_down" else 1.0 - progress
				position.y += lerpf(-13.0, 13.0, smoothstep(0.0, 1.0, depth))
				_draw_ripple(canvas, origin, position, minf(depth * 2.0, 1.0))
			_draw_water(canvas, origin, time, true)
			var heading := axis
			if clip == "dive_turn":
				var next_axis: Vector2 = AXES[(direction + 1) % AXES.size()]
				heading = axis.lerp(next_axis, smoothstep(0.0, 1.0, progress)).normalized()
			_draw_bubbles(canvas, origin, position, heading, time)
		3:
			_sprite(canvas, origin, WALL, Vector2(7, 2), 0.8)
			_sprite(canvas, origin, RIG, Vector2(183, 12))
			_sprite(canvas, origin, RIG, Vector2(187, 56))
			position -= axis * (18.0 if axis.x != 0 else 16.0)
	position = position.round()
	if form == 3:
		_draw_cargo(canvas, origin, position, direction, frame)
	var texture := frame_art(clip, direction, frame)
	var size := texture.get_size() * SCALE
	_sprite(canvas, origin, texture, position - size * 0.5, SCALE)


static func cargo_contact(position: Vector2, direction: int, frame: int) -> Vector2:
	var wrist: Vector2 = GRIP.WRISTS[direction][frame]
	var axis: Vector2 = AXES[direction]
	return position + (wrist + axis * 2.0) * SCALE


static func _draw_cargo(canvas: CanvasItem, origin: Vector2, position: Vector2, direction: int, frame: int) -> void:
	var ground_contact := cargo_contact(position, direction, GRIP.CLAMP_FRAME)
	var contact := ground_contact
	if frame >= GRIP.CLAMP_FRAME and frame < GRIP.RELEASE_FRAME:
		contact = cargo_contact(position, direction, frame)
	var shadow := Vector2(contact.x - 13, ground_contact.y + 12)
	canvas.draw_rect(Rect2(origin + shadow, Vector2(26, 4)), Color("#263640", 0.40))
	var at := contact - Vector2(LOAD.get_width(), LOAD.get_height() * 0.58)
	_sprite(canvas, origin, LOAD, at.round(), SCALE)


static func _draw_ground(canvas: CanvasItem, origin: Vector2, form: int) -> void:
	if form == 0:
		_draw_sand_ground(canvas, origin)
		return
	if form == 1:
		canvas.draw_texture_rect(BASES[1], Rect2(origin, SIZE), false)
		return
	for y in 6:
		for x in 14:
			var at := Vector2(x, y) * 16
			var tile: Texture2D = MARKS[form] if (x * 19 + y * 7) % 5 < 2 else BASES[form]
			_sprite(canvas, origin, tile, at)
	if form == 3:
		for x in range(6, 196, 21):
			canvas.draw_rect(Rect2(origin + Vector2(x, 84), Vector2(9, 1)), Color("#c4ad74"))


static func _draw_sand_ground(canvas: CanvasItem, origin: Vector2) -> void:
	canvas.draw_texture_rect(BASES[0], Rect2(origin, SIZE), false)
	for index in 64:
		var point := Vector2(4 + (index * 43 + index * index * 7) % 202,
				4 + (index * 17 + index * index * 3) % 86)
		var tone := Color(SAND_PRESS, 0.16) if index % 3 != 0 else Color(SAND_RIM, 0.36)
		canvas.draw_rect(Rect2(origin + point, Vector2(1 + index % 3, 1)), tone)
	for index in SAND_RIPPLES.size():
		var point: Vector2 = origin + SAND_RIPPLES[index]
		var length := 5 + index * 7 % 9
		canvas.draw_rect(Rect2(point, Vector2(length, 1)), Color(SAND_PRESS, 0.16))
		canvas.draw_rect(Rect2(point + Vector2(2, 1), Vector2(length - 2, 1)), Color(SAND_RIM, 0.52))
		canvas.draw_rect(Rect2(point + Vector2(length + 3, -1), Vector2(2 + index % 4, 1)),
				Color(SAND_PRESS, 0.10))


static func _draw_float_pass(canvas: CanvasItem, origin: Vector2, axis: Vector2, clip: String,
		distance: float, progress: float, time: float) -> Vector2:
	var shore_axis := Vector2.ZERO
	if clip != "float_sail":
		shore_axis = axis if clip == "float_enter" else -axis
		distance *= 0.67
		_draw_shore(canvas, origin, shore_axis)
	_draw_water(canvas, origin, time, false, shore_axis)

	var start := SIZE * 0.5 - axis * distance * 0.5
	var position := (start + axis * distance * progress).round()
	var lingering_age := 16.0 * smoothstep(0.60, 1.0, progress) if clip == "float_exit" else 0.0
	_draw_wake(canvas, origin, start, axis, distance * progress, shore_axis, lingering_age)
	if shore_axis != Vector2.ZERO:
		_draw_shore_ripple(canvas, origin, position, shore_axis)
	return position


static func _shore_edge(band: float, span: float) -> float:
	return span * 0.5 + roundf(sin(band * 0.10) * 5.0 + sin(band * 0.035) * 7.0)


static func _shore_depth(point: Vector2, axis: Vector2) -> float:
	var horizontal := axis.x != 0.0
	var across := point.y if horizontal else point.x
	var edge := _shore_edge(2.0 * floorf(across * 0.5), SIZE.x if horizontal else SIZE.y)
	var along := point.x if horizontal else point.y
	return (along + 0.5 - edge) * (axis.x + axis.y)


static func _draw_shore(canvas: CanvasItem, origin: Vector2, axis: Vector2) -> void:
	var horizontal := axis.x != 0.0
	var span := SIZE.y if horizontal else SIZE.x
	var depth := SIZE.x if horizontal else SIZE.y
	var positive := axis.dot(Vector2.ONE) > 0.0
	for band in range(0, int(span), 2):
		var edge := _shore_edge(band, depth)
		var start := 0.0 if positive else edge
		var width := edge if positive else depth - edge
		var dry := Rect2(start, band, width, 2) if horizontal else Rect2(band, start, 2, width)
		canvas.draw_rect(Rect2(origin + dry.position, dry.size), Color("#c2a478"))
		var slope_at := edge if positive else edge - 6.0
		var shoal := Rect2(slope_at, band, 6, 2) if horizontal else Rect2(band, slope_at, 2, 6)
		canvas.draw_rect(Rect2(origin + shoal.position, shoal.size), Color("#8fb9a2", 0.32))
		var rim_at := edge - 2.0 if positive else edge
		var damp := Rect2(rim_at, band, 2, 2) if horizontal else Rect2(band, rim_at, 2, 2)
		canvas.draw_rect(Rect2(origin + damp.position, damp.size), Color("#a99374"))
		if band % 13 < 3:
			var rim := Vector2(edge if positive else edge - 1.0, band)
			if not horizontal:
				rim = Vector2(rim.y, rim.x)
			var end := rim + (Vector2.DOWN if horizontal else Vector2.RIGHT)
			_surface_stroke(canvas, origin, rim, end,
					Color(WAKE_LIGHT, 0.34), axis)
		if band % 4 == 0:
			var p := Vector2(edge - 11 if positive else edge + 10, band)
			if not horizontal:
				p = Vector2(p.y, p.x)
			canvas.draw_rect(Rect2(origin + p, Vector2(3, 1)), Color("#a9916d"))
	var reed_position := Vector2(34, 9) if positive else Vector2(166, 69)
	if not horizontal:
		reed_position = Vector2(27, 11) if positive else Vector2(163, 67)
	_sprite(canvas, origin, REEDS, reed_position)


static func _draw_seabed(canvas: CanvasItem, origin: Vector2) -> void:
	_sprite(canvas, origin, ROCK, Vector2(16, 14), 1.0, Color("#8eafa9"))
	_sprite(canvas, origin, ROCK, Vector2(158, 66), 1.08, Color("#84a5a5"))
	_sprite(canvas, origin, SCRUB, Vector2(173, 18), 0.9, Color("#76a49c"))
	_sprite(canvas, origin, SCRUB, Vector2(42, 67), 0.9, Color("#86b1ab"))


static func _draw_sand_tracks(canvas: CanvasItem, origin: Vector2, start: Vector2,
		axis: Vector2, distance: float) -> void:
	var side_view := axis.x != 0.0
	var normal := Vector2.DOWN if side_view else Vector2.RIGHT
	var rear_contact := start - axis * (17.0 if side_view else 5.0)
	var stride := 4 if side_view else 3
	var fade_length := 65.0 if side_view else 38.0
	# The side view foreshortens the space between treads. Both rows sit below the body.
	var lanes := PackedVector2Array([Vector2(0, 13), Vector2(0, 20)]) if side_view \
			else PackedVector2Array([Vector2(-15, 16), Vector2(15, 16)])
	for lane in lanes.size():
		for stamp in floori(distance / stride) + 1:
			var offset := float(stamp * stride + posmod(stamp + lane, 2))
			if posmod(stamp * 3 + lane * 7, 13) == 7:
				continue
			var age := distance - offset
			var strength := smoothstep(0.0, 4.0, age) * (1.0 - smoothstep(9.0, fade_length, age))
			if strength <= 0.0:
				continue
			var point := (rear_contact + axis * offset + lanes[lane]).round()
			if not VIEW.grow(-4).has_point(point):
				continue
			var length := (2 if side_view else 1) + posmod(stamp + lane, 2)
			var width := 2 if side_view else 4
			var patch_size := Vector2(length, width) if side_view else Vector2(width, length)
			canvas.draw_rect(Rect2(origin + point - (patch_size * 0.5).floor(), patch_size),
					Color(SAND_PRESS, strength * (0.32 if lane == 1 else 0.24)))
			if posmod(stamp + lane, 4) != 1:
				var grain := point + normal * (2.0 if side_view else 3.0)
				var edge_size := Vector2(2, 1) if side_view else Vector2(1, 2)
				canvas.draw_rect(Rect2(origin + grain, edge_size), Color(SAND_RIM, 0.56 * strength))


static func _draw_wake(canvas: CanvasItem, origin: Vector2, start: Vector2, axis: Vector2,
		distance: float, shore_axis: Vector2, lingering_age: float) -> void:
	var side_view := axis.x != 0.0
	var rear := start + Vector2(0, 12 if side_view else 6) - axis * (20.0 if side_view else 12.0)
	var normal := Vector2(-axis.y, axis.x)
	var half_width := 3.0 if side_view else 14.0
	var fade_length := 56.0 if side_view else 36.0
	for stamp in floori(distance / 4.0) + 1:
		for side: int in [-1, 1]:
			var offset := stamp * 4.0 + (1.0 if side == 1 else 0.0)
			var age := distance - offset
			var strength := smoothstep(0.0, 4.0, age)
			strength *= 1.0 - smoothstep(7.0, fade_length, age + lingering_age)
			if strength <= 0.0 or (age > 15.0 and posmod(stamp * 3 + side, 8) == 2):
				continue
			var length := 2.0 + posmod(stamp + side, 2)
			var end_offset := maxf(0.0, offset - length)
			var near := _wake_point(rear, axis, normal * side, half_width, offset, age)
			var far := _wake_point(rear, axis, normal * side, half_width, end_offset,
					distance - end_offset)
			_surface_stroke(canvas, origin, near + Vector2.DOWN, far + Vector2.DOWN,
					Color(WAKE_SHADE, strength * 0.26), shore_axis)
			_surface_stroke(canvas, origin, near, far, Color(WAKE_LIGHT, strength * 0.43), shore_axis)


static func _wake_point(rear: Vector2, axis: Vector2, normal: Vector2, half_width: float,
		offset: float, age: float) -> Vector2:
	var spread := 5.0 * (1.0 - exp(-age / 16.0)) + age * 0.055
	return rear + axis * offset + normal * (half_width + spread)


static func _draw_shore_ripple(canvas: CanvasItem, origin: Vector2, position: Vector2,
		axis: Vector2) -> void:
	var side_view := axis.x != 0.0
	var contact := position + Vector2(0, 11 if side_view else 6) + axis * (18.0 if side_view else 10.0)
	var depth := _shore_depth(contact, axis)
	var strength := smoothstep(0.0, 4.0, depth) * (1.0 - smoothstep(8.0, 21.0, depth))
	if strength <= 0.0:
		return
	var normal := Vector2(-axis.y, axis.x)
	for side: int in [-1, 1]:
		var point := contact + normal * side * (5.0 if side_view else 13.0)
		_surface_stroke(canvas, origin, point, point + axis * 3 + normal * side * 2,
				Color(WAKE_LIGHT, strength * 0.56), axis)
		var foam := point + axis * (4.0 + depth * 0.32) + normal * side * 4
		_surface_stroke(canvas, origin, foam, foam + axis + normal * side,
				Color(WAKE_LIGHT, strength * 0.31), axis)


static func _surface_stroke(canvas: CanvasItem, origin: Vector2, from: Vector2, to: Vector2,
		tint: Color, shore_axis: Vector2) -> void:
	var start := from.round()
	var end := to.round()
	var steps := maxi(1, int(maxf(absf(end.x - start.x), absf(end.y - start.y))))
	var previous := Vector2.INF
	for step in steps + 1:
		var point := start.lerp(end, float(step) / steps).round()
		if point == previous or not VIEW.has_point(point):
			continue
		previous = point
		if shore_axis == Vector2.ZERO or _shore_depth(point, shore_axis) > 0.0:
			canvas.draw_rect(Rect2(origin + point, Vector2.ONE), tint)


static func _draw_water(canvas: CanvasItem, origin: Vector2, time: float,
		submerged: bool, shore_axis: Vector2 = Vector2.ZERO) -> void:
	var count := 28 if submerged else 19
	var speed := 9.0 if submerged else 5.0
	var tint := Color("#8fbdc8", 0.36) if submerged else Color(WAKE_LIGHT, 0.30)
	for index in count:
		var x := fposmod(index * 53 + time * speed, 199.0) + 2.0
		var y := fposmod(index * 29 + sin(time + index) * 2.0, 91.0) + 2.0
		var point := Vector2(floorf(x), floorf(y))
		if submerged:
			canvas.draw_rect(Rect2(origin + point, Vector2(3 + index % 6, 1)), tint)
		else:
			var amount := 0.65 + 0.35 * sin(time * 2.3 + index)
			_surface_stroke(canvas, origin, point, point + Vector2(2 + index % 6, 0),
					Color(tint, tint.a * amount), shore_axis)


static func _draw_ripple(canvas: CanvasItem, origin: Vector2, at: Vector2, phase: float) -> void:
	var radius := 17.0 + phase * 10.0
	var tint := Color("#d2e7d9", 0.72 * (1.0 - phase))
	var center := (at + Vector2(0, 12)).round()
	for side in [-1, 1]:
		var point := (center + Vector2(radius * side, 0)).round()
		canvas.draw_line(origin + point, origin + point + Vector2(3 * side, 2), tint)
		canvas.draw_rect(Rect2(origin + point + Vector2(-2, 3), Vector2(4, 1)), tint)


static func _draw_bubbles(canvas: CanvasItem, origin: Vector2, at: Vector2, axis: Vector2, time: float) -> void:
	for index in 5:
		var lift := fposmod(time * 18.0 + index * 7.0, 27.0)
		var point := (at - axis * (18.0 + index * 4.0) + Vector2(index % 3 * 3, -lift)).round()
		if VIEW.grow(-4).has_point(point):
			var size := Vector2.ONE * (2 + index % 3)
			canvas.draw_rect(Rect2(origin + point, size), Color("#a8d9d9", 0.85 - lift * 0.020), false)


static func _sprite(canvas: CanvasItem, origin: Vector2, texture: Texture2D,
		at: Vector2, scale: float = 1.0, tint: Color = Color.WHITE) -> void:
	var target := Rect2(at.round(), (texture.get_size() * scale).round())
	var clip := target.intersection(VIEW)
	if clip.has_area():
		var sample := texture.get_size() / target.size
		var region := Rect2((clip.position - target.position) * sample, clip.size * sample)
		canvas.draw_texture_rect_region(texture, Rect2(origin + clip.position, clip.size), region, tint)
