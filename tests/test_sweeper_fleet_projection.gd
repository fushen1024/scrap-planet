extends SceneTree

## 合成资金、既往到访和出发点；正式制造、询价、存档事务、步进及可见邻景生命周期。
## 检查 WorldView 真正用于绘制的行，不把相机内存在的预览副本等同于机器所有权。
const SEED := 38157
const SIZE := Vector2i(512, 256)
const TARGET := 12
const ID := "dev_0"
const SEAM := Rect2(7, 50, 26, 29)
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> bool:
	print("[PASS] " if ok else "[FAIL] ", label)
	passed += int(ok)
	failed += int(not ok)
	return ok


func _run() -> void:
	var game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	await _exercise(game)
	game.free()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))


func _exercise(game) -> void:
	var opened := SaveManager.start_slot(1, "new", SEED, 4, SIZE)
	if not _check("隔离世界", opened.ok and SaveManager.is_test_directory()):
		return
	var sim: Simulation = opened.simulation
	sim.state.robot.pos = sim.state.facilities.values()[0].pos
	sim.state.add_materials({"metal": 40, "plastic": 30})
	if not _check("造出唯一的清扫机", sim.submit({"type": &"craft_device", "payload": {}}).ok
			and sim.state.devices.keys() == [ID]):
		return
	var destination := WorldState.new()
	destination.setup(ConfigLoader.load_level_config(TARGET - 1, SEED, 4, SIZE))
	sim.state.visited[TARGET] = true
	sim._waypoints[TARGET] = true
	sim._regions[str(TARGET)] = destination.region_save()
	sim.state.devices[ID].pos = Vector2(19.5, 63.5)
	if not _check("首次派工前真实保存", SaveManager.save(sim)):
		return
	_follow_control(sim)
	_frozen_control(sim)
	game._start_session(sim)
	game._audio_enabled = false
	game._vibration_enabled = false
	game._sync_centers(1, SEAM)
	var preview: WorldView = game._centers.get(TARGET)
	if not _check("同屏邻区出现时，处理场没有设备", preview != null
			and preview.sim.state.devices.is_empty() and preview.preview_fleet.is_empty()):
		return
	var point := sim.state.water.geo.absolute(TARGET, Vector2i(19, 2))
	var quote := sim.begin_sweeper_quote(ID, point)
	while quote.phase == &"pending":
		quote = sim.pump_sweeper_quote()
		await process_frame
	if not _check("真实询价并提交唯一在途机", quote.phase == &"ready"
			and SaveManager.commit_sweeper_dispatch(sim, quote.payload).ok):
		return
	_transit_control(sim)
	# 模拟缓存看见的上一帧设备，当前帧必须用真实空列表覆盖；不改模拟设备。
	preview.preview_fleet = [{"id": ID, "position": destination.facilities.values()[0].pos}]
	game._sync_centers(1, SEAM)
	_check("出发时只绘制在途位置", sim.query({"kind": &"collection"}).devices.is_empty()
		and sim.query({"kind": &"sweeper_transit_view"}).sweeper_transit[0].id == ID
		and preview.preview_fleet.is_empty())
	# 真实邻景连续存在，不靠重新打开地图或退出游戏让机器出现。
	for i in 120:
		if not sim._sweeper_transit.contains(ID):
			break
		sim.advance_to(sim.state.tick + 1)
		game._sync_centers(1, SEAM)
	if not _check("同一邻景、只交一次，源区和在途已释放", game._centers.get(TARGET) == preview
			and sim.query({"kind": &"collection"}).devices.is_empty()
			and sim.query({"kind": &"sweeper_transit_view"}).sweeper_transit.is_empty()
			and sim._remote.running[str(TARGET)].devices.keys() == [ID]):
		return
	var resident: Dictionary = sim._remote.running[str(TARGET)].devices[ID]
	_check("交机当帧显示真实驻机而不是空预览", _one(preview.preview_fleet, resident))
	var arrival: Vector2 = resident.pos
	for i in 120:
		sim.advance_to(sim.state.tick + 1)
		if resident.pos != arrival and resident.cargo_used > 0:
			break
	print("首次拾货后移动: ", sim.state.tick, " ", resident.pos, " cargo=", resident.cargo_used)
	game._sync_centers(1, SEAM)
	_check("位置按同一 ID 随远端作业更新，不停留在交接点", resident.pos != arrival and resident.cargo_used > 0
		and _one(preview.preview_fleet, resident))
	if not _check("驻机版本落盘", SaveManager.save(sim)):
		return
	var resumed := SaveManager.start_slot(1, "continue")
	if not _check("重读持久化驻机", resumed.ok):
		return
	var restored: Simulation = resumed.simulation
	game._start_session(restored)
	for i in 2:
		game._sync_centers(1, SEAM)
		var node: WorldView = game._centers.get(TARGET)
		var live: Dictionary = restored._remote.running[str(TARGET)].devices[ID]
		_check("冷读/邻景回收后只有一个带身份的驻机 %d" % i, node != null
			and _one(node.preview_fleet, live) and restored.state.devices.is_empty())
		game._sync_centers(1, Rect2(10, 10, 20, 20))
		_check("邻景退场不留绘制行 %d" % i, not game._centers.has(TARGET)
			and node.preview_fleet.is_empty())


	if not _check("到驻机所在地接管显示，原区不残留", restored._enter_level(TARGET).ok
			and restored.state.devices.keys() == [ID] and restored.state.devices[ID].stationed
			and restored.query({"kind": &"neighbor_fleet", "id": 1}).devices.is_empty()):
		return
	for i in 2400:
		if restored.state.devices[ID].cargo_used == 0:
			break
		restored.advance_to(restored.state.tick + 1)
	print("交货后空舱: ", restored.state.tick, " ", restored.state.devices[ID].pos)
	if not _check("空舱暂停，准备第二次跨区派回", restored.submit({"type": &"device",
			"payload": {"id": ID, "action": "pause"}}).ok and restored.state.devices[ID].cargo_used == 0):
		return
	point = restored.state.water.geo.absolute(1, Vector2i(19, 63))
	quote = restored.begin_sweeper_quote(ID, point)
	while quote.phase == &"pending":
		quote = restored.pump_sweeper_quote()
		await process_frame
	if not _check("从驻地真实派回原区", quote.phase == &"ready"
			and SaveManager.commit_sweeper_dispatch(restored, quote.payload).ok):
		return
	game._start_session(restored)
	var reverse := Rect2(7, -14, 26, 29)
	game._sync_centers(TARGET, reverse)
	_check("原驻地无停机、目标也不提前出现", restored.state.devices.is_empty()
		and restored._sweeper_transit.contains(ID) and game._centers.has(1)
		and game._centers[1].preview_fleet.is_empty())
	for i in 120:
		if not restored._sweeper_transit.contains(ID):
			break
		restored.advance_to(restored.state.tick + 10)
	game._sync_centers(TARGET, reverse)
	_check("第二次交机只在目标出现一次", restored.state.devices.is_empty()
		and not restored._sweeper_transit.contains(ID) and restored._remote.running.has("1")
		and restored._remote.running["1"].devices.has(ID) and game._centers.has(1)
		and _one(game._centers[1].preview_fleet, restored._remote.running["1"].devices[ID]))


# 显式随行时旧图不应留副本。合成清空中心，非全地形完成断言。
func _follow_control(source: Simulation) -> void:
	var sim := Simulation.new()
	if not _check("独立重建随行对照档", sim.restore(source.snapshot()).ok):
		return
	for waste_id in sim.state.wastes.keys():
		while sim.state.has_waste(waste_id):
			sim.state.take_one_waste(waste_id)
	var home: Vector2 = sim.state.facilities.values()[0].pos
	sim.state.devices[ID].pos = home
	print("首次造机驻留设置: ", sim.state.devices[ID].stationed)
	if not _check("驻留机须显式改为随行", not sim.state.devices[ID].stationed
			or sim.submit({"type": &"device", "payload": {"action": "station", "id": ID}}).ok):
		return
	for i in 2:
		if not _check("随行去异地 %d" % i, sim._enter_level(TARGET).ok):
			return
		var base: Vector2 = sim.state.facilities.values()[0].pos
		sim.advance_to(sim.state.tick + 5)
		_check("同 ID 异地作业、原区无副本 %d" % i, sim.state.devices.keys() == [ID]
			and sim.state.devices[ID].pos != base
			and sim.query({"kind": &"neighbor_fleet", "id": 1}).devices.is_empty())
		if not _check("随行回已清中心 %d" % i, sim._enter_level(1).ok):
			return
		sim.advance_to(sim.state.tick + 5)
		_check("回到原处理场的是唯一真实随行机 %d" % i, sim.state.devices.keys() == [ID]
			and sim.state.devices[ID].pos == home and sim.state.wastes.is_empty()
			and sim.query({"kind": &"neighbor_fleet", "id": TARGET}).devices.is_empty())


# 只读查询恶化条件：旧投影与新位置同 ID，另有一台同坐标的真驻机。不得按坐标去重。
func _frozen_control(source: Simulation) -> void:
	var sim := Simulation.new()
	if not _check("独立重建冻结投影对照档", sim.restore(source.snapshot()).ok):
		return
	var alias := {"id": ID, "stationed": true, "x": 5.5, "y": 4.5, "capacity": 4, "cargo_used": 0}
	var a := alias.merged({"id": "dev_1"}, true)
	var b := alias.merged({"id": "dev_2"}, true)
	sim._regions[str(TARGET)].residents = [alias, a, a.duplicate(), b]
	var rows: Array = sim.query({"kind": &"neighbor_fleet", "id": TARGET}).devices
	_check("按身份排除活动机和重复旧行，不吞同位置其他驻机", rows.size() == 2
		and rows[0].get("id") == "dev_1" and rows[1].get("id") == "dev_2"
		and sim._regions[str(TARGET)].residents.size() == 4 and sim.state.devices.keys() == [ID])


# 仅对独立副本注入历史引用，不给真实交易或存档增加所有者。
func _transit_control(source: Simulation) -> void:
	var sim := Simulation.new()
	if not _check("独立重建在途对照档", sim.restore(source.snapshot()).ok):
		return
	var row := {"id": ID, "stationed": true, "x": 5.5, "y": 4.5, "capacity": 4, "cargo_used": 0}
	sim._regions["2"] = {"residents": [row]}
	_check("在途同 ID 优先于冻结残留", sim.query({"kind": &"neighbor_fleet", "id": 2}).devices.is_empty()
		and sim._sweeper_transit.contains(ID) and sim._regions["2"].residents.size() == 1)


func _one(rows: Array, live: Dictionary) -> bool:
	return rows.size() == 1 and rows[0].get("id") == live.id and rows[0].position == live.pos \
		and rows[0].capacity == live.capacity and rows[0].cargo_used == live.cargo_used
