extends SceneTree

# A single request per process. No game autoloads run before the path guard.
func _initialize() -> void:
	_run.call_deferred()

func _path(value: String) -> String:
	return value.replace("\\", "/").simplify_path().trim_suffix("/")

func _guarded() -> bool:
	var scratch := _path(OS.get_environment("TXN_ROOT"))
	var project := _path(ProjectSettings.globalize_path("res://"))
	var user := _path(ProjectSettings.globalize_path("user://"))
	var name_in_config := str(ProjectSettings.get_setting("application/config/custom_user_dir_name", ""))
	var job := _path(OS.get_environment("TXN_JOB"))
	return (scratch.is_absolute_path() and scratch.get_file().begins_with("alone-txn-")
		and project.begins_with(scratch + "/") and project == _path(OS.get_environment("TXN_PROJECT"))
		and user.begins_with(scratch + "/") and user == _path(OS.get_environment("TXN_USER"))
		and user == _path(OS.get_user_data_dir()) and user.get_file() == name_in_config
		and ProjectSettings.get_setting("application/config/use_custom_user_dir", false)
		and name_in_config.begins_with("AloneLife-Txn-") and job.begins_with(scratch + "/jobs/"))

func _run() -> void:
	if not _guarded():
		printerr("Transaction lab refused mismatched paths")
		quit(78)
		return
	var args := OS.get_cmdline_user_args()
	if args.size() != 3:
		quit(2)
		return
	var manager = load("res://scripts/save_manager.gd").new()
	root.add_child(manager)
	var seed := int(args[1])
	var slot := int(args[2])
	manager.save_data.day = seed
	manager.save_data.time_hour = seed % 24
	manager.save_data.time_minu = seed % 60
	manager.save_data.money = seed * 7
	manager.save_data.stamina = seed % 100
	manager.save_data.inspiration = (seed + 1) % 100
	manager.save_data.week = (seed % 7) + 1
	manager.save_data.time_period = "深夜"
	manager.save_data.player_name = "Txn 雪 " + str(seed)
	manager.save_data.game_phase = "main"
	manager.save_data.story_step = "test_step_" + str(seed)
	manager.save_data.resume_point = "test_room"
	manager.save_data.hundred_day_start = 4
	var before: Dictionary = manager.save_data.to_dict().duplicate(true)
	var result: Variant
	match args[0]:
		"save": result = manager._save_game(slot)
		"migrate":
			result = manager._load_game(slot) and manager._save_game(slot)
		"load_auto": result = manager._load_game(slot, true)
		"delete_auto": result = manager._delete_save(slot, true)
		"has_auto": result = manager.has_save(slot, true)
		"load": result = manager._load_game(slot)
		"has": result = manager.has_save(slot)
		"delete": result = manager._delete_save(slot)
		"load_after_success":
			# Check that a failure clears a previously successful source on the same instance.
			if not manager._load_game(2) or str(manager.last_load_source) != "main":
				quit(3)
				return
			before = manager.save_data.to_dict().duplicate(true)
			result = manager._load_game(slot)
		_:
			quit(2)
			return
	var reply := {"ok": result, "before": before, "memory": manager.save_data.to_dict(),
		"source": manager.get("last_load_source"), "user": _path(OS.get_user_data_dir())}
	var output := FileAccess.open(OS.get_environment("TXN_JOB").path_join("result.json"), FileAccess.WRITE)
	if output == null:
		quit(4)
		return
	output.store_string(JSON.stringify(reply))
	output.close()
	quit(0)
