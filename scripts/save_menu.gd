extends CanvasLayer

class_name SaveMenu

const FOCUS_NAV = preload("res://scripts/ui_focus_navigation.gd")

const ICON_SWITCH: Texture2D = preload("res://assets/ui/icons/switch.svg")
const ICON_SLOT_ADD: Texture2D = preload("res://assets/ui/icons/slot_add.svg")
const ICON_SLOT_OVERWRITE: Texture2D = preload("res://assets/ui/icons/slot_overwrite.svg")
const ICON_SLOT_LOAD: Texture2D = preload("res://assets/ui/icons/slot_load.svg")
const ICON_SLOT_DELETE: Texture2D = preload("res://assets/ui/icons/slot_delete.svg")
const ICON_SLOT_EMPTY: Texture2D = preload("res://assets/ui/icons/slot_empty.svg")

@onready var save_button: Button = $Root/CenterContainer/SavePanel/VBoxContainer/ActionMargin/ActionRow/Save
@onready var load_button: Button = $Root/CenterContainer/SavePanel/VBoxContainer/ActionMargin/ActionRow/Load
@onready var delete_button: Button = $Root/CenterContainer/SavePanel/VBoxContainer/ActionMargin/ActionRow/Delete
@onready var type_button: Button = $Root/CenterContainer/SavePanel/VBoxContainer/ActionMargin/ActionRow/Type

@onready var slot_buttons: Array[Button] = [
	$Root/CenterContainer/SavePanel/VBoxContainer/SlotMargin/SlotList/Slot1,
	$Root/CenterContainer/SavePanel/VBoxContainer/SlotMargin/SlotList/Slot2,
	$Root/CenterContainer/SavePanel/VBoxContainer/SlotMargin/SlotList/Slot3,
	$Root/CenterContainer/SavePanel/VBoxContainer/SlotMargin/SlotList/Slot4,
	$Root/CenterContainer/SavePanel/VBoxContainer/SlotMargin/SlotList/Slot5
]

@onready var operation_confirm: ConfirmationDialog = $OperationConfirm

enum SaveMode {
	SAVE,
	LOAD,
	DELETE
}

var current_mode: SaveMode = SaveMode.SAVE
var showing_auto: bool = false

const ENTER_REPEAT_GUARD_MS: int = 300
var _enter_guard_until: int = 0

var pending_mode: SaveMode = SaveMode.SAVE
var pending_slot: int = 0
var pending_is_auto: bool = false


func _ready() -> void:
	save_button.toggle_mode = true
	load_button.toggle_mode = true
	delete_button.toggle_mode = true
	
	UIManager.bind_hint(
		type_button,
		_on_type_hovered.bind(true),
		_on_type_hovered.bind(false)
	)
	
	type_button.icon = ICON_SWITCH
	type_button.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	type_button.add_theme_constant_override("h_separation", 6)
	type_button.custom_minimum_size.x = 134
	
	# 保存模式下禁用时，保留柔和外观
	type_button.add_theme_stylebox_override(
		"disabled",
		type_button.get_theme_stylebox("normal")
	)
	type_button.add_theme_color_override(
		"font_disabled_color",
		Color("#806D8C")
	)
	
	# 子 Label 不拦截槽位按钮的鼠标事件
	for index in range(slot_buttons.size()):
		var slot: Button = slot_buttons[index]
		slot.pressed.connect(_on_slot_pressed.bind(index + 1))
		
		var row: HBoxContainer = slot.get_node("HBoxContainer")
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		
		for child in row.get_children():
			if child is Control:
				child.mouse_filter = Control.MOUSE_FILTER_IGNORE
				
		# 禁用时仍保留原来的按钮背景
		slot.add_theme_stylebox_override(
			"disabled",
			slot.get_theme_stylebox("normal")
		)
		
		UIManager.bind_hint(
			slot,
			_on_slot_hovered.bind(index, true),
			_on_slot_hovered.bind(index, false)
		)
		
	# 当前模式被禁用时，仍显示选中的样式
	for button in [save_button, load_button, delete_button]:
		button.add_theme_stylebox_override(
			"disabled",
			button.get_theme_stylebox("pressed")
		)
		
		button.add_theme_color_override(
			"font_disabled_color",
			button.get_theme_color("font_pressed_color")
		)
		
	# 提示弹窗初始化
	operation_confirm.ok_button_text = "确认"
	operation_confirm.cancel_button_text = "取消"
	operation_confirm.confirmed.connect(_on_confirm_accepted)
	operation_confirm.canceled.connect(_on_confirm_canceled)
	operation_confirm.visibility_changed.connect(_on_confirm_visibility_changed, CONNECT_DEFERRED)
	operation_confirm.window_input.connect(_on_confirm_window_input)
	_style_confirm_dialog()
	
	FOCUS_NAV.setup_row([operation_confirm.get_ok_button(), operation_confirm.get_cancel_button()], true)
	FOCUS_NAV.setup_grid([[operation_confirm.get_ok_button(), operation_confirm.get_cancel_button()]])
	FOCUS_NAV.setup_column(slot_buttons)
	FOCUS_NAV.setup_row([save_button, load_button, delete_button, type_button], true)
	
	visibility_changed.connect(_on_visibility_changed)
	_refresh_ui()

# 统一存档菜单入口，由调用方决定默认模式
func open_with_mode(mode: SaveMode) -> void:
	current_mode = mode
	showing_auto = false
	_refresh_ui()
	UIManager.open_panel(self)

func _on_close_pressed() -> void:
	UIManager.hide_hint()
	UIManager.close_panel(self)

func _on_save_pressed() -> void:
	current_mode = SaveMode.SAVE
	showing_auto = false
	_refresh_ui()

func _on_load_pressed() -> void:
	current_mode = SaveMode.LOAD
	_refresh_ui()

func _on_type_pressed() -> void:
	_on_switch_type()

func _on_delete_pressed() -> void:
	current_mode = SaveMode.DELETE
	_refresh_ui()

func _on_slot_pressed(slot: int) -> void:
	if not _send_save_pos(slot):
		push_error("路径发送失败")
		return

func _on_visibility_changed() -> void:
	if visible:
		_refresh_ui()
		# 打开时初始不显示焦点框，避免抢占鼠标悬停提示
		var focused: Control = get_viewport().gui_get_focus_owner()
		if focused != null:
			focused.release_focus()
			
	elif pending_slot != 0:
		_clear_pending_operation()
		operation_confirm.hide()

# 存档菜单：初始无焦点时使用公共方向键唤醒
func _unhandled_input(event: InputEvent) -> void:
	if not visible or operation_confirm.visible or not UIManager.is_top(self):
		return
		
	var candidates: Array = [
		save_button,
		load_button,
		delete_button,
		type_button
	]
	candidates.append_array(slot_buttons)
	
	FOCUS_NAV.wake_first_on_direction(event, get_viewport(), candidates)

# 存档模式切换
func _on_switch_type() -> void:
	if current_mode == SaveMode.SAVE:
		return
		
	showing_auto = not showing_auto
	_refresh_ui()
	
	# 切换后若鼠标仍在按钮上或键盘仍聚焦，立即刷新提示文字
	if type_button.is_hovered() or type_button.has_focus():
		_on_type_hovered(type_button.is_hovered())

# 发送存档位置
func _send_save_pos(slot: int) -> bool:
	if operation_confirm.visible:
		return true
	
	match current_mode:
		SaveMode.SAVE:
			if showing_auto:
				return false
				
			if not SaveManager.has_save(slot, false):
				# 新建存档失败时不能当成保存成功。
				if not SaveManager._save_game(slot):
					push_warning("手动存档 %02d 保存失败" % slot)
				_refresh_ui()
			else:
				_open_confirm(SaveMode.SAVE, slot, false)
				
		SaveMode.LOAD:
			if SaveManager.has_save(slot, showing_auto):
				_open_confirm(SaveMode.LOAD, slot, showing_auto)
				
		SaveMode.DELETE:
			if SaveManager.has_save(slot, showing_auto):
				_open_confirm(SaveMode.DELETE, slot, showing_auto)
				
		_:
			push_error("没有这种存档模式")
			return false
			
	return true

# 打开弹窗
func _open_confirm(mode: SaveMode, slot: int, is_auto: bool) -> void:
	pending_mode = mode
	pending_slot = slot
	pending_is_auto = is_auto
	
	match mode:
		SaveMode.SAVE:
			operation_confirm.dialog_text = "确定覆盖该存档？"
			
		SaveMode.LOAD:
			operation_confirm.dialog_text = "确定读取该存档？"
			
		SaveMode.DELETE:
			operation_confirm.dialog_text = "确定删除该存档？"
	
	UIManager.set_active_dialog(operation_confirm)
	operation_confirm.popup_centered()
	operation_confirm.get_ok_button().release_focus()
	operation_confirm.get_cancel_button().release_focus()

# 弹窗确认
func _on_confirm_accepted() -> void:
	if pending_slot == 0:
		return
		
	var mode: SaveMode = pending_mode
	var slot: int = pending_slot
	var is_auto: bool = pending_is_auto
	
	# 先清空待执行目标，防止重复触发
	_clear_pending_operation()
	
	var success: bool = false
	match mode:
		SaveMode.SAVE:
			success = SaveManager._save_game(slot)
		SaveMode.LOAD:
			success = GameSession.resume_game(slot, is_auto)
			if success:
				UIManager.close_panel(self)
				return
		SaveMode.DELETE:
			success = SaveManager._delete_save(slot, is_auto)

	if not success:
		push_warning("存档操作失败：%s / %02d" % [
			("自动存档" if is_auto else "手动存档"), slot
		])
	_refresh_ui()
	if mode == SaveMode.LOAD and not success:
		var status: Label = slot_buttons[slot - 1].get_node("HBoxContainer/Status")
		status.text = GameSession.resume_error

# 弹窗取消
func _on_confirm_canceled() -> void:
	_clear_pending_operation()

# confirmed 可能在 hide() 之后才发出，下一轮再清理直接隐藏的弹窗。
func _on_confirm_visibility_changed() -> void:
	if not operation_confirm.visible and pending_slot != 0:
		_clear_pending_operation()

func _clear_pending_operation() -> void:
	pending_slot = 0
	pending_is_auto = false
	pending_mode = SaveMode.SAVE
	UIManager.clear_active_dialog(operation_confirm)

# Enter 交给获焦按钮；无焦点时拦住误按回车，按方向键/Tab 唤醒焦点。
func _on_confirm_window_input(event: InputEvent) -> void:
	if not operation_confirm.visible:
		return
		
	if event is InputEventKey:
		# Esc：先清除焦点，再关闭弹窗
		if event.is_action_pressed("ui_cancel", false, true):
			UIManager.back_active_dialog()
			operation_confirm.set_input_as_handled()
			return
		
		if event.is_action("ui_accept", true):
			_enter_guard_until = Time.get_ticks_msec() + ENTER_REPEAT_GUARD_MS
			
			# 无焦点时拦住回车，防止误操作
			if operation_confirm.gui_get_focus_owner() == null:
				operation_confirm.set_input_as_handled()
				
		elif event.pressed and not event.echo:
			# 已经有焦点时，交给 UI_FOCUS_NAVIGATION 配置的路径
			if operation_confirm.gui_get_focus_owner() == null:
				var first_button: Button = null
				
				if event.keycode in [KEY_UP, KEY_DOWN, KEY_LEFT]:
					first_button = operation_confirm.get_ok_button()
				elif event.keycode in [KEY_RIGHT, KEY_TAB]:
					first_button = operation_confirm.get_cancel_button()
					
				if first_button != null:
					first_button.grab_focus.call_deferred()
					operation_confirm.set_input_as_handled()
				
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		UIManager.back_active_dialog()
		operation_confirm.set_input_as_handled()

func _input(event: InputEvent) -> void:
	if _enter_guard_until == 0 or not event is InputEventKey:
		return
		
	if not event.is_action("ui_accept", true) or operation_confirm.visible:
		return
		
	if not UIManager.is_top(self):
		return
		
	var now := Time.get_ticks_msec()
	if now < _enter_guard_until or event.echo:
		get_viewport().set_input_as_handled()
		_enter_guard_until = now + ENTER_REPEAT_GUARD_MS
	else:
		_enter_guard_until = 0

# 初始化确认弹窗
func _style_confirm_dialog() -> void:
	operation_confirm.exclusive = false
	operation_confirm.dialog_close_on_escape = false
	operation_confirm.borderless = true
	operation_confirm.transparent = true
	operation_confirm.transparent_bg = true
	
	var label: Label = operation_confirm.get_label()
	label.theme_type_variation = &"ConfirmDialogLabel"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_override("font", type_button.get_theme_font("font"))
	
	for btn in [operation_confirm.get_ok_button(), operation_confirm.get_cancel_button()]:
		btn.theme_type_variation = &"ConfirmDialogButton"
		btn.add_theme_font_override("font", type_button.get_theme_font("font"))

# 更新UI
func _refresh_ui() -> void:
	UIManager.hide_hint()
	
	# 保存 / 读取 / 删除的选中状态
	save_button.button_pressed = current_mode == SaveMode.SAVE
	load_button.button_pressed = current_mode == SaveMode.LOAD
	delete_button.button_pressed = current_mode == SaveMode.DELETE
	
	# 当前模式不能被再次点击
	save_button.disabled = current_mode == SaveMode.SAVE
	load_button.disabled = current_mode == SaveMode.LOAD
	delete_button.disabled = current_mode == SaveMode.DELETE
	
	# 当前存档类型（保存模式禁止切换，也不允许键盘聚焦）
	type_button.text = "自动存档" if showing_auto else "手动存档"
	type_button.disabled = current_mode == SaveMode.SAVE
	type_button.focus_mode = Control.FOCUS_NONE if type_button.disabled else Control.FOCUS_ALL
	if type_button.disabled and type_button.has_focus():
		type_button.release_focus()
	
	# 更新五个槽位
	for index in range(slot_buttons.size()):
		var slot: Button = slot_buttons[index]
		var exists: bool = SaveManager.has_save(index + 1, showing_auto)
		
		var row: HBoxContainer = slot.get_node("HBoxContainer")
		var status: Label = row.get_node("Status")
		var hint: TextureRect = row.get_node("ActionHint")
		
		status.text = "已有存档" if exists else "空存档"
		
		if current_mode == SaveMode.SAVE:
			slot.disabled = false
			hint.texture = ICON_SLOT_OVERWRITE if exists else ICON_SLOT_ADD
			
		else:
			slot.disabled = not exists
			if exists:
				hint.texture = ICON_SLOT_DELETE if current_mode == SaveMode.DELETE else ICON_SLOT_LOAD
			else:
				hint.texture = ICON_SLOT_EMPTY
		
		# 禁用时降低文字透明度
		row.modulate = (
			Color(1, 1, 1, 0.45)
			if slot.disabled
			else Color.WHITE
		)
		
	_refresh_slot_down_navigation()

# 按当前模式过滤禁用槽位，只重连 ↓ 的路线
func _refresh_slot_down_navigation() -> void:
	var usable_slots: Array[Button] = []
	
	for slot in slot_buttons:
		# 清掉上一个模式留下的 ↓ 路线
		slot.focus_neighbor_bottom = NodePath()
		if not slot.disabled and slot.focus_mode != Control.FOCUS_NONE:
			usable_slots.append(slot)
			
	for i in range(usable_slots.size() - 1):
		var current: Button = usable_slots[i]
		current.focus_neighbor_bottom = current.get_path_to(usable_slots[i + 1])
		
	if usable_slots.is_empty():
		return
		
	var last_slot: Button = usable_slots[-1]
	for button in [save_button, load_button, delete_button, type_button]:
		if not button.disabled and button.focus_mode != Control.FOCUS_NONE:
			last_slot.focus_neighbor_bottom = last_slot.get_path_to(button)
			break

# 槽位悬停或聚焦提示
func _on_slot_hovered(index: int, from_mouse: bool = true) -> void:
	var slot: Button = slot_buttons[index]
	if slot.disabled:
		return
		
	var exists: bool = SaveManager.has_save(index + 1, showing_auto)
	var hint_text: String = ""
	
	match current_mode:
		SaveMode.SAVE:
			hint_text = "覆盖存档" if exists else "新建存档"
			
		SaveMode.LOAD:
			hint_text = "读取存档"
			
		SaveMode.DELETE:
			hint_text = "删除存档"
			
	UIManager.show_hint(hint_text, slot, from_mouse)

# 存档类型按钮的悬停或聚焦提示
func _on_type_hovered(from_mouse: bool = true) -> void:
	var hint_text: String = (
		"改变存档模式后可切换自动存档"
		if current_mode == SaveMode.SAVE
		else "点击切换手动存档" if showing_auto else "点击切换自动存档"
	)
	UIManager.show_hint(hint_text, type_button, from_mouse)
