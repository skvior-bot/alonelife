extends Node

const SAVE_PATH: String = "user://settings.cfg"

var master_volume: float = 0.5
var sfx_volume: float = 0.4
var bgm_volume: float = 0.3

var master_muted: bool = false
var sfx_muted: bool = false
var bgm_muted: bool = false

func _ready() -> void:
	_load_settings()
	
	if AudioServer.get_bus_index("SFX") == -1:
		push_warning("找不到 SFX 音频总线")
		
	if AudioServer.get_bus_index("BGM") == -1:
		push_warning("找不到 BGM 音频总线")

func _set_volume(volume_type: String, value: float) -> void:
	var new_value: float = clampf(value, 0.0, 1.0)
	
	match volume_type:
		"master":
			master_volume = new_value
		"sfx":
			sfx_volume = new_value
		"bgm":
			bgm_volume = new_value
		_:
			push_error("未知的音量类型：" + volume_type)
			return
			
	_apply_volume()
	_save_settings()

func _apply_volume() -> void:
	_apply_bus_volume("Master", master_volume)
	_apply_bus_volume("SFX", sfx_volume)
	_apply_bus_volume("BGM", bgm_volume)

func _apply_bus_volume(bus_name: String, value: float) -> void:
	var bus_index: int = AudioServer.get_bus_index(bus_name)
	
	if bus_index == -1:
		return
		
	AudioServer.set_bus_volume_linear(bus_index, value)

func _save_settings() -> void:
	var config := ConfigFile.new()
	
	config.load(SAVE_PATH)
	
	config.set_value("audio", "master_volume", master_volume)
	config.set_value("audio", "sfx_volume", sfx_volume)
	config.set_value("audio", "bgm_volume", bgm_volume)
	
	config.set_value("audio", "master_muted", master_muted)
	config.set_value("audio", "sfx_muted", sfx_muted)
	config.set_value("audio", "bgm_muted", bgm_muted)
	
	var error: Error = config.save(SAVE_PATH)
	
	if error != OK:
		push_error("设置保存失败！错误码：" + str(error))

func _load_settings() -> void:
	var config := ConfigFile.new()
	var error: Error = config.load(SAVE_PATH)
	
	if error == OK:
		master_volume = clampf(
			float(config.get_value("audio", "master_volume", master_volume)),
			0.0, 1.0
		)
		
		sfx_volume = clampf(
			float(config.get_value("audio", "sfx_volume", sfx_volume)),
			0.0, 1.0
		)
		
		bgm_volume = clampf(
			float(config.get_value("audio", "bgm_volume", bgm_volume)),
			0.0, 1.0
		)
		
		master_muted = bool(config.get_value("audio", "master_muted", false))
		sfx_muted = bool(config.get_value("audio", "sfx_muted", false))
		bgm_muted = bool(config.get_value("audio", "bgm_muted", false))
		
	elif error != ERR_FILE_NOT_FOUND:
		push_warning("设置读取失败，使用默认音量")
		
	_apply_volume()
	_apply_mutes()

func _set_muted(volume_type: String, muted: bool) -> void:
	match volume_type:
		"master":
			master_muted = muted
		"sfx":
			sfx_muted = muted
		"bgm":
			bgm_muted = muted
		_:
			push_error("未知的音量类型：" + volume_type)
			return 
			
	_apply_mutes()
	_save_settings()

func _is_muted(volume_type: String) -> bool:
	match volume_type:
		"master":
			return master_muted
		"sfx":
			return sfx_muted
		"bgm":
			return bgm_muted
			
	return false

func _apply_mutes() -> void:
	_apply_bus_mute("Master", master_muted)
	_apply_bus_mute("SFX", sfx_muted)
	_apply_bus_mute("BGM", bgm_muted)

func _apply_bus_mute(bus_name: String, muted: bool) -> void:
	var bus_index: int = AudioServer.get_bus_index(bus_name)

	if bus_index != -1:
		AudioServer.set_bus_mute(bus_index, muted)
