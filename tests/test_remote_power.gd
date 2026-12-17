extends SceneTree

## 单独检查调度的准备/消耗界面，不推进玩家所在区的设备或制造。
const Bases := preload("res://systems/world/remote_bases.gd")
const Codec := preload("res://systems/progress/save_codec.gd")
const Work := preload("res://core/powered_work.gd")
const R := preload("res://core/recycling.gd")
var passed := 0
var failed := 0
var active: WorldState
var wet
var bases
var regions := {}
var events := []


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)


func _world(id: int) -> WorldState:
	var result := WorldState.new()
	result.setup(ConfigLoader.load_level_config(id - 1))
	return result


func _reset() -> void:
	active = _world(3)
	wet = active.water
	bases = Bases.new(Simulation)
	regions.clear()
	events.clear()


func _open(id: int) -> void:
	var w := _world(id)
	w.facilities.values()[0].input = {"crushed_can": 1}
	regions[str(id)] = w.region_save()
	bases.ensure(str(id), regions)


func _job(id: int) -> Dictionary:
	return bases.running[str(id)].facilities.values()[0].job


func _step(keep: Array, units: int) -> int:
	active.tick += 1
	var demand := int(wet.prepare(active)) + int(bases.prepare(active, regions, keep))
	wet.consume(active, events, units)
	bases.consume(active, regions, events, units, keep)
	return demand


func _shared() -> void:
	# 先打开 10 再开 1，保证结算按数值而不是载入或字典顺序。
	_open(10)
	_open(2)
	_open(1)
	wet.station.input = {"wet_drum": 1}
	var keep := ["1", "10"]
	var frozen: Dictionary = regions["2"].duplicate(true)
	_check("玩家离岸后仅统计一座水站及两个在途端点", not wet.active and _step(keep, 250000) == 3)
	_check("末车已离开且没有驻留或接线的区先冻结，不占负载",
		bases.order == ["1", "10"] and regions["2"] == frozen)
	_check("同一份四分之一步分别给水站和两处远区", wet.station.job.get("work_credit") == 250000
		and _job(1).get("work_credit") == 250000 and _job(10).get("work_credit") == 250000
		and bases.running["1"].water.station.job.is_empty())
	var before: Dictionary = bases.snapshot(regions)
	var sea: Dictionary = wet.snapshot()
	_check("无电不扣库存、不改计时，仍报告在制负载", _step(keep, 0) == 3
		and wet.snapshot() == sea and bases.snapshot(regions) == before and events.is_empty())
	for i in R.DURATION - 1:
		active.tick += 1
		wet.step(active, events)
		bases.step(active, regions, events, keep)
	_check("满速兼容入口每轮只推进一次，保留先前小数",
		events.is_empty() and _job(1).remaining == 1 and wet.station.job.remaining == 1
		and _job(10).work_credit == 250000)
	_check("最后一个工作单位前仍无产出", _step(keep, 749999) == 3 and events.is_empty())
	_check("足额才完成，顺序仍为水站、远区 1、远区 10", _step(keep, 1) == 3 and events.size() == 3
		and events[0].payload.facility_id == WorldState.Water.WET
		and events[1].payload.level_id == 1 and events[2].payload.level_id == 10
		and events.all(func(e): return e.type == &"batch_completed" and e.tick == active.tick))
	_check("产出正确且下轮不重复计负载、发事件", _step(keep, Work.SCALE) == 0 and events.size() == 3
		and wet.station.output == {"metal": 1, "plastic": 2}
		and bases.running["10"].facilities.values()[0].output == {"metal": 1})


func _save() -> void:
	_reset()
	_open(1)
	# The persisted water station needs genuine seed-matched native intake evidence, even off the coast.
	var coast := _world(1)
	coast.water.equipment = WorldState.Water.DEEP
	var wreck := ""
	for id in coast.water.finds:
		if coast.water.finds[id].item_id == "wet_wreck" and coast.water.take_find(id,WorldState.Water.DEEP):
			wreck = id
			break
	if wreck.is_empty() or not wet.restore(coast.water.snapshot(),active):
		_check("离岸水站夹具可还原真实原生废品",false)
		return
	wet.station.input = {"wet_wreck": 1}
	_step(["1"], 333333)
	var original: String = JSON.stringify(wet.snapshot(), "", true, true)
	var sea: Dictionary = JSON.parse_string(original)
	var row: Dictionary = JSON.parse_string(JSON.stringify(bases.snapshot(regions)["1"]))
	var config := ConfigLoader.load_level_config(0)
	var other: Variant = WorldState.Water.new()
	_check("旧水站读取接口拒绝私带小数", not other.restore(sea, active))
	other = WorldState.Water.new()
	_check("新版水站恢复精确整数余量", other.restore(sea, active, true)
		and other.station.job.work_credit is int and other.station.job.work_credit == 333333
		and other.taken == {wreck:true} and other.station.input == {"wet_wreck":1}
		and JSON.stringify(other.snapshot(), "", true, true) == original)
	var forged := sea.duplicate(true)
	forged.taken = []
	_check("无原生打捞凭据时拒绝同一在制水货", not WorldState.Water.new().restore(forged,active,true))
	_check("旧版远区拒绝私带小数", not Codec.apply_region(_world(1), row, false, false, config, 14))
	_check("在制远区失去端点后冻结保留余量", _step([], Work.SCALE) == 1 and bases.order.is_empty()
		and regions["1"].facilities[0].job.work_credit == 333333)
	_check("再次唤醒只消费剩余工作量", bases.ensure("1", regions) and _step(["1"], 666667) == 2
		and _job(1).remaining == R.DURATION - 1 and not _job(1).has("work_credit"))
	var rejected := true
	for invalid in [0, -1, 1000000, 3.5, "17", true]:
		other = WorldState.Water.new()
		sea.job.work_credit = invalid
		row.facilities[0].job.work_credit = invalid
		if other.restore(sea, active, true) or Codec.apply_region(_world(1), row, false, false, config, 15):
			rejected = false
	_check("水域与远区均拒绝越界、非整或错误类型的小数", rejected)


func _traffic() -> void:
	_reset()
	var w := _world(1)
	var cfg := ConfigLoader.load_level_config(0)
	var map := TestMap.new()
	map.setup(cfg.map_width, cfg.map_height, cfg.blocked_cells)
	w.add_materials({"metal": 3, "plastic": 2})
	w.industry.coins = 100
	w.logistics.build(w, map, Vector2(4.5, 28.5))
	w.logistics.connect_depot(w, map, w.logistics.quote(w, map, 0))
	var f: Dictionary = w.facilities.values()[0]
	f.input = {"crushed_can": 1}
	f.output = {"metal": R.OUTPUT_LIMIT}
	regions["1"] = w.region_save()
	bases.track(regions["1"])
	_check("接线的远区即使没有端点也保留，堵仓当步不取电", bases.running.has("1") and _step([], 0) == 0)
	var depot: Dictionary = bases.running["1"].logistics.depots[0]
	var packet: Dictionary = depot.packet.duplicate()
	_check("零供电也从堵仓装运，当步不开新任务", not packet.is_empty() and _job(1).is_empty())
	var ticks: int = depot.remaining
	for i in ticks - 1:
		_step([], 0)
	_check("下一步才开工，断电期间运输时钟独立", events.is_empty() and depot.remaining == 1
		and _job(1).remaining == R.DURATION)
	_check("按期入库一次并标明远区，回收仍未前进", _step([], 0) == 1 and active.materials == packet
		and events.size() == 1 and events[0].type == &"freight_arrived" and events[0].payload.level_id == 1
		and _job(1).remaining == R.DURATION)


func _resident() -> void:
	_reset()
	var w := _world(1)
	w.add_device("dev_0", w.facilities.values()[0].pos, 4)
	var device: Dictionary = w.devices.dev_0
	device.stationed = true
	device.mode = "return"
	w.device_add_cargo(device, "crushed_can", 1)
	regions["1"] = w.region_save()
	bases.track(regions["1"])
	active.tick += 1
	bases.step_devices(active, events)
	var demand: int = bases.prepare(active, regions)
	bases.consume(active, regions, events, 0)
	_check("无接线和端点的驻留机仍先交货，断电不阻止返航交接", demand == 1
		and events.size() == 1 and events[0].payload.level_id == 1
		and bases.running["1"].devices.dev_0.cargo_used == 0)
	_check("驻留场当步预留不生产，来电后只获本轮配额", _job(1).remaining == R.DURATION
		and _step([], 500000) == 1 and _job(1).work_credit == 500000)


func _init() -> void:
	_reset()
	var ready: bool = wet.has_method("prepare") and wet.has_method("consume") \
		and bases.has_method("prepare") and bases.has_method("consume")
	_check("水站和远区能在统一分配供电前报告需求", ready)
	if ready:
		_shared()
		_save()
		_traffic()
		_resident()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
