extends RefCounted

const SIZE := Vector2(304, 112)
const MINT := Color("#95debb")
const INK := Color("#283e4b")
const STEEL := Color("#65828a")
const LIGHT_STEEL := Color("#a4b5ad")
const WARM := Color("#d8ac71")
const CUES: Array[float] = [0.0, 1.28, 2.75, 4.54, 6.13, 8.77, 10.46]
const INSPECTIONS: Array[float] = [0.68, 2.05, 3.87, 5.70, 7.99, 9.69, 12.21]
const END := 12.8
const BUILD_SPOT := Vector2(160, 61)
const ART_SIZE := Vector2(60, 60)
const START: Array[float] = [2.93, 4.74, 6.29, 7.64]
const FINISH: Array[float] = [4.11, 5.80, 7.21, 8.62]
const PART_ORIGINS: Array[Vector2] = [Vector2(99, 70), Vector2(104, 46), Vector2(234, 57), Vector2(236, 76)]
const GRIPS: Array[Vector2] = [Vector2(-2, 11), Vector2(-1, -10), Vector2(0, -18), Vector2(17, 1)]
const PARTS: Array[Texture2D] = [
	preload("res://assets/automation/collector_crafting/tracks.png"),
	preload("res://assets/automation/collector_crafting/control_core.png"),
	preload("res://assets/automation/collector_crafting/housing.png"),
	preload("res://assets/automation/collector_crafting/collector_head.png"),
]
const PART := preload("res://assets/automation/field_collector_east.png")
const ALLOY := preload("res://assets/materials/iron.png")
const CIRCUIT := preload("res://assets/materials/chip.png")
const DRIVE := preload("res://assets/modules/drive_module.png")


static func stage_at(time: float) -> int:
	for index in range(CUES.size() - 1, 0, -1):
		if time >= CUES[index]:
			return index
	return 0


static func piece_position(index: int, time: float) -> Vector2:
	var mounting := smoothstep(START[index], FINISH[index], time)
	return PART_ORIGINS[index].lerp(BUILD_SPOT, mounting) - Vector2(0, sin(mounting * PI) * 8.0)


static func rollout_position(time: float) -> Vector2:
	var departure := smoothstep(10.69, 12.35, time)
	return BUILD_SPOT.lerp(Vector2(268, 61), departure)


static func paint(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	_draw_workbench(canvas, origin)
	_draw_blueprint(canvas, origin, time)
	_draw_parts(canvas, origin, time)
	_draw_arm(canvas, origin, time)
	_draw_test(canvas, origin, time)


static func _draw_workbench(canvas: CanvasItem, origin: Vector2) -> void:
	_rect(canvas, origin, 0, 0, 304, 112, Color("#3c505a"))
	_rect(canvas, origin, 0, 0, 304, 27, Color("#344954"))
	_rect(canvas, origin, 0, 98, 304, 14, Color("#4b6368"))
	for x in range(0, 304, 28):
		_rect(canvas, origin, x, 2, 1, 24, Color("#273e4a"))
		_rect(canvas, origin, x, 99, 1, 12, Color("#3a5059"))
	for x in [9, 80, 127, 177, 225, 281]:
		_rect(canvas, origin, x, 9, 12, 1, Color("#61777b"))
		_rect(canvas, origin, x + 2, 12, 8, 1, Color("#263d4a"))
	_panel(canvas, origin + Vector2(7, 30), Vector2(68, 66), Color("#5c726f"))
	_panel(canvas, origin + Vector2(82, 31), Vector2(213, 66), Color("#546a72"))
	_panel(canvas, origin + Vector2(120, 40), Vector2(82, 49), Color("#405963"))
	_panel(canvas, origin + Vector2(208, 70), Vector2(82, 18), Color("#40545e"))
	for x in range(214, 287, 6):
		_rect(canvas, origin, x, 77, 2, 8, Color("#778e91"))
	for x in range(85, 291, 13):
		_rect(canvas, origin, x, 94, 7, 2, Color("#ad936a"))
	for x in [125, 195]:
		for y in [44, 82]:
			_rect(canvas, origin, x, y, 3, 2, LIGHT_STEEL)
	for x in [14, 36, 58]:
		_panel(canvas, origin + Vector2(x, 73), Vector2(15, 17), Color("#354c57"))


static func _draw_blueprint(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	var exposed := smoothstep(0.05, 0.62, time)
	var paper := origin + Vector2(15, 36)
	_panel(canvas, paper, Vector2(51, 29), Color("#294d60"))
	for x in range(5, 49, 5):
		for y in range(4, 28, 5):
			_rect(canvas, paper, x, y, 1, 1, Color("#527f86"))
	var extent := Vector2(22, 22)
	canvas.draw_texture_rect(PART, Rect2(paper + Vector2(12, 1), extent), false, Color(MINT, exposed * 0.63))
	_rect(canvas, paper, 35, 9, 10, 1, Color(MINT, exposed))
	_rect(canvas, paper, 35, 12, 7, 1, Color(MINT, exposed * 0.65))
	var scan := 4.0 + roundf(19.0 * exposed)
	_rect(canvas, paper, 4, scan, 43, 1, Color(MINT, (1.0 - exposed) * 0.64))
	var stock: Array[Texture2D] = [ALLOY, CIRCUIT, DRIVE]
	for index in stock.size():
		var issued := smoothstep(1.24 + index * 0.16, 1.92 + index * 0.16, time)
		canvas.draw_texture_rect(stock[index], Rect2(origin + Vector2(15 + 22 * index, 75), Vector2(13, 13)),
			false, Color(1, 1, 1, 1.0 - issued * 0.67))


static func _draw_parts(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	if time >= FINISH.back():
		canvas.draw_texture_rect(PART, Rect2(origin + rollout_position(time).round() - ART_SIZE * 0.5, ART_SIZE), false)
		return
	for index in PARTS.size():
		var visible_amount := smoothstep(1.31 + index * 0.18, 1.88 + index * 0.19, time)
		if index == 1:
			visible_amount *= 1.0 - smoothstep(7.06, FINISH[2], time)
		if visible_amount > 0.0:
			var center := origin + piece_position(index, time).round()
			canvas.draw_texture_rect(PARTS[index], Rect2(center - ART_SIZE * 0.5, ART_SIZE), false,
				Color(1, 1, 1, visible_amount))


static func _draw_arm(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	var parked := Vector2(273, 31)
	var tip := parked
	var attached := false
	for index in PARTS.size():
		if time >= START[index] - 0.18 and time <= FINISH[index] + 0.18:
			var reach := smoothstep(START[index] - 0.18, START[index], time)
			var retract := 1.0 - smoothstep(FINISH[index], FINISH[index] + 0.18, time)
			tip = parked.lerp(piece_position(index, time) + GRIPS[index], reach * retract)
			attached = time >= START[index] and time < FINISH[index]
			break
	var base := origin + Vector2(286, 30)
	var elbow := origin + Vector2(252, 38).lerp(Vector2((tip.x + 286) * 0.5 + 7, tip.y - 16), 0.84)
	tip += origin
	var linkage := PackedVector2Array([base, elbow.round(), tip.round()])
	canvas.draw_polyline(linkage, INK, 9)
	canvas.draw_polyline(linkage, Color("#c99b6c"), 5)
	for hinge in [base, elbow]:
		canvas.draw_circle(hinge.round(), 4, INK)
		canvas.draw_circle(hinge.round(), 2, WARM)
	var clamp_width := 4 if attached else 6
	_rect(canvas, tip.round(), -clamp_width, -2, clamp_width * 2, 3, INK)
	_rect(canvas, tip.round(), -clamp_width, 0, 2, 4, LIGHT_STEEL)
	_rect(canvas, tip.round(), clamp_width - 2, 0, 2, 4, LIGHT_STEEL)


static func _draw_test(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	var ready := smoothstep(8.88, 9.38, time)
	var checking := smoothstep(8.98, 9.31, time) * (1.0 - smoothstep(10.03, 10.35, time))
	_panel(canvas, origin + Vector2(125, 12), Vector2(72, 14), Color("#314a56"))
	for i in 5:
		_rect(canvas, origin, 132 + i * 11, 17, 7, 3, WARM.lerp(MINT, smoothstep(i * 0.16, i * 0.16 + 0.35, ready)))
	if checking > 0.0:
		var scan_y := roundf(49 + smoothstep(9.09, 10.00, time) * 27.0)
		_rect(canvas, origin, 132, scan_y, 53, 1, Color(MINT, checking * 0.69))


static func _panel(canvas: CanvasItem, at: Vector2, size: Vector2, color: Color) -> void:
	canvas.draw_rect(Rect2(at, size), color)
	canvas.draw_rect(Rect2(at, size), INK, false)
	canvas.draw_rect(Rect2(at + Vector2(1, 1), Vector2(size.x - 2, 1)), STEEL)


static func _rect(canvas: CanvasItem, origin: Vector2, x: float, y: float, w: float, h: float, color: Color) -> void:
	canvas.draw_rect(Rect2(origin + Vector2(x, y), Vector2(w, h)), color)
