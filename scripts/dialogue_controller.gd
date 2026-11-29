extends Node

@onready var dialogue_box = $"../DialogueBox"

@export_range(0.1, 10.0, 0.1) var auto_wait_seconds: float = 1.2
@export_range(1.5, 8.0, 0.5) var skip_text_multiplier: float = 3.0
@export_range(0.05, 1.0, 0.05) var skip_wait_seconds: float = 0.5

signal finished

var lines: Array[Dictionary] = []
var line_index: int = 0
var auto_play_enabled: bool = false
var skip_enabled: bool = false
var advance_timer: Timer

func _ready() -> void:
	# 单次计时器，每句对白重新计时
	advance_timer = Timer.new()
	advance_timer.one_shot = true
	add_child(advance_timer)
	advance_timer.timeout.connect(_on_advance_timeout)
	
	dialogue_box.advance_requested.connect(_on_advance_requested)
	dialogue_box.typing_finished.connect(_schedule_next_advance)
	dialogue_box.auto_play_toggled.connect(_set_auto_play)
	dialogue_box.skip_toggled.connect(_set_skip)

# 开始一段对白
func play(new_lines: Array[Dictionary]) -> void:
	_set_auto_play(false)
	_set_skip(false)
	advance_timer.stop()
	lines = new_lines.duplicate()
	line_index = 0
	_show_current_line()

# 显示当前句，播完则结束
func _show_current_line() -> void:
	if line_index >= lines.size():
		_set_auto_play(false)
		_set_skip(false)
		dialogue_box.set_skip_available(false)
		advance_timer.stop()
		dialogue_box.hide()
		finished.emit()
		return
		
	# 在显示未读对白前停止快进
	var read: bool = is_current_line_read()
	dialogue_box.set_skip_available(read)
	if skip_enabled and not read:
		_set_skip(false)
		
	var line: Dictionary = lines[line_index]
	
	dialogue_box.show_line(
		line["speaker"],
		line["text"],
		line.get("portrait", null)
	)

# 接收对话框的下一句请求
func _on_advance_requested() -> void:
	advance_timer.stop()
	
	if line_index < 0 or line_index >= lines.size():
		return
		
	StoryReadHistory.mark_read(
		str(lines[line_index].get("read_key", ""))
	)
	
	line_index += 1
	_show_current_line()

# 读取并校验 JSON 剧情，成功后才开始播放
func play_from_json(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _story_error(path, "无法打开文件")
		
	var parser := JSON.new()
	var error := parser.parse(file.get_as_text())
	file.close()
	if error != OK:
		return _story_error(path, "JSON 第 %d 行：%s" % [parser.get_error_line(), parser.get_error_message()])
		
	if not parser.data is Dictionary:
		return _story_error(path, "根节点必须是对象")
		
	var data: Dictionary = parser.data
	var version: Variant = data.get("version")
	if typeof(version) not in [TYPE_INT, TYPE_FLOAT] or version != 1:
		return _story_error(path, "不支持的剧情格式版本")
		
	var entries: Variant = data.get("lines")
	if not entries is Array or entries.is_empty():
		return _story_error(path, "lines 必须是非空数组")
		
	var story_id: Variant = data.get("story_id", "")
	if not story_id is String:
		return _story_error(path, "story_id 必须是字符串")
	if data.has("story_id") and story_id.strip_edges().is_empty():
		return _story_error(path, "story_id 不能为空")
		
	var used_ids: Dictionary = {}
	var new_lines: Array[Dictionary] = []
	for i in range(entries.size()):
		var entry: Variant = entries[i]
		if not entry is Dictionary:
			return _story_error(path, "第 %d 句不是对象" % (i + 1))
			
		var line_id: Variant = entry.get("id", "")
		if not line_id is String:
			return _story_error(path, "第 %d 句 ID 类型错误" % (i + 1))
			
		var read_key: String = ""
		if not story_id.is_empty():
			if line_id.strip_edges().is_empty() or used_ids.has(line_id):
				return _story_error(path, "第 %d 句 ID 为空或重复" % (i + 1))
				
			used_ids[line_id] = true
			read_key = JSON.stringify([story_id, line_id])
			
		elif entry.has("id"):
			return _story_error(path, "使用对白 ID 时必须设置 story_id")
		
		var speaker: Variant = entry.get("speaker")
		var content: Variant = entry.get("text")
		var portrait_path: Variant = entry.get("portrait", "")
		
		if not speaker is String or not content is String or not portrait_path is String:
			return _story_error(path, "第 %d 句字段缺失或类型错误" % (i + 1))
			
		if content.strip_edges().is_empty():
			return _story_error(path, "第 %d 句正文为空" % (i + 1))
			
		var portrait: Texture2D = null
		if not portrait_path.is_empty():
			if not portrait_path.begins_with("res://") or not ResourceLoader.exists(portrait_path, "Texture2D"):
				return _story_error(path, "第 %d 句头像路径无效" % (i + 1))
				
			portrait = ResourceLoader.load(portrait_path, "Texture2D") as Texture2D
			if portrait == null:
				return _story_error(path, "第 %d 句头像不是 Texture2D" % (i + 1))
				
		new_lines.append({
			"read_key": read_key,
			"speaker": speaker,
			"text": content,
			"portrait": portrait
		})
		
	play(new_lines)
	return true

# 统一输出剧情读取错误
func _story_error(path: String, message: String) -> bool:
	push_error("剧情读取失败 [%s]：%s" % [path, message])
	return false

# 切换自动播放，快进期间不改变现有快进计时
func _set_auto_play(enabled: bool) -> void:
	auto_play_enabled = enabled
	dialogue_box.set_auto_play_enabled(enabled)
	if not skip_enabled:
		_schedule_next_advance()

# 切换快进，本阶段只允许已读剧情
func _set_skip(enabled: bool) -> void:
	if enabled and (
		not is_current_line_read()
		or not dialogue_box.is_visible_in_tree()
		or not dialogue_box.line_active
		or UIManager.has_blocking_ui()
	):
		enabled = false
		
	dialogue_box.set_skip_enabled(enabled)
	if skip_enabled == enabled:
		return
		
	skip_enabled = enabled
	dialogue_box.set_typing_speed_multiplier(skip_text_multiplier if enabled else 1.0)
	_schedule_next_advance()

# 单一计时器：快进优先，自动播放次之
func _schedule_next_advance() -> void:
	advance_timer.stop()
	if not dialogue_box.can_auto_advance():
		return
		
	if skip_enabled or auto_play_enabled:
		advance_timer.paused = UIManager.has_blocking_ui()
		advance_timer.start(skip_wait_seconds if skip_enabled else auto_wait_seconds)

# 菜单打开时暂停自动推进计时
func _process(_delta: float) -> void:
	advance_timer.paused = UIManager.has_blocking_ui() or not dialogue_box.is_visible_in_tree()

# 自动推进仍使用统一的推进接口
func _on_advance_timeout() -> void:
	if not (skip_enabled or auto_play_enabled) or not dialogue_box.can_auto_advance():
		return
		
	if UIManager.has_blocking_ui():
		_schedule_next_advance()
		return
		
	if skip_enabled and not is_current_line_read():
		_set_skip(false)
		return
		
	dialogue_box.request_advance()

# 判断当前对白是否已读
func is_current_line_read() -> bool:
	if line_index < 0 or line_index >= lines.size():
		return false
		
	return StoryReadHistory.is_read(
		str(lines[line_index].get("read_key", ""))
	)
