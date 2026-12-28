extends Label

## Adaptive action hint line. Actions are dictionaries:
##   { "text": "action.play", "controller": "A", "keyboard": "ENTER", "touch": "TOCA" }
## The line follows the active input device and current locale.

var show_on_touch := false

var _actions: Array = []


func _ready() -> void:
	add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	# Single-line by default: inside a VBoxContainer an autowrapping label
	# reports a huge minimum height and pushes sibling buttons off-screen.
	# Screens that have room for two lines enable wrapping explicitly.
	autowrap_mode = TextServer.AUTOWRAP_OFF
	clip_text = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_color_override("font_color", MimiPalette.MIST)
	if not Locale.locale_changed.is_connected(_refresh):
		Locale.locale_changed.connect(_refresh)
	if not InputMode.mode_changed.is_connected(_on_mode_changed):
		InputMode.mode_changed.connect(_on_mode_changed)
	if not Controls.profile_changed.is_connected(_on_controls_changed):
		Controls.profile_changed.connect(_on_controls_changed)
	if not Controls.bindings_changed.is_connected(_on_controls_changed):
		Controls.bindings_changed.connect(_on_controls_changed)
	_refresh()


func set_actions(actions: Array) -> void:
	_actions = actions.duplicate(true)
	if is_inside_tree():
		_refresh()


func set_show_on_touch(enabled: bool) -> void:
	show_on_touch = enabled
	if is_inside_tree():
		_refresh()


func _on_mode_changed(_mode: int) -> void:
	_refresh()


func _on_controls_changed(_profile_name: String) -> void:
	_refresh()


func _refresh() -> void:
	if not is_inside_tree():
		return
	var device: int = InputMode.mode
	if device == InputMode.Device.TOUCH and not show_on_touch:
		text = ""
		return
	var parts: PackedStringArray = []
	for action: Dictionary in _actions:
		if device == InputMode.Device.TOUCH and action.get("touch", null) == false:
			continue
		var label_text := Locale.t(str(action.get("text", "")))
		var glyph := ""
		match device:
			InputMode.Device.CONTROLLER:
				if action.has("action"):
					glyph = Controls.get_action_glyph(str(action["action"]))
				else:
					glyph = str(action.get("controller", ""))
			InputMode.Device.KEYBOARD:
				glyph = str(action.get("keyboard", ""))
			InputMode.Device.TOUCH:
				glyph = str(action.get("touch", ""))
		if device == InputMode.Device.CONTROLLER and action.has("action") and glyph.is_empty():
			continue
		if glyph.is_empty():
			parts.append(label_text)
		else:
			parts.append("%s %s" % [glyph, label_text])
	text = "  ".join(parts)


## Public read-only UI snapshot for tests (avoids private-field access).
func get_ui_state() -> Dictionary:
	return {
		"actions": _actions,
	}
