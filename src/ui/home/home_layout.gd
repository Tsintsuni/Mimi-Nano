extends Control

## Scene-backed Home chrome composition: header, carousel, footer message,
## ADD GAMES buttons, adaptive hints and the search modal on top.
## Home owns selection/filtering/launch state; this component owns layout.

signal add_games_pressed

const CANVAS_WIDTH := 480.0
const HINT_ACTIONS := [
	{ "text": "action.play", "action": "mimi_accept", "keyboard": "ENTER" },
	{ "text": "action.back", "action": "mimi_back", "keyboard": "ESC", "touch": false },
	{ "text": "action.settings", "action": "mimi_y", "keyboard": "V" },
	{ "text": "action.tabs", "action": "mimi_l", "keyboard": "Q / E", "touch": false },
]

@onready var header: Control = $Header
@onready var carousel: Control = $Carousel
@onready var message_label: Label = $MessageLabel
@onready var add_button: Button = $AddButton
@onready var empty_add_button: Button = $EmptyAddButton
@onready var hints: Label = $Hints
@onready var search: Control = $Search


func _ready() -> void:
	_style_button(add_button)
	_style_button(empty_add_button)
	add_button.pressed.connect(func() -> void: add_games_pressed.emit())
	empty_add_button.pressed.connect(func() -> void: add_games_pressed.emit())
	hints.set_show_on_touch(true)
	_refresh_hints([])


func _style_button(button: Button) -> void:
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.clip_text = true
	var normal := MimiThemeFactory.flat_box(MimiPalette.DEEP, MimiPalette.ACCENT, 1, 0)
	var hover := MimiThemeFactory.flat_box(MimiPalette.SLATE, MimiPalette.WHITE, 1, 0)
	var pressed := MimiThemeFactory.flat_box(MimiPalette.ACCENT, MimiPalette.WHITE, 1, 0)
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", pressed)
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	button.add_theme_color_override("font_color", MimiPalette.WHITE)
	button.add_theme_color_override("font_hover_color", MimiPalette.WHITE)
	button.add_theme_color_override("font_pressed_color", MimiPalette.INK)


func refresh_texts() -> void:
	add_button.text = Locale.t("home.add_games")
	empty_add_button.text = Locale.t("home.add_games")
	# Fixed-width pixel font: size the footer button from its label so longer
	# Spanish copy ("AGREGAR JUEGOS") is never clipped.
	var font := add_button.get_theme_font("font")
	var label_width := float(add_button.text.length() * MimiThemeFactory.FONT_SIZE)
	if font != null:
		label_width = maxf(label_width, font.get_string_size(add_button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, MimiThemeFactory.FONT_SIZE).x)
	var button_width := maxf(92.0, ceilf(label_width) + 12.0)
	add_button.position = Vector2(CANVAS_WIDTH - 16.0 - button_width, 221.0)
	add_button.size = Vector2(button_width, 18.0)
	_refresh_hints(_last_actions)


var _last_actions: Array = []


func _refresh_hints(actions: Array) -> void:
	_last_actions = actions.duplicate(true)
	if actions.is_empty():
		actions = HINT_ACTIONS.duplicate(true)
	hints.set_actions(actions)
	hints.set_show_on_touch(true)


func set_empty(empty: bool) -> void:
	empty_add_button.visible = empty
	add_button.visible = not empty


func update_hints(is_empty_library: bool, tab: int) -> void:
	var actions: Array = []
	if is_empty_library:
		actions = [
			{ "text": "home.add_games", "action": "mimi_menu", "keyboard": "TAB" },
		]
	elif tab == 0:
		actions = HINT_ACTIONS.duplicate(true)
	else:
		actions = [
			{ "text": "action.play", "action": "mimi_accept", "keyboard": "ENTER" },
			{ "text": "action.back", "action": "mimi_back", "keyboard": "ESC", "touch": false },
			{ "text": "action.settings", "action": "mimi_y", "keyboard": "V" },
			{ "text": "action.tabs", "action": "mimi_l", "keyboard": "Q / E", "touch": false },
		]
	message_label.position.x = 16
	message_label.size.x = 200.0
	_refresh_hints(actions)
