extends Button

## Single focusable row that cycles through options. Tap/accept cycles
## forward; left/right cycle backward/forward; keyboard and gamepad share
## the Button's native focus activation.

signal selection_changed(value: Variant)

const NavRepeat = preload("res://src/ui/models/nav_repeat.gd")

var title_key := ""
var title_override := ""
var _options: Array = []
var _selected_index := 0
var _nav := NavRepeat.new()


func _ready() -> void:
	focus_mode = Control.FOCUS_NONE if disabled else Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	pressed.connect(_on_pressed)
	focus_entered.connect(func() -> void: Sfx.play("move"))
	focus_exited.connect(func() -> void: _nav.reset())
	Locale.locale_changed.connect(_refresh_text)
	_refresh_text()


func configure(p_title_key: String, options: Array, initial_value: Variant = null) -> void:
	title_key = p_title_key
	title_override = ""
	_apply_options(options, initial_value)


## Same row with a literal title (for system names and other non-key labels).
func configure_titled(p_title_text: String, options: Array, initial_value: Variant = null) -> void:
	title_key = ""
	title_override = p_title_text
	_apply_options(options, initial_value)


func _apply_options(options: Array, initial_value: Variant) -> void:
	_options = options.duplicate(true)
	_selected_index = 0
	if initial_value != null:
		for index in _options.size():
			if _options[index].get("value") == initial_value:
				_selected_index = index
				break
	if is_inside_tree():
		_refresh_text()


func get_value() -> Variant:
	if _options.is_empty():
		return null
	return _options[_selected_index].get("value")


func get_selected_index() -> int:
	return _selected_index


func set_value(value: Variant, emit: bool = false) -> bool:
	for index in _options.size():
		if _options[index].get("value") == value:
			if index == _selected_index:
				return true
			_selected_index = index
			_refresh_text()
			if emit:
				selection_changed.emit(get_value())
			return true
	return false


func cycle(direction: int) -> void:
	if _options.is_empty():
		return
	_selected_index = wrapi(_selected_index + direction, 0, _options.size())
	_refresh_text()
	Sfx.play("toggle")
	selection_changed.emit(get_value())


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


func _refresh_text() -> void:
	if _options.is_empty():
		return
	if title_key.is_empty() and title_override.is_empty():
		return
	var option: Dictionary = _options[_selected_index]
	var value_key := str(option.get("text_key", ""))
	var value_text := Locale.t(value_key) if not value_key.is_empty() else str(option.get("text", ""))
	var row_title := title_override if not title_override.is_empty() else Locale.t(title_key)
	text = "%s: %s" % [row_title, value_text]


## Public read-only snapshot used by automated UI tests instead of reaching
## into private fields directly.
func get_ui_state() -> Dictionary:
	return {
		"options": _options,
		"selected_index": _selected_index,
		"nav": _nav,
	}
