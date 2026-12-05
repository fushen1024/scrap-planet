extends RefCounted

const SIZE := Vector2(212, 104)
const PLACEMENT_END := 2.52
const BELT_START := 3.05
const BELT_STOP := 4.98
const PICK_START := 5.50
const GRIP_AT := 5.95
const PICK_END := 6.95
const END := 7.36
const CUES := [0.0, 0.68, 1.96, BELT_START, BELT_STOP, PICK_START, PICK_END]
const INSPECTION := [0.0, 1.72, 2.57, 3.95, 5.21, 6.32, END]
const SURFACES := [
	preload("res://assets/trade/handoff/freight_quay.png"),
	preload("res://assets/trade/handoff/nursery_quay.png"),
]
const TABLES := [
	preload("res://assets/trade/handoff/freight_counter.png"),
	preload("res://assets/trade/handoff/nursery_counter.png"),
]
const MERCHANTS := [
	preload("res://assets/trade/salvage_union_merchant.png"),
	preload("res://assets/trade/growers_guild_merchant.png"),
]
const ROBOT := preload("res://assets/robot/collector_west.png")
const GOODS := preload("res://assets/trade/handoff/transfer_goods.png")
const CRATES := preload("res://assets/props/weathered_crates.png")
const CASES := [
	preload("res://assets/equipment/seed_transport_case.png"),
	preload("res://assets/equipment/states/seed_transport_case_work_1.png"),
	preload("res://assets/equipment/states/seed_transport_case_work_2.png"),
	preload("res://assets/equipment/states/seed_transport_case_work_3.png"),
	preload("res://assets/trade/handoff/nursery_case_empty.png"),
]
const INK := Color("#263642")
const STEEL := Color("#6f8891")
const METAL_LIGHT := Color("#a8c2bc")
const SLEEVE := [Color("#bf8351"), Color("#729769")]
const CUFF := [Color("#e7b378"), Color("#a0b77f")]
const PALM := [Color("#637e84"), Color("#a6cfc1")]
const BELT_Y := 69.0
const PREP_X := 83.0
const FEED_X := 95.0
const STOP_X := 143.0
const HELD_X := 152.0
const MERCHANT_SHOULDER := Vector2(73, 60)
const ROBOT_JOINT := Vector2(161, 73)


static func stage_at(time: float) -> int:
	var stage := 0
	for index in range(1, CUES.size()):
		if time >= CUES[index]:
			stage = index
	return stage


static func belt_travel(time: float) -> float:
	return (STOP_X - FEED_X) * smoothstep(BELT_START, BELT_STOP, time)


static func belt_running(time: float) -> bool:
	return time > BELT_START and time < BELT_STOP


static func item_position(merchant: int, time: float) -> Vector2:
	var lift := smoothstep(0.68 if merchant == 0 else 1.38, 1.92, time)
	var place := smoothstep(1.92, PLACEMENT_END, time)
	var pick := smoothstep(GRIP_AT, PICK_END, time)
	return Vector2(lerpf(PREP_X, FEED_X, place) + belt_travel(time) + (HELD_X - STOP_X) * pick,
			BELT_Y - lift * (1.0 - place) * 15.0 - pick * 12.0)


static func merchant_hand(merchant: int, time: float) -> Vector2:
	var resting := Vector2(75, 69)
	var item := item_position(merchant, minf(time, PLACEMENT_END))
	var aimed := item + Vector2(-10, -6 if merchant == 0 else -4)
	if merchant == 1:
		var lid := Vector2(84, lerpf(64.0, 53.0, smoothstep(0.62, 1.31, time)))
		aimed = lid.lerp(aimed, smoothstep(1.24, 1.44, time))
	var reach := smoothstep(0.38, 0.68, time) * (1.0 - smoothstep(PLACEMENT_END, 2.91, time))
	return resting.lerp(aimed, reach)


static func receiver_hand(merchant: int, time: float) -> Vector2:
	var resting := Vector2(155, 75)
	var aimed := item_position(merchant, time) + Vector2(11, -7 if merchant == 0 else -4)
	var reach := smoothstep(PICK_START, GRIP_AT, time)
	return resting.lerp(aimed, reach)


static func paint(canvas: CanvasItem, origin: Vector2, merchant: int, time: float) -> void:
	canvas.draw_texture(SURFACES[merchant], origin)
	canvas.draw_texture(CRATES, origin + Vector2(6, 64))
	_scale(canvas, origin + Vector2(38, 22), MERCHANTS[merchant], 2)
	_scale(canvas, origin + Vector2(151, 47), ROBOT, 2)
	canvas.draw_texture(TABLES[merchant], origin + Vector2(81, 63))
	_draw_feed_shelf(canvas, origin)
	_draw_belt(canvas, origin, time)

	var item := item_position(merchant, time).round()
	var left := merchant_hand(merchant, time).round()
	var right := receiver_hand(merchant, time).round()
	var left_active := time > 0.38 and time < 2.91
	var right_active := time > PICK_START
	var elevation := (BELT_Y - item.y) / 15.0
	if merchant == 1:
		_draw_case(canvas, origin, time)
	if merchant == 0 or time > 1.38:
		var shadow := Rect2(origin + Vector2(item.x - 10, BELT_Y), Vector2(20, 2))
		canvas.draw_rect(shadow, Color(INK, lerpf(0.42, 0.15, elevation)))
	if left_active:
		var elbow := MERCHANT_SHOULDER.lerp(left, 0.55) + Vector2(0, 4)
		_draw_arm(canvas, origin, MERCHANT_SHOULDER, elbow, left, SLEEVE[merchant], CUFF[merchant])
	if right_active:
		var elbow := ROBOT_JOINT.lerp(right, 0.46) + Vector2(2, -4)
		_draw_arm(canvas, origin, ROBOT_JOINT, elbow, right, STEEL, METAL_LIGHT)

	_draw_item(canvas, origin, merchant, item, time)
	if left_active:
		_draw_glove(canvas, origin + left, PALM[merchant])
	if right_active:
		_draw_claw(canvas, origin + right, time >= GRIP_AT)


static func _draw_feed_shelf(canvas: CanvasItem, origin: Vector2) -> void:
	canvas.draw_rect(Rect2(origin + Vector2(72, 67), Vector2(19, 7)), INK)
	canvas.draw_rect(Rect2(origin + Vector2(74, 68), Vector2(17, 3)), Color("#a9a187"))
	canvas.draw_rect(Rect2(origin + Vector2(76, 74), Vector2(4, 7)), Color("#586364"))


static func _draw_belt(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	var deck := PackedVector2Array([
		origin + Vector2(84, 67), origin + Vector2(90, 62),
		origin + Vector2(151, 62), origin + Vector2(158, 67),
		origin + Vector2(158, 74), origin + Vector2(84, 74),
	])
	canvas.draw_colored_polygon(deck, INK)
	canvas.draw_rect(Rect2(origin + Vector2(89, 64), Vector2(64, 5)), Color("#486068"))
	canvas.draw_rect(Rect2(origin + Vector2(88, 69), Vector2(68, 2)), Color("#738b88"))
	var travel := roundi(belt_travel(time))
	for row in 5:
		var shift := floori(row * 0.55)
		for x in range(90, 152):
			if posmod(x + shift - travel, 6) == 0:
				canvas.draw_rect(Rect2(origin + Vector2(x, 64 + row), Vector2.ONE), Color("#819393"))
	for x: int in [87, 154]:
		canvas.draw_rect(Rect2(origin + Vector2(x, 67), Vector2(3, 5)), STEEL)
		canvas.draw_rect(Rect2(origin + Vector2(x + 1, 68 + posmod(travel, 3)), Vector2(1, 2)), METAL_LIGHT)
	canvas.draw_rect(Rect2(origin + Vector2(140, 72), Vector2(8, 3)), Color("#223641"))
	var signal_color := Color("#97d9ae") if belt_running(time) else Color("#e4b170")
	canvas.draw_rect(Rect2(origin + Vector2(142, 73), Vector2(4, 1)), signal_color)


static func _draw_arm(canvas: CanvasItem, origin: Vector2, shoulder: Vector2,
		elbow: Vector2, contact: Vector2, color: Color, glint: Color) -> void:
	var bend := elbow.round()
	var arm := PackedVector2Array([origin + shoulder, origin + bend, origin + contact])
	canvas.draw_polyline(arm, INK, 7.0)
	canvas.draw_polyline(arm, color, 5.0)
	canvas.draw_polyline(PackedVector2Array([
		origin + shoulder - Vector2.DOWN, origin + bend - Vector2.DOWN,
		origin + contact - Vector2.DOWN,
	]), glint, 1.0)
	canvas.draw_rect(Rect2(origin + bend - Vector2.ONE, Vector2(3, 3)), color.darkened(0.25))


static func _draw_glove(canvas: CanvasItem, center: Vector2, color: Color) -> void:
	canvas.draw_rect(Rect2(center - Vector2(2, 2), Vector2(6, 5)), INK)
	canvas.draw_rect(Rect2(center - Vector2(1, 1), Vector2(4, 3)), color)


static func _draw_claw(canvas: CanvasItem, center: Vector2, latched: bool) -> void:
	var opening := 2.0 if latched else 4.0
	for side: int in [-1, 1]:
		var point := center + Vector2(-2, side * opening)
		canvas.draw_rect(Rect2(point, Vector2(5, 2)), INK)
		canvas.draw_rect(Rect2(point + Vector2(1, 0), Vector2(3, 1)), METAL_LIGHT)
	canvas.draw_rect(Rect2(center + Vector2(2, -2), Vector2(3, 5)), STEEL)


static func _draw_case(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	var index := mini(3, floori(smoothstep(0.58, 1.32, time) * 3.99))
	if time >= 1.97:
		index = 4
	var art: Texture2D = CASES[index]
	canvas.draw_texture_rect(art, Rect2(origin + Vector2(68, 41), Vector2(30, 30)), false)


static func _draw_item(canvas: CanvasItem, origin: Vector2, merchant: int, item: Vector2, time: float) -> void:
	if merchant == 1 and time <= 1.38:
		return
	var box := Rect2(item - Vector2(15, 30), Vector2(30, 30))
	var visible_height := box.size.y
	if merchant == 1 and time < 1.93:
		# The case lip occludes the tray until it is lifted clear.
		visible_height = clampf(61.0 - box.position.y, 0.0, box.size.y)
	var at := Rect2(origin + box.position, Vector2(box.size.x, visible_height))
	var source := Rect2(Vector2(merchant * 24, 0), Vector2(24, visible_height * 0.8))
	canvas.draw_texture_rect_region(GOODS, at, source)


static func _scale(canvas: CanvasItem, at: Vector2, art: Texture2D, factor: int) -> void:
	canvas.draw_texture_rect(art, Rect2(at, art.get_size() * factor), false)
