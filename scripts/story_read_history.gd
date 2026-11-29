extends Node

var read_keys: Dictionary = {}


# 判断对白是否已读
func is_read(key: String) -> bool:
	return not key.is_empty() and read_keys.has(key)

# 记录已读对白
func mark_read(key: String) -> void:
	if not key.is_empty():
		read_keys[key] = true
