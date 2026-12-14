extends RefCounted

## 农机只有本地操作权。购买及安装各自冻结核对，表单未应用前仅为本地草稿。
const RULES := preload("res://data/industry_rules.gd")
const MACHINE := preload("res://assets/industry/riparian_harvester.png")
const PLAN := preload("res://assets/ui/automation_blueprint.png")
const QUOTAS := [-1, 3, 6, 12]
var active := false
var pending := {}
var grade := -1
var keep := 6
var quota := -1
var enabled := false
var _identity := Vector2i(-1, -1)
var _baseline := {}
var _purchase := false


func open(panel) -> void:
	close()
	var data: Dictionary = panel.data.ecology.harvesters
	active = true
	_identity = Vector2i(data.world_seed, data.level_id)


func close() -> void:
	active = false
	pending = {}
	_baseline = {}
	grade = -1
	keep = 6
	quota = -1
	enabled = false


func _controls() -> Dictionary:
	return {"keep": keep, "quota": quota, "enabled": enabled}


func _restore() -> void:
	keep = _baseline.keep
	quota = _baseline.quota
	enabled = _baseline.enabled


func refresh(view: Dictionary) -> bool:
	if not active:
		return false
	var data: Dictionary = view.ecology.harvesters
	if _identity != Vector2i(data.world_seed, data.level_id):
		close()
		return true
	if not data.installed.is_empty():
		var machine: Dictionary = data.installed
		grade = machine.grade
		var updated := {"keep": machine.keep, "quota": machine.quota, "enabled": machine.enabled}
		if updated != _baseline:
			# 配额可在编辑时自然递减。不要用旧表单把已消耗的配额加回去。
			var outdated := not _baseline.is_empty() and _controls() != _baseline and _controls() != updated
			_baseline = updated
			_restore()
			pending = {}
			return outdated
	if grade < 0:
		for i in RULES.GRADES.size():
			if data.quotes.has(_key(i)):
				grade = i
				break
	if not pending.is_empty():
		var current: Dictionary = view.harvester_offer.quote if _purchase else data.quotes.get(_key(grade), {})
		if pending != current:
			pending = {}
			return true
	return false


static func _key(i: int) -> String:
	return "precision_rotor/%d" % i


func _review(order: Dictionary, purchase: bool) -> void:
	_purchase = purchase
	pending = order.duplicate(true)


func _cancel() -> void:
	pending = {}


func _confirm(panel) -> void:
	if not active or pending.is_empty():
		return
	var exact := pending
	pending = {}
	panel._send("merchant_buy" if _purchase else "install_harvester", exact)


func _select(i: int) -> void:
	grade = i


func _adjust(n: int) -> void:
	keep = clampi(keep + n, 6, 11)


func _next() -> void:
	quota = QUOTAS[(QUOTAS.find(quota) + 1) % QUOTAS.size()]


func _toggle() -> void:
	enabled = not enabled


func _apply(panel) -> void:
	var settings := _controls()
	settings.world_seed = _identity.x
	settings.level_id = _identity.y
	panel._send("set_harvester", settings)


static func rejection(code: StringName) -> String:
	match code:
		&"insufficient_coins": return "星际币不足，可先出售物品"
		&"already_owned": return "图纸已拥有，无需重复购买"
		&"habitat_mismatch": return "仅限适配河岸草地安装"
		&"blueprint_required": return "请先向园艺商会购买图纸"
		&"insufficient_materials": return "缺可用转子 · 制造→工业链"
		&"industrial_load": return "本区有工业负荷，等待治理"
		&"cleanup_required": return "等待清空本地原废品"
		&"unsuitable_habitat": return "等待质量达到 90%"
		&"ecology_incomplete": return "需草 6、花 4、蝶 4"
		&"no_surplus": return "等待草株超过保护线"
		&"output_full": return "纤维库存已满"
		&"disabled": return "已关闭"
		&"quota_done": return "配额用尽"
		&"unchanged": return "设置没有变化"
		_: return "条件已变化，请重新核对"


func _plan(panel, offer: Dictionary) -> String:
	var reviewing := not pending.is_empty()
	var channel := "停靠" if offer.docked else "远程"
	panel._text(12, 49, 288, "园艺商会 · %s  /  %s" % [channel, "核对图纸" if reviewing else "永久图纸"], panel.MINT, true)
	panel._icon(PLAN, 19, 64, 32)
	panel._text(61, 75, 235, "%s  ×1  ·  %d 星际币" % [offer.name, offer.price], panel.GOLD, true)
	panel._text(61, 94, 235, "一次购入，两岸共用；每台另需 1 精密转子", panel.LIGHT, true, 10)
	panel._text(11, 114, 290, "只采纤维草余量 · 不采花蝶 · 安装后默认关闭", panel.DIM, true, 10)
	if reviewing:
		panel._button(10, 124, 86, "取消", _cancel)
		panel._text(99, 139, 102, "余 %d 币" % (panel.data.coins - pending.price), panel.GOLD, true, 10)
		panel._button(204, 124, 96, "确认扣 %d 币" % pending.price, _confirm.bind(panel), true)
		return "付款购买图纸，不含设备和转子"
	var ready: bool = not offer.quote.is_empty()
	panel._text(10, 139, 187, "全清 · 质量90% · 草6 花4 蝶4", panel.DIM, true, 10)
	panel._button(204, 124, 96, "核对购买", _review.bind(offer.quote, true), true, ready)
	return "只在达标河岸可安装" if ready else rejection(offer.reason)


func _assembly(panel, data: Dictionary) -> String:
	var quote: Dictionary = data.quotes.get(_key(grade), {})
	var reviewing := not pending.is_empty()
	panel.draw_texture(MACHINE, Vector2(13, 39))
	var title := "本区非适配河岸"
	if data.supported:
		title = "%02d 区站点 (%.1f, %.1f)" % [data.level_id, data.site.x, data.site.y]
	panel._text(65, 48, 233, "已购图纸 · " + title, panel.MINT, true)
	panel._text(65, 66, 233, "安装消耗一件精密转子 · 不可更换", panel.LIGHT, true, 10)
	panel._text(10, 82, 292, "未预留库存  /  全清 · 质量90% · 草6 花4 蝶4", panel.DIM, true, 10)
	for i in RULES.GRADES.size():
		var key := _key(i)
		var count: int = panel.data.products.get(key, 0)
		panel._button(10 + 59 * i, 88, 55, "%s %d" % [RULES.GRADES[i], count], _select.bind(i),
			grade == i, data.quotes.has(key) and not reviewing)
	if reviewing:
		panel._button(10, 124, 86, "取消", _cancel)
		panel._text(98, 139, 103, "%s转子 -1" % RULES.GRADES[grade], panel.GOLD, true)
		panel._button(204, 124, 96, "确认安装", _confirm.bind(panel), true)
		return "本岸限一台 · 安装后手动开启"
	var text := rejection(data.reason) if data.reason != &"ok" else "请选择可用转子"
	if not quote.is_empty():
		text = "%s · 满电 %d 秒/份" % [RULES.GRADES[grade], _seconds(quote.period_ticks)]
	panel._text(9, 139, 191, text, panel.GOLD, true, 10)
	panel._button(204, 124, 96, "核对安装", _review.bind(quote, false), true, not quote.is_empty())
	return "每岸限一台，安装后默认关闭"


static func _seconds(ticks: int) -> int:
	return ceili(float(ticks) / Simulation.STEPS_PER_SECOND)


static func _limit(n: int) -> String:
	return "连续" if n < 0 else "余 %d 份" % n


static func state_label(machine: Dictionary, power: Dictionary) -> String:
	if machine.reason != &"ok":
		return rejection(machine.reason)
	if power.efficiency <= 0:
		return "停电，等待供电"
	return "采集中" if power.efficiency >= 1.0 else "缺电减速"


func _installed(panel, row: Dictionary) -> String:
	var grid: Dictionary = panel.data.power
	var eco: Dictionary = panel.data.ecology
	var status := state_label(row, grid)
	panel.draw_texture(MACHINE, Vector2(13, 34))
	panel._text(65, 46, 236, "%02d 区 · %s采收机 · %s" % [
		row.level_id, RULES.GRADES[row.grade], status], panel.MINT if status == "采集中" else panel.GOLD, true, 10)
	panel._text(65, 63, 236, "草 %d 株 · 保留 %d · %s · 纤维 %d" % [
		eco.rows[0].quantity, row.keep, _limit(row.quota), eco.plant_fiber], panel.LIGHT, true, 10)
	panel._text(9, 81, 294, "满电 %d 秒/份 · 余 %d 步 · 电网 %d/%d (%d%%)" % [
		_seconds(row.period_ticks), row.remaining, grid.supply, grid.demand, floori(grid.efficiency * 100.0)],
		panel.DIM if grid.efficiency >= 1.0 else panel.ALERT, true, 10)
	panel.draw_rect(Rect2(10, 85, 290, 3), panel.DARK)
	panel.draw_rect(Rect2(10, 85, floori(290.0 * (1.0 - float(row.remaining) / row.period_ticks)), 3), panel.MINT)
	panel._button(10, 94, 32, "-", _adjust.bind(-1), false, keep > 6)
	panel._text(42, 109, 48, "留 %d" % keep, panel.GOLD, true)
	panel._button(90, 94, 32, "+", _adjust.bind(1), false, keep < 11)
	var amount := "连续" if quota < 0 else "%d 份" % quota
	panel._button(128, 94, 99, "配额 " + amount + " >", _next)
	panel._button(232, 94, 68, "开关 · 开" if enabled else "开关 · 关", _toggle, enabled, quota != 0)
	var dirty := _controls() != _baseline
	panel._button(10, 124, 86, "还原", _restore, false, dirty)
	panel._text(98, 139, 103, "待应用" if dirty else "当前设置", panel.GOLD if dirty else panel.DIM, true)
	panel._button(204, 124, 96, "应用设置", _apply.bind(panel), true, dirty)
	return "先选新配额，再开启并应用" if quota == 0 else "只采草，留 6 至 11 株 · 缺电时进度放慢"


func paint(panel) -> String:
	var farm: Dictionary = panel.data.ecology.harvesters
	if not farm.installed.is_empty():
		return _installed(panel, farm.installed)
	if not farm.blueprint:
		return _plan(panel, panel.data.harvester_offer)
	return _assembly(panel, farm)
