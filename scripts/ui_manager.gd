extends Node

# 最后加入的面板，就是最上层的面板
var _panels: Array[CanvasLayer] = []

# 记录每个子菜单打开前的焦点，用于返回时恢复
var _focus_before_panel: Dictionary = {}

var _active_dialog: Window = null

# 全局提示框变量
var _tooltip: Label = null
var _tooltip_anchor: Control = null
var _tooltip_from_mouse: bool = false

# 记录键盘产生的提示焦点
var _keyboard_hint_anchor: Control = null


func _ready() -> void:
	_setup_tooltip()

func _setup_tooltip() -> void:
	_tooltip = Label.new()
	_tooltip.name = "GlobalTooltip"
	_tooltip.hide()
	_tooltip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	
	_tooltip.theme = preload("res://assets/ui/styles/alonelife_theme.tres")
	_tooltip.theme_type_variation = &"ToolTips"
	
	# 建一个最高层的 CanvasLayer 来装提示，保证绝不被遮挡
	var layer: CanvasLayer = CanvasLayer.new()
	layer.layer = 128
	layer.add_child(_tooltip)
	add_child(layer)

# 统一连接提示信号，分别保存鼠标和键盘的提示回调
func bind_hint(control: Control, mouse_hint: Callable, focus_hint: Callable) -> void:
	control.set_meta(&"alonelife_mouse_hint", mouse_hint)
	control.set_meta(&"alonelife_focus_hint", focus_hint)
	
	control.mouse_entered.connect(mouse_hint)
	control.mouse_exited.connect(_on_hint_mouse_exited.bind(control))
	control.focus_entered.connect(_on_hint_focus_entered.bind(control, focus_hint))
	control.focus_exited.connect(_on_hint_focus_exited.bind(control))

# 获得焦点
func _on_hint_focus_entered(control: Control, focus_hint: Callable) -> void:
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_keyboard_hint_anchor = null
	else:
		_keyboard_hint_anchor = control
		
	focus_hint.call()

# 失去焦点
func _on_hint_focus_exited(control: Control) -> void:
	if _keyboard_hint_anchor == control:
		_keyboard_hint_anchor = null
		
	hide_hint(control, false)

# 鼠标移出
func _on_hint_mouse_exited(control: Control) -> void:
	hide_hint(control, true)
	_refresh_hover_hint.call_deferred()

# 恢复键盘提示
func _restore_keyboard_hint() -> void:
	var control: Control = _keyboard_hint_anchor
	
	if not is_instance_valid(control):
		_keyboard_hint_anchor = null
		return
		
	if not control.has_focus() or not control.is_visible_in_tree():
		_keyboard_hint_anchor = null
		return
		
	if _panels.is_empty() or not _panels[-1].is_ancestor_of(control):
		return
		
	if control is BaseButton and (control as BaseButton).disabled:
		_keyboard_hint_anchor = null
		return
		
	if not control.has_meta(&"alonelife_focus_hint"):
		return
		
	var focus_hint: Callable = control.get_meta(&"alonelife_focus_hint")
	if focus_hint.is_valid():
		focus_hint.call()

# 按当前实际悬停控件刷新提示，不修改任何焦点
func _refresh_hover_hint(force: bool = false) -> void:
	if is_instance_valid(_active_dialog) and _active_dialog.visible:
		return
		
	_cleanup()
	if _panels.is_empty():
		return
		
	var panel: CanvasLayer = _panels[-1]
	var current: Node = get_viewport().gui_get_hovered_control()
	
	if is_instance_valid(current) and panel.is_ancestor_of(current):
		while current != null and current != panel:
			if current.has_meta(&"alonelife_mouse_hint"):
				# 已是同一个鼠标提示时，不必每次移动都重绘
				if not force and _tooltip.visible and _tooltip_from_mouse and _tooltip_anchor == current:
					return
					
				var mouse_hint: Callable = current.get_meta(&"alonelife_mouse_hint")
				if mouse_hint.is_valid():
					# 鼠标操作可以接管键盘提示，但不清除焦点
					hide_hint()
					mouse_hint.call()
					if not _tooltip.visible:
						_restore_keyboard_hint()
						
				return
			current = current.get_parent()
			
	# 收起鼠标提示，恢复仍有效的键盘提示
	if _tooltip.visible and _tooltip_from_mouse:
		hide_hint()
	if not _tooltip.visible:
		_restore_keyboard_hint()

func show_hint(text: String, anchor: Control = null, from_mouse: bool = true) -> void:
	if is_instance_valid(_active_dialog) and _active_dialog.visible:
		return
		
	# 鼠标左键按压触发的 focus_entered 仍按鼠标处理，避免拖开取消时提示残留
	if not from_mouse and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		from_mouse = true
		
	_tooltip.text = text
	_tooltip_anchor = anchor
	_tooltip_from_mouse = from_mouse
	_tooltip.reset_size()
	_tooltip.show()
	_update_tooltip_position()

func hide_hint(anchor: Control = null, from_mouse: bool = true) -> void:
	# 只隐藏控件和来源均匹配的提示
	if anchor != null:
		if _tooltip_anchor != anchor or _tooltip_from_mouse != from_mouse:
			return
			
	if is_instance_valid(_tooltip):
		_tooltip.hide()
		
	_tooltip_anchor = null
	_tooltip_from_mouse = false

func _process(_delta: float) -> void:
	if _tooltip != null and _tooltip.visible:
		_update_tooltip_position()

# 更新悬浮提示位置
func _update_tooltip_position() -> void:
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	var hint_size: Vector2 = _tooltip.size
	var gap: float = 4.0
	var padding: float = 8.0
	
	var target: Vector2 = get_viewport().get_mouse_position()
	
	# 键盘聚焦：按控件尺寸比例估算右上角偏移，兼顾小按钮与宽槽位
	if not _tooltip_from_mouse and is_instance_valid(_tooltip_anchor):
		var rect: Rect2 = _tooltip_anchor.get_global_rect()
		var offset_x: float = clampf(rect.size.x * 0.02, 4.0, 52.0)
		var offset_y: float = clampf(rect.size.y * 1.0, 2.0, 6.0)
		target = Vector2(rect.get_center().x + offset_x, rect.position.y + offset_y)
		
	var x: float = target.x + gap
	var y: float = target.y - hint_size.y - gap
	
	if x + hint_size.x > viewport_size.x - padding:
		x = target.x - hint_size.x - gap
		
	if y < padding:
		y = target.y + gap
		
	_tooltip.position = Vector2(
		clampf(x, padding, maxf(padding, viewport_size.x - hint_size.x - padding)),
		clampf(y, padding, maxf(padding, viewport_size.y - hint_size.y - padding))
	)

# 弹出提示
func set_active_dialog(dialog: Window) -> void:
	hide_hint()
	_active_dialog = dialog

# 清理弹出的提示
func clear_active_dialog(dialog: Window) -> void:
	if _active_dialog == dialog:
		_active_dialog = null
		_refresh_hover_hint.call_deferred(true)

func open_panel(panel: CanvasLayer) -> void:
	if not is_instance_valid(panel):
		return
		
	# 打开子菜单之前，记住来源按钮
	var previous_focus: Control = get_viewport().gui_get_focus_owner()
	
	if is_instance_valid(previous_focus) and not panel.is_ancestor_of(previous_focus):
		_focus_before_panel[panel] = previous_focus
	else:
		_focus_before_panel.erase(panel)
		
	_cleanup()
	
	# 避免同一个界面重复加入
	if _panels.has(panel):
		_panels.erase(panel)
		
	_panels.append(panel)
	
	var on_exit := _forget_panel.bind(panel)
	if not panel.tree_exiting.is_connected(on_exit):
		panel.tree_exiting.connect(on_exit, CONNECT_ONE_SHOT)
	
	# 后打开的面板显示在更上层
	panel.layer = 10 + _panels.size()
	_keyboard_hint_anchor = null
	hide_hint()
	panel.show()

#关闭弹出提示
func _close_active_dialog() -> void:
	if not is_instance_valid(_active_dialog):
		_active_dialog = null
		return
		
	var dialog: Window = _active_dialog
	_active_dialog = null
	dialog.hide()
	
	if dialog.has_signal("canceled"):
		dialog.emit_signal("canceled")
	_refresh_hover_hint.call_deferred(true)

# 确认弹窗：先取消按钮焦点，没有焦点才关闭弹窗
func back_active_dialog() -> void:
	if not is_instance_valid(_active_dialog) or not _active_dialog.visible:
		return
		
	var focused: Control = _active_dialog.gui_get_focus_owner()
	
	if is_instance_valid(focused):
		focused.release_focus()
	else:
		_close_active_dialog()

# 关闭最上层界面
func close_top() -> void:
	_keyboard_hint_anchor = null
	hide_hint()
	var panel: CanvasLayer = _panels.pop_back()
	
	# 取回打开这个菜单前的焦点
	var previous_focus: Control = _focus_before_panel.get(panel) as Control
	_focus_before_panel.erase(panel)
	
	if is_instance_valid(panel):
		panel.hide()
		
	# 等子菜单完成隐藏，再恢复原来的焦点
	if is_instance_valid(previous_focus) and previous_focus.is_visible_in_tree():
		if previous_focus.focus_mode != Control.FOCUS_NONE:
			previous_focus.grab_focus.call_deferred()

# 指定界面请求关闭
func close_panel(panel: CanvasLayer) -> void:
	if is_top(panel):
		close_top()

# 判断某个界面是否位于最上层
func is_top(panel: CanvasLayer) -> bool:
	_cleanup()
	
	return (
		not _panels.is_empty()
		and _panels[-1] == panel
	)

# 优先退出编辑，再取消焦点
# 返回 true 表示本次 Esc / 右键已经处理
func consume_back_for_focus(event: InputEvent, scope: Node) -> bool:
	var back_requested: bool = false
	
	if event is InputEventKey:
		back_requested = event.is_action_pressed("ui_cancel", false, true)
	elif event is InputEventMouseButton:
		back_requested = event.pressed and event.button_index == MOUSE_BUTTON_RIGHT
		
	if not back_requested or not is_instance_valid(scope):
		return false
		
	var focused: Control = get_viewport().gui_get_focus_owner()
	
	# 只处理当前菜单内的控件
	if not is_instance_valid(focused) or not scope.is_ancestor_of(focused):
		return false
		
	if focused is LineEdit and focused.is_editing():
		# 第一层：只退出文字编辑，保留焦点
		focused.unedit()
	else:
		# 第二层：取消控件焦点
		focused.release_focus()
		hide_hint()
		# 焦点释放不会触发 mouse_entered，主动恢复鼠标提示
		_refresh_hover_hint.call_deferred(true)
		
	get_viewport().set_input_as_handled()
	return true

# 全局接收 Esc 和鼠标右键
func _input(event: InputEvent) -> void:
	_cleanup()
	
	# 如果当前有确认弹窗打开，优先处理弹窗，绝不穿透到底下面板
	if is_instance_valid(_active_dialog) and _active_dialog.visible:
		# 弹窗有自己的视口；到达父视口的事件不能再交给底层菜单。
		get_viewport().set_input_as_handled()
		if event is InputEventKey:
			if event.is_action_pressed("ui_cancel", false, true):
				back_active_dialog()
				
		elif event is InputEventMouseButton:
			if event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
				back_active_dialog()
			elif event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
				# 点击弹窗背后的游戏界面时，重新激活确认弹窗
				_active_dialog.call_deferred("grab_focus")
				
		return
		
	if _panels.is_empty():
		return
		
	# 特殊模态面板可优先消费自己的输入，其他菜单沿用原导航。
	var top: CanvasLayer = _panels[-1]
	if top.has_method("handle_modal_input") and top.call("handle_modal_input", event):
		get_viewport().set_input_as_handled()
		return
		
	# 真实鼠标移动和左键松开后，刷新当前悬停提示
	if event is InputEventMouseMotion and event.relative != Vector2.ZERO:
		_refresh_hover_hint.call_deferred()
	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			_refresh_hover_hint.call_deferred(true)

	# 鼠标左键点击时：点在当前提示控件内就转交鼠标接管，点在外面则收起
	if event is InputEventMouseButton:
		var click_event: InputEventMouseButton = event
		if click_event.pressed and click_event.button_index == MOUSE_BUTTON_LEFT:
			_keyboard_hint_anchor = null
			
			if _tooltip != null and _tooltip.visible:
				if (
					is_instance_valid(_tooltip_anchor)
					and _tooltip_anchor.get_global_rect().has_point(get_viewport().get_mouse_position())
				):
					_tooltip_from_mouse = true
				else:
					hide_hint()
		
	var back_requested: bool = false
	
	if event is InputEventKey:
		var key_event: InputEventKey = event
		back_requested = key_event.is_action_pressed("ui_cancel", false, true)
		
	elif event is InputEventMouseButton:
		var mouse_event: InputEventMouseButton = event
		
		back_requested = (
			mouse_event.pressed
			and mouse_event.button_index == MOUSE_BUTTON_RIGHT
		)
		
	if back_requested:
		# 当前菜单有焦点时，优先处理编辑或焦点
		if consume_back_for_focus(event, _panels[-1]):
			return
			
		# 没有焦点，才关闭最上层菜单
		close_top()
		get_viewport().set_input_as_handled()

# 面板离开场景树时清理管理记录
func _forget_panel(panel: CanvasLayer) -> void:
	_focus_before_panel.erase(panel)
	_panels.erase(panel)

# 清理已经关闭或被删除的界面
func _cleanup() -> void:
	for index in range(_panels.size() - 1, -1, -1):
		var panel: CanvasLayer = _panels[index]
		
		if not is_instance_valid(panel) or not panel.visible:
			_panels.remove_at(index)

# 刷新指定控件正在显示的提示
func refresh_bound_hint(control: Control) -> void:
	if not is_instance_valid(_tooltip) or not _tooltip.visible:
		return
		
	if _tooltip_anchor != control or not control.is_visible_in_tree():
		return
		
	var key: StringName = (
		&"alonelife_mouse_hint" if _tooltip_from_mouse
		else &"alonelife_focus_hint"
	)
	
	if control.has_meta(key):
		var callback: Callable = control.get_meta(key)
		if callback.is_valid():
			callback.call()

# 是否存在阻挡游戏操作的界面
func has_blocking_ui() -> bool:
	_cleanup()
	
	return (
		not _panels.is_empty()
		or (is_instance_valid(_active_dialog) and _active_dialog.visible)
	)
