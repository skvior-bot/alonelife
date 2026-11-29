extends RefCounted

# 连接表格控件的焦点导航：↑↓ 同列，Tab/Shift+Tab 同行循环。
static func setup_grid(rows: Array) -> void:
	if rows.is_empty() or not rows[0] is Array:
		return
		
	var width: int = rows[0].size()
	if width == 0:
		return
		
	# 先校验，避免只设置成功一部分焦点路径。
	for row_value in rows:
		if not row_value is Array:
			push_warning("UI 焦点表格的每一行都必须是数组")
			return
			
		var row: Array = row_value
		if row.size() != width:
			push_warning("UI 焦点表格的各行列数必须相同")
			return
			
		for cell in row:
			if not cell is Control:
				push_warning("UI 焦点表格只能放 Control 节点")
				return
				
	# Tab / Shift+Tab：当前行的末尾与开头相连。
	for row_value in rows:
		var row: Array = row_value
		if row.size() < 2:
			continue
			
		for i in range(width):
			var current: Control = row[i]
			var next: Control = row[(i + 1) % width]
			var previous: Control = row[(i - 1 + width) % width]
			current.focus_next = current.get_path_to(next)
			current.focus_previous = current.get_path_to(previous)
			
	# ↑↓：同一列相邻的两个控件互相连接。
	for col in range(width):
		for i in range(rows.size() - 1):
			var upper: Control = rows[i][col]
			var lower: Control = rows[i + 1][col]
			upper.focus_neighbor_bottom = upper.get_path_to(lower)
			lower.focus_neighbor_top = lower.get_path_to(upper)

# 只有纵向排列的菜单也可以调用这一方法，loop 为 true 时首尾循环。
static func setup_column(controls: Array, loop: bool = false) -> void:
	if controls.size() < 2:
		return
		
	for i in range(controls.size() - 1):
		var upper: Control = controls[i] as Control
		var lower: Control = controls[i + 1] as Control
		if upper == null or lower == null:
			return
			
		upper.focus_neighbor_bottom = upper.get_path_to(lower)
		lower.focus_neighbor_top = lower.get_path_to(upper)
		
	if loop:
		var first: Control = controls[0] as Control
		var last: Control = controls[-1] as Control
		if first != null and last != null:
			first.focus_neighbor_top = first.get_path_to(last)
			last.focus_neighbor_bottom = last.get_path_to(first)

# 连接横向排列的按钮：←→ 相邻移动，loop 为 true 时首尾循环。
static func setup_row(controls: Array, loop: bool = false) -> void:
	if controls.size() < 2:
		return
		
	for i in range(controls.size() - 1):
		var left: Control = controls[i] as Control
		var right: Control = controls[i + 1] as Control
		if left == null or right == null:
			return
			
		left.focus_neighbor_right = left.get_path_to(right)
		right.focus_neighbor_left = right.get_path_to(left)
		
	if loop:
		var first: Control = controls[0] as Control
		var last: Control = controls[-1] as Control
		if first != null and last != null:
			first.focus_neighbor_left = first.get_path_to(last)
			last.focus_neighbor_right = last.get_path_to(first)

# 无焦点时，按方向键唤醒第一个可用控件
static func wake_first_on_direction(event: InputEvent, viewport: Viewport, candidates: Array) -> bool:
	# 已经有焦点，就不需要唤醒
	if viewport.gui_get_focus_owner() != null:
		return false
		
	# 只响应方向键
	if not (
		event.is_action_pressed("ui_up")
		or event.is_action_pressed("ui_down")
		or event.is_action_pressed("ui_left")
		or event.is_action_pressed("ui_right")
	):
		return false
		
	# 依次检查候选控件
	for candidate in candidates:
		if not is_instance_valid(candidate) or not (candidate is Control):
			continue
			
		var control: Control = candidate
		
		# 跳过隐藏或不能聚焦的控件
		if not control.is_visible_in_tree() or control.focus_mode == Control.FOCUS_NONE:
			continue
			
		# 跳过禁用的按钮
		if control is BaseButton and control.disabled:
			continue
			
		# 跳过不可编辑的滑块
		if control is Slider and not control.editable:
			continue
			
		# 找到可用控件，让它获得焦点
		control.grab_focus()
		viewport.set_input_as_handled()
		return true
		
	return false
