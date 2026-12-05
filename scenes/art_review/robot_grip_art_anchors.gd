extends RefCounted

const POSE_SPACING := 4
const CLAMP_FRAME := 3 * POSE_SPACING
const RELEASE_FRAME := 7 * POSE_SPACING

# Wrist anchors in pixels relative to each robot frame center.
const WRISTS := [
	[
		Vector2(9, 3), Vector2(10, 3), Vector2(10, 3), Vector2(11, 3), Vector2(12, 3),
		Vector2(13, 4), Vector2(14, 4), Vector2(15, 4), Vector2(16, 5), Vector2(17, 5),
		Vector2(18, 6), Vector2(19, 6), Vector2(20, 6), Vector2(20, 4), Vector2(20, 2),
		Vector2(20, 1), Vector2(20, -1), Vector2(20, -2), Vector2(19, -4), Vector2(18, -5),
		Vector2(18, -6), Vector2(18, -3), Vector2(19, 0), Vector2(20, 3), Vector2(20, 6),
		Vector2(20, 6), Vector2(20, 6), Vector2(20, 6), Vector2(20, 6), Vector2(17, 5),
		Vector2(14, 4), Vector2(12, 4), Vector2(9, 3),
	],
	[
		Vector2(0, 9), Vector2(0, 9), Vector2(0, 9), Vector2(0, 10), Vector2(0, 11),
		Vector2(0, 12), Vector2(0, 13), Vector2(0, 14), Vector2(0, 15), Vector2(0, 16),
		Vector2(0, 18), Vector2(0, 18), Vector2(0, 19), Vector2(0, 17), Vector2(0, 15),
		Vector2(0, 14), Vector2(0, 12), Vector2(0, 11), Vector2(0, 8), Vector2(0, 7),
		Vector2(0, 6), Vector2(0, 9), Vector2(0, 12), Vector2(0, 16), Vector2(0, 19),
		Vector2(0, 19), Vector2(0, 19), Vector2(0, 19), Vector2(0, 19), Vector2(0, 16),
		Vector2(0, 13), Vector2(0, 12), Vector2(0, 9),
	],
	[
		Vector2(-9, 3), Vector2(-10, 3), Vector2(-10, 3), Vector2(-11, 3), Vector2(-12, 3),
		Vector2(-13, 4), Vector2(-14, 4), Vector2(-15, 4), Vector2(-16, 5), Vector2(-17, 5),
		Vector2(-18, 6), Vector2(-19, 6), Vector2(-20, 6), Vector2(-20, 4), Vector2(-20, 2),
		Vector2(-20, 1), Vector2(-20, -1), Vector2(-20, -2), Vector2(-19, -4), Vector2(-18, -5),
		Vector2(-18, -6), Vector2(-18, -3), Vector2(-19, 0), Vector2(-20, 3), Vector2(-20, 6),
		Vector2(-20, 6), Vector2(-20, 6), Vector2(-20, 6), Vector2(-20, 6), Vector2(-17, 5),
		Vector2(-14, 4), Vector2(-12, 4), Vector2(-9, 3),
	],
	[
		Vector2(0, -3), Vector2(0, -3), Vector2(0, -3), Vector2(0, -4), Vector2(0, -5),
		Vector2(0, -4), Vector2(0, -5), Vector2(0, -6), Vector2(0, -5), Vector2(0, -6),
		Vector2(0, -6), Vector2(0, -6), Vector2(0, -7), Vector2(0, -9), Vector2(0, -11),
		Vector2(0, -12), Vector2(0, -14), Vector2(0, -15), Vector2(0, -16), Vector2(0, -17),
		Vector2(0, -18), Vector2(0, -15), Vector2(0, -12), Vector2(0, -10), Vector2(0, -7),
		Vector2(0, -7), Vector2(0, -7), Vector2(0, -7), Vector2(0, -7), Vector2(0, -6),
		Vector2(0, -5), Vector2(0, -4), Vector2(0, -3),
	],
]
