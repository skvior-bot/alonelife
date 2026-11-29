extends Control

const FOCUS_NAV = preload("res://scripts/ui_focus_navigation.gd")

@onready var settings_menu: CanvasLayer = $SettingsMenu
@onready var save_menu: SaveMenu = $SaveMenu

@onready var start_button: Button = $MenuButtons/Start
@onready var continue_button: Button = $MenuButtons/Continue
@onready var setting_button: Button = $MenuButtons/Setting
@onready var exit_button: Button = $MenuButtons/Exit

func _ready() -> void:
	get_window().min_size = Vector2i(800, 450)
	settings_menu.hide()
	save_menu.hide()
	
	FOCUS_NAV.setup_column([
		start_button,
		continue_button,
		setting_button,
		exit_button
	], true)

# 无焦点时按方向键唤醒主菜单键盘导航
func _unhandled_input(event: InputEvent) -> void:
	if settings_menu.visible or save_menu.visible:
		return
		
	FOCUS_NAV.wake_first_on_direction(event, get_viewport(), [
		start_button,
		continue_button,
		setting_button,
		exit_button
	])

# 主菜单也使用统一的 Esc / 右键取消焦点规则
func _input(event: InputEvent) -> void:
	# 有子菜单时，由 UIManager 处理
	if settings_menu.visible or save_menu.visible:
		return
		
	UIManager.consume_back_for_focus(event, self)

func _on_start_pressed() -> void:
	GameSession.start_new_game()

func _on_continue_pressed() -> void:
	save_menu.open_with_mode(SaveMenu.SaveMode.LOAD)

func _on_setting_pressed() -> void:
	UIManager.open_panel(settings_menu)

func _on_exit_pressed() -> void:
	get_tree().quit()
