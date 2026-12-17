extends RefCounted

## 贸易柜台沿用真实分拣仓；这里只保存选择和已绘制的确认单，不缓存任何库存或需求。
const R := preload("res://data/industry_rules.gd")
const M := preload("res://data/merchant_rules.gd")
const S := preload("res://data/sorting_rules.gd")
var active := false
var index := 0
var pending := {}
var _pos := Vector2.INF
var _grade := 0
var _merchant := 0
var _item := 0
var _quantity := 1
var _keep := 0


func close() -> void:
	active = false
	pending = {}


func open(which: int, view: Dictionary) -> void:
	close()
	index = which
	var bin: Dictionary = view.sorting.bins[str(index)]
	_pos = bin.position
	_merchant = 0
	_quantity = 1
	_keep = 0
	_item = 0
	_grade = 0
	for i in R.GRADES.size():
		if view.products.has("factory_kit/%d" % i):
			_grade = i
			break
	active = true


func requests(view: Dictionary) -> Array:
	var bin: Dictionary = view.get("sorting", {}).get("bins", {}).get(str(index), {})
	if not bin.has("trade_point"):
		return [{"action": "trade_install", "index": index, "kit": "factory_kit/%d" % _grade}]
	return [{"action": "trade_sell", "index": index, "merchant_id": M.MERCHANTS[_merchant],
		"id": R.MATERIALS[_item], "quantity": _quantity, "keep": _keep}, {"action": "trade_remove", "index": index}]


func refresh(view: Dictionary) -> bool:
	if not active:
		return false
	var board: Dictionary = view.get("sorting", {})
	if not board.get("supported", false) or board.bins.get(str(index), {}).get("position") != _pos:
		close()
		return true
	if not pending.is_empty() and pending != view.get("counter_orders", {}).get(pending.action):
		pending = {}
		return true
	return false


func _review(ticket: Dictionary) -> void:
	pending = ticket.duplicate(true)


func _confirm(panel) -> void:
	var q := pending
	pending = {}
	if not q.is_empty():
		panel._send("sorting", q)


func _offer(panel) -> String:
	var title := "仓 %d · 贸易柜台" % (index + 1)
	var detail := "扣一件%s制造台套件" % R.GRADES[int(pending.kit.get_slice("/", 1))]
	var caption := "分拣货到箱后，可在本区按需出售"
	var action := "确认扩建"
	var hint := "已付仓线不变 · 柜台不自动交易"
	if pending.action == "trade_remove":
		detail = "拆除后不退套件，保留仓和分拣线"
		caption = "拆柜后仍可到仓旁整箱手提"
		action = "确认拆柜"
		hint = "以后重建需重新投入一件套件"
	elif pending.action == "trade_sell":
		title += " → " + M.NAMES[pending.merchant_id] + ("（到港）" if pending.docked else "（远程）")
		detail = "%s ×%d · 首件 %d / 末件 %d · 共 %d 币" % [R.NAMES[_item], pending.quantity,
			pending.first_price, pending.last_price, pending.price]
		caption = "箱内 %d → %d · 本单至少留 %d 份" % [
			pending.available, pending.available - pending.quantity, pending.keep]
		action = "确认出售"
		hint = "只售已到仓的货物 · 不动总库存"
	panel._text(10, 53, 292, title, panel.MINT, true)
	panel._text(10, 78, 292, detail, panel.GOLD, true)
	panel._text(10, 103, 292, caption, panel.LIGHT, true)
	panel._button(10, 124, 92, "取消", func(): pending = {})
	panel._button(200, 124, 100, action, _confirm.bind(panel), true)
	return hint


func _build(panel, ticket: Dictionary) -> String:
	panel._text(10, 49, 292, "仓 %d · 加装贸易柜台" % (index + 1), panel.MINT, true)
	panel._text(10, 70, 292, "选一件制造台套件 · 不含生产预留", panel.LIGHT, true, 10)
	for i in R.GRADES.size():
		var count: int = panel.data.products.get("factory_kit/%d" % i, 0)
		panel._button(10 + 59 * i, 80, 55, "%s %d" % [R.GRADES[i], count],
			func(): _grade = i, i == _grade, count > 0)
	panel._text(10, 139, 184, "仓内现货可直接卖给商会", panel.GOLD, true, 10)
	panel._button(200, 124, 100, "扩建预览", _review.bind(ticket), true, not ticket.is_empty())
	if not panel.data.products.has("factory_kit/%d" % _grade):
		return "请先制造并选中一件可用套件"
	return "请靠近本仓 · 需在陆地无遮挡" if ticket.is_empty() else "加装后可在本区远程售货"


func _change_item() -> void:
	_item = (_item + 1) % R.MATERIALS.size()
	_quantity = 1
	_keep = 0


func _amount(panel, x: int, name: String, amount: int, low: int, change: Callable) -> void:
	panel._button(x, 94, 30, "-", change.bind(amount - 1), false, amount > low)
	panel._text(x + 32, 109, 62, "%s%d" % [name, amount], panel.LIGHT, true)
	panel._button(x + 96, 94, 30, "+", change.bind(amount + 1), false, amount < S.CAPACITY)


func paint(panel) -> String:
	if not pending.is_empty():
		return _offer(panel)
	var bin: Dictionary = panel.data.sorting.bins[str(index)]
	var orders: Dictionary = panel.data.counter_orders
	if not bin.has("trade_point"):
		return _build(panel, orders.get("trade_install", {}))
	var sale: Dictionary = orders.get("trade_sell", {})
	var remove: Dictionary = orders.get("trade_remove", {})
	var have: int = bin.stock.get(R.MATERIALS[_item], 0)
	var buyer: String = M.MERCHANTS[_merchant]
	panel._button(10, 34, 137, M.NAMES[buyer] + " >", func(): _merchant = (_merchant + 1) % M.MERCHANTS.size(), true)
	panel._button(152, 34, 148, "%s · 实箱 %d >" % [R.NAMES[_item], have], _change_item)
	panel._text(10, 71, 292, "仓 %d · 贸易柜台 · 在途 %d 份不可售" % [index + 1, bin.reserved], panel.MINT, true, 10)
	var hint := "仅限本单，本区远程卖现货"
	var line := "现货不足或本单留量过高"
	if not sale.is_empty():
		line = "本轮还收 %d 份 · 本单 %d 币" % [sale.remaining, sale.price]
	elif have >= _quantity + _keep:
		line = "需求或钱包余量不足 · 减量或换商会"
	if bin.used == 0:
		line = "暂无现货 · 等待分拣货物到箱"
		hint = "拆柜不退件" if not remove.is_empty() else "拆柜须无在途，且人到仓旁"
	panel._text(10, 87, 292, line, panel.GOLD, true, 10)
	_amount(panel, 33, "卖", _quantity, 1, func(n): _quantity = n)
	_amount(panel, 171, "留", _keep, 0, func(n): _keep = n)
	panel._button(10, 124, 82, "拆柜 >", _review.bind(remove), false, not remove.is_empty())
	panel._text(95, 139, 101, "不动总仓", panel.DIM, true, 10)
	panel._button(200, 124, 100, "核对出售", _review.bind(sale), true, not sale.is_empty())
	return hint
