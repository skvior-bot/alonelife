extends Node

const PROLOGUE_SCENE: String = "res://scenes/prologue.tscn"

var resume_error: String = ""

# 开始新的游戏会话
func start_new_game() -> void:
	resume_error = ""
	var error: Error = get_tree().change_scene_to_file(PROLOGUE_SCENE)
	
	if error != OK:
		push_error("无法进入序章：" + error_string(error))
		return
		
	SaveManager.save_data = SaveData.new()
	SaveManager.last_load_source = ""

# 读取存档并恢复场景；失败时保留原会话。
func resume_game(slot: int, is_auto: bool = false) -> bool:
	resume_error = ""
	var previous_data: SaveData = SaveManager.save_data
	var previous_source: String = SaveManager.last_load_source

	# 先把存档读入独立数据，避免修改原会话对象。
	SaveManager.save_data = SaveData.new()
	if not SaveManager._load_game(slot, is_auto):
		resume_error = "读取失败"
	else:
		var scene_path: String = _get_resume_scene(SaveManager.save_data)
		if scene_path.is_empty():
			resume_error = "暂无法恢复"
		else:
			var error: Error = get_tree().change_scene_to_file(scene_path)
			if error == OK:
				return true
			resume_error = "场景加载失败"
			push_warning("无法恢复游戏场景：" + error_string(error))

	SaveManager.save_data = previous_data
	SaveManager.last_load_source = previous_source
	return false

# 只恢复当前已实现的剧情入口，不猜测旧档或未来剧情的位置。
func _get_resume_scene(data: SaveData) -> String:
	if data.resume_point == "prologue" and data.game_phase == "opening" and data.story_step == "opening_home":
		return PROLOGUE_SCENE
	return ""
