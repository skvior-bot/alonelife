extends CanvasLayer

@export_range(0.0, 5.0, 0.1) var hold_seconds: float = 1.2
@export_range(0.05, 1.0, 0.05) var fade_seconds: float = 0.25

@onready var arrow: TextureRect = $Arrow
@onready var hover_area: Control = $HoverArea

var _fade_tween: Tween


func _ready() -> void:
	# 编辑器可见；进入游戏时仍然默认隐藏。
	hide()
	hover_area.mouse_entered.connect(_on_arrow_mouse_entered)
	hover_area.mouse_exited.connect(_on_arrow_mouse_exited)

func present() -> void:
	dismiss()
	arrow.modulate.a = 1.0
	show()
	_fade_tween = create_tween()
	_fade_tween.tween_interval(hold_seconds)
	_fade_tween.tween_property(arrow, "modulate:a", 0.0, fade_seconds)
	_fade_tween.tween_callback(_finish_fade)

func _finish_fade() -> void:
	UIManager.hide_hint(hover_area, true)
	hide()

func dismiss() -> void:
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = null
	UIManager.hide_hint(hover_area, true)
	hide()

func _on_arrow_mouse_entered() -> void:
	if visible and arrow.modulate.a > 0.05:
		UIManager.show_hint("对话框隐藏中", hover_area, true)

func _on_arrow_mouse_exited() -> void:
	UIManager.hide_hint(hover_area, true)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		dismiss()
