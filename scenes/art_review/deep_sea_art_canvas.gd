extends RefCounted

const SIZE := Vector2(304, 112)
const COAST := preload("res://assets/industry/deep_sea/coastal_cutaway.png")
const INTAKE := preload("res://assets/industry/deep_sea/deep_intake.png")
const CONDUIT := preload("res://assets/industry/deep_sea/transfer_conduit.png")
const PLATFORM := preload("res://assets/industry/deep_sea/shore_platform.png")
const ROLLERS := preload("res://assets/industry/deep_sea/outfeed_rollers.png")
const CARGO := preload("res://assets/industry/deep_sea/sealed_cargo.png")
const SCRAP := preload("res://assets/waste/wreck_fragment.png")

const CUES: Array[float] = [0.0, 0.84, 2.72, 5.10, 7.95]
const INSPECTIONS: Array[float] = [0.0, 1.96, 4.20, 6.59, 8.90]
const BELT_START := 5.42
const BELT_STOP := 7.95
const MINT := Color("#91d4b0")
const AMBER := Color("#d5aa68")


static func stage_at(time: float) -> int:
	for index in range(CUES.size() - 1, 0, -1):
		if time >= CUES[index]:
			return index
	return 0


static func belt_frame(time: float) -> int:
	return posmod(floori((clampf(time, BELT_START, BELT_STOP) - BELT_START) * 12.0), 4)


static func intake_open(time: float) -> float:
	return smoothstep(0.93, 1.52, time) * (1.0 - smoothstep(2.43, 2.86, time))


static func output_position(time: float) -> Vector2:
	return Vector2(lerpf(254.0, 286.0, smoothstep(5.48, BELT_STOP, time)), 56.0)


static func pipe_position(time: float) -> Vector2:
	var travel := smoothstep(2.71, 5.19, time)
	if travel < 0.23:
		return Vector2(127, 80).lerp(Vector2(153, 80), travel / 0.23)
	if travel < 0.74:
		return Vector2(153, 80).lerp(Vector2(188, 51), (travel - 0.23) / 0.51)
	return Vector2(188, 51).lerp(Vector2(228, 51), (travel - 0.74) / 0.26)


static func paint(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	canvas.draw_texture(COAST, origin)
	_draw_water(canvas, origin, time)
	canvas.draw_texture(CONDUIT, origin + Vector2(124, 29))
	var pipe_visibility := smoothstep(3.16, 3.60, time) * (1.0 - smoothstep(4.49, 4.91, time))
	_draw_centered(canvas, origin + pipe_position(time), CARGO, Vector2(9, 7), pipe_visibility)

	canvas.draw_texture(INTAKE, origin + Vector2(45, 54))
	var inbound := smoothstep(1.21, 2.42, time)
	var scrap_position := Vector2(17, 92).lerp(Vector2(75, 85), inbound)
	var scrap_visibility := 1.0 - smoothstep(2.17, 2.49, time)
	_draw_centered(canvas, origin + scrap_position, SCRAP, Vector2(17, 15), scrap_visibility)
	var opening := intake_open(time)
	_draw_gate(canvas, origin + Vector2(57, 79), 34, 14, opening)
	_indicator(canvas, origin + Vector2(107, 80), MINT if opening > 0.5 else AMBER)

	canvas.draw_texture(PLATFORM, origin + Vector2(194, 14))
	var belt_rect := Rect2(origin + Vector2(255, 55), Vector2(36, 8))
	var belt_cell := Rect2(Vector2(belt_frame(time) * 36, 0), belt_rect.size)
	canvas.draw_texture_rect_region(ROLLERS, belt_rect, belt_cell)
	var outlet := smoothstep(5.16, 5.53, time) * (1.0 - smoothstep(6.53, 6.89, time))
	_draw_gate(canvas, origin + Vector2(245, 47), 10, 9, outlet)
	_draw_centered(canvas, origin + output_position(time), CARGO, Vector2(16, 13), smoothstep(5.49, 5.82, time))
	_indicator(canvas, origin + Vector2(235, 20), MINT if time >= BELT_START else AMBER)
	_indicator(canvas, origin + Vector2(288, 69), MINT if time >= BELT_STOP else AMBER)


static func _draw_water(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	for index in 31:
		var y := 6 + posmod(index * 17, 101)
		var x := 4 + floorf(fposmod(index * 79 + time * 7.0, 126.0))
		var shimmer := 0.12 + 0.15 * pow(sin(time * 1.5 + index), 2)
		canvas.draw_rect(Rect2(origin + Vector2(x, y), Vector2(3 + index % 6, 1)), Color("#abd0c8", shimmer))
	if time >= CUES[1] and time < CUES[2]:
		for index in 7:
			var bubble := fposmod((time - CUES[1]) * 0.79 + index * 0.2, 1.0)
			var at := Vector2(52 + index * 2 + sin(bubble * TAU + index) * 2,
				81 - bubble * (14 + index))
			canvas.draw_rect(Rect2(origin + at.round(), Vector2.ONE), Color("#bbdacb", 0.55 * sin(bubble * PI)))


static func _draw_gate(canvas: CanvasItem, at: Vector2, width: int, height: int, open: float) -> void:
	var remaining := roundi(lerpf(height, 1, open))
	canvas.draw_rect(Rect2(at, Vector2(width, remaining)), Color("#41616d"))
	for y in range(0, remaining - 1, 3):
		canvas.draw_rect(Rect2(at + Vector2(1, y), Vector2(width - 2, 1)), Color("#77918d"))
	canvas.draw_rect(Rect2(at + Vector2(0, remaining - 1), Vector2(width, 1)), AMBER)


static func _draw_centered(canvas: CanvasItem, at: Vector2, texture: Texture2D, extent: Vector2, alpha: float) -> void:
	if alpha > 0.0:
		canvas.draw_texture_rect(texture, Rect2((at - extent * 0.5).round(), extent), false, Color(1, 1, 1, alpha))


static func _indicator(canvas: CanvasItem, at: Vector2, tone: Color) -> void:
	canvas.draw_rect(Rect2(at - Vector2.ONE, Vector2(5, 4)), Color("#28424a"))
	canvas.draw_rect(Rect2(at, Vector2(3, 2)), tone)
