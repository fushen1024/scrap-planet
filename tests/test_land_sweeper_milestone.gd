extends "res://tests/test_skimmer_journey.gd"

## 10.2：水面机与陆地机各用原有制造入口。「清扫搭档」只记第一台陆地机。
## 沿用 38157 空档实玩、正常方向输入和触屏，既不注资也不写入历史。
const Milestones := preload("res://data/milestone_rules.gd")
const BADGE := "device_crafted"


func _badge() -> Dictionary:
	return game.sim.query({"kind": "journal"}).entries.get(BADGE, {})


func _read_badge(expected: Dictionary) -> bool:
	var hud := game._hud
	_touch(Vector2(hud.size.x - 26, 62))
	await _draw_frame()
	if not hud.is_region_open():
		return false
	await AtlasDriver.action(hud, &"planet")
	await _draw_frame()
	await _panel(261, 13)
	await _panel(190, 16)
	await _panel(155, 167)
	var book = game._workshop.guide
	var shown: bool = book.active and book.page == "achievements" and book.sheet == 1 \
		and game._workshop.data.journal.entries.get(BADGE, {}) == expected
	await _panel(257, 167)
	return shown and not game._workshop.visible and not game._joystick._active


func _place_sweeper(center: Vector2) -> bool:
	var hud := game._hud
	_touch(hud.craft_rect().get_center())
	await _draw_frame()
	if not game._placing:
		return false
	for direction in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		var site: Vector2 = center.floor() + Vector2(0.5, 0.5) + direction * 2
		if game.sim.can_place_device(site):
			var pixel := game.get_canvas_transform() * (site * WorldView.TILE)
			_touch(hud.get_transform().affine_inverse() * pixel)
			await _draw_frame()
			return not game._placing
	return false


func _renewable_story() -> void:
	if not SaveManager.is_test_directory() or not await _start_boat():
		return
	# 手册与回顾共用这一条说明；回顾的文字栏较窄，为 163 像素。
	var detail: String = Milestones.RULES[BADGE].description
	var width: float = game._workshop.FONT.get_string_size(detail, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x
	print("LAND BADGE ", detail, " width=", width)
	_check("手册与回顾明确写陆地清扫机及处理场，说明不截断",
		detail.contains("陆地清扫机") and detail.contains("处理场") and width <= 163)
	var w := game.sim.state
	if not _check("首台水面机已落盘，未下水捡货，也不记陆地搭档",
			_boat().installed and w.devices.is_empty() and w.water.taken.is_empty() and _badge().is_empty()
			and await _read_badge({})):
		return
	var denied := game.sim.submit({"type": "craft_device", "payload": {}})
	if not _check("远离普通处理场时造机失败，不扣料、不发章",
			not denied.ok and denied.events.is_empty() and w.materials == AFTER_COST and _badge().is_empty()):
		return
	var center: Vector2 = w.facilities.values()[0].pos
	if not _walk(center):
		return
	await _draw_frame()
	_touch(game._hud.craft_rect().get_center())
	await _draw_frame()
	if not _check("靠近处理场后进入选址，尚未制造", game._placing and _badge().is_empty()):
		return
	_touch(game._hud.cancel_rect().get_center())
	await _draw_frame()
	if not _check("取消选址不扣料、不发章", not game._placing and w.materials == AFTER_COST
			and _badge().is_empty() and w.devices.is_empty()):
		return
	var first := {"tick": w.tick, "level_id": 1, "visited_mask": 1, "cleared_mask": 1}
	if not _check("实扣六金四塑，第一台陆地机在首区记章，不虚构西水到访",
			await _place_sweeper(center) and w.devices.size() == 1
			and w.materials == {"metal": 17, "plastic": 8, "organic": 22} and _badge() == first):
		return
	if not _check("第二台陆地机在另一步真实出厂，第一条记录不变",
			_sim_time(1) and w.tick > first.tick and await _place_sweeper(center)
			and w.devices.size() == 2 and _badge() == first):
		return
	print("LAND BADGE first=", first, " now=", w.tick, " devices=", w.devices.size())
	_finished = _check("重开同档，水面机与两台陆机均在，手册仍显示原始步号和区位",
		_reopen() and _boat().installed and game.sim.state.devices.size() == 2
		and _badge() == first and await _read_badge(first))
