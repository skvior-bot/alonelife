extends CanvasLayer

const GROUP_SCENE := preload("res://scenes/backlog_group.tscn")
const ENTRY_SCENE := preload("res://scenes/backlog_entry.tscn")
const EVENT_SCENE := preload("res://scenes/backlog_event.tscn")
const LOCATION_SCENE := preload("res://scenes/backlog_location.tscn")

const PAGE_SIZE: int = 25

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
var _history_end: int = 0
var _loaded_begin: int = 0

var _opening: bool = false
var _loading_older: bool = false

var _first_entry: Dictionary = {}
var _first_record: Control = null

var _page_anchor: Control = null
var _page_anchor_y: float = 0.0


func _ready() -> void:
	# 运行时隐藏面板并清理编辑用的示例节点。
	hide()
	_clear_entries()
	
	close_button.pressed.connect(_request_close)
	scroll.get_v_scroll_bar().theme_type_variation = &"BacklogScrollBar"
	scroll.get_v_scroll_bar().focus_mode = Control.FOCUS_NONE
	visibility_changed.connect(_on_visibility_changed)
	DialogueHistory.cleared.connect(_on_history_cleared)
	entries.sort_children.connect(_on_page_layout_sorted)
	scroll.sort_children.connect(_on_page_layout_sorted)

# 打开时只加载最近一页历史。
func open() -> void:
	if visible or UIManager.has_blocking_ui():
		return
	
	_opening = true
	_loading_older = false
	
	_history_end = DialogueHistory.get_count()
	_loaded_begin = maxi(0, _history_end - PAGE_SIZE)
	_rebuild(
		DialogueHistory.get_page(_loaded_begin, _history_end)
	)
	
	_open_generation += 1
	UIManager.open_panel(self)
	_scroll_to_latest(_open_generation)

func _request_close() -> void:
	UIManager.close_panel(self)

func _on_visibility_changed() -> void:
	if not visible:
		_open_generation += 1
		_opening = false
		_loading_older = false
		_page_anchor = null

# 会话清空时废弃所有旧页及异步回调，不通过记录内容判断会话身份。
func _on_history_cleared() -> void:
	_open_generation += 1
	_opening = false
	_loading_older = false
	_history_end = 0
	_loaded_begin = 0
	_first_entry = {}
	_first_record = null
	_page_anchor = null
	_page_anchor_y = 0.0
	_clear_entries()
	if visible:
		_request_close()
		# 若未来有叠加模态，关闭路径可能拒绝；至少不得继续显示旧会话。
		if visible:
			_add_group("暂无回顾")

# 先由 UIManager 处理模态输入，关闭事件不得穿透。
func handle_modal_input(event: InputEvent) -> bool:
	if event is InputEventKey:
		var key: InputEventKey = event
		var code: int = key.keycode if key.keycode != 0 else key.physical_keycode
		
		# 关闭操作只响应首次按下。
		if key.pressed and not key.is_echo() and not (key.ctrl_pressed or key.alt_pressed or key.meta_pressed or key.shift_pressed):
			if code in [KEY_TAB, KEY_X, KEY_ESCAPE] or key.physical_keycode == KEY_X:
				_request_close()
				return true
				
		# 滚动及分页允许长按产生的重复事件。
		if key.pressed and not (key.ctrl_pressed or key.alt_pressed or key.meta_pressed):
			if code in [KEY_UP, KEY_DOWN, KEY_PAGEUP, KEY_PAGEDOWN, KEY_HOME, KEY_END]:
				if _opening or _loading_older:
					return true
					
			if code in [KEY_UP, KEY_PAGEUP, KEY_HOME]:
				if _try_load_older():
					return true
					
			match code:
				KEY_UP:
					scroll.scroll_vertical -= 48
				KEY_DOWN:
					scroll.scroll_vertical += 48
				KEY_PAGEUP:
					scroll.scroll_vertical -= int(scroll.size.y * 0.85)
				KEY_PAGEDOWN:
					scroll.scroll_vertical += int(scroll.size.y * 0.85)
				KEY_HOME:
					scroll.scroll_vertical = 0
				KEY_END:
					scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
					
		return true
		
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			_request_close()
		return true
		
	if event is InputEventMouseButton:
		if event.pressed and scroll.get_global_rect().has_point(event.position):
			if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
				if _opening or _loading_older:
					return true
					
				if event.button_index == MOUSE_BUTTON_WHEEL_UP:
					return _try_load_older()
			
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
	var hour: Variant = context.get("time_hour")
	var minute: Variant = context.get("time_minu")
	if not hour is int or not minute is int:
		return ""
	
	if hour < 0 or hour > 23 or minute < 0 or minute > 59:
		return ""
		
	return "%02d:%02d" % [hour, minute]

func _clear_entries() -> void:
	for child in entries.get_children():
		entries.remove_child(child)
		child.queue_free()

# 获取记录所属的日期或章节。
func _get_group_info(context: Dictionary) -> Dictionary:
	var history_layer: String = str(context.get("layer", ""))
	var chapter: String = str(context.get("chapter_id", ""))
	var scene: String = str(context.get("scene", ""))
	var day: Variant = context.get("day", 0)
	
	var group_key: Array = []
	var primary_text: String = scene
	var secondary_text: String = ""
	
	if history_layer == "life" and day is int and day > 0:
		group_key = [history_layer, "day", day]
		primary_text = _format_day_title(day)
		
		var week: Variant = context.get("week", 0)
		if week is int and week >= 1 and week <= 7:
			secondary_text = WEEKDAY_NAMES[week - 1]
	else:
		group_key = [
			history_layer,
			"chapter",
			chapter if not chapter.is_empty() else scene
		]
		
		if history_layer == "life" and chapter == "prologue":
			primary_text = "序章"
			
	return {
		"key": group_key,
		"primary": primary_text if not primary_text.is_empty() else "未分类经历",
		"secondary": secondary_text
	}

# 获取连续地点访问的分组标识。
func _get_location_key(context: Dictionary) -> Array:
	var location_name: String = str(context.get("location_name", ""))
	
	if location_name.is_empty():
		return []
		
	return [
		context.get("location_id", location_name),
		context.get("visit_id", 0)
	]

# 根据相邻记录判断是否需要生成分组标题。
func _append_headers(entry: Dictionary, previous: Dictionary) -> void:
	var context: Dictionary = entry.get("context", {})
	var previous_context: Dictionary = previous.get("context", {})
	
	var group: Dictionary = _get_group_info(context)
	var previous_group: Dictionary = _get_group_info(previous_context)
	
	var new_group: bool = (
		previous.is_empty()
		or group["key"] != previous_group["key"]
	)
	
	if new_group:
		_add_group(group["primary"], group["secondary"])
		
	var location_key: Array = _get_location_key(context)
	
	if location_key.is_empty():
		return
		
	var previous_location: Array = (
		[] if new_group else _get_location_key(previous_context)
	)
	
	if location_key != previous_location:
		if not previous_location.is_empty():
			var spacer := Control.new()
			spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
			entries.add_child(spacer)
			
		_add_location(str(context.get("location_name", "")))

# 清理并重新构建回顾列表。
func _rebuild(snapshot: Array[Dictionary]) -> void:
	_clear_entries()
	_first_entry = {}
	_first_record = null
	
	if snapshot.is_empty():
		_add_group("暂无回顾")
		return
		
	_first_entry = snapshot[0]
	_first_record = _append_records(snapshot)

# 连续渲染记录，并返回第一条记录的显示节点。
func _append_records(snapshot: Array[Dictionary], previous: Dictionary = {}) -> Control:
	var last_entry: Dictionary = previous
	var first_record: Control = null
	
	for entry in snapshot:
		_append_headers(entry, last_entry)
		
		var context: Dictionary = entry.get("context", {})
		var time: String = _format_history_time(context)
		var record_index: int = entries.get_child_count()
		
		match entry.get("kind", "dialogue"):
			"dialogue", "narration":
				_add_entry(entry, time)
			"event":
				_add_event(entry, time)
				
		if first_record == null and entries.get_child_count() > record_index:
			first_record = entries.get_child(record_index) as Control
			
		last_entry = entry
		
	return first_record

# 到达顶部后，继续向上浏览时请求旧记录。
func _try_load_older() -> bool:
	if _opening or _loading_older:
		return true
		
	if _loaded_begin <= 0 or scroll.scroll_vertical > 0:
		return false
		
	_loading_older = true
	_load_older_page.call_deferred(_open_generation)
	return true

# 前插旧记录并恢复原来的阅读位置。
func _load_older_page(generation: int) -> void:
	if not visible or generation != _open_generation:
		return
		
	if not is_instance_valid(_first_record):
		_loading_older = false
		return
		
	var begin: int = maxi(0, _loaded_begin - PAGE_SIZE)
	
	# 多读取一条边界记录，确认历史范围没有变化。
	var older: Array[Dictionary] = DialogueHistory.get_page(
		begin, _loaded_begin + 1
	)
	
	if older.size() != _loaded_begin - begin + 1 or older.back() != _first_entry:
		_loading_older = false
		return
		
	older.pop_back()
	
	if older.is_empty():
		_loading_older = false
		return
		
	var anchor: Control = _first_record
	_page_anchor = anchor
	_page_anchor_y = anchor.position.y - scroll.scroll_vertical
	var old_header_count: int = anchor.get_index()
	var old_count: int = entries.get_child_count()
	
	# 创建旧记录，并重新判断跨页边界的标题。
	var new_first: Control = _append_records(older)
	_append_headers(_first_entry, older.back())
	
	var added_nodes := entries.get_children().slice(old_count)
	
	# 移除原首屏开头的临时标题。
	for i in range(old_header_count):
		var header := entries.get_child(0)
		entries.remove_child(header)
		header.queue_free()
		
	# 将新增节点移至原有记录之前。
	for i in range(added_nodes.size()):
		entries.move_child(added_nodes[i], i)
		
	_loaded_begin = begin
	_first_entry = older[0]
	_first_record = new_first
	
	# 等待容器布局完成，再恢复滚动锚点。
	await get_tree().process_frame
	await get_tree().process_frame
	
	if not visible or generation != _open_generation:
		return
		
	_restore_page_anchor(generation)
	_page_anchor = null
	_loading_older = false

# 根据正文和人名的实际字体宽度调整卡片。
func _fit_entry_width(body: Label, name_label: Label) -> void:
	var max_width: float = body.custom_maximum_size.x
	if max_width <= 0.0:
		return
		
	var content_width: float = 1.0
	
	for label: Label in [body, name_label]:
		if not label.visible:
			continue
			
		var font: Font = label.get_theme_font("font")
		var font_size: int = label.get_theme_font_size("font_size")
		
		for line in label.text.split("\n"):
			var line_width: float = font.get_string_size(
				line,
				HORIZONTAL_ALIGNMENT_LEFT,
				-1,
				font_size
			).x
			
			content_width = maxf(content_width, line_width)
			
	var target_width: float = minf(ceilf(content_width), max_width)
	
	body.custom_minimum_size.x = target_width
	
	if name_label.visible:
		name_label.custom_maximum_size.x = max_width
		name_label.custom_minimum_size.x = target_width
		name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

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
	_fit_entry_width(body, name_label)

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
		_opening = false

# 布局更新后尽快补偿滚动位置。
func _on_page_layout_sorted() -> void:
	if _loading_older and is_instance_valid(_page_anchor):
		_restore_page_anchor.call_deferred(_open_generation)

# 将原来的阅读锚点恢复到对应位置。
func _restore_page_anchor(generation: int) -> void:
	if not visible or generation != _open_generation:
		return
		
	if not _loading_older or not is_instance_valid(_page_anchor):
		return
		
	var bar := scroll.get_v_scroll_bar()
	var limit: int = maxi(0, floori(bar.max_value - bar.page))
	var target: int = clampi(
		roundi(_page_anchor.position.y - _page_anchor_y),
		0,
		limit
	)
	
	if scroll.scroll_vertical != target:
		scroll.scroll_vertical = target
