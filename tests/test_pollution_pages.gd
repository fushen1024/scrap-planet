extends "res://tests/test_seed_journey.gd"

## 04.1 可写污染页。只读统计，不用副本字节数冒充进程内存。
class Watch extends PollutionField:
	var full_reads := 0

	func copy_values() -> PackedFloat32Array:
		full_reads += 1
		return super.copy_values()


func _count(field: PollutionField) -> int:
	var pages = field.get("_changes")
	if not pages is Array or pages.size() != 64 or not field.get("_values").is_empty():
		return -1
	var count := 0
	for page in pages:
		if page is PackedFloat32Array and page.size() == 64:
			count += 1
	return count


func _digest(field: PollutionField) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for data in [field.copy_baseline(), field.copy_values(), field.sparse_values(), field._dirty_total,
			field.restoration(), field.average(), field.version, field._page_versions]:
		ctx.update(var_to_bytes(data))
	return ctx.finish().hex_encode()


func _synthetic() -> void:
	var field := Watch.new()
	field.setup(64, 64)
	field.stamp(Vector2(7, 7), 0.55, 2.0)
	field.mark_baseline()
	_check("正式标定只有基线，没有第二份常驻现值", _count(field) == 0)
	var start := field.version
	var origin := field.get_instance_id()
	var old := field.sparse_values()
	field.reduce(Vector2(42, 42), 0.55, 3.0)
	var change := field.page_updates(origin, start)
	_check("空白区无效印迹仍前进版本但不脏页", field.version == start + 1 and not change.full
		and change.dirty.is_empty() and field.sparse_values() == old)
	_check("无效印迹不分配差异页", _count(field) == 0)
	field.reduce(Vector2(7, 7), 0.1, 3.0)
	_check("跨页角只首写四个真实变化页", _count(field) == 4)
	var v := field.version
	var dirty := field.page_updates(origin, start)
	_check("主视图和预览可独立补读", dirty.dirty.size() == 4 and dirty == field.page_updates(origin, start)
		and field.page_updates(origin, v).is_empty())
	var saved := field.sparse_values()
	var order := -1
	var valid := true
	for key in saved:
		valid = valid and int(key) > order
		order = int(key)
	_check("绝对值按线性数字序保存而不是按页序", valid and not saved.is_empty() and saved != old)
	var a := field.restoration()
	for i in 64:
		var page := field.copy_page(Vector2i(i % 8, i >> 3))
		page.samples.fill(0.95)
		page.baseline.fill(0.75)
	_check("采样、生态恢复、平均和稀疏出档不整图取现值", a > 0 and a == field.restoration()
		and field.average() > 0 and field.sparse_values() == saved and field.full_reads == 0)
	_check("遍历读页不激活未改页", _count(field) == 4)
	var before := _digest(field)
	var bad := true
	for row in [{"1": 0.5, "03": 0.1}, {"1": 0.5, "4096": 1}, {"1": 0.5, "4": 0.0}, {"4": NAN},
			{"-1": 1}, {"0": INF}, {"4095": 1.1}, {3: 0.5}, {"0": "1"}]:
		bad = bad and not field.restore_sparse(row) and before == _digest(field)
	_check("无效尾键、非有限值和显式零原子拒绝", bad)
	_check("空稀疏档代表现值归零而非还原基线", field.restore_sparse({}) and field.restoration() == 1.0
		and field.value_at(7, 7) == 0.0 and field.baseline_at(7, 7) > 0 and field.page_updates(origin, v).full)
	_check("归零不驻留空白值页", _count(field) == 0)
	_check("只写一项的绝对档其余格全零", field.restore_sparse({"4095": 1}) and field.value_at(7, 7) == 0.0
		and field.value_at(63, 63) == 1.0 and field.sparse_values() == {"4095": 1.0})
	_check("单格落到第 63 页且不激活已归零的基线", _count(field) == 1)
	_check("恢复原始绝对值后释放已归还基线的页", field.restore_sparse(old) and _count(field) == 0)
	field.stamp(Vector2(8, 8), 0.00000000000001, 0.5)
	_check("写后 Float32 未变不生成假差异", field.sparse_values() == old and _count(field) == 0)
	field.stamp(Vector2(29, 25), 1, 0.5)
	field.reduce(Vector2(29, 25), 1, 0.5)
	_check("普通印迹回到基线也不留页", field.sparse_values() == old and _count(field) == 0)
	_check("还原边角写入的绝对值按旧顺序逐位相同", field.restore_sparse(saved)
		and field.restoration() == a and var_to_bytes(field.sparse_values()) == var_to_bytes(saved))
	var values := field.copy_values()
	var full := []
	full.resize(4096)
	full.fill(1.0)
	_check("单换基线保持原来的绝对现值", field.set_baseline_from_array(full) and field.copy_values() == values)
	field.mark_baseline()
	_check("重标基线就地转冷，未残留失效页", field.copy_baseline() == values and _count(field) == 0)
	field.from_array(full)
	_check("密集情况保留全部差异而非淘汰", _count(field) == 64 and field.average() == 1.0)
	field.setup(11, 9)
	field.stamp(Vector2(10, 8), 0.75, 0.5)
	field.mark_baseline()
	var tail := field.copy_page(Vector2i.ONE)
	_check("非整页地图重置不继承旧授权值", field.copy_values().size() == 99 and tail.samples[13] == 0.75
		and tail.baseline[2] == 0.75 and tail.baseline[3] == 0 and field.page_updates(origin, v).full)


## 与原版直接逐格累加，不改变舍入顺序。错用各行小计或跳过失效行会使结果漂移。
func _linear(field: PollutionField) -> bool:
	var left := 0.0
	var total := 0.0
	var baseline := field.copy_baseline()
	var current := field.copy_values()
	for i in baseline.size():
		if baseline[i] > 0.02:
			left += current[i]
			total += baseline[i]
	var expected := clampf(1.0 - left / total, 0.0, 1.0) if total > 0.0 else 0.0
	return field._dirty_total == total and field.restoration() == expected


func _prefix_replay() -> void:
	var f := PollutionField.new()
	var base := []
	var values := []
	for i in 4096:
		base.append(0.91 if i % 13 else 0.01)
		values.append(0.55 if i % 19 == 0 else 0.000000012 + i * 0.00000000001)
	f.setup(64, 64)
	f.from_array(base)
	f.mark_baseline()
	f.from_array(values)
	var same := _linear(f)
	for y in [61, 7, 23, 0, 63, 35, 10, 17]:
		f.reduce(Vector2(22, y), 0.1, 2.0)
		f.stamp(Vector2(5, 63 - y), 0.1, 2.0)
		same = same and _linear(f)
	_check("跨行逆序和连续两次修改保持逐格累加结果", same)
	var saved := f.sparse_values()
	_check("读完末行后替换基线与现值均从头重算", f.set_baseline_from_array(values)
		and _linear(f) and f.from_array(base) and _linear(f) and f.restore_sparse(saved) and _linear(f))
	f.mark_baseline()
	_check("重新标定和全零导入不会沿用历史前缀", _linear(f) and f.restore_sparse({}) and _linear(f))
	f.stamp(Vector2(7, 7), 0.75, 0.5)
	_check("全零页重新写入不带回旧基线", f.sparse_values() == {"455": 0.75} and _linear(f) and _count(f) == 1)
	f.setup(64, 64)
	f.from_array(values)
	f.set_baseline_from_array(base)
	_check("直接导入基线也按页接管现值", _count(f) == 64 and _linear(f))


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


func _resident() -> void:
	# 驻留机夹具：只用来检验远区真写回，不称为从零建机。
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED_A))
	sim.state.add_device("dev_0", Vector2(7.5, 26.5), 4)
	if not _check("驻留送回首区独立模拟", sim.submit({"type": "device", "payload": {"id": "dev_0",
			"action": "station"}}).ok and _drive_out(sim)
			and sim._remote.running.has("1")):
		return
	var away: WorldState = sim._remote.running["1"]
	var local := _digest(sim.state.pollution)
	var n := 0
	for event in sim.advance_to(1200):
		if event.type == &"device_collected" and event.payload.level_id == 1:
			n += 1
	var record := away.region_save()
	var digest := away.pollution.copy_values()
	print("BP resident collected=", n, " values=", hash(digest), " pages=", _count(away.pollution))
	_check("驻留实采不串入活动区污染", n > 0 and _digest(sim.state.pollution) == local
		and sim.snapshot().regions["1"].pollution == record.pollution)
	_check("驻留只激活真变化页", _count(away.pollution) > 0 and _count(away.pollution) <= 4 * n)
	_check("回访从最新绝对值恢复、释放驻留世界",
		sim.load_level(ConfigLoader.load_level_config(0, SEED_A)).ok and not sim._remote.running.has("1")
		and sim.state.pollution != away.pollution and sim.state.pollution.copy_values() == digest
		and var_to_bytes(sim.state.pollution.sparse_values()) == var_to_bytes(record.pollution))


func _player() -> void:
	_boot()
	var menu = game._slots
	_tap(menu.seed_rect(1))
	for digit in str(SEED_A):
		_tap(menu.digit_rect(int(digit)))
	_tap(menu.seed_confirm_rect())
	var sim := game.sim
	var w := sim.state
	if not _check("空槽正式开局", SaveManager.is_test_directory() and w.world_seed == SEED_A
			and w.tick == 0 and w.wastes.size() == 36 and w.cargo.is_empty()):
		return
	_check("开局地表已绑定但没有可写页", _count(w.pollution) == 0)
	if not _check("用正式移动输入首拾破椅子", _pick_nearest() and not w.has_waste("w031")
			and w.cargo == {"broken_chair": 1}):
		return
	var count := _count(w.pollution)
	print("BP player tick=", w.tick, " pages=", count, " digest=", _digest(w.pollution))
	_check("真实首拾只改一至四页", count >= 1 and count <= 4)
	var values := w.pollution.copy_values()
	if not _check("私有槽保存真实采集", SaveManager.save(sim)):
		return
	var a := SaveManager.prepare_continue(1)
	var b := SaveManager.prepare_continue(1)
	if not _check("同槽复开不复用同一份权威", a.ok and b.ok and a.simulation.state.pollution != b.simulation.state.pollution
			and a.simulation.state.pollution.copy_values() == values and b.simulation.state.pollution.copy_values() == values):
		return
	var first: PollutionField = a.simulation.state.pollution
	var second: PollutionField = b.simulation.state.pollution
	first.restore_sparse({})
	_check("一个候选清空值不改另一个或当前区", second.copy_values() == values and w.pollution.copy_values() == values)
	_check("旧档读回不膨胀为全区可写表", count > 0 and _count(second) == count and _count(first) == 0)


func _run() -> void:
	_synthetic()
	_prefix_replay()
	_resident()
	_player()
	if is_instance_valid(game):
		game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
