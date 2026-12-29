extends Control

## Scene-backed Home search control: top-bar SEARCH button plus the virtual
## keyboard modal. Home/HomeLayout own placement; this component owns query
## entry and keyboard wiring.

signal search_requested
signal query_changed(query: String)

const TextFit = preload("res://src/ui/models/text_fit.gd")

@onready var button: Button = $SearchButton
@onready var keyboard = $SearchKeyboard

var query := ""


func _ready() -> void:
	button.clip_text = true
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(func() -> void: search_requested.emit())
	keyboard.path_accepted.connect(_on_accepted)
	refresh_texts()


func refresh_texts() -> void:
	if button == null:
		return
	button.text = Locale.t("action.search")


func apply_font(font_size: int) -> void:
	if button != null:
		button.add_theme_font_size_override("font_size", font_size)


func open(return_focus: Control = null) -> void:
	keyboard.open(query, return_focus if return_focus != null else button)


func is_open() -> bool:
	return keyboard.is_open()


func cancel() -> void:
	if keyboard != null:
		keyboard.cancel()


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
