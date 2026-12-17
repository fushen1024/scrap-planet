extends RefCounted

## 两个真实出料口使用独立分拣线。箱中实物、在途预约和工坊库存不可混算。
const R := preload("res://data/industry_rules.gd")
const S := preload("res://data/sorting_rules.gd")
const SORTER := preload("res://assets/industry/material_sorter.png")
var active := false
var source := "normal"
var index := 0
var id := "metal"
var priority := 1
var keep := 0
var enabled := true
var pending := {}
var _place := Vector2i(-1, -1)
var _baseline := {}
var _expired := false


func open(selected: int, draft := {}) -> void:
	close()
	active = true
	source = draft.get("source", "normal")
	index = selected
	id = draft.get("id", "metal")
	priority = draft.get("priority", 1)
	keep = draft.get("keep", 0)
	enabled = true


func close() -> void:
	active = false
	_baseline = {}
	_place = Vector2i(-1, -1)
	_cancel()


func _cancel() -> void:
	pending = {}
	_expired = false


func line(board: Dictionary) -> Dictionary:
	for item in board.get("lines", []):
		if item.source == source and item.index == index:
			return item
	return {}


static func blocks(board: Dictionary, selected: int) -> bool:
	if not board.get("supported", false):
		return false
	if selected >= 0:
		return board.bins.has(str(selected))
	for item in board.lines:
		if item.source == "normal":
			return true
	return false


func refresh(view: Dictionary) -> bool:
	if not active:
		return false
	var board: Dictionary = view.get("sorting", {})
	if not board.get("supported", false) or index < 0 or index >= view.depots.size():
		close()
		return true
	var place := Vector2i(board.world_seed, board.level_id)
	if _place.x >= 0 and _place != place:
		close()
		return true
	_place = place
	var current := line(board)
	if not current.is_empty():
		var base := {"id": current.id, "priority": current.priority, "keep": current.keep, "enabled": current.enabled}
		if base != _baseline:
			_baseline = base
			id = current.id
			priority = current.priority
			keep = current.keep
			enabled = current.enabled
	else:
		_baseline = {}
		keep = board.keeps.get(source, {}).get(id, keep)
	if not pending.is_empty() and pending != view.get("sorting_check"):
		pending = {}
		_expired = true
		return true
	return false


func _pick(field: String, count: int) -> void:
	match field:
		"source": source = "wet" if source == "normal" else "normal"
		"index": index = (index + 1) % count
		"id": id = R.MATERIALS[(R.MATERIALS.find(id) + 1) % R.MATERIALS.size()]
	priority = 1
	keep = 0
	enabled = true
	_baseline = {}


func request(action: String) -> Dictionary:
	var operation := {"action": action, "index": index}
	if action != "collect":
		operation["source"] = source
	if action in ["connect", "configure"]:
		operation["priority"] = priority
		operation["keep"] = keep
		if action == "connect":
			operation["id"] = id
		else:
			operation["enabled"] = enabled
	return operation


func _confirm(panel) -> void:
	var ticket := pending
	_cancel()
	if not ticket.is_empty():
		panel._send("sorting", ticket)


static func source_name(key: String) -> String:
	return "水域站" if key == "wet" else "普通场"


static func material(key: String) -> String:
	return R.NAMES[R.MATERIALS.find(key)]


static func stock_text(stock: Dictionary) -> String:
	return "金%d  塑%d  有机%d" % [stock.get("metal", 0), stock.get("plastic", 0), stock.get("organic", 0)]


static func _status(item: Dictionary) -> String:
	if item.packet > 0:
		return "在途%d · 余%d步" % [item.packet, item.remaining]
	if not item.enabled:
		return "已停发"
	return {&"empty": "等出料", &"full": "箱满待提", &"reserved": "保留中", &"ready": "待发"}.get(item.reason, "待发")


func _review(panel, bin: Dictionary) -> String:
	panel._button(10, 124, 87, "返回" if _expired else "取消", _cancel)
	if _expired:
		panel._text(9, 82, 294, "仓内货物或线路已变化，未结算", panel.ALERT, true)
		return "请返回核对现状"
	var collecting: bool = pending.action == "collect"
	var title := "仓 %d · 整箱手提" % (index + 1) if collecting else "%s → 仓 %d · 断开分拣线" % [source_name(source), index + 1]
	var summary := stock_text(bin.stock) if collecting else "%s线 · 不退接线费" % material(id)
	var hint := "仅提取已到箱的 %d 份，送入工坊库存" % bin.used if collecting else "重连需按格重新付费，其他线不变"
	panel._text(10, 53, 292, title, panel.MINT, true)
	panel._text(10, 78, 292, summary, panel.GOLD, true)
	panel._text(10, 103, 292, hint, panel.LIGHT, true)
	panel._button(202, 124, 98, "确认提货" if collecting else "确认断线", _confirm.bind(panel), true)
	return "在途货包不含在本次提货内" if collecting else "清空实箱与本线在途后才可断开"


func paint(panel) -> String:
	var data: Dictionary = panel.data
	var board: Dictionary = data.sorting
	var bin: Dictionary = board.bins.get(str(index), {"used": 0, "reserved": 0, "stock": {}})
	if not pending.is_empty() or _expired:
		return _review(panel, bin)
	var current := line(board)
	var linked := not current.is_empty()
	var shared: bool = board.keeps.get(source, {}).has(id)
	var locked: bool = not linked and shared
	var wet_locked: bool = source == "wet" and not board.wet_ready
	var full: bool = not board.bins.has(str(index)) and board.bins.size() >= S.DEPOTS
	var pos: Vector2 = data.depots[index].pos
	panel._button(10, 33, 86, source_name(source) + " >", _pick.bind("source", 0), true)
	panel._button(100, 33, 119, "仓%d (%d,%d) >" % [index + 1, int(pos.x), int(pos.y)],
		_pick.bind("index", data.depots.size()), false, data.depots.size() > 1)
	panel._button(223, 33, 77, material(id) + ("" if linked else " >"), _pick.bind("id", 0), false, not linked)
	var output: int = board.sources[source].output.get(id, 0)
	var state := "接通后启用" if not linked else _status(current)
	if wet_locked:
		state = "需浮航模块"
	elif full:
		state = "已占两仓"
	panel._text(10, 69, 292, "%s出料 %d · %s · 预约 %d" % [material(id), output, state, bin.reserved],
		panel.ALERT if full or wet_locked else panel.GOLD, true, 10)
	panel._text(10, 86, 292, "实箱 %d/%d  ·  %s  ·  %s" % [
		bin.used, board.capacity, stock_text(bin.stock), "可售" if bin.has("trade_point") else "需手提"], panel.LIGHT, true, 10)
	panel._button(10, 94, 68, "优先 %d >" % priority, func(): priority = priority % S.MAX_PRIORITY + 1)
	panel._button(82, 94, 26, "-", func(): keep -= 1, false, not locked and keep > 0)
	panel._text(109, 109, 39, "留%d" % keep, panel.DIM if locked else panel.GOLD, true, 10)
	panel._button(148, 94, 26, "+", func(): keep += 1, false, not locked and keep < S.KEEP)
	if linked:
		panel._button(178, 94, 122, "允许发货" if enabled else "停止发货", func(): enabled = not enabled, enabled)
	else:
		panel._text(179, 109, 121, "沿用同源保留" if locked else "数字小的先发", panel.DIM, true, 10)
	var last: bool = bin.has("trade_point") and not board.lines.any(func(other): return other.index == index and other.source != source)
	var can_cut: bool = linked and current.packet == 0 and bin.used == 0 and not last
	var pickup: Dictionary = data.get("sorting_check", {})
	var near: bool = pickup.get("action") == "collect" and pickup.index == index
	var label := "靠仓手提" if bin.used > 0 and not near else "整箱手提"
	panel._button(10, 124, 87, label, func(): pending = pickup.duplicate(true), near, near)
	panel._button(101, 124, 93, "断开分拣", panel.sort_requested.emit.bind(request("disconnect")), false, can_cut)
	var dirty: bool = linked and (priority != current.priority or keep != current.keep or enabled != current.enabled)
	if dirty:
		panel._button(198, 124, 102, "应用设置", panel.sort_requested.emit.bind(request("configure")), true)
		return "同源同料共用保留数 · 不改在途"
	var mode := "sorting_view" if linked else "sorting"
	var allowed := not full and not wet_locked
	panel._button(198, 124, 102, "回看线路" if linked else "预览接线 >", panel.layout_requested.emit.bind(
		mode, request("connect")), not linked and allowed, allowed)
	if full or wet_locked:
		return "先在回收页安装浮航" if wet_locked else "最多接两仓，请先断开旧线"
	if last:
		return "末线须先清空，再到物流页拆柜"
	if bin.used > 0:
		return "先提空实箱再断线" if near else "仓旁1.8格内陆地，无遮挡且有余量"
	if linked and current.packet > 0:
		return "在途不可断线 · 停发不撤回"
	return "同源同料共用保留数 · 优先 1 最高" if shared else "每格 1 币 · 仅送箱，不自动入总库"
