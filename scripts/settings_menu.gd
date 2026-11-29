extends CanvasLayer

const FOCUS_GRID = preload("res://scripts/ui_focus_navigation.gd")

const ICON_SOUND_ON: Texture2D = preload("res://assets/ui/icons/sound_on.svg")
const ICON_SOUND_OFF: Texture2D = preload("res://assets/ui/icons/sound_off.svg")

@onready var master_slider: HSlider = $Root/CenterContainer/SettingsPanel/SettingDivider/MasterRow/MasterSlider
@onready var sfx_slider: HSlider = $Root/CenterContainer/SettingsPanel/SettingDivider/SFXRow/SFXSlider
@onready var bgm_slider: HSlider = $Root/CenterContainer/SettingsPanel/SettingDivider/BGMRow/BGMSlider

@onready var master_volume: LineEdit = $Root/CenterContainer/SettingsPanel/SettingDivider/MasterRow/Volume
@onready var sfx_volume: LineEdit = $Root/CenterContainer/SettingsPanel/SettingDivider/SFXRow/Volume
@onready var bgm_volume: LineEdit = $Root/CenterContainer/SettingsPanel/SettingDivider/BGMRow/Volume

@onready var master_mute: Button = $Root/CenterContainer/SettingsPanel/SettingDivider/MasterRow/Mute
@onready var sfx_mute: Button = $Root/CenterContainer/SettingsPanel/SettingDivider/SFXRow/Mute
@onready var bgm_mute: Button = $Root/CenterContainer/SettingsPanel/SettingDivider/BGMRow/Mute

var _volume_margin_defaults: Dictionary = {}


func _ready() -> void:
	for slider in [master_slider, sfx_slider, bgm_slider]:
		slider.focus_mode = Control.FOCUS_ALL
	
	_init_volume(master_slider, master_volume, SettingsManager.master_volume)
	_init_volume(sfx_slider, sfx_volume, SettingsManager.sfx_volume)
	_init_volume(bgm_slider, bgm_volume, SettingsManager.bgm_volume)
	
	master_slider.value_changed.connect(_on_slider_value_changed.bind(master_volume, "master"))
	sfx_slider.value_changed.connect(_on_slider_value_changed.bind(sfx_volume, "sfx"))
	bgm_slider.value_changed.connect(_on_slider_value_changed.bind(bgm_volume, "bgm"))
	
	_connect_volume_edit(master_volume, master_slider, "master")
	_connect_volume_edit(sfx_volume, sfx_slider, "sfx")
	_connect_volume_edit(bgm_volume, bgm_slider, "bgm")
	
	master_mute.pressed.connect(_on_mute_pressed.bind("master"))
	sfx_mute.pressed.connect(_on_mute_pressed.bind("sfx"))
	bgm_mute.pressed.connect(_on_mute_pressed.bind("bgm"))
	
	_setup_mute_hover()
	_refresh_mute_buttons()
	
	# 每次打开或关闭设置菜单时执行对应处理。
	visibility_changed.connect(_on_settings_visibility_changed)
	
	# 为设置菜单的 3×3 控件套用公共焦点规则。
	FOCUS_GRID.setup_grid([
		[master_slider, master_volume, master_mute],
		[sfx_slider, sfx_volume, sfx_mute],
		[bgm_slider, bgm_volume, bgm_mute]
	])
	
	_refresh_down_navigation()

func _on_slider_value_changed(value: float, edit: LineEdit, volume_type: String) -> void:
	SettingsManager._set_volume(volume_type, value / 100.0)
	edit.text = str(roundi(value)) + "%"

func _on_close_button_pressed() -> void:
	UIManager.hide_hint()
	UIManager.close_panel(self)

func _on_mute_pressed(volume_type: String) -> void:
	var new_state: bool = not SettingsManager._is_muted(volume_type)
	
	SettingsManager._set_muted(volume_type, new_state)
	_refresh_mute_buttons()
	
	# 点击静音后，提示立即变成「取消静音」
	var button: Button = _get_mute_button(volume_type)
	_show_mute_hint(volume_type, button != null and button.is_hovered())

# 在百分比输入框获得焦点时，用上下键调整对应音量。
func _input(event: InputEvent) -> void:
	if not visible or not UIManager.is_top(self):
		return
		
	if not (event is InputEventKey):
		return
		
	var key_event: InputEventKey = event
	
	if not key_event.pressed:
		return
		
	if key_event.keycode != KEY_UP and key_event.keycode != KEY_DOWN:
		return
		
	# 找出当前正在编辑的是哪个百分比输入框。
	var focused: Control = get_viewport().gui_get_focus_owner()
	
	# 结束文字编辑后，把上下键还给焦点导航。
	if focused is LineEdit:
		if not (focused as LineEdit).is_editing():
			return
			
	var slider: HSlider
	
	if focused == master_volume:
		slider = master_slider
	elif focused == sfx_volume:
		slider = sfx_slider
	elif focused == bgm_volume:
		slider = bgm_slider
	else:
		return
		
	# 上键增加 1%，下键减少 1%。
	var change: float = 1.0 if key_event.keycode == KEY_UP else -1.0
	
	slider.value = clampf(
		slider.value + change,
		slider.min_value,
		slider.max_value
	)
	
	# 阻止同一个方向键再触发其他 GUI 操作。
	get_viewport().set_input_as_handled()

func _init_volume(slider: HSlider, edit: LineEdit, ratio: float) -> void:
	slider.set_value_no_signal(ratio * 100.0)
	edit.text = str(roundi(slider.value)) + "%"

func _connect_volume_edit(edit: LineEdit, slider: HSlider, volume_type: String) -> void:
	edit.text_submitted.connect(_on_volume_submitted.bind(edit, slider, volume_type))
	edit.focus_exited.connect(_on_volume_focus_exited.bind(edit, slider, volume_type))
	_setup_volume_margin(edit, slider)

func _on_volume_submitted(_text: String, edit: LineEdit, slider: HSlider, volume_type: String) -> void:
	_on_volume_focus_exited(edit, slider, volume_type)
	edit.unedit()

	# 提交后文字已经变成标准百分比，重新计算居中边距
	_apply_volume_margin.call_deferred(edit)

func _on_volume_focus_exited(edit: LineEdit, slider: HSlider, volume_type: String) -> void:
	var input_text: String = edit.text.strip_edges().replace("%", "").strip_edges()
	
	if input_text.is_valid_int():
		var new_value: int = clampi(int(input_text), 0, 100)
		
		slider.set_value_no_signal(float(new_value))
		SettingsManager._set_volume(volume_type, float(new_value) / 100.0)
		
	edit.text = str(roundi(slider.value)) + "%"

func _setup_volume_margin(edit: LineEdit, slider: HSlider) -> void:
	# 保持控件宽度，不让内边距变化挤压滑条
	edit.add_theme_constant_override("minimum_character_width", 1)
	
	# 各输入框独立使用样式，保留原有配色
	var style: StyleBox = edit.get_theme_stylebox("normal").duplicate()
	_volume_margin_defaults[edit] = style.content_margin_right
	edit.add_theme_stylebox_override("normal", style)
	
	edit.focus_entered.connect(_apply_volume_margin.bind(edit))
	edit.text_changed.connect(_on_volume_text_changed.bind(edit))
	edit.focus_exited.connect(_restore_volume_margin.bind(edit))
	slider.value_changed.connect(_on_volume_slider_changed.bind(edit))

func _on_volume_text_changed(_text: String, edit: LineEdit) -> void:
	_apply_volume_margin(edit)

func _on_volume_slider_changed(_value: float, edit: LineEdit) -> void:
	_apply_volume_margin(edit)

func _apply_volume_margin(edit: LineEdit) -> void:
	if not edit.has_focus():
		return
		
	var font: Font = edit.get_theme_font("font")
	var font_size: int = edit.get_theme_font_size("font_size")
	
	# 测量实际文字宽度，比直接判断字符数更准确
	var text_width: float = font.get_string_size(
		edit.text,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		font_size
	).x
	
	var style: StyleBox = edit.get_theme_stylebox("normal")
	
	# 根据输入框宽度和文字宽度动态调整
	style.content_margin_right = maxf(
		2.0, 
		(edit.size.x - text_width) * 0.5
	)

func _restore_volume_margin(edit: LineEdit) -> void:
	var style: StyleBox = edit.get_theme_stylebox("normal")
	style.content_margin_right = float(_volume_margin_defaults[edit])

func _on_settings_visibility_changed() -> void:
	if visible:
		var focused: Control = get_viewport().gui_get_focus_owner()
		if focused != null:
			focused.release_focus()
	else:
		UIManager.hide_hint()

func _refresh_mute_button(button: Button, muted: bool, inherited: bool) -> void:
	button.text = ""
	button.icon = ICON_SOUND_OFF if muted else ICON_SOUND_ON
	button.disabled = inherited
	button.tooltip_text = ""

func _refresh_mute_buttons() -> void:
	var master_is_muted: bool = SettingsManager._is_muted("master")
	
	_refresh_mute_button(
		master_mute,
		master_is_muted,
		false
	)
	
	_refresh_mute_button(
		sfx_mute,
		master_is_muted or SettingsManager._is_muted("sfx"),
		master_is_muted
	)
	
	_refresh_mute_button(
		bgm_mute,
		master_is_muted or SettingsManager._is_muted("bgm"),
		master_is_muted
	)
	
	_refresh_down_navigation()

func _setup_mute_hover() -> void:
	_setup_one_mute_hover(master_mute, "master")
	_setup_one_mute_hover(sfx_mute, "sfx")
	_setup_one_mute_hover(bgm_mute, "bgm")

func _setup_one_mute_hover(button: Button, volume_type: String) -> void:
	UIManager.bind_hint(
		button,
		_show_mute_hint.bind(volume_type, true),
		_show_mute_hint.bind(volume_type, false)
	)

func _get_mute_button(volume_type: String) -> Button:
	match volume_type:
		"master":
			return master_mute
		"sfx":
			return sfx_mute
		"bgm":
			return bgm_mute
	return null

# 复用 UIManager 显示静音提示
func _show_mute_hint(volume_type: String, from_mouse: bool = true) -> void:
	var button: Button = _get_mute_button(volume_type)
	if button == null:
		return
		
	var hint_text: String
	if volume_type != "master" and SettingsManager._is_muted("master"):
		hint_text = "主音量已静音"
	elif SettingsManager._is_muted(volume_type):
		hint_text = "取消静音"
	else:
		hint_text = "点击静音"
		
	UIManager.show_hint(hint_text, button, from_mouse)

# 设置菜单初始无焦点，首次按方向键唤醒
func _unhandled_input(event: InputEvent) -> void:
	if not visible or not UIManager.is_top(self):
		return

	FOCUS_GRID.wake_first_on_direction(event, get_viewport(), [
		master_slider, master_volume, master_mute,
		sfx_slider, sfx_volume, sfx_mute,
		bgm_slider, bgm_volume, bgm_mute
	])

# 只补 ↓ 的路径：三列末尾依次接到下一列
# 主音量静音时，跳过被禁用的子音量静音按钮
func _refresh_down_navigation() -> void:
	bgm_slider.focus_neighbor_bottom = bgm_slider.get_path_to(master_volume)
	bgm_volume.focus_neighbor_bottom = bgm_volume.get_path_to(master_mute)
	
	var usable_mutes: Array[Button] = []
	for button in [master_mute, sfx_mute, bgm_mute]:
		if not button.disabled:
			usable_mutes.append(button)
			
	for i in range(usable_mutes.size()):
		var current: Button = usable_mutes[i]
		var target: Control = master_slider
		if i + 1 < usable_mutes.size():
			target = usable_mutes[i + 1]
		current.focus_neighbor_bottom = current.get_path_to(target)
