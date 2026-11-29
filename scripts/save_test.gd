extends Control

@onready var test_label: Label = $TestLabel

enum Mode { NONE, SAVE, LOAD }
var _mode := Mode.NONE
var _test_enabled := false

func _ready() -> void:
	_test_enabled = _is_test_project()
	if not _test_enabled:
		test_label.text = "未启用隔离测试"
		push_warning("请使用 tools/save_lab/run.py 启动测试场景。")
		return
	_refresh_label()

# 同时核对测试工程和实际 user://，不允许回退到正式路径。
func _is_test_project() -> bool:
	var name_in_config := str(ProjectSettings.get_setting("application/config/custom_user_dir_name", ""))
	var project_dir := ProjectSettings.globalize_path("res://").simplify_path().trim_suffix("/")
	var user_dir := ProjectSettings.globalize_path("user://").simplify_path().trim_suffix("/")
	return (
		ProjectSettings.get_setting("application/config/use_custom_user_dir", false)
		and name_in_config.begins_with("AloneLife-SaveLab-")
		and user_dir.get_file() == name_in_config
		and user_dir == OS.get_environment("ALONELIFE_LAB_USER")
		and project_dir == OS.get_environment("ALONELIFE_LAB_PROJECT")
	)

func _refresh_label() -> void:
	test_label.text = str(SaveManager.save_data.day)

# 只有读取成功才刷新显示；把管理器的结果原样返回。
func _send_path(slot: int) -> bool:
	if not _test_enabled or _mode == Mode.NONE:
		return false
	if _mode == Mode.SAVE:
		return SaveManager._save_game(slot)
	var loaded := SaveManager._load_game(slot)
	if loaded:
		_refresh_label()
	return loaded

func _on_save_pressed() -> void:
	_mode = Mode.SAVE

func _on_load_pressed() -> void:
	_mode = Mode.LOAD

func _on_change_pressed() -> void:
	if _test_enabled:
		SaveManager.save_data.day += 1
		_refresh_label()

func _on_restart_pressed() -> void:
	if _test_enabled:
		SaveManager.save_data.day = 1
		_refresh_label()

func _try_slot(slot: int) -> void:
	if not _send_path(slot):
		push_warning("测试槽 %d 操作未完成；请检查隔离环境、模式和存档。" % slot)

func _on_save_data_1_pressed() -> void:
	_try_slot(1)

func _on_save_data_2_pressed() -> void:
	_try_slot(2)

func _on_save_data_3_pressed() -> void:
	_try_slot(3)

func _on_save_data_4_pressed() -> void:
	_try_slot(4)

func _on_save_data_5_pressed() -> void:
	_try_slot(5)
