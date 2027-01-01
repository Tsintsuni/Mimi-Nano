extends Control

## Per-game cheat manager shown from the in-game pause menu. Profiles persist
## in Config.cheats keyed by ROM id; enabled codes are re-sent to the worker
## live through profile_changed. Supports toggling, removing, adding entries
## with the on-screen keyboard and importing RetroArch .cht text files picked
## by the JS bridge (hidden file input). Touch (gesture scroll, edge swipe
## back, >= 44 px targets), gamepad and keyboard all reach every action.

signal closed
signal profile_changed(entries: Array)

const CheatModel = preload("res://src/ui/models/cheat_model.gd")
const VirtualKeyboard = preload("res://src/ui/components/virtual_keyboard.gd")
const TouchScroll = preload("res://src/ui/components/touch_scroll.gd")
const ActionHints = preload("res://src/ui/components/action_hints.gd")
const SfxFeedback = preload("res://src/ui/components/sfx_feedback.gd")
const TextFit = preload("res://src/ui/models/text_fit.gd")
const WebBridge = preload("res://src/web/web_bridge.gd")

const ROW_HEIGHT := 54
const IMPORT_TIMEOUT_MS := 120000

var _bridge: WebBridge
var _game_key := ""
var _game_title := ""
var _return_focus: Control
var _entries: Array = []
var _toggle_buttons: Array[Button] = []
var _remove_buttons: Array[Button] = []

var _import_pending := false
var _import_started_ms := 0
var _status_key := ""
var _status_args: Array = []
var _status_until_ms := 0

var _add_open := false
var _add_name := ""
var _add_code := ""
var _add_active_field := ""
var _dialog_status_key := ""
var _keyboard_open := false

var _panel: PanelContainer
var _column: VBoxContainer
var _title_label: Label
var _game_label: Label
var _status_label: Label
var _scroll: ScrollContainer
var _list: VBoxContainer
var _empty_label: Label
var _actions_grid: GridContainer
var _import_button: Button
var _add_button: Button
var _close_button: Button
var _hints: Label
var _touch_scroll: Control

var _dialog: Control
var _dialog_panel: PanelContainer
var _dialog_column: VBoxContainer
var _dialog_title: Label
var _dialog_name_button: Button
var _dialog_code_button: Button
var _dialog_status: Label
var _dialog_actions: GridContainer
var _dialog_save_button: Button
var _dialog_cancel_button: Button
var _keyboard: Control


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	set_process(false)
	_bridge = WebBridge.new()
	_build()


func _ready() -> void:
	Locale.locale_changed.connect(_on_locale_changed)
	Ui.changed.connect(_apply_layout)
	_apply_layout()


# ---- build -----------------------------------------------------------------

func _build() -> void:
	var dim := ColorRect.new()
	var dim_color := MimiPalette.INK
	dim_color.a = 0.9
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

	_game_label = Label.new()
	_game_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_game_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_game_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_game_label.clip_text = true
	_game_label.add_theme_color_override("font_color", MimiPalette.MIST)
	_game_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	_game_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(_game_label)

	_status_label = Label.new()
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_status_label.clip_text = true
	_status_label.add_theme_color_override("font_color", MimiPalette.ACCENT)
	_status_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.add_child(_status_label)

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

	_empty_label = Label.new()
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_empty_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.add_theme_color_override("font_color", MimiPalette.MIST)
	_empty_label.add_theme_font_size_override("font_size", MimiThemeFactory.FONT_SIZE)
	_empty_label.visible = false
	_column.add_child(_empty_label)

	_actions_grid = GridContainer.new()
	_actions_grid.columns = 2
	_actions_grid.add_theme_constant_override("h_separation", 6)
	_actions_grid.add_theme_constant_override("v_separation", 6)
	_column.add_child(_actions_grid)

	_import_button = _make_button()
	_import_button.pressed.connect(_on_import_pressed)
	_actions_grid.add_child(_import_button)

	_add_button = _make_button()
	_add_button.pressed.connect(_open_add_dialog)
	_actions_grid.add_child(_add_button)

	_close_button = _make_button()
	_close_button.pressed.connect(close)
	_actions_grid.add_child(_close_button)

	_hints = ActionHints.new()
	_hints.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hints.clip_text = true
	_hints.set_actions([
		{ "text": "action.select", "action": "mimi_accept", "keyboard": "ENTER" },
		{ "text": "action.back", "action": "mimi_back", "keyboard": "ESC" },
	])
	_column.add_child(_hints)

	_touch_scroll = TouchScroll.new()
	_touch_scroll.name = "TouchScrollCheats"
	add_child(_touch_scroll)
	_touch_scroll.call("setup", _scroll, null, Callable(self, "close"))

	_build_dialog()
	_build_keyboard()


func _build_dialog() -> void:
	_dialog = Control.new()
	_dialog.name = "AddCheatDialog"
	_dialog.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dialog.mouse_filter = Control.MOUSE_FILTER_STOP
	_dialog.visible = false
	add_child(_dialog)

	var dim := ColorRect.new()
	var dim_color := MimiPalette.INK
	dim_color.a = 0.68
	dim.color = dim_color
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_dialog.add_child(dim)

	_dialog_panel = PanelContainer.new()
	_dialog.add_child(_dialog_panel)

	_dialog_column = VBoxContainer.new()
	_dialog_column.add_theme_constant_override("separation", 6)
	_dialog_panel.add_child(_dialog_column)

	_dialog_title = Label.new()
	_dialog_title.add_theme_color_override("font_color", MimiPalette.ACCENT)
	_dialog_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	MimiThemeFactory.style_title(_dialog_title, MimiThemeFactory.TITLE_FONT_SIZE)
	_dialog_column.add_child(_dialog_title)

	_dialog_name_button = _make_button()
	_dialog_name_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_dialog_name_button.pressed.connect(_on_name_field_pressed)
	_dialog_column.add_child(_dialog_name_button)

	_dialog_code_button = _make_button()
	_dialog_code_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_dialog_code_button.pressed.connect(_on_code_field_pressed)
	_dialog_column.add_child(_dialog_code_button)

	_dialog_status = Label.new()
	_dialog_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_dialog_status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_dialog_status.clip_text = true
	_dialog_status.add_theme_color_override("font_color", MimiPalette.ROSE)
	_dialog_status.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	_dialog_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dialog_column.add_child(_dialog_status)

	_dialog_actions = GridContainer.new()
	_dialog_actions.columns = 2
	_dialog_actions.add_theme_constant_override("h_separation", 6)
	_dialog_actions.add_theme_constant_override("v_separation", 6)
	_dialog_column.add_child(_dialog_actions)

	_dialog_cancel_button = _make_button()
	_dialog_cancel_button.pressed.connect(_close_add_dialog)
	_dialog_actions.add_child(_dialog_cancel_button)

	_dialog_save_button = _make_button()
	_dialog_save_button.pressed.connect(_on_add_save_pressed)
	_dialog_actions.add_child(_dialog_save_button)

	if _touch_scroll != null:
		_touch_scroll.blockers.append(_dialog)


func _build_keyboard() -> void:
	_keyboard = VirtualKeyboard.new()
	_keyboard.name = "CheatKeyboard"
	add_child(_keyboard)
	_keyboard.connect("path_accepted", Callable(self, "_on_keyboard_accepted"))
	_keyboard.connect("cancelled", Callable(self, "_on_keyboard_cancelled"))
	if _touch_scroll != null:
		_touch_scroll.blockers.append(_keyboard)


func _make_button() -> Button:
	var button := Button.new()
	button.custom_minimum_size = Vector2(0, MimiThemeFactory.BUTTON_HEIGHT)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.clip_text = true
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	SfxFeedback.attach(button, "accept")
	return button


func _apply_layout() -> void:
	if _panel == null:
		return
	var content := Ui.content_rect(8.0)
	var portrait := Ui.is_portrait()
	var compact := Ui.is_short() and not portrait
	_panel.position = content.position
	_panel.size = content.size
	_column.add_theme_constant_override("separation", 4 if compact else 6)
	if not portrait and content.size.x >= 620.0:
		_actions_grid.columns = 3
	elif portrait:
		_actions_grid.columns = 1
	else:
		_actions_grid.columns = 2
	var button_h := 44.0 if compact else 48.0
	for button: Button in [_import_button, _add_button, _close_button]:
		button.custom_minimum_size = Vector2(0, button_h)
		button.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	_hints.visible = not compact and not Ui.is_narrow()
	_scroll.custom_minimum_size = Vector2(0, 60.0)
	var inner_w := maxf(220.0, content.size.x - 24.0)
	_game_label.custom_minimum_size = Vector2(minf(220.0, inner_w * 0.5), 0)
	_empty_label.custom_minimum_size = Vector2(0, 96.0)
	# Add dialog.
	if _dialog_panel != null:
		var dialog_w := clampf(content.size.x - 24.0, 260.0, 520.0)
		var dialog_h := minf(content.size.y - 12.0, 330.0)
		_dialog_panel.position = Vector2(content.position.x + (content.size.x - dialog_w) * 0.5, content.position.y + (content.size.y - dialog_h) * 0.5)
		_dialog_panel.size = Vector2(dialog_w, dialog_h)
		_dialog_column.add_theme_constant_override("separation", 4 if compact else 6)
		for button: Button in [_dialog_name_button, _dialog_code_button, _dialog_save_button, _dialog_cancel_button]:
			button.custom_minimum_size = Vector2(0, button_h)
			button.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
		_dialog_actions.columns = 2
		_refresh_dialog_texts()
	_refresh_button_texts()


# ---- open / close ----------------------------------------------------------

func open(game_key: String, game_title: String, return_focus: Control = null) -> void:
	_game_key = game_key
	_game_title = game_title
	_return_focus = return_focus
	if _return_focus == null and is_inside_tree():
		_return_focus = get_viewport().gui_get_focus_owner()
	_entries = CheatModel.entries_of(Config.get_cheats(_game_key))
	_import_pending = false
	_status_key = ""
	_status_args = []
	_status_until_ms = 0
	_add_open = false
	_add_name = ""
	_add_code = ""
	_dialog_status_key = ""
	_keyboard_open = false
	_dialog.visible = false
	_apply_layout()
	_refresh_texts()
	_refresh_status()
	visible = true
	set_process(true)
	_refresh_rows(0)
	if _entries.is_empty():
		_add_button.grab_focus()
	Ui.request_redraw()


func close() -> void:
	if not visible:
		return
	if _keyboard_open:
		_keyboard.cancel()
	if _add_open:
		_close_add_dialog()
	if _import_pending:
		_import_pending = false
		_bridge.cheat_import_discard()
	visible = false
	set_process(false)
	var target := _return_focus
	_return_focus = null
	if _can_focus(target):
		target.grab_focus()
	closed.emit()
	Ui.request_redraw()


func request_back() -> bool:
	if _keyboard_open:
		_keyboard.cancel()
		return true
	if _add_open:
		_close_add_dialog()
		return true
	if visible:
		close()
		return true
	return false


func handle_input(event: InputEvent) -> bool:
	if not visible:
		return false
	if event.is_action_pressed("mimi_back"):
		return request_back()
	return false


func _can_focus(control: Control) -> bool:
	return control != null and is_instance_valid(control) and control.is_inside_tree() and control.is_visible_in_tree() and control.focus_mode != Control.FOCUS_NONE


# ---- texts / status --------------------------------------------------------

func _refresh_button_texts() -> void:
	if _title_label == null:
		return
	_title_label.text = Locale.t("cheat.title")
	_game_label.text = _game_title
	_empty_label.text = Locale.t("cheat.empty")
	_import_button.text = Locale.t("cheat.import")
	_add_button.text = Locale.t("cheat.add")
	_close_button.text = Locale.t("common.close")
	for index in _toggle_buttons.size():
		if index < _entries.size():
			_toggle_buttons[index].text = _entry_toggle_text(index)


func _entry_toggle_text(index: int) -> String:
	var entry: Dictionary = _entries[index]
	var display_name := str(entry.get("name", "")).strip_edges()
	if display_name.is_empty():
		display_name = Locale.t("cheat.unnamed", [index + 1])
	var state_key := "cheat.on" if bool(entry.get("enabled", false)) else "cheat.off"
	return "%s: %s" % [display_name, Locale.t(state_key)]


func _refresh_texts() -> void:
	_refresh_button_texts()
	_refresh_dialog_texts()


func _set_status(key: String, args: Array = [], duration_ms: int = 2600) -> void:
	_status_key = key
	_status_args = args
	_status_until_ms = Time.get_ticks_msec() + duration_ms if duration_ms > 0 else 0
	_refresh_status()


func _refresh_status() -> void:
	if _status_label == null:
		return
	_status_label.text = "" if _status_key.is_empty() else Locale.t(_status_key, _status_args)
	Ui.request_redraw()


# ---- rows ------------------------------------------------------------------

func _refresh_rows(focus_index: int = -1) -> void:
	var focus_owner := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	var keep_index := focus_index
	if keep_index < 0 and focus_owner != null:
		var toggle_at := _toggle_buttons.find(focus_owner)
		if toggle_at >= 0:
			keep_index = toggle_at
	for child: Node in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	_toggle_buttons.clear()
	_remove_buttons.clear()
	_empty_label.visible = _entries.is_empty()
	_scroll.visible = not _entries.is_empty()
	for index in _entries.size():
		var entry: Dictionary = _entries[index]
		var row := HBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.custom_minimum_size = Vector2(0, ROW_HEIGHT)
		row.add_theme_constant_override("separation", 6)
		_list.add_child(row)

		var toggle := _make_button()
		toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		toggle.size_flags_vertical = Control.SIZE_EXPAND_FILL
		toggle.clip_text = true
		toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
		toggle.autowrap_mode = TextServer.AUTOWRAP_OFF
		toggle.text = _entry_toggle_text(index)
		var enabled := bool(entry.get("enabled", false))
		if enabled:
			toggle.add_theme_color_override("font_color", MimiPalette.LIME)
		else:
			toggle.add_theme_color_override("font_color", MimiPalette.MIST)
		toggle.pressed.connect(_on_toggle_pressed.bind(index))
		toggle.focus_entered.connect(_on_row_focused)
		row.add_child(toggle)
		_toggle_buttons.append(toggle)

		var remove := _make_button()
		remove.custom_minimum_size = Vector2(96, ROW_HEIGHT)
		remove.size_flags_horizontal = Control.SIZE_SHRINK_END
		remove.text = Locale.t("cheat.remove")
		remove.pressed.connect(_on_remove_pressed.bind(index))
		remove.focus_entered.connect(_on_row_focused)
		row.add_child(remove)
		_remove_buttons.append(remove)
	if _entries.is_empty():
		if visible:
			_add_button.grab_focus()
		Ui.request_redraw()
		return
	if keep_index >= 0 and keep_index < _toggle_buttons.size() and visible:
		_toggle_buttons[keep_index].grab_focus()
	Ui.request_redraw()


func _on_row_focused() -> void:
	Sfx.play("move")


func _on_toggle_pressed(index: int) -> void:
	if index < 0 or index >= _entries.size():
		return
	_entries = CheatModel.toggle_entry(_entries, index)
	_commit(index)
	Ui.request_redraw()


func _on_remove_pressed(index: int) -> void:
	if index < 0 or index >= _entries.size():
		return
	_entries = CheatModel.remove_entry(_entries, index)
	_commit(mini(index, _entries.size() - 1))
	_set_status("cheat.removed")
	Sfx.play("back")


func _commit(focus_index: int = -1) -> void:
	Config.set_cheats(_game_key, { "entries": _entries } if not _entries.is_empty() else {})
	profile_changed.emit(_entries.duplicate(true))
	_refresh_rows(focus_index)


# ---- import .cht -----------------------------------------------------------

func _on_import_pressed() -> void:
	if _import_pending:
		return
	if not _bridge.is_available():
		_set_status("cheat.import_failed", [], 3000)
		return
	var raw: Variant = JSON.parse_string(_bridge.pick_cheat_file())
	if not raw is Dictionary or not bool((raw as Dictionary).get("ok", false)):
		_set_status("cheat.import_failed", [], 3000)
		return
	_import_pending = true
	_import_started_ms = Time.get_ticks_msec()
	_set_status("cheat.import_choose", [], IMPORT_TIMEOUT_MS)
	set_process(true)


func _poll_import() -> void:
	var parsed: Variant = JSON.parse_string(_bridge.cheat_import_status_json())
	if not parsed is Dictionary:
		_finish_import_error("read_failed")
		return
	var status: Dictionary = parsed
	if bool(status.get("busy", false)) and not bool(status.get("ready", false)):
		if Time.get_ticks_msec() - _import_started_ms > IMPORT_TIMEOUT_MS:
			_finish_import_error("timeout")
		return
	if not bool(status.get("ready", false)):
		return
	if not bool(status.get("ok", false)):
		_finish_import_error(str(status.get("error", "read_failed")))
		return
	var text := _bridge.take_cheat_text()
	_bridge.cheat_import_discard()
	_import_pending = false
	var result := CheatModel.parse_cht(text)
	if not bool(result.get("ok", false)):
		_set_status("cheat.no_codes", [], 3600)
		Sfx.play("error")
		return
	var merged := CheatModel.merge_entries(_entries, result.get("entries", []))
	_entries = merged.get("entries", [])
	var added := int(merged.get("added", 0))
	var skipped := int(merged.get("skipped", 0))
	_commit(mini(0, maxi(_entries.size() - 1, 0)))
	if added > 0:
		_set_status("cheat.imported", [added], 3200)
		Sfx.play("save")
	elif skipped > 0:
		_set_status("cheat.import_duplicates", [], 3200)
		Sfx.play("error")


func _finish_import_error(code: String) -> void:
	_import_pending = false
	_bridge.cheat_import_discard()
	match code:
		"cancelled":
			_set_status("cheat.import_cancelled", [], 2200)
		"too_large":
			_set_status("cheat.import_too_large", [], 3200)
		_:
			_set_status("cheat.import_failed", [], 3200)
			Sfx.play("error")


# ---- add dialog ------------------------------------------------------------

func _open_add_dialog() -> void:
	if _add_open:
		return
	_add_name = ""
	_add_code = ""
	_dialog_status_key = ""
	_add_open = true
	_dialog_status.text = ""
	_dialog.visible = true
	_apply_layout()
	_refresh_dialog_texts()
	_dialog_name_button.grab_focus()
	Ui.request_redraw()


func _close_add_dialog() -> void:
	if _keyboard_open:
		_keyboard.cancel()
	_add_open = false
	_add_active_field = ""
	_dialog.visible = false
	if not _toggle_buttons.is_empty():
		_toggle_buttons[0].grab_focus()
	else:
		_add_button.grab_focus()
	Ui.request_redraw()


func _on_name_field_pressed() -> void:
	_open_field("name")


func _on_code_field_pressed() -> void:
	_open_field("code")


func _open_field(field: String) -> void:
	_add_active_field = field
	_keyboard_open = true
	var current := _add_code if field == "code" else _add_name
	var button: Control = _dialog_code_button if field == "code" else _dialog_name_button
	_keyboard.call("open", current, button)
	Ui.request_redraw()


func _on_keyboard_accepted(text: String) -> void:
	if _add_active_field == "code":
		_add_code = text.strip_edges()
	else:
		_add_name = text.strip_edges()
	_keyboard_open = false
	_add_active_field = ""
	_refresh_dialog_texts()
	if not _add_code.is_empty():
		_dialog_code_button.grab_focus()
	else:
		_dialog_name_button.grab_focus()
	Ui.request_redraw()


func _on_keyboard_cancelled() -> void:
	_keyboard_open = false
	_add_active_field = ""
	Ui.request_redraw()


func _refresh_dialog_texts() -> void:
	if _dialog_title == null:
		return
	_dialog_title.text = Locale.t("cheat.add")
	_dialog_name_button.text = "%s: %s" % [Locale.t("cheat.field_name"), _add_name if not _add_name.is_empty() else Locale.t("cheat.not_set")]
	_dialog_code_button.text = "%s: %s" % [Locale.t("cheat.field_code"), _add_code if not _add_code.is_empty() else Locale.t("cheat.not_set")]
	_dialog_cancel_button.text = Locale.t("common.cancel")
	_dialog_save_button.text = Locale.t("cheat.save")
	_dialog_status.text = "" if _dialog_status_key.is_empty() else Locale.t(_dialog_status_key)


func _on_add_save_pressed() -> void:
	var result := CheatModel.add_entry(_entries, { "name": _add_name, "code": _add_code, "enabled": true })
	if not bool(result.get("ok", false)):
		var error := str(result.get("error", "invalid_code"))
		match error:
			"duplicate":
				_dialog_status_key = "cheat.duplicate"
			"full":
				_dialog_status_key = "cheat.full"
			_:
				_dialog_status_key = "cheat.invalid_code"
		_refresh_dialog_texts()
		Sfx.play("error")
		Ui.request_redraw()
		return
	_entries = result.get("entries", [])
	var added_index := _entries.size() - 1
	_dialog_status_key = ""
	_add_open = false
	_dialog.visible = false
	_commit(added_index)
	_set_status("cheat.added")
	Sfx.play("save")


# ---- process / locale / layout --------------------------------------------

func _process(_delta: float) -> void:
	if _import_pending:
		_poll_import()
	if _status_until_ms > 0 and Time.get_ticks_msec() >= _status_until_ms:
		_status_until_ms = 0
		_status_key = ""
		_status_args = []
		_refresh_status()


func _on_locale_changed() -> void:
	_refresh_texts()
	_refresh_status()
	_refresh_rows(-1)


# ---- debug snapshot --------------------------------------------------------

func get_ui_state() -> Dictionary:
	return {
		"panel": _panel,
		"title_label": _title_label,
		"game_label": _game_label,
		"status_label": _status_label,
		"scroll": _scroll,
		"list": _list,
		"import_button": _import_button,
		"add_button": _add_button,
		"close_button": _close_button,
		"toggle_buttons": _toggle_buttons.duplicate(),
		"remove_buttons": _remove_buttons.duplicate(),
		"dialog": _dialog,
		"dialog_panel": _dialog_panel,
		"name_button": _dialog_name_button,
		"code_button": _dialog_code_button,
		"save_button": _dialog_save_button,
		"cancel_button": _dialog_cancel_button,
		"dialog_status": _dialog_status,
		"keyboard": _keyboard,
		"entries": _entries.duplicate(true),
		"add_open": _add_open,
		"keyboard_open": _keyboard_open,
		"status_key": _status_key,
		"status_text": _status_label.text if _status_label != null else "",
		"import_pending": _import_pending,
		"add_name": _add_name,
		"add_code": _add_code,
		"game_key": _game_key,
		"title_text": _title_label.text,
		"toggle_labels": _toggle_labels(),
		"import_text": _import_button.text,
		"add_text": _add_button.text,
		"close_text": _close_button.text,
		"empty_text": _empty_label.text,
		"name_text": _dialog_name_button.text,
		"code_text": _dialog_code_button.text,
	}


func _toggle_labels() -> Array:
	var out: Array = []
	for button: Button in _toggle_buttons:
		if is_instance_valid(button):
			out.append(button.text)
	return out


## Rect snapshot of the open virtual keyboard (same shape as Home search) so
## touch/phone tests can tap keys by their label.
func keyboard_debug() -> Dictionary:
	if not _keyboard_open or _keyboard == null:
		return {}
	var kst: Dictionary = _keyboard.call("get_ui_state")
	var keys: Array = []
	for raw: Variant in kst.get("key_buttons", []):
		if not raw is Button:
			continue
		var button := raw as Button
		if not button.visible:
			continue
		var r := button.get_global_rect()
		keys.append({ "text": button.text, "x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y })
	return {
		"keys": keys,
		"accept": _ctrl_rect(kst.get("accept_button", null)),
		"cancel": _ctrl_rect(kst.get("cancel_button", null)),
		"clear": _ctrl_rect(kst.get("clear_button", null)),
		"space": _ctrl_rect(kst.get("space_button", null)),
		"panel": _ctrl_rect(kst.get("panel", null)),
	}


func _ctrl_rect(raw: Variant) -> Dictionary:
	if raw == null or not raw is Control:
		return {}
	var control := raw as Control
	var r := control.get_global_rect()
	return { "x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y }
