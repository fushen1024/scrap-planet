extends SceneTree

## 每个区域验证 8 个 JSON 读档点。除浮点计时尾差外，对比下一段事件和整份快照。

func _init() -> void:
	SaveManager.use_test_directory()
	var checked := 0
	for i in 20:
		var sim := Simulation.new()
		sim.setup(ConfigLoader.load_level_config(i))
		sim.unlocked_level = 20
		var pos: Vector2 = sim.state.facilities.values()[0].pos
		sim.state.robot.pos = pos
		for d in 17:
			sim.state.add_device("dev_%d" % d, pos, 4)
			sim.state.devices["dev_%d" % d].stationed = d % 2 == 0
		for j in 8:
			sim.advance_to(sim.state.tick + 87)
			if j == 3:
				if not sim.load_level(ConfigLoader.load_level_config((i + 1) % 20)).ok:
					print("[FAIL] 换区 ", i + 1)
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
				print("[FAIL] 重放 ", i + 1, " ", j)
				quit(1)
				return
			checked += 1
			print("  [PASS] %02d 区重放 %d" % [i + 1, j + 1])
	print("通过 %d 项，失败 0 项" % checked)
	quit()
