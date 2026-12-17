extends RefCounted

## v4 原生件。地理对象独占目录；目录只弱引用地理，不接触模拟、到访、清理或时钟。
## 开局只列路线落点。首次查页才把落点展开成小整数清单，查询次序不参与布局。
const Sites := preload("res://data/field_sites.gd")
const West := preload("res://systems/world/west_pages.gd")
const MAX_ITEMS := 4096
const MAX_ID_LENGTH := 48
const MAX_SITES := 680
const MAX_PICKUPS := 6
const MAX_PROPS := 3
const SHIFT := 3
const EDGE := 1 << SHIFT
const PROP := 1 << 10
const CODE_MASK := 15
const CUE_EDGE := 32
const CUE_CACHE_LIMIT := 24
const CUE_EDGE_TRIES := 3
const CUE_CLEARANCE := 2

var _source: WeakRef
var _size := Vector2i.ZERO
var _seed := 0
var _pins: Dictionary[Vector2i, int] = {}
var _outward: Dictionary[Vector2i, Vector2i] = {}
var _choices: Dictionary[Vector2i, Array] = {}
var _reverse: Dictionary[Vector2i, Array] = {}
var _resolved: Dictionary[Vector2i, Vector2i] = {}
var _trials: Dictionary[Vector2i, PackedInt32Array] = {}
var _plans: Dictionary[Vector2i, PackedInt32Array] = {}
var _index: Dictionary[String, Vector3i] = {}
var _owners: Dictionary[String, int] = {}
var _order: Array[Vector2i] = []
var _next_pin := 0

# 视图专用 FIFO：块→一份打包坐标或空值。与原生目录、清理和发现完全分离。
var _cue_scope := Rect2i()
var _cue_reserved: Array[Rect2i] = []
var _cue_cache: Dictionary[Vector2i, Vector3i] = {}


func setup(geo: Variant) -> bool:
	if _source != null or geo == null or geo.version != 4 or not _connected(geo):
		return false
	_source = weakref(geo)
	_seed = geo.world_seed
	_size = geo.world_size
	var west: Vector2i = geo.anchor(1)
	var neighbor: Vector2i = geo.anchor(10)
	var shelf := mini(144, maxi(0, west.x - neighbor.x - 64 - West.WIDTH))
	var reach := West.WIDTH + shelf + EDGE * 3
	_cue_scope = Rect2i(west + Vector2i(-reach, -80), Vector2i(reach, 272)).intersection(Rect2i(Vector2i.ZERO, _size))
	# v4 的道路和保护掩码只在这些原生局部图内。把整片旧站和中心
	# 都作为保守禁区，比逐格猜保护带更严；实际干湿仍从真地表读取。
	for id in range(1, 21):
		_cue_reserved.append(Rect2i(geo.anchor(id), Vector2i(64, 64)))
	_cue_reserved.append(Rect2i(west - Vector2i(West.WIDTH, 0), Vector2i(West.WIDTH, 64)))
	# 首站两侧。既有断面不靠固定废品遮盖；排除主航道、老打捞点与站口。
	for offset: Vector2i in [Vector2i(-5, 18), Vector2i(-13, 35), Vector2i(-20, 51)]:
		_mark(west + offset, Sites.RIVER)
	# 两组旧城向外的起步线索。中心之间这条经线在旧布局上没有额外一列野外格。
	if _size.y > 256:
		_mark(geo.anchor(2) + Vector2i(2, 68), Sites.RIVER)
		_mark(west + Vector2i(61, 68), Sites.RIVER)
	_banks(geo)
	_west_bypass(geo)
	_roads(geo)
	_west_foreshore(geo, west)
	_west_spurs(geo)
	_index_candidates()
	return not _pins.is_empty()


## 连通证明（仅用于 v4 的两种布局，不用任意“干地”推断可达）。
## 20 个中心 64²，边缘由真实 _natural 给出。西站 (0,26) 航道出海，
## 接到第一中心南缘横贯世界的一行。该行 y=127 或 383，不是 3 的倍数。
## 除中心与西水外，_natural 唯一阻挡是 x、y 同为 3 倍数的孤岩/礁石；
## 其余格拥有浮航就能走，格心四邻步不刮到侧格（机身半径 0.4）。
## 任意非中心 8² 页都可沿该页非 3 倍数的列走到横路；遇中心块则先沿
## 非 3 倍数的行横移至列间空带。横路穿中心时只跨最外圈，绝不穿内部。
## 西水另限在无礁的 x=-23..-1，沿竖线可接回已验证的航道。路可逆。
static func _connected(geo: Variant) -> bool:
	if geo.world_size not in [Vector2i(2048, 1024), Vector2i(512, 256)]:
		return false
	var west: Vector2i = geo.anchor(1)
	if (west.y + 63) % 3 == 0 or (west.x - West.WIDTH) % 3 == 0:
		return false
	for x in range(-West.WIDTH, 1):
		if not West.can_cross(geo.field_depth(west + Vector2i(x, 26)), true):
			return false
	for y in range(27, 64):
		if not West.can_cross(geo.field_depth(west + Vector2i(-West.WIDTH, y)), true):
			return false
	for id in range(1, 21):
		var origin: Vector2i = geo.anchor(id)
		if origin.x < 0 or origin.y < 0 or origin.x % EDGE != 0 or origin.y % EDGE != 0:
			return false
	return true


## 不使用全局随机流。用规范坐标及不同盐分别决定步距、朝向、内容。
func _roll(cell: Vector2i, salt: int) -> int:
	var value := ((cell.x * 73856093) ^ (cell.y * 19349663) ^ (_seed * 83492791) ^ salt) & 0x7fffffff
	return ((value ^ (value >> 13)) * 1274126177) & 0x7fffffff


func _mark(cell: Vector2i, hint: int, preferred := Vector2i.ZERO) -> void:
	if cell.y < 0 or cell.y >= _size.y or _pins.size() >= MAX_SITES:
		return
	var key := Vector2i(posmod(cell.x, _size.x) >> SHIFT, cell.y >> SHIFT)
	if not _pins.has(key):
		_pins[key] = hint
		_outward[key] = preferred if preferred != Vector2i.ZERO else Vector2i.RIGHT
		_order.append(key)


## 海岸几何的边界常刚好是湿格，直线旧道也可能遇上湾。如果原页不能容纳
## 合法布局，普通锚只查有方向的一个邻页，岸带可进一步绕过锯齿角，
## 最多十二个邻页。每个锚只接受第一处；建世界只索引不采样。
func _index_candidates() -> void:
	for key in _order:
		var direction: Vector2i = _outward[key]
		var side := Vector2i(-direction.y, direction.x)
		var offsets: Array[Vector2i] = [Vector2i.ZERO, direction]
		if _pins[key] == Sites.COAST:
			offsets.assign([Vector2i.ZERO, direction, side, -side, -direction, direction * 2,
				direction + side, direction - side, side * 2, -side * 2,
				-direction + side, -direction - side, -direction * 2])
		var choices: Array[Vector2i] = []
		for step in offsets:
			var target := Vector2i(posmod(key.x + step.x, _size.x >> SHIFT), key.y + step.y)
			if target.y < 0 or target.y >= _size.y >> SHIFT:
				continue
			choices.append(target)
			if not _reverse.has(target):
				_reverse[target] = []
			_reverse[target].append(key)
		_choices[key] = choices
	_outward.clear()


## 河心沿纬度摆动，累加真实四邻走格距离；两岸各自起步，靠河口转入船骸带。
## 深海或悬崖页在查页时拒绝，不为凑齐数量强塞到水面上。
func _banks(geo: Variant) -> void:
	for river in geo.field_rivers():
		var channel: PackedInt32Array = river.channel
		for side: int in [-1, 1]:
			var due := 2 if side == 1 else 16
			var previous: int = channel[river.from_y]
			for y in range(river.from_y, mini(river.mouth_y + 41, _size.y)):
				due -= 1 + absi(channel[y] - previous)
				previous = channel[y]
				if due > 0:
					continue
				var p := Vector2i(channel[y], y)
				var salt := _roll(p, 181 + side)
				var delta := maxi(y - int(river.mouth_y), 0)
				var outward := 8 + (salt % 4) + roundi(delta * 0.35)
				_mark(p + Vector2i(side * outward, 0), Sites.RIVER if delta == 0 else Sites.COAST,
					Vector2i(side, 0))
				due += 27 + ((salt >> 4) % 15)


## 西部经线两侧的北岸绕行旧路。沿两个老城的外墙和自然岸湾布点，保持
## 路中央空出来；地面不存在时由同一证书拒绝，不能在洼地硬铺废料。
func _west_bypass(geo: Variant) -> void:
	var west: Vector2i = geo.anchor(1)
	var east: Vector2i = geo.anchor(2)
	# 西站外的陆上旧便道。沿西侧外墙从低岸往北走，不覆盖出货口和堤顶。
	for offset: Vector2i in [Vector2i(-37, -10), Vector2i(-14, -10),
			Vector2i(-8, -37), Vector2i(-8, -67)]:
		_mark(west + offset, Sites.TRAIL, Vector2i.LEFT)
	if _size.x > 512:
		for x in [34, 62]:
			_mark(west + Vector2i(x, -5), Sites.TRAIL, Vector2i.UP)
	for x in [3, 31, 59]:
		_mark(east + Vector2i(x, -5), Sites.TRAIL, Vector2i.UP)
	for y in [18, 47, 76, 105]:
		_mark(east + Vector2i(65, y), Sites.TRAIL, Vector2i.RIGHT)


## 旧路连接相邻的城市带，而非只在城外 3–8 格放两个点。起点、终点都有线索，
## 纵向穿过两层中心之间的无人地；极区只布出城的一段，保留完整荒野。
func _roads(geo: Variant) -> void:
	for row in [[5, 4, 8, 7, 6], [2, 3, 9, 10, 1], [13, 14, 20, 11, 12], [16, 15, 19, 18, 17]]:
		var origin: Vector2i = geo.anchor(row[0])
		for i in range(1, row.size()):
			var target: Vector2i = geo.anchor(row[i])
			var span := target.x - origin.x - 64
			_trace(origin + Vector2i(64, 30), Vector2i.RIGHT, span, Sites.TRAIL)
			origin = target
	for top: int in [2, 3, 9, 10, 1]:
		var start: Vector2i = geo.anchor(top)
		var outside := start.y - 64
		if outside < EDGE:
			continue
		_trace(start + Vector2i(31, 64), Vector2i.DOWN, outside, Sites.TRAIL)
		_trace(start + Vector2i(30, -65), Vector2i.UP, mini(126, outside), Sites.TRAIL)
		_trace(start + Vector2i(32, 192 + outside), Vector2i.DOWN, mini(126, outside), Sites.TRAIL)
	# 西河陆架南北两岸的码头遗迹带；远海和大片空白仍留给自然地形。
	var shelf: Array = geo.field_shelf()
	for i in shelf.size():
		var outward := Vector2i.UP if i < shelf.size() >> 1 else Vector2i.DOWN
		_mark(shelf[i], Sites.COAST, outward)
	if shelf.size() >= 7:
		var cape: Vector2i = shelf[shelf.size() >> 1]
		_mark(cape + Vector2i(8, -22), Sites.COAST, Vector2i.UP)
		_mark(cape + Vector2i(8, 22), Sites.COAST, Vector2i.DOWN)


## 西陆架之外用实际陆水变化定位港湾遗迹。先扫纬带，再补较长南岸
## 上的纵带：水平与垂直岸线都能发现，不只看东西变化。按区间选取
## 岸线参考，每一条最多两处。布局仍须逐格通过干地与保护证书。
func _west_foreshore(geo: Variant, west: Vector2i) -> void:
	var previous: Vector2i = geo.anchor(10)
	var width := mini(188, west.x - previous.x - 64 - 4)
	if width < 36:
		return
	for band: int in [-73, -46, -19, 75, 103, 131, 159, 187]:
		var y := west.y + band + (_roll(west + Vector2i(0, band), 59) % 5 - 2)
		_bank_trace(geo, Vector2i(west.x - width, y), Vector2i.RIGHT, width - 3, 2)
	if _size.x > 512:
		# 西岸同一段地理带内最多再检查七条纵带。不同方向命中同页
		# 自然去重；通过一带也不意味着开放外海或扩增全图数据。
		for column in range(22, mini(width, 167), 24):
			var x := west.x - column + (_roll(west + Vector2i(-column, 0), 941) % 5 - 2)
			_bank_trace(geo, Vector2i(x, west.y + 66), Vector2i.DOWN, 126, 1)


## 陆水两侧均须各有连续两个样本，忽略孤礁/单格积水。按真实岸线
## 中点及干侧方向进入原有查页，不强行在水上实例化货物。
func _bank_trace(geo: Variant, first: Vector2i, direction: Vector2i, span: int, limit: int) -> void:
	var settled := 0
	var pending := 0
	var streak := 0
	var last := -32
	var placed := 0
	for step in range(0, span, 4):
		var depth: int = geo.field_depth(first + direction * step)
		var group := 1 if depth == West.LAND else (-1 if West.can_cross(depth, true) else 0)
		if group == 0 or group != pending:
			pending = group
			streak = 0
		if group == 0:
			settled = 0
			continue
		streak += 1
		if streak != 2:
			continue
		if settled != 0 and settled != group and step - last >= 23:
			_mark(first + direction * (step - 6), Sites.COAST, direction * group)
			last = step
			placed += 1
			if placed == limit:
				break
		settled = group


## 两条旧便道只在原生地表确实连通时延伸。先走直线；若遇水洼或岩石，
## 仅允许有可连续前进的干侧避让，不跳格或铺路。按实际走过的格数布点，
## 且最多四处/支路；开阔荒野和整个海盆仍不纳入此便道。
func _west_spurs(geo: Variant) -> void:
	if _size.x <= 512:
		return
	var east: Vector2i = geo.anchor(2)
	_dry_spur(geo, east + Vector2i(67, 70), Vector2i.DOWN)
	_dry_spur(geo, east + Vector2i(68, 77), Vector2i.LEFT)


func _dry_spur(geo: Variant, start: Vector2i, direction: Vector2i) -> void:
	var cell := start
	var offset := 0
	var side := Vector2i(-direction.y, direction.x)
	if geo.field_depth(cell) != West.LAND:
		return
	var next_due := 13
	var placed := 0
	for traveled in 126:
		if traveled == next_due:
			_mark(cell, Sites.TRAIL, side if (_roll(cell, 197) & 1) == 0 else -side)
			next_due += 27 + (_roll(cell, 919) % 11)
			placed += 1
			if placed == 4:
				return
		if geo.field_depth(cell + direction) == West.LAND:
			cell += direction
			continue
		var moved := false
		var prefer := 1 if (_roll(start, 1841) & 1) == 0 else -1
		for step: int in [prefer, -prefer]:
			var shift := side * step
			if absi(offset + step) <= 12 and geo.field_depth(cell + shift) == West.LAND \
					and geo.field_depth(cell + shift + direction) == West.LAND:
				cell += shift
				offset += step
				moved = true
				break
		if not moved:
			return

func _trace(first: Vector2i, step: Vector2i, span: int, hint: int) -> void:
	if span < EDGE:
		return
	var along := mini(span >> 1, 7)
	var side := Vector2i(step.y, step.x)
	while along < span:
		var anchor := first + step * along
		var choice := _roll(anchor, 77)
		_mark(anchor + side * (choice % 9 - 4), hint, side if (choice & 1) == 0 else -side)
		var interval := 27 + ((choice >> 4) % 16)
		if along + interval >= span and span - along > 23:
			_mark(first + step * (span - 7), hint, side)
		along += interval


## 仅采样本页的布点候选。禁止中心内的基地预留、老水道站口和保护格。
## 西水不借“孤岩”证明：限制在无礁内岸，并逐格追到真实浮航航道。
func _available(geo: Variant, first: Vector2i, local: Vector2i, cache: Dictionary) -> Dictionary:
	if cache.has(local):
		return cache[local]
	var cell := first + local
	var spot: Dictionary = geo.field_site(cell)
	if spot.is_empty() or not spot.dry or spot.protected or spot.road:
		spot = {}
	elif spot.owner == 1:
		var offset: Vector2i = cell - geo.anchor(1)
		if offset.x < 0 and offset.x > -West.WIDTH and offset.y > 0 and offset.y < 63:
			if offset.x < -23:
				spot = {}
			else:
				for y in range(mini(offset.y, 26), maxi(offset.y, 26) + 1):
					if not West.can_cross(geo.field_depth(Vector2i(cell.x, cell.y - offset.y + y)), true):
						spot = {}
						break
	cache[local] = spot
	return spot


static func _theme(spot: Dictionary, hint: int) -> int:
	if hint != Sites.TRAIL:
		return hint
	if spot.biome in ["dock", "coast", "tidal"]:
		return Sites.COAST
	if spot.biome in ["industrial", "factory", "urban", "desert", "drybed", "saltflat"]:
		return Sites.INDUSTRY
	if spot.biome in ["forest", "snowforest", "greenhouse"] or spot.glyph == "g":
		return Sites.FOREST
	if spot.height < 0.06:
		return Sites.COAST
	return Sites.RIVER if spot.biome in ["river", "wetland", "reedmarsh"] else Sites.INDUSTRY


## 布局编码：[主题*2+变体，配景…，废品…]。低六位是页内偏移；接着四位为该主题
## 的品类索引或道具图形；第 10 位只标配景。紧凑清单不保存贴图、节点或坐标副本。
func _layout(geo: Variant, first: Vector2i, theme: int, variant: int, mirror: bool,
		choice: int, cache: Dictionary) -> PackedInt32Array:
	var plan := PackedInt32Array([theme * 2 + variant])
	var reserved := {}
	var shapes: Array = Sites.SHAPES[theme][variant]
	for part: Vector3i in shapes:
		if plan.size() > MAX_PROPS:
			break
		var span: Vector2i = Sites.SIZES[part.z]
		var corner := Vector2i(part.x, EDGE - part.y - span.y if mirror else part.y)
		var clear := true
		for y in span.y:
			for x in span.x:
				var local := corner + Vector2i(x, y)
				if _available(geo, first, local, cache).is_empty() or reserved.has(local):
					clear = false
					break
			if not clear:
				break
		if not clear:
			if plan.size() == 1:
				return PackedInt32Array()
			continue
		plan.append(PROP | (part.z << 6) | (corner.y << SHIFT) | corner.x)
		for y in span.y:
			for x in span.x:
				reserved[corner + Vector2i(x, y)] = true
	var prop_end := plan.size()
	var wanted := 3 + ((choice >> 6) % (MAX_PICKUPS - 2))
	var goods: Array = Sites.GOODS[theme]
	for offset: Vector2i in Sites.SCATTER[variant]:
		var spot := Vector2i(offset.x, EDGE - 1 - offset.y if mirror else offset.y)
		if reserved.has(spot) or _available(geo, first, spot, cache).is_empty():
			continue
		var index := ((choice >> 10) + plan.size() - prop_end) % goods.size()
		plan.append((index << 6) | (spot.y << SHIFT) | spot.x)
		reserved[spot] = true
		if plan.size() >= prop_end + wanted:
			break
	return plan if plan.size() - prop_end >= 3 else PackedInt32Array()


## 试放布局不分配可拾取 ID。相同页的主题来自原锚，或固定生成顺序的首个
## 可指向锚；不受查询者、读取顺序或其他锚已解决与否影响。
func _trial(geo: Variant, key: Vector2i) -> PackedInt32Array:
	if _trials.has(key):
		return _trials[key]
	var hint: int = _pins[key] if _pins.has(key) else _pins[_reverse[key][0]]
	var first := key * EDGE
	var cache := {}
	var plan := PackedInt32Array()
	var theme := -1
	for cell: Vector2i in [Vector2i(2, 4), Vector2i(5, 3), Vector2i(1, 1), Vector2i(6, 6),
			Vector2i(1, 6), Vector2i(6, 1)]:
		var spot := _available(geo, first, cell, cache)
		if not spot.is_empty():
			theme = _theme(spot, hint)
			break
	if theme >= 0:
		var choice := _roll(first, 383)
		for turn in 4:
			var facing := (choice + turn) & 3
			plan = _layout(geo, first, theme, facing & 1, (facing & 2) != 0, choice, cache)
			if not plan.is_empty():
				break
	_trials[key] = plan
	return plan


## 一个旧锚最多批准一处。两个锚若批准同一页，共用同一个地点及同一笔账。
## 不以“空闲”作为候选条件，避免不同过界、读档或镜头顺序导致换点复活。
func _resolve(geo: Variant, pin: Vector2i) -> void:
	if _resolved.has(pin):
		return
	for key: Vector2i in _choices[pin]:
		var plan := _trial(geo, key)
		if not plan.is_empty():
			_resolved[pin] = key
			if not _plans.has(key):
				_publish(geo, key, plan)
			return
	_resolved[pin] = Vector2i(-1, -1)


func _plan(geo: Variant, key: Vector2i) -> PackedInt32Array:
	if not _plans.has(key) and _reverse.has(key):
		for pin: Vector2i in _reverse[key]:
			_resolve(geo, pin)
			if _plans.has(key):
				break
	return _plans.get(key, PackedInt32Array())


func _publish(geo: Variant, key: Vector2i, plan: PackedInt32Array) -> void:
	_plans[key] = plan
	for i in range(1, plan.size()):
		if (plan[i] & PROP) == 0:
			var cell := _cell(key, plan[i])
			var id: String = geo.entity_id(cell, "field")
			_index[id] = Vector3i(key.x, key.y, i)
			_owners[id] = geo.owner(cell)


static func _cell(key: Vector2i, code: int) -> Vector2i:
	return key * EDGE + Vector2i(code & 7, (code >> SHIFT) & 7)


func _row(geo: Variant, key: Vector2i, plan: PackedInt32Array, slot: int) -> Dictionary:
	var code := plan[slot]
	var cell := _cell(key, code)
	var owner: int = geo.owner(cell)
	var theme := plan[0] >> 1
	var art := (code >> 6) & CODE_MASK
	var decoration := (code & PROP) != 0
	var kind := "landmark" if decoration else "field"
	var item: String = "" if decoration else Sites.GOODS[theme][art]
	var row := {"id": geo.entity_id(cell, kind), "cell": cell, "owner": owner,
		"position": Vector2(geo.relative(owner, cell)) + Vector2.ONE * 0.5,
		"kind": "landmark" if decoration else "waste", "site": Sites.NAMES[theme], "variant": plan[0] & 1,
		"item_id": item, "visual": Sites.ART[art] if decoration else item,
		"footprint": Sites.SIZES[art] if decoration else Vector2i.ONE}
	if decoration:
		row.primary = slot == 1
		row.detail = Sites.DETAILS[theme][0 if slot == 1 else 1]
	else:
		row.remaining = 1
	return row


## 单页只出一个地点，最多六件货、三件低矮景物；交给上游的行全是新字典。
func page(key: Vector2i, landmarks: bool) -> Array:
	if not _reverse.has(key) and (not landmarks or not Rect2i(key * EDGE, Vector2i(EDGE, EDGE)).intersects(_cue_scope)):
		return []
	var geo = _source.get_ref()
	if geo == null:
		return []
	var plan := _plan(geo, key)
	var result := []
	for i in range(1, plan.size()):
		if ((plan[i] & PROP) != 0) == landmarks:
			result.append(_row(geo, key, plan, i))
	if landmarks and result.is_empty():
		var clue := _cue(geo, key)
		if not clue.is_empty():
			result.append(clue)
	return result


## 只给视图的沿岸残迹。先用32格块内的四条短剖面找真实陆水交界，
## 再向已验证的干侧试铺。每块胜出至多一处，不把原生清单展开成全岸路线。
func _cue(geo: Variant, page_key: Vector2i) -> Dictionary:
	var block := Vector2i(page_key.x >> 2, page_key.y >> 2)
	var area := Rect2i(block * CUE_EDGE, Vector2i(CUE_EDGE, CUE_EDGE))
	if not area.intersects(_cue_scope):
		return {}
	if not _cue_cache.has(block):
		if _cue_cache.size() >= CUE_CACHE_LIMIT:
			_cue_cache.erase(_cue_cache.keys()[0])
		_cue_cache[block] = _cue_plan(geo, area)
	var chosen: Vector3i = _cue_cache[block]
	if chosen.z < 0 or Vector2i(chosen.x >> SHIFT, chosen.y >> SHIFT) != page_key:
		return {}
	var cell := Vector2i(chosen.x, chosen.y)
	var owner: int = geo.owner(cell)
	return {"id": geo.entity_id(cell, "clue"), "cell": cell, "owner": owner,
		"position": Vector2(geo.relative(owner, cell)) + Vector2.ONE * 0.5,
		"kind": "landmark", "site": Sites.NAMES[Sites.COAST], "variant": _roll(cell, 613) & 1,
		"item_id": "", "visual": Sites.ART[chosen.z], "footprint": Sites.SIZES[chosen.z],
		"primary": false, "detail": "cue_hull" if chosen.z == Sites.HULL else "cue_wall"}


func _cue_plan(geo: Variant, area: Rect2i) -> Vector3i:
	var missed := Vector3i(-1, -1, -1)
	var transitions: Array[Vector3i] = []
	var directions: Array[Vector2i] = [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]
	# 四条短剖面，每条八格采样；同一次生成的排序不由视口来向决定。
	for i in 4:
		var axis := directions[i & 1]
		var normal := Vector2i(axis.y, axis.x)
		var first := area.position + normal * (7 if i < 2 else 23)
		var prev := -1
		for step in range(1, CUE_EDGE, 4):
			var p := first + axis * step
			var depth: int = geo.field_depth(p)
			if depth == West.LAND and prev in [West.SHOAL, West.SURFACE, West.DEEP]:
				transitions.append(Vector3i(p.x, p.y, i & 1))
			elif prev == West.LAND and depth in [West.SHOAL, West.SURFACE, West.DEEP]:
				var land := p - axis * 4
				transitions.append(Vector3i(land.x, land.y, (i & 1) + 2))
			prev = depth
	if transitions.is_empty():
		return missed
	transitions.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		var va := _roll(Vector2i(a.x, a.y), 1861 + a.z)
		var vb := _roll(Vector2i(b.x, b.y), 1861 + b.z)
		return va < vb if va != vb else a < b)
	var dry: Dictionary[Vector2i, bool] = {}
	for i in mini(CUE_EDGE_TRIES, transitions.size()):
		var hit := transitions[i]
		var edge := Vector2i(hit.x, hit.y)
		var inland := directions[hit.z]
		var across := Vector2i(-inland.y, inland.x)
		var shift := 1 if (_roll(edge, 947) & 1) == 0 else -1
		var attempts: Array[Vector2i] = [edge + inland, edge + inland * 2 + across * shift,
			edge + inland * 2 - across * shift]
		for j in attempts.size():
			var art := Sites.HULL if j < 2 else Sites.WALL
			var span: Vector2i = Sites.SIZES[art]
			var corner := attempts[j] - Vector2i(1, 1)
			var rect := Rect2i(corner, span)
			var page_end := ((Vector2i(corner.x >> SHIFT, corner.y >> SHIFT)) + Vector2i.ONE) * EDGE
			# 技术页和规范块都不拆分旧船骸。避免在块边、极边或站点上压字。
			if rect.end.x > page_end.x or rect.end.y > page_end.y or not area.encloses(rect.grow(CUE_CLEARANCE)) or not _cue_scope.encloses(rect):
				continue
			if _cue_fits(geo, rect, inland, dry):
				return Vector3i(corner.x, corner.y, art)
	return missed


static func _cue_dry(geo: Variant, p: Vector2i, samples: Dictionary[Vector2i, bool]) -> bool:
	if not samples.has(p):
		samples[p] = geo.field_depth(p) == West.LAND
	return samples[p]


func _cue_fits(geo: Variant, footprint: Rect2i, inland: Vector2i, dry: Dictionary[Vector2i, bool]) -> bool:
	var margin := footprint.grow(CUE_CLEARANCE)
	for protected in _cue_reserved:
		if protected.intersects(margin):
			return false
	for y in range(footprint.position.y, footprint.end.y):
		for x in range(footprint.position.x, footprint.end.x):
			if not _cue_dry(geo, Vector2i(x, y), dry):
				return false
	var shore_exit := Vector2i(footprint.position.x + (footprint.size.x >> 1), footprint.position.y + (footprint.size.y >> 1))
	if inland.x != 0:
		shore_exit.x = footprint.end.x if inland.x > 0 else footprint.position.x - 1
	else:
		shore_exit.y = footprint.end.y if inland.y > 0 else footprint.position.y - 1
	for p: Vector2i in [shore_exit, shore_exit + inland]:
		if not _cue_dry(geo, p, dry):
			return false
	var first := Vector2i(margin.position.x >> SHIFT, margin.position.y >> SHIFT)
	var last := Vector2i((margin.end.x - 1) >> SHIFT, (margin.end.y - 1) >> SHIFT)
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var key := Vector2i(x, y)
			if not _reverse.has(key):
				continue
			var plan := _plan(geo, key)
			if key == Vector2i(footprint.position.x >> SHIFT, footprint.position.y >> SHIFT) and not plan.is_empty():
				return false
			for j in range(1, plan.size()):
				var code := plan[j]
				var size: Vector2i = Sites.SIZES[(code >> 6) & CODE_MASK] if (code & PROP) != 0 else Vector2i.ONE
				if margin.intersects(Rect2i(_cell(key, code), size)):
					return false
	return true


## 只从原生 ID 找回规范行，拒绝不规范字符串、旧世代、跨种子、配景与假 ID。
## 首次冷载只需要解析实际拿走过的页面，未去的荒野不因恢复存档展开。
func _locate(geo: Variant, id: String) -> Vector3i:
	if not _index.has(id) and id.length() <= MAX_ID_LENGTH:
		var pieces := id.rsplit("_", true, 3)
		if pieces.size() == 4 and pieces[3] == "field" and pieces[1].length() <= 4 \
				and pieces[2].length() <= 4 and pieces[1].is_valid_int() and pieces[2].is_valid_int():
			var cell := Vector2i(int(pieces[1]), int(pieces[2]))
			if Rect2i(Vector2i.ZERO, _size).has_point(cell) and id == geo.entity_id(cell, "field"):
				_plan(geo, Vector2i(cell.x >> SHIFT, cell.y >> SHIFT))
	return _index.get(id, Vector3i(-1, -1, -1))


## 目录只索引数量为 1 的真货；旧 ID、装饰或任意别名不会进入此索引。
func owner_of(id: String) -> int:
	if _source == null:
		return 0
	var geo = _source.get_ref()
	if geo == null:
		return 0
	if not _owners.has(id):
		_locate(geo, id)
	return _owners.get(id, 0)


func lookup(id: String) -> Dictionary:
	if _source == null:
		return {}
	var geo = _source.get_ref()
	if geo == null:
		return {}
	var ref := _locate(geo, id)
	if ref.z < 0:
		return {}
	var key := Vector2i(ref.x, ref.y)
	return _row(geo, key, _plans[key], ref.z)


## 只确认实际清过至少一件的遗迹，关闭地图、移动镜头或进入邻景不会解锁。
## 地标因清理留存；多件同簇只返回一条。没有新的可回滚发现账。
func discovered_landmarks(taken: Dictionary) -> Array:
	if _source == null or taken.is_empty() or taken.size() > MAX_ITEMS:
		return []
	var geo = _source.get_ref()
	if geo == null:
		return []
	var seen := {}
	var result := []
	for id in taken:
		if not id is String or not is_same(taken[id], true):
			continue
		var ref := _locate(geo, id)
		if ref.z < 0:
			continue
		var key := Vector2i(ref.x, ref.y)
		seen[key] = true
	# 清理顺序和重新加载后的排序不同；按实际锚页坐标排序，不借预加载次序。
	var keys := seen.keys()
	keys.sort_custom(_page_before)
	for key: Vector2i in keys:
		result.append(_row(geo, key, _plans[key], 1))
	return result


## 常规运行只需证伪：看见一个未清完的地点就不必为首通判定读整颗星球。
## 单调游标只影响工作量，不能参与内容选择；读档已核对每个 ID 的本地来源。
func exceeds(claimed: int) -> bool:
	if _index.size() > claimed:
		return true
	if _source == null or _resolved.size() == _pins.size():
		return false
	var geo = _source.get_ref()
	if geo == null:
		return false
	while _next_pin < _order.size():
		var key := _order[_next_pin]
		_next_pin += 1
		if not _resolved.has(key):
			_resolve(geo, key)
			if _index.size() > claimed:
				return true
	return false


## 只在显式全星评估时补足未查页，之后共用只含不可变标量的归属表。
## 不因换区或重建报告重新计算 ID，也不持有先前查询返回的视图字典。
func owners() -> Dictionary:
	if _source == null or _source.get_ref() == null:
		return {}
	if not _owners.is_read_only():
		exceeds(MAX_ITEMS)
		if _resolved.size() != _pins.size() or _owners.size() > MAX_ITEMS:
			return {}
		_owners.make_read_only()
	return _owners


func count() -> int:
	return _index.size() if _resolved.size() == _pins.size() else owners().size()


static func _page_before(a: Vector2i, b: Vector2i) -> bool:
	return a.y < b.y if a.y != b.y else a.x < b.x


## 完整行只用于显式全目录调用，生态统计走 owners()，镜头与吸附只查邻页。
func all_items() -> Array:
	var result := []
	owners()
	var keys := _plans.keys()
	keys.sort_custom(_page_before)
	for key: Vector2i in keys:
		result.append_array(page(key, false))
	return result


## 调用方持有的单区只读游标，不放入共享地理缓存。先走与本区相交的规范页，
## 按原生页序和布局顺序保存普通件 ID；只在交付时核对活动世界的已领取账。
## 不含中心垃圾、西水打捞物及装饰。干地原生件不等于处理场有可用陆路。
class DistrictCursor:
	const MAX_WORK := 128
	const MAX_USEC := 1500
	const BATCH := 24
	var _world: WeakRef
	var _district: int
	var _first_x: int
	var _page: Vector2i
	var _last: Vector2i
	var _pin := 0
	var _choice := 0
	var _ids: Array[String] = []
	var _receipts := {}
	var _count := -1
	var _checked := 0
	var _left: Array[String] = []


	func _init(geo: Variant, id: int) -> void:
		_world = weakref(geo)
		_district = id
		var bounds: Rect2i = geo.district(id)
		_page = Vector2i(bounds.position.x >> SHIFT, bounds.position.y >> SHIFT)
		_first_x = _page.x
		_last = Vector2i((bounds.end.x - 1) >> SHIFT, (bounds.end.y - 1) >> SHIFT)


	## pending/invalid 绝非清空；remaining 返回所有未领 ID，complete 仅指本区普通野外件已清。
	## 每单位至多一次新布局试放，或一页解码，或一批账目核对；时限只在单位间检查。
	func pump(geo: Variant, taken: Dictionary, work_limit := 64, time_usec := MAX_USEC) -> Dictionary:
		if geo == null or _world.get_ref() != geo:
			return {"status": &"invalid"}
		var deadline := Time.get_ticks_usec() + clampi(time_usec, 0, MAX_USEC)
		for i in clampi(work_limit, 0, MAX_WORK):
			if Time.get_ticks_usec() >= deadline:
				break
			if _page.y <= _last.y:
				_step_page(geo, geo._sites)
			else:
				var result := _filter(taken)
				if not result.is_empty():
					return result
		return {"status": &"pending"}


	func _step_page(geo: Variant, catalog: Variant) -> void:
		# 不能按锚点归属裁切：跨界或过经线的候选页仍可落在本区。
		var pins: Array = catalog._reverse.get(_page, [])
		if not catalog._plans.has(_page) and _pin < pins.size():
			var anchor: Vector2i = pins[_pin]
			if not catalog._resolved.has(anchor):
				var choices: Array = catalog._choices[anchor]
				var trial: PackedInt32Array = catalog._trial(geo, choices[_choice])
				_choice += 1
				if trial.is_empty() and _choice < choices.size():
					return
				# 前缀已缓存，交给原算法发布；不另作布局、去重或 ID 判定。
				catalog._resolve(geo, anchor)
			_pin += 1
			_choice = 0
			return
		if catalog._plans.has(_page):
			for row in catalog.page(_page, false):
				if row.owner == _district and row.kind == "waste" and row.remaining == 1 and not row.item_id.is_empty():
					_ids.append(row.id)
		_pin = 0
		_choice = 0
		_page.x += 1
		if _page.x > _last.x:
			_page.x = _first_x
			_page.y += 1


	func _filter(taken: Dictionary) -> Dictionary:
		# field_taken 只追加。读档换账或跨片新增采集时，只重做本区过滤，不重复试放。
		if _count != taken.size() or (_count > 0 and not is_same(taken, _receipts)):
			_receipts = taken
			_count = taken.size()
			_checked = 0
			_left = []
		for i in range(_checked, mini(_checked + BATCH, _ids.size())):
			var key := _ids[i]
			if not taken.has(key):
				_left.append(key)
			elif not is_same(taken[key], true):
				_release()
				return {"status": &"invalid"}
			_checked += 1
		if _checked < _ids.size():
			return {}
		var ids := _left
		_release()
		return {"status": &"complete" if ids.is_empty() else &"remaining", "ids": ids}


	func _release() -> void:
		_receipts = {}
		_count = -1
		_left = []
