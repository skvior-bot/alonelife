extends SceneTree

var failures := 0
var count := 0

func expect(label: String, ok: bool) -> void:
	count += 1
	if not ok:
		failures += 1
	print("PASS " if ok else "FAIL ", label)

func _initialize() -> void:
	test.call_deferred()

func test() -> void:
	var path := OS.get_user_data_dir().simplify_path()
	var res := ProjectSettings.globalize_path("res://").simplify_path().trim_suffix("/")
	if path != OS.get_environment("ALONELIFE_CHECK_USER") or not path.get_file().begins_with("AloneLife-SaveLab-") or res != OS.get_environment("ALONELIFE_LAB_PROJECT"):
		quit(78)
		return
	var phase := OS.get_cmdline_user_args()[0]
	var sm = root.get_node("SaveManager")
	change_scene_to_file("res://scenes/save_test.tscn")
	await scene_changed
	var scene = current_scene
	if phase == "deny":
		expect("mismatched user path disables test", not scene._test_enabled)
		scene._on_save_pressed()
		expect("blocked save", not scene._send_path(1) and not sm.has_save(1))
		scene._on_load_pressed()
		expect("blocked load", not scene._send_path(1))
		scene._on_change_pressed()
		expect("blocked memory change", sm.save_data.day == 1)
	elif phase == "run":
		expect("isolated test enabled", scene._test_enabled)
		expect("no mode, no write", not scene._send_path(1) and not sm.has_save(1))
		scene._on_load_pressed()
		expect("missing slot returns false", not scene._send_path(1) and scene.test_label.text == "1")
		for slot in range(1, 6):
			scene._on_change_pressed()
			scene._on_save_pressed()
			expect("save %s" % slot, scene._send_path(slot) and sm.has_save(slot) and not sm.has_save(slot, true))
			sm.save_data.day = 900
			scene._on_load_pressed()
			expect("reload %s" % slot, scene._send_path(slot) and sm.save_data.day == slot + 1 and scene.test_label.text == str(slot + 1))
		var data = sm.save_data.to_dict()
		var bad := FileAccess.open("user://save_data_2.json", FileAccess.WRITE)
		bad.store_string("{"); bad.close()
		expect("bad read preserves data and label", not scene._send_path(2) and sm.save_data.to_dict() == data and scene.test_label.text == "6")
		scene._on_save_pressed()
		expect("invalid slot reports write failure", not scene._send_path(6))
		# A directory at the file path forces a real FileAccess.open failure.
		if DirAccess.rename_absolute("user://save_data_4.json", "user://fixture4.json") != OK or DirAccess.make_dir_absolute("user://save_data_4.json") != OK:
			quit(3)
			return
		expect("I/O failure reaches scene", not scene._send_path(4))
		var d := SaveData.new()
		expect("new game V2 flow defaults", d.game_phase == "opening" and d.story_step == "opening_home" and d.resume_point == "prologue" and d.hundred_day_start == 0 and d.to_dict().size() == 13)
		d.day = 17
		expect("baseline empty object accepted and resets day", d.apply_dict({}) and d.day == 1)
		expect("baseline missing fields default", d.apply_dict({"day": 9}) and d.day == 9 and d.week == 1)
		expect("baseline version key ignored", d.apply_dict({"save_version": 999}) and d.day == 1)
		var old := d.to_dict()
		expect("baseline wrong type is rejected without partial apply", not d.apply_dict({"day": 98, "week": "x"}) and d.to_dict() == old)
	elif phase == "restart":
		scene.get_node("SLButton/Load").pressed.emit()
		scene.get_node("SaveDate/SaveData1").pressed.emit()
		expect("restart via scene button signals", sm.save_data.day == 2 and scene.test_label.text == "2")
	else:
		quit(2)
		return
	print("RESULT ", phase, " ", count - failures, "/", count)
	quit(1 if failures else 0)
