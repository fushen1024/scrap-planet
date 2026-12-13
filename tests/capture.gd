extends SceneTree

## 用引擎自身渲染截取一张游戏画面，避免外部截屏的窗口坐标问题。
## 运行：godot --path <项目> --script res://tests/capture.gd -- --frames=40

var _game: Node
var _frames := 0
var _target := 40
var _out_path := "user://shot.png"


func _init() -> void:
	SaveManager.use_test_directory()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--frames="):
			_target = int(arg.split("=")[1])
		elif arg.begins_with("--out="):
			_out_path = arg.split("=")[1]

	var packed: Resource = load("res://scenes/game/game.tscn")
	if packed == null:
		print("场景加载失败")
		quit(1)
		return
	_game = packed.instantiate()
	root.add_child(_game)
	print("已启动，等待 %d 帧后截图" % _target)


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames < _target:
		return false

	var tex: ViewportTexture = root.get_texture()
	if tex == null:
		print("拿不到视口纹理")
		quit(1)
		return true

	var sim = _game.get("sim")
	if sim != null:
		print("抓图时状态: 垃圾 %d 件, 恢复度 %.0f%%, 货舱 %d/%d" %
			[sim.state.wastes.size(),
			 sim.state.pollution.restoration() * 100.0,
			 sim.state.used_capacity(), sim.state.cargo_capacity])
	var img: Image = tex.get_image()
	if img == null:
		print("视口图像为空")
		quit(1)
		return true

	var err := img.save_png(_out_path)
	if err != OK:
		print("保存失败: %d" % err)
		quit(1)
		return true

	print("已保存: ", ProjectSettings.globalize_path(_out_path), "  ", img.get_width(), "x", img.get_height())
	quit(0)
	return true
