extends SceneTree
func _init() -> void:
	for idx in [4, 5, 6, 7, 8]:
		var cfg := ConfigLoader.load_level_config(idx)
		var rows: Array = cfg["terrain_rows"]
		var counts: Dictionary = {}
		for line in rows:
			var s := str(line)
			for i in range(s.length()):
				var ch: String = s[i]
				counts[ch] = int(counts.get(ch, 0)) + 1
		var total: int = 0
		for k in counts.keys():
			total += int(counts[k])
		var parts: Array = []
		for k in counts.keys():
			parts.append("%s:%.0f%%" % [str(k), 100.0 * float(counts[k]) / float(total)])
		parts.sort()
		print("区域 %d %-8s %s" % [idx + 1, str(cfg.get("level_name","")), " ".join(parts)])
	quit(0)
