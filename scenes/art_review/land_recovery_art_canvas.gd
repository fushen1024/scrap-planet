extends RefCounted

const SIZE := Vector2(304, 112)
const VIEW := Rect2(Vector2.ZERO, SIZE)
const GROUND := [
	preload("res://assets/ground/land_recovery/meadow.png"),
	preload("res://assets/ground/land_recovery/woodland.png"),
	preload("res://assets/ground/land_recovery/desert.png"),
	preload("res://assets/ground/land_recovery/industrial.png"),
]
const FIBER := preload("res://assets/flora/fiber_grass_recovery.png")
const OILPOD := preload("res://assets/flora/oilpod_shrub_recovery.png")
const UNDERSTORY := preload("res://assets/flora/forest_understory.png")
const WATCH := preload("res://assets/landmarks/abandoned_watch_shelter.png")
const SHED := preload("res://assets/landmarks/recovery_logging_shed.png")
const REPAIR := preload("res://assets/landmarks/recovery_desert_awning.png")
const PUMP := preload("res://assets/landmarks/abandoned_pump_house.png")
const CONIFER := preload("res://assets/props/frontier_conifer.png")
const STUMP := preload("res://assets/props/forest_stump.png")
const SCRUB := preload("res://assets/props/dry_scrub.png")
const ROCK := preload("res://assets/props/desert_boulder.png")
const FENCE := preload("res://assets/props/fence_broken.png")
const WALL := preload("res://assets/props/ruin_broken_wall.png")
const CRATES := preload("res://assets/props/weathered_crates.png")
const FLOWERS := preload("res://assets/props/meadow_flowers.png")
const BOLLARD := preload("res://assets/props/yard_bollard.png")
const ROOTS := [
	[Vector2(155, 35), Vector2(174, 39), Vector2(191, 44), Vector2(157, 46), Vector2(175, 50),
		Vector2(127, 51), Vector2(111, 55), Vector2(136, 58), Vector2(152, 61), Vector2(183, 62),
		Vector2(50, 62), Vector2(69, 65), Vector2(91, 64), Vector2(117, 65), Vector2(133, 67),
		Vector2(20, 72), Vector2(40, 70), Vector2(57, 73), Vector2(80, 73), Vector2(103, 73),
		Vector2(124, 76), Vector2(145, 75), Vector2(164, 75), Vector2(177, 77), Vector2(198, 75),
		Vector2(27, 82), Vector2(48, 83), Vector2(68, 81), Vector2(117, 83), Vector2(151, 82)],
	[Vector2(107, 39), Vector2(124, 43), Vector2(142, 39), Vector2(157, 42), Vector2(178, 40),
		Vector2(193, 45), Vector2(95, 53), Vector2(116, 56), Vector2(149, 54), Vector2(165, 57),
		Vector2(183, 57), Vector2(203, 57), Vector2(105, 66), Vector2(130, 68), Vector2(153, 70),
		Vector2(169, 72), Vector2(193, 70), Vector2(116, 78), Vector2(151, 82), Vector2(183, 81)],
	[Vector2(150, 22), Vector2(165, 25), Vector2(181, 25), Vector2(165, 37), Vector2(187, 37),
		Vector2(85, 51), Vector2(102, 56), Vector2(40, 60), Vector2(65, 58), Vector2(77, 67),
		Vector2(28, 75), Vector2(56, 76), Vector2(94, 72), Vector2(208, 84), Vector2(231, 86),
		Vector2(38, 93), Vector2(62, 94), Vector2(197, 94), Vector2(221, 98), Vector2(252, 94), Vector2(264, 99)],
	[Vector2(54, 36), Vector2(74, 31), Vector2(99, 35), Vector2(120, 33), Vector2(142, 43),
		Vector2(42, 51), Vector2(65, 48), Vector2(82, 49), Vector2(104, 48), Vector2(117, 53),
		Vector2(139, 55), Vector2(153, 55), Vector2(54, 60), Vector2(74, 61), Vector2(128, 61)],
]


static func paint(canvas: CanvasItem, origin: Vector2, region: int, stage: int, time: float) -> void:
	var plate := Rect2(Vector2(mini(2, stage) * SIZE.x, 0), SIZE)
	var terrain: Texture2D = GROUND[region]
	canvas.draw_texture_rect_region(terrain, Rect2(origin, SIZE), plate)
	_draw_landmarks(canvas, origin, region)
	_draw_plants(canvas, origin, region, stage, time)
	if region == 2:
		_draw_dust(canvas, origin, time)


static func _draw_landmarks(canvas: CanvasItem, origin: Vector2, region: int) -> void:
	match region:
		0:
			_prop(canvas, origin, WATCH, Vector2(240, 12), 0.57)
			_prop(canvas, origin, FENCE, Vector2(217, 45))
			_prop(canvas, origin, FENCE, Vector2(270, 55), 0.92)
			_prop(canvas, origin, SCRUB, Vector2(6, 29))
			_prop(canvas, origin, ROCK, Vector2(184, 94), 0.85)
			_prop(canvas, origin, SCRUB, Vector2(241, 76))
		1:
			for point: Vector2 in [Vector2(-4, -5), Vector2(14, 6), Vector2(30, -11), Vector2(49, -10),
					Vector2(222, -6), Vector2(244, -5), Vector2(266, 1), Vector2(281, 12),
					Vector2(257, 55), Vector2(274, 54), Vector2(289, 74)]:
				_prop(canvas, origin, CONIFER, point, 0.93)
			for point: Vector2 in [Vector2(93, 27), Vector2(85, 67), Vector2(164, 74), Vector2(207, 66)]:
				_prop(canvas, origin, STUMP, point, 0.9)
			_prop(canvas, origin, SHED, Vector2(29, 31))
			_prop(canvas, origin, CRATES, Vector2(71, 73), 0.85)
		2:
			_prop(canvas, origin, REPAIR, Vector2(229, 19))
			_prop(canvas, origin, ROCK, Vector2(6, 70))
			_prop(canvas, origin, ROCK, Vector2(112, 76), 0.9)
			_prop(canvas, origin, ROCK, Vector2(182, 15), 0.8)
			_prop(canvas, origin, SCRUB, Vector2(190, 59))
			_prop(canvas, origin, SCRUB, Vector2(280, 94))
		3:
			_prop(canvas, origin, PUMP, Vector2(222, 9), 0.64)
			_prop(canvas, origin, CRATES, Vector2(257, 61))
			_prop(canvas, origin, WALL, Vector2(11, 7), 0.8)
			_prop(canvas, origin, BOLLARD, Vector2(205, 62))
			_prop(canvas, origin, BOLLARD, Vector2(232, 63))
			_prop(canvas, origin, SCRUB, Vector2(169, 10))


static func _draw_plants(canvas: CanvasItem, origin: Vector2, region: int, stage: int, time: float) -> void:
	if stage == 0:
		return
	var roots: Array = ROOTS[region]
	for index in roots.size():
		if stage == 1 and index % 3 == 2:
			continue
		var root: Vector2 = roots[index]
		if region == 1:
			var column := (index * 11 + floori(index * 0.25)) % 4
			var frame_size := Vector2(30, 36)
			var frame := Rect2(Vector2(column * 30, (stage - 1) * 36), frame_size)
			_place(canvas, origin, UNDERSTORY, Rect2(root - Vector2(15, 33), frame_size), frame)
		else:
			var art := OILPOD if region == 2 else FIBER
			var sway := posmod(floori(time * 7.0 + index * 1.5), 6)
			var frame_size := Vector2(24, 24)
			var frame := Rect2(Vector2(sway * 24, (stage - 1) * 24), frame_size)
			_place(canvas, origin, art, Rect2(root - Vector2(12, 21), frame_size), frame)
	if stage == 2 and region == 3:
		_prop(canvas, origin, FLOWERS, Vector2(75, 46), 0.72)
		_prop(canvas, origin, FLOWERS, Vector2(118, 39), 0.68)


static func _draw_dust(canvas: CanvasItem, origin: Vector2, time: float) -> void:
	for index in 10:
		var x := wrapf(index * 59 + time * 26.0, 4.0, 290.0)
		var y := 10.0 + posmod(index * 17, 87)
		if Rect2(216, 23, 84, 33).has_point(Vector2(x, y)):
			continue
		var fade := 0.11 + 0.08 * sin(time * 2.1 + index * 0.7)
		canvas.draw_rect(Rect2(origin + Vector2(floorf(x), y), Vector2(4 + index % 7, 1)), Color("#eccea4", fade))


static func _prop(canvas: CanvasItem, origin: Vector2, art: Texture2D, at: Vector2, scale: float = 1.0) -> void:
	_place(canvas, origin, art, Rect2(at, (art.get_size() * scale).round()), Rect2(Vector2.ZERO, art.get_size()))


static func _place(canvas: CanvasItem, origin: Vector2, art: Texture2D, at: Rect2, source: Rect2) -> void:
	var clip := VIEW.intersection(at)
	if not clip.has_area():
		return
	var sample := source.size / at.size
	var region := Rect2(source.position + (clip.position - at.position) * sample, clip.size * sample)
	canvas.draw_texture_rect_region(art, Rect2(origin + clip.position, clip.size), region)
