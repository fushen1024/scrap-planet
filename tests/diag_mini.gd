extends SceneTree

## 检查小地图采样：每一块里各有多少格，占多少比例
func _init() -> void:
	for idx in [0, 9, 13]:
		var cfg := ConfigLoader.load_level_config(idx)
		var rows: Array = cfg.get("terrain_rows", [])
		if rows.is_empty():
			continue
		var src_h: int = rows.size()
		var src_w: int = str(rows[0]).length()
		print("区域 %d %s  %dx%d" % [idx + 1, str(cfg.get("level_name","")), src_w, src_h])
		var mixed := 0
		var checked := 0
		for gy in range(4):
			for gx in range(4):
				var x0 := gx * src_w / 16
				var x1 := (gx + 1) * src_w / 16
				var y0 := gy * src_h / 16
				var y1 := (gy + 1) * src_h / 16
				var counts: Dictionary = {}
				for y in range(y0, y1):
					var line := str(rows[y])
					for x in range(x0, x1):
						if x < line.length():
							counts[line[x]] = int(counts.get(line[x], 0)) + 1
				if counts.size() >= 2:
					mixed += 1
				checked += 1
		print("   16x16 采样中，含两种以上地形的块: %d/%d（%.0f%%）" % [mixed, checked, 100.0 * float(mixed) / float(checked)])
	quit(0)
