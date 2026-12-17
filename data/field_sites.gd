extends RefCounted

## 连续世界 v4 的野外配置。单件体积、产物和图像仍只从 waste_defs 读取。
## 货堆和配景各占自己的格；建筑只画残迹，不是通行或吸附判据。
const RIVER := 0
const INDUSTRY := 1
const FOREST := 2
const COAST := 3
const TRAIL := 4  # 由实际落点选工业路、林区或滨海样式
const NAMES := ["river", "industry", "forest", "coast"]
const GOODS := [
	["glass_bottle", "crushed_can", "tangled_net", "broken_pail", "soaked_float_board"],
	["scrap_metal", "broken_meter", "split_vent_duct", "crushed_can", "broken_road_cone"],
	["forest_offcuts", "broken_chair", "glass_bottle", "foil_pouch", "broken_drawer"],
	["tangled_net", "collapsed_lobster_pot", "torn_warning_buoy", "floating_foam_box", "rubber_hose"],
]
const DETAILS := [
	["pier", "bollard"], ["pipe", "shoulder"], ["shed", "threshold"], ["hull", "tackle"],
]
const WALL := 0
const CRATES := 1
const HULL := 2
const FENCE := 3
const REEDS := 4
const ART := ["ruin_broken_wall", "weathered_crates", "coastal_shipwreck", "fence_broken", "river_reeds"]
const SIZES := [Vector2i(2, 2), Vector2i.ONE, Vector2i(3, 2), Vector2i(2, 1), Vector2i.ONE]

## 每种两套布局。每行按主遗迹、低矮构件、路迹排列，(x, y, 图形) 取格左上角。
## 中间留着入口，x=3 贯通；即使是散落木箱也不能冒充可拾取件。
const SHAPES := [
	# 断栈桥与系缆桩，木条在潮水方向错开，草丛延伸到另一岸。
	[[Vector3i(0, 1, FENCE), Vector3i(2, 2, CRATES), Vector3i(6, 5, REEDS)],
	 [Vector3i(4, 1, FENCE), Vector3i(6, 2, CRATES), Vector3i(1, 4, REEDS)]],
	# 残墙与管廊，断开的围栏沿旧路肩。
	[[Vector3i(0, 0, WALL), Vector3i(4, 1, FENCE), Vector3i(6, 2, CRATES)],
	 [Vector3i(5, 1, WALL), Vector3i(1, 1, FENCE), Vector3i(0, 5, CRATES)]],
	# 棚屋只剩一角与散落的木箱，斜向门槛敞开。
	[[Vector3i(1, 1, WALL), Vector3i(0, 3, CRATES), Vector3i(6, 5, CRATES)],
	 [Vector3i(4, 0, WALL), Vector3i(6, 2, CRATES), Vector3i(1, 4, FENCE)]],
	# 两种搁浅方向，船头外侧的渔具堆与岸草。
	[[Vector3i(0, 1, HULL), Vector3i(4, 1, CRATES), Vector3i(6, 4, REEDS)],
	 [Vector3i(4, 1, HULL), Vector3i(1, 2, REEDS), Vector3i(0, 4, CRATES)]],
]
const SCATTER := [
	[Vector2i(2, 4), Vector2i(5, 3), Vector2i(4, 5), Vector2i(1, 6), Vector2i(6, 6), Vector2i(0, 3),
	 Vector2i(4, 2), Vector2i(1, 3), Vector2i(5, 6), Vector2i(4, 4), Vector2i(2, 5), Vector2i(6, 3)],
	[Vector2i(1, 3), Vector2i(4, 4), Vector2i(6, 5), Vector2i(2, 5), Vector2i(5, 6), Vector2i(2, 2),
	 Vector2i(5, 3), Vector2i(1, 6), Vector2i(6, 3), Vector2i(0, 2), Vector2i(4, 6), Vector2i(1, 5)],
]
