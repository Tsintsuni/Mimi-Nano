extends Control

## Touch-friendly single-choice bottom sheet used by value rows with three or
## more options (ChoiceRow / OptionRow). Tap an option once to select it;
## swipe/flick the list, swipe from the left edge or tap outside to cancel.
## Keyboard/gamepad keep native Up/Down/Enter focus navigation and B/Esc closes.
## Added to the active screen root so it sits above panels/overlays and blocks
## every touch scroller underneath through the root metadata flag.

const TouchScroll = preload("res://src/ui/components/touch_scroll.gd")
const TextFit = preload("res://src/ui/models/text_fit.gd")
const SfxFeedback = preload("res://src/ui/components/sfx_feedback.gd")

const ROW_MIN_HEIGHT := 56.0
const ROW_COMPACT_HEIGHT := 52.0
const LIST_GAP := 6.0

static var _active: Control

var _screen_root: Control
var _row: Control
var _on_pick: Callable
var _title_text := ""
var _options: Array = []
var _selected_index := 0
var _buttons: Array[Button] = []
var _close_button: Button
var _dim: ColorRect
var _panel: PanelContainer
var _column: VBoxContainer
var _title: Label
var _scroll: ScrollContainer
var _list: VBoxContainer
var _touch: Control


static func has_active() -> bool:
	return _active != null and is_instance_valid(_active)


static func active_sheet() -> Control:
	return _active if has_active() else null


static func close_active() -> bool:
	if not has_active():
		return false
	(_active as Control).call("_close")
	return true


static func active_debug() -> Dictionary:
	if not has_active():
		return { "open": false }
	return _active.call("_debug_state")


static func open_for_row(row: Control, title: String, options: Array, selected_index: int, on_pick: Callable) -> Control:
	if has_active():
		close_active()
	var root := _find_screen_root(row)
	if root == null:
		return null
	var sheet: Control = new()
	sheet.name = "OptionPickerSheet"
	root.add_child(sheet)
	sheet.call("_setup", root, row, title, options, selected_index, on_pick)
	_active = sheet
	root.set_meta("mimi_option_picker_open", true)
	return sheet


static func _find_screen_root(node: Node) -> Control:
	var current := node
	while current != null:
		if current is Control and current.has_method("request_back"):
			return current as Control
		current = current.get_parent()
	return null


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = true


func _setup(root: Control, row: Control, title: String, options: Array, selected_index: int, on_pick: Callable) -> void:
	_screen_root = root
	_row = row
	_on_pick = on_pick
	_title_text = title
	_options = options.duplicate(true)
	_selected_index = clampi(selected_index, 0, maxi(0, _options.size() - 1))
	_build()
	_apply_layout()
	var focus_button: Button = _buttons[_selected_index] if _selected_index >= 0 and _selected_index < _buttons.size() else _close_button
	focus_button.call_deferred("grab_focus")
	queue_redraw()


func _build() -> void:
	_dim = ColorRect.new()
	_dim.name = "Dim"
	_dim.color = Color(MimiPalette.INK, 0.78)
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_dim.gui_input.connect(_on_dim_input)
	add_child(_dim)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	add_child(_panel)

	_column = VBoxContainer.new()
	_column.name = "Column"
	_column.add_theme_constant_override("separation", 6)
	_panel.add_child(_column)

	_title = Label.new()
	_title.name = "Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title.autowrap_mode = TextServer.AUTOWRAP_OFF
	_title.add_theme_color_override("font_color", MimiPalette.ACCENT)
	MimiThemeFactory.style_title(_title, MimiThemeFactory.TITLE_FONT_SIZE)
	_column.add_child(_title)

	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.follow_focus = true
	_column.add_child(_scroll)

	_list = VBoxContainer.new()
	_list.name = "List"
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", int(LIST_GAP))
	_scroll.add_child(_list)

	_close_button = Button.new()
	_close_button.name = "CloseButton"
	_close_button.custom_minimum_size = Vector2(0, MimiThemeFactory.BUTTON_HEIGHT)
	_close_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_close_button.clip_text = true
	_close_button.text = Locale.t("common.close")
	_close_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_close_button.pressed.connect(_on_close_pressed)
	SfxFeedback.attach(_close_button, "back")
	_column.add_child(_close_button)

	_touch = TouchScroll.new()
	_touch.name = "TouchScroll"
	_touch.set("allow_during_picker", true)
	add_child(_touch)
	_touch.call("setup", _scroll, null, Callable(self, "_close"))
	_touch.set("blockers", [] as Array[Control])


func _apply_layout() -> void:
	if _panel == null:
		return
	var content := Ui.content_rect(8.0)
	var portrait := Ui.is_portrait()
	var compact := Ui.is_short() and not portrait
	var panel_w := content.size.x
	var inner_w := maxf(120.0, panel_w - 24.0)
	var title_w := maxf(100.0, panel_w - 32.0)
	var row_min := ROW_COMPACT_HEIGHT if compact else ROW_MIN_HEIGHT
	var wrap_w := maxf(80.0, inner_w - 36.0)
	var title_h := maxf(22.0, TextFit.required_height(_title_text, title_w, MimiThemeFactory.TITLE_FONT_SIZE) + 4.0)
	_title.text = TextFit.wrap_text(_title_text, title_w, MimiThemeFactory.TITLE_FONT_SIZE)
	_title.custom_minimum_size = Vector2(0, title_h)

	# Build option rows with wrapped, localized labels; selected row gets an
	# accent border/colour and a "> " marker so it also reads without colour.
	for child: Node in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	_buttons.clear()
	var total_list_h := 0.0
	for index in _options.size():
		var option: Variant = _options[index]
		var label := str(option.get("text", option)) if option is Dictionary else str(option)
		var selected := index == _selected_index
		var marker := "> " if selected else "  "
		var wrapped := TextFit.wrap_text(marker + label, wrap_w, MimiThemeFactory.FONT_SIZE)
		var lines := maxi(1, wrapped.split("\n").size())
		var row_h := maxf(row_min, float(lines) * float(MimiThemeFactory.FONT_SIZE) + 24.0)
		var button := Button.new()
		button.custom_minimum_size = Vector2(0, row_h)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.text = wrapped
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.clip_text = true
		button.focus_mode = Control.FOCUS_ALL
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		if selected:
			button.add_theme_color_override("font_color", MimiPalette.ACCENT)
			button.add_theme_color_override("font_hover_color", MimiPalette.ACCENT)
			button.add_theme_color_override("font_focus_color", MimiPalette.ACCENT)
		button.pressed.connect(_on_option_pressed.bind(index))
		_list.add_child(button)
		_buttons.append(button)
		total_list_h += row_h
	if _options.size() > 1:
		total_list_h += float(_options.size() - 1) * LIST_GAP
	for i in _buttons.size():
		var button := _buttons[i]
		var count := _buttons.size()
		button.focus_neighbor_top = button.get_path_to(_buttons[posmod(i - 1, count)])
		button.focus_neighbor_bottom = button.get_path_to(_buttons[posmod(i + 1, count)])
		button.focus_neighbor_left = button.get_path_to(button)
		button.focus_neighbor_right = button.get_path_to(button)

	var max_list_h := clampf(content.size.y * 0.56, 110.0, 460.0)
	var list_h := clampf(total_list_h, 48.0, max_list_h)
	_scroll.custom_minimum_size = Vector2(0, list_h)
	var panel_h := minf(content.size.y, title_h + 8.0 + list_h + 8.0 + MimiThemeFactory.BUTTON_HEIGHT + 16.0)
	_panel.position = Vector2(content.position.x, content.end.y - panel_h)
	_panel.size = Vector2(panel_w, panel_h)
	_scroll.scroll_vertical = 0


func _on_dim_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			_close()
			accept_event()


func _on_close_pressed() -> void:
	_close()


func _on_option_pressed(index: int) -> void:
	var callback := _on_pick
	_close()
	if callback.is_valid():
		callback.call(index)


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("mimi_back") or event.is_action_pressed("ui_cancel"):
		_close()
		get_viewport().set_input_as_handled()


func _close() -> void:
	if not is_inside_tree():
		return
	var row := _row
	var root := _screen_root
	if _active == self:
		_active = null
	if root != null and is_instance_valid(root):
		root.set_meta("mimi_option_picker_open", false)
	if row != null and is_instance_valid(row) and row.is_visible_in_tree():
		if row is Control and (row as Control).focus_mode != Control.FOCUS_NONE:
			row.grab_focus()
	queue_free()


func _debug_state() -> Dictionary:
	var focus_index := -1
	if is_inside_tree():
		var owner_control: Control = get_viewport().gui_get_focus_owner()
		for i in _buttons.size():
			if _buttons[i] == owner_control:
				focus_index = i
				break
	return {
		"open": true,
		"title": _title_text,
		"selected": _selected_index,
		"count": _options.size(),
		"focus_index": focus_index,
		"scroll_vertical": _scroll.scroll_vertical if _scroll != null else 0,
		"list_rect": _rect_dict(_scroll),
		"panel_rect": _rect_dict(_panel),
		"option_rects": _option_rects(),
		"dim_rect": _rect_dict(_dim),
		"close_rect": _rect_dict(_close_button),
		"touch": _touch.call("get_ui_state") if _touch != null else {},
	}


func _rect_dict(control: Control) -> Dictionary:
	if control == null or not is_instance_valid(control) or not control.is_visible_in_tree():
		return {}
	var rect := control.get_global_rect()
	return { "x": rect.position.x, "y": rect.position.y, "w": rect.size.x, "h": rect.size.y }


func _option_rects() -> Array:
	var out: Array = []
	for button in _buttons:
		if button != null and is_instance_valid(button) and button.is_visible_in_tree():
			var rect := button.get_global_rect()
			out.append({ "x": rect.position.x, "y": rect.position.y, "w": rect.size.x, "h": rect.size.y })
	return out
