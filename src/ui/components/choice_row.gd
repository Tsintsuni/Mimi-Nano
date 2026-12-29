extends Button

## Single focusable row that cycles through options. Tap/accept cycles
## forward; left/right cycle backward/forward; keyboard and gamepad share
## the Button's native focus activation.
##
## Responsive text: the row shows "Title: Value" on one line when it fits the
## available width at body size (12), otherwise at 11, otherwise wraps the
## value onto a second line so long localized labels never clip.

signal selection_changed(value: Variant)

const NavRepeat = preload("res://src/ui/models/nav_repeat.gd")
const TextFit = preload("res://src/ui/models/text_fit.gd")
const OptionPickerSheet = preload("res://src/ui/components/option_picker_sheet.gd")
const TouchGesture = preload("res://src/ui/models/touch_gesture.gd")

var title_key := ""
var title_override := ""
var _options: Array = []
var _selected_index := 0
var _nav := NavRepeat.new()
var _two_lines := false


## Width is owned by the parent container. Reporting the label's natural width
## as a minimum would let a long row (e.g. "Flash protection: Inherit default")
## widen its panel past the portrait window before _refresh_text can shrink it.
func _get_minimum_size() -> Vector2:
	return Vector2(64.0, 24.0)


func _ready() -> void:
	focus_mode = Control.FOCUS_NONE if disabled else Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	alignment = HORIZONTAL_ALIGNMENT_LEFT
	clip_text = false
	autowrap_mode = TextServer.AUTOWRAP_OFF
	add_theme_font_size_override("font_size", MimiThemeFactory.FONT_SIZE)
	pressed.connect(_on_pressed)
	focus_entered.connect(func() -> void: Sfx.play("move"))
	focus_exited.connect(func() -> void: _nav.reset())
	resized.connect(_refresh_text)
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


## Touch activation routed by TouchScroll (raw touch is captured before the
## native Button press): two-option rows toggle directly, rows with three or
## more options open the single-choice bottom sheet.
func handle_touch_tap() -> void:
	if disabled or _options.is_empty():
		return
	if TouchGesture.row_opens_picker(_options.size()):
		_open_picker_sheet()
		return
	cycle(1)


## Horizontal swipe on a value row steps to the next/previous value.
func handle_touch_swipe(direction: int) -> void:
	if disabled or _options.size() <= 1 or direction == 0:
		return
	cycle(1 if direction > 0 else -1)


func _open_picker_sheet() -> void:
	var row_title := title_override if not title_override.is_empty() else Locale.t(title_key)
	var picker_options: Array = []
	for raw: Variant in _options:
		var option: Dictionary = raw
		var text_key := str(option.get("text_key", ""))
		var text := Locale.t(text_key) if not text_key.is_empty() else str(option.get("text", ""))
		picker_options.append({ "text": text })
	OptionPickerSheet.open_for_row(self, row_title, picker_options, _selected_index, Callable(self, "_on_picker_picked"))


func _on_picker_picked(index: int) -> void:
	if index < 0 or index >= _options.size():
		return
	if index == _selected_index:
		return
	_selected_index = index
	_refresh_text()
	Sfx.play("toggle")
	selection_changed.emit(get_value())


## Recomputes the label layout for the current row width. Returns true when
## the row needs the taller two-line height.
func _refresh_text() -> void:
	if _options.is_empty():
		return
	if title_key.is_empty() and title_override.is_empty():
		return
	var option: Dictionary = _options[_selected_index]
	var value_key := str(option.get("text_key", ""))
	var value_text := Locale.t(value_key) if not value_key.is_empty() else str(option.get("text", ""))
	var row_title := title_override if not title_override.is_empty() else Locale.t(title_key)
	var full := "%s: %s" % [row_title, value_text]
	var width := size.x
	if width <= 40.0:
		width = 400.0
	# Keep a safety margin for the vertical scrollbar and borders; on narrow
	# (portrait phone) rows prefer a wrapped two-line label over a cramped
	# single line that could widen the panel past the window.
	var available := width - 24.0
	if Ui.is_narrow():
		available = minf(available, 344.0)
	available = maxf(80.0, available)
	var body := MimiThemeFactory.FONT_SIZE
	var small := MimiThemeFactory.SMALL_FONT_SIZE
	var new_size := body
	_two_lines = false
	if TextFit.text_fits(full, available, body):
		text = full
	elif TextFit.text_fits(full, available, small):
		text = full
		new_size = small
	else:
		_two_lines = true
		if TextFit.text_fits(row_title, available, body) and TextFit.text_fits(value_text, available, body):
			text = "%s\n%s" % [row_title, value_text]
		elif TextFit.text_fits(row_title, available, small) and TextFit.text_fits(value_text, available, small):
			text = "%s\n%s" % [row_title, value_text]
			new_size = small
		elif TextFit.text_fits(full, available, 10):
			text = full
			new_size = 10
		else:
			text = "%s\n%s" % [row_title, value_text]
			new_size = 10
	add_theme_font_size_override("font_size", new_size)


## Two-line rows need a little more height than the 48px one-line target.
func is_two_line() -> bool:
	return _two_lines


func apply_row_width(row_width: float) -> void:
	size.x = row_width
	_refresh_text()


## Public read-only snapshot used by automated UI tests instead of reaching
## into private fields directly.
func get_ui_state() -> Dictionary:
	return {
		"options": _options,
		"selected_index": _selected_index,
		"nav": _nav,
		"two_lines": _two_lines,
	}
