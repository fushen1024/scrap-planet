extends RefCounted

## G07 首区双源分拣。只保存线、仓和保留规则；出料归厂站，在途归线，实存归箱。
const R := preload("res://data/sorting_rules.gd")
const Routes := preload("res://core/sorting_routes.gd")
const Sites := preload("res://core/refinery_sites.gd")
const VERSION := 1
const IndustryRules := preload("res://data/industry_rules.gd")
const COUNTER_VERSION := 1
const LIMIT := 2147483647
var _seed := -1
var _active_id := 0
var _last_tick := -1
var _restored := false
var _lines := []
var _bins := {}
var _keeps := {}
var _routes := {}
var _order := []
var _managed := {}
var _revision := 0
var _player_action := false
const NONE := {}


func setup(world_seed: int) -> void:
	if _seed < 0:
		_seed = world_seed


func bind_active(world: WorldState) -> void:
	if world != null and world.ports == self and world.world_seed == _seed:
		_active_id = world.get_instance_id()


func snapshot() -> Dictionary:
	return {"version": VERSION, "world_seed": _seed, "lines": _lines.duplicate(true),
		"bins": _bins.duplicate(true), "keeps": _keeps.duplicate(true)}


func needs_home() -> bool:
	return not _lines.is_empty()


func bound_depot(level: int, index: int) -> bool:
	return level == 1 and _bins.has(str(index))


func bound_normal(level: int) -> bool:
	return level == 1 and _keeps.has("normal")


## 离线候选来自新解码的独立账。自动包裹会变更库存与修订，但不能夹带交互命令。
func has_player_action() -> bool:
	return _player_action


func pending_goods() -> bool:
	for bin in _bins.values():
		if not bin.stock.is_empty():
			return true
	for line in _lines:
		if not line.packet.is_empty():
			return true
	return false


## 只在普通场分拣启用时接管一种原料；堵仓、在途和保留都不能让旧线绕过。
func managed(level: int) -> Dictionary:
	return _managed if level == 1 and not _managed.is_empty() else NONE


static func _key(source: String, index: int) -> int:
	return index if source == "normal" else index + R.Automation.MAX_DEPOTS


static func _rank(line: Dictionary) -> int:
	return _key(line.source, line.index)


func _reindex() -> void:
	_lines.sort_custom(func(a, b): return _rank(a) < _rank(b))
	_order = _lines.duplicate()
	_order.sort_custom(func(a, b): return a.priority < b.priority if a.priority != b.priority else _rank(a) < _rank(b))
	_managed = {}
	for line in _lines:
		if line.source == "normal" and line.enabled:
			_managed[line.id] = true
	_managed.make_read_only()


func _find(source: String, index: int) -> Dictionary:
	for line in _lines:
		if source == line.source and index == line.index:
			return line
	return {}


func _owns(world: WorldState) -> bool:
	return world != null and world.ports == self and world.world_seed == _seed and _seed >= 0 \
		and _active_id == world.get_instance_id()


func _home(world: WorldState) -> bool:
	return world != null and world.world_seed == _seed and world.map_id == "level_1" and world.level_id == 1 \
		and world.water.active and world.water.world_seed == _seed and world.facilities.has(Routes.NORMAL)


static func _wet(world: WorldState) -> bool:
	return world.water.world_seed == world.world_seed and world.water.equipment >= WorldState.Water.SURFACE \
		and world.water.station.pos == WorldState.Water.SHORE


static func _sum(stock: Dictionary) -> int:
	var total := 0
	for n in stock.values():
		total += int(n)
	return total


func _reserved(index: int) -> int:
	var n := 0
	for line in _lines:
		if line.index == index:
			n += int(line.packet.get("n", 0))
	return n


func _free(index: int) -> int:
	return R.CAPACITY - _sum(_bins[str(index)].stock) - _reserved(index)


func _remaining(line: Dictionary, tick: int) -> int:
	if line.packet.is_empty():
		return 0
	return _routes[_rank(line)].ticks - (tick - line.packet.sent_tick)


func _reason(line: Dictionary, sources: Dictionary) -> StringName:
	if not line.packet.is_empty():
		return &"in_transit"
	if not line.enabled:
		return &"disabled"
	if _free(line.index) <= 0:
		return &"full"
	if not sources.has(line.source):
		return &"empty"
	var count: int = sources[line.source].output.get(line.id, 0)
	if count == 0:
		return &"empty"
	return &"reserved" if count <= _keeps[line.source][line.id] else &"ready"


func _display(world: WorldState, sources: Dictionary) -> Dictionary:
	var lines := []
	var bins := {}
	for key in _bins:
		var bin: Dictionary = _bins[key]
		var used := _sum(bin.stock)
		var booked := _reserved(int(key))
		bins[key] = {"position": Vector2(bin.x + 0.5, bin.y + 0.5), "stock": bin.stock.duplicate(),
			"used": used, "reserved": booked, "free": R.CAPACITY - used - booked}
		if bin.has("trade_point"):
			bins[key]["trade_point"] = bin.trade_point.duplicate()
	for line in _lines:
		var row: Dictionary = _routes[_rank(line)].duplicate(true)
		row.merge({"source": line.source, "index": line.index, "id": line.id, "priority": line.priority,
			"enabled": line.enabled, "keep": _keeps[line.source][line.id], "packet": line.packet.get("n", 0),
			"remaining": _remaining(line, world.tick), "reason": _reason(line, sources)})
		lines.append(row)
	return {"lines": lines, "bins": bins}


func marker(world: WorldState, level: int) -> Dictionary:
	if level != 1 or not needs_home() or not _owns(world):
		return {}
	return _display(world, {})


func view(world: WorldState, running: Dictionary) -> Dictionary:
	if not _owns(world):
		return {}
	var home: WorldState = world if world.level_id == 1 else running.get("1")
	var sources := {}
	if _home(home):
		var base: Dictionary = home.facilities[Routes.NORMAL]
		sources["normal"] = {"position": base.pos, "output": base.output.duplicate()}
		sources["wet"] = {"position": world.water.station.pos, "output": world.water.station.output.duplicate()}
	var out := _display(world, sources)
	out.merge({"world_seed": _seed, "level_id": world.level_id, "supported": _home(world),
		"wet_ready": _wet(world), "coins": world.industry.coins, "capacity": R.CAPACITY, "packet_limit": R.PACKET,
		"sources": sources, "managed": _managed.keys(), "keeps": _keeps.duplicate(true)})
	return out


static func _fail(code: StringName) -> Dictionary:
	return {"ok": false, "code": code, "data": {}, "events": []}


static func _event(tick: int, kind: StringName, data: Dictionary) -> Dictionary:
	data["level_id"] = 1
	return {"type": kind, "tick": tick, "payload": data}


func _seal(world: WorldState, fields: Dictionary) -> Dictionary:
	fields["world_seed"] = _seed
	fields["level_id"] = 1
	var identity := "%d:%d:%d:" % [world.get_instance_id(), get_instance_id(), _revision]
	fields["quote_id"] = (identity + JSON.stringify(fields, "", true, true)).sha256_text()
	return fields


static func _same(expected: Variant, given: Variant) -> bool:
	if typeof(expected) != typeof(given):
		return false
	if expected is Dictionary:
		if given.size() != expected.size():
			return false
		for k in given:
			if not k is String or not expected.has(k) or not _same(expected[k], given[k]):
				return false
		return true
	if expected is Array:
		if given.size() != expected.size():
			return false
		for i in expected.size():
			if not _same(expected[i], given[i]):
				return false
		return true
	return expected == given


func _pickup(world: WorldState, map: TestMap, index: int) -> Dictionary:
	if not _bins.has(str(index)) or world.materials.is_read_only() or not Routes.can_collect(world, map, index):
		return {}
	var bin: Dictionary = _bins[str(index)]
	if bin.stock.is_empty() or world.logistics.depots[index].pos != Vector2(bin.x + 0.5, bin.y + 0.5):
		return {}
	for id in bin.stock:
		if world.material_count(id) > LIMIT - bin.stock[id]:
			return {}
	return _seal(world, {"action": "collect", "price": 0, "index": index, "materials": bin.stock.duplicate()})


static func _kit(sku: Variant) -> bool:
	if sku is String:
		for grade in IndustryRules.GRADES.size():
			if sku == "factory_kit/%d" % grade:
				return true
	return false


## 首区实箱是唯一柜台载体。接线已付费，扩建再实扣一件指定套件；拆柜不退件。
func _counter_bid(world: WorldState, map: TestMap, p: Dictionary) -> Dictionary:
	var bin: Dictionary = _bins.get(str(p.index), {})
	if bin.is_empty() or bin.is_read_only() or _last_tick != world.tick:
		return {}
	var pos := Vector2(bin.x + 0.5, bin.y + 0.5)
	if world.logistics.depots[p.index].pos != pos:
		return {}
	var bid := {"index": p.index, "action": p.action, "position": pos}
	if p.action == "trade_install":
		if bin.has("trade_point") or not _kit(p.get("kit")) or not world.industry.discovered.has("factory_kit") \
				or world.industry.products.is_read_only() or map == null or not Routes.can_collect(world, map, p.index):
			return {}
		var available := int(world.industry.products.get(p.kit, 0)) - world.industry.production.reserved(p.kit)
		if available < 1:
			return {}
		bid.merge({"price": 0, "kit": p.kit, "available": available})
	elif not bin.has("trade_point"):
		return {}
	elif p.action == "trade_remove":
		if not bin.stock.is_empty() or _reserved(p.index) > 0 or map == null or not Routes.can_collect(world, map, p.index):
			return {}
		bid.merge({"price": 0, "refund": 0, "kit": bin.trade_point.kit, "built_tick": bin.trade_point.built_tick})
	else:
		if not p.get("merchant_id") is String or not p.get("id") is String or p.id not in R.MATERIALS \
				or not p.get("quantity") is int or p.quantity < 1 or not p.get("keep") is int \
				or p.keep < 0 or p.keep > R.CAPACITY or bin.stock.is_read_only():
			return {}
		# 预约是尚未到箱的包，已由容量单独计入，不能从现货扣两遍。
		var stock := int(bin.stock.get(p.id, 0))
		if p.quantity > stock - p.keep:
			return {}
		var terms := world.merchants.counter_line(world, p.merchant_id, p.id, p.quantity, stock)
		if terms.is_empty():
			return {}
		bid.merge(terms)
		bid.merge({"keep": p.keep, "kit": bin.trade_point.kit, "built_tick": bin.trade_point.built_tick})
	return _seal(world, bid)


## 交割只由当前商会的售货事务调用。复查整张已封签的订单，不能按外部传入数值扣任意仓。
func _debit_counter(world: WorldState, payload: Dictionary) -> Dictionary:
	if not is_same(payload.get("action"), "trade_sell"):
		return {}
	var q := _bid(world, null, payload)
	if q.is_empty() or not _same(q, payload):
		return {}
	var stock: Dictionary = _bins[str(q.index)].stock
	stock[q.id] -= q.quantity
	if stock[q.id] == 0:
		stock.erase(q.id)
	_player_action = true
	_revision += 1
	return q


static func _args(request: Dictionary) -> bool:
	return request.get("priority") is int and request.priority >= 1 and request.priority <= R.MAX_PRIORITY \
		and request.get("keep") is int and request.keep >= 0 and request.keep <= R.KEEP


func _bid(world: WorldState, map: TestMap, p: Dictionary) -> Dictionary:
	if not _owns(world) or not _home(world) or not p.get("action") is String or not p.get("index") is int \
			or p.index < 0 or p.index >= world.logistics.depots.size():
		return {}
	var i: int = p.index
	if p.action == "collect":
		return _pickup(world, map, i)
	if p.action in ["trade_install", "trade_sell", "trade_remove"]:
		return _counter_bid(world, map, p)
	if not p.get("source") is String or p.source not in R.SOURCES or (p.source == "wet" and not _wet(world)):
		return {}
	var source: String = p.source
	var line := _find(source, i)
	var out := {"action": p.action, "source": source, "index": i, "price": 0}
	if p.action == "connect":
		if not line.is_empty() or (_bins.size() >= R.DEPOTS and not _bins.has(str(i))) \
				or not p.get("id") is String or p.id not in R.MATERIALS or not _args(p):
			return {}
		var route := Routes.route(world, map, source, i)
		if route.is_empty():
			return {}
		out.merge(route, true)
		out.merge({"id": p.id, "priority": p.priority, "keep": _keeps.get(source, {}).get(p.id, p.keep), "enabled": true})
		return _seal(world, out)
	if line.is_empty():
		return {}
	var existing: Dictionary = _routes[_rank(line)]
	if world.logistics.depots[i].pos != existing.to or (source == "normal" and existing.from != world.facilities[Routes.NORMAL].pos):
		return {}
	out["id"] = line.id
	if p.action == "configure":
		if not _args(p) or not p.get("enabled") is bool:
			return {}
		if line.priority == p.priority and line.enabled == p.enabled and _keeps[source][line.id] == p.keep:
			return {}
		out.merge({"priority": p.priority, "keep": p.keep, "enabled": p.enabled})
	elif p.action == "disconnect":
		if not line.packet.is_empty() or not _bins[str(i)].stock.is_empty():
			return {}
		if _bins[str(i)].has("trade_point") and not _lines.any(func(other): return other.index == i and other.source != source):
			return {}
		out["refund"] = 0
	else:
		return {}
	return _seal(world, out)


func quote(world: WorldState, map: TestMap, request: Dictionary) -> Dictionary:
	if not request.get("action") is String:
		return {}
	var size: int = {"connect": 6, "configure": 6, "disconnect": 3, "collect": 2,
		"trade_install": 3, "trade_sell": 6, "trade_remove": 2}.get(request.action, -1)
	if request.size() != size:
		return {}
	for key in request:
		if not key is String:
			return {}
	return _bid(world, map, request)


func _link(world: WorldState, q: Dictionary) -> void:
	if not needs_home():
		_last_tick = world.tick
	var key := str(q.index)
	if not _bins.has(key):
		_bins[key] = {"x": floori(q.to.x), "y": floori(q.to.y), "stock": {}}
	if not _keeps.has(q.source):
		_keeps[q.source] = {}
	_keeps[q.source][q.id] = q.keep
	var line := {"source": q.source, "index": q.index, "id": q.id, "priority": q.priority,
		"enabled": true, "from_x": floori(q.from.x), "from_y": floori(q.from.y), "linked_tick": world.tick, "packet": {}}
	_lines.append(line)
	_routes[_rank(line)] = {"from": q.from, "to": q.to, "length": q.length, "ticks": q.ticks,
		"price": q.price, "path": q.path.duplicate()}
	world.industry.coins -= q.price


func _unlink(q: Dictionary) -> void:
	var line := _find(q.source, q.index)
	_routes.erase(_rank(line))
	_lines.erase(line)
	if not _lines.any(func(other): return other.index == q.index):
		_bins.erase(str(q.index))
	if not _lines.any(func(other): return other.source == q.source and other.id == q.id):
		_keeps[q.source].erase(q.id)
		if _keeps[q.source].is_empty():
			_keeps.erase(q.source)


func command(world: WorldState, map: TestMap, payload: Dictionary) -> Dictionary:
	if is_same(payload.get("action"), "trade_sell") and _owns(world):
		return world.merchants.sell_from_counter(world, payload)
	var q := _bid(world, map, payload)
	if q.is_empty() or not _same(q, payload):
		return _fail(&"quote_changed")
	if world.industry.coins < q.price:
		return _fail(&"insufficient_coins")
	var kind: StringName
	match q.action:
		"trade_install":
			var stock: Dictionary = world.industry.products
			stock[q.kit] -= 1
			if stock[q.kit] == 0:
				stock.erase(q.kit)
			_bins[str(q.index)]["trade_point"] = {"version": COUNTER_VERSION, "kit": q.kit, "built_tick": world.tick}
			kind = &"counter_installed"
		"trade_remove":
			_bins[str(q.index)].erase("trade_point")
			kind = &"counter_removed"
		"connect":
			_link(world, q)
			kind = &"sorting_connected"
		"configure":
			var line := _find(q.source, q.index)
			line.enabled = q.enabled
			line.priority = q.priority
			_keeps[q.source][q.id] = q.keep
			kind = &"sorting_changed"
		"disconnect":
			_unlink(q)
			kind = &"sorting_disconnected"
		"collect":
			_bins[str(q.index)].stock.clear()
			world.add_materials(q.materials)
			kind = &"sorting_collected"
	_player_action = true
	_revision += 1
	_reindex()
	q.erase("quote_id")
	var event := _event(world.tick, kind, q)
	return {"ok": true, "code": OK, "events": [event], "data": q.duplicate(true)}


static func _parcel(line: Dictionary, count: int) -> Dictionary:
	return {"source": line.source, "index": line.index, "materials": {line.id: count}, "automatic": true}


## 主世界在普通场、水站及原直达线结算后每步只调一次；在途不依赖电力或开关。
## 先校验所有端点，再按固定序到达及优先序发货。预约容量由唯一在途包推导，不重复入账。
func step(active: WorldState, running: Dictionary, events: Array) -> bool:
	if not needs_home():
		return true
	if not _owns(active) or active.tick != _last_tick + 1 or events.is_read_only():
		return false
	var home: WorldState = active if active.level_id == 1 else running.get("1")
	if not _home(home) or home.tick != active.tick or (_keeps.has("wet") and not _wet(active)):
		return false
	var sources := {"normal": home.facilities[Routes.NORMAL], "wet": active.water.station}
	for line in _lines:
		var route: Dictionary = _routes[_rank(line)]
		if line.index >= home.logistics.depots.size() or home.logistics.depots[line.index].pos != route.to \
				or sources[line.source].pos != route.from or sources[line.source].output.is_read_only() \
				or _remaining(line, active.tick) < 0:
			return false
	_last_tick = active.tick
	for line in _lines:
		if line.packet.is_empty() or _remaining(line, active.tick) > 0:
			continue
		var stock: Dictionary = _bins[str(line.index)].stock
		var n: int = line.packet.n
		stock[line.id] = int(stock.get(line.id, 0)) + n
		line.packet = {}
		_revision += 1
		events.append(_event(active.tick, &"sorting_arrived", _parcel(line, n)))
	for line in _order:
		if not line.enabled or not line.packet.is_empty():
			continue
		var station: Dictionary = sources[line.source]
		var free: int = int(station.output.get(line.id, 0)) - int(_keeps[line.source][line.id])
		if free <= 0:
			continue
		var n := mini(R.PACKET, mini(free, _free(line.index)))
		if n <= 0:
			continue
		station.output[line.id] -= n
		if station.output[line.id] == 0:
			station.output.erase(line.id)
		station.blocked = false
		line.packet = {"sent_tick": active.tick, "n": n}
		_revision += 1
		events.append(_event(active.tick, &"sorting_sent", _parcel(line, n)))
	return true


static func _integer(value: Variant, lo: int, hi: int) -> bool:
	return (value is int or value is float) and value >= lo and value <= hi and int(value) == value


static func _row(value: Variant, size: int) -> bool:
	if not value is Dictionary or value.size() != size:
		return false
	for field in value:
		if not field is String:
			return false
	return true


static func _decode_line(raw: Variant, tick: int) -> Dictionary:
	if not _row(raw, 9) or not raw.get("source") is String or raw.source not in R.SOURCES \
			or not _integer(raw.get("index"), 0, R.Automation.MAX_DEPOTS - 1) \
			or not raw.get("id") is String or raw.id not in R.MATERIALS or not raw.get("enabled") is bool \
			or not _integer(raw.get("priority"), 1, R.MAX_PRIORITY) or not _integer(raw.get("linked_tick"), 0, tick) \
			or not _integer(raw.get("from_x"), 0, 63) or not _integer(raw.get("from_y"), 0, 63) \
			or not raw.get("packet") is Dictionary:
		return {}
	var packet := {}
	var p: Dictionary = raw.packet
	if not p.is_empty():
		if not _row(p, 2) or not _integer(p.get("sent_tick"), int(raw.linked_tick) + 1, tick) \
				or not _integer(p.get("n"), 1, R.PACKET):
			return {}
		packet = {"sent_tick": int(p.sent_tick), "n": int(p.n)}
	return {"source": raw.source, "index": int(raw.index), "id": raw.id, "priority": int(raw.priority),
		"enabled": raw.enabled, "from_x": int(raw.from_x), "from_y": int(raw.from_y),
		"linked_tick": int(raw.linked_tick), "packet": packet}


## 整箱未提空时禁止拆线，因此每种实箱材料必须有仍存在的已付线路和足够旅行时间。
## 还原过程仅使用已校验地图、仓位与时钟，不接受存档指定长度、价钱、预占或倒计时。
static func _decode_bin(raw: Variant, path: Dictionary, reserved: int, possible: Dictionary,
		world: WorldState, version: int) -> Dictionary:
	var installed: bool = raw is Dictionary and raw.has("trade_point")
	if not _row(raw, 3 + int(installed)) or not _integer(raw.get("x"), 0, 63) or not _integer(raw.get("y"), 0, 63) \
			or path.to != Vector2(raw.x + 0.5, raw.y + 0.5) or not raw.get("stock") is Dictionary \
			or raw.stock.size() > R.MATERIALS.size():
		return {}
	var stock := {}
	var free := R.CAPACITY - reserved
	if free < 0:
		return {}
	for id in raw.stock:
		if not id is String or not _integer(raw.stock[id], 1, mini(free, possible.get(id, 0))):
			return {}
		stock[id] = int(raw.stock[id])
		free -= stock[id]
	var bin := {"x": int(raw.x), "y": int(raw.y), "stock": stock}
	if installed:
		var point = raw.trade_point
		if version < 38 or not _row(point, 3) or not _integer(point.get("version"), COUNTER_VERSION, COUNTER_VERSION) \
				or not _kit(point.get("kit")) or not world.industry.discovered.has("factory_kit") \
				or not _integer(point.get("built_tick"), 0, world.tick):
			return {}
		bin["trade_point"] = {"version": COUNTER_VERSION, "kit": point.kit, "built_tick": int(point.built_tick)}
	return bin


func restore(world: WorldState, raw: Variant, version: int, home: WorldState) -> bool:
	if _restored or needs_home() or world == null or world.ports != self or _seed < 0 or world.world_seed != _seed \
			or version < 3 or version > WorldState.SCHEMA_VERSION or world.tick < 0 or world.tick > LIMIT:
		return false
	if raw == null:
		_last_tick = world.tick
		_restored = true
		return true
	if version < 27 or not _home(home) or (world.level_id == 1 and home != world) or home.tick != world.tick \
			or not _row(raw, 5) or not _integer(raw.get("version"), VERSION, VERSION) \
			or not _integer(raw.get("world_seed"), _seed, _seed) or not raw.get("lines") is Array \
			or raw.lines.is_empty() or raw.lines.size() > R.SOURCES.size() * R.DEPOTS \
			or not raw.get("bins") is Dictionary or raw.bins.is_empty() or raw.bins.size() > R.DEPOTS \
			or not raw.get("keeps") is Dictionary or raw.keeps.size() > R.SOURCES.size():
		return false
	var map := Sites.terrain(home)
	var lines := []
	var routes := {}
	var bins := {}
	var keeps := {}
	var possible := {}
	var booked := {}
	var last := -1
	for saved in raw.lines:
		var line := _decode_line(saved, world.tick)
		if line.is_empty() or _rank(line) <= last or (line.source == "wet" and not _wet(world)):
			return false
		last = _rank(line)
		var route := Routes.route(home, map, line.source, line.index)
		if route.is_empty() or route.from != Vector2(line.from_x + 0.5, line.from_y + 0.5):
			return false
		var key := str(line.index)
		if not possible.has(key):
			possible[key] = {}
			booked[key] = 0
		var until := world.tick
		if not line.packet.is_empty():
			until = line.packet.sent_tick
			if world.tick - until >= route.ticks:
				return false
			booked[key] += line.packet.n
		var trips := floori(float(maxi(0, until - line.linked_tick - 1)) / route.ticks)
		possible[key][line.id] = int(possible[key].get(line.id, 0)) + trips * R.PACKET
		if not keeps.has(line.source):
			keeps[line.source] = {}
		keeps[line.source][line.id] = 0
		routes[last] = route
		lines.append(line)
	if not _row(raw.bins, possible.size()) or not _row(raw.keeps, keeps.size()):
		return false
	for source in keeps:
		var values = raw.keeps.get(source)
		if not _row(values, keeps[source].size()):
			return false
		for id in keeps[source]:
			if not _integer(values.get(id), 0, R.KEEP):
				return false
			keeps[source][id] = int(values[id])
	for line in lines:
		var key := str(line.index)
		if not bins.has(key):
			var bin := _decode_bin(raw.bins.get(key), routes[_rank(line)], booked[key], possible[key], world, version)
			if bin.is_empty():
				return false
			bins[key] = bin
	_lines = lines
	_routes = routes
	_bins = bins
	_keeps = keeps
	_last_tick = world.tick
	_restored = true
	_reindex()
	return true
