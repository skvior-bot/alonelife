extends Node

# 当前存档格式版本
const SAVE_VERSION: int = 2

# V1 存档的固定数据字段
const V1_FIELDS: Array[String] = [
	"day",
	"time_hour",
	"time_minu",
	"money",
	"stamina",
	"inspiration",
	"week",
	"time_period",
	"player_name"
]

# V2 新增的游戏流程字段
const V2_FLOW_FIELDS: Array[String] = [
	"game_phase",
	"story_step",
	"resume_point",
	"hundred_day_start"
]

# UNKNOWN 表示无法确认兼容性，IO_ERROR 表示无法判断磁盘内容。
enum State { MISSING, FILE, VALID, CORRUPT, UNKNOWN, IO_ERROR }

var save_data: SaveData = SaveData.new()
var last_load_source := ""

# JSON.parse 将数字读成 float。按原整数字面量还原 int64，并识别重复键。
# 仅接受当前写入器能生成的平铺字段，保留其他表示的原件供兼容处理。
var _pair := RegEx.create_from_string(r'\s*("(?:\\.|[^"\\])*")\s*:\s*("(?:\\.|[^"\\])*"|[^,}\s]+)\s*([,}])')


func _get_save_path(slot: int, is_auto: bool = false) -> String:
	if slot < 1 or slot > 5:
		return ""
		
	var prefix := "auto_save_data_" if is_auto else "save_data_"
	return "user://%s%d.json" % [prefix, slot]

# 供菜单判断槽位占用。读、写、删分别验证文件；未知文件也占用槽位。
func has_save(slot: int, is_auto: bool = false) -> bool:
	var path := _get_save_path(slot, is_auto)
	if path.is_empty():
		return false
		
	return _entry(path) != State.MISSING or _entry(path + ".bak") != State.MISSING

# 只有能枚举父目录、且目录里确实没有该名字，才判定为缺失。
func _entry(path: String) -> State:
	var dir := DirAccess.open(path.get_base_dir())
	if dir == null:
		return State.IO_ERROR
		
	var name_only := path.get_file()
	if dir.is_link(name_only) or dir.dir_exists(name_only):
		return State.IO_ERROR
		
	if dir.file_exists(name_only):
		return State.FILE
		
	if dir.list_dir_begin() != OK:
		return State.IO_ERROR
		
	var entry := dir.get_next()
	while not entry.is_empty():
		if entry == name_only:
			dir.list_dir_end()
			return State.IO_ERROR
			
		entry = dir.get_next()
	dir.list_dir_end()
	return State.MISSING

# 仅识别当前写出的完整平铺对象。浮点精度或结构有疑义时保留原件。
func _decode(bytes: PackedByteArray) -> Dictionary:
	var text := bytes.get_string_from_utf8()
	if text.to_utf8_buffer() != bytes:
		return {"state": State.CORRUPT}
		
	var parser := JSON.new()
	if parser.parse(text) != OK:
		return {"state": State.CORRUPT}
		
	if not parser.data is Dictionary:
		return {"state": State.UNKNOWN}
		
	var fields: Dictionary = parser.data
	
	# 保留现有的平铺数据校验
	for value in fields.values():
		if typeof(value) in [TYPE_ARRAY, TYPE_DICTIONARY]:
			return {"state": State.UNKNOWN}
			
	if not _read_flat_fields(text.strip_edges(), fields):
		return {"state": State.UNKNOWN}
		
	# 无版本号的旧档按 V1 处理，未知版本保留原件。
	var version: Variant = fields.get("save_version", 1)
	if typeof(version) != TYPE_INT or version not in [1, SAVE_VERSION]:
		return {"state": State.UNKNOWN}
	fields.erase("save_version")
	
	var expected_fields := V1_FIELDS.duplicate()
	if version == SAVE_VERSION:
		expected_fields.append_array(V2_FLOW_FIELDS)
	if fields.size() != expected_fields.size() or not fields.has_all(expected_fields):
		return {"state": State.UNKNOWN}
		
	# V1 没有剧情记录，只在内存中补齐字段，不推断剧情进度。
	if version == 1:
		fields["game_phase"] = "unknown"
		fields["story_step"] = "unknown"
		fields["resume_point"] = "unknown"
		fields["hundred_day_start"] = 0

	var candidate := SaveData.new()
	if not candidate.apply_dict(fields):
		return {"state": State.CORRUPT}
		
	return {"state": State.VALID, "data": candidate.to_dict(), "bytes": bytes}

func _read_flat_fields(text: String, fields: Dictionary) -> bool:
	var seen := {}
	var cursor := 1
	while cursor < text.length():
		var pair := _pair.search(text, cursor)
		if pair == null or pair.get_start() != cursor:
			return false
			
		var key: Variant = JSON.parse_string(pair.get_string(1))
		if not fields.has(key) or seen.has(key):
			return false
			
		seen[key] = true
		var token := pair.get_string(2)
		if typeof(fields[key]) in [TYPE_INT, TYPE_FLOAT]:
			if not token.is_valid_int():
				return false
				
			var value := token.to_int()
			if str(value) != token and token != "-0":
				return false
				
			fields[key] = value
		cursor = pair.get_end()
		if pair.get_string(3) == "}":
			return cursor == text.length() and seen.size() == fields.size()
			
	return false

func _inspect(path: String) -> Dictionary:
	var state := _entry(path)
	if state != State.FILE:
		return {"state": state}
		
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"state": State.IO_ERROR}
		
	var length := file.get_length()
	var bytes := file.get_buffer(length)
	var error := file.get_error()
	
	file.close()
	
	if bytes.size() != length or error not in [OK, ERR_FILE_EOF]:
		return {"state": State.IO_ERROR}
		
	return _decode(bytes)

func _matches(path: String, bytes: PackedByteArray) -> bool:
	var readback := _inspect(path)
	return readback.state == State.VALID and readback.bytes == bytes

func _write_verified(path: String, bytes: PackedByteArray) -> bool:
	if _entry(path) != State.MISSING:
		return false
		
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
		
	var written := file.store_buffer(bytes)
	file.flush()
	
	var error := file.get_error()
	file.close()
	
	return written and error == OK and _matches(path, bytes)

func _replace_verified(source: String, target: String, bytes: PackedByteArray) -> bool:
	var error := DirAccess.rename_absolute(source, target)
	return error == OK and _matches(target, bytes)

# 独占创建同槽锁目录；异常退出留下的锁只阻止写和删，仍可读档。
func _lock(path: String) -> bool:
	if DirAccess.make_dir_absolute(path + ".lock") == OK:
		return true
		
	push_warning("槽位忙或写锁不可用：" + path)
	return false

func _unlock(path: String) -> void:
	if DirAccess.remove_absolute(path + ".lock") != OK:
		push_warning("请检查槽位写锁：" + path)

func _save_game(slot: int) -> bool:
	var path := _get_save_path(slot)
	if path.is_empty():
		return false
		
	var fields := save_data.to_dict()
	
	# 创建用于写入磁盘的字典
	var disk_fields := fields.duplicate()
	disk_fields["save_version"] = SAVE_VERSION
	
	var bytes := JSON.stringify(disk_fields, "\t").to_utf8_buffer()
	var image := _decode(bytes)
	
	if image.state != State.VALID or image.data != fields or not _lock(path):
		return false
		
	var success := _commit(path, bytes)
	_unlock(path)
	return success

func _commit(path: String, bytes: PackedByteArray) -> bool:
	var backup := path + ".bak"
	var old := _inspect(path)
	var previous := _inspect(backup)
	if old.state not in [State.VALID, State.MISSING] or previous.state not in [State.VALID, State.MISSING]:
		return false
		
	# 相同数据重试无需再次轮换，保留上一次真正不同的进度。
	if old.state == State.VALID and old.bytes == bytes:
		return true
		
	# 仅有备份时，保留它作为上一份进度。玩家主动保存才写入正式档。
	var id := Crypto.new().generate_random_bytes(16).hex_encode()
	var temp := path + "." + id + ".tmp"
	
	if not _write_verified(temp, bytes):
		return false
		
	if old.state == State.VALID:
		var stage := backup + "." + id + ".tmp"
		if not _write_verified(stage, old.bytes) or not _replace_verified(stage, backup, old.bytes):
			return false
			
	return _replace_verified(temp, path, bytes)

# 恢复只更新内存；last_load_source 告知调用方数据来源。
func _load_game(slot: int, is_auto: bool = false) -> bool:
	last_load_source = ""
	var path := _get_save_path(slot, is_auto)
	if path.is_empty():
		return false
		
	var image := _inspect(path)
	var source := "main"
	
	if image.state in [State.MISSING, State.CORRUPT]:
		image = _inspect(path + ".bak")
		source = "backup"
		
	if image.state != State.VALID or not save_data.apply_dict(image.data):
		return false
		
	last_load_source = source
	if source == "backup":
		print("已从备份读入内存：", path)
	return true

func _delete_save(slot: int, is_auto: bool = false) -> bool:
	var path := _get_save_path(slot, is_auto)
	if path.is_empty() or not _lock(path):
		return false
		
	var success := _delete_locked(path)
	_unlock(path)
	return success

# 明确删除整个槽位时先删除备份，避免正式档删除后从备份复活。
func _delete_locked(path: String) -> bool:
	var backup := path + ".bak"
	var main_state: State = _inspect(path).state
	var bak_state: State = _inspect(backup).state
	
	if main_state in [State.UNKNOWN, State.IO_ERROR] or bak_state in [State.UNKNOWN, State.IO_ERROR]:
		return false
		
	if main_state == State.MISSING and bak_state == State.MISSING:
		return false
		
	if bak_state != State.MISSING and DirAccess.remove_absolute(backup) != OK:
		return false
		
	return main_state == State.MISSING or DirAccess.remove_absolute(path) == OK
