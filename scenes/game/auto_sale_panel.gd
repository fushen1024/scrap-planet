extends RefCounted

## 只编辑一个确切货号。自动卖出与分档核价由模拟执行，切换货号、取消或退出均不提交。
const R := preload("res://data/industry_rules.gd")
const LIMIT := 2147483647
var active := false
var id := ""
var enabled := false
var min_price := 1
var keep := 0
var priority := ""
var _seed := -1
var _level := -1
var _saved := {}
var _families := []
var _field := ""
var _digits := ""


func close() -> void:
	active = false
	id = ""
	enabled = false
	min_price = 1
	keep = 0
	priority = ""
	_seed = -1
	_level = -1
	_saved = {}
	_families.clear()
	_field = ""
	_digits = ""


func open(panel) -> void:
	close()
	var board: Dictionary = panel.data.get("market", {})
	if not board.has("rules") or board.merchants.is_empty():
		return
	for entry in board.merchants[0].offers:
		var family := str(entry.id).get_slice("/", 0)
		if family not in _families:
			_families.append(family)
	if _families.is_empty():
		return
	_seed = board.world_seed
	_level = panel.data.current_region
	active = true
	_select(panel, _families[0])


func _select(panel, family: String, grade := 0) -> void:
	id = family if family in R.MATERIALS else "%s/%d" % [family, grade]
	_read(panel.data.market)


func _read(board: Dictionary) -> void:
	_saved = board.rules.get(id, {}).duplicate()
	enabled = not _saved.is_empty()
	min_price = _saved.get("min_price", 1)
	keep = _saved.get("keep", 0)
	priority = _saved.get("priority", board.merchants[0].merchant_id)
	_cancel_number()


func expire_if_changed(view: Dictionary) -> bool:
	if not active:
		return false
	var board: Dictionary = view.get("market", {})
	if board.get("world_seed") != _seed or view.get("current_region") != _level or not board.has("rules"):
		close()
		return true
	# 库存、轮次、需求变化不重置编辑；只有同一货号的规则变更才重新装载。
	if board.rules.get(id, {}) != _saved:
		_read(board)
		return true
	return false


func _draft() -> Dictionary:
	return {"min_price": min_price, "keep": keep, "priority": priority}


func _changed() -> bool:
	return _draft() != _saved if enabled else not _saved.is_empty()


func _apply(panel) -> void:
	if not active or expire_if_changed(panel.data) or not _changed() or not _field.is_empty():
		return
	var payload := _draft()
	payload.merge({"id": id, "world_seed": _seed, "enabled": enabled})
	panel._send("set_auto_sale", payload)


func _toggle() -> void:
	enabled = not enabled


func _prefer(value: String) -> void:
	priority = value


func _set_count(field: String, value: int) -> void:
	if field == "keep":
		keep = clampi(value, 0, LIMIT)
	else:
		min_price = clampi(value, 1, LIMIT)


func _edit_number(field: String) -> void:
	_field = field
	_digits = ""


func _cancel_number() -> void:
	_field = ""
	_digits = ""


func _enter_digit(digit: String) -> void:
	var candidate := _digits + digit
	if candidate.length() <= 10 and int(candidate) <= LIMIT:
		_digits = str(int(candidate))


func _backspace() -> void:
	_digits = _digits.left(-1)


func _finish_number() -> void:
	if not _digits.is_empty():
		_set_count(_field, int(_digits))
	_cancel_number()


func _number_pad(panel) -> String:
	var title := "保留库存" if _field == "keep" else "最低单价"
	panel._text(12, 51, 288, "%s    %s" % [title, _digits if not _digits.is_empty() else "请输入"], panel.GOLD, true, 12)
	for i in 10:
		var digit := str((i + 1) % 10)
		var fits := _digits.length() < 10 and int(_digits + digit) <= LIMIT
		panel._button(11 + (i % 5) * 59, 63 if i < 5 else 92, 54, digit, _enter_digit.bind(digit), false, fits)
	panel._button(11, 122, 64, "退格", _backspace, false, not _digits.is_empty())
	panel._button(80, 122, 64, "清空", _edit_number.bind(_field), false, not _digits.is_empty())
	panel._button(149, 122, 72, "取消", _cancel_number)
	panel._button(226, 122, 75, "填入", _finish_number, true,
		not _digits.is_empty() and (_field == "keep" or int(_digits) > 0))
	return "仅填写草稿，保存规则后生效"


func _counter(panel, x: int, field: String, value: int) -> void:
	panel._button(x, 64, 24, "-", _set_count.bind(field, value - 1), false, value > (0 if field == "keep" else 1))
	panel._button(x + 27, 64, 50, "", _edit_number.bind(field))
	panel._text(x + 27, 79, 50, str(value), panel.GOLD, true, 9 if value >= 10000000 else 11)
	panel._button(x + 80, 64, 24, "+", _set_count.bind(field, value + 1), false, value < LIMIT)


func _selector(panel) -> void:
	var family := id.get_slice("/", 0)
	var index := _families.find(family)
	var raw := R.MATERIALS.find(family)
	panel._button(10, 35, 25, "<", _select.bind(panel, _families[index - 1]))
	if raw >= 0:
		panel._icon(panel.MATERIALS[raw], 40, 37, 18)
		panel._text(61, 50, 70, R.NAMES[raw], panel.LIGHT, true)
		panel._text(164, 50, 54, "原料", panel.DIM, true)
	else:
		panel._icon(panel.PRODUCTS[family], 40, 37, 18)
		panel._text(61, 50, 70, R.RECIPES[family].name, panel.LIGHT, true)
		var grade := int(id.get_slice("/", 1))
		panel._button(165, 35, 54, R.GRADES[grade] + " >", _select.bind(panel, family, (grade + 1) % R.GRADES.size()))
	panel._button(136, 35, 25, ">", _select.bind(panel, _families[(index + 1) % _families.size()]))
	panel._button(223, 35, 78, "自动卖 · 开" if enabled else "自动卖 · 关", _toggle, enabled)


func _offer(merchant: Dictionary) -> Dictionary:
	for entry in merchant.offers:
		if entry.id == id:
			return entry
	return {}


static func _blocked_label(reason: StringName) -> String:
	match reason:
		&"no_available": return "无可用库存"
		&"keep": return "已到保留量"
		&"demand": return "本轮收满"
		&"floor": return "低于底价"
		&"wallet": return "余额将超限"
	return ""


func _feedback(seller: Dictionary, other: Dictionary, offer: Dictionary, changed: bool) -> String:
	if changed:
		return "草稿未生效，保存后才会核价" if _saved.is_empty() else "仍按已保存规则运行"
	if _saved.is_empty():
		return "逐件核价，保留量以内不出售"
	var first: StringName = offer.get("auto_block", &"unknown")
	if first == &"ok":
		return "现况：%s可接首件" % seller.name
	var second: StringName = _offer(other).get("auto_block", &"unknown")
	var block := _blocked_label(first)
	if block.is_empty() or second == &"unknown":
		return "现况：暂不能判断是否可售"
	if second == &"ok":
		return "当前%s可接首件 · 首选%s" % [other.name, block]
	if first == second:
		return "暂不可售：%s" % block
	var alternate_block := _blocked_label(second)
	if alternate_block.is_empty():
		return "现况：暂不能判断是否可售"
	return "首选%s · 备选%s" % [block, alternate_block]


func paint(panel) -> String:
	if not _field.is_empty():
		return _number_pad(panel)
	var board: Dictionary = panel.data.market
	_selector(panel)
	panel._text(11, 79, 35, "底价")
	_counter(panel, 49, "min_price", min_price)
	panel._text(160, 79, 35, "保留")
	_counter(panel, 196, "keep", keep)
	var chosen := 0 if board.merchants[0].merchant_id == priority else 1
	var seller: Dictionary = board.merchants[chosen]
	var other: Dictionary = board.merchants[1 - chosen]
	panel._button(10, 93, 125, "优先 " + seller.name + " >", _prefer.bind(other.merchant_id))
	var offer := _offer(seller)
	if not offer.is_empty():
		var channel := "靠港" if seller.docked else "远程"
		var price := "收满" if offer.remaining <= 0 else "首件%d币" % offer.unit_price
		var color: Color = panel.ALERT if offer.unit_price < min_price else panel.DIM
		panel._text(140, 108, 163, "可用%d · %s%s" % [maxi(0, offer.available), channel, price], color, true, 10)
	var changed := _changed()
	var message := "本品关 · 已开 %d 项" % board.rules.size() if not board.rules.is_empty() else "未设自动出售"
	if not _saved.is_empty():
		var seconds := ceili(float(board.next_auto_ticks) / Simulation.STEPS_PER_SECOND)
		message = "已开 · %d 秒后核价" % seconds
	if changed:
		message = "保存后开启" if _saved.is_empty() else ("修改待保存" if enabled else "保存后关闭")
	panel._text(8, 138, 139, message, panel.GOLD if changed else panel.DIM, true, 10)
	panel._button(150, 122, 71, "取消", _read.bind(board))
	panel._button(226, 122, 75, "保存规则", _apply.bind(panel), true, changed)
	return _feedback(seller, other, offer, changed)
