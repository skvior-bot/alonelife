extends CanvasLayer

const GROUP_SCENE := preload("res://scenes/backlog_group.tscn")
const ENTRY_SCENE := preload("res://scenes/backlog_entry.tscn")
const EVENT_SCENE := preload("res://scenes/backlog_event.tscn")
const LOCATION_SCENE := preload("res://scenes/backlog_location.tscn")

const CHINESE_DIGITS := ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
const CHINESE_PLACES := ["", "十", "百", "千"]

const WEEKDAY_NAMES := [
	"星期一",
	"星期二",
	"星期三",
	"星期四",
	"星期五",
	"星期六",
	"星期日"
]

@onready var scroll: ScrollContainer = $Root/PanelContainer/Padding/Content/ScrollMargin/Scroll
@onready var entries: VBoxContainer = $Root/PanelContainer/Padding/Content/ScrollMargin/Scroll/Entries
@onready var close_button: Button = $Root/PanelContainer/Padding/Content/Header/ClosePadding/CloseButton

var _open_generation: int = 0


func _ready() -> void:
	# 运行时隐藏面板并清理编辑用的示例节点。
	hide()
	_clear_entries()
	close_button.pressed.connect(_request_close)
	scroll.get_v_scroll_bar().theme_type_variation = &"BacklogScrollBar"
	scroll.get_v_scroll_bar().focus_mode = Control.FOCUS_NONE
	visibility_changed.connect(_on_visibility_changed)

# 打开时读取独立快照，不修改原始回顾数据。
func open() -> void:
	if visible or UIManager.has_blocking_ui():
		return
		
	_rebuild(DialogueHistory.get_entries())
	_open_generation += 1
	UIManager.open_panel(self)
	_scroll_to_latest(_open_generation)

func _request_close() -> void:
	UIManager.close_panel(self)

func _on_visibility_changed() -> void:
	if not visible:
		_open_generation += 1

# 先由 UIManager 处理模态输入，关闭事件不得穿透。
func handle_modal_input(event: InputEvent) -> bool:
	if event is InputEventKey:
		var key: InputEventKey = event
		var code: int = key.keycode if key.keycode != 0 else key.physical_keycode
		if key.pressed and not key.is_echo() and not (key.ctrl_pressed or key.alt_pressed or key.meta_pressed or key.shift_pressed):
			if code in [KEY_TAB, KEY_X, KEY_ESCAPE] or key.physical_keycode == KEY_X:
				_request_close()
				return true
				
		if key.pressed and not (key.ctrl_pressed or key.alt_pressed or key.meta_pressed):
			match code:
				KEY_UP: scroll.scroll_vertical -= 48
				KEY_DOWN: scroll.scroll_vertical += 48
				KEY_PAGEUP: scroll.scroll_vertical -= int(scroll.size.y * 0.85)
				KEY_PAGEDOWN: scroll.scroll_vertical += int(scroll.size.y * 0.85)
				KEY_HOME: scroll.scroll_vertical = 0
				KEY_END: scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
		return true
		
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			_request_close()
		return true
		
	return false

# 左侧显示主标题，右侧显示可选的辅助信息。
func _add_group(primary_text: String, secondary_text: String = "") -> void:
	var group := GROUP_SCENE.instantiate() as HBoxContainer
	var day_label: Label = group.get_node("DayLabel")
	var week_label: Label = group.get_node("WeekLabel")

	day_label.text = primary_text
	week_label.text = secondary_text
	week_label.visible = not secondary_text.is_empty()

	entries.add_child(group)

# 只转换显示文字，不修改游戏日或存档数据。
func _format_day_title(day: int) -> String:
	if day < 1 or day > 9999:
		return "第 %d 天" % day

	var digits := str(day)
	var number_text := ""
	var pending_zero := false

	for i in range(digits.length()):
		var digit: int = digits.substr(i, 1).to_int()
		var place: int = digits.length() - i - 1

		if digit == 0:
			pending_zero = not number_text.is_empty()
			continue

		if pending_zero:
			number_text += CHINESE_DIGITS[0]
			pending_zero = false

		# 十至十九省略开头的“一”，百位之后的“一十”保留。
		if not (digit == 1 and place == 1 and i == 0):
			number_text += CHINESE_DIGITS[digit]
		number_text += CHINESE_PLACES[place]

	return "第%s天" % number_text

# 显示地点标题。
func _add_location(value: String) -> void:
	var location := LOCATION_SCENE.instantiate() as HBoxContainer
	var label: Label = location.get_node("LocationLabel")
	label.text = value
	entries.add_child(location)

# 格式化游戏内时间，未知时间留空。
func _format_history_time(context: Dictionary) -> String:
	var hour: int = int(context.get("time_hour", -1))
	var minute: int = int(context.get("time_minu", -1))
	
	if hour < 0 or hour > 23 or minute < 0 or minute > 59:
		return ""
		
	return "%02d:%02d" % [hour, minute]

func _clear_entries() -> void:
	for child in entries.get_children():
		entries.remove_child(child)
		child.queue_free()

func _rebuild(snapshot: Array[Dictionary]) -> void:
	_clear_entries()
	
	if snapshot.is_empty():
		_add_group("暂无回顾")
		return
	
	var last_group_key: Array = []
	var last_location_key: Array = []
	
	for entry in snapshot:
		var context: Dictionary = entry.get("context", {})
		var history_layer: String = str(context.get("layer", ""))
		var chapter: String = str(context.get("chapter_id", ""))
		var scene: String = str(context.get("scene", ""))
		var day: int = int(context.get("day", 0))
		
		var group_key: Array = []
		var primary_text: String = scene
		var secondary_text: String = ""
		
		# 独居生活以天数为主标题，星期为辅助信息。
		if history_layer == "life" and day > 0:
			group_key = [history_layer, "day", day]
			primary_text = _format_day_title(day)
			
			var week: int = int(context.get("week", 0))
			if week >= 1 and week <= 7:
				secondary_text = WEEKDAY_NAMES[week - 1]
				
		# 序章及其他剧情只显示主标题，不暴露内部章节 ID。
		else:
			group_key = [history_layer, "chapter", chapter if not chapter.is_empty() else scene]
			
			if history_layer == "life" and chapter == "prologue":
				primary_text = "序章"
				
		if group_key != last_group_key:
			_add_group(
				primary_text if not primary_text.is_empty() else "未分类经历",
				secondary_text
			)
			last_group_key = group_key
			last_location_key = []
			
		# 同一次地点访问只显示一个标题。
		var location_name: String = str(context.get("location_name", ""))
		
		if not location_name.is_empty():
			var location_key: Array = [
				context.get("location_id", location_name),
				context.get("visit_id", 0)
			]
			
			if location_key != last_location_key:
				if not last_location_key.is_empty():
					var spacer := Control.new()
					spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
					entries.add_child(spacer)
					
				_add_location(location_name)
				last_location_key = location_key
				
		else:
			last_location_key = []
		
		var time: String = _format_history_time(context)
		
		match entry.get("kind", "dialogue"):
			"dialogue", "narration":
				_add_entry(entry, time)
			"event":
				_add_event(entry, time)

func _add_entry(entry: Dictionary, time: String) -> void:
	var card := ENTRY_SCENE.instantiate() as PanelContainer
	var stamp: Label = card.get_node("HBoxContainer/Row/TimeColumn/Timestamp")
	var name_label: Label = card.get_node("HBoxContainer/Row/DialogueCard/Column/Speaker")
	var body: Label = card.get_node("HBoxContainer/Row/DialogueCard/Column/Body")
	
	stamp.text = time
	name_label.text = str(entry.get("speaker", ""))
	name_label.visible = not name_label.text.is_empty()
	body.text = str(entry.get("text", ""))
	
	entries.add_child(card)

# 使用普通事件模板显示记录。
func _add_event(entry: Dictionary, time: String) -> void:
	var event_row := EVENT_SCENE.instantiate() as HBoxContainer
	var stamp: Label = event_row.get_node("TimeColumn/Timestamp")
	var body: Label = event_row.get_node("EventContent/EventRow/EventText")
	
	stamp.text = time
	body.text = str(entry.get("text", ""))
	
	entries.add_child(event_row)

# 等待容器完成布局；快速关闭/重开时旧请求自动失效。
func _scroll_to_latest(generation: int) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	if visible and generation == _open_generation:
		scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
