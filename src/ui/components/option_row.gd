extends Button

## Focusable per-core option row: shows "LABEL: VALUE", cycles values with
## left/right, accept/tap advances forward. Emits value_changed only for user
## actions, so programmatic refreshes do not write config.
## Wraps to a taller row when a long option label/value does not fit.

signal value_changed(option_key: String, value: String)
signal focused_option(definition: Dictionary)

const NavRepeat = preload("res://src/ui/models/nav_repeat.gd")
const TextFit = preload("res://src/ui/models/text_fit.gd")

var option_key := ""
var _definition: Dictionary = {}
var _values: Array = []
var _selected := 0
var _nav := NavRepeat.new()


func _ready() -> void:
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	clip_text = false
	text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	alignment = HORIZONTAL_ALIGNMENT_LEFT
	add_theme_font_size_override("font_size", MimiThemeFactory.FONT_SIZE)
	custom_minimum_size = Vector2(0, 52)
	pressed.connect(_on_pressed)
	focus_entered.connect(_on_focus_entered)
	focus_exited.connect(func() -> void: _nav.reset())
	resized.connect(_update_height)
	_refresh_text()


func configure(definition: Dictionary, current_value: String) -> void:
	_definition = definition.duplicate(true)
	option_key = str(_definition.get("key", ""))
	_values = (_definition.get("values", []) as Array).duplicate(true)
	_selected = 0
	for index in _values.size():
		if str((_values[index] as Dictionary).get("value", "")) == current_value:
			_selected = index
			break
	if _values.is_empty():
		_values = [{ "value": current_value, "label": current_value }]
	_refresh_text()


func get_value() -> String:
	if _values.is_empty():
		return ""
	return str((_values[_selected] as Dictionary).get("value", ""))


func set_value(value: String, emit: bool = false) -> bool:
	for index in _values.size():
		if str((_values[index] as Dictionary).get("value", "")) == value:
			if index == _selected:
				return true
			_selected = index
			_refresh_text()
			if emit:
				value_changed.emit(option_key, get_value())
			return true
	return false


func cycle(direction: int) -> void:
	if _values.size() <= 1:
		return
	_selected = wrapi(_selected + direction, 0, _values.size())
	_refresh_text()
	Sfx.play("toggle")
	value_changed.emit(option_key, get_value())


func _gui_input(event: InputEvent) -> void:
	var fresh := _nav.is_new_press(event)
	if event.is_action_pressed("ui_left"):
		if fresh:
			cycle(-1)
		accept_event()
	elif event.is_action_pressed("ui_right"):
		if fresh:
			cycle(1)
		accept_event()


func _on_pressed() -> void:
	cycle(1)


func _on_focus_entered() -> void:
	focused_option.emit(_definition.duplicate(true))


func _refresh_text() -> void:
	if _definition.is_empty():
		return
	if _values.is_empty():
		text = str(_definition.get("label", option_key))
	else:
		var selected: Dictionary = _values[_selected]
		text = "%s: %s" % [str(_definition.get("label", option_key)), str(selected.get("label", selected.get("value", "")))]
	_update_height()


func _update_height() -> void:
	if text.is_empty():
		return
	var font_size := MimiThemeFactory.FONT_SIZE
	var width := size.x
	if width <= 60.0:
		width = 360.0
	var usable := maxf(80.0, width - 24.0)
	var lines := maxi(1, TextFit.line_count(text, usable, font_size))
	var height := maxf(52.0, float(lines) * float(font_size) + 22.0)
	custom_minimum_size = Vector2(custom_minimum_size.x, height)


## Public read-only UI snapshot for tests (avoids private-field access).
func get_ui_state() -> Dictionary:
	return {
		"definition": _definition,
		"values": _values,
		"selected": _selected,
		"nav": _nav,
	}
