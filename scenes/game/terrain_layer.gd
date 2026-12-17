extends Node2D

## 全部 8×8 地表只在主视图画一次。规范页保存不可变采样和 CanvasItem 命令；
## 过经线仅平移，经营区、旧西水和野外不再各自铺一块不透明底图。
const Geo := preload("res://systems/world/world_geography.gd")
const W := preload("res://systems/world/waterways.gd")
const Water := preload("res://scenes/game/water_view.gd")
const TILE := 16
const PAGE := Geo.PAGE
const LIMIT := 48
const STEPS := [Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT, Vector2.UP]
const RUTS := preload("res://assets/ground/sand_ruts.png")
const CHANNEL := preload("res://assets/ground/channel_dry.png")
const SCOUR := preload("res://assets/ground/channel_scoured.png")
const GRATE := preload("res://assets/props/drain_grate.png")
const REEDS := preload("res://assets/props/river_reeds.png")
const TUFT := preload("res://assets/props/meadow_reeds.png")
const SCRUB := preload("res://assets/props/dry_scrub.png")
const GROUND := {
	"sand": preload("res://assets/ground/sand_plain.png"),
	"grass": preload("res://assets/ground/grassland_detail.png"),
	"marsh": preload("res://assets/ground/marsh_margin.png"),
	"gravel": preload("res://assets/ground/sand_gravel.png"),
	"snow": preload("res://assets/ground/sand_cracked.png"),
	"industrial": preload("res://assets/ground/asphalt_cracked.png"),
	"road": preload("res://assets/ground/asphalt_plain.png"),
	"wet_sand": preload("res://assets/ground/channel_silt.png"),
}

# 仅供邻环临时缺失的中心页使用；依据原始图例和深度，绝不把水格涂成旱地。
const RAW := {
	".": preload("res://assets/ground/sand_plain.png"), ",": preload("res://assets/ground/sand_gravel.png"),
	"g": preload("res://assets/ground/grassland_base.png"),
	"u": RUTS, "#": preload("res://assets/ground/asphalt_plain.png"), "~": CHANNEL, "=": SCOUR,
}


# 原创源码像素片；四个固定岩形，共用左上光和压暗的接地缘。
const ROCK_PIGMENTS := {
	".": Color("a28d71"), ",": Color("89795e"), "S": Color("786c58"),
	"O": Color("474742"), "H": Color("a5a08a"), "M": Color("858473"),
	"D": Color("625f55"), "K": Color("53574f"),
}
const ROCK_PIXELS := [
	[  # 厚層断岩
		"................",
		"....,...........",
		"......OOO....,..",
		".....OHHHOO.....",
		"....OHHHMMMOO...",
		"...OHHHMKMMDDO..",
		"..OHHMMMKMMDDO..",
		"..OHMMKKMDDDDDO.",
		".OHMMKMMMDDDDDO.",
		".OMMMMMMDDDDDO..",
		".OOMMMDMDDDDDO..",
		"..SODDDDDDDOO...",
		"...SSOOOOSSS....",
		"....SSSSSS....,.",
		"...,....,.......",
		"................",
	],
	[  # 裂斜岩
		"...,............",
		"................",
		"....OOOO........",
		"...OHHHMOO......",
		"..OHHHMMMMOO....",
		"..OHMKKDMMDDO...",
		"..OMKDDMMMDODO..",
		"..OMKDDDMDDDODO.",
		".OMDDDMDDDDODDO.",
		".OODOOMMDDODDDO.",
		"..SOOODDODDDOO..",
		"...SSOODOOOOS...",
		"....SSSSSSSS....",
		"...,.........,..",
		"................",
		"................",
	],
	[  # 横层岩
		"........,.......",
		"................",
		"................",
		".......,........",
		"......OOOOOO....",
		"....OOHHMMMMOO..",
		"..OOHHHMMMMDDDO.",
		".OHHHMMKMMDDDDO.",
		".OMMMKKMDDDDDDO.",
		".OMKMMDDDDDDDO..",
		".OODDDDOODDDDO..",
		"..SOOOODOOOOOS..",
		"...SSSSSSSSS....",
		".............,..",
		"....,...........",
		"................",
	],
	[  # 碎裂双块
		"................",
		"........,.......",
		"....OOO.........",
		"...OHHMOO.......",
		"..OHHMMDO.......",
		"..OHMDDO.OOO....",
		"..OMDDO.OHHMOO..",
		".OMDDO.OHMMDDO..",
		"..OOOO.OHMDDDDO.",
		"..SSS.OHMKDDDDO.",
		"...,..OMKDDDDDO.",
		"......ODDDDDDO..",
		".....SSOOOOOSS..",
		"...,...SSSSS....",
		".............,..",
		"................",
	],
]
## 与 level_1..3 的手绘地貌对齐：三块废旧基座和一条干渠。
## 坐标只作原画裁切；不是阻挡表，必须同时命中实际岩深和对应图例。
## 一幅画跨多张 8×8 页。按本地格取 UV，不受世界种子、页边或观察者锚点影响。
const RUIN_SITES := [
	Rect2i(45, 9, 7, 7), Rect2i(17, 45, 7, 7), Rect2i(50, 38, 5, 5), Rect2i(8, 20, 32, 3),
]
const GULLY := 3
static var _ruin_art: Dictionary[int, ImageTexture] = {}
static var _rock_atlas: ImageTexture

class Patch extends Node2D:
	var samples := []
	var ripples := []
	var rock_frames := PackedByteArray()
	var ruins: Dictionary[int, Vector3i] = {}
	var coarse := false
	var unavailable := false

var _retry := false
var _identity: Geo
var _anchor := 0
var _window := Rect2i()
var _patches: Dictionary[Vector2i, Patch] = {}
var _visible_keys := {}
var _waves: Node2D
var _phase := -1
var _hits := 0
var _misses := 0
var _holes := 0


func _init() -> void:
	# 冷视野不会触发临时图集生成，也不会在每帧或每页复制像素。
	if _rock_atlas == null:
		_rock_atlas = _make_rock_atlas()
	z_index = -6
	_waves = Node2D.new()
	_waves.z_index = 1
	_waves.draw.connect(_draw_waves)
	add_child(_waves)


func clear_pages() -> void:
	for patch in _patches.values():
		patch.hide()
		patch.samples = []
		patch.ripples = []
		patch.queue_free()
	_patches.clear()
	_visible_keys.clear()
	_identity = null
	_anchor = 0
	_window = Rect2i()
	_retry = false
	_phase = -1
	_waves.queue_redraw()
	_hits = 0
	_misses = 0
	_holes = 0


func drain() -> Dictionary:
	var report := {"pages": _patches.size(), "hits": _hits, "misses": _misses, "holes": _holes}
	_hits = 0
	_misses = 0
	_holes = 0
	return report


## 不把经线西侧的 -1 截到零；只裁掉极地以外的无效行。
static func _span(geo: Geo, id: int, cells: Rect2i) -> Rect2i:
	var origin := geo.anchor(id)
	if origin == Geo.INVALID or not cells.has_area():
		return Rect2i()
	var first := origin + cells.position
	var last := origin + cells.end - Vector2i.ONE
	var start := Vector2i(first.x >> 3, maxi(0, first.y) >> 3)
	var stop := Vector2i(last.x >> 3, mini(last.y, geo.world_size.y - 1) >> 3) + Vector2i.ONE
	return Rect2i(start, stop - start)


func stream(geo: Geo, id: int, bounds: Rect2, tick: int) -> Rect2i:
	if _identity != geo:
		clear_pages()
		_identity = geo
	var start := Vector2i(bounds.position.floor())
	var next := _span(geo, id, Rect2i(start, Vector2i(bounds.end.ceil()) - start))
	var changed := next != _window or _anchor != id
	if changed or (_retry and _phase != (tick >> 2)):
		_anchor = id
		_window = next
		_show_window(geo, id, next)
	if changed or _phase != (tick >> 2):
		_phase = tick >> 2
		_waves.queue_redraw()
	return next


func _show_window(geo: Geo, id: int, window: Rect2i) -> void:
	var desired := {}
	var origin := geo.anchor(id)
	for y in range(window.position.y, window.end.y):
		for x in range(window.position.x, window.end.x):
			var key := Vector2i(posmod(x, geo.world_size.x >> 3), y)
			desired[key] = Vector2i(x, y) * PAGE - origin
	for key in _visible_keys:
		if not desired.has(key):
			_patches[key].hide()
	_visible_keys = desired
	# 极端大窗口优先保证真实地面；回到普通窗口立即回收额外页面。
	for key in _patches.keys():
		if _patches.size() <= LIMIT:
			break
		if not desired.has(key):
			_patches[key].queue_free()
			_patches.erase(key)
	_retry = false
	for key: Vector2i in desired:
		var patch: Patch = _patches.get(key)
		if patch != null and not patch.coarse:
			_hits += 1
			_patches.erase(key)
			_patches[key] = patch
		else:
			_misses += 1
			patch = _obtain(geo, key, true)
			_retry = _retry or patch.coarse
		patch.position = Vector2(desired[key]) * TILE
		patch.show()


## 可选的前方一圈只预备数据；不修改视口、动画或占用本帧必需页。
## D 调度契约：1 仅表示真实预热一页；0 已齐或窗口不适用；-1 预算或前置地形暂不可用。
func warm(geo: Geo, id: int, cells: Rect2i, budget_usec: int) -> int:
	if _identity != geo or id != _anchor or _patches.size() > LIMIT or _visible_keys.size() >= LIMIT:
		return 0
	var deadline := Time.get_ticks_usec() + budget_usec
	var window := _span(geo, id, cells)
	# 屏幕过宽时不反复驱逐同一圈。一次只进一个原子工作单元。
	if window.get_area() > LIMIT:
		return 0
	var deferred := false
	for y in range(window.position.y, window.end.y):
		for x in range(window.position.x, window.end.x):
			if Time.get_ticks_usec() >= deadline:
				return -1
			var key := Vector2i(posmod(x, geo.world_size.x >> 3), y)
			if _patches.has(key):
				continue
			if not geo.can_warm_surface(key):
				deferred = true
				continue
			if Time.get_ticks_usec() >= deadline:
				return -1
			return 1 if _obtain(geo, key, false) != null else -1
	return -1 if deferred else 0


func _obtain(geo: Geo, key: Vector2i, required: bool) -> Patch:
	var samples := geo.surface_page(key)
	var patch: Patch = _patches.get(key)
	var coarse := samples.size() != PAGE * PAGE
	var unavailable := false
	if coarse:
		if not required:
			return null
		if patch != null and not patch.unavailable:
			return patch
		# 晕圈未齐也立即显示本页的真实水深；若连本页都遭拒绝，按
		# Waterways.terrain 的越界保护呈现实心岩，不记作命中，保留 holes 并重试。
		var pos := Vector2(geo.relative(_anchor, key * PAGE))
		var raw := geo.visible_pages(_anchor, Rect2(pos, Vector2.ONE * PAGE))
		unavailable = raw.is_empty()
		if unavailable:
			_holes += 1
			if patch != null:
				return patch
		samples = _raw_samples(key, {} if unavailable else raw[0])
	if patch == null and _patches.size() >= LIMIT:
		for old in _patches.keys():
			if not _visible_keys.has(old):
				patch = _patches[old]
				_patches.erase(old)
				break
	if patch == null:
		patch = Patch.new()
		patch.hide()
		patch.draw.connect(_paint.bind(patch))
		add_child(patch)
	patch.samples = samples
	patch.coarse = coarse
	patch.unavailable = unavailable
	patch.ripples = []
	patch.rock_frames.resize(samples.size())
	patch.rock_frames.fill(0)
	patch.ruins.clear()
	for i in samples.size():
		var s: Dictionary = samples[i]
		if s.depth == W.LAND:
			continue
		var n := absi(hash(s.cell)) % 997
		if not unavailable and s.depth == W.ROCK and geo.version >= Geo.CONTINUITY and Geo.is_globe(geo.version):
			if _natural_rock(geo, s):
				patch.rock_frames[i] = 1 + n % ROCK_PIXELS.size()
			else:
				_prepare_ruin(geo, s, patch, i)
		if Water.has_ripple(s.depth, n):
			patch.ripples.append([Vector2(i % PAGE, i >> 3) * TILE, s.depth, n])
	patch.queue_redraw()
	_patches[key] = patch
	return patch


static func _prepare_ruin(geo: Geo, s: Dictionary, patch: Patch, index: int) -> void:
	if s.glyph not in ["#", "~", "="]:
		return
	var id := geo.owner(s.cell)
	if id < 1 or id > 3:
		return
	var local := geo.relative(id, s.cell)
	for site in RUIN_SITES.size():
		var area: Rect2i = RUIN_SITES[site]
		if not area.has_point(local) or (site == GULLY) != (s.glyph != "#"):
			continue
		if not _ruin_art.has(site):
			_ruin_art[site] = _make_ruin(site, area.size * TILE)
		var uv := (local - area.position) * TILE
		patch.ruins[index] = Vector3i(uv.x, uv.y, site)
		return


## 原创像素画。每幅只在第一次命中时生成；风化和碎砾用独立的固定盐，不消耗模拟随机流。
static func _make_ruin(site: int, size: Vector2i) -> ImageTexture:
	var ink := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7411 + site
	if site == GULLY:
		_draw_gully(ink, rng)
	else:
		_draw_plinth(ink, rng)
		match site:
			0: # 起重架后方的两根旧钢轨和排水口。
				for x in [17, 83]:
					ink.fill_rect(Rect2i(x, 6, 7, 88), Color("877762"))
					ink.fill_rect(Rect2i(x + 1, 6, 4, 88), Color("55554d"))
					ink.fill_rect(Rect2i(x + 1, 6, 2, 88), Color("c8b794"))
					for y in range(10, 94, 18):
						ink.fill_rect(Rect2i(x - 1, y, 8, 2), Color("755544"))
				_grille(ink, Vector2i(37, 12), 26)
			1: # 坍塌的货台。
				_cargo(ink, Vector2i(14, 15), 60, Color("819292"))
				_cargo(ink, Vector2i(42, 39), 54, Color("c17c50"))
				_grille(ink, Vector2i(16, 79), 35)
			2:
				_grille(ink, Vector2i(10, 12), 44)
				_cargo(ink, Vector2i(23, 31), 44, Color("948266"))
	return ImageTexture.create_from_image(ink)


static func _draw_plinth(ink: Image, rng: RandomNumberGenerator) -> void:
	var w := ink.get_width()
	ink.fill(Color("c8ae7f"))
	# 阶梯切角，左上受光，右下立面。最外圈仍在真实不可通行格内。
	for y in range(1, w - 1):
		var cut := maxi(1, 7 - mini(y, w - y - 1))
		ink.fill_rect(Rect2i(cut, y, w - 2 * cut, 1), Color("715e4b"))
		if y < w - 6:
			var edge := maxi(2, 8 - mini(y, w - y - 5))
			ink.fill_rect(Rect2i(edge, y, w - 2 * edge, 1), Color("d6c49e"))
			if y >= 4:
				ink.fill_rect(Rect2i(edge + 2, y, w - 2 * edge - 2, 1), Color("ab987b"))
	for i in w * 2:
		var p := Vector2i(rng.randi_range(5, w - 9), rng.randi_range(6, w - 10))
		var chip := Color("96856c") if i % 4 else Color("c4b18f")
		ink.fill_rect(Rect2i(p.x, p.y, rng.randi_range(1, 3), 1), chip)
	# 断续的伸缩缝与褪色载重警示线。
	for y in range(32, w - 15, 37):
		ink.fill_rect(Rect2i(4, y, w - 6, 1), Color("91806a"))
		var x := rng.randi_range(22, w - 18)
		for j in 5:
			ink.fill_rect(Rect2i(x + j, y + 2 * j, 1, 3), Color("84725e"))
	for x in [9, w - 30]:
		ink.fill_rect(Rect2i(x, w - 14, 22, 5), Color("695e4e"))
		for j in 3:
			for line in 5:
				ink.fill_rect(Rect2i(x + 5 - line + 6 * j, w - 14 + line, 3, 1), Color("dbb25d"))


static func _grille(ink: Image, p: Vector2i, length: int) -> void:
	ink.fill_rect(Rect2i(p, Vector2i(length, 10)), Color("796956"))
	ink.fill_rect(Rect2i(p + Vector2i.ONE, Vector2i(length - 2, 7)), Color("4a4c49"))
	for x in range(2, length - 2, 3):
		ink.fill_rect(Rect2i(p.x + x, p.y + 1, 1, 7), Color("9a9988"))


static func _cargo(ink: Image, p: Vector2i, length: int, hue: Color) -> void:
	ink.fill_rect(Rect2i(p + Vector2i(3, 5), Vector2i(length, 28)), Color("82705b"))
	ink.fill_rect(Rect2i(p, Vector2i(length, 28)), Color("47413c"))
	ink.fill_rect(Rect2i(p + Vector2i.ONE * 2, Vector2i(length - 4, 24)), hue)
	ink.fill_rect(Rect2i(p.x + 2, p.y + 2, length - 4, 7), hue.lightened(0.24))
	ink.fill_rect(Rect2i(p.x + 2, p.y + 9, length - 4, 2), hue.darkened(0.5))
	for x in range(5, length - 4, 5):
		ink.fill_rect(Rect2i(p.x + x, p.y + 12, 2, 13), hue.darkened(0.25))
	# 旧铁皮侧面氧化、顶角掉漆。
	for x in [3, 8, length - 14]:
		ink.fill_rect(Rect2i(p.x + x, p.y + 3, 4, 2), hue.darkened(0.10))
	ink.fill_rect(Rect2i(p.x + length - 9, p.y + 9, 5, 5), Color("936044"))
	ink.fill_rect(Rect2i(p.x + length - 8, p.y + 14, 2, 4), Color("885238"))
	ink.fill_rect(Rect2i(p.x + 5, p.y + 14, 8, 5), Color("d3bd8e"))
	ink.fill_rect(Rect2i(p.x + 6, p.y + 16, 5, 1), Color("836a4d"))


static func _draw_gully(ink: Image, rng: RandomNumberGenerator) -> void:
	# 干渠的断面跨页连续；没有水蓝、浪花或可行走的路面。
	var w := ink.get_width()
	ink.fill(Color("c6a879"))
	var x := 2
	while x < w - 2:
		var span := mini(w - x - 2, rng.randi_range(5, 14))
		var top := rng.randi_range(2, 5)
		var base := rng.randi_range(42, 46)
		var lip := rng.randi_range(10, 18)
		ink.fill_rect(Rect2i(x, top, span, base - top), Color("9b7151"))
		ink.fill_rect(Rect2i(x, top, span, 2), Color("ecd093"))
		ink.fill_rect(Rect2i(x, top + 2, span, lip - top), Color("80573f"))
		ink.fill_rect(Rect2i(x, lip, span, 3), Color("674b39"))
		ink.fill_rect(Rect2i(x, base - 8, span, 3), Color("dcb47a"))
		ink.fill_rect(Rect2i(x, base - 5, span, 5), Color("896444"))
		x += span
	for i in w:
		var p := Vector2i(rng.randi_range(5, w - 11), rng.randi_range(20, 33))
		var chip := Color("c0976b") if i % 2 else Color("78553d")
		ink.fill_rect(Rect2i(p.x, p.y, rng.randi_range(1, 5), 1), chip)


static func _make_rock_atlas() -> ImageTexture:
	var art := Image.create_empty(TILE * ROCK_PIXELS.size(), TILE, false, Image.FORMAT_RGBA8)
	for frame in ROCK_PIXELS.size():
		for y in TILE:
			var row: String = ROCK_PIXELS[frame][y]
			for x in TILE:
				art.set_pixel(frame * TILE + x, y, ROCK_PIGMENTS[row[x]])
	return ImageTexture.create_from_image(art)


## 独立岩形只给已取到地表的野外砾石岩使用，手绘遗址与西部旧水域不走此分支。
static func _natural_rock(geo: Geo, s: Dictionary) -> bool:
	if s.glyph != ",":
		return false
	var id: int = geo.owner(s.cell)
	return id > 0 and not geo.in_center(id, Vector2(geo.relative(id, s.cell)) + Vector2.ONE * 0.5)


static func _raw_samples(key: Vector2i, raw: Dictionary) -> Array:
	var result := []
	for i in PAGE * PAGE:
		var p := Vector2i(i % PAGE, i >> 3)
		result.append({"cell": key * PAGE + p,
			"depth": W.ROCK if raw.is_empty() else raw.depth[i],
			"glyph": "" if raw.is_empty() else raw.rows[p.y][p.x]})
	return result


func _draw_waves() -> void:
	for key in _visible_keys:
		var patch := _patches[key]
		for r in patch.ripples:
			Water.draw_ripple(_waves, patch.position + r[0], r[1], r[2], _phase * 4)


## draw 只读预备好的数据，不查模拟、不读文件。
func _paint(patch: Patch) -> void:
	for i in patch.samples.size():
		var s: Dictionary = patch.samples[i]
		var tile := Rect2(Vector2(i % PAGE, i >> 3) * TILE, Vector2.ONE * TILE)
		if patch.ruins.has(i):
			var uv := patch.ruins[i]
			patch.draw_texture_rect_region(_ruin_art[uv.z], tile, Rect2(uv.x, uv.y, TILE, TILE))
			continue
		var rock_frame: int = patch.rock_frames[i]
		if rock_frame > 0:
			patch.draw_texture_rect_region(_rock_atlas, tile, Rect2((rock_frame - 1) * TILE, 0, TILE, TILE))
			continue
		var n := absi(hash(s.cell)) % 997
		if patch.coarse:
			if s.depth == W.LAND:
				patch.draw_texture_rect(RAW.get(s.glyph, GROUND.sand), tile, false)
			else:
				Water.draw_bottom(patch, tile, s.depth, n)
		elif s.depth == W.LAND:
			_draw_land(patch, tile, s, n)
		else:
			Water.draw_bottom(patch, tile, s.depth, n, s.color)
			if s.depth in [W.SURFACE, W.DEEP, W.SHOAL]:
				var shallows: int = s.shoal_mask if s.depth != W.SHOAL else 0
				var river: int = s.river_mask if s.depth != W.SURFACE else 0
				var deep: int = s.deep_mask if s.depth != W.DEEP else 0
				for side in 4:
					var bit := 1 << side
					if not ((shallows | river | deep) & bit):
						continue
					var delta: Vector2 = STEPS[side]
					var is_bank: bool = s.depth == W.SHOAL or bool(shallows & bit)
					var edge_salt := n + side * 29
					Water.draw_depth_fringe(patch, tile.position, delta, edge_salt, is_bank)
				var bank: int = s.edge_mask & ~s.wet_mask
				for side in 4:
					if bank & (1 << side):
						Water.draw_bank(patch, tile.position, STEPS[side], n + side * 23, s.depth == W.SHOAL)


func _draw_land(canvas: CanvasItem, tile: Rect2, s: Dictionary, n: int) -> void:
	# 底色由 A 按邻地混合；局部纹理只取一次，避免在过渡带叠几张整格不透明图。
	canvas.draw_rect(tile, s.color)
	if s.material in ["industrial", "road"]:
		_draw_paving(canvas, tile, s, n)
		return
	var accent: String = s.blend if float(n % 101) < 100.0 * s.weight else s.material
	var tex: Texture2D = GROUND.get(accent)
	if s.glyph == "u":
		canvas.draw_texture_rect(RUTS, tile, false, Color("ffffff89"))
	elif s.glyph == "~" or s.glyph == "=":
		canvas.draw_texture_rect(CHANNEL if s.glyph == "~" else SCOUR, tile, false, Color("ffffff75"))
	elif tex != null and (accent != s.material or n % 3 != 0):
		# 角片以源纹理的相应角对齐。经线两侧、平移后的旧页仍使用同一规范格散点。
		var inset := 4 + (n % 6) if accent != s.material else 0
		var offset := Vector2(inset * ((n >> 5) & 1), inset * ((n >> 6) & 1))
		var extent := tile.size - Vector2.ONE * inset
		var scale_uv := tex.get_size() / tile.size
		var uv := Rect2(offset * scale_uv, extent * scale_uv)
		var alpha: float = 0.27 + 0.22 * s.weight if inset > 0 else 0.18
		canvas.draw_texture_rect_region(tex, Rect2(tile.position + offset, extent), uv, Color(1, 1, 1, alpha))
	if s.wet_mask or s.paved_mask:
		_draw_margin(canvas, tile, s, n)
	if s.shore <= s.width:
		_draw_bank_scatter(canvas, tile, s, n)
	elif not s.protected and n % 13 == 0:
		var sprig: Texture2D = TUFT if accent in ["grass", "marsh"] else SCRUB
		if accent != "snow":
			canvas.draw_texture_rect(sprig, tile.grow(-2), false, Color("ffffffbd"))


## 干岸向内沾染泥沙，湿侧的浪花另由水格绘制。无外扩方框或跨页重复描边。
func _draw_margin(canvas: CanvasItem, tile: Rect2, s: Dictionary, n: int) -> void:
	for d in 4:
		var bit := 1 << d
		if not ((s.wet_mask | s.paved_mask) & bit):
			continue
		var side: Vector2 = STEPS[d]
		var along := side.orthogonal()
		var start := tile.get_center() + side * 8 - along * 8
		var salt := n + d * 43
		if s.wet_mask & bit:
			var mud := Color("736e4669") if s.material in ["grass", "marsh"] else Color("8c745785")
			var strip := start + along * (salt % 5)
			canvas.draw_rect(Rect2(strip, along * (7 + salt % 5) - side * (1 + salt % 3)).abs(), mud)
		else:
			# 平台外肩被沙土部分掩埋，车辙延伸至旧硬路边。
			var strip := start + along * (salt % 4)
			canvas.draw_rect(Rect2(strip, along * (9 + salt % 5) - side * (2 + salt % 3)).abs(), Color("ac855773"))
			if n % 3 == 0:
				canvas.draw_rect(Rect2(strip - side * 3, along * 4 - side).abs(), Color("eac58bae"))


func _draw_bank_scatter(canvas: CanvasItem, tile: Rect2, s: Dictionary, n: int) -> void:
	# 保护带仅用齐地的短草根与小石粒，不在交货点、设施边缘放高物件。
	if n % 7 >= 5 - mini(4, s.shore - 1):
		return
	var p := tile.position + Vector2(3 + n % 8, 3 + (n >> 4) % 8)
	if n % 3 == 0 and not s.protected and s.shore <= 3:
		canvas.draw_texture_rect(REEDS, tile.grow(-1), false, Color("ffffffe0"))
	elif n % 2 == 0 and s.material != "snow":
		canvas.draw_rect(Rect2(p, Vector2(1, 4)), Color("526d3c"))
		canvas.draw_rect(Rect2(p + Vector2(2, 1), Vector2(1, 2)), Color("9baf50"))
	else:
		canvas.draw_rect(Rect2(p, Vector2(3, 2)), Color("77695e"))
		canvas.draw_rect(Rect2(p + Vector2(1, 0), Vector2(2, 1)), Color("d4bf95"))


func _draw_paving(canvas: CanvasItem, tile: Rect2, s: Dictionary, n: int) -> void:
	var approach: bool = s.material == "road"
	if approach:
		canvas.draw_texture_rect(RUTS, tile, false, Color("ffffff99"))
		for y in [5, 11]:
			canvas.draw_rect(Rect2(tile.position + Vector2(0, y), Vector2(15, 1)), Color("66463091"))
	else:
		canvas.draw_texture_rect(GROUND.industrial, tile, false, Color("ffffff82"))
	var exposed: int = s.edge_mask & ~s.paved_mask
	if exposed == 0:
		return
	for d in 4:
		if not (exposed & (1 << d)):
			continue
		var side: Vector2 = STEPS[d]
		var along := side.orthogonal()
		var edge := tile.get_center() + side * 8 - along * 8
		if s.wet_mask & (1 << d):
			# 真实泊位旁的短踏板，不改变泊位或浅水的深度。
			for step in 3:
				var start := edge + along * 2 - side * (step * 2)
				canvas.draw_rect(Rect2(start, along * 12 - side * 2).abs(), Color("70645a") if step % 2 == 0 else Color("caad79"))
		else:
			var gap := 1 + ((n + d) % 4)
			canvas.draw_rect(Rect2(edge + along * gap, along * 11 - side * 2).abs(), Color("735946"))
			canvas.draw_rect(Rect2(edge + along * gap, along * 9 - side).abs(), Color("ebc480"))
	if not approach and n % 6 == 0:
		canvas.draw_texture_rect(GRATE, tile.grow(-3), false, Color("ffffffdf"))
