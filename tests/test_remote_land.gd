extends SceneTree

## BS：仅合成 v40 测试槽。原生行由独立的临时目录计划造数，不能先把目的地放到 _levels。
const Codec := preload("res://systems/progress/save_codec.gd")
const Bases := preload("res://systems/world/remote_bases.gd")
const Sites := preload("res://core/refinery_sites.gd")
const Tracker := preload("res://systems/eco/planet_tracker.gd")
const SEED := 790
const RETRY := Vector3i(SEED, 2, 11)
const SOURCE := "9c6660d02192cc26f12f7659eaa025698b652d5cb6fb6eac12ef0e31b784820e"
const WORKER := "5e4b2c2c31b218eaf1306af13c0a1a578ee490fa647fb31fffafc1c44326b4e5"
const OUTPUT := "3c4cd420b5961ea63280b875186a5f241288ffa0ed1bfded981dcaace797aaf2"
const PROVIDER := "res://systems/world/remote_land.gd"
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _digest(value: Variant) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(var_to_bytes(value))
	return ctx.finish().hex_encode()


## 仅将 v42 新增且与此历史夹具一致的字段移出旧视图；旧摘要继续作为 oracle。
func _historical(data: Dictionary, schema: int, limit: int) -> Dictionary:
	var old := data.duplicate(true)
	old.schema_version = schema
	old.unlocked_level = limit
	old.erase("visited")
	old.erase("waypoints")
	old.water.erase("diving")
	return old


## JSON 重编码会改变数值尾数，不重写原文的其他任何字节。
func _v40_disk_sha(path: String) -> String:
	var raw := FileAccess.get_file_as_string(path)
	var marker := "\"schema_version\":42,"
	var data: Variant = JSON.parse_string(raw)
	if not data is Dictionary or data.get("schema_version") != 42 or raw.count(marker) != 1 \
			or raw.sha256_text() != FileAccess.get_sha256(path):
		return ""
	for profile in ["\"visited\":[1,6,12],", "\"waypoints\":[1,2,3,4,5,6,7,8,9,10,11,12],", "\"diving\":false,"]:
		if raw.count(profile) != 1:
			return ""
		raw = raw.replace(profile, "")
	return raw.replace(marker, "\"schema_version\":40,").sha256_text()


func _region(id: int, world_seed: int, resident := false) -> Dictionary:
	var land := ConfigLoader.catalog_land(id - 1, world_seed, true)
	var cfg: Dictionary = land.config
	if land.plan != null:
		cfg.terrain_rows = land.plan.materialize().terrain_rows
	var base := WorldState.new()
	base.setup(cfg)
	if resident:
		base.add_device("dev_0", base.facilities.values()[0].pos, 4)
		var d: Dictionary = base.devices.dev_0
		d.stationed = true
		d.mode = "return"
		base.device_add_cargo(d, "crushed_can", 1)
	return base.region_save()


func _records() -> Dictionary:
	if not ResourceLoader.exists(PROVIDER):
		return {}
	var script: Script = load(PROVIDER)
	return script.get("_records")


func _cold(w: WorldState) -> bool:
	var src = w.water._surface
	return src != null and src._raw.is_empty() and src._legacy.is_empty() and not src._exposed \
		and w.water._rows.is_empty() and src._wet.size() == 64 and src._bands.size() == 1180 \
		and src.get("_sampler") != null and src._sampler._mask.size() == 1024 \
		and src._sampler._cfg.is_empty() and src._sampler._lattice == null


func _rejected(sim: Simulation, bad: Dictionary) -> bool:
	var before := sim.snapshot()
	var owner := sim.state
	var remote = sim._remote
	var result := sim.restore(bad)
	return not result.ok and result.events.is_empty() and sim.snapshot() == before \
		and sim.state == owner and sim._remote == remote


func _disk() -> void:
	var home := Simulation.new()
	home.setup(ConfigLoader.load_level_config(0, SEED))
	home.state.journal.set_guide(home.state, {"world_seed": SEED, "enabled": true})
	var raw := _historical(home.snapshot(), 40, 12)  # 固定 BR 原档；正式写回须为 v42。
	raw.regions["12"] = _region(12, SEED, true)
	raw.regions["6"] = _region(6, SEED)
	raw.last_wall_time = 1700000000
	raw.saved_at = raw.last_wall_time
	var text := JSON.stringify(raw, "", true, true)
	var path := SaveManager.path(SaveManager.SAVE)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()
	print("BS source ", text.sha256_text())
	if not _check("合成槽与独立 BR 原始磁盘字节相同，读前没有目标缓存", text.sha256_text() == SOURCE
			and not ConfigLoader._levels.has(RETRY) and not ConfigLoader._levels.has(Vector3i(SEED, 2, 5))
			and _records().is_empty() and Codec._verified_regions.is_empty() and Sites._protected.is_empty()
			and Tracker._templates.is_empty() and ConfigLoader._pending_land.is_empty()):
		return
	_check("选槽确认真实可读，冷核验未提升程序远区", SaveManager.slots()[0].status == "ready"
			and not ConfigLoader._levels.has(RETRY) and not ConfigLoader._levels.has(Vector3i(SEED, 2, 5)))
	var opened := SaveManager.start_slot(1, "continue")
	if not _check("重开只启动有驻机的区域", opened.ok and opened.simulation._remote.order == ["12"]
			and opened.simulation._remote._workers.has("12")):
		return
	var sim: Simulation = opened.simulation
	var w: WorldState = sim._remote.running["12"]
	var eco: Dictionary = w.ecology.descriptor(w)
	var stamp := _digest([w.water.roads, w.water.open_land, w.water.edge_rocks, w.water._edge_water,
			w.water._blocked, w.site_features, eco, Sites._habitat(w), w.pollution.copy_baseline()])
	print("BS worker ", stamp)
	_check("实际重试盐、道路、场址、原生锚点与污染基准逐值不变", w.seed_value == 933259215
			and w.map_id == "gen_933259215" and not eco.is_empty() and stamp == WORKER)
	_check("真实驻机绑定后仍无原行、叠边行或重型生成配置", _cold(w) and not ConfigLoader._levels.has(RETRY))
	var rec: Dictionary = _records().get(RETRY, {})
	_check("收据只存一份原生阻挡，无多余地表、重型计划和景物副本", not rec.is_empty()
			and rec.plan._cfg.size() == 3 and rec.plan._lattice == null and rec.plan.matches_layout(rec.config)
			and is_same(rec.plan._cfg.blocked_cells, rec.config.blocked_cells)
			and not is_same(rec.config.blocked_cells, w.water._blocked) and rec.plan != w.water._surface._sampler
			and not rec.config.has("terrain_rows") and not rec.config.has("decorations") and rec.profile == eco)
	var first := sim.advance_to(1)
	var f: Dictionary = w.facilities.values()[0]
	_check("第 1 步真实返航上料一次，尚余 59 步", first.size() == 1 and first[0].type == &"device_deposit"
			and first[0].payload.level_id == 12 and w.devices.dev_0.cargo_used == 0 and f.job.remaining == 59)
	if not _check("第 59 步仍未产出，走正式写盘校验", sim.advance_to(59).is_empty() and f.job.remaining == 1
			and f.output.is_empty() and SaveManager.save(sim) and FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP)) == SOURCE):
		return
	var same := SaveManager.start_slot(1, "continue")
	if not _check("重挂恢复正确余量，与上一世界独立", same.ok and same.simulation != sim
			and same.simulation._remote.running["12"] != w and same.simulation._remote.running["12"].facilities.values()[0].job.remaining == 1):
		return
	var next: Simulation = same.simulation
	var live: WorldState = next._remote.running["12"]
	var events := next.advance_to(61)
	var current := next.snapshot()
	var v40_snapshot := _historical(current, 40, 12)
	var historical_disk := _v40_disk_sha(path)
	var output := _digest([first, events, JSON.stringify(v40_snapshot, "", true, true), historical_disk])
	print("BS output ", output)
	_check("60 步仅产一份金属，v42 状态和原文的 v40 投影与 BR 完全一致", events.size() == 1
			and events[0].type == &"batch_completed" and events[0].tick == 60 and events[0].payload.level_id == 12
			and events[0].payload.materials == {"metal": 1} and is_same(current.schema_version, 42)
			and not historical_disk.is_empty() and output == OUTPUT)
	_check("写回再开没有顺带发布完整图，驻机局部源互不别名", _cold(live) and _cold(w)
			and live.water._surface != w.water._surface and live.water._surface._sampler != w.water._surface._sampler
			and not ConfigLoader._levels.has(RETRY))
	var unchanged := FileAccess.get_sha256(path)
	var wrapped := Bases.new(Simulation, SEED + 4294967296)
	_check("不许超界世界种子截断后借用同号缓存", not wrapped.ensure("12", raw.regions)
			and wrapped.running.is_empty() and wrapped._workers.is_empty())
	var bad := raw.duplicate(true)
	bad.regions["12"].seed += 1
	_check("静态来源已热仍拒绝错盐", _rejected(next, bad))
	bad = raw.duplicate(true)
	bad.regions["12"].waste[0].x += 1
	_check("静态来源已热仍拒绝错位废品", _rejected(next, bad))
	bad = raw.duplicate(true)
	bad.regions["6"].residents = raw.regions["12"].residents.duplicate(true)
	_check("热行不能重复登记同一驻机", _rejected(next, bad))
	bad = raw.duplicate(true)
	bad.ecology.plots["12"] = {"tick": 0, "populations": {}}
	_check("行不变但全局生态不同仍复核，失败不覆盖磁盘", _rejected(next, bad) and FileAccess.get_sha256(path) == unchanged)
	var legacy := w.water.rows
	var original := _digest(legacy)
	legacy[26][8] = "w"
	w.water._blocked.clear()
	w.ecology._land_info.clear()
	var again := Simulation.new()
	if not _check("显式兼容行和局部可变状态不能污染后续重挂", again.restore(raw).ok
			and live.water.glyph_at(8, 26) == "#" and not live.water._blocked.is_empty()
			and _digest(again._remote.running["12"].water.rows) == original):
		return
	var copy: WorldState = again._remote.running["12"]
	_check("重挂的原生底物与阻挡不来自已修改的前一世界", not copy.water._blocked.is_empty()
			and copy.ecology.descriptor(copy) == eco and w.water.glyph_at(8, 26) == "w")


func _filter_only() -> void:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	# v41 的确有 13 区区域行，可验证其真实静态锚点和新治理字段，不伪造到访。
	var raw := _historical(sim.snapshot(), 41, 13)
	raw.regions["13"] = _region(13, SEED)
	raw.industry.discovered.filter = true
	if not _check("治理夹具先只校验空闲区行", sim.restore(raw).ok and Codec._verified_regions.has("13")):
		return
	raw.remediation.sites["13"] = "filter/0"
	_check("区域行相同而全局新增治理，仍核原始唯一站与区域身份", sim.restore(raw).ok
			and sim.state.remediation.installed_for(13) and sim._remote.running.is_empty())
	_check("滤芯核验不因取原生身份强制热图", not ConfigLoader._levels.has(Vector3i(SEED, 2, 12)))
	raw.regions["13"].facilities[0].id = "wrong"
	_check("静态身份不能替换本次真实处理场", _rejected(sim, raw))


func _caps() -> void:
	var entry := _region(16, 38157, true)
	var key := Vector3i(38157, 2, 15)
	var projected := ConfigLoader.preview_land(15, 38157)
	ConfigLoader.preview_land(17, 38157)
	var pending := ConfigLoader._pending_land.duplicate(true)
	var old_page: Array = pending[key].plan.page(Vector2i(1, 3))
	projected.plan._mask.fill(0)
	projected.config.wastes.clear()
	var bases := Bases.new(Simulation, 38157)
	var bad := entry.duplicate(true)
	bad.facilities[0].input_limit += 1
	_check("首次尝试坏动态账不发布远区或驻机", not bases.ensure("16", {"16": bad})
			and bases.running.is_empty() and bases._workers.is_empty() and bases.order.is_empty())
	if not _check("重试合法原文可唤醒，不采信已改的预览", bases.ensure("16", {"16": entry})
			and bases.running["16"].seed_value == 499318906 and bases.running["16"].ecology._industrial):
		return
	var kept: WorldState = bases.running["16"]
	_check("重建不提升或淘汰两个待过界邻图", ConfigLoader._pending_land.keys() == pending.keys()
			and ConfigLoader._pending_land == pending and pending[key].plan.page(Vector2i(1, 3)) == old_page
			and _cold(kept) and not ConfigLoader._levels.has(key))
	var local := kept.remediation.view(kept)
	_check("驻机城市单独查询治理资格也不会拉起整图", local.supported and local.regulated and not ConfigLoader._levels.has(key))
	var valid := true
	var samples := {}
	var plans := {}
	# 三个独立世界重开同一批合法区域，按计划实例而不是键数量辨认重算。
	for world_seed in [2024, 0, 2147483647]:
		var b := Bases.new(Simulation, world_seed)
		for id in range(4, 21):
			var token := Vector3i(world_seed, ConfigLoader.generator_version(world_seed), id - 1)
			var region := _region(id, world_seed)
			samples[token] = region
			valid = b.ensure(str(id), {str(id): region}) and _cold(b.running[str(id)]) \
					and not ConfigLoader._levels.has(token) and _records().size() <= 51 and valid
			if _records().has(token):
				plans[token] = _records()[token].plan.get_instance_id()
			b.release(str(id))
		if samples.size() == 34:
			_check("两世界完整远区可共存，未加载完整图", valid and _records().has_all(samples.keys()))
	_check("三世界只保留最近 51 项真实访问，旧种子已淘汰", valid and _records().keys() == samples.keys()
			and not _records().has(RETRY) and not _records().has(key))
	var warm := true
	for token in samples:
		var b := Bases.new(Simulation, token.x)
		var id := str(token.z + 1)
		warm = b.ensure(id, {id: samples[token]}) and _cold(b.running[id]) and not ConfigLoader._levels.has(token) \
				and _records().has(token) and _records()[token].plan.get_instance_id() == plans.get(token) and warm
		b.release(id)
	_check("三世界复扫 51 项都复用原计划，未重算或提升", warm and plans.size() == 51)
	var recent := Vector3i(2024, 1, 3)
	var refresh := Bases.new(Simulation, 2024)
	_check("重复访问将最旧键移到末尾", refresh.ensure("4", {"4": samples[recent]})
			and _records().has(recent) and _records().keys().back() == recent \
			and _records()[recent].plan.get_instance_id() == plans.get(recent))
	refresh.release("4")
	_check("旧世界在收据淘汰后仍能读原城市地表", hash(kept.water.rows) == 2330241857)
	bases.release("16")
	_check("淘汰后回退到权威布局，而非旧工作实例", bases.ensure("16", {"16": entry})
			and bases.running["16"] != kept and _cold(bases.running["16"]) and _records().has(key))
	_check("第四世界挤出未刷新的一项，不按世界无限扩容", _records().size() == 51
			and _records().has(recent) and not _records().has(Vector3i(2024, 1, 4)) and _records().keys().back() == key)
	bases.release("16")
	var cfg := ConfigLoader.load_level_config(15, 38157)
	_check("正式图提升后仍走 BR 热路，不继续复用旧收据", bases.ensure("16", {"16": entry})
			and bases.running["16"].water._surface._raw == cfg.terrain_rows
			and hash(bases.running["16"].water.rows) == 2330241857 and not _records().has(key))


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_disk()
	_filter_only()
	_caps()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
