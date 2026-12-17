extends "res://tests/test_biomass_journey.gd"

## 07.1 / 10.1：同进程前台恢复。复用 P 无注资海陆、治理、工单、切区与双路开关。
## 不等真实墙钟。只对隔离目录指定时钟，向同一 GameRoot 投递 Godot 正式生命周期通知。
const T0 := 1700000000
var _root_id := 0
var _prior: Simulation
var _anchor := {}
var _epoch := 0
var _revision := ""
var _checkpoint := T0


func _photo(label: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await _draw_frame()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://dist/live-resume-journey-" + label + ".png")


func _disk() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE)))


func _untouched() -> bool:
	return game.get_instance_id() == _root_id and game.sim == _prior and game.sim.snapshot() == _anchor \
			and SaveManager.active_slot == 2 and SaveManager.current_generation() == _epoch \
			and SaveManager._revision(2) == _revision and _disk().last_wall_time == _checkpoint \
			and game.sim._move_input == Vector2.ZERO and not game._joystick._active \
			and _disk().tick == _anchor.tick \
			and FileAccess.get_sha256(source_slot) == source_digest


func _drag_east() -> void:
	var stick := game._joystick
	var drag := InputEventScreenDrag.new()
	drag.index = 3
	drag.position = stick.get_transform() * (stick.idle_center() + Vector2(18, 0))
	game._input(drag)


func _phase(key: String) -> bool:
	return game._slots.visible and game._slots._busy and game._slots.offline.phase == key \
			and game._slots.offline.slot == 2


func _use_fuel() -> bool:
	_root_id = game.get_instance_id()
	_prior = game.sim
	_epoch = SaveManager.current_generation()
	_anchor = game.sim.snapshot()
	if not _check("同 P 实测冷启动前一刻：真工单负载 24，制造余 80，海藻余 299，下炉有机",
			_anchor.tick > 0 and _anchor.level_id == 1 and _anchor.visited == [1, 2] and _anchor.schema_version == WorldState.SCHEMA_VERSION
			and _anchor.schema_version >= 28 and _power().installed.enabled
			and not _power().starter_enabled and _paid(KELP, 299, "organic", 34, 0) and _runway() == 80
			and SaveManager.active_slot == 2 and SaveManager.is_test_directory()):
		return false
	_finger(true)
	_drag_east()
	if not _check("真实手指按住摇杆未松手，尚未推进下一步", game._joystick._active
			and game.sim._move_input.is_equal_approx(Vector2.RIGHT) and game.sim.state.tick == _anchor.tick):
		return false
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	_revision = SaveManager._revision(2)
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	game._process(10.0)
	if not _check("焦点退出后重复暂停只留一个来源，清残余输入，未扣燃料",
			_untouched() and not _revision.is_empty() and _disk().tick == _anchor.tick and _disk().schema_version == _anchor.schema_version):
		return false
	if not SaveManager.set_test_time(T0 + 10):
		return false
	game.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	game.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	_drag_east()
	game._process(10.0)
	if not _check("先恢复、无焦点：即使帧间隔十秒，不能推进或领取", _untouched() and not game._slots.visible):
		return false
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	_touch(game._hud.workshop_rect().get_center())
	if not _check("回焦通知与首个恢复帧之间，旧世界不能接收工坊触控", not game._workshop.visible and _untouched()):
		return false
	game._process(10.0)
	await _draw_frame()
	if not _check("焦点返回后同一场景打开本槽 300 步候选，原局与磁盘均未动",
			_phase("running") and game._slots.offline.total_ticks == 300 and _untouched()
			and game._slots.offline.report.is_empty()):
		print("RESUME WAIT ", game._slots.visible, " ", game._slots.offline.phase, " ", game.sim.state.tick)
		return false
	return await _review_resume()


func _first_slice(total: int) -> bool:
	var original = game._slots._job
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	game.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	game._process(10.0)
	var offline = game._slots.offline
	print("RESUME FIRST ", offline.completed_ticks, "/", offline.total_ticks, " source=", game.sim.state.tick)
	return _phase("running") and _untouched() and not game._workshop.visible \
			and game._slots._job == original and offline.total_ticks == total and offline.report.is_empty() \
			and offline.completed_ticks > 0 and offline.completed_ticks <= 32


func _cas(seconds: int) -> bool:
	for i in 200:
		if not _phase("running"):
			break
		if not _untouched() or not game._slots.offline.report.is_empty():
			return false
		game._process(1.0 / 60)
	await _draw_frame()
	var on_disk := _disk()
	return _phase("done") and game.get_instance_id() == _root_id and game.sim != _prior \
			and game.sim.state != _prior.state and _prior.snapshot() == _anchor \
			and SaveManager.active_slot == 2 and SaveManager.current_generation() == _epoch + 1 \
			and not SaveManager.recovered and SaveManager._revision(2) != _revision \
			and on_disk.tick == game.sim.state.tick and on_disk.tick == _anchor.tick + 30 * seconds \
			and on_disk.schema_version == _anchor.schema_version and on_disk.last_wall_time == _checkpoint + seconds \
			and FileAccess.get_sha256(source_slot) == source_digest and game.sim._move_input == Vector2.ZERO \
			and not game._joystick._active


func _parity(sim: Simulation) -> bool:
	var expected := sim.snapshot()
	var current := game.sim.snapshot()
	for key in ["power", "production", "industry", "materials", "tick", "ecology", "journal"]:
		if current[key] != expected[key]:
			print("RESUME DIFF ", key, " ", expected[key], " ", current[key])
			return false
	var cold := Simulation.new()
	return cold.restore(_disk()).ok and cold.snapshot() == current and current.robot == _anchor.robot \
			and current.cargo == _anchor.cargo and current.visited == _anchor.visited and current.waypoints == _anchor.waypoints


func _review_resume() -> bool:
	var twin := Simulation.new()
	if not twin.restore(_anchor).ok:
		return false
	twin.advance_to(_anchor.tick + 1)
	var supply := twin.query({"kind": "power"})
	if not _check("同份来源按正常步推进：需求 24，付费海藻供 48，仍未开新炉",
			supply.demand == 24 and supply.supply == 48 and supply.installed.fuel_left == 298
			and twin.state.material_count("organic") == 34):
		return false
	twin.advance_to(_anchor.tick + 300)
	if not _check("重复回焦与恢复不重置任务；首片只在独立候选推进，不把十秒再作前台帧",
			_first_slice(300)):
		return false
	await _photo("progress")
	if not _check("同一 GameRoot 中只在核验水位、正式写盘后切换至同槽已结算会话", await _cas(10)):
		print("RESUME CAS ", game._slots.offline.phase, " ", game.sim.state.tick, " generation ",
				_epoch, " → ", SaveManager.current_generation())
		return false
	var report: Dictionary = game._slots.offline.report
	print("RESUME AUTO ", game.sim.state.tick, " ", report)
	if not _check("对照 P 同一时长：产出一普通两稀有轴承，金塑各扣 6/3、有机实扣一份",
			report.credited_seconds == 10 and report.produced == 3 and report.coin_delta == 0
			and report.fuel_used == {"organic": 1} and report.material_delta == {"metal": -6, "plastic": -3, "organic": -1}
			and report.product_delta == {"bearing/0": 1, "bearing/2": 2}
			and _runway() == 50 and _paid("organic", 299, "organic", 33, 0)):
		return false
	if not _check("在线同刻和新盘重读相符；货舱、位置、区域等未被旧拖动改写", _parity(twin)):
		return false
	await _photo("result")
	var content := game.sim.snapshot()
	var digest := SaveManager._revision(2)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	game.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	_drag_east()
	game._process(10.0)
	if not _check("已入账报告期间冻结游戏；重复恢复、旧指拖动和过期实例覆写均无效",
			_phase("done") and not SaveManager.save(_prior) and SaveManager._revision(2) == digest
			and game.sim.snapshot() == content and game.sim._move_input == Vector2.ZERO):
		return false
	_tap(game._slots.offline_next_rect())
	await _draw_frame()
	await _photo("stock")
	_tap(game._slots.offline_next_rect())
	await _draw_frame()
	if not _check("点火明细仅有有机，查看不重复扣款", game._slots.offline.page == 2
			and game._slots.offline.report.fuel_used == {"organic": 1} and content == game.sim.snapshot()):
		return false
	await _photo("fuel")
	_tap(game._slots.offline_accept_rect())
	await _draw_frame()
	_drag_east()
	game._process(10.0)
	if not _check("关闭报告回到原场景，旧触点不能复活、剩余大帧不补算", not game._slots.visible and game.sim.snapshot() == content
			and not game._joystick._active and game.sim._move_input == Vector2.ZERO):
		return false
	return await _retry_resume()


func _retry_resume() -> bool:
	_prior = game.sim
	_epoch = SaveManager.current_generation()
	_anchor = game.sim.snapshot()
	_checkpoint = T0 + 10
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_revision = SaveManager._revision(2)
	if not SaveManager.set_test_time(T0 + 13):
		return false
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	game._process(3.0)
	if not _check("相反顺序，先回焦未解除系统暂停：无计算无隐式落盘", _untouched() and not game._slots.visible):
		return false
	game.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	game._process(3.0)
	await _draw_frame()
	if not _check("第二次只计算新增三秒，开始时原局没有进度变化",
			_phase("running") and _first_slice(90)):
		return false
	await _photo("partial")
	_tap(game._slots.offline_cancel_rect())
	_tap(game._slots.slot_rect(2))
	if not _check("已做首片时取消：无收入无落盘，回安全选档且同帧不能点穿重试",
			game._slots.visible and not game._slots._in_game and not game._slots._busy
			and game._slots.offline.report.is_empty() and _untouched()):
		return false
	await _draw_frame()
	await _photo("cancel")
	game._process(3.0)
	if not _check("留在选档不会续跑旧实例或偷偷开始下一轮", _untouched() and not game._slots._busy):
		return false
	_tap(game._slots.slot_rect(2))
	await _draw_frame()
	if not _check("用户明确点二号档重试，从同一来源重新算九十步",
			_phase("running") and _first_slice(90) and await _cas(3)):
		return false
	var twin := Simulation.new()
	if not twin.restore(_anchor).ok:
		return false
	twin.advance_to(_anchor.tick + 90)
	var report: Dictionary = game._slots.offline.report
	print("RESUME RETRY ", game.sim.state.tick, " ", report)
	if not _check("取消未发的三秒只结一次：再产一轴承、余炉 209，无额外点火或燃料支出",
			report.credited_seconds == 3 and report.produced == 1 and report.coin_delta == 0
			and not report.has("fuel_used") and report.material_delta == {"metal": -2, "plastic": -1}
			and _runway() == 50 and _paid("organic", 209, "organic", 33, 0) and _parity(twin)):
		return false
	await _photo("retry")
	_tap(game._slots.offline_accept_rect())
	await _draw_frame()
	var current := game.sim.snapshot()
	var old := game.sim
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	game._process(30.0)
	if not _check("同秒再切回保持原实例，无报告且丢弃恢复首帧大间隔",
			not game._slots.visible and game.sim == old and current == game.sim.snapshot()):
		return false
	game._process(1.0 / 30)
	if not _check("恢复后的普通帧只推进一步，机器人不移动，已付炉时和在制各减一",
			game.sim.state.tick == current.tick + 1 and game.sim.snapshot().robot == current.robot
			and _runway() == 49 and _paid("organic", 208, "organic", 33, 0)):
		return false
	if not _check("最后同秒重启读取相同进度，默认档文件未动", _reopen() and game.sim.state.tick == current.tick + 1
			and FileAccess.get_sha256(source_slot) == source_digest and await _controls()):
		return false
	await _photo("reopened")
	return true