extends "res://boundary.gd"

const PORTRAIT := preload("res://assets/avatars/GPT.png")

func make_lines(text: String, read_key: String, portrait: Texture2D = null) -> Array[Dictionary]:
	return [{"speaker": "GPT" if portrait != null else "", "text": text, "read_key": read_key, "portrait": portrait}]

func matches_history(text: String) -> bool:
	var history := DialogueHistory.get_entries()
	return history.size() == 1 and history[0].payload.text == text

func wait_for(predicate: Callable, timeout_msec: int = 5000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_msec
	while not bool(predicate.call()) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	return bool(predicate.call())

func run() -> void:
	if not require_isolation():
		return
	get_tree().change_scene_to_file("res://scenes/prologue.tscn")
	await get_tree().scene_changed
	var scene := get_tree().current_scene
	var dc = scene.get_node("DialogueController")
	var box = dc.dialogue_box
	var panel = dc.backlog_panel
	box.characters_per_second = 1.0
	var samples: Array[Dictionary] = [
		{"name":"short", "text":"欢迎回家喵！", "count":1},
		{"name":"two explicit lines", "text":"欢迎回家喵！\n这里是 AloneLife 的新版对话框。", "count":1},
		{"name":"six explicit lines", "text":"第一行\n第二行\n第三行\n第四行\n第五行\n第六行", "count":3, "display":["第一行\n第二行","第三行\n第四行","第五行\n第六行"]},
		{"name":"wrapped Chinese", "text":"今天的天气很好，我们一起去散步吧。".repeat(14), "count":-1},
		{"name":"English and long word", "text":"A little walk through the quiet city. ".repeat(8) + "W".repeat(160), "count":-1},
		{"name":"emoji and combining marks", "text":"旅途 ❤️‍🔥 Café 🌿 ".repeat(20), "count":-1},
		{"name":"CRLF and blank lines", "text":"A\r\nB\r\n\r\nC\r\nD\r\nE", "count":3, "display":["A\nB","\nC","D\nE"]},
		{"name":"trailing newline", "text":"A\nB\n", "count":0}
	]
	for i in range(samples.size()):
		DialogueHistory.clear()
		var sample: Dictionary = samples[i]
		var text: String = sample.text
		var key_: String = JSON.stringify(["pagination", str(i)])
		var portrait: Texture2D = PORTRAIT if i % 2 == 0 else null
		# Also exercise a speakerless line; body size must remain unchanged.
		dc.play(make_lines(text, key_, portrait), "pagination")
		check(box.line_active and box.is_typing and dc.line_index == 0, "same-frame typing: " + sample.name)
		await frames()
		var pages: Array[String] = box._dialogue_pages.duplicate()
		var normalized: String = text.replace("\r\n", "\n").replace("\r", "\n")
		var shape_ok: bool = (
			not pages.is_empty()
			and "".join(pages) == normalized
			and (pages.size() == int(sample.count) if int(sample.count) > 0 else (pages.size() > 1 if int(sample.count) < 0 else true))
		)
		check(shape_ok, "source and page count: " + sample.name)
		var layout_ok: bool = not pages.is_empty()
		var progress_ok: bool = not pages.is_empty()
		var source_offset: int = 0
		var boundaries: PackedInt32Array = TextServerManager.get_primary_interface().string_get_character_breaks(normalized)
		var displayed: Array[String] = []
		for j in range(pages.size()):
			if not box.line_active or dc.line_index != 0 or box._current_page_index != j:
				progress_ok = false
				break
			if box.is_typing:
				box.request_advance()
			await frames(2)
			var label: RichTextLabel = box.dialogue_text
			displayed.append(label.text)
			source_offset += pages[j].length()
			var expected: String = pages[j].trim_suffix("\n") if j + 1 < pages.size() else pages[j]
			layout_ok = layout_ok and (
				label.text == expected
				and label.get_line_count() <= 2
				and label.get_content_height() <= label.size.y + 1.0
				and absf(box.body_frame.size.x - 622.0) <= 1.0
				and absf(box.body_frame.size.y - 136.0) <= 1.0
				and absf(label.size.x - 570.0) <= 1.0
				and not label.fit_content
				and not label.scroll_active
				and (source_offset == 0 or source_offset in boundaries)
			)
			progress_ok = progress_ok and (
				not box.is_typing and not StoryReadHistory.is_read(key_)
				and DialogueHistory.get_count() == (1 if j == pages.size() - 1 else 0)
			)
			if j + 1 < pages.size():
				box.request_advance()
		if sample.has("display"):
			layout_ok = layout_ok and displayed == sample.display
		print("PROBE ", sample.name, " pages=", pages.size(), " body=", box.body_frame.size, " label=", box.dialogue_text.size)
		check(layout_ok, "two-line layout and grapheme boundaries: " + sample.name)
		var whole_ok: bool = progress_ok and matches_history(text)
		if box.line_active and not box.is_typing and not box.has_more_pages():
			box.request_advance()
		check(whole_ok and not box.line_active and dc.line_index == 1 and StoryReadHistory.is_read(key_), "one history and one permanent read: " + sample.name)

	# Freeze the timer after an intermediate page, then resume only once.
	DialogueHistory.clear()
	var multi := "A\nB\nC\nD\nE\nF"
	var pause_key := JSON.stringify(["pagination","pause"])
	dc.auto_wait_seconds = 0.20
	dc.play(make_lines(multi, pause_key, PORTRAIT))
	dc._set_auto_play(true)
	box.request_advance()
	var left: float = dc.advance_timer.time_left
	check(left > 0.0 and box.has_more_pages() and DialogueHistory.get_count() == 0, "intermediate page arms auto without recording")
	tap(KEY_X)
	tap(KEY_TAB)
	await frames()
	await get_tree().create_timer(0.35).timeout
	check(panel.visible and box.playback_suspended and dc.advance_timer.paused and is_equal_approx(left, dc.advance_timer.time_left) and box._current_page_index == 0, "hidden and backlog freeze intermediate page timer")
	tap(KEY_ESCAPE)
	tap(KEY_X)
	var advanced: bool = await wait_for(func(): return box._current_page_index == 1)
	dc._set_auto_play(false)
	check(advanced and dc.line_index == 0 and box.is_typing and DialogueHistory.get_count() == 0, "restored timer advances exactly one display page")
	tap(KEY_X)
	var visible_chars: int = box.dialogue_text.visible_characters
	await get_tree().create_timer(0.15).timeout
	check(box.playback_suspended and box.dialogue_text.visible_characters == visible_chars, "hidden freezes typing on a later page")
	tap(KEY_X)
	var done: bool = complete_current_line(box)
	check(done and matches_history(multi) and not StoryReadHistory.is_read(pause_key), "manual completion after resume writes full source once")
	box.request_advance()

	# Automatic playback crosses intermediate pages and completes the whole source.
	DialogueHistory.clear()
	box.characters_per_second = 120.0
	dc.auto_wait_seconds = 0.10
	var auto_key := JSON.stringify(["pagination","auto"])
	dc.play(make_lines(multi, auto_key))
	dc._set_auto_play(true)
	var auto_done: bool = await wait_for(func(): return not box.line_active)
	check(auto_done and dc.line_index == 1 and matches_history(multi) and StoryReadHistory.is_read(auto_key), "automatic playback crosses all pages")

	# Read skip crosses pages but still stops before a new source dialogue.
	DialogueHistory.clear()
	var old_key := JSON.stringify(["pagination","read"])
	var new_key := JSON.stringify(["pagination","unread"])
	StoryReadHistory.mark_read(old_key)
	var lines_: Array[Dictionary] = make_lines(multi, old_key)
	lines_.append({"speaker":"", "text":"新对白不能快进。".repeat(8), "read_key":new_key})
	dc.skip_wait_seconds = 0.10
	dc.play(lines_)
	dc._set_skip(true)
	check(dc.skip_enabled, "read skip starts synchronously")
	var reached: bool = await wait_for(func(): return dc.line_index == 1)
	check(reached and not dc.skip_enabled and box.line_active and box.is_typing and not StoryReadHistory.is_read(new_key) and matches_history(multi), "read skip crosses pages and stops at unread source")

	# Replacing a playing line in the same frame must not leak its tween or history.
	DialogueHistory.clear()
	box.characters_per_second = 1.0
	var interrupted_key := JSON.stringify(["pagination","interrupted"])
	var replacement_key := JSON.stringify(["pagination","replacement"])
	dc.play(make_lines("尚未完成的对白。".repeat(10), interrupted_key))
	dc.play(make_lines("替换后的对白。", replacement_key, PORTRAIT))
	var replaced: bool = complete_current_line(box)
	check(replaced and matches_history("替换后的对白。") and not StoryReadHistory.is_read(interrupted_key), "same-frame replacement has no stale history")
	box.request_advance()
	print("RESULT ", ok_count, " passed / ", fail_count, " failed")
	get_tree().quit(1 if fail_count else 0)
