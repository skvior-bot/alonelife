extends "res://boundary.gd"

func row_tokens(p) -> Array:
	var out := []
	for row in p.entries.get_children():
		match row.scene_file_path.get_file():
			"backlog_group.tscn": out.append("G"+row.get_node("DayLabel").text+"/"+row.get_node("WeekLabel").text)
			"backlog_location.tscn": out.append("L"+row.get_node("LocationLabel").text)
			"backlog_entry.tscn": out.append(row.get_node("HBoxContainer/Row/DialogueCard/Column/Body").text)
			"backlog_event.tscn": out.append(row.get_node("EventContent/EventRow/EventText").text)
			_: out.append("gap")
	return out

func wheel(point: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.position = point
	ev.global_position = point
	ev.button_index = MOUSE_BUTTON_WHEEL_UP
	ev.pressed = true
	get_viewport().push_input(ev,true)

# The production wheel guard uses monotonic wall time, not SceneTree delta.
func wait_wall_msec(duration: int) -> void:
	var deadline := Time.get_ticks_msec() + duration
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame

func run() -> void:
	if not require_isolation():
		return
	get_tree().change_scene_to_file("res://scenes/prologue.tscn")
	await get_tree().scene_changed
	var scene := get_tree().current_scene
	var dc = scene.get_node("DialogueController")
	var p = dc.backlog_panel
	var box = dc.dialogue_box
	box.characters_per_second = 1
	dc.play([{"speaker":"","text":"未完成".repeat(512)}] as Array[Dictionary])
	DialogueHistory.clear()
	var ctx := {"layer":"life","day":2,"week":3,"time_hour":8,"time_minu":9,"extra":{"a":[1]}}
	var payload := {"text":"冻结","nested":[{"key":1}]}
	DialogueHistory.append_record("event",ctx,payload)
	ctx.extra.a[0]=8
	payload.nested[0].key=8
	var snap := DialogueHistory.get_page(-8,66)
	check(snap.size()==1 and snap[0].seq==1 and snap[0].context.extra.a[0]==1 and snap[0].payload.nested[0].key==1,"append snapshots nested dictionaries and arrays")
	snap[0].context.extra.a.clear()
	check(DialogueHistory.get_entries()[0].context.extra.a==[1] and DialogueHistory.get_page(10,0).is_empty(),"page isolation and clamped half-open range")
	check(p._format_history_time({})=="" and p._format_history_time({"time_hour":25,"time_minu":4})=="" and p._format_history_time(ctx)=="08:09","missing and range-checked game time")
	var bad_time: String = p._format_history_time({"time_hour":"unknown","time_minu":"?"})
	print("PROBE malformed time=",bad_time)
	check(bad_time=="","nonnumeric time stays unknown")
	DialogueHistory.clear()
	var expected := []
	for i in range(53):
		var c := {"layer":"life","day":1,"week":1,"location_name":"房","location_id":"room","visit_id":1}
		match i:
			0: expected.append_array(["G第一天/星期一","L房"])
			3: expected.append_array(["gap","L店"])
			28: expected.append_array(["G第二天/星期二","L房"])
			41: expected.append_array(["gap","L房"])
			49: expected.append("G未分类经历/")
		if i >= 3 and i < 28:
			c.merge({"location_name":"店","location_id":"shop","visit_id":2},true)
		if i>=28:
			c.merge({"day":2,"week":2,"visit_id":3 if i<41 else 4},true)
		if i>=49:
			c={}
		var name_ := "R"+str(i)
		expected.append(name_)
		if i%3 == 0:
			DialogueHistory.append_event(name_,"",c)
		else:
			DialogueHistory.append_dialogue("人" if i%3==1 else "",name_,"",c)
	tap(KEY_TAB)
	tap(KEY_HOME)
	await frames()
	check(p._loaded_begin==28 and p.scroll.scroll_vertical>0,"opening consumes Home, latest page settled")
	DialogueHistory.append_event("late")
	tap(KEY_HOME)
	check(p.scroll.scroll_vertical==0 and not p._loading_older,"Home goes to loaded top")
	key(KEY_UP,true,true)
	tap(KEY_ESCAPE)
	tap(KEY_TAB)
	await frames()
	check(p._history_end==54 and p._loaded_begin==29 and not p._loading_older,"close and reopen before deferred prepend")
	tap(KEY_HOME)
	tap(KEY_PAGEUP)
	await frames(1)
	tap(KEY_ESCAPE)
	tap(KEY_TAB)
	await frames()
	check(p._loaded_begin==29 and not p._loading_older and p.scroll.scroll_vertical>0,"close reopen while layout pending")
	expected.append("late")
	for i in range(2):
		p.scroll.scroll_vertical=0
		await frames(2)
		key(KEY_UP,true,true)
		await frames()
	var actual := row_tokens(p)
	check(actual==expected and p._loaded_begin==0,"full UI sequence matches independent day, visit, missing context, spacer and content oracle")
	tap(KEY_ESCAPE)
	var point: Vector2 = p.scroll.get_global_rect().get_center()
	for i in range(3):
		wheel(point)
		await wait_wall_msec(80)
	check(not p.visible,"repeated residual wheel extends quiet interval")
	tap(KEY_TAB)
	check(p.visible,"deliberate Tab bypasses wheel guard")
	tap(KEY_ESCAPE)
	await wait_wall_msec(240)
	wheel(point)
	check(p.visible,"quiet wheel opens again")
	await frames()
	var ret: Button = scene.get_node("ReturnMain")
	ret.pressed.disconnect(scene._on_return_main_pressed)
	var presses := [0]
	ret.pressed.connect(func(): presses[0]+=1)
	click(ret.get_global_rect().get_center())
	check(presses[0]==0 and p.visible,"modal intercepts background GUI")
	tap(KEY_ESCAPE)
	tap(KEY_X)
	click(ret.get_global_rect().get_center())
	check(presses[0]==1 and box.manually_hidden,"hidden GUI priority")
	click(Vector2(70,160))
	check(box.visible and not box.manually_hidden and dc.line_index==0,"blank click restores only")
	# Same visible record at the boundary after a history reset, seq also repeats.
	DialogueHistory.clear()
	for i in range(50):
		DialogueHistory.append_event("boundary" if i==25 else "OLD"+str(i))
	tap(KEY_TAB)
	await frames()
	DialogueHistory.clear()
	for i in range(50):
		DialogueHistory.append_event("boundary" if i==25 else "NEW"+str(i))
	p.scroll.scroll_vertical=0
	tap(KEY_HOME)
	await frames()
	actual=row_tokens(p)
	print("PROBE across clear old=",actual.has("OLD49")," new=",actual.has("NEW0"))
	check(not (actual.has("OLD49") or actual.has("NEW0")) and not p.visible and p._history_end == 0 and p._loaded_begin == 0,"cleared session cannot mix with visible old records")
	tap(KEY_ESCAPE)
	# Check nonlinear size boundaries and frozen upper range using the UI.
	for n in [0,1,24,25,26,50,51]:
		DialogueHistory.clear()
		for j in range(n):
			DialogueHistory.append_event("E"+str(j))
		tap(KEY_TAB)
		await frames()
		var start: int = maxi(0,n-25)
		var range_ok: bool = p._loaded_begin==start and p._history_end==n
		DialogueHistory.append_event("after open")
		while start > 0:
			p.scroll.scroll_vertical=0
			key(KEY_HOME,true,true)
			await frames()
			start=maxi(0,start-25)
			range_ok = range_ok and p._loaded_begin==start
			if p._loaded_begin!=start:
				break
		var wanted := ["G未分类经历/"] if n>0 else ["G暂无回顾/"]
		for j in range(n):
			wanted.append("E"+str(j))
		check(range_ok and row_tokens(p)==wanted, "empty/partial/exact range and frozen tail %d" % n)
		tap(KEY_ESCAPE)
	tap(KEY_X)
	var editor := LineEdit.new()
	editor.position = Vector2(100,100)
	scene.add_child(editor)
	editor.grab_focus()
	editor.edit()
	click(Vector2(60,160))
	print("PROBE blank after editor focus visible=",box.visible," editor_focus=",editor.has_focus())
	check(not box.manually_hidden and box.is_typing,"background restore after hidden HUD editor focus")
	editor.queue_free()
	await frames()
	if box.manually_hidden:
		tap(KEY_X)

	# Additional local regression coverage (not part of Astra's original 25).
	check(p._format_history_time({"time_hour":0,"time_minu":0})=="00:00" and p._format_history_time({"time_hour":"8","time_minu":9})=="" and p._format_history_time({"time_hour":8.5,"time_minu":9})=="" and p._format_history_time({"time_hour":false,"time_minu":0})=="", "strict integer time preserves real midnight")
	var bad_day: Dictionary = p._get_group_info({"layer":"life","day":"2","week":3,"scene":"fallback"})
	var bad_week: Dictionary = p._get_group_info({"layer":"life","day":2,"week":"3"})
	check(bad_day.primary=="fallback" and bad_week.primary=="第二天" and bad_week.secondary=="", "invalid day/week do not manufacture labels")
	for phase in ["opening", "deferred", "layout", "closed"]:
		DialogueHistory.clear()
		for i in range(50):
			DialogueHistory.append_event("OLD"+str(i))
		p.open()
		if phase != "opening":
			await frames()
			p.scroll.scroll_vertical=0
			p._try_load_older()
			if phase == "layout":
				await frames(1)
			if phase == "closed":
				p._request_close()
		DialogueHistory.clear()
		DialogueHistory.append_event("NEW")
		await frames()
		var clean: bool = not p.visible and p.entries.get_child_count()==0 and not p._opening and not p._loading_older and p._page_anchor==null and p._first_record==null
		p.open()
		await frames()
		check(clean and row_tokens(p)==["G未分类经历/","NEW"] and p._history_end==1, "clear invalidates old nodes and requests: "+phase)
		p._request_close()
	GameSession.begin_life_visit("r","房")
	var v := GameSession.get_history_context()
	GameSession.end_life_visit()
	GameSession.begin_life_visit("r","房")
	check(GameSession.get_history_context().visit_id>v.visit_id,"same location after exit receives new visit")
	print("RESULT ",ok_count," passed / ",fail_count," failed")
	get_tree().quit(1 if fail_count else 0)
