extends RefCounted

## 首次升级只运行这一份同槽事务。旧程序只读 SAVE/BACKUP，且二者中任一可读 v43 都会拒绝旧续玩。
## 本文件不持有模拟；选择、普通轮换和手动世代归档仍在 SaveManager。
const Codec := preload("res://systems/progress/save_codec.gd")
const MAIN := "save_v1.json"
const BACK := "save_v1.bak.json"
const ARCHIVE := "previous.json"
const INTENT := "v43_upgrade.json"
const FLOOR := "v43_committed.json"
const ORIGIN_DIR := "pre_migration"
const MAGIC := "ordinary_depot_drain_43"
const SCHEMA := 43
const SWEEPER_SCHEMA := 44
const SWEEPER_INTENT := "v44_upgrade.json"
const SWEEPER_FLOOR := "v44_committed.json"
const SWEEPER_MAGIC := "land_sweeper_dispatch_44"
const FIELD_SCHEMA := 45
const FIELD_INTENT := "v45_upgrade.json"
const FIELD_FLOOR := "v45_committed.json"
const FIELD_MAGIC := "exterior_sweeper_45"
const FIELD_PREIMAGE := "pre_field_v45_"
const MAX_MARKER := 4096
const MAX_SOURCE := 64 * 1024 * 1024


static func _hex(value: Variant, length: int) -> bool:
	if not value is String or value.length() != length:
		return false
	for c in value:
		if not c in "0123456789abcdef":
			return false
	return true


static func _work(nonce: String, schema: int) -> String:
	return "v%d_stage_%s" % [schema, nonce]


static func _intent(schema: int) -> String:
	return FIELD_INTENT if schema == FIELD_SCHEMA else (SWEEPER_INTENT if schema == SWEEPER_SCHEMA else INTENT)


static func _floor(schema: int) -> String:
	return FIELD_FLOOR if schema == FIELD_SCHEMA else (SWEEPER_FLOOR if schema == SWEEPER_SCHEMA else FLOOR)


static func _magic(schema: int) -> String:
	return FIELD_MAGIC if schema == FIELD_SCHEMA else (SWEEPER_MAGIC if schema == SWEEPER_SCHEMA else MAGIC)


static func _role(dir: DirAccess, folder: String, name: String) -> String:
	if dir.is_link(name) or dir.dir_exists(name):
		return ""
	return FileAccess.get_sha256(folder.path_join(name)) if dir.file_exists(name) else "-"


static func _bytes(path: String, limit: int) -> Variant:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null
	var length := file.get_length()
	if length < 0 or length > limit:
		return null
	var result := file.get_buffer(length)
	return result if result.size() == length else null


static func _digest(bytes: PackedByteArray) -> String:
	var hash := HashingContext.new()
	if hash.start(HashingContext.HASH_SHA256) != OK or (not bytes.is_empty() and hash.update(bytes) != OK):
		return ""
	return hash.finish().hex_encode()


static func _new_bytes(dir: DirAccess, folder: String, name: String, bytes: PackedByteArray, digest: String) -> bool:
	if _role(dir, folder, name) != "-" or bytes.size() > MAX_SOURCE or _digest(bytes) != digest:
		return false
	var file := FileAccess.open(folder.path_join(name), FileAccess.WRITE)
	if file == null:
		return false
	var stored := file.store_buffer(bytes)
	file.flush()
	var error := file.get_error()
	file.close()
	return stored and error == OK and _role(dir, folder, name) == digest


static func _marker(folder: String, name: String, slot: int, schema: int) -> Dictionary:
	var bytes = _bytes(folder.path_join(name), MAX_MARKER)
	if not bytes is PackedByteArray:
		return {}
	var beacon = JSON.parse_string(bytes.get_string_from_utf8())
	if not beacon is Dictionary:
		return {}
	var keys := 8 if schema == FIELD_SCHEMA else (7 if schema == SWEEPER_SCHEMA else 6)
	if schema == FIELD_SCHEMA and beacon.has("field_protocol"):
		keys += 1
		var version = beacon.field_protocol
		if not (version is int or version is float) or version != 3:
			return {}
	if beacon.size() != keys \
			or beacon.get("magic") != _magic(schema) \
			or not (beacon.get("slot") is int or beacon.get("slot") is float) or beacon.slot != slot \
			or not _hex(beacon.get("nonce"), 32) or not _hex(beacon.get("candidate"), 64) \
			or not _hex(beacon.get("origin"), 64) or not beacon.get("roles") is Dictionary \
			or beacon.roles.size() != 3 or beacon.roles.get(MAIN) != beacon.origin \
			or beacon.origin == beacon.candidate:
		return {}
	for role in [BACK, ARCHIVE]:
		if beacon.roles.get(role) != "-" and not _hex(beacon.roles.get(role), 64):
			return {}
	var prior = beacon.get("prior_floor")
	if schema == SWEEPER_SCHEMA and prior != "-" and not _hex(prior, 64):
		return {}
	if schema == FIELD_SCHEMA:
		var floors = beacon.get("prior_floors")
		var source = beacon.get("source_schema")
		if not floors is Dictionary or floors.size() != 2 or not (source is int or source is float) \
				or not (source == 42 or source == 43 or source == 44):
			return {}
		for role in [FLOOR, SWEEPER_FLOOR]:
			var digest = floors.get(role)
			if digest != "-" and not _hex(digest, 64):
				return {}
	return beacon


static func _same_floors(dir: DirAccess, folder: String, marker: Dictionary, schema: int) -> bool:
	if schema == SWEEPER_SCHEMA:
		return _role(dir, folder, FLOOR) == marker.prior_floor
	if schema == FIELD_SCHEMA:
		for role in [FLOOR, SWEEPER_FLOOR]:
			if _role(dir, folder, role) != marker.prior_floors[role]:
				return false
	return true


## 只读；解码历史 v43 记录仍使用原路径/字段，v44 只追加独立读口。
static func state(folder: String, slot: int, schema := SCHEMA) -> Dictionary:
	if schema not in [SCHEMA, SWEEPER_SCHEMA, FIELD_SCHEMA]:
		return {"kind": &"locked"}
	var intent_name := _intent(schema)
	var floor_name := _floor(schema)
	var dir := DirAccess.open(folder)
	if dir == null:
		return {"kind": &"plain"} if not DirAccess.dir_exists_absolute(folder) else {"kind": &"locked"}
	var intent := _role(dir, folder, intent_name)
	var floor_digest := _role(dir, folder, floor_name)
	if intent.is_empty() or floor_digest.is_empty() or (intent != "-" and floor_digest != "-"):
		return {"kind": &"locked"}
	if intent == "-" and floor_digest == "-":
		return {"kind": &"plain"}
	var name := intent_name if intent != "-" else floor_name
	var marker := _marker(folder, name, slot, schema)
	if marker.is_empty() or _role(dir, folder, name) != (intent if name == intent_name else floor_digest) \
			or not _same_floors(dir, folder, marker, schema):
		return {"kind": &"locked"}
	return {"kind": &"pending" if name == intent_name else &"floor", "marker": marker,
		"digest": intent if name == intent_name else floor_digest}


static func _origin_ok(dir: DirAccess, folder: String, beacon: Dictionary) -> bool:
	if beacon.magic == FIELD_MAGIC:
		var name := FIELD_PREIMAGE + str(beacon.nonce)
		if dir.is_link(name) or not dir.dir_exists(name):
			return false
		var full_path := folder.path_join(name)
		var preimage := DirAccess.open(full_path)
		if preimage == null:
			return false
		for role in [MAIN, BACK, ARCHIVE, FLOOR, SWEEPER_FLOOR]:
			if _role(preimage, full_path, role) != beacon.roles.get(role, beacon.prior_floors.get(role)):
				return false
		return true
	if dir.is_link(ORIGIN_DIR) or not dir.dir_exists(ORIGIN_DIR):
		return false
	var path := folder.path_join(ORIGIN_DIR)
	var copies := DirAccess.open(path)
	return copies != null and _role(copies, path, str(beacon.origin) + ".json") == beacon.origin


static func _valid_candidate(dir: DirAccess, folder: String, name: String, digest: String, schema: int,
		field_protocol := 0) -> bool:
	if _role(dir, folder, name) != digest:
		return false
	var bytes = _bytes(folder.path_join(name), MAX_SOURCE)
	if not bytes is PackedByteArray or _digest(bytes) != digest:
		return false
	var parsed = JSON.parse_string(bytes.get_string_from_utf8())
	return parsed is Dictionary and parsed.get("schema_version") == schema and Codec.valid_checkpoint(parsed) \
		and (field_protocol == 0 or Codec.field_envelope_version(parsed.get("field_sweeps")) == field_protocol) \
		and not Codec.inspect_storage(parsed).is_empty()


static func _role_is(dir: DirAccess, folder: String, roles: Dictionary) -> bool:
	for role in [MAIN, BACK, ARCHIVE]:
		if _role(dir, folder, role) != roles.get(role):
			return false
	return true


## 专用回退集含旧正常主/备、原归档及已提交的 v43/v44 原标记。
## 原名用于离线人工恢复；游戏不把这个目录当第二个槽，也不在成功后改写它。
static func _preserve_field_preimage(dir: DirAccess, folder: String, marker: Dictionary) -> bool:
	var name := FIELD_PREIMAGE + str(marker.nonce)
	if (not _role_is(dir, folder, marker.roles)) or not _same_floors(dir, folder, marker, FIELD_SCHEMA) \
			or _role(dir, folder, name) != "-" or dir.make_dir(name) != OK or dir.is_link(name):
		return false
	var full_path := folder.path_join(name)
	var preimage := DirAccess.open(full_path)
	if preimage == null:
		return false
	for role in [MAIN, BACK, ARCHIVE, FLOOR, SWEEPER_FLOOR]:
		var digest: String = marker.roles.get(role, marker.prior_floors.get(role))
		if digest == "-":
			continue
		if _role(dir, folder, role) != digest:
			return false
		var bytes = _bytes(folder.path_join(role), MAX_SOURCE)
		if not bytes is PackedByteArray or not _new_bytes(preimage, full_path, role, bytes, digest):
			return false
	return _role_is(dir, folder, marker.roles) and _same_floors(dir, folder, marker, FIELD_SCHEMA) \
		and _origin_ok(dir, folder, marker)


## 只采用健康旧主，原字节须先另存。不改 previous.json / 既有完成记录。
static func begin(folder: String, slot: int, roles: Dictionary, payload: String, source_schema := 0) -> StringName:
	var parsed = JSON.parse_string(payload)
	var value = parsed.get("schema_version") if parsed is Dictionary else null
	if not (value is int or value is float) or (value != SCHEMA and value != SWEEPER_SCHEMA and value != FIELD_SCHEMA):
		return &"not_committed"
	var schema := int(value)
	var intent_name := _intent(schema)
	var dir := DirAccess.open(folder)
	if dir == null or state(folder, slot, schema).kind != &"plain" or not _role_is(dir, folder, roles) \
			or not _hex(roles.get(MAIN), 64):
		return &"not_committed"
	var nonce := Crypto.new().generate_random_bytes(16).hex_encode()
	if not _hex(nonce, 32):
		return &"not_committed"
	var candidate := payload.sha256_text()
	var beacon := {"magic": _magic(schema), "slot": slot,
		"nonce": nonce, "candidate": candidate, "origin": roles[MAIN], "roles": roles.duplicate()}
	if schema == SWEEPER_SCHEMA:
		if state(folder, slot, SCHEMA).kind not in [&"plain", &"floor"]:
			return &"not_committed"
		beacon["prior_floor"] = _role(dir, folder, FLOOR)
		if beacon.prior_floor.is_empty():
			return &"not_committed"
	if candidate == beacon.origin:
		return &"not_committed"
	if schema == FIELD_SCHEMA:
		if source_schema not in [42, 43, 44] or Codec.field_envelope_version(parsed.get("field_sweeps")) != 3 \
				or parsed.field_sweeps.jobs.size() > 1 or parsed.field_sweeps.assignments.size() != 1 \
				or Codec.inspect_storage(parsed).is_empty() \
				or state(folder, slot, SCHEMA).kind not in [&"plain", &"floor"] \
				or state(folder, slot, SWEEPER_SCHEMA).kind not in [&"plain", &"floor"]:
			return &"not_committed"
		var source = _bytes(folder.path_join(MAIN), MAX_SOURCE)
		if not source is PackedByteArray or _digest(source) != beacon.origin:
			return &"not_committed"
		var old = JSON.parse_string(source.get_string_from_utf8())
		if not old is Dictionary or old.get("schema_version") != source_schema \
				or not Codec.valid_checkpoint(old) or Codec.inspect_storage(old).is_empty():
			return &"not_committed"
		beacon.source_schema = source_schema
		beacon.field_protocol = 3
		beacon.prior_floors = {FLOOR: _role(dir, folder, FLOOR), SWEEPER_FLOOR: _role(dir, folder, SWEEPER_FLOOR)}
		if "" in beacon.prior_floors.values() or not _preserve_field_preimage(dir, folder, beacon):
			return &"not_committed"
	elif not _origin_ok(dir, folder, beacon):
		return &"not_committed"
	var sub := _work(nonce, schema)
	if _role(dir, folder, sub) != "-" or dir.make_dir(sub) != OK or dir.is_link(sub):
		return &"not_committed"
	var work_path := folder.path_join(sub)
	var work := DirAccess.open(work_path)
	if work == null:
		return &"not_committed"
	# 旧备档字节只用于前置失败回滚；成功后绝不放回两个正常槽文件名。
	if roles[BACK] != "-":
		var old_back = _bytes(folder.path_join(BACK), MAX_SOURCE)
		if not old_back is PackedByteArray or not _new_bytes(work, work_path, "old-back.json", old_back, roles[BACK]):
			return &"not_committed"
	var body := payload.to_utf8_buffer()
	if not _new_bytes(work, work_path, "new-main.json", body, candidate) \
			or not _new_bytes(work, work_path, "new-back.json", body, candidate) \
			or not _valid_candidate(work, work_path, "new-back.json", candidate, schema, int(beacon.get("field_protocol", 0))):
		return &"not_committed"
	var manifest := JSON.stringify(beacon).to_utf8_buffer()
	var manifest_digest := _digest(manifest)
	if not _new_bytes(work, work_path, "intent.json", manifest, manifest_digest) \
			or not _role_is(dir, folder, roles) or not _origin_ok(dir, folder, beacon) \
			or dir.is_link(sub) or state(folder, slot, schema).kind != &"plain" \
			or not _same_floors(dir, folder, beacon, schema) \
			or dir.rename(sub.path_join("intent.json"), intent_name) != OK:
		return &"not_committed" if state(folder, slot, schema).kind == &"plain" else &"restore_required"
	if state(folder, slot, schema).get("digest") != manifest_digest or not _role_is(dir, folder, roles) \
			or _role(work, work_path, "new-back.json") != candidate:
		return &"restore_required"
	dir.rename(sub.path_join("new-back.json"), BACK)
	return finish(folder, slot, schema)


## 恢复仅由玩家明确选继续触发。先认已核实 v43 备，再改主；未提交的阶段只补回确知被删的旧备。
static func finish(folder: String, slot: int, schema := SCHEMA) -> StringName:
	var intent_name := _intent(schema)
	var floor_name := _floor(schema)
	var current := state(folder, slot, schema)
	if current.kind != &"pending":
		return &"committed" if current.kind == &"floor" else &"restore_required"
	var beacon: Dictionary = current.marker
	var roles: Dictionary = beacon.roles
	var dir := DirAccess.open(folder)
	var sub := _work(beacon.nonce, schema)
	if dir == null or dir.is_link(sub) or not dir.dir_exists(sub) or not _origin_ok(dir, folder, beacon) \
			or _role(dir, folder, ARCHIVE) != roles[ARCHIVE]:
		return &"restore_required"
	var work_path := folder.path_join(sub)
	var work := DirAccess.open(work_path)
	if work == null:
		return &"restore_required"
	var main := _role(dir, folder, MAIN)
	var back := _role(dir, folder, BACK)
	if back == beacon.candidate:
		if main not in [beacon.origin, beacon.candidate, "-"] \
				or not _valid_candidate(dir, folder, BACK, beacon.candidate, schema,
					int(beacon.get("field_protocol", 2 if schema == FIELD_SCHEMA else 0))):
			return &"restore_required"
		if main != beacon.candidate:
			var staged := _role(work, work_path, "new-main.json")
			if staged == "-":
				var bytes = _bytes(folder.path_join(BACK), MAX_SOURCE)
				if not bytes is PackedByteArray or not _new_bytes(work, work_path, "new-main.json", bytes, beacon.candidate):
					return &"pending_finalize"
			elif staged != beacon.candidate:
				return &"restore_required"
			if state(folder, slot, schema) != current or dir.is_link(sub) or _role(dir, folder, MAIN) != main \
					or _role(dir, folder, BACK) != beacon.candidate or _role(dir, folder, ARCHIVE) != roles[ARCHIVE] \
					or _role(work, work_path, "new-main.json") != beacon.candidate:
				return &"restore_required"
			if dir.rename(sub.path_join("new-main.json"), MAIN) != OK:
				return &"pending_finalize"
		if _role(dir, folder, MAIN) != beacon.candidate or _role(dir, folder, BACK) != beacon.candidate \
				or _role(dir, folder, ARCHIVE) != roles[ARCHIVE] or state(folder, slot, schema) != current \
				or not _origin_ok(dir, folder, beacon):
			return &"restore_required"
		if dir.rename(intent_name, floor_name) != OK:
			return &"pending_finalize"
		var finalized := state(folder, slot, schema)
		return &"committed" if finalized.kind == &"floor" and finalized.digest == current.digest else &"restore_required"
	if main != beacon.origin or back not in [roles[BACK], "-"] \
			or _role(work, work_path, "new-back.json") != beacon.candidate:
		return &"restore_required"
	if back == "-" and roles[BACK] != "-":
		if _role(work, work_path, "old-back.json") != roles[BACK] or state(folder, slot, schema) != current \
				or dir.is_link(sub) or _role(dir, folder, BACK) != "-" \
				or dir.rename(sub.path_join("old-back.json"), BACK) != OK:
			return &"restore_required"
	if not _role_is(dir, folder, roles) or state(folder, slot, schema) != current or dir.remove(intent_name) != OK:
		return &"restore_required"
	return &"not_committed"
