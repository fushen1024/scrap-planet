extends SceneTree

## 抓一张指定区域的画面，用来目视检查生成器产出的地图
## 用法：godot --path <项目> --script res://tests/shot_region.gd -- --level=3

var _game: Node
var _frames := 0
var _level := 3
var _zoom := 1.0
var _out_path := "user://region.png"


func _init() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--level="):
			_level = int(arg.split("=")[1])
		elif arg.begins_with("--out="):
			_out_path = arg.split("=")[1]

	# 直接搭一个只加载指定区域的最小场景
	var cfg := ConfigLoader.load_level_config(_level)
	var sim := Simulation.new()
	sim.setup(cfg)

	var root_node := Node2D.new()
	root.add_child(root_node)

	var view := WorldView.new()
	root_node.add_child(view)
	view.setup(sim, cfg)

	var cam := Camera2D.new()
	root_node.add_child(cam)
	cam.make_current()
	cam.position = sim.state.robot["pos"] * 16.0
	cam.zoom = Vector2(_zoom, _zoom)

	print("区域 %d: 垃圾 %d 件, 尺寸 %dx%d, 保底=%s" % [
		_level + 1, sim.state.wastes.size(),
		cfg.get("map_width", 0), cfg.get("map_height", 0),
		str(cfg.get("generator_fallback", false))])


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames < 8:
		return false
	var tex: ViewportTexture = root.get_texture()
	if tex != null:
		var img: Image = tex.get_image()
		if img != null:
			img.save_png(_out_path)
			print("已保存: ", ProjectSettings.globalize_path(_out_path))
	quit(0)
	return true
