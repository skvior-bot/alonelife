extends Node

const HISTORY_PATH := "user://story_read_history.json"
const FORMAT_VERSION := 1
const WRITE_DELAY := 1.0

enum State { MISSING, FILE, VALID, CORRUPT, UNKNOWN, IO_ERROR }

var read_keys: Dictionary = {}
var last_load_source: String = ""
var _dirty: bool = false
var _write_timer: Timer
var _warned: bool = false

func _ready() -> void:
	_write_timer = Timer.new()
	_write_timer.one_shot = true
	_write_timer.wait_time = WRITE_DELAY
	_write_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_write_timer)
	_write_timer.timeout.connect(flush)
	_load_history()

# 判断对白是否已读
func is_read(key: String) -> bool:
	return not key.is_empty() and read_keys.has(key)

# 只记录有效的新对白，合并短时间内的写入
func mark_read(key: String) -> void:
	if not _valid_key(key) or read_keys.has(key):
		return
	read_keys[key] = true
	_dirty = true
	if _write_timer.is_stopped():
		_write_timer.start()

# 正常退出时补写尚未提交的记录
func _exit_tree() -> void:
	flush()

func _valid_key(key: Variant) -> bool:
	if not key is String or key.is_empty():
		return false
		
	var parser := JSON.new()
	if parser.parse(key) != OK:
		return false
		
	var pair: Variant = parser.data
	return (pair is Array and pair.size() == 2
		and pair[0] is String and pair[1] is String
		and not pair[0].strip_edges().is_empty()
		and not pair[1].strip_edges().is_empty()
		and JSON.stringify(pair) == key)

# 仅接受当前版本写入器生成的完整规范文件
func _encode(keys: Dictionary) -> PackedByteArray:
	var sorted_keys: Array = keys.keys()
	sorted_keys.sort()
	return JSON.stringify({"version": FORMAT_VERSION, "read_keys": sorted_keys}, "\t").to_utf8_buffer()

func _decode(bytes: PackedByteArray) -> Dictionary:
	var text := bytes.get_string_from_utf8()
	if text.to_utf8_buffer() != bytes:
		return {"state": State.CORRUPT}
		
	var parser := JSON.new()
	if parser.parse(text) != OK:
		return {"state": State.CORRUPT}
		
	var data: Variant = parser.data
	if not data is Dictionary or data.size() != 2 or data.get("version") != FORMAT_VERSION:
		return {"state": State.UNKNOWN}
		
	var entries: Variant = data.get("read_keys")
	if not entries is Array:
		return {"state": State.UNKNOWN}
		
	var keys := {}
	for key in entries:
		if not _valid_key(key) or keys.has(key):
			return {"state": State.UNKNOWN}
		keys[key] = true
		
	# 防止重复 JSON 字段、未知表示或非规范文件被静默覆盖
	if _encode(keys) != bytes:
		return {"state": State.UNKNOWN}
		
	return {"state": State.VALID, "keys": keys, "bytes": bytes}

# 目录、链接或无法确定状态的文件均不覆盖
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

# 恢复仅更新内存，未知版本与 IO 异常不使用旧备份猜测
func _load_history() -> void:
	last_load_source = ""
	var image := _inspect(HISTORY_PATH)
	var main_state: State = image.state
	var source := "main"
	if image.state in [State.MISSING, State.CORRUPT]:
		image = _inspect(HISTORY_PATH + ".bak")
		source = "backup"
		
	if image.state == State.VALID:
		read_keys.merge(image["keys"], true)
		last_load_source = source
		if source == "backup":
			push_warning("已从备份恢复已读记录至内存，未修改磁盘文件")
			
	elif image.state != State.MISSING or main_state != State.MISSING:
		push_warning("已读记录无法安全加载，保留原文件")

func _matches(path: String, bytes: PackedByteArray) -> bool:
	var image := _inspect(path)
	return image.state == State.VALID and image.bytes == bytes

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
	return DirAccess.rename_absolute(source, target) == OK and _matches(target, bytes)

# 持锁后重新读磁盘，合并其他进程新增的记录
func _commit() -> bool:
	var backup := HISTORY_PATH + ".bak"
	var old := _inspect(HISTORY_PATH)
	var previous := _inspect(backup)
	if old.state not in [State.VALID, State.MISSING] or previous.state not in [State.VALID, State.MISSING]:
		return false
		
	var merged := read_keys.duplicate()
	if old.state == State.VALID:
		merged.merge(old["keys"], true)
		
	if previous.state == State.VALID:
		merged.merge(previous["keys"], true)
		
	var bytes := _encode(merged)
	if _decode(bytes).state != State.VALID:
		return false
		
	if old.state == State.VALID and old.bytes == bytes:
		read_keys.merge(merged, true)
		return true
		
	var id := Crypto.new().generate_random_bytes(16).hex_encode()
	var temp := HISTORY_PATH + "." + id + ".tmp"
	if not _write_verified(temp, bytes):
		return false
		
	if old.state == State.VALID:
		var stage := backup + "." + id + ".tmp"
		if not _write_verified(stage, old.bytes) or not _replace_verified(stage, backup, old.bytes):
			return false
			
	if not _replace_verified(temp, HISTORY_PATH, bytes):
		return false
		
	read_keys.merge(merged, true)
	return true

# 失败时保留内存记录，下一次新增或正常退出再尝试
func flush() -> bool:
	if not _dirty:
		return true
		
	var lock := HISTORY_PATH + ".lock"
	var success := false
	if DirAccess.make_dir_absolute(lock) == OK:
		success = _commit()
		if DirAccess.remove_absolute(lock) != OK:
			push_warning("请检查已读记录写锁：" + lock)
			
	if success:
		_dirty = false
		_warned = false
		
	elif not _warned:
		push_warning("已读记录未能安全保存，保留原文件与内存记录；请检查文件、备份或写锁")
		_warned = true
		
	return success
