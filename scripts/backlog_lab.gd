extends Control

# 独立性能实验室：只在隔离测试工程与独立 user:// 中运行。
# 不挂到正式游戏入口，不写存档，不修改正式回顾逻辑。
const BACKLOG_SCENE := preload("res://scenes/backlog_panel.tscn")
const TEST_COUNTS: Array[int] = [100, 1000, 10000]
const EXPECTED_PAGE_SIZE: int = 25
const OLDER_PAGE_RUNS: int = 3
const DEEP_HISTORY_COUNT: int = 10000
const DEEP_LOADED_LIMIT: int = 1000
const DEEP_CHECKPOINTS: Array[int] = [100, 250, 500, 1000]
const TEST_USER_DIR_NAME: String = "AloneLife_BacklogLab"
const WAIT_TIMEOUT_MSEC: int = 5000

var _panel: CanvasLayer
var _count_picker: OptionButton
var _preview_button: Button
var _benchmark_button: Button
var _deep_button: Button
var _output: TextEdit
var _busy: bool = false


func _ready() -> void:
	var layout := VBoxContainer.new()
	layout.position = Vector2(24, 24)
	layout.add_theme_constant_override("separation", 12)
	add_child(layout)

	var title := Label.new()
	title.text = "BacklogLab · 回顾性能测试"
	title.add_theme_font_size_override("font_size", 24)
	layout.add_child(title)

	var hint := Label.new()
	hint.text = "自动测试期间请勿操作回顾面板；关闭面板会中止当前测试。"
	layout.add_child(hint)

	var toolbar := HBoxContainer.new()
	layout.add_child(toolbar)

	_count_picker = OptionButton.new()
	for count: int in TEST_COUNTS:
		_count_picker.add_item("%d 条记录" % count, count)
	toolbar.add_child(_count_picker)

	_preview_button = Button.new()
	_preview_button.text = "生成并打开（手动测试）"
	_preview_button.pressed.connect(_preview)
	toolbar.add_child(_preview_button)

	_benchmark_button = Button.new()
	_benchmark_button.text = "自动测试 100 / 1000 / 10000"
	_benchmark_button.pressed.connect(_run_benchmark)
	toolbar.add_child(_benchmark_button)

	var copy_button := Button.new()
	copy_button.text = "复制结果"
	copy_button.pressed.connect(_copy_results)
	toolbar.add_child(copy_button)

	var deep_toolbar := HBoxContainer.new()
	layout.add_child(deep_toolbar)

	_deep_button = Button.new()
	_deep_button.text = "连续加载压力测试（10000 → 1000 条）"
	_deep_button.pressed.connect(_run_deep_benchmark)
	deep_toolbar.add_child(_deep_button)

	_output = TextEdit.new()
	_output.editable = false
	_output.custom_minimum_size = Vector2(860, 340)
	layout.add_child(_output)

	_log("选择手动测试，或点击自动测试。结果同时输出到 Godot 控制台。")
	_log("自动测试只加载最新一页及三页旧记录，再关闭重开；不遍历全部历史。")
	_log("新增连续加载测试：生成 10000 条历史，逐页前插至 1000 条 UI。")
	_log("当前 user:// 实际路径：" + OS.get_user_data_dir())


func _set_busy(value: bool) -> void:
	_busy = value
	_count_picker.disabled = value
	_preview_button.disabled = value
	_benchmark_button.disabled = value
	_deep_button.disabled = value


func _log(message: String) -> void:
	print(message)
	_output.text += message + "\n"


func _copy_results() -> void:
	DisplayServer.clipboard_set(_output.text)


func _preview() -> void:
	if _busy:
		return

	_set_busy(true)
	var count: int = _count_picker.get_selected_id()
	var generation_ms: float = await _prepare(count)
	_log("手动测试：%d 条，数据生成 %.3f ms" % [count, generation_ms])
	_panel.call("open")
	_set_busy(false)


# 每档重新建立面板，避免上一档的历史 UI 节点干扰测量。
# 正常关闭后再释放；等待队列释放完成，清空会话历史。
func _prepare(count: int) -> float:
	if is_instance_valid(_panel):
		if _panel.visible:
			UIManager.close_panel(_panel)
		_panel.queue_free()
		_panel = null

	await get_tree().process_frame
	await get_tree().process_frame

	DialogueHistory.clear()
	_panel = BACKLOG_SCENE.instantiate() as CanvasLayer
	add_child(_panel)

	await get_tree().process_frame
	await get_tree().process_frame

	var start_usec: int = Time.get_ticks_usec()
	_generate_history(count)
	return _elapsed_ms(start_usec)


# 观察正式面板自身的加载锁，不额外修改其完成条件。
# 用 process_frame 采样，因此耗时含帧等待与采样开销。
func _wait_idle() -> bool:
	var deadline: int = Time.get_ticks_msec() + WAIT_TIMEOUT_MSEC
	while true:
		await get_tree().process_frame

		if not is_instance_valid(_panel) or not _panel.visible:
			return false
		if Time.get_ticks_msec() > deadline:
			return false
		if not bool(_panel.get("_opening")) and not bool(_panel.get("_loading_older")):
			return true

	return false


func _elapsed_ms(start_usec: int) -> float:
	return float(Time.get_ticks_usec() - start_usec) / 1000.0


# 只统计 Entries 下的真实记录场景，不把日期、地点、空白节点算作记录。
func _record_node_count() -> int:
	var entries: VBoxContainer = _panel.get("entries") as VBoxContainer
	var count: int = 0

	for child: Node in entries.get_children():
		var filename: String = child.scene_file_path.get_file()
		if filename == "backlog_entry.tscn" or filename == "backlog_event.tscn":
			count += 1

	return count


# 统计 Entries 下所有后代节点，包括记录模板内部控件与分组标题。
func _descendant_count(node: Node) -> int:
	var count: int = node.get_child_count()
	for child: Node in node.get_children():
		count += _descendant_count(child)
	return count


func _ui_node_count() -> int:
	var entries: VBoxContainer = _panel.get("entries") as VBoxContainer
	return _descendant_count(entries)


# Godot 静态内存监视器不是操作系统进程总内存。
# Release 构建不提供该指标；调试构建的值也可能有采样延迟。
func _static_memory_mib() -> String:
	if not OS.is_debug_build():
		return "N/A"
	return "%.2f" % (Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0)


func _run_benchmark() -> void:
	if _busy:
		return

	_set_busy(true)
	_output.clear()
	_log("=== AloneLife BacklogLab ===")
	_log("Godot: %s | OS: %s | 每页: %d" % [
		str(Engine.get_version_info().get("string", "")),
		OS.get_name(),
		EXPECTED_PAGE_SIZE
	])
	_log("耗时单位 ms；静态内存单位 MiB。")
	_log("每档一次首开、三次旧页加载、一次重开。")
	_log("旧页通过测试脚本直接请求；不包含手动滚动耗时。")
	_log("完成条件：观察 _opening / _loading_older 解除，包含帧等待。")
	_log("count,generate_ms,open_sync_ms,open_ready_ms,first_records,first_nodes,older_1_ms,older_2_ms,older_3_ms,loaded_records,loaded_nodes,reopen_ready_ms,reopen_records,reopen_nodes,static_after_generate_MiB,static_after_open_MiB,static_after_pages_MiB")

	for count: int in TEST_COUNTS:
		var success: bool = await _benchmark_case(count)
		if not success:
			_log("ABORT: %d 条测试中止或状态不一致。请检查错误输出后重试。" % count)
			if is_instance_valid(_panel) and _panel.visible:
				UIManager.close_panel(_panel)
			_set_busy(false)
			return

	_log("DONE: 三档测试已结束。请复制上面的结果。")
	_set_busy(false)


func _benchmark_case(count: int) -> bool:
	var generate_ms: float = await _prepare(count)
	if DialogueHistory.get_count() != count:
		return false

	# 让监视器有机会更新，等待不计入数据生成耗时。
	await get_tree().process_frame
	await get_tree().process_frame
	var memory_generated: String = _static_memory_mib()

	var start_usec: int = Time.get_ticks_usec()
	_panel.call("open")
	var open_sync_ms: float = _elapsed_ms(start_usec)
	var settled: bool = await _wait_idle()
	var open_ready_ms: float = _elapsed_ms(start_usec)
	if not settled:
		return false

	var page_size: int = EXPECTED_PAGE_SIZE
	var first_records: int = _record_node_count()
	var first_nodes: int = _ui_node_count()
	if first_records != mini(count, page_size):
		return false
	if int(_panel.get("_loaded_begin")) != maxi(0, count - page_size):
		return false
	var memory_open: String = _static_memory_mib()

	var scroll: ScrollContainer = _panel.get("scroll") as ScrollContainer
	var page_times: Array[float] = []

	for _i in range(OLDER_PAGE_RUNS):
		# 定位到已加载范围顶部，不将模拟滚动计入分页耗时。
		scroll.scroll_vertical = 0
		await get_tree().process_frame
		await get_tree().process_frame

		if not _panel.visible:
			return false

		var old_begin: int = int(_panel.get("_loaded_begin"))
		if old_begin <= 0:
			return false
		var expected_begin: int = maxi(0, old_begin - page_size)

		start_usec = Time.get_ticks_usec()
		var requested: bool = bool(_panel.call("_try_load_older"))
		if not requested:
			return false
		settled = await _wait_idle()
		var page_ms: float = _elapsed_ms(start_usec)

		if not settled or int(_panel.get("_loaded_begin")) != expected_begin:
			return false
		if _record_node_count() != count - expected_begin:
			return false
		page_times.append(page_ms)

	var loaded_records: int = _record_node_count()
	var loaded_nodes: int = _ui_node_count()
	var memory_pages: String = _static_memory_mib()

	# 正常关闭后重开，检查是否重新回到最新一页。
	UIManager.close_panel(_panel)
	await get_tree().process_frame
	await get_tree().process_frame
	if _panel.visible:
		return false

	start_usec = Time.get_ticks_usec()
	_panel.call("open")
	settled = await _wait_idle()
	var reopen_ready_ms: float = _elapsed_ms(start_usec)
	if not settled:
		return false

	var reopen_records: int = _record_node_count()
	var reopen_nodes: int = _ui_node_count()
	if reopen_records != first_records or int(_panel.get("_loaded_begin")) != maxi(0, count - page_size):
		return false

	UIManager.close_panel(_panel)
	await get_tree().process_frame
	await get_tree().process_frame
	if _panel.visible:
		return false

	_log("%d,%.3f,%.3f,%.3f,%d,%d,%.3f,%.3f,%.3f,%d,%d,%.3f,%d,%d,%s,%s,%s" % [
		count, generate_ms, open_sync_ms, open_ready_ms,
		first_records, first_nodes,
		page_times[0], page_times[1], page_times[2],
		loaded_records, loaded_nodes, reopen_ready_ms, reopen_records, reopen_nodes,
		memory_generated, memory_open, memory_pages
	])
	return true


# 连续加载压力测试只在已经配置好的独立 BacklogLab 用户目录运行。
func _run_deep_benchmark() -> void:
	if _busy:
		return

	var user_dir: String = OS.get_user_data_dir().replace("\\", "/").trim_suffix("/")
	if not bool(ProjectSettings.get_setting("application/config/use_custom_user_dir", false)) or user_dir.get_file() != TEST_USER_DIR_NAME:
		_log("ABORT: 请先在测试副本中启用自定义用户目录 AloneLife_BacklogLab。")
		_log("实际用户目录：" + user_dir)
		return

	_set_busy(true)
	_output.clear()
	_log("=== AloneLife BacklogLab · 连续加载压力测试 ===")
	_log("Godot: %s | OS: %s | PAGE_SIZE: %d" % [
		str(Engine.get_version_info().get("string", "")),
		OS.get_name(),
		EXPECTED_PAGE_SIZE
	])
	_log("user:// = " + user_dir)
	_log("历史总量：10000；UI 加载上限：1000；每页：25。")
	_log("计时包含布局等待，不包含模拟滚动、顺序检查和日志输出。")
	_log("锚点误差为实际滚动值与按当前滚动范围计算的目标值之差。")
	_log("静态内存为 Godot 调试监视器的采样值，不是进程总内存。")
	var success: bool = await _deep_benchmark_case()

	if is_instance_valid(_panel) and _panel.visible:
		UIManager.close_panel(_panel)

	if success:
		_log("DONE: 连续加载及重开检查结束。请复制结果。")
	else:
		_log("ABORT: 测试中止或检查失败；请附上前面的输出。")

	_set_busy(false)


# 检查全部已加载的记录编号，而非只比较节点数量。
# 每个检查点执行一次，不计入分页耗时。
func _check_record_sequence(expected_first: int, expected_last: int) -> bool:
	var entries: VBoxContainer = _panel.get("entries") as VBoxContainer
	var expected: int = expected_first

	for child: Node in entries.get_children():
		var filename: String = child.scene_file_path.get_file()
		var body: Label = null

		if filename == "backlog_entry.tscn":
			body = child.get_node_or_null("HBoxContainer/Row/DialogueCard/Column/Body") as Label
		elif filename == "backlog_event.tscn":
			body = child.get_node_or_null("EventContent/EventRow/EventText") as Label
		else:
			continue

		if body == null or not body.text.begins_with("[%05d] " % expected):
			_log("FAIL: 记录顺序异常，预期编号 %05d。" % expected)
			return false

		expected += 1

	if expected != expected_last + 1:
		_log("FAIL: 记录末尾数量不符。")
		return false

	return true


func _mean_ms(samples: Array[float]) -> float:
	if samples.is_empty():
		return 0.0

	var total: float = 0.0
	for sample: float in samples:
		total += sample
	return total / float(samples.size())


func _deep_benchmark_case() -> bool:
	var generate_ms: float = await _prepare(DEEP_HISTORY_COUNT)
	if DialogueHistory.get_count() != DEEP_HISTORY_COUNT:
		_log("FAIL: 历史数据总数不符。")
		return false

	await get_tree().process_frame
	await get_tree().process_frame
	_log("generate_ms=%.3f, static_after_generate_MiB=%s" % [
		generate_ms, _static_memory_mib()
	])

	var start_usec: int = Time.get_ticks_usec()
	_panel.call("open")
	var open_sync_ms: float = _elapsed_ms(start_usec)
	var settled: bool = await _wait_idle()
	var open_ready_ms: float = _elapsed_ms(start_usec)

	if not settled or _record_node_count() != EXPECTED_PAGE_SIZE:
		_log("FAIL: 首屏未完成或记录数不符。")
		return false

	var loaded: int = EXPECTED_PAGE_SIZE
	if int(_panel.get("_loaded_begin")) != DEEP_HISTORY_COUNT - loaded:
		_log("FAIL: 首屏历史边界不符。")
		return false

	if not _check_record_sequence(DEEP_HISTORY_COUNT - loaded + 1, DEEP_HISTORY_COUNT):
		return false

	_log("open_sync_ms=%.3f, open_ready_ms=%.3f" % [open_sync_ms, open_ready_ms])
	_log("loaded_records,ui_nodes,last_page_ms,interval_mean_ms,interval_max_ms,static_MiB,max_anchor_error_px")
	_log("%d,%d,0,0,0,%s,0" % [
		loaded, _ui_node_count(), _static_memory_mib()
	])

	var scroll: ScrollContainer = _panel.get("scroll") as ScrollContainer
	var all_times: Array[float] = []
	var interval_times: Array[float] = []
	var max_anchor_error: int = 0

	while loaded < DEEP_LOADED_LIMIT:
		scroll.scroll_vertical = 0
		await get_tree().process_frame
		await get_tree().process_frame

		if not _panel.visible:
			_log("STOP: 面板已关闭。")
			return false

		var old_begin: int = int(_panel.get("_loaded_begin"))
		var anchor: Control = _panel.get("_first_record") as Control

		if old_begin <= 0 or not is_instance_valid(anchor):
			_log("FAIL: 旧页边界或锚点无效。")
			return false

		var anchor_y: float = anchor.position.y - scroll.scroll_vertical
		var expected_begin: int = maxi(0, old_begin - EXPECTED_PAGE_SIZE)
		start_usec = Time.get_ticks_usec()

		if not bool(_panel.call("_try_load_older")):
			_log("FAIL: 旧页请求未接受。")
			return false

		settled = await _wait_idle()
		var page_ms: float = _elapsed_ms(start_usec)

		if not settled or int(_panel.get("_loaded_begin")) != expected_begin:
			_log("FAIL: 旧页加载未完成或历史边界不符。")
			return false

		loaded = DEEP_HISTORY_COUNT - expected_begin
		if _record_node_count() != loaded:
			_log("FAIL: 记录节点数量不符，预期 %d 条。" % loaded)
			return false

		if not is_instance_valid(anchor):
			_log("FAIL: 原记录锚点被销毁。")
			return false

		var bar: VScrollBar = scroll.get_v_scroll_bar()
		var limit: int = maxi(0, floori(bar.max_value - bar.page))
		var target: int = clampi(roundi(anchor.position.y - anchor_y), 0, limit)
		var anchor_error: int = absi(scroll.scroll_vertical - target)
		max_anchor_error = maxi(max_anchor_error, anchor_error)

		all_times.append(page_ms)
		interval_times.append(page_ms)

		if loaded in DEEP_CHECKPOINTS:
			if not _check_record_sequence(expected_begin + 1, DEEP_HISTORY_COUNT):
				return false

			_log("%d,%d,%.3f,%.3f,%.3f,%s,%d" % [
				loaded, _ui_node_count(), page_ms,
				_mean_ms(interval_times), float(interval_times.max()),
				_static_memory_mib(), max_anchor_error
			])
			interval_times.clear()

	_log("pages=%d, page_mean_ms=%.3f, page_max_ms=%.3f, max_anchor_error_px=%d" % [
		all_times.size(), _mean_ms(all_times), float(all_times.max()), max_anchor_error
	])

	# 关闭后当前实现仍保留已加载节点；重开才清理并重建最新一页。
	UIManager.close_panel(_panel)
	await get_tree().process_frame
	await get_tree().process_frame

	if _panel.visible:
		_log("FAIL: 面板未关闭。")
		return false

	_log("closed_ui_nodes=%d, static_after_close_MiB=%s" % [
		_ui_node_count(), _static_memory_mib()
	])

	start_usec = Time.get_ticks_usec()
	_panel.call("open")
	settled = await _wait_idle()
	var reopen_ms: float = _elapsed_ms(start_usec)

	if not settled or _record_node_count() != EXPECTED_PAGE_SIZE or int(_panel.get("_loaded_begin")) != DEEP_HISTORY_COUNT - EXPECTED_PAGE_SIZE:
		_log("FAIL: 重开后未恢复至最新一页。")
		return false

	if not _check_record_sequence(DEEP_HISTORY_COUNT - EXPECTED_PAGE_SIZE + 1, DEEP_HISTORY_COUNT):
		return false

	await get_tree().process_frame
	await get_tree().process_frame
	if not _panel.visible:
		_log("STOP: 重开后面板已关闭。")
		return false

	_log("reopen_ready_ms=%.3f, reopen_records=%d, reopen_ui_nodes=%d, static_after_reopen_MiB=%s" % [
		reopen_ms, _record_node_count(), _ui_node_count(), _static_memory_mib()
	])
	_log("CHECK: 编号顺序、记录数量、原锚点存活及重开范围通过；锚点误差数值单独评估。")
	return true


# 生成跨日、跨地点和不同长度的测试记录。
func _generate_history(record_count: int) -> void:
	for i in range(record_count):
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

		var prefix: String = "[%05d] " % (i + 1)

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
