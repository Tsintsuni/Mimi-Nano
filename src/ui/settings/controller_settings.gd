extends Control

## Controller remapping screen. Profiles are selectable per core (plus a
## DEFAULT used by menus); each action captures one controller button or
## stick direction. Keyboard bindings stay fixed. Touch can tap rows and the
## modal buttons; controller B exits only when no modal is open.

signal back_requested

const ActionHints = preload("res://src/ui/components/action_hints.gd")
const MimiModal = preload("res://src/ui/components/mimi_modal.gd")
const PixelBackdrop = preload("res://src/ui/components/pixel_backdrop.gd")
const SfxFeedback = preload("res://src/ui/components/sfx_feedback.gd")
const TouchScroll = preload("res://src/ui/components/touch_scroll.gd")
const EdgeSwipeBack = preload("res://src/ui/components/edge_swipe_back.gd")
const ControllerBindings = preload("res://src/ui/models/controller_bindings.gd")
const TextFit = preload("res://src/ui/models/text_fit.gd")

const PICKER_FRACTION := [0.78, 0.72, 300.0, 520.0]
const CAPTURE_FRACTION := [0.8, 0.62, 300.0, 520.0]

const CAPTURE_TIMEOUT_MS := 6000
const CAPTURE_AXIS_THRESHOLD := 0.6
const ROW_HEIGHT := 56

var _profile_name := ControllerBindings.PROFILE_DEFAULT
var _rows: Dictionary = {}
var _profile_button: Button
var _rows_scroll: ScrollContainer
var _rows_grid: GridContainer
var _status_label: Label
var _title_label: Label
var _actions_grid: GridContainer
var _reset_profile_button: Button
var _reset_all_button: Button
var _back_button: Button
var _hints: Label

var _picker_modal: Control
var _picker_title: Label
var _picker_scroll: ScrollContainer
var _picker_close_button: Button
var _picker_buttons: Dictionary = {}

var _capture_modal: Control
var _capture_title: Label
var _capture_action_label: Label
var _capture_hint: Label
var _capture_unbind_button: Button
var _capture_cancel_button: Button
var _capture_action := ""
var _capture_deadline_ms := 0
var _touch_rows: Control
var _touch_picker: Control
var _edge_capture: Node

var _status_key := ""
var _status_args: Array = []
var _status_is_error := false


func _ready() -> void:
	_build()
	_build_picker_modal()
	_build_capture_modal()
	_setup_touch_scrollers()
	_refresh_all_text()
	_refresh_rows()
	_refresh_profile_header()
	_select_default_profile_note()
	Locale.locale_changed.connect(_on_locale_changed)
	Controls.bindings_changed.connect(_on_bindings_changed)
	Ui.changed.connect(_apply_layout)
	_apply_layout()
	var first: Button = _rows.get(ControllerBindings.ACTIONS[0])
	if first != null:
		first.grab_focus()


func _setup_touch_scrollers() -> void:
	_touch_rows = TouchScroll.new()
	_touch_rows.name = "TouchScrollRows"
	add_child(_touch_rows)
	_touch_rows.call("setup", _rows_scroll, null, Callable(self, "_on_back_pressed"))
	_touch_rows.blockers.append(_picker_modal)
	_touch_rows.blockers.append(_capture_modal)

	_touch_picker = TouchScroll.new()
	_touch_picker.name = "TouchScrollPicker"
	_picker_modal.add_child(_touch_picker)
	_touch_picker.call("setup", _picker_scroll, null, Callable(self, "_close_picker"))

	_edge_capture = EdgeSwipeBack.new()
	_edge_capture.name = "EdgeSwipeCapture"
	add_child(_edge_capture)
	_edge_capture.call("setup", Callable(self, "_on_capture_edge_back"), Callable(self, "_capture_edge_active"))


func _capture_edge_active() -> bool:
	return _capture_modal != null and _capture_modal.visible and not _capture_action.is_empty()


func _on_capture_edge_back() -> void:
	_cancel_capture("", false)


func request_back() -> bool:
	if _picker_modal.visible:
		_close_picker()
		return true
	if _capture_modal.visible:
		_cancel_capture("", false)
		return true
	_on_back_pressed()
	return true


func _process(_delta: float) -> void:
	if _capture_action.is_empty():
		return
	if Time.get_ticks_msec() >= _capture_deadline_ms:
		_cancel_capture("controls.capture_timeout", true)
		Ui.request_redraw()


func _input(event: InputEvent) -> void:
	if _capture_action.is_empty():
		return
	if event is InputEventJoypadButton:
		get_viewport().set_input_as_handled()
		var button_event := event as InputEventJoypadButton
		if button_event.pressed:
			_finish_capture(ControllerBindings.button_binding(button_event.button_index))
		return
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		if absf(motion.axis_value) >= CAPTURE_AXIS_THRESHOLD:
			get_viewport().set_input_as_handled()
			_finish_capture(ControllerBindings.axis_binding(motion.axis, 1 if motion.axis_value > 0.0 else -1))
		return
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and key.keycode == KEY_ESCAPE:
			get_viewport().set_input_as_handled()
			_cancel_capture("", false)


func _unhandled_input(event: InputEvent) -> void:
	if _picker_modal.visible:
		if event.is_action_pressed("mimi_back"):
			_close_picker()
			get_viewport().set_input_as_handled()
		return
	if _capture_modal.visible:
		return
	var wants_unbind := event.is_action_pressed("mimi_x") or (event is InputEventKey and (event as InputEventKey).pressed and (event as InputEventKey).keycode == KEY_DELETE)
	if wants_unbind:
		var focused := get_viewport().gui_get_focus_owner()
		for action: String in _rows:
			if _rows[action] == focused:
				_perform_unbind(action)
				get_viewport().set_input_as_handled()
				return
	if event.is_action_pressed("mimi_back"):
		Sfx.play("back")
		back_requested.emit()
		get_viewport().set_input_as_handled()


func _build() -> void:
	var background := ColorRect.new()
	background.color = MimiPalette.INK
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	add_child(PixelBackdrop.new())

	_title_label = Label.new()
	MimiThemeFactory.style_title(_title_label, MimiThemeFactory.TITLE_FONT_SIZE)
	_title_label.add_theme_color_override("font_color", MimiPalette.ACCENT)
	_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(_title_label)

	_profile_button = Button.new()
	_profile_button.clip_text = true
	_profile_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_profile_button.pressed.connect(_open_picker)
	SfxFeedback.attach(_profile_button, "toggle")
	add_child(_profile_button)

	_status_label = Label.new()
	_status_label.clip_text = true
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.max_lines_visible = 2
	_status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_status_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	add_child(_status_label)

	_rows_scroll = ScrollContainer.new()
	_rows_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_rows_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_rows_scroll.follow_focus = true
	add_child(_rows_scroll)

	_rows_grid = GridContainer.new()
	_rows_grid.columns = 1
	_rows_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_grid.add_theme_constant_override("h_separation", 8)
	_rows_grid.add_theme_constant_override("v_separation", 6)
	_rows_scroll.add_child(_rows_grid)

	for action: String in ControllerBindings.ACTIONS:
		var button := Button.new()
		button.custom_minimum_size = Vector2(0, ROW_HEIGHT)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.clip_text = true
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		button.pressed.connect(_on_action_pressed.bind(action))
		SfxFeedback.attach(button, "toggle")
		_rows_grid.add_child(button)
		_rows[action] = button

	_actions_grid = GridContainer.new()
	_actions_grid.columns = 3
	_actions_grid.add_theme_constant_override("h_separation", 6)
	_actions_grid.add_theme_constant_override("v_separation", 6)
	add_child(_actions_grid)

	_reset_profile_button = _make_action_button()
	_reset_profile_button.pressed.connect(_on_reset_profile_pressed)
	_actions_grid.add_child(_reset_profile_button)

	_reset_all_button = _make_action_button()
	_reset_all_button.pressed.connect(_on_reset_all_pressed)
	_actions_grid.add_child(_reset_all_button)

	_back_button = _make_action_button()
	_back_button.pressed.connect(_on_back_pressed)
	_actions_grid.add_child(_back_button)

	_hints = ActionHints.new()
	_hints.set_actions([
		{ "text": "controls.hint_rebind", "action": "mimi_accept", "keyboard": "ENTER" },
		{ "text": "controls.hint_unbind", "action": "mimi_x", "keyboard": "DEL" },
		{ "text": "action.back", "action": "mimi_back", "keyboard": "ESC" },
	])
	add_child(_hints)


## Responsive layout: title, profile button, status, scrolling remap grid
## (1 column portrait, 2 columns wide landscape), action buttons and hints.
func _apply_layout() -> void:
	if _title_label == null:
		return
	var content := Ui.content_rect(10.0)
	var portrait := Ui.is_portrait()
	var compact := Ui.is_short() and not portrait
	var title_h := 22.0
	_title_label.position = Vector2(content.position.x + 4.0, content.position.y + 2.0)
	_title_label.size = Vector2(content.size.x - 8.0, title_h)
	var hints_h := 32.0 if portrait else (16.0 if compact else 18.0)
	_hints.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if portrait else TextServer.AUTOWRAP_OFF
	_hints.position = Vector2(content.position.x + 4.0, content.end.y - hints_h)
	_hints.size = Vector2(content.size.x - 8.0, hints_h)
	var btn_h := 44.0 if compact else 48.0
	_actions_grid.columns = 1 if portrait else 3
	var action_rows := 3 if portrait else 1
	var actions_h := float(action_rows) * btn_h + float(action_rows - 1) * 6.0
	_actions_grid.position = Vector2(content.position.x + 4.0, _hints.position.y - 6.0 - actions_h)
	_actions_grid.size = Vector2(content.size.x - 8.0, actions_h)
	for button: Button in [_reset_profile_button, _reset_all_button, _back_button]:
		button.custom_minimum_size = Vector2(0, btn_h)
		button.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE if (compact or portrait) else MimiThemeFactory.FONT_SIZE)
	var profile_y := _title_label.position.y + title_h + 6.0
	_profile_button.position = Vector2(content.position.x + 4.0, profile_y)
	_profile_button.size = Vector2(content.size.x - 8.0, btn_h)
	var status_h := 22.0 if compact else 28.0
	_status_label.position = Vector2(content.position.x + 4.0, _profile_button.position.y + btn_h + 4.0)
	_status_label.size = Vector2(content.size.x - 8.0, status_h)
	var scroll_y := _status_label.position.y + status_h + 4.0
	_rows_scroll.position = Vector2(content.position.x + 4.0, scroll_y)
	_rows_scroll.size = Vector2(content.size.x - 8.0, maxf(60.0, _actions_grid.position.y - 6.0 - scroll_y))
	_rows_grid.columns = 1
	_rows_grid.size = Vector2(_rows_scroll.size.x, 0.0)
	_rows_grid.custom_minimum_size = Vector2(_rows_scroll.size.x, 0.0)
	var row_h: float = 48.0 if compact else float(ROW_HEIGHT)
	for action: String in _rows:
		(_rows[action] as Button).custom_minimum_size = Vector2(0, row_h)
	# Modals always fit the current screen; rewrap their titles for the width.
	if _picker_modal != null and _picker_modal.has_method("fit_to_ui"):
		_picker_modal.fit_to_ui(PICKER_FRACTION[0], PICKER_FRACTION[1], PICKER_FRACTION[2], PICKER_FRACTION[3])
		if _picker_title != null:
			_picker_title.text = TextFit.wrap_text(Locale.t("controls.pick_profile"), _modal_inner_width(PICKER_FRACTION), MimiThemeFactory.TITLE_FONT_SIZE)
	if _capture_modal != null and _capture_modal.has_method("fit_to_ui"):
		_capture_modal.fit_to_ui(CAPTURE_FRACTION[0], CAPTURE_FRACTION[1], CAPTURE_FRACTION[2], CAPTURE_FRACTION[3])
		if _capture_title != null:
			var cap_w := _modal_inner_width(CAPTURE_FRACTION)
			_capture_title.text = TextFit.wrap_text(Locale.t("controls.press_title"), cap_w, MimiThemeFactory.TITLE_FONT_SIZE)
			_capture_hint.text = TextFit.wrap_text(Locale.t("controls.press_hint"), cap_w, MimiThemeFactory.SMALL_FONT_SIZE)
			if not _capture_action.is_empty():
				_capture_action_label.text = TextFit.wrap_text(Locale.t(str(ControllerBindings.ACTION_LABEL_KEYS[_capture_action])), cap_w, MimiThemeFactory.FONT_SIZE)


func _build_picker_modal() -> void:
	_picker_modal = MimiModal.new()
	_picker_modal.name = "ProfilePicker"
	add_child(_picker_modal)

	var column: VBoxContainer = _picker_modal.content
	_picker_title = Label.new()
	_picker_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_picker_title.autowrap_mode = TextServer.AUTOWRAP_OFF
	_picker_title.add_theme_color_override("font_color", MimiPalette.ACCENT)
	MimiThemeFactory.style_title(_picker_title, MimiThemeFactory.TITLE_FONT_SIZE)
	column.add_child(_picker_title)

	_picker_scroll = ScrollContainer.new()
	_picker_scroll.custom_minimum_size = Vector2(0, 100)
	_picker_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_picker_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_picker_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_picker_scroll.follow_focus = true
	column.add_child(_picker_scroll)

	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 6)
	_picker_scroll.add_child(list)

	for profile_name in Controls.get_profile_names():
		var button := Button.new()
		button.custom_minimum_size = Vector2(0, 52.0)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.clip_text = true
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		button.pressed.connect(_on_picker_selected.bind(profile_name))
		SfxFeedback.attach(button, "accept")
		list.add_child(button)
		_picker_buttons[profile_name] = button

	_picker_close_button = Button.new()
	_picker_close_button.custom_minimum_size = Vector2(0, MimiThemeFactory.BUTTON_HEIGHT)
	_picker_close_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_picker_close_button.pressed.connect(_close_picker)
	SfxFeedback.attach(_picker_close_button, "back")
	column.add_child(_picker_close_button)


func _build_capture_modal() -> void:
	_capture_modal = MimiModal.new()
	_capture_modal.name = "CaptureModal"
	add_child(_capture_modal)

	var column: VBoxContainer = _capture_modal.content
	_capture_title = Label.new()
	_capture_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_capture_title.autowrap_mode = TextServer.AUTOWRAP_OFF
	_capture_title.add_theme_color_override("font_color", MimiPalette.ACCENT)
	MimiThemeFactory.style_title(_capture_title, MimiThemeFactory.TITLE_FONT_SIZE)
	column.add_child(_capture_title)

	_capture_action_label = Label.new()
	_capture_action_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_capture_action_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_capture_action_label.add_theme_color_override("font_color", MimiPalette.PAPER)
	MimiThemeFactory.style_body(_capture_action_label, MimiThemeFactory.FONT_SIZE)
	column.add_child(_capture_action_label)

	_capture_hint = Label.new()
	_capture_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_capture_hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_capture_hint.autowrap_mode = TextServer.AUTOWRAP_OFF
	_capture_hint.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_capture_hint.add_theme_color_override("font_color", MimiPalette.MIST)
	MimiThemeFactory.style_body(_capture_hint, MimiThemeFactory.SMALL_FONT_SIZE)
	column.add_child(_capture_hint)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 6)
	column.add_child(buttons)

	_capture_unbind_button = Button.new()
	_capture_unbind_button.custom_minimum_size = Vector2(0, MimiThemeFactory.BUTTON_HEIGHT)
	_capture_unbind_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_capture_unbind_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_capture_unbind_button.pressed.connect(_finish_unbind)
	SfxFeedback.attach(_capture_unbind_button, "back")
	buttons.add_child(_capture_unbind_button)

	_capture_cancel_button = Button.new()
	_capture_cancel_button.custom_minimum_size = Vector2(0, MimiThemeFactory.BUTTON_HEIGHT)
	_capture_cancel_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_capture_cancel_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_capture_cancel_button.pressed.connect(func() -> void: _cancel_capture("", false))
	SfxFeedback.attach(_capture_cancel_button, "back")
	buttons.add_child(_capture_cancel_button)


func _make_action_button() -> Button:
	var button := Button.new()
	button.custom_minimum_size = Vector2(0, MimiThemeFactory.BUTTON_HEIGHT)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	button.clip_text = true
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	SfxFeedback.attach(button, "accept")
	return button


func _refresh_all_text() -> void:
	_title_label.text = Locale.t("controls.title")
	_reset_profile_button.text = Locale.t("controls.reset_profile")
	_reset_all_button.text = Locale.t("controls.reset_all")
	_back_button.text = Locale.t("common.back")
	var picker_w := _modal_inner_width(PICKER_FRACTION)
	var capture_w := _modal_inner_width(CAPTURE_FRACTION)
	_picker_title.text = TextFit.wrap_text(Locale.t("controls.pick_profile"), picker_w, MimiThemeFactory.TITLE_FONT_SIZE)
	_picker_close_button.text = Locale.t("common.close")
	_capture_title.text = TextFit.wrap_text(Locale.t("controls.press_title"), capture_w, MimiThemeFactory.TITLE_FONT_SIZE)
	_capture_hint.text = TextFit.wrap_text(Locale.t("controls.press_hint"), capture_w, MimiThemeFactory.SMALL_FONT_SIZE)
	_capture_unbind_button.text = Locale.t("controls.unbind")
	_capture_cancel_button.text = Locale.t("common.cancel")
	for profile_name: String in _picker_buttons:
		var button: Button = _picker_buttons[profile_name]
		button.text = _profile_display_name(profile_name)
	_refresh_rows()
	_refresh_profile_header()
	if _capture_action.is_empty():
		_select_default_profile_note()
	else:
		_capture_action_label.text = TextFit.wrap_text(Locale.t(str(ControllerBindings.ACTION_LABEL_KEYS[_capture_action])), capture_w, MimiThemeFactory.FONT_SIZE)


func _refresh_rows() -> void:
	var bindings := Controls.get_effective_bindings(_profile_name)
	for action: String in _rows:
		var button: Button = _rows[action]
		var label_key: String = ControllerBindings.ACTION_LABEL_KEYS[action]
		var action_list: Variant = bindings.get(action, [])
		var value_text := ControllerBindings.describe_action_list(action_list)
		if (action_list is Array and (action_list as Array).is_empty()) or value_text.is_empty():
			value_text = Locale.t("controls.unbound")
		button.text = "%s: %s" % [Locale.t(label_key), value_text]


func _profile_display_name(profile_name: String) -> String:
	if profile_name == ControllerBindings.PROFILE_DEFAULT:
		return Locale.t("controls.profile_default")
	return Library.get_core_name(profile_name)


func _refresh_profile_header() -> void:
	_profile_button.text = Locale.t("controls.profile", [_profile_display_name(_profile_name)])


func _select_default_profile_note() -> void:
	if Controls.uses_default_profile(_profile_name):
		_set_status("controls.uses_default", [], false)
	elif Controls.has_custom_profile(_profile_name):
		_set_status("controls.custom_profile", [], false)
	else:
		_set_status("controls.remap_hint", [], false)


func _set_status(key: String, args: Array = [], is_error: bool = false) -> void:
	_status_key = key
	_status_args = args
	_status_is_error = is_error
	_refresh_status()


func _refresh_status() -> void:
	if _status_key.is_empty():
		_status_label.text = ""
	else:
		_status_label.text = Locale.t(_status_key, _status_args)
	_status_label.add_theme_color_override("font_color", MimiPalette.ACCENT if _status_is_error else MimiPalette.MIST)


func _on_locale_changed() -> void:
	_refresh_all_text()
	_refresh_status()
	if _title_label != null and _title_label.is_inside_tree():
		_apply_layout()


func _on_bindings_changed(_profile: String) -> void:
	_refresh_rows()
	_refresh_profile_header()


func _on_action_pressed(action: String) -> void:
	if _picker_modal.visible or _capture_modal.visible:
		return
	_open_capture(action)


func _open_capture(action: String) -> void:
	if not _capture_action.is_empty():
		return
	_capture_modal.fit_to_ui(CAPTURE_FRACTION[0], CAPTURE_FRACTION[1], CAPTURE_FRACTION[2], CAPTURE_FRACTION[3])
	_capture_action = action
	_capture_deadline_ms = Time.get_ticks_msec() + CAPTURE_TIMEOUT_MS
	var inner_w := _modal_inner_width(CAPTURE_FRACTION)
	_capture_title.text = TextFit.wrap_text(Locale.t("controls.press_title"), inner_w, MimiThemeFactory.TITLE_FONT_SIZE)
	_capture_action_label.text = TextFit.wrap_text(Locale.t(str(ControllerBindings.ACTION_LABEL_KEYS[action])), inner_w, MimiThemeFactory.FONT_SIZE)
	_capture_hint.text = TextFit.wrap_text(Locale.t("controls.press_hint"), inner_w, MimiThemeFactory.SMALL_FONT_SIZE)
	_capture_unbind_button.text = Locale.t("controls.unbind")
	_capture_cancel_button.text = Locale.t("common.cancel")
	_capture_modal.open(_rows.get(action))
	_capture_cancel_button.grab_focus()


func _finish_capture(binding: Variant) -> void:
	var action := _capture_action
	if action.is_empty():
		return
	_capture_action = ""
	_capture_deadline_ms = 0
	_capture_modal.close()
	var result := Controls.bind_action(_profile_name, action, binding)
	if bool(result.get("ok", false)):
		Sfx.play("accept")
		_refresh_rows()
		_refresh_profile_header()
		if Controls.has_custom_profile(_profile_name):
			_set_status("controls.custom_profile", [], false)
		else:
			_select_default_profile_note()
		return
	if str(result.get("error", "")) == "duplicate":
		Sfx.play("error")
		var conflict_key := str(ControllerBindings.ACTION_LABEL_KEYS.get(str(result.get("conflict", "")), ""))
		var conflict_label := Locale.t(conflict_key) if not conflict_key.is_empty() else str(result.get("conflict", ""))
		_set_status("controls.duplicate", [str(result.get("glyph", "?")), conflict_label], true)
	else:
		Sfx.play("error")
		_set_status("controls.invalid_binding", [], true)
	var row: Button = _rows.get(action)
	if row != null:
		row.grab_focus()


func _finish_unbind() -> void:
	var action := _capture_action
	if action.is_empty():
		return
	_perform_unbind(action)


func _perform_unbind(action: String) -> void:
	_capture_action = ""
	_capture_deadline_ms = 0
	if _capture_modal.visible:
		_capture_modal.close()
	var result := Controls.unbind_action(_profile_name, action)
	var row: Button = _rows.get(action)
	if bool(result.get("ok", false)):
		Sfx.play("accept")
		_refresh_rows()
		_refresh_profile_header()
		if Controls.has_custom_profile(_profile_name):
			_set_status("controls.unbound_action", [Locale.t(str(ControllerBindings.ACTION_LABEL_KEYS[action]))], false)
		else:
			_select_default_profile_note()
		if row != null:
			row.grab_focus()
		return
	Sfx.play("error")
	if str(result.get("error", "")) == "protected":
		_set_status("controls.unbind_protected", [], true)
	else:
		_set_status("controls.invalid_binding", [], true)
	if row != null:
		row.grab_focus()


func _cancel_capture(message_key: String, is_error: bool) -> void:
	if _capture_action.is_empty():
		return
	_capture_action = ""
	_capture_deadline_ms = 0
	_capture_modal.close()
	Sfx.play("back")
	if message_key.is_empty():
		_select_default_profile_note()
	else:
		_set_status(message_key, [], is_error)


func _open_picker() -> void:
	if not _capture_action.is_empty():
		return
	_picker_modal.fit_to_ui(PICKER_FRACTION[0], PICKER_FRACTION[1], PICKER_FRACTION[2], PICKER_FRACTION[3])
	_refresh_picker_text()
	_picker_modal.open(_profile_button)
	var selected: Button = _picker_buttons.get(_profile_name)
	if selected != null:
		selected.grab_focus()


func _modal_inner_width(spec: Array) -> float:
	var w := clampf(Ui.size.x * float(spec[0]), float(spec[2]), float(spec[3]))
	w = minf(w, Ui.content_rect(12.0).size.x)
	return maxf(120.0, w - 24.0)


func _refresh_picker_text() -> void:
	_picker_title.text = TextFit.wrap_text(Locale.t("controls.pick_profile"), _modal_inner_width(PICKER_FRACTION), MimiThemeFactory.TITLE_FONT_SIZE)
	_picker_close_button.text = Locale.t("common.close")
	for profile_name: String in _picker_buttons:
		var button: Button = _picker_buttons[profile_name]
		var label := _profile_display_name(profile_name)
		if Controls.has_custom_profile(profile_name):
			label += " *"
		button.text = label


func _close_picker() -> void:
	_picker_modal.close()


func _on_picker_selected(profile_name: String) -> void:
	_profile_name = profile_name
	_picker_modal.close()
	Sfx.play("accept")
	_refresh_profile_header()
	_refresh_rows()
	_select_default_profile_note()


func _on_reset_profile_pressed() -> void:
	if not Controls.has_custom_profile(_profile_name):
		Sfx.play("error")
		_set_status("controls.no_custom", [], true)
		return
	Controls.reset_profile(_profile_name)
	Sfx.play("reset")
	_refresh_profile_header()
	_refresh_rows()
	_set_status("controls.profile_reset", [], false)


func _on_reset_all_pressed() -> void:
	if not Controls.reset_all_profiles():
		Sfx.play("error")
		_set_status("controls.no_custom", [], true)
		return
	Sfx.play("reset")
	_refresh_profile_header()
	_refresh_rows()
	_set_status("controls.all_reset", [], false)


func _on_back_pressed() -> void:
	Sfx.play("back")
	back_requested.emit()


## Public read-only snapshot used by automated UI tests instead of reaching
## into private fields directly.
func _rect_dict(c: Variant) -> Dictionary:
	if c == null or not c is Control or not is_instance_valid(c) or not (c as Control).is_visible_in_tree():
		return {}
	var r := (c as Control).get_global_rect()
	return { "x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y }


func get_debug_summary() -> Dictionary:
	var row_rects: Array = []
	for action: String in _rows:
		var rect := _rect_dict(_rows[action])
		if not rect.is_empty():
			rect["id"] = action
			row_rects.append(rect)
	return {
		"row_rects": row_rects,
		"profile_rect": _rect_dict(_profile_button),
		"reset_profile_rect": _rect_dict(_reset_profile_button),
		"reset_all_rect": _rect_dict(_reset_all_button),
		"back_rect": _rect_dict(_back_button),
		"rows_scroll_rect": _rect_dict(_rows_scroll),
		"rows_scroll_vertical": _rows_scroll.scroll_vertical,
		"rows_scroll_max": int(_touch_rows.call("_max_scroll")) if _touch_rows != null else 0,
		"touch_rows": _touch_rows.call("get_ui_state") if _touch_rows != null else {},
		"touch_picker": _touch_picker.call("get_ui_state") if _touch_picker != null else {},
		"picker_open": _picker_modal != null and _picker_modal.visible,
		"picker_scroll_rect": _rect_dict(_picker_scroll),
		"picker_scroll_vertical": _picker_scroll.scroll_vertical if _picker_scroll != null else 0,
		"picker_scroll_max": int(_touch_picker.call("_max_scroll")) if _touch_picker != null else 0,
		"capture_open": _capture_modal != null and _capture_modal.visible,
		"status_key": _status_key,
	}


func get_ui_state() -> Dictionary:
	return {
		"profile_name": _profile_name,
		"rows": _rows,
		"rows_scroll": _rows_scroll,
		"rows_grid": _rows_grid,
		"profile_button": _profile_button,
		"status_label": _status_label,
		"title_label": _title_label,
		"reset_profile_button": _reset_profile_button,
		"reset_all_button": _reset_all_button,
		"back_button": _back_button,
		"hints": _hints,
		"picker_modal": _picker_modal,
		"picker_title": _picker_title,
		"picker_scroll": _picker_scroll,
		"picker_close_button": _picker_close_button,
		"picker_buttons": _picker_buttons,
		"capture_modal": _capture_modal,
		"capture_title": _capture_title,
		"capture_action_label": _capture_action_label,
		"capture_hint": _capture_hint,
		"capture_unbind_button": _capture_unbind_button,
		"capture_cancel_button": _capture_cancel_button,
		"capture_action": _capture_action,
		"capture_deadline_ms": _capture_deadline_ms,
		"status_key": _status_key,
		"status_args": _status_args,
		"status_is_error": _status_is_error,
	}
