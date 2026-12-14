extends RefCounted

## 首区现有制造台的一次性改造。只保存玩家亲选的档位与原始报价，不自行推算可用库存。
const Production := preload("res://core/production.gd")
const Rules := preload("res://data/industry_rules.gd")
const BASE_TICKS := preload("res://data/automation_rules.gd").PRODUCTION_TICKS
var active := false
var pending := {}
var selected := -1
var _region := 0


func open(view: Dictionary) -> void:
	close()
	active = true
	_region = view.current_region
	for grade in Rules.GRADES.size():
		if view.bench_quotes.has(_key(grade)):
			selected = grade
			break


func close() -> void:
	active = false
	pending = {}
	selected = -1


static func _key(grade: int) -> String:
	return "factory_kit/%d" % grade


func expire_if_changed(view: Dictionary) -> bool:
	if not active:
		return false
	if view.current_region != _region:
		close()
		return true
	# 库存、位置、存档会话或已安装等级有变化时不得自动换档、按新报价扣件。
	if not pending.is_empty() and pending != view.bench_quotes.get(_key(selected), {}):
		pending = {}
		return true
	return false


func _select(grade: int) -> void:
	selected = grade


func _review(quote: Dictionary) -> void:
	pending = quote.duplicate(true)


func _cancel() -> void:
	pending = {}


func _confirm(panel) -> void:
	if not active or pending.is_empty() or expire_if_changed(panel.data):
		return
	var quote := pending
	pending = {}
	panel._send("upgrade_workbench", quote)


static func entry(view: Dictionary) -> String:
	if not view.bench_here:
		return "远程工作台 >"
	return "工作台 II >" if view.bench_level == 2 else "升级工作台 >"


static func _duration(ticks: int) -> String:
	return "%d 步 / %.1f 秒" % [ticks, float(ticks) / Simulation.STEPS_PER_SECOND]


static func line_status(view: Dictionary) -> String:
	if (view.production.running or not view.production.job.is_empty()) and view.power.efficiency < 1.0:
		return "供电不足 · 回收页查看全局供电"
	if view.bench_ticks != view.next_bench_ticks:
		return "本批 %d 步 · 新批 %d 步" % [view.bench_ticks, view.next_bench_ticks]
	return "满速每件 " + _duration(view.next_bench_ticks)


func paint(panel) -> String:
	var view: Dictionary = panel.data
	var installed: bool = view.bench_level == 2
	panel._icon(panel._bench_icon(), 10, 34, 54)
	var level := "II  ·  已满级" if installed else "I  →  II"
	panel._text(71, 48, 232, "01 区工作台  " + level, panel.MINT)
	var speed := "新批满速  " + _duration(view.next_bench_ticks)
	if not installed:
		speed = "新批满速  %d 步  →  %s" % [BASE_TICKS, _duration(Production.UPGRADED_TICKS)]
	panel._text(71, 66, 232, speed, panel.GOLD)
	var job: Dictionary = view.production.job
	var progress := "仅加速自动产线，手动制造不变"
	if not job.is_empty():
		progress = "本批按 %d 步 · 剩余 %d 步" % [view.bench_ticks, job.remaining]
	panel._text(71, 84, 232, progress, panel.DIM)
	panel.draw_rect(Rect2(10, 89, 291, 1), Color("496076"))

	if installed or not view.bench_here:
		panel._text(10, 111, 291, "全区共用一条自动产线", panel.LIGHT, true)
		var status := "已安装，无需再消耗套件" if installed else "产线可远程操作 · 请到 01 区升级"
		panel._text(10, 136, 291, status, panel.MINT if installed else panel.GOLD, true)
		return "供电不足时加工会变慢或暂停"
	panel._icon(panel.PRODUCTS.factory_kit, 11, 122, 24)
	if not pending.is_empty():
		panel._text(10, 108, 291, "消耗 %s制造台套件 ×1 · 不可撤销" % Rules.GRADES[selected], panel.GOLD, true)
		panel._text(35, 139, 46, "可用 %d" % pending.available, panel.DIM, true, 10)
		panel._button(83, 124, 114, "确认升级", _confirm.bind(panel), true)
		panel._button(201, 124, 99, "取消", _cancel)
		return "当前批次保留进度，新批次提速"

	for grade in Rules.GRADES.size():
		var count: int = view.bench_quotes.get(_key(grade), {}).get("available", 0)
		var label := "%s ×%d" % [Rules.GRADES[grade], count]
		panel._button(10 + grade * 59, 93, 55, label, _select.bind(grade), selected == grade, count > 0)
	var quote: Dictionary = view.bench_quotes.get(_key(selected), {})
	var cost := "需制造台套件 ×1"
	if not quote.is_empty():
		cost = "消耗 %s制造台套件 ×1" % Rules.GRADES[selected]
	elif not view.bench_quotes.is_empty():
		cost = "请选择可用的品质"
	panel._text(40, 139, 158, cost, panel.GOLD if not quote.is_empty() else panel.DIM)
	panel._button(201, 124, 99, "核对升级", _review.bind(quote), true, not quote.is_empty())
	if view.bench_quotes.is_empty():
		return "制造 > 工业 · 用精密转子装配套件"
	return "仅列可用数量，品质不影响升级效果"
