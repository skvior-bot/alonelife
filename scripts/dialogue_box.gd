extends HBoxContainer

const AUTO_ICON := preload("res://assets/ui/icons/dialogue_auto.svg")
const AUTO_ACTIVE_ICON := preload("res://assets/ui/icons/dialogue_auto_active.svg")
const SKIP_ICON := preload("res://assets/ui/icons/dialogue_skip.svg")
const SKIP_ACTIVE_ICON := preload("res://assets/ui/icons/dialogue_skip_active.svg")
const SKIP_DISABLED_ICON := preload("res://assets/ui/icons/dialogue_skip_disabled.svg")

const BACKLOG_WHEEL_QUIET_MSEC: int = 200
const DIALOGUE_LINES_PER_PAGE: int = 2

@onready var portrait_frame: PanelContainer = $PortraitFrame
@onready var avatar: TextureRect = $PortraitFrame/Avatar
@onready var name_plate: PanelContainer = $DialogueContent/NamePlate
@onready var speaker_name: Label = $DialogueContent/NamePlate/SpeakerName
@onready var dialogue_text: RichTextLabel = $DialogueContent/BodyFrame/BodyContent/DialogueText
@onready var next_indicator: TextureRect = $DialogueContent/BodyFrame/BodyContent/IndicatorSlot/NextIndicator
@onready var body_frame: PanelContainer = $DialogueContent/BodyFrame
@onready var auto_button: Button = $DialogueContent/BodyFrame/BodyContent/IndicatorSlot/Toolbar/AutoButton
@onready var skip_button: Button = $DialogueContent/BodyFrame/BodyContent/IndicatorSlot/Toolbar/SkipButton

@onready var backlog_button: Button = $DialogueContent/BodyFrame/BodyContent/IndicatorSlot/Toolbar/BacklogButton
@onready var hide_button: Button = $DialogueContent/BodyFrame/BodyContent/IndicatorSlot/Toolbar/HideButton

@onready var original_offset_left: float = offset_left
@onready var original_offset_right: float = offset_right

@export_range(1.0, 120.0, 1.0) var characters_per_second: float = 12.0
@export var advance_on_background_click: bool = true
@export var advance_on_keyboard: bool = true

signal advance_requested
signal page_finished
signal page_advance_requested
signal typing_finished
signal auto_play_toggled(enabled: bool)
signal skip_toggled(enabled: bool)
signal backlog_requested
signal hide_requested

var _backlog_wheel_block_until: int = 0

var playback_suspended: bool = false
var manually_hidden: bool = false
var _consume_restore_release: bool = false

var typing_tween: Tween
var typing_speed_multiplier: float = 1.0

var skip_available: bool = false
var skip_hint_timer: Timer
var skip_ctrl_down: bool = false
var skip_ctrl_armed: bool = false

var indicator_tween: Tween
var indicator_hovered: bool = false
var is_typing: bool = false
var line_active: bool = false

var _dialogue_pages: Array[String] = []
var _current_page_index: int = 0

var body_style: StyleBoxFlat
var border_normal_color: Color
var border_hover_color: Color
var normal_modulate: Color
var hover_modulate: Color


func _ready() -> void:
	# 正文高度由固定面板提供，不允许内容反向撑高容器。
	dialogue_text.fit_content = false
	dialogue_text.threaded = false
	# 创建独立的正文面板样式
	body_style = body_frame.get_theme_stylebox("panel").duplicate() as StyleBoxFlat
	body_frame.add_theme_stylebox_override("panel", body_style)
	
	# 读取正文边框颜色
	border_normal_color = body_style.border_color
	border_hover_color = body_frame.get_theme_color("border_hover_color")
	
	# 读取箭头状态颜色
	normal_modulate = next_indicator.get_theme_color("normal_modulate")
	hover_modulate = next_indicator.get_theme_color("hover_modulate")
	
	# 初始化箭头状态
	next_indicator.modulate.a = 0.0
	next_indicator.self_modulate = normal_modulate
	
	visibility_changed.connect(_on_visibility_changed)
	auto_button.toggled.connect(_on_auto_button_toggled)
	skip_button.toggled.connect(_on_skip_button_toggled)
	
	_bind_tool_hint(auto_button, _get_auto_hint_text)
	_bind_tool_hint(skip_button, _get_skip_hint_text)
	backlog_button.pressed.connect(_request_backlog)
	_bind_tool_hint(backlog_button, _get_backlog_hint_text)
	hide_button.pressed.connect(_request_hide)
	_bind_tool_hint(hide_button, _get_hide_hint_text)
	
	# 单次按键提示，避免持续占据阅读区域
	skip_hint_timer = Timer.new()
	skip_hint_timer.one_shot = true
	add_child(skip_hint_timer)
	skip_hint_timer.timeout.connect(_clear_skip_feedback)
	_update_skip_icon()
	
	hide()

# 根据可见状态处理箭头动画
func _on_visibility_changed() -> void:
	if not is_visible_in_tree():
		_reset_skip_shortcut()
		_clear_skip_feedback()
		next_indicator.modulate.a = 0.0
	elif line_active and not is_typing:
		next_indicator.modulate.a = 1.0

# 显示一条对话：同步完成分页并启动首屏打字，不等待 Container 排版帧。
func show_line(speaker: String, content: String, portrait: Texture2D = null, read: bool = false) -> void:
	if typing_tween != null and typing_tween.is_valid():
		typing_tween.kill()
	typing_tween = null
	is_typing = false
	line_active = false
	next_indicator.modulate.a = 0.0
	_dialogue_pages.clear()
	_current_page_index = 0
	
	# 每句开始时固定已读颜色，不修改共享 Theme。
	if read:
		dialogue_text.add_theme_color_override("default_color", dialogue_text.get_theme_color("read_color"))
	else:
		dialogue_text.remove_theme_color_override("default_color")
	speaker_name.text = speaker
	avatar.texture = portrait
	name_plate.visible = not speaker.is_empty()
	portrait_frame.visible = portrait != null
	
	# 有头像和无头像共用同一正文宽度、右边缘和底边。
	var portrait_width: float = portrait_frame.get_combined_minimum_size().x
	var separation: int = get_theme_constant("separation")
	offset_left = original_offset_left
	offset_right = original_offset_right
	if portrait == null:
		offset_left += portrait_width + separation
		
	# 由固定场景的锚点偏移、头像占位及正文边距得出逻辑尺寸。
	# 当前场景：776 - 144 - 10 - 52 = 570；136 - 24 - 28 - 8 = 76。
	# Container 下一帧仍按同一布局分配尺寸；无需等待它才开始播放。
	var body_content: VBoxContainer = $DialogueContent/BodyFrame/BodyContent
	var indicator_slot: Control = $DialogueContent/BodyFrame/BodyContent/IndicatorSlot
	var padding: Vector2 = body_style.get_minimum_size()
	var text_width: float = maxf(1.0, original_offset_right - original_offset_left - portrait_width - separation - padding.x)
	var text_height: float = maxf(1.0, body_frame.custom_minimum_size.y - padding.y - indicator_slot.get_combined_minimum_size().y - body_content.get_theme_constant("separation"))
	dialogue_text.fit_content = false
	dialogue_text.scroll_active = false
	dialogue_text.visible_characters_behavior = TextServer.VC_CHARS_AFTER_SHAPING
	dialogue_text.visible_characters = -1
	dialogue_text.size = Vector2(text_width, text_height)
	show()
	
	_dialogue_pages = _split_dialogue_pages(content, text_height)
	_show_page(0)

# 每页保留对应的原始展示片段；页尾换行由翻页本身表达，
# 避免把原本两行的页面变成两行正文加一行空白。
func _page_display_text(source: String, has_next: bool) -> String:
	if has_next and source.ends_with("\n"):
		return source.substr(0, source.length() - 1)
	return source

# 只测量正文，不启用 fit_content，也不改变原始剧情或历史记录。
func _page_fits(content: String, text_height: float) -> bool:
	dialogue_text.text = content
	return dialogue_text.get_line_count() <= DIALOGUE_LINES_PER_PAGE and dialogue_text.get_content_height() <= text_height + 1.0

# 在复合字符边界内选取能放下的前缀，避免截断组合音标或 ZWJ Emoji。
# 优先使用 Godot 的真实换行位置；少数特殊排版再缩短候选前缀。
func _safe_page_cut(remaining: String, suggested: int, text_height: float) -> int:
	var breaks: PackedInt32Array = TextServerManager.get_primary_interface().string_get_character_breaks(remaining, dialogue_text.language)
	if breaks.is_empty():
		# 极端文本服务回退；至少推进一个字符，不进入死循环。
		return 1
		
	var hi: int = breaks.size() - 1
	if suggested > 0:
		while hi > 0 and breaks[hi] > suggested:
			hi -= 1
			
	var candidate: int = breaks[hi]
	if candidate > 0 and _page_fits(_page_display_text(remaining.substr(0, candidate), true), text_height):
		return candidate
		
	# 正常情况下候选已经是第 3 行的起点。只在候选重新排版后
	# 超限时查找更短的可容纳前缀。
	var lo: int = 0
	var best: int = 0
	while lo <= hi:
		var mid: int = lo + ((hi - lo) >> 1)
		var cut: int = breaks[mid]
		if cut > 0 and _page_fits(_page_display_text(remaining.substr(0, cut), true), text_height):
			best = cut
			lo = mid + 1
		else:
			hi = mid - 1
			
	# 单个复合字符本身超出可用空间时不丢失原文，也不无限重试。
	return best if best > 0 else maxi(1, breaks[0])

# 分页只属于展示层；控制器仍持有完整原始对白及唯一 read_key。
func _split_dialogue_pages(content: String, text_height: float) -> Array[String]:
	var pages: Array[String] = []
	var remaining: String = content.replace("\r\n", "\n").replace("\r", "\n")
	if remaining.is_empty():
		pages.append("")
		return pages
		
	while not remaining.is_empty():
		if _page_fits(remaining, text_height):
			pages.append(remaining)
			break
			
		var count: int = dialogue_text.get_line_count()
		# 优先每页两行；遇到字体回退等较高字形时允许仅显示一行。
		var suggested: int = remaining.length()
		if count > DIALOGUE_LINES_PER_PAGE:
			suggested = dialogue_text.get_line_range(DIALOGUE_LINES_PER_PAGE).x
		elif count > 1:
			suggested = dialogue_text.get_line_range(1).x
			
		var cut: int = clampi(_safe_page_cut(remaining, suggested, text_height), 1, remaining.length())
		pages.append(remaining.substr(0, cut))
		remaining = remaining.substr(cut)
		# 若显式末尾换行造成最后一个空行，用空白页保留其分页语义。
		# 空白页也必须正常发出完成信号，而不能卡在打字状态。
		if remaining.is_empty():
			if pages[-1].ends_with("\n"):
				pages.append("")
			break
			
	return pages

func has_more_pages() -> bool:
	return _current_page_index + 1 < _dialogue_pages.size()

func _show_page(page_index: int) -> void:
	_current_page_index = page_index
	dialogue_text.text = _page_display_text(_dialogue_pages[page_index], has_more_pages())
	_start_typing()

# 开始逐字显示
func _start_typing() -> void:
	if typing_tween != null:
		typing_tween.kill()
		typing_tween = null
		
	line_active = true
	is_typing = true
	next_indicator.modulate.a = 0.0
	dialogue_text.visible_characters_behavior = TextServer.VC_CHARS_AFTER_SHAPING
	dialogue_text.visible_characters = 0
	
	var total: int = dialogue_text.get_total_character_count()
	if total == 0:
		_finish_typing()
		return
		
	typing_tween = create_tween()
	typing_tween.set_speed_scale(typing_speed_multiplier)
	typing_tween.tween_property(dialogue_text, "visible_characters", total, float(total) / characters_per_second)
	typing_tween.finished.connect(_finish_typing)
	if playback_suspended:
		typing_tween.pause()

func _finish_typing() -> void:
	if typing_tween != null:
		if typing_tween.is_valid():
			typing_tween.kill()
		typing_tween = null
		
	dialogue_text.visible_characters = -1
	is_typing = false
	next_indicator.modulate.a = 1.0
	next_indicator.self_modulate = hover_modulate if indicator_hovered else normal_modulate
	page_finished.emit()
	if not has_more_pages():
		typing_finished.emit()

# 补全文字或请求下一句
func request_advance() -> void:
	if playback_suspended or UIManager.has_blocking_ui() or not is_visible_in_tree() or not line_active:
		return
		
	if is_typing:
		_finish_typing()
		return

	if has_more_pages():
		page_advance_requested.emit()
		_show_page(_current_page_index + 1)
		return
		
	line_active = false
	next_indicator.modulate.a = 0.0
	advance_requested.emit()

# 鼠标左键推进
func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		accept_event()
		request_advance()

# 场景空白处与键盘推进
func _unhandled_input(event: InputEvent) -> void:
	# GUI controls get first refusal; only an unconsumed background click restores dialogue.
	if manually_hidden and line_active:
		if (
			event is InputEventMouseButton
			and event.button_index == MOUSE_BUTTON_LEFT
			and event.pressed
			and not UIManager.has_blocking_ui()
		):
			_consume_restore_release = true
			get_viewport().set_input_as_handled()
			# GUI 未消费的空白左击可恢复；不受键盘编辑焦点限制。
			hide_requested.emit()
		return

	if playback_suspended or UIManager.has_blocking_ui() or not is_visible_in_tree() or not line_active:
		return
		
	if event is InputEventKey:
		# 自动播放快捷键
		if event.is_action_pressed(&"dialogue_auto", false, true):
			if not UIManager.has_blocking_ui() and not auto_button.disabled:
				get_viewport().set_input_as_handled()
				auto_button.button_pressed = not auto_button.button_pressed
			return
		
		if not advance_on_keyboard:
			return
			
		if get_viewport().gui_get_focus_owner() != null:
			return
		
		if event.is_action_pressed("ui_accept", false, true):
			get_viewport().set_input_as_handled()
			request_advance()
			
	elif event is InputEventMouseButton:
		if not advance_on_background_click:
			return
			
		if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			get_viewport().set_input_as_handled()
			request_advance()

# 对话框悬停反馈
func _process(_delta: float) -> void:
	if not skip_hint_timer.is_stopped() and UIManager.has_blocking_ui():
		_clear_skip_feedback()
	
	if skip_ctrl_down and not _can_use_skip_shortcut():
		_reset_skip_shortcut()

	var hovered_control: Control = get_viewport().gui_get_hovered_control()
	
	var hovered: bool = (
		is_visible_in_tree()
		and line_active
		and is_instance_valid(hovered_control)
		and (hovered_control == self or is_ancestor_of(hovered_control))
	)
	
	if hovered == indicator_hovered:
		return
		
	indicator_hovered = hovered
	
	if indicator_tween != null and indicator_tween.is_valid():
		indicator_tween.kill()
		
	indicator_tween = create_tween()
	indicator_tween.set_parallel(true)
	indicator_tween.set_trans(Tween.TRANS_SINE)
	indicator_tween.set_ease(Tween.EASE_OUT)
	
	# Next 箭头颜色变化
	indicator_tween.tween_property(
		next_indicator,
		"self_modulate",
		hover_modulate if hovered else normal_modulate,
		0.12
	)
	
	# 正文边框颜色变化
	indicator_tween.tween_property(
		body_style,
		"border_color",
		border_hover_color if hovered else border_normal_color,
		0.12
	)

# 自动播放按钮的状态变化
func _on_auto_button_toggled(enabled: bool) -> void:
	auto_play_toggled.emit(enabled)

# 同步自动播放按钮状态
func set_auto_play_enabled(enabled: bool) -> void:
	auto_button.set_pressed_no_signal(enabled)
	
	auto_button.icon = (
		AUTO_ACTIVE_ICON if enabled
		else AUTO_ICON
	)

	UIManager.refresh_bound_hint(auto_button)

# 当前是否允许自动推进
func can_auto_advance() -> bool:
	return not playback_suspended and is_visible_in_tree() and line_active and not is_typing

# 获取自动播放按钮的动态提示
func _get_auto_hint_text() -> String:
	return "暂停自动播放" if auto_button.button_pressed else "开启自动播放"

# 显示工具栏按钮提示
func _show_tool_hint(button: Button, hint_provider: Callable, from_mouse: bool) -> void:
	if not button.is_visible_in_tree() or button.disabled:
		return
		
	var hint: String = hint_provider.call()
	UIManager.show_hint(hint, button, from_mouse)

# 统一绑定对话工具栏的动态提示
func _bind_tool_hint(button: Button, hint_provider: Callable) -> void:
	button.tooltip_text = ""
	
	UIManager.bind_hint(
		button,
		_show_tool_hint.bind(button, hint_provider, true),
		_show_tool_hint.bind(button, hint_provider, false)
	)
	
	button.visibility_changed.connect(func() -> void:
		if not button.is_visible_in_tree():
			UIManager.hide_hint(button, true)
			UIManager.hide_hint(button, false)
	)
	
	button.tree_exiting.connect(func() -> void:
		UIManager.hide_hint(button, true)
		UIManager.hide_hint(button, false)
	)

# 调整当前及后续对白的打字速度，不重置已经显示的文字
func set_typing_speed_multiplier(multiplier: float) -> void:
	typing_speed_multiplier = maxf(1.0, multiplier)
	if typing_tween != null and typing_tween.is_valid():
		typing_tween.set_speed_scale(typing_speed_multiplier)

# 快进按钮状态变化
func _on_skip_button_toggled(enabled: bool) -> void:
	skip_toggled.emit(enabled)

# 同步快进按钮的图标
func set_skip_enabled(enabled: bool) -> void:
	skip_button.set_pressed_no_signal(enabled)
	_update_skip_icon()
	UIManager.refresh_bound_hint(skip_button)

# 更新当前句的快进许可与提示
func set_skip_available(available: bool) -> void:
	var changed: bool = skip_available != available
	skip_available = available
	_update_skip_icon()
	if changed and not skip_hint_timer.is_stopped():
		_clear_skip_feedback()
	UIManager.refresh_bound_hint(skip_button)

# 禁用外观与可用性分离，保留鼠标悬停提示
func _update_skip_icon() -> void:
	if not skip_available:
		skip_button.icon = SKIP_DISABLED_ICON
	else:
		skip_button.icon = SKIP_ACTIVE_ICON if skip_button.button_pressed else SKIP_ICON

# Ctrl 单独触发但未读时，复用全局提示
func _show_skip_blocked_hint() -> void:
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		return
	UIManager.show_hint(_get_skip_hint_text(), skip_button, false)
	skip_hint_timer.start(1.2)

func _clear_skip_feedback() -> void:
	skip_hint_timer.stop()
	UIManager.hide_hint(skip_button, false)
	# 鼠标仍悬停时，恢复普通悬停提示
	if is_visible_in_tree() and not UIManager.has_blocking_ui():
		if get_viewport().gui_get_hovered_control() == skip_button:
			_show_tool_hint(skip_button, _get_skip_hint_text, true)

func _get_skip_hint_text() -> String:
	if not skip_available:
		return "仅可快进已读剧情"
		
	return "关闭快进" if skip_button.button_pressed else "开启快进"

# 快捷键独立于普通对白推进，避免输入框和菜单冲突
func _can_use_skip_shortcut() -> bool:
	if not is_visible_in_tree() or not line_active or not is_instance_valid(skip_button) or skip_button.disabled:
		return false
		
	if UIManager.has_blocking_ui():
		return false
		
	var focused: Control = get_viewport().gui_get_focus_owner()
	return not (focused is LineEdit or focused is TextEdit)

func _reset_skip_shortcut() -> void:
	skip_ctrl_down = false
	skip_ctrl_armed = false

# 单独按下并松开 Ctrl 才切换；组合键和长按不切换
func _input(event: InputEvent) -> void:
	# 恢复对白的单次点击不得传给下层按钮或推进下一句。
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_consume_restore_release = false
		elif _consume_restore_release:
			_consume_restore_release = false
			get_viewport().set_input_as_handled()
			return
			
			
	if _can_open_backlog() and _can_use_backlog_shortcut() and _is_backlog_open_event(event):
		_reset_skip_shortcut()
		get_viewport().set_input_as_handled()
		
		# 消费关闭回顾后尚未结束的滚轮输入。
		if event is InputEventMouseButton:
			if Time.get_ticks_msec() < _backlog_wheel_block_until:
				suppress_backlog_wheel_reopen()
				return
				
		_request_backlog()
		return
		
	if _can_use_hide_shortcut():
		if _is_hide_event(event):
			_reset_skip_shortcut()
			get_viewport().set_input_as_handled()
			if not event.is_echo():
				_request_hide()
			return
			
	if not _can_use_skip_shortcut():
		_reset_skip_shortcut()
		return
		
	if event is InputEventMouseButton and event.pressed:
		skip_ctrl_armed = false
		return
		
	if not event is InputEventKey or event.is_echo():
		return
		
	if event.keycode != KEY_CTRL and event.physical_keycode != KEY_CTRL:
		if event.pressed:
			skip_ctrl_armed = false
		return
		
	var solo: bool = not (event.shift_pressed or event.alt_pressed or event.meta_pressed)
	if event.pressed:
		skip_ctrl_armed = not skip_ctrl_down and solo
		skip_ctrl_down = true
		return
		
	var toggle: bool = skip_ctrl_down and skip_ctrl_armed and solo
	_reset_skip_shortcut()
	if toggle:
		get_viewport().set_input_as_handled()
		if not skip_available:
			_show_skip_blocked_hint()
			return
		skip_button.button_pressed = not skip_button.button_pressed

# 防止切出窗口后遗留 Ctrl 按键状态
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_consume_restore_release = false
		_reset_skip_shortcut()
		
		if is_instance_valid(skip_hint_timer):
			skip_hint_timer.stop()
			UIManager.hide_hint(skip_button, false)

# 只暂停当前打字 Tween，不重置文字进度。
func set_playback_suspended(suspended: bool) -> void:
	if playback_suspended == suspended:
		return
		
	playback_suspended = suspended
	if typing_tween != null and typing_tween.is_valid():
		if suspended:
			typing_tween.pause()
		else:
			typing_tween.play()

func _get_backlog_hint_text() -> String:
	return "回顾之前对话"

func _can_open_backlog() -> bool:
	return _can_use_hide_shortcut()

# 手动隐藏仍保留有效对白，模态回顾则由 UIManager 接管输入。
func _can_use_hide_shortcut() -> bool:
	return (
		line_active and (manually_hidden or (is_visible_in_tree() and not playback_suspended))
		and not UIManager.has_blocking_ui() and _can_use_backlog_shortcut()
	)

func _can_use_backlog_shortcut() -> bool:
	var focused: Control = get_viewport().gui_get_focus_owner()
	return not (focused is LineEdit or focused is TextEdit)

func _is_backlog_open_event(event: InputEvent) -> bool:
	if event is InputEventKey:
		return event.pressed and not event.is_echo() and (
			event.keycode == KEY_TAB or event.physical_keycode == KEY_TAB
		) and not (event.shift_pressed or event.ctrl_pressed or event.alt_pressed or event.meta_pressed)
	return event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP

func _request_backlog() -> void:
	if _can_open_backlog():
		backlog_requested.emit()

func _is_hide_event(event: InputEvent) -> bool:
	if event is InputEventKey:
		return event.pressed and (
			event.keycode == KEY_X or event.physical_keycode == KEY_X
		) and not (event.shift_pressed or event.ctrl_pressed or event.alt_pressed or event.meta_pressed)
	return event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT

func _get_hide_hint_text() -> String:
	return "隐藏对话框"

func _request_hide() -> void:
	if _can_use_hide_shortcut():
		hide_requested.emit()

# 结束对白时清理表现状态；隐藏不调用此函数。
func end_dialogue() -> void:
	if typing_tween != null and typing_tween.is_valid():
		typing_tween.kill()
		
	typing_tween = null
	line_active = false
	is_typing = false
	manually_hidden = false
	playback_suspended = false
	_dialogue_pages.clear()
	_current_page_index = 0
	next_indicator.modulate.a = 0.0
	hide()

# 防止关闭回顾后连续滚轮输入再次打开面板。
func suppress_backlog_wheel_reopen() -> void:
	_backlog_wheel_block_until = (
		Time.get_ticks_msec() + BACKLOG_WHEEL_QUIET_MSEC
	)
