extends Button

## Read-only path display that opens the virtual keyboard when pressed.
## Long paths show their tail (the most useful part) instead of clipping it.

signal edit_requested(current: String)

const MAX_DISPLAY_WIDTH := 430.0

var value := ""


func _ready() -> void:
	focus_mode = Control.FOCUS_ALL
	clip_text = true
	alignment = HORIZONTAL_ALIGNMENT_LEFT
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	pressed.connect(_on_pressed)
	resized.connect(_refresh_display)
	if not Locale.locale_changed.is_connected(_refresh_display):
		Locale.locale_changed.connect(_refresh_display)
	_refresh_display()


func set_value(path: String) -> void:
	value = path
	if is_inside_tree():
		_refresh_display()


func get_value() -> String:
	return value


func _on_pressed() -> void:
	edit_requested.emit(value)


func _refresh_display() -> void:
	var available := size.x
	if available <= 4.0:
		available = maxf(custom_minimum_size.x, MAX_DISPLAY_WIDTH)
	var inner := maxf(available - 12.0, 24.0)
	var display := value
	if display.is_empty():
		display = Locale.t("settings.path_empty")
	var font := get_theme_font("font")
	if font != null and font.get_string_size(display, HORIZONTAL_ALIGNMENT_LEFT, -1, MimiThemeFactory.FONT_SIZE).x > inner:
		var prefix := "..."
		while display.length() > 1 and font.get_string_size(prefix + display, HORIZONTAL_ALIGNMENT_LEFT, -1, MimiThemeFactory.FONT_SIZE).x > inner:
			display = display.substr(1)
		display = prefix + display
	text = display
	if value.is_empty():
		add_theme_color_override("font_color", MimiPalette.MIST)
	else:
		add_theme_color_override("font_color", MimiPalette.PAPER)
