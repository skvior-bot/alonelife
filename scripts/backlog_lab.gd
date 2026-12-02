extends Control

const BACKLOG_SCENE := preload("res://scenes/backlog_panel.tscn")
const RECORD_COUNT: int = 100


func _ready() -> void:
	DialogueHistory.clear()
	_generate_history()

	var panel = BACKLOG_SCENE.instantiate()
	add_child(panel)

	var button := Button.new()
	button.text = "打开回顾（%d 条）" % RECORD_COUNT
	button.position = Vector2(24, 24)
	add_child(button)
	button.pressed.connect(func() -> void:
		panel.open()
	)

	panel.open()

# 生成跨日、跨地点和不同长度的测试记录。
func _generate_history() -> void:
	for i in range(RECORD_COUNT):
		var day: int = floori(float(i) / 50.0) + 1
		var day_index: int = i % 50
		var visit: int = 0

		if day % 2 == 1:
			if day_index >= 35:
				visit = 2
			elif day_index >= 15:
				visit = 1
		elif day_index >= 25:
			visit = 1

		var bookstore: bool = visit == 1
		var minute: int = 480 + day_index * 5

		var context: Dictionary = {
			"layer": "life",
			"day": day,
			"week": (day - 1) % 7 + 1,
			"time_hour": floori(float(minute) / 60.0),
			"time_minu": minute % 60,
			"location_id": "bookstore" if bookstore else "bedroom",
			"location_name": "商业街 · 书店" if bookstore else "公寓 · 卧室",
			"visit_id": (day - 1) * 3 + visit + 1
		}

		var prefix: String = "[%03d] " % (i + 1)

		match i % 4:
			0:
				DialogueHistory.append_event(
					prefix + "阅读书籍", "", context
				)
			1:
				DialogueHistory.append_dialogue(
					"GPT", prefix + "早上好喵！", "", context
				)
			2:
				DialogueHistory.append_dialogue(
					"", prefix + "窗外渐渐安静下来。", "", context
				)
			3:
				DialogueHistory.append_dialogue(
					"GPT",
					prefix + "今天也一起制作游戏吧！虽然还有很多事情需要完成，不过我们已经在一点一点地接近自己想要的世界了喵。",
					"", context
				)
