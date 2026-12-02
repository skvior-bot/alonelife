extends "res://boundary.gd"

func memory() -> float:
	return Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0

func run() -> void:
	if not require_isolation():
		return
	var lab = preload("res://scenes/backlog_lab.tscn").instantiate()
	add_child(lab)
	await lab._prepare(10000)
	var p = lab._panel
	await frames()
	print("PREP records=", DialogueHistory.get_count(), " static=", memory())
	var t := Time.get_ticks_usec()
	p.open()
	var first_sync := Time.get_ticks_usec()-t
	await lab._wait_idle()
	print("FIRST sync_ms=",first_sync/1000.0," ready_ms=",(Time.get_ticks_usec()-t)/1000.0)
	for cycle in range(1, 7):
		var worst_final := 0.0
		var worst_frame := 0.0
		var worst_page := 0.0
		var page_sum := 0.0
		var valid := true
		for page in range(39):
			p.scroll.scroll_vertical = 0
			await frames(2)
			var anchor: Control = p._first_record
			var y := anchor.global_position.y
			t = Time.get_ticks_usec()
			if not p._try_load_older():
				valid = false
				break
			for f in range(10):
				await get_tree().process_frame
				if not is_instance_valid(anchor):
					valid = false
					break
				worst_frame = maxf(worst_frame, absf(anchor.global_position.y - y))
				if not p._loading_older:
					break
			worst_final = maxf(worst_final,absf(anchor.global_position.y - y))
			var ms := (Time.get_ticks_usec()-t)/1000.0
			page_sum += ms
			worst_page = maxf(worst_page,ms)
		check(valid and p._loaded_begin == 9000 and lab._check_record_sequence(9001,10000) and worst_final <= 1, "deep contiguous range and anchor round %d" % cycle)
		var deep_nodes: int = lab._ui_node_count()
		var deep_mem := memory()
		var old : WeakRef = weakref(p._first_record)
		t = Time.get_ticks_usec()
		UIManager.close_panel(p)
		var close_sync := (Time.get_ticks_usec()-t)/1000.0
		await frames(6)
		var closed_nodes: int = lab._ui_node_count()
		var closed_mem := memory()
		t = Time.get_ticks_usec()
		p.open()
		var reopen_sync := (Time.get_ticks_usec()-t)/1000.0
		await lab._wait_idle()
		var reopen_ms := (Time.get_ticks_usec()-t)/1000.0
		await frames(10)
		var reopened_nodes: int = lab._ui_node_count()
		check(reopened_nodes==247 and old.get_ref()==null and lab._check_record_sequence(9976,10000), "old rows freed, latest range round %d" % cycle)
		print("CYCLE %d | %d %d %d | %.2f %.2f %.2f | %.2f %.2f %.2f | %.2f %.2f | %.1f %.1f" % [cycle,deep_nodes,closed_nodes,reopened_nodes,deep_mem,closed_mem,memory(),close_sync,reopen_sync,reopen_ms,page_sum/39,worst_page,worst_frame,worst_final])
	var old_panel : WeakRef = weakref(p)
	var old_row : WeakRef = weakref(p._first_record)
	lab.queue_free()
	await frames(8)
	check(old_panel.get_ref()==null and old_row.get_ref()==null and not UIManager.has_blocking_ui() and DialogueHistory.get_count()==10000,"scene teardown drops panel/row and preserves session")
	print("TEARDOWN static=",memory())
	print("RESULT ",ok_count," passed / ",fail_count," failed")
	get_tree().quit(1 if fail_count else 0)
