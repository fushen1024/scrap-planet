extends RefCounted

enum Activity { PLANT, RELEASE, BUILD }
enum Surface { GROUND, BANK, WATER }
enum Motion { HOP, SWIM, WALK, FLY, WADE, SCUTTLE }

const FIELD = preload("res://scenes/art_review/field_art_data.gd")
const GRID := Vector2i(20, 8)
const CELL := 16
const RIVER := 4
const COAST := 5
const TITLES := ["种植", "放归", "建造"]
const SUBJECTS := ["河岸芦苇种", "河岸蛙", "河岸净水站"]
const STAGE_NAMES := [
	["落种", "吸水与萌芽", "芦苇长成"],
	["运抵", "打开运输箱", "进入栖息地"],
	["铺设地基", "架设施工", "完工通水"],
]
const STAGE_TIMES := [[0.0, 0.72, 1.95, 2.65], [0.0, 0.66, 1.62, 2.8], [0.0, 0.82, 1.96, 3.1]]
const LANDMARKS := [
	Rect2i(5, 1, 4, 3),
	Rect2i(11, 4, 6, 2),
	Rect2i(17, 2, 2, 2),
	Rect2i(9, 5, 2, 1),
]
const FIELD_BLOCKERS := [Rect2i(1, 2, 1, 1), Rect2i(5, 3, 1, 1), Rect2i(10, 6, 1, 1)]
const ANIMALS := [
	["河岸蛙", "river_frog", 4, RIVER, Surface.BANK, Motion.HOP, Vector2i(15, 2), "浅水岸"],
	["河岸鱼", "stream_fish", 3, RIVER, Surface.WATER, Motion.SWIM, Vector2i(14, 1), "淡水河道"],
	["湿地水鸟", "wetland_wader", 3, RIVER, Surface.BANK, Motion.WADE, Vector2i(15, 3), "浅水岸"],
	["田鼠", "field_mouse", 4, 0, Surface.GROUND, Motion.WALK, Vector2i(7, 3), "草丛边的干地"],
	["草原野兔", "meadow_hare", 4, 0, Surface.GROUND, Motion.HOP, Vector2i(8, 5), "开阔草坡"],
	["草地蝴蝶", "meadow_butterfly", 3, 0, Surface.GROUND, Motion.FLY, Vector2i(11, 3), "开花草地"],
	["林地松鼠", "forest_squirrel", 4, 1, Surface.GROUND, Motion.WALK, Vector2i(8, 3), "林缘干地"],
	["刺猬", "hedgehog", 4, 1, Surface.GROUND, Motion.WALK, Vector2i(12, 4), "林下空地"],
	["荒漠蜥蜴", "dune_lizard", 4, 2, Surface.GROUND, Motion.WALK, Vector2i(8, 4), "砾石沙地"],
	["沙地跳鼠", "desert_jerboa", 4, 2, Surface.GROUND, Motion.HOP, Vector2i(12, 4), "开阔沙地"],
	["岸蟹", "shore_crab", 4, COAST, Surface.BANK, Motion.SCUTTLE, Vector2i(13, 5), "潮湿岸边"],
	["礁区小鱼", "reef_fish", 4, COAST, Surface.WATER, Motion.SWIM, Vector2i(16, 3), "近海浅水"],
]


class Placement:
	var activity: int
	var specimen: int
	var habitat: int
	var cell: Vector2i
	var direction: int
	var elapsed := 0.0

	func _init(kind: int, choice: int, site: int, anchor: Vector2i, facing: int) -> void:
		activity = kind
		specimen = choice
		habitat = site
		cell = anchor
		direction = facing


static func footprint(activity: int, direction: int) -> Vector2i:
	if activity == Activity.BUILD:
		return Vector2i(3, 2) if direction % 2 == 0 else Vector2i(2, 3)
	return Vector2i.ONE


static func phase(activity: int, elapsed: float) -> int:
	var times: Array = STAGE_TIMES[activity]
	if elapsed >= times[2]:
		return 2
	if elapsed >= times[1]:
		return 1
	return 0


static func progress(from: float, to: float, elapsed: float) -> float:
	return clampf((elapsed - from) / (to - from), 0.0, 1.0)
