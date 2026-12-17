extends "res://tests/test_trade_counter.gd"

## AS：只在隔离目录模拟历史盘档、未知子版本和未接管候选。
## AG 04547d1 原始红灯旅程：双线刚付清，未升级柜台；文件由隔离测试生成，非手工降版。
const LEGACY := "res://tests/fixtures/trade_counter_v37.json"
const DIGEST := "99cf3f25d9b906a3fef97d72ab246fd63afdf8d8e5e864a8939de47bd98bd37f"
const START := 1700000000
const Codec := preload("res://systems/progress/save_codec.gd")


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory() or not SaveManager.set_test_time(START):
		quit(1)
		return
	_legacy()
	SaveManager.use_test_directory()
	_save_cases()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if not failed and passed == 50 else 1)


func _legacy() -> void:
	var path := SaveManager.path(SaveManager.SAVE)
	if not _check("校验并只复制 AG 实走 v37 隔离档", FileAccess.get_sha256(LEGACY) == DIGEST
			and DirAccess.copy_absolute(ProjectSettings.globalize_path(LEGACY), ProjectSettings.globalize_path(path)) == OK
			and FileAccess.get_sha256(path) == DIGEST):
		return
	var before := SaveManager._read(1, SaveManager.SAVE)
	sim = Simulation.new()
	if not _check("旧档原钟双付费线不丢，零币、一套件，未经扩建不能卖", before.schema_version == 37
			and before.tick == 4781 and before.last_wall_time == START and before.world_seed == SEED
			and SaveManager.load_into(sim) and not SaveManager.recovered and JSON.parse_string(JSON.stringify(sim.snapshot().ports)) == before.ports
			and _view().lines.size() == 2 and sim.state.industry.coins == 0 and not _bin().has("trade_point")
			and sim.state.industry.products == {KIT: 1} and _price(_ask()).is_empty()):
		return
	var next := Simulation.new()
	_check("实走 v37 原样升级再读，备份字节未改", SaveManager.save(sim) and SaveManager.load_into(next)
		and not SaveManager.recovered and next.snapshot() == sim.snapshot() and sim.snapshot().schema_version >= 38
		and FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP)) == DIGEST)
	_alias_cases(next.snapshot())


## 继承真实 v37 的首区双线。错误协议必须阻止旧备份被载入并轮换掉较新的文件。
func _alias_target(row: Dictionary, where: String) -> Dictionary:
	match where:
		"bins_map":
			return row.ports.bins
		"ports_keeps":
			return row.ports.keeps
		"facilities":
			return row.facilities[0]
		"packet":
			return row.ports.lines[0].packet
		"stock":
			return row.ports.bins["0"].stock
	row["extra"] = [{"detail": [{}, {}]}]
	return row.extra[0].detail[1]


func _deny_rotation(clean: Dictionary, future: Dictionary, main: bool) -> bool:
	SaveManager.use_test_directory()
	if not _write(SaveManager.SAVE, future if main else clean) or not _write(SaveManager.BACKUP, clean if main else future):
		return false
	var before: String = SaveManager._revision(1)
	var unknown := Codec.unknown_version(future)
	var rejected := Simulation.new().restore(future)
	var loaded := SaveManager.load_into(Simulation.new())
	var continued: bool = SaveManager.prepare_continue(1, START).ok
	var saveable := Simulation.new()
	if not saveable.restore(clean).ok:
		return false
	var wrote := SaveManager.save(saveable)
	var same := not before.is_empty() and before == SaveManager._revision(1)
	if not unknown or loaded or continued or wrote or not same:
		print("ALIAS unknown=", unknown, " accepted=", rejected.ok, " loaded=", loaded,
			" continued=", continued, " wrote=", wrote, " unchanged=", same)
	return unknown and not rejected.ok and rejected.code == &"unsupported_save_version" \
		and not loaded and not continued and not wrote and same


func _alias_cases(clean: Dictionary) -> void:
	clean["saved_at"] = START
	clean["last_wall_time"] = START
	var point := {"version": 1, "built_tick": clean.tick, "kit": KIT}
	for where in ["bins_map", "ports_keeps", "facilities", "packet", "stock", "nested"]:
		var alias := clean.duplicate(true)
		_alias_target(alias, where)["trade_point"] = point.duplicate()
		var known := Simulation.new().restore(alias)
		_check("已知协议错位拒读而非未来版本：" + where, not Codec.unknown_version(alias)
			and not known.ok and known.code == &"invalid_save")
		_alias_target(alias, where)["trade_point"] = point.merged({"version": 2}, true)
		for main in [true, false]:
			_check(("主档" if main else "备份") + "错放未来柜台不能回退覆盖：" + where,
				_deny_rotation(clean, alias, main))
	var mixed := clean.duplicate(true)
	mixed.facilities[0].trade_point = point
	mixed.ports.lines[0].packet.trade_point = point.merged({"version": 2}, true)
	_check("先遇已知错位也不能掩盖未来版本", Codec.unknown_version(mixed))
	var bogus := clean.duplicate(true)
	bogus.ports.bins["00"] = bogus.ports.bins["0"]
	bogus.ports.bins.erase("0")
	bogus.ports.bins["00"].trade_point = point
	_check("非规范仓号不能挂柜", not Codec.unknown_version(bogus)
		and Simulation.new().restore(bogus).code == &"invalid_save")
	var missing := clean.duplicate(true)
	missing.ports.bins["0"].trade_point = {"kit": KIT, "built_tick": clean.tick}
	_check("柜台缺少子版本拒读，不当作未知高版本", not Codec.unknown_version(missing)
		and Simulation.new().restore(missing).code == &"invalid_save")
	var depth := {"trade_point": point}
	for i in 48:
		depth = {"layer": [depth]}
	_check("超深嵌套不能因未扫描完而放行", Codec.unknown_version(depth) and Codec.decode(depth).is_empty())
	var cycle := {}
	cycle["again"] = [cycle]
	var blocked := Codec.unknown_version(cycle) and Codec.decode(cycle).is_empty()
	cycle.clear()
	_check("循环输入有限步内安全拒绝", blocked)


func _bad(data: Dictionary, code := &"invalid_save") -> bool:
	var before := sim.snapshot()
	var result := sim.restore(data)
	return not result.ok and result.code == code and before == sim.snapshot()


func _write(name: String, data: Dictionary) -> bool:
	if not SaveManager.is_test_directory() or name not in [SaveManager.SAVE, SaveManager.BACKUP]:
		return false
	var f := FileAccess.open(SaveManager.path(name), FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "", true, true))
	f.close()
	return true


func _save_cases() -> void:
	if not _check("未扩建仓也能过真实分拣线", _prepare()):
		return
	sim.advance_to(31)
	var old := legacy_fixture_frame(sim.snapshot(), 37)
	old.last_wall_time = START
	if not _check("v37 盘档真箱六份，升级不白送柜台", _write(SaveManager.SAVE, old)
			and SaveManager.load_into(sim) and sim.snapshot().ports == old.ports and not _bin().has("trade_point")
			and _price(_ask()).is_empty()):
		return
	if not _check("升级后可耗件建柜，独立按仓记账", _cmd(_price(INSTALL)).ok and sim.snapshot().schema_version >= 38):
		return
	var raw := sim.snapshot()
	var point: Dictionary = raw.ports.bins["0"].trade_point
	_check("只存套件与建造步，不存报价、库存副本或草稿", point == {"version": 1, "kit": KIT, "built_tick": 31})
	_check("旧版本不能夹带柜台", _bad(legacy_fixture_frame(raw.duplicate(true), 37)))
	var strict := true
	for altered in [null, {}, point.merged({"kit": "factory_kit/05"}, true), point.merged({"built_tick": 32}, true),
			point.merged({"built_tick": -1}, true), point.merged({"built_tick": 0.5}, true),
			point.merged({"built_tick": false}, true), point.merged({"price": 1}, true)]:
		var invalid := raw.duplicate(true)
		invalid.ports.bins["0"].trade_point = altered
		strict = strict and _bad(invalid)
	_check("版本、品质、建造时间与精确键型逐项验证", strict)
	var aliases := true
	for key in ["", "water", "industry", "ports", "trade", "merchants", "depot"]:
		var invalid := raw.duplicate(true)
		var row: Dictionary = invalid if key.is_empty() else (invalid.depots[0] if key == "depot" else invalid[key])
		row.trade_point = point
		aliases = aliases and _bad(invalid)
	_check("根、厂商、区域水域或普通仓不能另带一份柜台", aliases)
	var future := raw.duplicate(true)
	future.ports.bins["0"].trade_point.version = 2
	_check("未来子协议不能按坏档降级", Codec.unknown_version(future) and _bad(future, &"unsupported_save_version"))
	var counterfeit := raw.duplicate(true)
	counterfeit.water.ports = raw.ports.duplicate(true)
	_check("水站不可嵌入影子分拣账", _bad(counterfeit))
	counterfeit.water.ports.bins["0"].trade_point.version = 2
	_check("错位的未来协议也不能降级覆盖", Codec.unknown_version(counterfeit)
		and _bad(counterfeit, &"unsupported_save_version"))
	var stale := _price(_ask())
	var opened := SaveManager.start_slot(1, "continue") if SaveManager.save(sim) else {"ok": false}
	if not _check("同槽保存重开复原，旧票据必须重询", opened.ok and opened.simulation.snapshot() == raw
			and not opened.simulation.submit({"type": "sorting", "payload": stale}).ok):
		return
	sim = opened.simulation
	var paused_bid := _price(_ask(4, 2))
	var pause := SaveManager.suspend(sim)
	if not _check("真实暂停租约禁止报价和执行，取消租约后恢复正常", not paused_bid.is_empty() and pause.ok
			and _price(_ask(4, 2)).is_empty() and _reject(paused_bid) and SaveManager.cancel_suspend(sim, pause.lease)
			and _price(_ask(4, 2)) == paused_bid):
		return
	var sold := _cmd(_price(_ask(4, 2)))
	var fresh := Simulation.new()
	if not _check("盘档保留余货、商会余需和币余额", sold.ok and SaveManager.save(sim) and SaveManager.load_into(fresh)
			and fresh.snapshot() == sim.snapshot() and fresh.state.industry.coins == 119
			and fresh.state.merchants.snapshot(31).stock[UNION].metal == 4 and _bin().used == 2):
		return
	var led := SaveManager.prepare_continue(1, START + 1)
	if not _check("已有真实待结算候选", led.ok):
		return
	var pending: Simulation = led.simulation
	var request := {"kind": "sorting_quote", "request": _ask()}
	var bid: Dictionary = pending.state.ports.quote(pending.state, pending.map, _ask())
	_check("未接管离线候选不能报价或借口径夹带手售", not bid.is_empty() and pending.query(request).is_empty()
		and not pending.submit({"type": "sorting", "payload": bid}).ok)
	var clean := SaveManager.prepare_continue(1, START + 1)
	if not _check("同源离线推进可以接管，不误杀正常到货", clean.ok):
		return
	var control: Simulation = clean.simulation
	# 待提交副本没有在线操作权；对照和对抗样本都用与正式离线执行器相同的步进入口。
	var online_denied: bool = control.advance_to(61).is_empty() and control.state.tick == 31
	var normal := control._advance_automation(31, 61)
	_check("正常同源离线候选通过复核，在线入口不能推进", online_denied and normal.ok
		and control.state.tick == 61 and not SaveManager._pending(clean.source, control).is_empty())
	var challenged := pending._advance_automation(31, 61)
	bid = pending.state.ports.quote(pending.state, pending.map, _ask())
	if not _check("对抗夹具：同源等时后绕过 UI 改候选收入", challenged.ok and pending.state.tick == 61
			and pending.state.ports.command(pending.state, pending.map, bid).ok):
		return
	_check("离线候选不能夹带已执行的手动售货", SaveManager._pending(led.source, pending).is_empty())
	var main := SaveManager._read(1, SaveManager.SAVE)
	var backup := SaveManager._read(1, SaveManager.BACKUP)
	future.last_wall_time = START
	for key in [SaveManager.SAVE, SaveManager.BACKUP]:
		if not _write(key, future):
			_check("隔离档案可写", false)
			return
		var digest := FileAccess.get_sha256(SaveManager.path(key))
		_check("未来柜台保护 %s，不能继续/保存覆盖" % key, not SaveManager.load_into(Simulation.new())
			and not SaveManager.prepare_continue(1, START).ok and not SaveManager.save(sim)
			and FileAccess.get_sha256(SaveManager.path(key)) == digest)
		if not _write(key, main if key == SaveManager.SAVE else backup):
			return
	var damaged := main.duplicate(true)
	damaged.ports.bins["0"].trade_point.kit = "fake"
	var rescued := Simulation.new()
	_check("已知损坏才可读取已验证的旧副本，不混账", _write(SaveManager.SAVE, damaged) and SaveManager.load_into(rescued)
		and SaveManager.recovered and rescued.snapshot().ports == raw.ports and rescued.state.industry.coins == 95)
	if not _check("已装柜台同步至第二区复原", sim.load_level(ConfigLoader.load_level_config(1, SEED)).ok
			and fresh.restore(sim.snapshot()).ok and fresh.snapshot().ports == sim.snapshot().ports):
		return
	var away := sim.snapshot()
	away.regions["1"].trade_point = point
	_check("首区回访快照也不能夹带第二份", _bad(away))
