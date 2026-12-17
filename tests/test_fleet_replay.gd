extends SceneTree

## 每个区域验证 8 个 JSON 读档点。除浮点计时尾差外，对比下一段事件和整份快照。

func _init() -> void:
	SaveManager.use_test_directory()
	var checked := 0
	for i in 20:
		var sim := Simulation.new()
		sim.setup(ConfigLoader.load_level_config(i))
		# Synthetic v41 rights, not visits. Restore authorization through the real codec;
		# the scheduled transition is a fast travel, not a claimed player drive.
		var legacy := sim.snapshot()
		legacy.schema_version = 41
		legacy.unlocked_level = 20
		legacy.erase("visited")
		legacy.erase("waypoints")
		legacy.water.erase("diving")
		var migrated := sim.restore(legacy)
		if not migrated.ok or sim.query({"kind": &"visited"}) != {i + 1: true} \
				or sim.query({"kind": &"waypoints"}).size() != 20:
			print("[FAIL] 历史资格 ", i + 1, " ", migrated.code)
			quit(1)
			return
		var pos: Vector2 = sim.state.facilities.values()[0].pos
		sim.state.robot.pos = pos
		for d in 17:
			sim.state.add_device("dev_%d" % d, pos, 4)
			sim.state.devices["dev_%d" % d].stationed = d % 2 == 0
		for j in 8:
			sim.advance_to(sim.state.tick + 87)
			if j == 3:
				var target := (i + 1) % 20 + 1
				var travel := sim.submit({"type": &"fast_travel", "payload": {"id": target}})
				if not travel.ok or sim.state.level_id != target or not sim.query({"kind": &"visited"}).has(target):
					print("[FAIL] 历史快移 ", i + 1, " -> ", target, " ", travel.code)
					quit(1)
					return
			var original := sim.snapshot()
			var loaded := Simulation.new()
			var ok: bool = loaded.restore(JSON.parse_string(JSON.stringify(original, "", true, true))).ok
			if not ok:
				print("[FAIL] 读档 ", i + 1, " ", j)
				quit(1)
				return
			var expected := sim.advance_to(sim.state.tick + 35)
			var got := loaded.advance_to(loaded.state.tick + 35)
			var a := sim.snapshot()
			var b := loaded.snapshot()
			if absf(a.buff_timer - b.buff_timer) < 1e-7:
				b.buff_timer = a.buff_timer
			if not (expected == got and a == b):
				print("[FAIL] 重放 ", i + 1, " ", j, " events ", expected.size(), "/", got.size(),
						" state SHA ", JSON.stringify(a, "", true, true).sha256_text(), "/", JSON.stringify(b, "", true, true).sha256_text())
				for key in a:
					if a[key] != b.get(key):
						print("  differing snapshot key: ", key)
				quit(1)
				return
			checked += 1
			print("  [PASS] %02d 区重放 %d" % [i + 1, j + 1])
	print("通过 %d 项，失败 0 项" % checked)
	quit()
