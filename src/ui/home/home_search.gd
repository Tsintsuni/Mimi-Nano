extends Control

## Scene-backed Home search control: top-bar SEARCH button plus the virtual
## keyboard modal. Home owns filtering; this component owns query entry/layout.

signal search_requested
signal query_changed(query: String)

@onready var button: Button = $SearchButton
@onready var keyboard = $SearchKeyboard

var query := ""


func _ready() -> void:
	button.pressed.connect(func() -> void: search_requested.emit())
	keyboard.path_accepted.connect(_on_accepted)
	refresh_texts()


func refresh_texts() -> void:
	if button == null:
		return
	button.text = Locale.t("action.search")
	var font := button.get_theme_font("font")
	var width := 48.0
	if font != null:
		width = maxf(48.0, ceilf(font.get_string_size(button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, MimiThemeFactory.FONT_SIZE).x) + 8.0)
	button.custom_minimum_size = Vector2(width, 18)
	button.size = Vector2(width, 18)
	button.position = Vector2(60, 2)


func get_width() -> float:
	return button.size.x


func open(return_focus: Control = null) -> void:
	keyboard.open(query, return_focus if return_focus != null else button)


func is_open() -> bool:
	return keyboard.is_open()


func _on_accepted(entered: String) -> void:
	query = entered.strip_edges().to_lower()
	query_changed.emit(query)


func get_ui_state() -> Dictionary:
	return {
		"button": button,
		"keyboard": keyboard,
		"query": query,
		"is_open": is_open(),
	}
