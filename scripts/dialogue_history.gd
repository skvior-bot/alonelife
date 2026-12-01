extends Node

signal history_changed
signal cleared

var _entries: Array[Dictionary] = []
var _next_seq: int = 1


# 兼容现有对白控制器的追加接口。
func append_dialogue(speaker: String, content: String, scene_name: String = "", context: Dictionary = {}) -> void:
	var kind: String = "narration" if speaker.is_empty() else "dialogue"
	var record_context: Dictionary = context.duplicate()
	record_context["scene"] = scene_name
	
	append_record(
		kind,
		record_context,
		{
			"speaker": speaker,
			"text": content
		}
	)

# 统一追加历史记录，并冻结发生时的数据。
func append_record(kind: String, context: Dictionary, payload: Dictionary) -> void:
	if kind not in ["dialogue", "narration", "event"]:
		push_warning("暂不支持的历史记录类型：" + kind)
		return
	
	var content: Variant = payload.get("text", "")
	var speaker: Variant = payload.get("speaker", "")
	
	if not content is String or content.strip_edges().is_empty():
		return
	
	if not speaker is String:
		return
	
	var saved_context: Dictionary = context.duplicate(true)
	
	_entries.append({
		"seq": _next_seq,
		"kind": kind,
		"context": saved_context,
		"payload": payload.duplicate(true)
	})
	
	_next_seq += 1
	history_changed.emit()

# 追加普通事件记录。
func append_event(content: String, scene_name: String = "", context: Dictionary = {}) -> void:
	var record_context: Dictionary = context.duplicate()
	record_context["scene"] = scene_name
	
	append_record(
		"event",
		record_context,
		{
			"text": content
		}
	)

# 返回完整历史快照。
func get_entries() -> Array[Dictionary]:
	return get_page(0, _entries.size())

func get_count() -> int:
	return _entries.size()

# 只复制指定范围的记录，兼容 V1 回顾面板。
func get_page(begin: int, end: int) -> Array[Dictionary]:
	var first: int = clampi(begin, 0, _entries.size())
	var last: int = clampi(end, first, _entries.size())
	var snapshot: Array[Dictionary] = _entries.slice(first, last, 1, true)
	
	for entry in snapshot:
		var context: Dictionary = entry["context"]
		var payload: Dictionary = entry["payload"]
		
		entry["speaker"] = payload.get("speaker", "")
		entry["text"] = payload.get("text", "")
		entry["scene"] = context.get("scene", "")
	
	return snapshot

# 开始新会话或成功读档后清空。
func clear() -> void:
	_next_seq = 1
	
	if _entries.is_empty():
		return
	
	_entries.clear()
	cleared.emit()
	history_changed.emit()
