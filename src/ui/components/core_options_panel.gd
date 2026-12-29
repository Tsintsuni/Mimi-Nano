extends Control

## Shared per-core options panel used by Settings (cached/probed definitions)
## and by the in-game pause menu (live host definitions). It supports focus
## navigation, left/right value cycling, touch taps, a category cycle row,
## reset-to-defaults and closing back to the previous screen.

signal closed

const ChoiceRow = preload("res://src/ui/components/choice_row.gd")
const OptionRow = preload("res://src/ui/components/option_row.gd")
const ActionHints = preload("res://src/ui/components/action_hints.gd")
const SfxFeedback = preload("res://src/ui/components/sfx_feedback.gd")
const TextFit = preload("res://src/ui/models/text_fit.gd")
const TouchScroll = preload("res://src/ui/components/touch_scroll.gd")

const ROW_HEIGHT := 56

var _return_focus: Control
var _live_host: WebHost
var _core_key := ""
var _core_path := ""
var _core_display := ""
var _definitions: Array = []
var _values: Dictionary = {}
var _category_key := "__all__"
var _rows: Array = []

var _panel: PanelContainer
var _column: VBoxContainer
var _title_label: Label
var _core_label: Label
var _category_row: Button
var _scroll: ScrollContainer
var _list: VBoxContainer
var _info_scroll: ScrollContainer
var _info_label: Label
var _note_label: Label
var _actions_grid: GridContainer
var _reset_button: Button
var _close_button: Button
var _hints: Label
var _touch_scroll: Control
var _touch_info: Control
var _touch_category: Control


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build()


func _ready() -> void:
	Locale.locale_changed.connect(_on_locale_changed)
	Ui.changed.connect(_apply_layout)
	_apply_layout()


func _build() -> void:
	var dim := ColorRect.new()
	var dim_color := MimiPalette.INK
	dim_color.a = 0.88
	dim.color = dim_color
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	_panel = PanelContainer.new()
	add_child(_panel)

	_column = VBoxContainer.new()
	_column.add_theme_constant_override("separation", 6)
	_panel.add_child(_column)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.add_child(header)

	_title_label = Label.new()
	_title_label.add_theme_color_override("font_color", MimiPalette.ACCENT)
	_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(_title_label)
	MimiThemeFactory.style_title(_title_label, MimiThemeFactory.TITLE_FONT_SIZE)

	_core_label = Label.new()
	_core_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_core_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_core_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_core_label.clip_text = true
	_core_label.add_theme_color_override("font_color", MimiPalette.MIST)
	_core_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	_core_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(_core_label)

	_category_row = ChoiceRow.new()
	_category_row.custom_minimum_size = Vector2(0, 52)
	_category_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_category_row.selection_changed.connect(_on_category_changed)
	_column.add_child(_category_row)

	_scroll = ScrollContainer.new()
	_scroll.custom_minimum_size = Vector2(0, 84)
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.follow_focus = true
	_column.add_child(_scroll)

	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 6)
	_scroll.add_child(_list)

	# Descriptions come from core option definitions and can be long. Keep a
	# scrollable text viewport sized to the screen instead of clipping.
	_info_scroll = ScrollContainer.new()
	_info_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_info_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_info_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_info_scroll.follow_focus = false
	_column.add_child(_info_scroll)

	_info_label = Label.new()
	_info_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info_label.add_theme_color_override("font_color", MimiPalette.MIST)
	MimiThemeFactory.style_body(_info_label, Config.get_body_text_size())
	_info_scroll.add_child(_info_label)

	_note_label = Label.new()
	_note_label.add_theme_color_override("font_color", MimiPalette.MIST)
	_note_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	_note_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_column.add_child(_note_label)

	_actions_grid = GridContainer.new()
	_actions_grid.columns = 2
	_actions_grid.add_theme_constant_override("h_separation", 6)
	_actions_grid.add_theme_constant_override("v_separation", 6)
	_column.add_child(_actions_grid)

	_reset_button = _make_button()
	_reset_button.pressed.connect(_on_reset_pressed)
	_actions_grid.add_child(_reset_button)

	_close_button = _make_button()
	_close_button.pressed.connect(close)
	_actions_grid.add_child(_close_button)

	_hints = ActionHints.new()
	_hints.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hints.clip_text = true
	_hints.set_actions([
		{ "text": "core_options.hint_change", "action": "mimi_accept", "keyboard": "ENTER" },
		{ "text": "core_options.hint_adjust", "controller": "< >", "keyboard": "LEFT/RIGHT" },
		{ "text": "action.back", "action": "mimi_back", "keyboard": "ESC" },
	])
	_column.add_child(_hints)

	_touch_scroll = TouchScroll.new()
	_touch_scroll.name = "TouchScrollOptions"
	add_child(_touch_scroll)
	_touch_scroll.call("setup", _scroll, null, Callable(self, "close"))

	_touch_info = TouchScroll.new()
	_touch_info.name = "TouchScrollInfo"
	add_child(_touch_info)
	_touch_info.call("setup", _info_scroll, null, Callable(self, "close"))

	_touch_category = TouchScroll.new()
	_touch_category.name = "TouchScrollCategory"
	add_child(_touch_category)
	_touch_category.call("setup", null, _category_row, Callable(self, "close"))


## Responsive panel: fills the safe area minus 8px; buttons stack in portrait
## and sit side by side in landscape; the description viewport scales with the
## screen height.
func _apply_layout() -> void:
	if _panel == null:
		return
	var content := Ui.content_rect(8.0)
	var portrait := Ui.is_portrait()
	var compact := Ui.is_short() and not portrait
	_panel.position = content.position
	_panel.size = content.size
	_actions_grid.columns = 2 if (not portrait or content.size.x >= 520.0) else 1
	_reset_button.custom_minimum_size = Vector2(0, 44.0 if compact else 48.0)
	_close_button.custom_minimum_size = Vector2(0, 44.0 if compact else 48.0)
	_reset_button.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	_close_button.add_theme_font_size_override("font_size", MimiThemeFactory.FONT_SIZE)
	_category_row.custom_minimum_size = Vector2(0, 48.0 if compact else 56.0)
	# Single-line keyboard/controller hints do not fit narrow portrait widths;
	# hide them there instead of inflating the panel's minimum width.
	_hints.visible = not compact and not Ui.is_narrow()
	_note_label.visible = not compact or content.size.y >= 300.0
	var info_h := clampf(content.size.y * 0.16, 44.0, 120.0)
	_info_scroll.custom_minimum_size = Vector2(0, 42.0 if compact else info_h)
	_scroll.custom_minimum_size = Vector2(0, 60.0)
	_column.add_theme_constant_override("separation", 4 if compact else 6)


func _make_button() -> Button:
	var button := Button.new()
	button.custom_minimum_size = Vector2(0, MimiThemeFactory.BUTTON_HEIGHT)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.clip_text = true
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	SfxFeedback.attach(button, "accept")
	return button


func open_live(host: WebHost, core_key: String, core_display: String, core_path: String, return_focus: Control = null) -> void:
	_live_host = host
	_core_key = core_key
	_core_path = core_path
	_core_display = core_display
	_definitions = []
	var host_values := {}
	if host != null:
		_definitions = host.get_core_option_definitions().duplicate(true)
		host_values = host.get_core_options()
	if _definitions.is_empty():
		_definitions = CoreOptions.get_cached_definitions(core_key)
	var effective := CoreOptions.get_effective_values(core_path, _definitions)
	_values = {}
	for raw_definition: Variant in _definitions:
		if not raw_definition is Dictionary:
			continue
		var definition: Dictionary = raw_definition
		var key := str(definition.get("key", ""))
		if key.is_empty():
			continue
		var value := str(effective.get(key, definition.get("default", "")))
		if host_values.has(key):
			value = str(host_values[key])
		_values[key] = value
	_open_internal(return_focus)


func open_static(core_key: String, core_display: String, core_path: String, definitions: Array, return_focus: Control = null) -> void:
	_live_host = null
	_core_key = core_key
	_core_path = core_path
	_core_display = core_display
	_definitions = definitions.duplicate(true)
	_values = CoreOptions.get_effective_values(core_path, _definitions)
	_open_internal(return_focus)


func _open_internal(return_focus: Control) -> void:
	_return_focus = return_focus
	if _return_focus == null and is_inside_tree():
		_return_focus = get_viewport().gui_get_focus_owner()
	_category_key = "__all__"
	visible = true
	_apply_layout()
	_refresh_texts()
	_build_categories()
	_refresh_rows(true)


func close() -> void:
	if not visible:
		return
	visible = false
	_live_host = null
	var target := _return_focus
	_return_focus = null
	if _can_focus(target):
		target.grab_focus()
	closed.emit()


func handle_input(event: InputEvent) -> bool:
	if not visible:
		return false
	if event.is_action_pressed("mimi_back"):
		close()
		return true
	return false


func _refresh_texts() -> void:
	_title_label.text = Locale.t("core_options.title")
	_core_label.text = _core_display
	_reset_button.text = Locale.t("core_options.reset")
	_close_button.text = Locale.t("common.close")
	_note_label.text = TextFit.wrap_text(Locale.t("core_options.restart_note"), maxf(120.0, Ui.content_rect(8.0).size.x - 24.0), MimiThemeFactory.SMALL_FONT_SIZE)
	if _rows.is_empty():
		_info_label.text = Locale.t("core_options.select_option")


func _build_categories() -> void:
	var options: Array = [{ "value": "__all__", "text": Locale.t("core_options.all_categories") }]
	var seen := { "__all__": true }
	for raw_definition: Variant in _definitions:
		if not raw_definition is Dictionary:
			continue
		var definition: Dictionary = raw_definition
		var key := str(definition.get("category_key", ""))
		var label := str(definition.get("category_label", ""))
		if key.is_empty():
			key = "__general__"
			if label.is_empty():
				label = Locale.t("core_options.general")
		if label.is_empty():
			label = key
		if seen.has(key):
			continue
		seen[key] = true
		options.append({ "value": key, "text": label })
	if not seen.has(_category_key):
		_category_key = "__all__"
	_category_row.configure("core_options.category", options, _category_key)


func _matches_category(definition: Dictionary) -> bool:
	if _category_key == "__all__":
		return true
	var key := str(definition.get("category_key", ""))
	if key.is_empty():
		key = "__general__"
	return key == _category_key


func _refresh_rows(focus_first: bool) -> void:
	for child: Node in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	_rows.clear()
	var first_definition: Dictionary = {}
	for raw_definition: Variant in _definitions:
		if not raw_definition is Dictionary:
			continue
		var definition: Dictionary = raw_definition
		if not _matches_category(definition):
			continue
		var key := str(definition.get("key", ""))
		if key.is_empty():
			continue
		if first_definition.is_empty():
			first_definition = definition
		var row := OptionRow.new()
		row.custom_minimum_size = Vector2(0, ROW_HEIGHT)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.mouse_filter = Control.MOUSE_FILTER_STOP
		_list.add_child(row)
		row.configure(definition, str(_values.get(key, definition.get("default", ""))))
		row.value_changed.connect(_on_value_changed)
		row.focused_option.connect(_show_definition)
		row.focus_entered.connect(func() -> void: Sfx.play("move"))
		_rows.append(row)
	if _rows.is_empty():
		_info_label.text = Locale.t("core_options.select_option")
		_close_button.grab_focus()
		return
	if not first_definition.is_empty():
		_show_definition(first_definition)
	if focus_first and not _rows.is_empty():
		(_rows[0] as Button).grab_focus()


func _show_definition(definition: Dictionary) -> void:
	if definition.is_empty():
		return
	var info := str(definition.get("info", ""))
	if info.is_empty():
		info = str(definition.get("label", ""))
	_info_label.text = info


func _on_category_changed(value: Variant) -> void:
	_category_key = str(value)
	_refresh_rows(false)
	# Keep focus on the category row after filtering.
	_category_row.grab_focus()


func _on_value_changed(option_key: String, value: String) -> void:
	_values[option_key] = value
	CoreOptions.set_override(_core_key, option_key, value)
	if _live_host != null:
		_live_host.set_core_option(option_key, value)
		_live_host.notify_options_changed()


func _on_reset_pressed() -> void:
	CoreOptions.clear_overrides(_core_key)
	var fallback := CoreOptions.get_effective_values(_core_path, _definitions)
	for raw_definition: Variant in _definitions:
		if not raw_definition is Dictionary:
			continue
		var definition: Dictionary = raw_definition
		var key := str(definition.get("key", ""))
		if key.is_empty():
			continue
		var value := str(fallback.get(key, definition.get("default", "")))
		_values[key] = value
		if _live_host != null:
			_live_host.set_core_option(key, value)
	for row: Variant in _rows:
		if row is OptionRow:
			var option_row := row as OptionRow
			option_row.set_value(str(_values.get(option_row.option_key, "")))
	if _live_host != null:
		_live_host.notify_options_changed()
	Sfx.play("reset")


func _on_locale_changed() -> void:
	if not visible:
		return
	_refresh_texts()
	_build_categories()
	_refresh_rows(false)
	if not _rows.is_empty():
		(_rows[0] as Button).grab_focus()


func _can_focus(control: Control) -> bool:
	return control != null and is_instance_valid(control) and control.is_inside_tree() and control.is_visible_in_tree() and control.focus_mode != Control.FOCUS_NONE


## Public read-only snapshot used by automated UI tests instead of reaching
## into private fields directly.
func get_ui_state() -> Dictionary:
	return {
		"return_focus": _return_focus,
		"live_host": _live_host,
		"core_key": _core_key,
		"core_path": _core_path,
		"core_display": _core_display,
		"definitions": _definitions,
		"values": _values,
		"category_key": _category_key,
		"rows": _rows,
		"title_label": _title_label,
		"core_label": _core_label,
		"category_row": _category_row,
		"scroll": _scroll,
		"list": _list,
		"info_scroll": _info_scroll,
		"info_label": _info_label,
		"note_label": _note_label,
		"reset_button": _reset_button,
		"close_button": _close_button,
		"hints": _hints,
		"touch_scroll": _touch_scroll,
		"touch_info": _touch_info,
		"touch_category": _touch_category,
	}
