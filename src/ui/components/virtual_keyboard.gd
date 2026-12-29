extends Control

## Responsive on-screen keyboard used for search and path entry.
## Controller: D-pad/stick moves the highlighted key, A types it, Start
## accepts and B cancels. Keyboard: type directly, Enter accepts, Esc cancels.
## Touch: tap keys and the on-screen buttons. The panel fills the safe area;
## the 10-column key grid, special buttons and Cancel/Accept buttons scale
## to the window in portrait and landscape.

signal path_accepted(path: String)
signal cancelled

const KeyboardModelScript = preload("res://src/ui/models/keyboard_model.gd")
const NavRepeat = preload("res://src/ui/models/nav_repeat.gd")
const TextFit = preload("res://src/ui/models/text_fit.gd")
const KEY_COLUMNS := 10
const KEY_GAP := 4.0

var model = KeyboardModelScript.new()
var _nav := NavRepeat.new()

var _panel: PanelContainer
var _column: VBoxContainer
var _preview_panel: PanelContainer
var _preview_label: Label
var _keys_area: Control
var _key_buttons: Array[Button] = []
var _specials_grid: GridContainer
var _shift_button: Button
var _symbols_button: Button
var _space_button: Button
var _backspace_button: Button
var _clear_button: Button
var _actions_grid: GridContainer
var _cancel_button: Button
var _accept_button: Button
var _hint_label: Label
var _title_label: Label
var _previous_focus: Control
var _key_size := Vector2(40, 44)
var _key_origin_x := 0.0


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build()


func _ready() -> void:
	InputMode.mode_changed.connect(_on_mode_changed)
	Locale.locale_changed.connect(_on_locale_changed)
	Ui.changed.connect(_apply_layout)


func open(initial_text: String, return_focus: Control = null) -> void:
	_previous_focus = return_focus
	if _previous_focus == null and is_inside_tree():
		_previous_focus = get_viewport().gui_get_focus_owner()
	model.load_text(initial_text)
	_nav.reset()
	_apply_layout()
	visible = true
	_sync_all()


func is_open() -> bool:
	return visible


func _build() -> void:
	var dim := ColorRect.new()
	dim.color = MimiPalette.INK
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	_panel = PanelContainer.new()
	add_child(_panel)

	_column = VBoxContainer.new()
	_column.add_theme_constant_override("separation", 6)
	_panel.add_child(_column)

	_title_label = Label.new()
	_title_label.add_theme_color_override("font_color", MimiPalette.ACCENT)
	MimiThemeFactory.style_title(_title_label, MimiThemeFactory.TITLE_FONT_SIZE)
	_column.add_child(_title_label)

	_preview_panel = PanelContainer.new()
	_preview_panel.custom_minimum_size = Vector2(0, 36)
	_preview_panel.add_theme_stylebox_override("panel", MimiThemeFactory.flat_box(MimiPalette.INK, MimiPalette.STEEL, 1, 6))
	_column.add_child(_preview_panel)

	_preview_label = Label.new()
	_preview_label.clip_text = true
	_preview_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_preview_label.add_theme_color_override("font_color", MimiPalette.PAPER)
	_preview_label.add_theme_font_size_override("font_size", MimiThemeFactory.FONT_SIZE)
	_preview_panel.add_child(_preview_label)

	_keys_area = Control.new()
	_keys_area.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_keys_area.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_column.add_child(_keys_area)

	for row in 3:
		for col_index in KEY_COLUMNS:
			var button := _make_button("", Vector2(40, 44), true)
			button.pressed.connect(_on_key_button_pressed.bind(button))
			_keys_area.add_child(button)
			_key_buttons.append(button)

	_specials_grid = GridContainer.new()
	_specials_grid.columns = 5
	_specials_grid.add_theme_constant_override("h_separation", 4)
	_specials_grid.add_theme_constant_override("v_separation", 4)
	_column.add_child(_specials_grid)

	_shift_button = _make_button("", Vector2(0, 44), false)
	_shift_button.pressed.connect(_on_shift_pressed)
	_specials_grid.add_child(_shift_button)

	_symbols_button = _make_button("", Vector2(0, 44), false)
	_symbols_button.pressed.connect(_on_symbols_pressed)
	_specials_grid.add_child(_symbols_button)

	_space_button = _make_button("", Vector2(0, 44), false)
	_space_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_space_button.pressed.connect(_on_space_pressed)
	_specials_grid.add_child(_space_button)

	_backspace_button = _make_button("", Vector2(0, 44), false)
	_backspace_button.pressed.connect(_on_backspace_pressed)
	_specials_grid.add_child(_backspace_button)

	_clear_button = _make_button("", Vector2(0, 44), false)
	_clear_button.pressed.connect(_on_clear_pressed)
	_specials_grid.add_child(_clear_button)

	_actions_grid = GridContainer.new()
	_actions_grid.columns = 2
	_actions_grid.add_theme_constant_override("h_separation", 8)
	_actions_grid.add_theme_constant_override("v_separation", 6)
	_column.add_child(_actions_grid)

	_cancel_button = _make_button("", Vector2(0, 48), false)
	_cancel_button.add_theme_font_size_override("font_size", MimiThemeFactory.FONT_SIZE)
	_cancel_button.pressed.connect(_finish_cancelled)
	_actions_grid.add_child(_cancel_button)

	_accept_button = _make_button("", Vector2(0, 48), false)
	_accept_button.add_theme_font_size_override("font_size", MimiThemeFactory.FONT_SIZE)
	_accept_button.pressed.connect(_finish_accepted)
	_actions_grid.add_child(_accept_button)

	_hint_label = Label.new()
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	# Wrapped manually with TextFit (Label autowrap in a VBox inflates the
	# panel to hundreds of pixels at zero width).
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_hint_label.add_theme_color_override("font_color", MimiPalette.MIST)
	_hint_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	_column.add_child(_hint_label)


func _make_button(label_text: String, min_size: Vector2, is_key: bool) -> Button:
	var button := Button.new()
	button.text = label_text
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = min_size
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.clip_text = true
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE if not is_key else MimiThemeFactory.FONT_SIZE)
	return button


## Responsive panel + key grid sizing. Portrait: narrower 10-column keys and
## a 3-column specials grid (2 rows); landscape: wider keys and one specials
## row; compact landscape hides the title and hint to keep everything visible.
func _apply_layout() -> void:
	if _panel == null:
		return
	var content := Ui.content_rect(6.0)
	var portrait := Ui.is_portrait()
	var compact := Ui.is_short() and not portrait
	_panel.position = content.position
	_panel.size = content.size
	var inner_w := maxf(120.0, content.size.x - 24.0)
	var inner_h := maxf(120.0, content.size.y - 24.0)
	_title_label.visible = not compact
	_hint_label.visible = not compact
	_preview_panel.custom_minimum_size = Vector2(0, 24 if compact else (36 if portrait else 34))
	_specials_grid.columns = 5 if not portrait else 3
	var specials_rows := 1 if not portrait else 2
	var spec_h := 44.0 if compact else (46.0 if portrait else 48.0)
	var action_h := 44.0 if compact else (52.0 if portrait else 48.0)
	var fixed_h := 0.0
	var hint_h := 0.0
	if not compact:
		fixed_h += 20.0 + 6.0 # title
		fixed_h += (24.0 if compact else 36.0) + 6.0 # preview
		var wrapped := TextFit.wrap_text(_hint_text(), inner_w, MimiThemeFactory.SMALL_FONT_SIZE)
		_hint_label.text = wrapped
		var hint_lines := wrapped.count("\n") + 1
		hint_h = float(hint_lines) * float(MimiThemeFactory.SMALL_FONT_SIZE) + 4.0
		fixed_h += hint_h
	if _specials_grid.columns == 3:
		fixed_h += float(specials_rows) * spec_h + 4.0
	else:
		fixed_h += spec_h
	fixed_h += action_h + 18.0 # actions + separations
	# Key area height.
	var key_space := inner_h - fixed_h
	var key_h := floorf((key_space - 2.0 * KEY_GAP) / 3.0)
	key_h = clampf(key_h, 34.0, 64.0 if portrait else 58.0)
	var key_w := floorf((inner_w - float(KEY_COLUMNS - 1) * KEY_GAP) / float(KEY_COLUMNS))
	key_w = clampf(key_w, 24.0, 96.0)
	_key_size = Vector2(key_w, key_h)
	var grid_w := float(KEY_COLUMNS) * key_w + float(KEY_COLUMNS - 1) * KEY_GAP
	_key_origin_x = floorf((inner_w - grid_w) * 0.5)
	_keys_area.custom_minimum_size = Vector2(inner_w, 3.0 * key_h + 2.0 * KEY_GAP)
	_keys_area.size = Vector2(inner_w, 3.0 * key_h + 2.0 * KEY_GAP)
	_column.custom_minimum_size = Vector2(inner_w, 0.0)
	_specials_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_actions_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for button: Button in [_shift_button, _symbols_button, _space_button, _backspace_button, _clear_button]:
		button.custom_minimum_size = Vector2(0, spec_h)
	for button: Button in [_cancel_button, _accept_button]:
		button.custom_minimum_size = Vector2(0, action_h)
	_column.add_theme_constant_override("separation", 3 if compact else 6)
	_layout_keys()


func _layout_keys() -> void:
	var rows := model.get_rows()
	for slot in _key_buttons.size():
		var button := _key_buttons[slot]
		var row_index := slot / KEY_COLUMNS
		var col_index := slot % KEY_COLUMNS
		if row_index >= rows.size():
			continue
		var count: int = (rows[row_index] as Array).size()
		var offset := floori(float(KEY_COLUMNS - count) * 0.5)
		var x := _key_origin_x + float(col_index + offset) * (_key_size.x + KEY_GAP)
		var y := float(row_index) * (_key_size.y + KEY_GAP)
		button.position = Vector2(x, y)
		button.size = _key_size
		button.custom_minimum_size = _key_size


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey:
		if _handle_physical_key(event as InputEventKey):
			get_viewport().set_input_as_handled()
		return
	var fresh := _nav.is_new_press(event)
	if event.is_action_pressed("mimi_left"):
		if fresh:
			_move_cursor(-1, 0)
	elif event.is_action_pressed("mimi_right"):
		if fresh:
			_move_cursor(1, 0)
	elif event.is_action_pressed("mimi_up"):
		if fresh:
			_move_cursor(0, -1)
	elif event.is_action_pressed("mimi_down"):
		if fresh:
			_move_cursor(0, 1)
	elif event.is_action_pressed("mimi_accept"):
		model.activate_cursor()
		_sync_text()
	elif event.is_action_pressed("mimi_x"):
		model.backspace()
		_sync_text()
	elif event.is_action_pressed("mimi_y"):
		model.toggle_shift()
		_refresh_layer()
	elif event.is_action_pressed("mimi_r"):
		model.toggle_symbols()
		_refresh_layer()
	elif event.is_action_pressed("mimi_l"):
		if model.insert_char(" "):
			_sync_text()
	elif event.is_action_pressed("mimi_select"):
		model.clear()
		_sync_text()
	elif event.is_action_pressed("mimi_menu"):
		_finish_accepted()
	elif event.is_action_pressed("mimi_back"):
		_finish_cancelled()
	else:
		return
	get_viewport().set_input_as_handled()


func _handle_physical_key(event: InputEventKey) -> bool:
	if not event.pressed:
		return false
	if event.ctrl_pressed or event.alt_pressed or event.meta_pressed:
		return false
	var keycode := event.keycode
	if keycode == KEY_ESCAPE:
		_finish_cancelled()
		return true
	if keycode == KEY_ENTER or keycode == KEY_KP_ENTER:
		_finish_accepted()
		return true
	if keycode == KEY_BACKSPACE:
		model.backspace()
		_sync_text()
		return true
	if keycode == KEY_DELETE:
		model.clear()
		_sync_text()
		return true
	if keycode == KEY_LEFT:
		_move_cursor(-1, 0)
		return true
	if keycode == KEY_RIGHT:
		_move_cursor(1, 0)
		return true
	if keycode == KEY_UP:
		_move_cursor(0, -1)
		return true
	if keycode == KEY_DOWN:
		_move_cursor(0, 1)
		return true
	var code := event.unicode
	if code >= 32 and code != 127:
		if model.insert_char(String.chr(code)):
			_sync_text()
		return true
	return false


func _move_cursor(dx: int, dy: int) -> void:
	model.move_cursor(dx, dy)
	_sync_text()


func _on_key_button_pressed(button: Button) -> void:
	var ch := str(button.get_meta("char", ""))
	if ch.is_empty():
		return
	if model.insert_char(ch):
		_sync_text()


func _on_shift_pressed() -> void:
	model.toggle_shift()
	_refresh_layer()


func _on_symbols_pressed() -> void:
	model.toggle_symbols()
	_refresh_layer()


func _on_space_pressed() -> void:
	if model.insert_char(" "):
		_sync_text()


func _on_backspace_pressed() -> void:
	model.backspace()
	_sync_text()


func _on_clear_pressed() -> void:
	model.clear()
	_sync_text()


func _finish_accepted() -> void:
	_finish(true)


func _finish_cancelled() -> void:
	_finish(false)


## Public cancel used by the app-level Android back gesture.
func cancel() -> void:
	_finish_cancelled()


func _finish(accepted: bool) -> void:
	if not visible:
		return
	visible = false
	_nav.reset()
	var entered: String = model.text
	var target := _previous_focus
	_previous_focus = null
	if target != null and is_instance_valid(target) and target.is_inside_tree() and target.is_visible_in_tree() and target.focus_mode != Control.FOCUS_NONE:
		target.grab_focus()
	if accepted:
		path_accepted.emit(entered)
	else:
		cancelled.emit()


func _sync_all() -> void:
	_title_label.text = Locale.t("keyboard.title")
	_cancel_button.text = Locale.t("keyboard.cancel")
	_accept_button.text = Locale.t("keyboard.accept")
	_space_button.text = Locale.t("keyboard.space")
	_backspace_button.text = Locale.t("keyboard.backspace")
	_clear_button.text = Locale.t("keyboard.clear")
	_refresh_layer()
	_refresh_hint()


func _refresh_layer() -> void:
	_refresh_keys()
	_refresh_special_buttons()
	_refresh_preview()
	_layout_keys()


func _refresh_keys() -> void:
	var rows := model.get_rows()
	var active_slots: Dictionary = {}
	for row_index in rows.size():
		var row: Array = rows[row_index]
		for column_index in row.size():
			var slot := row_index * KEY_COLUMNS + column_index
			if slot >= _key_buttons.size():
				break
			var button := _key_buttons[slot]
			var ch := str(row[column_index])
			active_slots[slot] = true
			button.visible = true
			button.text = ch
			button.set_meta("char", ch)
	for slot in _key_buttons.size():
		if not active_slots.has(slot):
			_key_buttons[slot].visible = false
			_key_buttons[slot].set_meta("char", "")
	_refresh_cursor_styles()


func _refresh_special_buttons() -> void:
	_shift_button.text = Locale.t("keyboard.layer_lowercase") if model.is_uppercase() else Locale.t("keyboard.layer_uppercase")
	_symbols_button.text = Locale.t("keyboard.layer_letters") if model.is_symbols() else Locale.t("keyboard.layer_symbols")


func _refresh_cursor_styles() -> void:
	var cursor_slot: int = model.cursor.y * KEY_COLUMNS + model.cursor.x
	for slot in _key_buttons.size():
		var button := _key_buttons[slot]
		var is_cursor := slot == cursor_slot
		var normal_bg := MimiPalette.DEEP if is_cursor else MimiPalette.SLATE
		var normal_border := MimiPalette.ACCENT if is_cursor else MimiPalette.STEEL
		var border_width := 2 if is_cursor else 1
		button.add_theme_stylebox_override("normal", MimiThemeFactory.flat_box(normal_bg, normal_border, border_width, 0))
		button.add_theme_stylebox_override("hover", MimiThemeFactory.flat_box(MimiPalette.DEEP, MimiPalette.MIST, border_width, 0))
		button.add_theme_stylebox_override("pressed", MimiThemeFactory.flat_box(MimiPalette.ACCENT, MimiPalette.WHITE, border_width, 0))
		button.add_theme_color_override("font_color", MimiPalette.WHITE if is_cursor else MimiPalette.PAPER)
		button.add_theme_color_override("font_hover_color", MimiPalette.WHITE)
		button.add_theme_color_override("font_pressed_color", MimiPalette.INK)


func _sync_text() -> void:
	_refresh_preview()
	_refresh_cursor_styles()


func _refresh_preview() -> void:
	if model.text.is_empty():
		_preview_label.text = Locale.t("keyboard.empty")
		_preview_label.add_theme_color_override("font_color", MimiPalette.MIST)
		return
	_preview_label.add_theme_color_override("font_color", MimiPalette.PAPER)
	var font := _preview_label.get_theme_font("font")
	var max_width := _preview_panel.size.x - 12.0
	if max_width <= 24.0:
		max_width = 380.0
	var shown := _fit_tail(model.text + "_", max_width, font)
	_preview_label.text = shown


static func _fit_tail(raw: String, max_width: float, font: Font) -> String:
	if font == null:
		return raw
	if font.get_string_size(raw, HORIZONTAL_ALIGNMENT_LEFT, -1, MimiThemeFactory.FONT_SIZE).x <= max_width:
		return raw
	var prefix := "..."
	var cut := 0
	while cut < raw.length() - 1 and font.get_string_size(prefix + raw.substr(cut), HORIZONTAL_ALIGNMENT_LEFT, -1, MimiThemeFactory.FONT_SIZE).x > max_width:
		cut += 1
	return prefix + raw.substr(cut)


func _hint_text() -> String:
	match InputMode.mode:
		InputMode.Device.CONTROLLER:
			return Locale.t("keyboard.hint_controller")
		InputMode.Device.KEYBOARD:
			return Locale.t("keyboard.hint_keyboard")
		_:
			return Locale.t("keyboard.hint_touch")


func _refresh_hint() -> void:
	if _panel != null and _panel.is_inside_tree():
		_apply_layout()
	else:
		_hint_label.text = _hint_text()


func _on_mode_changed(_mode: int) -> void:
	_refresh_hint()


func _on_locale_changed() -> void:
	if visible or _title_label != null:
		_sync_all()


## Public read-only snapshot used by automated UI tests instead of reaching
## into private fields directly.
func get_ui_state() -> Dictionary:
	return {
		"nav": _nav,
		"panel": _panel,
		"preview_panel": _preview_panel,
		"preview_label": _preview_label,
		"keys_area": _keys_area,
		"key_buttons": _key_buttons,
		"shift_button": _shift_button,
		"symbols_button": _symbols_button,
		"space_button": _space_button,
		"backspace_button": _backspace_button,
		"clear_button": _clear_button,
		"cancel_button": _cancel_button,
		"accept_button": _accept_button,
		"hint_label": _hint_label,
		"title_label": _title_label,
		"previous_focus": _previous_focus,
	}
