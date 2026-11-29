class_name SaveData
extends RefCounted

var day: int = 1						#<0
var time_hour: int = 8					#0-24 
var time_minu: int = 30					#0-60
var money: int = 300					#<=0
var stamina: int = 60					#0-100
var inspiration:int = 40					#0-100
var week:int = 1						#1-7
var time_period:String = "早上"			#早上 下午 傍晚 夜晚 深夜
var player_name: String = "殇可"

# 游戏流程（V2）
var game_phase: String = "opening"
var story_step: String = "opening_home"
var resume_point: String = "prologue"
var hundred_day_start: int = 0

# 自动整理所有脚本变量，生成字典
func to_dict() -> Dictionary:
	var result: Dictionary = {}
	
	for property_info in get_property_list():
		if (int(property_info["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0:
			continue
			
		var key: String = str(property_info["name"])
		result[key] = get(key)
		
	return result

# 从字典恢复数据
func apply_dict(data: Dictionary) -> bool:
	var values: Dictionary = {}
	var defaults: SaveData = SaveData.new()
	
	for property_info in get_property_list():
		if (int(property_info["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0:
			continue
			
		var key: String = str(property_info["name"])
		var value: Variant = data.get(key, defaults.get(key))
		var required_type: int = int(property_info["type"])
		
		# JSON 中的整数会被解析成 float
		if required_type == TYPE_INT:
			if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT:
				push_warning("字段不是数字：" + key)
				return false
				
			if float(value) != floor(float(value)):
				push_warning("字段不是整数：" + key)
				return false
				
			value = int(value)
			
		elif typeof(value) != required_type:
			push_warning("字段类型错误：" + key)
			return false
			
		values[key] = value
		
	# 所有字段检查完毕，才真正修改变量
	for key in values:
		set(key, values[key])
		
	return true
