extends Control

## Touch gesture layer for a ScrollContainer and/or a single tap target.
##
## Intercepts raw ScreenTouch/ScreenDrag events inside its capture rect before
## Godot's emulated mouse can press a row underneath:
##   - vertical drag anywhere in the rect scrolls the list (clamped) and
##     releases with fling inertia, never activating the row under the finger;
##   - a tap within TouchGesture.TOUCH_SLOP activates the Button under the
##     finger programmatically (ChoiceRow/OptionRow use handle_touch_tap for
##     direct toggle vs. bottom-sheet picker; other buttons emit pressed);
##   - horizontal swipe on a value row steps its value;
##   - rightward swipe from the left edge calls edge_back.
## It also draws a slim scroll-position cue. Mouse, keyboard and gamepad input
## are untouched and keep their native Button behavior.
##
## Parent screens/rows can set `blockers` (visible overlays block input) and
## `input_enabled`. A screen root with meta "mimi_option_picker_open" blocks
## every scroller except ones with allow_during_picker = true.

const TouchGesture = preload("res://src/ui/models/touch_gesture.gd")

var scroll: ScrollContainer
var capture_control: Control
var edge_back: Callable = Callable()
var blockers: Array[Control] = []
var input_enabled := true
var allow_during_picker := false
var tap_enabled := true

var _finger := -1
var _start := Vector2.ZERO
var _last_pos := Vector2.ZERO
var _last_t := 0
var _down_control: Control
var _dragging := false
var _edge_active := false
var _edge_triggered := false
var _horizontal_active := false
var _horizontal_done := false
var _ignored_drag := false
var _suppress_mouse_until_ms := 0
var _focus_before: Control
var _last_focus: Control
var _scroll_pos := 0.0
var _drag_start_scroll := 0.0
var _velocity := 0.0
var _last_interaction_ms := 0
var _screen_root: Control


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	set_process(false)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	set_offsets_preset(Control.PRESET_FULL_RECT)
	_screen_root = _find_screen_root()
	var vp := get_viewport()
	if vp != null and not vp.gui_focus_changed.is_connected(_on_gui_focus_changed):
		vp.gui_focus_changed.connect(_on_gui_focus_changed)


func _on_gui_focus_changed(node: Control) -> void:
	if node != null and is_instance_valid(node) and node.is_inside_tree():
		_last_focus = node
	request_redraw()


## Repaints the scroll cue and asks App for one UI SubViewport frame (a bare
## queue_redraw() is not rendered while the UI is on UPDATE_DISABLED).
func request_redraw() -> void:
	queue_redraw()
	Ui.request_redraw()


## Call before add_child. `p_scroll` may be null for a tap-only control.
func setup(p_scroll: ScrollContainer, p_control: Control = null, p_edge_back: Callable = Callable()) -> void:
	scroll = p_scroll
	capture_control = p_control
	edge_back = p_edge_back


func _find_screen_root() -> Control:
	var node := get_parent()
	while node != null:
		if node is Control and node.has_method("request_back"):
			return node as Control
		node = node.get_parent()
	return null


func _is_active() -> bool:
	if not input_enabled or not is_inside_tree():
		return false
	if scroll != null:
		if not is_instance_valid(scroll) or not scroll.is_visible_in_tree():
			return false
	if capture_control != null:
		if not is_instance_valid(capture_control) or not capture_control.is_visible_in_tree():
			return false
	if scroll == null and capture_control == null:
		return false
	for blocker: Control in blockers:
		if blocker != null and is_instance_valid(blocker) and blocker.visible:
			return false
	if not allow_during_picker:
		if _screen_root == null or not is_instance_valid(_screen_root):
			_screen_root = _find_screen_root()
		if _screen_root != null and bool(_screen_root.get_meta("mimi_option_picker_open", false)):
			return false
	return true


func _capture_rect() -> Rect2:
	if capture_control != null and is_instance_valid(capture_control):
		return capture_control.get_global_rect()
	if scroll != null and is_instance_valid(scroll):
		return scroll.get_global_rect()
	return Rect2()


func _max_scroll() -> float:
	if scroll == null or not is_instance_valid(scroll):
		return 0.0
	var bar := scroll.get_v_scroll_bar()
	if bar != null:
		var limit := bar.max_value - bar.page
		if limit > 0.5:
			return limit
	if scroll.get_child_count() > 0:
		var child := scroll.get_child(0) as Control
		if child != null:
			return maxf(0.0, maxf(child.size.y, child.get_combined_minimum_size().y) - scroll.size.y)
	return 0.0


func _apply_scroll() -> void:
	if scroll == null or not is_instance_valid(scroll):
		return
	_scroll_pos = clampf(_scroll_pos, 0.0, _max_scroll())
	scroll.scroll_vertical = int(round(_scroll_pos))


func _wake_process() -> void:
	if not is_processing():
		set_process(true)


func _process(delta: float) -> void:
	if scroll == null or not is_instance_valid(scroll):
		set_process(false)
		return
	if _dragging:
		return
	if absf(_velocity) > TouchGesture.STOP_SPEED:
		var step: Dictionary = TouchGesture.step_inertia(_scroll_pos, _velocity, delta, _max_scroll())
		_scroll_pos = float(step["scroll"])
		_velocity = float(step["velocity"])
		_apply_scroll()
		_last_interaction_ms = Time.get_ticks_msec()
		request_redraw()
	elif _velocity != 0.0:
		_velocity = 0.0
		request_redraw()
	elif Time.get_ticks_msec() - _last_interaction_ms < 1050:
		request_redraw()
	else:
		# Idle: release the cue back to its inactive color once, then sleep.
		request_redraw()
		set_process(false)


func _draw() -> void:
	if scroll == null or not is_instance_valid(scroll) or not _is_active():
		return
	if not scroll.is_visible_in_tree():
		return
	var limit := _max_scroll()
	if limit <= 0.5:
		return
	var r := scroll.get_global_rect()
	var inverse := get_global_transform().affine_inverse()
	r = Rect2(inverse * r.position, r.size)
	var bar := scroll.get_v_scroll_bar()
	var page := maxf(1.0, bar.page if bar != null else scroll.size.y)
	var total := page + limit
	var thumb_h := clampf(r.size.y * (page / total), 28.0, maxf(28.0, r.size.y - 4.0))
	var frac := clampf(float(scroll.scroll_vertical) / limit, 0.0, 1.0)
	var y := r.position.y + 2.0 + maxf(0.0, r.size.y - thumb_h - 4.0) * frac
	var active := _dragging or absf(_velocity) > 20.0 or (Time.get_ticks_msec() - _last_interaction_ms < 900)
	var color := Color(MimiPalette.ACCENT, 0.92) if active else Color(MimiPalette.MIST, 0.42)
	draw_rect(Rect2(r.end.x - 5.0, y, 4.0, thumb_h), color, true)


func _input(event: InputEvent) -> void:
	if event is InputEventMouse:
		# Godot's web touch pipeline emits emulated mouse events (device -1)
		# alongside the ScreenTouch stream. Swallow them anywhere over our
		# active list so the touch layer is the only handler: drags never
		# focus or press a row, and custom taps never double-fire.
		var mouse := event as InputEventMouse
		var in_rect := _capture_rect().has_point(mouse.position)
		if in_rect and ((mouse.device == -1 and _is_active()) or Time.get_ticks_msec() <= _suppress_mouse_until_ms):
			get_viewport().set_input_as_handled()
		return
	if not _is_active():
		if _finger != -1:
			_reset_gesture()
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			_on_touch_down(touch.index, touch.position)
		else:
			_on_touch_up(touch.index, touch.position)
	elif event is InputEventScreenDrag:
		_on_touch_drag(event as InputEventScreenDrag)


func _on_touch_down(index: int, position: Vector2) -> void:
	if _finger != -1:
		return
	var rect := _capture_rect()
	if not rect.has_point(position):
		return
	_finger = index
	_start = position
	_last_pos = position
	_last_t = Time.get_ticks_msec()
	_dragging = false
	_edge_active = false
	_edge_triggered = false
	_horizontal_active = false
	_horizontal_done = false
	_ignored_drag = false
	_velocity = 0.0
	_suppress_mouse_until_ms = _last_t + 350
	_scroll_pos = float(scroll.scroll_vertical) if scroll != null and is_instance_valid(scroll) else 0.0
	if scroll != null and is_instance_valid(scroll):
		_scroll_pos = clampf(_scroll_pos, 0.0, _max_scroll())
	_drag_start_scroll = _scroll_pos
	_edge_active = edge_back.is_valid() and TouchGesture.is_edge_candidate(position.x, rect.position.x)
	_down_control = _find_control_at(position) if tap_enabled else null
	_focus_before = get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if _focus_before == null:
		_focus_before = _last_focus
	_last_interaction_ms = _last_t
	_wake_process()
	request_redraw()
	get_viewport().set_input_as_handled()


func _on_touch_drag(drag: InputEventScreenDrag) -> void:
	if drag.index != _finger:
		return
	var now := Time.get_ticks_msec()
	var total := drag.position - _start
	_suppress_mouse_until_ms = now + 350
	if _horizontal_active:
		if not _horizontal_done:
			var swipe_dir := TouchGesture.swipe_direction(total)
			if swipe_dir != 0:
				_horizontal_done = true
				if _down_control != null and is_instance_valid(_down_control):
					if _down_control.focus_mode != Control.FOCUS_NONE:
						_down_control.grab_focus()
					if _down_control.has_method("handle_touch_swipe"):
						_down_control.call("handle_touch_swipe", swipe_dir)
		get_viewport().set_input_as_handled()
		return
	if not _dragging and not _edge_triggered and not _horizontal_done and not _ignored_drag:
		if _edge_active:
			if total.x > 10.0 and total.x > absf(total.y) * 1.15:
				if TouchGesture.edge_triggered(total):
					_edge_triggered = true
					_finger = -1
					var callback := edge_back
					if callback.is_valid():
						callback.call_deferred()
					get_viewport().set_input_as_handled()
					request_redraw()
					return
				get_viewport().set_input_as_handled()
				return
			if total.length() < TouchGesture.TOUCH_SLOP:
				get_viewport().set_input_as_handled()
				return
			_edge_active = false
		if total.length() < TouchGesture.TOUCH_SLOP:
			get_viewport().set_input_as_handled()
			return
		var axis := TouchGesture.classify_drag(total)
		if axis == "horizontal":
			_horizontal_active = true
			var direction := TouchGesture.swipe_direction(total)
			if direction != 0:
				_horizontal_done = true
				if _down_control != null and is_instance_valid(_down_control):
					if _down_control.focus_mode != Control.FOCUS_NONE:
						_down_control.grab_focus()
					if _down_control.has_method("handle_touch_swipe"):
						_down_control.call("handle_touch_swipe", direction)
			get_viewport().set_input_as_handled()
			return
		if scroll == null or not is_instance_valid(scroll):
			_ignored_drag = true
			get_viewport().set_input_as_handled()
			return
		_dragging = true
		_velocity = 0.0
		_last_pos = drag.position
		_last_t = now
		_last_interaction_ms = now
	if _dragging:
		var dt := maxf(0.001, float(now - _last_t) / 1000.0)
		var dy := drag.position.y - _last_pos.y
		_last_pos = drag.position
		_last_t = now
		_scroll_pos = clampf(_drag_start_scroll - (drag.position.y - _start.y), 0.0, _max_scroll())
		_velocity = TouchGesture.smoothed_velocity(_velocity, dy, dt)
		_apply_scroll()
		_last_interaction_ms = now
		request_redraw()
	get_viewport().set_input_as_handled()


func _on_touch_up(index: int, _position: Vector2) -> void:
	if index != _finger:
		return
	_suppress_mouse_until_ms = Time.get_ticks_msec() + 350
	get_viewport().set_input_as_handled()
	if _dragging:
		var now_up := Time.get_ticks_msec()
		# A finger held still before lifting should not fling.
		_velocity = 0.0 if now_up - _last_t > 120 else TouchGesture.clamp_fling(_velocity)
		_dragging = false
		_last_interaction_ms = now_up
		if _velocity == 0.0:
			_scroll_pos = float(scroll.scroll_vertical) if scroll != null and is_instance_valid(scroll) else _scroll_pos
		_wake_process()
		request_redraw()
		_restore_focus_after_drag()
		_reset_gesture()
		return
	if not _edge_triggered and not _horizontal_active and not _ignored_drag and _down_control != null:
		var target := _down_control
		_reset_gesture()
		_activate_control(target)
		return
	if not _edge_triggered and _horizontal_active and _down_control != null and is_instance_valid(_down_control):
		if _down_control.focus_mode != Control.FOCUS_NONE and get_viewport().gui_get_focus_owner() != _down_control:
			_down_control.grab_focus()
	elif _horizontal_active:
		_restore_focus_after_drag()
	_reset_gesture()


func _restore_focus_after_drag() -> void:
	if not is_inside_tree():
		return
	var target: Control = _focus_before
	if target == null or not is_instance_valid(target) or not target.is_inside_tree() or not target.is_visible_in_tree() or target.focus_mode == Control.FOCUS_NONE:
		target = _last_focus
	if target == null or not is_instance_valid(target) or not target.is_inside_tree() or not target.is_visible_in_tree() or target.focus_mode == Control.FOCUS_NONE:
		return
	if get_viewport().gui_get_focus_owner() != target:
		target.grab_focus()


func _reset_gesture() -> void:
	_finger = -1
	_dragging = false
	_edge_active = false
	_edge_triggered = false
	_horizontal_active = false
	_horizontal_done = false
	_ignored_drag = false
	_down_control = null


func _find_control_at(position: Vector2) -> Control:
	var root: Node = capture_control if capture_control != null else scroll
	if root == null or not is_instance_valid(root):
		return null
	return _find_button(root, position)


func _find_button(node: Node, position: Vector2) -> Control:
	if node is Control:
		var control := node as Control
		if not control.visible:
			return null
		for i in range(control.get_child_count() - 1, -1, -1):
			var found := _find_button(control.get_child(i), position)
			if found != null:
				return found
		if node is BaseButton and control.is_visible_in_tree():
			var button := node as BaseButton
			if not button.disabled and button.mouse_filter != Control.MOUSE_FILTER_IGNORE and control.get_global_rect().has_point(position):
				return control
		return null
	for i in range(node.get_child_count() - 1, -1, -1):
		var found_any := _find_button(node.get_child(i), position)
		if found_any != null:
			return found_any
	return null


func _activate_control(control: Control) -> void:
	if control == null or not is_instance_valid(control) or not (control is BaseButton):
		return
	var button := control as BaseButton
	if button.disabled or not button.is_visible_in_tree():
		return
	if button.focus_mode != Control.FOCUS_NONE:
		button.grab_focus()
	if control.has_method("handle_touch_tap"):
		control.call("handle_touch_tap")
	else:
		button.pressed.emit()
	_last_interaction_ms = Time.get_ticks_msec()
	_wake_process()
	request_redraw()


## Debug/testing snapshot.
func get_ui_state() -> Dictionary:
	return {
		"enabled": _is_active(),
		"dragging": _dragging,
		"velocity": _velocity,
		"scroll_vertical": scroll.scroll_vertical if scroll != null and is_instance_valid(scroll) else 0,
		"max_scroll": _max_scroll(),
	}
