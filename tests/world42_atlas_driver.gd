extends RefCounted

## 旧旅程回归需要在真正画出的连续地图中导航，不能写私有热区或跳过确认。
## 真触屏的按下/松开/拖动由单独的地图回归覆盖；这里复用 HUD 的正式点按入口。
const PAINT_FRAMES := 8


static func ready(hud: GameHud) -> bool:
	for _attempt in PAINT_FRAMES:
		if not hud.is_region_open():
			return false
		if hud.atlas_interactive():
			return true
		await hud.get_tree().process_frame
	return hud.is_region_open() and hud.atlas_interactive()


static func action(hud: GameHud, key: StringName) -> bool:
	if not await ready(hud):
		return false
	var target := hud._atlas.button(key)
	if not target.has_area():
		return false
	return hud.try_tap(target.get_center())


static func settings(hud: GameHud) -> bool:
	if not await ready(hud):
		return false
	if hud._atlas.button(&"slots").has_area():
		return true
	return await action(hud, &"menu") and await ready(hud) and hud._atlas.button(&"slots").has_area()


static func place(hud: GameHud, id: int) -> bool:
	if not await ready(hud):
		return false
	var index := -1
	var count := hud._region_list.size()
	for i in count:
		if hud._region_list[i].id == id:
			index = i
			break
	if index < 0:
		return false
	# 可见独立标记优先；远端、被聚合或被覆盖的点用真实地名控件。
	var pin := hud.region_rect(index)
	if pin.has_area():
		hud.try_tap(pin.get_center())
		if not await ready(hud):
			return false
		if hud._atlas.selected == index and not hud._atlas._dock_detail:
			return true
	if hud._atlas.button(&"slots").has_area():
		if not await action(hud, &"menu") or not await ready(hud):
			return false
	if hud._atlas.selected < 0:
		if not await action(hud, &"places") or not await ready(hud):
			return false
	if hud._atlas.selected == index and hud._atlas._dock_detail:
		if not await action(hud, &"next") or not await ready(hud):
			return false
	var ahead := posmod(index - hud._atlas.selected, count)
	var key: StringName = &"next" if ahead <= count / 2.0 else &"prev"
	for _attempt in mini(ahead, count - ahead):
		if not await action(hud, key) or not await ready(hud):
			return false
	return hud._atlas.selected == index and not hud._atlas._dock_detail
