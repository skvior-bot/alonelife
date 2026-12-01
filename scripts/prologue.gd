extends Control

@onready var dialogue_controller = $DialogueController


func _ready() -> void:
	dialogue_controller.play_from_json("res://data/story/prologue.json", "独居生活 · 序章")

# 返回主菜单
func _on_return_main_pressed() -> void:
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")
