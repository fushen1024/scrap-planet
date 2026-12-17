extends "res://tests/test_seed_journey.gd"

## BTb1：冷启动前只为合成测试槽临时展开，不借用 Loader 的正式地图。
## 字节由独立 BS 进程逐槽 Simulation.setup + SaveManager.save 冻结。
const Codec := preload("res://systems/progress/save_codec.gd")
const Land := preload("res://systems/world/remote_land.gd")
const NOW := 1700000000
const BS_AUTOSAVE_TICK := 138
const FOUR := Vector3i(38157, 2, 3)
const RETRY := Vector3i(790, 2, 11)
const CITY := Vector3i(38157, 2, 15)
const PRIOR := Vector3i(0, 2, 5)
const INPUTS := {
	FOUR: "533feec31792a786ba6abad0d4a37c90a152e44aeae8bc9600c13a0b0d3b30e9",
	RETRY: "a07a978af679aa9becff1a3f26ad9ef968ff74c1b588079b4d5657a5b280726d",
	CITY: "13d69e0ce9b876b48b5063b6a941f1018c76db46b3651b8db03b158855c115ef",
	PRIOR: "59a566785e53a780563c986257bc4d099549b0f7c9a72745462691c67973cde6",
}
var _sources := {}


func _text(data: Dictionary) -> String:
	return JSON.stringify(data, "", true, true)


## 旧版 BS 哈希不变；只去掉 v42 的根探索字段和主动潜水标志。
func _v40_digest(data: Dictionary) -> String:
	if not is_same(data.get("schema_version"), 42):
		return ""
	var prior := data.duplicate(true)
	_legacy_profile(prior)
	return _text(prior).sha256_text()


func _legacy_profile(raw: Dictionary) -> void:
	raw.schema_version = 40
	raw.erase("visited")
	raw.erase("waypoints")
	raw.water.erase("diving")


func _fixture(key: Vector3i) -> Dictionary:
	var layout := ConfigLoader.catalog_land(key.z, key.x, true)
	var cfg: Dictionary = layout.config
	cfg.terrain_rows = layout.plan.materialize().terrain_rows
	var sim := Simulation.new()
	sim.state.setup(cfg)
	var raw := sim.snapshot()
	_legacy_profile(raw)  # 独立 BS 历史夹具，不是当前写档的版本。
	raw.unlocked_level = cfg.level_id
	raw.saved_at = NOW
	raw.last_wall_time = NOW
	return raw


func _write(slot: int, name: String, data: Dictionary) -> void:
	var path := SaveManager._file(slot, name)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(_text(data))
	file.close()


func _cold(key: Vector3i) -> bool:
	return not ConfigLoader._levels.has(key)


func _picker() -> bool:
	var identical := true
	for key: Vector3i in INPUTS:
		var raw := _fixture(key)
		_sources[key] = raw
		identical = _text(raw).sha256_text() == INPUTS[key] and identical
	if not _check("四份合成槽与独立 BS 真存盘逐字节一致，当前图和收据都冷", identical
			and INPUTS.keys().all(_cold) and Land._records.is_empty() and ConfigLoader._pending_land.is_empty()):
		return false
	_write(1, SaveManager.SAVE, _sources[FOUR])
	var bad: Dictionary = _sources[RETRY].duplicate(true)
	bad.seed += 1
	_write(2, SaveManager.SAVE, bad)
	_write(2, SaveManager.BACKUP, _sources[RETRY])
	_write(3, SaveManager.SAVE, _sources[CITY])
	_write(3, SaveManager.PREVIOUS, _sources[PRIOR])
	var generation := SaveManager.current_generation()
	_boot()
	var rows: Array = game._slots._rows
	if not _check("真实槽窗区分主档、错盐后回退的重试图和前代，未激活任何世界",
			game._slots.visible and rows.size() == 3 and rows[0].status == "ready" and rows[0].level_id == 4
			and rows[0].remaining == 78 and rows[1].status == "backup" and rows[1].level_id == 12
			and rows[1].world_seed == 790 and rows[2].status == "ready" and rows[2].level_id == 16
			and rows[2].previous.world_seed == 0 and rows[2].previous.level_id == 6
			and generation == SaveManager.current_generation() and SaveManager._active_owner == 0):
		return false
	_check("一览主、备和前代不发布四张当前程序区整图", INPUTS.keys().all(_cold))
	var stamps := {}
	for key in Land._records:
		stamps[key] = Land._records[key].plan.get_instance_id()
	game._slots.open(false)
	var stable := stamps.size() == 4
	for key in stamps:
		stable = Land._records.has(key) and stamps[key] == Land._records[key].plan.get_instance_id() and stable
	_check("再次打开未重建四份静态布局，行摘要及主档原文不变", stable and INPUTS.keys().all(_cold)
			and game._slots._rows == rows and FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)) == INPUTS[FOUR])
	return true


func _invalid() -> void:
	var main: Dictionary = _sources[CITY]
	var wrong := main.duplicate(true)
	wrong.robot.x = -40
	_write(3, SaveManager.SAVE, wrong)
	_check("热收据仍逐次检查主角站位，不能误读前代为主档", SaveManager.slots()[2].status == "damaged")
	wrong = main.duplicate(true)
	wrong.waste[0].x += 1
	_write(3, SaveManager.SAVE, wrong)
	_check("相同世界与真实盐也拒绝错位原生废品", SaveManager.slots()[2].status == "damaged")
	_write(3, SaveManager.SAVE, main)
	_write(3, SaveManager.PREVIOUS, wrong)
	var locked: Dictionary = SaveManager.slots()[2]
	_check("坏前代仅锁手动替换与恢复，不影响可读主档", locked.status == "ready"
			and locked.archive_locked and locked.previous.is_empty() and not SaveManager.start_slot(3, "replace").ok)
	_write(3, SaveManager.PREVIOUS, _sources[PRIOR])
	_write(3, SaveManager.BACKUP, {"schema_version": SaveManager.Migration.SWEEPER_SCHEMA + 1})
	_check("未来备份即便无水位也保护整槽，拒绝继续", SaveManager.slots()[2].status == "future"
			and not SaveManager.start_slot(3, "continue").ok)
	_write(3, SaveManager.BACKUP, _sources[PRIOR])
	_check("主优先于有效备，复核和拒绝都不热图", SaveManager.slots()[2].level_id == 16
			and INPUTS.keys().all(_cold) and SaveManager._active_owner == 0)


func _live(sim: Simulation, key: Vector3i) -> bool:
	var water := sim.state.water
	var src = water._surface
	return _cold(key) and src != null and src._sampler != null and water._remote_key == key \
			and src._raw.is_empty() and src._legacy.is_empty() and not src._exposed and water._rows.is_empty() \
			and src._wet.size() == 64 and src._bands.size() == 1180 and src._sampler._mask.size() == 1024 \
			and src._sampler._cfg.is_empty() and src._sampler._lattice == null


func _activate() -> bool:
	_tap(game._slots.slot_rect(1))
	if not _check("触摸继续走真实候选激活，选中第四区", not game._slots.visible
			and SaveManager.active_slot == 1 and game.sim.state.level_id == 4
			and SaveManager._active_owner == game.sim.get_instance_id() and not SaveManager.recovered):
		return false
	var sim := game.sim
	var view := game._world_view
	var mini := game._hud._terrain_mini
	var chunk := view._terrain_chunk(Vector2i(4, 7))
	_check("继续后首张材质页、缩略图与整份初始快照完整", chunk.surfaces.size() == 64
			and chunk.surfaces[0] != null and hash(mini) == 3619794378
			and _v40_digest(sim.snapshot()) == "689444797758d105c876f1f85dd22ddc6413fa1080fb0e5ba14ef47a28687f20")
	_check("活动地表与正式视图同代，不借用未访投影或整图", _live(sim, FOUR)
			and is_same(view._surface, sim.state.water._surface) and not view.paged_terrain
			and view._dense_rows.is_empty() and not view._world_config.has("terrain_rows")
			and view._world_config.seed == 1803844358 and view._world_config.wastes.size() == 78
			and not view._scenery.is_empty() and not view._world_config.decorations.is_empty())
	_check("未选的备份、主档与前代仍然不进整图缓存", _cold(RETRY) and _cold(CITY) and _cold(PRIOR))
	return true


func _autosave() -> void:
	var sim := game.sim
	var water := sim.state.water
	var src = water._surface
	var path := SaveManager.path(SaveManager.SAVE)
	var backup := SaveManager.path(SaveManager.BACKUP)
	if not _check("实走吸附令场景安排延迟写盘", _pick_nearest() and sim.state.used_capacity() > 0
			and game._save_timer > 0 and SaveManager._writes.is_empty()):
		return
	# 模拟缓存压力：只读不同世界的手绘区，不能直接 clear/erase。
	for i in ConfigLoader.MAX_CACHED_LEVELS:
		ConfigLoader.load_level_config(0, 100000 + i)
	if not _check("正式读取施加 FIFO 压力；活动视图和定时器都还在", _cold(FOUR)
			and is_same(game._world_view._surface, src) and game._save_timer > 0):
		return
	# 本组对照的是 BS 的固定到期帧，不是后来允许提前的可选保存。
	# 保留实采触发的原计时器和逐帧推进，只禁用本次写盘的抢跑资格。
	game._flexible_save = false
	SaveManager.set_test_time(NOW + 1)
	var early_write := false
	for i in 120:
		if sim.state.tick >= BS_AUTOSAVE_TICK:
			break
		_step(Vector2.ZERO)
		early_write = early_write or (sim.state.tick < BS_AUTOSAVE_TICK and not SaveManager._writes.is_empty())
	var writes_at_deadline := int(SaveManager._writes.get(1, 0))
	var expected := sim.snapshot()
	expected.saved_at = NOW + 1
	expected.last_wall_time = NOW + 1
	var digest := _text(expected).sha256_text()
	_step(Vector2.ZERO)
	print("BTb1 saved=", digest, " tick=", expected.tick, " used=", sim.state.used_capacity())
	_check("到期帧载货与 BS 同步，v40 投影严格匹配旧档",
			expected.tick == BS_AUTOSAVE_TICK and sim.state.used_capacity() == 2
			and _v40_digest(expected) == "f3a0cce126a244e8deec5df3260a1ab29d7b48aa9082df258059ed602634137b")
	var saved := SaveManager._read(1, SaveManager.SAVE)
	_check("真实倒计时只在到期帧落盘一次，v42 主档与快照相等，备份为 v40 原主档",
			not early_write and writes_at_deadline == 1 and SaveManager._writes.get(1) == 1
			and saved.get("schema_version") == 42 and saved.get("tick") == BS_AUTOSAVE_TICK
			and FileAccess.get_sha256(path) == digest and FileAccess.get_sha256(backup) == INPUTS[FOUR])
	_check("暂存复核不升整图或替换已在运行的世界、地表和水路", _live(sim, FOUR)
			and sim == game.sim and water == sim.state.water and src == water._surface and not src._exposed)
	var cap: int = sim.state.cargo_capacity
	sim.state.cargo_capacity += 1
	var denied := not SaveManager.save(sim)
	sim.state.cargo_capacity = cap
	_check("伪容量即使有同键收据也不能通过暂存复核或覆盖主备", denied and SaveManager._writes.get(1) == 1
			and FileAccess.get_sha256(path) == digest and FileAccess.get_sha256(backup) == INPUTS[FOUR])
	_check("失败的暂存复核同样不展开当前地图", _cold(FOUR))
	var retry := sim.snapshot()
	retry.saved_at = NOW + 1
	retry.last_wall_time = NOW + 1
	var stamp := _text(retry).sha256_text()
	_check("合法重试只再写一次，两份 v42 原文字节都不漂移", is_same(retry.schema_version, 42) and SaveManager.save(sim)
			and SaveManager._writes.get(1) == 2 and FileAccess.get_sha256(path) == stamp
			and FileAccess.get_sha256(backup) == digest)
	var reopened := SaveManager.start_slot(1, "continue")
	_check("管理器正式重开不重放或重载，旧现场仍有独立地表", reopened.ok and _live(sim, FOUR)
			and _live(reopened.simulation, FOUR) and reopened.simulation.state.water._surface != src
			and reopened.simulation.snapshot() == sim.snapshot())
	_check("旧会话迟到保存仍然拒绝", not SaveManager.save(sim) and FileAccess.get_sha256(path) == stamp)


func _views() -> void:
	# 先按 BS 远区途径剥离景物，再给同一张图签发正式会话。
	var key := Vector3i(2024, 1, 14)
	var raw := _fixture(key)
	var remote := WorldState.new()
	var cfg := Land.prepare(remote, key.z + 1, key.x)
	Land.habitat(remote)
	if not _check("官方驻机事实没有长期保留装饰", not cfg.is_empty() and _cold(key)
			and Land._records.has(key) and not Land._records[key].config.has("decorations")):
		return
	var witness: int = Land._records[key].plan.get_instance_id()
	var art: Dictionary = ConfigLoader.catalog_land(key.z, key.x, true).config
	_write(3, SaveManager.SAVE, raw)
	var first := SaveManager.start_slot(3, "continue")
	if not _check("可继续同名已访区域", first.ok):
		return
	game._start_session(first.simulation)
	var before := game._world_view._world_config
	_check("已剥离景物仅按同核补齐原景，不重抽盐、地形或机位", _live(game.sim, key)
			and Land._records.has(key) and witness == Land._records[key].plan.get_instance_id() and before == art)
	var prior := game.sim
	var issued := {}
	var valid := true
	# 保持同一份前代，另以不同世界的独立合法当前区替入槽 3。
	for i in 7:
		var token := Vector3i(50100 + i, 2, 11)
		var current := _fixture(token)
		_write(3, SaveManager.SAVE, current)
		var row: Dictionary = SaveManager.slots()[2]
		issued[token] = true
		var visuals: Variant = (Land as Script).get("_visuals")
		var item: Dictionary = Land._records.get(token, {})
		valid = valid and row.status == "ready" and row.world_seed == token.x and _cold(token) \
				and visuals is Dictionary and visuals.size() <= 6 and visuals.has(token) \
				and not visuals[token].has("plan") and not visuals[token].has("terrain_rows") \
				and not visuals[token].has("wastes") and not visuals[token].has("blocked_cells") \
				and item.has("plan") and item.plan._cfg.size() == 3 and item.plan._lattice == null
	var visible: Variant = (Land as Script).get("_visuals")
	_check("六份显示差集上限不带第二份地图，旧会话不因显示淘汰而失效",
			valid and visible is Dictionary and visible.size() == 6 and not visible.has(key)
			and not visible.has(issued.keys()[0]) and _live(prior, key) and before == art)
	before.decorations.clear()
	before.wastes.clear()
	_write(3, SaveManager.SAVE, raw)
	var again := SaveManager.start_slot(3, "continue")
	if not _check("可重新进入被逐出的显示区", again.ok):
		return
	game._start_session(again.simulation)
	_check("旧现场修改和淘汰都不污染后续同代景物、物资和地表",
			_live(game.sim, key) and game._world_view._world_config == art and _live(prior, key)
			and Land._records.has(key) and witness == Land._records[key].plan.get_instance_id())
	var legacy := game._world_view._terrain_rows
	_check("现场首次显式叠边与水路同代，旧世界和驻机仍独立",
			is_same(legacy, game.sim.state.water.rows) and legacy.size() == 64
			and _live(prior, key) and not remote.water._surface._exposed)
	legacy[5] = ""
	var original := game.world_config
	var decoded := Codec.decode(raw)
	_check("显式原图与正式解码键序匹配、正确同代复用、和叠边互相独立", not _cold(key)
			and original == decoded.config and original.keys() == decoded.config.keys()
			and original.terrain_rows[5].length() == 64 and is_same(original, game.world_config)
			and is_same(original, game._world_view._world_config) and decoded.world != game.sim.state)


func _archive() -> void:
	# 另一份父版合法当前图，同时占用尚待过界的两个邻区名额。
	var key := Vector3i(2147483647, 2, 19)
	var raw := _fixture(key)
	var digest := "853be9e37ae9af12322e78cbfd86b22feff525274930da7c63fc9145b91cbce0"
	if not _check("前代夹具等于 BS 原档，替换前未预热真实布局", _text(raw).sha256_text() == digest
			and _cold(key) and not Land._records.has(key)):
		return
	_write(3, SaveManager.SAVE, raw)
	var projected := ConfigLoader.preview_land(key.z, key.x)
	ConfigLoader.preview_land(14, 2024)
	var pending := ConfigLoader._pending_land.duplicate(true)
	var page: Array = pending[key].plan.page(Vector2i(2, 3))
	projected.config.wastes.clear()
	projected.plan._mask.fill(0)
	var replaced := SaveManager.start_slot(3, "replace")
	if not _check("手动替换仍保留有效旧主档原文，不采信污染的投影", replaced.ok
			and replaced.simulation.state.level_id == 1 and SaveManager.active_slot == 3
			and FileAccess.get_sha256(SaveManager.path(SaveManager.PREVIOUS)) == digest):
		return
	_check("旧档暂存和归档复核不热原图，也不提升或替换候选", _cold(key)
			and ConfigLoader._pending_land.keys() == pending.keys() and ConfigLoader._pending_land == pending
			and pending[key].plan.page(Vector2i(2, 3)) == page)
	var restored := SaveManager.start_slot(3, "restore")
	_check("归档恢复不挪用两个邻图名额，借用时也不接受外部修改", restored.ok and _live(restored.simulation, key)
			and ConfigLoader._pending_land.keys() == pending.keys() and ConfigLoader._pending_land == pending
			and restored.simulation.state.seed_value == 986026304 and restored.simulation.state.wastes.size() == raw.waste.size())
	var fallback := SaveManager.start_slot(2, "continue")
	_check("坏主档真实继续选中备份，保留原四次重试地形", fallback.ok and SaveManager.recovered
			and _live(fallback.simulation, RETRY) and fallback.simulation.state.seed_value == 933259215
			and hash(fallback.simulation.state.water.rows) == 4162774958)
	var retry := Codec.decode(_sources[RETRY])
	_check("独立公开配置保留重试原图和相应叠边的两份摘要", not retry.is_empty()
			and hash(retry.config.terrain_rows) == 1389381483 and hash(retry.world.water.rows) == 4162774958)
	var public := Simulation.new()
	_check("外部 Simulation.restore 沿用原完整当前配置", public.restore(_sources[FOUR]).ok and not _cold(FOUR)
			and hash(public.state.water._surface._raw) == 1565703628 and hash(public.state.water.rows) == 3447987579)
	var direct := Codec.decode(_sources[PRIOR])
	_check("未经过 Manager 的公开解码仍返回完整正式配置", direct.has("freight") and not _cold(PRIOR)
			and hash(direct.config.terrain_rows) == 3511577470 and direct.world.water._surface._raw == direct.config.terrain_rows)


func _run() -> void:
	if _check("仅独立测试目录", SaveManager.is_test_directory()) and _picker():
		_invalid()
		if _activate():
			_autosave()
			_views()
			_archive()
	if game != null:
		game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
