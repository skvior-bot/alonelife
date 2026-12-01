extends Node

const PROLOGUE_SCENE: String = "res://scenes/prologue.tscn"

var resume_error: String = ""
var _history_location_id: String = ""
var _history_location_name: String = ""
var _history_visit_id: int = 0


# 开始一次新的生活地点访问。
func begin_life_visit(location_id: String, location_name: String) -> void:
	if location_id.is_empty() or location_name.is_empty():
		return
		
	_history_visit_id += 1
	_history_location_id = location_id
	_history_location_name = location_name

# 结束当前生活地点访问。
func end_life_visit() -> void:
	_history_location_id = ""
	_history_location_name = ""

# 重置本次会话的地点访问记录。
func _reset_history_visit() -> void:
	end_life_visit()
	_history_visit_id = 0

# 开始新的游戏会话
func start_new_game() -> void:
	resume_error = ""
	var error: Error = get_tree().change_scene_to_file(PROLOGUE_SCENE)
	
	if error != OK:
		push_error("无法进入序章：" + error_string(error))
		return
		
	SaveManager.save_data = SaveData.new()
	SaveManager.last_load_source = ""
	_reset_history_visit()
	DialogueHistory.clear()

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
				DialogueHistory.clear()
				_reset_history_visit()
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

# 获取当前游戏上下文快照。
func get_history_context() -> Dictionary:
	var data: SaveData = SaveManager.save_data
	var context: Dictionary = {
		"game_phase": data.game_phase,
		"story_step": data.story_step
	}
	
	if not _history_location_id.is_empty():
		context["layer"] = "life"
		context["day"] = data.day
		context["week"] = data.week
		context["time_hour"] = data.time_hour
		context["time_minu"] = data.time_minu
		context["location_id"] = _history_location_id
		context["location_name"] = _history_location_name
		context["visit_id"] = _history_visit_id
		
	elif data.game_phase == "opening" and data.story_step == "opening_home" and data.resume_point == "prologue":
		context["layer"] = "life"
		context["chapter_id"] = "prologue"
		
	return context
