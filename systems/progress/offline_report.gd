extends RefCounted

## G11 / 07.1：一份报告只跟踪一次隔离的离线候选，不持有世界、整局快照或事件数组。
## 调用者只传入自动化事件片；是否写盘及展示由槽位事务决定。这里绝不发放奖励。
const Policy := preload("res://systems/progress/offline_policy.gd")
const R := preload("res://data/industry_rules.gd")
const Power := preload("res://data/power_rules.gd")
const Automation := preload("res://data/automation_rules.gd")
var _started := false
var _active := false
var _sim_id := 0
var _world_id := 0
var _power_id := 0
var _fuel_before := {}
var _last_event := 0
var _target := 0
var _coins := 0
var _materials := {}
var _products := {}
var _summary := {}
var _first_ending := {}
var _refinery_sources := {}
var _sort_lines := {}
var _sort_bins := {}
var _sorted := 0
var _skimmer_id := 0
var _water_id := 0
var _skimmer_before := {}
var _skimmer_tick := -1
var _berth := Vector2.INF
var _skimmer_model := {}
var _skimmer_goods := {}
var _skimmed := {}
var _wet_arrivals := 0
var _kelp_before := 0
var _kelp_sales_before := {}
var _onboard := ""


func begin(sim, plan: Dictionary) -> void:
	if _started:
		return
	_started = true
	if sim == null or sim.state == null:
		return
	var world: WorldState = sim.state
	var window := Policy.plan(plan.get("last_wall_time"), plan.get("checkpoint"), world.tick)
	if not window.ok or window != plan or window.credited_seconds <= 0:
		return
	_sim_id = sim.get_instance_id()
	_world_id = world.get_instance_id()
	_power_id = world.power.get_instance_id()
	_fuel_before = world.power.fuel_totals()
	_kelp_before = world.kelp_farm.total()
	_kelp_sales_before = world.merchants.kelp_totals()
	_begin_skimmer(world)
	_last_event = world.tick
	_target = window.target_tick
	_coins = world.industry.coins
	# 离线不能建厂、启机或改线。停机仍可送达原有在途包，仅保留来源与仓号。
	var sites: Dictionary = world.refineries.snapshot().sites
	for key in sites:
		var site: Dictionary = sites[key]
		_refinery_sources[int(key)] = {"enabled": site.enabled, "index": site.link.get("index", -1)}
	# 离线不能改线或领箱；只跟踪已付费各线的单一包和少量仓箱库存。停发时仍保留已发包。
	var ports := world.ports.snapshot()
	for line in ports.lines:
		var lane := Vector2i(int(line.source == "wet"), line.index)
		_sort_lines[lane] = {"id": line.id, "enabled": line.enabled, "n": line.packet.get("n", 0),
			"sent": line.packet.get("sent_tick", -1)}
	for key in ports.bins:
		_sort_bins[key] = ports.bins[key].stock
	for id in ConfigLoader.load_material_names():
		_materials[id] = world.material_count(id)
	for product in R.RECIPES:
		for grade in R.GRADES.size():
			var key := "%s/%d" % [product, grade]
			_products[key] = world.industry.products.get(key, 0)
	_summary = {"elapsed_seconds": window.elapsed_seconds, "credited_seconds": window.credited_seconds,
		"capped": window.capped, "processed": 0, "produced": 0, "shipped": 0, "harvested": 0,
		"refined": 0, "refinery_deliveries": 0, "local_deliveries": 0, "remote_deliveries": 0,
		"sold": 0, "sold_value": 0}
	_active = true


## 每次传入不重叠的一段完整模拟步。一个 tick 可有多条事件；丢弃已核算的整个旧片。
func record(events: Array) -> void:
	if not _active:
		return
	var after := _last_event
	var seen := {}
	var credited_depots := {}
	for event in events:
		if not event is Dictionary or not event.get("tick") is int or event.tick <= after or event.tick > _target \
				or not event.get("payload") is Dictionary:
			continue
		_last_event = maxi(_last_event, event.tick)
		var data: Dictionary = event.payload
		match event.get("type"):
			&"planet_restored":
				# 只记首条小型凭证。档案来自候选世界，提交前绝不去报告里展示。
				if _first_ending.is_empty() and data.get("world_seed") is int:
					_first_ending = {"type": &"planet_restored", "tick": event.tick,
						"payload": {"world_seed": data.world_seed}}
			&"batch_completed":
				if data.get("materials") is Dictionary and not data.materials.is_empty():
					_summary.processed += 1
			&"fiber_harvested":
				# 同步多区可同时收获；一处每步最多一份，手动采收、重复行都不能增加离线计数。
				if not is_same(data.get("automatic"), true) or data.get("species") != "fiber_grass" \
						or not is_same(data.get("quantity"), 1) or not data.get("level_id") is int \
						or data.level_id < 1 or data.level_id > Power.max_harvesters() \
						or not data.get("materials") is Dictionary or data.materials.size() != 1 \
						or not is_same(data.materials.get("plant_fiber"), 1):
					continue
				var key := Vector3i(event.tick, data.level_id, 0)
				if not seen.has(key):
					seen[key] = true
					_summary.harvested += 1
			&"refinery_finished", &"refinery_arrived":
				# 每站每步可各完成一批、到货一车；完工只进出料箱，手领与发车都不算送达。
				var arrived: bool = event.type == &"refinery_arrived"
				if not _refinery_receipt(data, arrived):
					continue
				var stamp := Vector3i(event.tick, data.level_id, 2 if arrived else 1)
				if not seen.has(stamp):
					seen[stamp] = true
					if arrived:
						_summary.refinery_deliveries += 1
					else:
						_summary.refined += 1
			&"skimmer_collected", &"skimmer_unloaded":
				_skimmer_event(event.tick, data, event.type == &"skimmer_unloaded")
			&"sorting_sent", &"sorting_arrived":
				_sorting_event(event.tick, data, event.type == &"sorting_arrived")
			&"auto_finished":
				if R.RECIPES.has(data.get("product")) and data.get("grade") is int and data.grade >= 0 \
						and data.grade < R.GRADES.size():
					_summary.produced += 1
			&"freight_arrived":
				var level = data.get("level_id")
				var index = data.get("index")
				if level is int and level > 0 and index is int and index >= 0 and index < Automation.MAX_DEPOTS \
						and data.get("materials") is Dictionary and not data.materials.is_empty():
					# Logistics.step 每步每仓只卸一个包；属地不同的同号仓、同区不同仓都独立计。
					var receipt := Vector3i(event.tick, level, index)
					if not credited_depots.has(receipt):
						credited_depots[receipt] = true
						_summary.local_deliveries += 1
			&"dispatch_arrived":
				# 付费车交接给实体仓后，若总库已满仍可能等候。只由该仓的实际签收入总库计数。
				# 免费车直接送普通场废品，仍单计一次到场，不说是材料入库。
				if not data.has("to_depot") and data.get("units") is int and data.units > 0:
					_summary.remote_deliveries += 1
			&"traded":
				if is_same(data.get("automatic"), true) and data.get("action") == "sell" \
						and (data.get("id") in R.MATERIALS or _products.has(data.get("id"))) \
						and data.get("quantity") is int and data.quantity > 0 and data.quantity <= Policy.MAX_TICK \
						and data.get("price") is int and data.price > 0 and data.price <= Policy.MAX_TICK:
					_summary.sold += data.quantity
					_summary.sold_value += data.price


## marker 来自绑定当前世界的真实机型，不以玩家有潜水模块推断艇也已升级。
static func _model(world: WorldState) -> Dictionary:
	var boat := world.skimmer.marker(world)
	if boat.is_empty() or world.water.equipment < WorldState.Water.SURFACE:
		return {}
	var model := {"casing": boat.casing}
	if boat.upgraded:
		if world.water.equipment != WorldState.Water.DEEP or not world.industry.discovered.has("precision_rotor") \
				or boat.deep_grade < 0 or boat.deep_grade >= R.GRADES.size() \
				or boat.rotor != "precision_rotor/%d" % boat.deep_grade:
			return {}
		model["rotor"] = boat.rotor
	return model


## 西水只有一艘机、一件独立货舱。按本次机型、起始水深和艇内废品 ID 逐件核对；
## 离线不建机或改装，不凭事件名或玩家净库存猜测来源。远区仍用原首区接驳点。
func _begin_skimmer(world: WorldState) -> void:
	_skimmer_model = _model(world)
	if _skimmer_model.is_empty():
		return
	_skimmer_id = world.skimmer.get_instance_id()
	_water_id = world.water.get_instance_id()
	_skimmer_before = world.skimmer.totals()
	_berth = world.water.skimmer_dock()
	if not world.skimmer.cargo().is_empty():
		_onboard = world.skimmer.snapshot().target_id
	for id in world.water.finds:
		if world.water.taken.has(id) != (id == _onboard):
			continue
		var row: Dictionary = world.water.finds[id]
		var depth := world.water.skimmer_depth(Vector2i(row.position.floor()))
		var shallow: bool = depth == WorldState.Water.SURFACE and row.item_id in ["wet_drum", "wet_net"]
		var wreck: bool = depth == WorldState.Water.DEEP and row.item_id == "wet_wreck" and _skimmer_model.has("rotor")
		if shallow or wreck:
			_skimmer_goods[id] = {"item_id": row.item_id, "position": row.position}


func _skimmer_event(tick: int, data: Dictionary, unloaded: bool) -> void:
	if _skimmer_id == 0 or not _berth.is_finite() or tick <= _skimmer_tick \
			or not is_same(data.get("automatic"), true) or not is_same(data.get("level_id"), 1) \
			or not is_same(data.get("facility_id"), WorldState.Water.WET) or not is_same(data.get("quantity"), 1) \
			or not data.get("waste_id") is String or not _skimmer_goods.has(data.waste_id):
		return
	var id: String = data.waste_id
	var row: Dictionary = _skimmer_goods[id]
	if not is_same(data.get("item_id"), row.item_id) or not is_same(data.get("position"), _berth if unloaded else row.position):
		return
	if unloaded:
		if id != _onboard:
			return
		_onboard = ""
		_skimmer_goods.erase(id)
		_wet_arrivals += 1
	else:
		if not _onboard.is_empty():
			return
		_onboard = id
		_skimmed[id] = true
	_skimmer_tick = tick


## 同一候选的运行时流水、实际艇舱和已清掉的水废必须都与收据相符。
## 送站不是加工完成、更不是总库到货。没有对应活动时保留原报告形状。
func _skimmer_summary(world: WorldState, result: Dictionary) -> void:
	if _skimmer_id == 0 or _model(world) != _skimmer_model:
		return
	var totals := world.skimmer.totals()
	if totals.collected - _skimmer_before.collected != _skimmed.size() \
			or totals.unloaded - _skimmer_before.unloaded != _wet_arrivals:
		return
	for id in _skimmed:
		if not world.water.taken.has(id):
			return
	if _onboard.is_empty():
		if not world.skimmer.cargo().is_empty():
			return
	elif not _skimmer_goods.has(_onboard) or not world.water.taken.has(_onboard) \
			or world.skimmer.snapshot().target_id != _onboard or world.skimmer.cargo() != {_skimmer_goods[_onboard].item_id: 1}:
		return
	if not _skimmed.is_empty():
		result["skimmer_collected"] = _skimmed.size()
	if _wet_arrivals > 0:
		result["skimmer_unloaded"] = _wet_arrivals
	if _skimmer_model.has("rotor") and (_wet_arrivals > 0 or not _skimmed.is_empty()):
		result["deep_skimmer"] = true


## 同步可有两源、两库。只接受已存在的单线包，重复到达、错物料和同一步假发假收均无效。
func _sorting_event(tick: int, data: Dictionary, arrived: bool) -> void:
	if not is_same(data.get("automatic"), true) or not is_same(data.get("level_id"), 1) \
			or not data.get("source") is String or data.source not in ["normal", "wet"] \
			or not data.get("index") is int or data.index < 0 or data.index >= Automation.MAX_DEPOTS \
			or not data.get("materials") is Dictionary or data.materials.size() != 1:
		return
	var lane := Vector2i(int(data.source == "wet"), data.index)
	var line: Dictionary = _sort_lines.get(lane, {})
	if line.is_empty():
		return
	var n = data.materials.get(line.id)
	if not n is int or n < 1 or n > Automation.PACKET or tick <= line.sent:
		return
	if arrived:
		if line.n != n:
			return
		line.n = 0
		var stock: Dictionary = _sort_bins[str(data.index)]
		stock[line.id] = int(stock.get(line.id, 0)) + n
		_sorted += 1
	elif line.enabled and line.n == 0:
		line.n = n
		line.sent = tick


func _sorted_arrivals(world: WorldState) -> int:
	if _sorted > 0:
		var bins: Dictionary = world.ports.snapshot().bins
		for key in _sort_bins:
			if bins.get(key, {}).get("stock") != _sort_bins[key]:
				return 0
	return _sorted


func _refinery_receipt(data: Dictionary, arrived: bool) -> bool:
	if not is_same(data.get("automatic"), true) or not data.get("level_id") is int \
			or data.level_id < 1 or data.level_id > Power.max_refineries() \
			or not data.get("facility_id") is String or data.facility_id != ("refiner_%02d_01" % data.level_id) \
			or not data.get("materials") is Dictionary or data.materials.size() != 1 \
			or not is_same(data.materials.get("bio_resin"), R.REFINING_BATCH.bio_resin):
		return false
	var source: Dictionary = _refinery_sources.get(data.level_id, {})
	if source.is_empty():
		return false
	if arrived:
		return is_same(data.get("index"), source.index) and source.index >= 0 and source.index < Automation.MAX_DEPOTS
	return source.enabled and data.get("cost") is Dictionary and data.cost.size() == 1 \
		and is_same(data.cost.get("plant_fiber"), R.REFINING_BATCH.plant_fiber)


static func _delta(before: Dictionary, after: Dictionary) -> Dictionary:
	var changes := {}
	for id in before:
		var net := int(after.get(id, 0)) - int(before[id])
		if net != 0:
			changes[id] = net
	return changes


func ending_event() -> Dictionary:
	return _first_ending.duplicate(true) if _active else {}


func cancel() -> void:
	_started = true
	_active = false


## 净变化直接比较玩家库存，不能把处理场输出、在途货、预留和已经进仓的材料重复相加。
func finish(sim) -> Dictionary:
	if not _active:
		return {}
	_active = false
	if sim == null or sim.get_instance_id() != _sim_id or sim.state == null \
			or sim.state.get_instance_id() != _world_id or sim.state.tick != _target:
		return {}
	var world: WorldState = sim.state
	if world.power.get_instance_id() != _power_id \
			or (_skimmer_id != 0 and (world.skimmer.get_instance_id() != _skimmer_id or world.water.get_instance_id() != _water_id)):
		return {}
	# 只计同一候选电网的实际新点火；已付余时、伪事件或同批次收支抵销不改变用量。
	var used := {}
	var totals := world.power.fuel_totals()
	for id in Power.FUELS:
		var count: int = totals[id] - _fuel_before[id]
		if count < 0:
			return {}
		if count > 0:
			used[id] = count
	var result := _summary.duplicate()
	_skimmer_summary(world, result)
	if not used.is_empty():
		result.fuel_used = used
	result.shipped = result.local_deliveries + result.remote_deliveries + result.refinery_deliveries
	# 箱内实收仅作提示，不能计作直达入库、全局材料或自动销售。
	var sorted := _sorted_arrivals(world)
	if sorted > 0:
		result.sorted_deliveries = sorted
	result.coin_delta = world.industry.coins - _coins
	# 以机组累计完成数计算毛产出，避免同窗口点火消耗抵消采收记录。
	var kelp := world.kelp_farm.total() - _kelp_before
	if kelp > 0:
		result.kelp_harvested = kelp
	var sales := world.merchants.kelp_totals()
	if sales.sold > _kelp_sales_before.sold:
		result.kelp_sold = sales.sold - _kelp_sales_before.sold
		result.kelp_revenue = sales.revenue - _kelp_sales_before.revenue
		result.sold += result.kelp_sold
		result.sold_value += result.kelp_revenue
	result.material_delta = _delta(_materials, world.materials)
	result.product_delta = _delta(_products, world.industry.products)
	var blockers: Array = sim.query({"kind": &"return_status"}).get("rows", [])
	if not blockers.is_empty():
		result.blockers = blockers
	return result
