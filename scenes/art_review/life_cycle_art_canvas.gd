extends RefCounted

const SIZE := Vector2(212, 104)
const RIVER := preload("res://assets/wildlife/life_cycle/river_nursery.png")
const MEADOW := preload("res://assets/wildlife/life_cycle/meadow_nursery.png")
const ADULT := preload("res://assets/wildlife/life_cycle/river_adult.png")
const FRY := preload("res://assets/wildlife/life_cycle/river_fry.png")
const HOST := preload("res://assets/wildlife/life_cycle/host_stem.png")
const BUTTERFLY := preload("res://assets/wildlife/life_cycle/butterfly_cycle.png")
const EMPTY_SHELL := preload("res://assets/wildlife/life_cycle/butterfly_empty_shell.png")
const FISH_CUES := [0.0, 1.19, 2.74, 4.68, 6.58]
const FISH_INSPECT := [0.0, 1.94, 3.88, 5.69, 8.82]
const BUTTERFLY_CUES: Array[float] = [0.0, 1.82, 3.28, 5.42, 7.34, 8.98, 12.38]
const BUTTERFLY_INSPECT := [0.0, 2.86, 4.70, 6.79, 8.24, 11.55, 14.52]
const BUTTERFLY_TAKEOFF := 12.74
const FISH_EGGS: Array[Vector2] = [
	Vector2(47, 66), Vector2(55, 62), Vector2(62, 68), Vector2(52, 72), Vector2(60, 75),
]
const FRY_SPAWN: Array[float] = [1.25, 1.43, 1.64, 1.88, 2.07]
const FRY_DARTS: Array[Vector2] = [
	Vector2(10, -8), Vector2(-9, 6), Vector2(12, 4), Vector2(3, 10), Vector2(-5, 9),
]
const FRY_JOIN_AGE: Array[float] = [2.60, 2.97, 2.53, 3.12, 2.78]
const FRY_LAGS: Array[float] = [0.84, 1.13, 1.42, 1.68, 1.94]
const FRY_LANES: Array[float] = [-8.0, 8.0, -11.0, 11.0, 0.0]
const FRY_RHYTHMS: Array[float] = [1.37, 1.08, 1.64, 1.17, 1.48]
const HOST_ORIGIN := Vector2(54, 5)
const STEM_ANCHOR := HOST_ORIGIN + Vector2(82, 29)
const BUTTERFLY_CELL := Vector2(40, 44)
const PALE_WATER := Color("#a2c6ac")
const EGG_CORE := Color("#d0d7ab")


static func cues(mode: int) -> Array:
	return FISH_CUES if mode == 0 else BUTTERFLY_CUES


static func inspections(mode: int) -> Array:
	return FISH_INSPECT if mode == 0 else BUTTERFLY_INSPECT


static func end(mode: int) -> float:
	return inspections(mode).back()


static func stage_at(mode: int, time: float) -> int:
	var points := cues(mode)
	var stage := 0
	for index in range(1, points.size()):
		if time >= points[index]:
			stage = index
	return stage


static func paint(canvas: CanvasItem, origin: Vector2, mode: int, time: float) -> void:
	if mode == 0:
		_paint_river(canvas, origin, time)
	else:
		_paint_meadow(canvas, origin, time)


static func school_route(time: float) -> Vector2:
	var angle := -2.68 + time * 0.54
	return Vector2(126 + 54 * cos(angle), 62 + 23 * sin(angle))


static func school_heading(time: float) -> Vector2:
	return (school_route(time + 0.04) - school_route(time - 0.04)).normalized()


static func fry_position(index: int, time: float) -> Vector2:
	var age := maxf(time - FRY_SPAWN[index], 0.0)
	var rhythm := age * FRY_RHYTHMS[index] + index * 1.3
	var moment := time - FRY_LAGS[index] + 0.18 * sin(rhythm * 2.6) + 0.05 * sin(rhythm * 4.7)
	var direction := school_heading(moment)
	var side := Vector2(-direction.y, direction.x)
	var spread := 1.0 + 0.37 * sin(rhythm * 1.65)
	var lane := FRY_LANES[index] * spread + 2.6 * sin(rhythm * 2.15 + 0.9)
	var school := school_route(moment) + side * lane

	var dart: Vector2 = FRY_DARTS[index]
	var turn := 0.91 if index % 2 == 0 else -0.91
	var first := smoothstep(0.03, 0.41 + index * 0.045, age)
	var second := smoothstep(0.50 + index * 0.06, 1.14 + index * 0.07, age)
	var local: Vector2 = FISH_EGGS[index] + dart * first + dart.rotated(turn) * (0.54 * second)
	return local.lerp(school, smoothstep(0.36 + index * 0.09, FRY_JOIN_AGE[index], age))


static func _paint_river(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	canvas.draw_texture(RIVER, origin)
	_draw_current(canvas, origin, time)
	for index in FISH_EGGS.size():
		var hatch := smoothstep(FRY_SPAWN[index], FRY_SPAWN[index] + 0.32, time)
		var nest: Vector2 = origin + FISH_EGGS[index]
		canvas.draw_rect(Rect2(nest - Vector2(2, 1), Vector2(4, 3)), Color("#446e6e", 0.50))
		canvas.draw_rect(Rect2(nest - Vector2.ONE, Vector2(2, 2)), Color(EGG_CORE, 0.74 * (1.0 - hatch)))
		canvas.draw_rect(Rect2(nest, Vector2.ONE), Color("#c3b77e", 0.83 * (1.0 - hatch)))
	for index in 2:
		var sample := time - index * 0.54
		var heading := school_heading(sample)
		var normal := Vector2(-heading.y, heading.x)
		var center := school_route(sample) + normal * (8.0 - index * 18.0)
		_draw_fish(canvas, origin, ADULT, center, heading, 16, 1.63, time * 8.0 + index * 1.7, 1.0)
	for index in FISH_EGGS.size():
		var hatch := smoothstep(FRY_SPAWN[index], FRY_SPAWN[index] + 0.30, time)
		if hatch <= 0.0:
			continue
		var center := fry_position(index, time)
		var direction := fry_position(index, time + 0.11) - fry_position(index, time - 0.08)
		var heading: Vector2 = FRY_DARTS[index] if direction.is_zero_approx() else direction
		var age := time - FRY_SPAWN[index]
		var cadence := age * (6.0 + FRY_RHYTHMS[index] * 3.7)
		var stroke := cadence + 0.7 * sin(age * FRY_RHYTHMS[index] * 2.6) + index * 1.35
		_draw_fish(canvas, origin, FRY, center, heading, 12, 1.20, stroke, hatch)


static func _draw_current(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	for index in 25:
		var x := fposmod(index * 37.0 + time * 4.4, 163.0) + 41.0
		var y := posmod(index * 17, 58) + 40
		var pulse := 0.13 + 0.11 * sin(time * 1.35 + index)
		var at := origin + Vector2(floorf(x), y)
		canvas.draw_rect(Rect2(at, Vector2(2 + posmod(index * 3, 6), 1)), Color(PALE_WATER, pulse))
	for index in 6:
		var phase := fposmod(time * 0.8 + index * 0.21, 1.0)
		var y := 72.0 - phase * 13.0
		var bubble := origin + Vector2(32 + index * 5, roundf(y))
		canvas.draw_rect(Rect2(bubble, Vector2.ONE), Color(PALE_WATER, 0.28 * sin(phase * PI)))


static func _draw_fish(canvas: CanvasItem, origin: Vector2, atlas: Texture2D, center: Vector2,
		direction: Vector2, cell: int, scale_factor: float, stroke: float, opacity: float) -> void:
	var heading := posmod(roundi(direction.angle() / (PI / 4.0)), 8)
	var frame := posmod(floori(stroke), 4)
	var size := Vector2.ONE * cell
	var rectangle := Rect2((origin + center - size * scale_factor * 0.5).round(), (size * scale_factor).round())
	var source := Rect2(Vector2(frame * cell, heading * cell), size)
	canvas.draw_texture_rect_region(atlas, rectangle, source, Color(1, 1, 1, opacity))


static func flight_position(time: float) -> Vector2:
	var progress := smoothstep(BUTTERFLY_TAKEOFF, BUTTERFLY_INSPECT.back(), time)
	var start := STEM_ANCHOR + Vector2(0, 23)
	return Vector2(lerpf(start.x, 187, progress), lerpf(start.y, 41, progress) - sin(progress * PI) * 7.0)


static func butterfly_pose(stage: int, time: float) -> Vector2i:
	match stage:
		0:
			return Vector2i(posmod(floori(time * 8.0), 8), 0)
		4:
			return Vector2i(7, 3)
		5:
			var opening := smoothstep(BUTTERFLY_CUES[5], BUTTERFLY_CUES[6] - 0.54, time)
			return Vector2i(roundi(opening * 7.0), 4)
		6:
			var flap_time := time - BUTTERFLY_CUES[6]
			return Vector2i(posmod(floori(flap_time * 15.0), 8), 5)
		_:
			var progress := inverse_lerp(BUTTERFLY_CUES[stage], BUTTERFLY_CUES[stage + 1], time)
			return Vector2i(clampi(floori(progress * 8.0), 0, 7), stage)


static func _paint_meadow(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	canvas.draw_texture(MEADOW, origin)
	canvas.draw_texture(HOST, origin + HOST_ORIGIN)
	var stage := stage_at(1, time)
	var fixed_position := STEM_ANCHOR - Vector2(20, 2)
	var position := fixed_position
	if stage == 0:
		var on_leaf := Vector2(74, 58).lerp(Vector2(98, 55), smoothstep(0.0, 0.81, time))
		var tail := on_leaf.lerp(STEM_ANCHOR, smoothstep(0.79, BUTTERFLY_CUES[1], time))
		position = tail - Vector2(20, 12)
	elif stage == 6:
		canvas.draw_texture(EMPTY_SHELL, origin + fixed_position)
		position = flight_position(time) - Vector2(20, 22)
	var pose := butterfly_pose(stage, time)
	canvas.draw_texture_rect_region(BUTTERFLY, Rect2(origin + position.round(), BUTTERFLY_CELL),
			Rect2(Vector2(pose) * BUTTERFLY_CELL, BUTTERFLY_CELL))
