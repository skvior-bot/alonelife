extends Node

var ok_count := 0
var fail_count := 0

func check(condition: bool, label: String) -> void:
	if condition:
		ok_count += 1
	else:
		fail_count += 1
	print("PASS " if condition else "FAIL ", label)

func frames(n := 4) -> void:
	for i in range(n):
		await get_tree().process_frame

func key(code: Key, down := true, echo := false, ctrl := false, shift := false) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = down
	ev.echo = echo
	ev.ctrl_pressed = ctrl
	ev.shift_pressed = shift
	get_viewport().push_input(ev, true)

func tap(code: Key) -> void:
	key(code)
	key(code, false)

func motion(p: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = p
	ev.global_position = p
	ev.relative = Vector2(1, 1)
	get_viewport().push_input(ev, true)

func click(p: Vector2) -> void:
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.position = p
		ev.global_position = p
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		get_viewport().push_input(ev, true)

# Finish all display pages without advancing the source dialogue.
# The caller must be in the normal, unblocked presentation state.
func complete_current_line(box) -> bool:
	for i in range(box._dialogue_pages.size() * 2 + 1):
		if not box.line_active:
			return false
		if not box.is_typing and not box.has_more_pages():
			return true
		box.request_advance()
	return false

func _ready() -> void:
	run.call_deferred()

# All suites must be launched by the disposable-project runner.
func require_isolation() -> bool:
	var expected := OS.get_environment("ALONELIFE_REVIEW_USER").replace("\\", "/").trim_suffix("/").simplify_path()
	var actual := OS.get_user_data_dir().replace("\\", "/").trim_suffix("/").simplify_path()
	var expected_project := OS.get_environment("ALONELIFE_REVIEW_PROJECT").replace("\\", "/").trim_suffix("/").simplify_path()
	var actual_project := ProjectSettings.globalize_path("res://").replace("\\", "/").trim_suffix("/").simplify_path()
	print("ISOLATION ", actual)
	if OS.get_name() == "Windows":
		expected = expected.to_lower()
		actual = actual.to_lower()
		expected_project = expected_project.to_lower()
		actual_project = actual_project.to_lower()
	if expected.is_empty() or expected_project.is_empty() or actual != expected or actual_project != expected_project:
		push_error("Review requires an isolated project and user directory")
		get_tree().quit(2)
		return false
	return true

func run() -> void:
	if not require_isolation():
		return
	get_tree().change_scene_to_file("res://scenes/prologue.tscn")
	await get_tree().scene_changed
	var scene := get_tree().current_scene
	var dc = scene.get_node("DialogueController")
	var box = dc.dialogue_box
	var panel = dc.backlog_panel
	var hint = dc.hide_hint
	var read_key := JSON.stringify(["review", "read"])
	var fresh_key := JSON.stringify(["review", str(Time.get_ticks_usec())])
	StoryReadHistory.mark_read(read_key)
	var lines: Array[Dictionary] = [
		{"text": "长段对白".repeat(16), "speaker":"测试", "read_key":read_key},
		{"text":"最后一句".repeat(12), "speaker":"", "read_key":fresh_key}
	]
	dc.play(lines, "章")
	tap(KEY_A)
	tap(KEY_CTRL)
	check(dc.skip_enabled and dc.auto_play_enabled, "auto and read skip enabled via shortcuts")
	tap(KEY_X)
	var chars: int = box.dialogue_text.visible_characters
	await get_tree().create_timer(0.12).timeout
	check(dc.skip_enabled and dc.auto_play_enabled and box.dialogue_text.visible_characters == chars and box.playback_suspended, "hidden typing frozen at skip speed")
	for i in range(10):
		tap(KEY_TAB)
		tap(KEY_ESCAPE)
	check(box.manually_hidden and box.playback_suspended and not panel.visible, "ten same-frame opens and closes preserve hidden")
	tap(KEY_X)
	if not complete_current_line(box):
		push_error("Boundary could not finish source dialogue pages")
		get_tree().quit(2)
		return
	await frames()
	tap(KEY_TAB)
	var left: float = dc.advance_timer.time_left
	await get_tree().create_timer(0.56).timeout
	check(dc.advance_timer.paused and left > 0 and is_equal_approx(dc.advance_timer.time_left, left) and dc.line_index == 0, "combined skip and auto timer freezes beyond expiry in backlog")
	tap(KEY_ESCAPE)
	tap(KEY_X)
	tap(KEY_TAB)
	tap(KEY_ESCAPE)
	await get_tree().create_timer(0.56).timeout
	check(dc.advance_timer.paused and dc.skip_enabled and dc.auto_play_enabled and is_equal_approx(left, dc.advance_timer.time_left), "hidden plus backlog retains remaining timer and both modes")
	tap(KEY_X)
	await get_tree().create_timer(left + 0.12).timeout
	check(dc.line_index == 1 and box.is_typing and not dc.skip_enabled and dc.auto_play_enabled, "resumed once to unread final line with auto retained")
	tap(KEY_A)
	tap(KEY_CTRL)
	check(not dc.skip_enabled and UIManager._tooltip.visible and UIManager._tooltip.text == "仅可快进已读剧情", "unread ctrl refused with tooltip")
	if not complete_current_line(box):
		push_error("Boundary could not finish final source dialogue pages")
		get_tree().quit(2)
		return
	tap(KEY_TAB)
	check(panel.visible and DialogueHistory.get_count() == 2 and dc.line_index == 1, "finished typing last line is in backlog")
	key(KEY_TAB, true, true)
	key(KEY_X, true, false, true)
	check(panel.visible, "echo Tab and Ctrl-X keep modal")
	tap(KEY_ESCAPE)
	var finished := [0]
	dc.finished.connect(func(): finished[0] += 1)
	tap(KEY_SPACE)
	tap(KEY_TAB)
	check(not box.line_active and not panel.visible and finished[0] == 1 and DialogueHistory.get_count() == 2, "sequence ended once; Tab no longer reopens")
	dc.play(lines)
	get_viewport().gui_release_focus()
	key(KEY_CTRL)
	key(KEY_X, true, false, true)
	key(KEY_X, false, false, true)
	key(KEY_CTRL, false)
	check(not dc.skip_enabled and not box.manually_hidden, "Ctrl-X cancels both actions")
	key(KEY_CTRL)
	key(KEY_SPACE, true, false, true)
	key(KEY_SPACE, false, false, true)
	key(KEY_CTRL, false)
	check(box.is_typing and dc.line_index == 0 and not dc.skip_enabled, "Ctrl-Space leaves dialogue typing")
	dc.play(lines)
	key(KEY_CTRL)
	await get_tree().create_timer(1.1).timeout
	key(KEY_CTRL, true, true)
	check(not dc.skip_enabled, "holding Ctrl does not repeat before release")
	key(KEY_CTRL, false)
	print("PROBE held Ctrl release skip=", dc.skip_enabled)
	dc._set_skip(false)
	key(KEY_TAB, true, false, false, true)
	check(not panel.visible, "Shift-Tab does not open backlog")
	get_viewport().gui_release_focus()
	tap(KEY_X)
	key(KEY_X, true, true)
	check(box.manually_hidden, "held X echo does not restore")
	var p: Vector2 = hint.hover_area.get_global_rect().get_center()
	motion(p)
	await frames(1)
	check(UIManager._tooltip.visible and UIManager._tooltip.text == "对话框隐藏中", "hover displays tooltip")
	click(p)
	check(not box.manually_hidden and not UIManager._tooltip.visible and box.is_typing and dc.line_index == 0, "arrow click clears tooltip and preserves typing")
	tap(KEY_X)
	motion(p + Vector2(80, -80))
	motion(p)
	await get_tree().create_timer(1.65).timeout
	check(not hint.visible and not UIManager._tooltip.visible and box.manually_hidden, "fade dismisses tooltip without restoring dialogue")
	tap(KEY_X)
	for n in [100, 1000, 3000]:
		DialogueHistory.clear()
		for i in range(n):
			DialogueHistory.append_dialogue("样本", "长句测试。".repeat(12), "压测")
		var t := Time.get_ticks_usec()
		tap(KEY_TAB)
		var t_open := Time.get_ticks_usec()
		await frames()
		var t_settled := Time.get_ticks_usec()
		var bar: VScrollBar = panel.scroll.get_v_scroll_bar()
		check(panel.entries.get_child_count() == 26 and absf(bar.value - (bar.max_value-bar.page)) <= 2, "latest at %d" % n)
		tap(KEY_HOME)
		tap(KEY_PAGEDOWN)
		check(bar.value > 0 and bar.value < bar.max_value-bar.page, "page down at %d" % n)
		tap(KEY_END)
		check(absf(bar.value-(bar.max_value-bar.page)) <= 2, "End at %d" % n)
		print("PERF n=%d open_ms=%.1f after_four_frames_ms=%.1f range=%.0f" % [n, (t_open-t)/1000.0,(t_settled-t)/1000.0,bar.max_value-bar.page])
		tap(KEY_ESCAPE)
	DialogueHistory.clear()
	DialogueHistory.append_dialogue("样本","保留","章")
	# Deliberately exit while the scroll coroutine is pending and previous focus is held.
	scene.get_node("ReturnMain").grab_focus()
	tap(KEY_TAB)
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")
	await get_tree().scene_changed
	await frames()
	check(DialogueHistory.get_count() == 1, "ordinary scene switch preserves history")
	check(not UIManager.has_blocking_ui() and UIManager._panels.is_empty() and UIManager._focus_before_panel.is_empty(), "exiting with open panel releases modal and its focus mapping")
	var prev := SaveManager.save_data
	var before := DialogueHistory.get_entries()
	check(not GameSession.resume_game(5) and DialogueHistory.get_entries() == before and SaveManager.save_data == prev, "missing slot preserves session and history")
	GameSession.start_new_game()
	await get_tree().scene_changed
	check(DialogueHistory.get_count() == 0, "new game clears history")
	DialogueHistory.append_dialogue("", "新会话", "章")
	SaveManager.save_data.resume_point = "other"
	check(SaveManager._save_game(2), "write isolated nonresumable slot")
	SaveManager.save_data.resume_point = "prologue"
	prev = SaveManager.save_data
	check(not GameSession.resume_game(2) and DialogueHistory.get_count() == 1 and SaveManager.save_data == prev, "unsupported resume point preserves session")
	check(SaveManager._save_game(1), "write isolated resumable slot")
	check(GameSession.resume_game(1), "resume supported slot")
	await get_tree().scene_changed
	check(DialogueHistory.get_count() == 0 and get_tree().current_scene.scene_file_path.ends_with("prologue.tscn"), "successful load clears history and enters prologue")
	check(StoryReadHistory.is_read(read_key), "permanent read status survives scene/load/new game")
	print("RESULT ", ok_count, " passed / ", fail_count, " failed")
	get_tree().quit(1 if fail_count else 0)
