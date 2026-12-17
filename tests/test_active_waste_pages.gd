extends "res://tests/test_seed_journey.gd"

## 04.1。候选顺序独立逐桶比对。设备用夹具；首件用正式 38157 空槽。
const LIMIT := 12
var _first := -1
var _centers := PackedVector2Array()


func _run() -> void:
	_order()
	_replace_id()
	_residency()
	_device(false)
	_device(true)
	_player()
	if is_instance_valid(game):
		game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


## 独立按旧栅格顺序枚举。这里只比候选，不在粗筛提前做圆形过滤。
func _expected(rows: Dictionary, point: Vector2, radius: float) -> Array:
	var result := []
	for y in range(floori((point.y - radius) / 4), floori((point.y + radius) / 4) + 1):
		for x in range(floori((point.x - radius) / 4), floori((point.x + radius) / 4) + 1):
			for id in rows:
				if floori(rows[id].x / 4) == x and floori(rows[id].y / 4) == y:
					result.append(id)
	return result


func _order() -> void:
	var rows := {"z": Vector2(8, 8), "e": Vector2(-8.01, -4), "b": Vector2(4, 8),
		"t": Vector2(-0.01, -0.01), "a": Vector2(8.2, 8), "d": Vector2(-8, 0),
		"k": Vector2(8, 4), "q": Vector2(4, 4), "m": Vector2(7.999, 7.999)}
	var idx := WasteIndex.new()
	for id in rows:
		idx.insert(id, rows[id])
	var same := true
	for pos in rows.values():
		for radius in [0.01, 1.1, 4.0, 7.0, 18.0]:
			same = same and idx.query(pos, radius) == _expected(rows, pos, radius)
	_check("负格向下取整、跨页按桶行列与原插入序不变", same and idx.size() == rows.size())
	_check("非正半径不返回候选", idx.query(Vector2.ZERO, 0).is_empty() and idx.query(Vector2.ZERO, -1).is_empty())
	var point := Vector2(8.5, 8.5)
	var captured := idx.query(point, 1.1)
	var old := _expected(rows, point, 1.1)
	for id in captured:
		idx.remove(id)
		rows.erase(id)
	_check("本轮遍历取走物品不会删改已发出的候选数组", old == captured and old.size() == 6
		and idx.query(point, 1.1).is_empty() and idx.size() == rows.size())
	captured.append("ghost")
	_check("上次查询结果可独立修改", idx.query(point, 20.0) == _expected(rows, point, 20.0))
	idx.insert("before", point)
	idx.insert("after", point)
	idx.remove("before")
	idx.insert("before", point)
	_check("合法移除再加入排到同桶尾部", idx.query(point, 0.25) == ["after", "before"])
	idx.clear()
	idx.insert("z", Vector2(-1, -1))
	_check("清空后同编号可在另页重新建索引", idx.size() == 1 and idx.query(Vector2(-1, -1), 0.5) == ["z"]
		and idx.query(point, 0.5).is_empty())
	var w := WorldState.new()
	w.add_waste("z", "crushed_can", Vector2(9, 8), 1)
	w.add_waste("a", "crushed_can", Vector2(7, 8), 1)
	w.add_waste("outside", "crushed_can", Vector2(9, 9), 1)
	var hits := w.query_wastes_near(Vector2(8, 8), 1.0)
	_check("同距按编号排，方形候选的角点不被吸附", hits.size() == 2 and hits[0].id == "a" and hits[1].id == "z")


## 无效输入防御，不属于原实现的合法输入对照。WorldState 同编号是覆盖一行。
func _replace_id() -> void:
	for hot in [false, true]:
		var w := WorldState.new()
		var old := Vector2(2, 2)
		var dest := Vector2(26, 26)
		var idx := w._waste_index
		w.add_waste("x", "scrap_metal", old, 1)
		w.add_waste("y", "glass_bottle", dest, 1)
		if hot:
			idx.query(old, 1.0)
			idx.query(dest, 1.0)
		w.add_waste("x", "crushed_can", dest, 1)
		var title := "热" if hot else "冷"
		_check(title + "页异常重号遵守覆盖，不留旧桶孤件，仍按新登记次序",
			idx.size() == 2 and w.get_waste("x").item_id == "crushed_can"
			and idx.query(dest, 0.5) == ["y", "x"] and idx.query(old, 0.5).is_empty()
			and idx.query(Vector2(14, 14), 15) == ["y", "x"])


## 访问 12 张别的非空页，既不调用淘汰函数，也不改物品和模拟步。
func _churn(w: WorldState, skip: Vector2i) -> bool:
	var visited := {}
	for row in w.wastes.values():
		var key := Vector2i((row.pos / 8.0).floor())
		if key == skip or visited.has(key):
			continue
		visited[key] = true
		w.query_wastes_near(Vector2(key * 8) + Vector2(2, 2), 0.5)
		if visited.size() == LIMIT:
			return true
	return false


func _residency() -> void:
	var w := WorldState.new()
	w.setup(ConfigLoader.load_level_config(0, SEED_A))
	var idx := w._waste_index
	var old = idx.get("_buckets")
	var pages = idx.get("_pages")
	print("BO FIRST cold=", idx.size(), " prebuilt=", old.size() if old is Dictionary else 0)
	if not _check("首区 36 件只登记冷目录，不预建全区 33 个细桶",
			old == null and pages is Dictionary and pages.is_empty() and idx.size() == 36):
		return
	var members: Dictionary = idx.get("_members")
	_check("只记录 21 个非空页；访问空页不生成热表", members.size() == 21
		and idx.query(Vector2(2, 2), 0.5).is_empty() and pages.is_empty())
	var a := Vector2i(1, 3)
	_check("首次探测只激活一页、一个编号", idx.query(w.robot.pos, 1.1) == ["w031"]
		and pages.size() == 1 and pages[a].size() == 5)
	var cold := w.region_save()
	_check("超过容量按需淘汰，查询不影响区域快照", _churn(w, a) and pages.size() == LIMIT
		and not pages.has(a) and w.region_save() == cold)
	var keep: Dictionary = pages.duplicate(true)
	var removed := w.take_one_waste("w031")
	_check("冷页移走最后一件不唤醒、不挤掉热页", removed and pages == keep and not members.has(a)
		and idx.query(w.robot.pos, 1.1).is_empty() and idx.size() == 35)
	w.setup(ConfigLoader.load_level_config(1, SEED_A))
	_check("换区索引不沿用旧位置", pages.is_empty() and members.size() == 25 and idx.size() == 52)
	var k := Vector2i(1, 4)
	var point := Vector2(12, 36)
	var old_list := idx.query(point, 3)
	_check("BL 页四个结束偏移加三个序号，细桶顺序独立于登记顺序",
		old_list == ["w028", "w041", "w024"] and pages[k].size() == 7
		and Array(members[k]) == ["w024", "w028", "w041"])
	var before := w.pollution.sparse_values()
	_check("热页实取一件，同页其余两件和污染变化保留", w.take_one_waste("w028")
		and not pages.has(k) and old_list.size() == 3 and idx.query(point, 3) == ["w041", "w024"]
		and w.pollution.sparse_values() != before)
	var snap := w.region_save()
	_check("已改页淘汰后二次装入，原生物、污染及库存不重置", _churn(w, k)
		and not pages.has(k) and idx.query(point, 3) == ["w041", "w024"]
		and pages.size() == LIMIT and pages[k].size() == 6 and w.region_save() == snap)
	var reference := {}
	for id in w.wastes:
		reference[id] = w.wastes[id].pos
	_check("超出缓存的大范围查询仍逐桶匹配，不多算或漏算", idx.query(Vector2(32, 32), 34)
		== _expected(reference, Vector2(32, 32), 34) and pages.size() == LIMIT)
	idx.clear()
	_check("清空同步释放冷目录、热表和反查", pages.is_empty() and members.is_empty() and idx.size() == 0)


## 固定接边附近的合成起点；驻留和切区仍通过正式命令与同一个模拟步。
func _drive_out(sim: Simulation) -> bool:
	for edge in sim.state.water.roads:
		if edge.target != 2:
			continue
		var direction := Vector2(edge.dir)
		sim.state.robot.pos = edge.center + direction * 0.45
		if not sim.submit({"type": &"set_move_input", "payload": {"direction": direction}}).ok:
			return false
		sim.advance_to(sim.state.tick + 1)
		sim.reset_move_input()
		return sim.state.level_id == 2
	return false


## 设备夹具与真实开局分开。
func _crew(away: bool) -> Simulation:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED_A))
	sim.state.add_device("dev_0", Vector2(7.5, 26.5), 4)
	if away:
		if not sim.submit({"type": "device", "payload": {"id": "dev_0", "action": "station"}}).ok \
				or not _drive_out(sim):
			return null
	return sim


func _device(away: bool) -> void:
	var sim := _crew(away)
	var ref := _crew(away)
	var title := "驻留区" if away else "当前区"
	if not _check(title + "有独立的初始区域", sim != null and ref != null and sim.snapshot() == ref.snapshot()):
		return
	var w: WorldState = sim._remote.running["1"] if away else sim.state
	var idx := w._waste_index
	var warm := _churn(w, Vector2i(-1, -1))
	var events := sim.advance_to(1200)
	var expected := ref.advance_to(1200)
	var taken := {}
	var once := true
	for event in events:
		if event.type == &"device_collected":
			var id: String = event.payload.waste_id
			once = once and not taken.has(id) and not w.has_waste(id) and event.payload.level_id == 1
			taken[id] = true
	_check(title + "冷热不同仍获相同真实机队回执、库存与污染", warm and once
		and not taken.is_empty() and events == expected and sim.snapshot() == ref.snapshot())
	if away:
		_check("换回驻留区从最新权威行建新索引", sim.load_level(ConfigLoader.load_level_config(0, SEED_A)).ok
			and sim.state._waste_index != idx and sim.state.wastes == w.wastes
			and sim.state.pollution.sparse_values() == w.pollution.sparse_values()
			and not sim._remote.running.has("1"))


func _step(direction: Vector2) -> void:
	super(direction)
	if _first < 0:
		_centers.append(game.sim.state.robot.pos)
		if not game.sim.state.cargo.is_empty():
			_first = game.sim.state.tick


func _player() -> void:
	_boot()
	var menu = game._slots
	_tap(menu.seed_rect(1))
	for digit in str(SEED_A):
		_tap(menu.digit_rect(int(digit)))
	_tap(menu.seed_confirm_rect())
	var sim := game.sim
	var w := sim.state
	if not _check("正式选种进入 38157 空槽", SaveManager.is_test_directory() and w.world_seed == SEED_A
			and w.tick == 0 and w.cargo.is_empty() and w.wastes.size() == 36 and _pick_nearest()):
		return
	print("BO PICK tick=", _first, " steps=", _centers.size(), " trajectory=", _centers.to_byte_array().hex_encode().sha256_text(),
		" item=", w.cargo, " final=", JSON.stringify(sim.snapshot(), "", true, true).sha256_text())
	if not _check("与父版同为第 59 步首次真实吸附，拾取后保存", _first == 59 and _centers.size() == 59
			and not w.has_waste("w031") and w.cargo == {"broken_chair": 1} and SaveManager.save(sim)):
		return
	var digest := FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE))
	var a := SaveManager.prepare_continue(1)
	var b := SaveManager.prepare_continue(1)
	if not _check("同槽同刻两个候选独立索引", a.ok and b.ok
			and a.simulation.state._waste_index != b.simulation.state._waste_index
			and a.simulation.state._waste_index != w._waste_index):
		return
	var baseline: Dictionary = b.simulation.snapshot()
	var untouched = b.simulation.state._waste_index.get("_pages")
	var held = untouched.duplicate(true) if untouched != null else null
	var ok := _churn(a.simulation.state, Vector2i(-1, -1))
	var resumed := SaveManager.activate_continue(a.source, a.simulation)
	_check("候选只读查页不污染另一个世界，不阻止合法接管，不重写存档", ok and resumed.ok
		and untouched == held and b.simulation.snapshot() == baseline and resumed.simulation.snapshot() == baseline
		and not resumed.simulation.state.has_waste("w031") and resumed.simulation.state.cargo == w.cargo
		and FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) == digest)
