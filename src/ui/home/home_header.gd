extends Control

## Scene-backed Home top bar and tab strip: brand, library status, clock,
## SETTINGS button and the SYSTEMS / RECENT / FAVORITES tabs. Owns only
## presentation and emits semantic signals to Home.

signal tab_pressed(index: int)
signal settings_pressed

const SfxFeedback = preload("res://src/ui/components/sfx_feedback.gd")
const CANVAS_WIDTH := 480.0
const TAB_SYSTEMS := 0
const TAB_RECENT := 1
const TAB_FAVORITES := 2
const TAB_COUNT := 3
const TAB_GAP := 2.0
const TAB_PAD := 4.0
const CONTROL_HEIGHT := 18.0

@onready var brand_label: Label = $Brand
@onready var status_label: Label = $Status
@onready var clock_label: Label = $Clock
@onready var settings_button: Button = $SettingsButton
@onready var tab_buttons: Array[Button] = [$TabSystems, $TabRecent, $TabFavorites]

var tab_style_selected: StyleBoxFlat
var tab_style_normal: StyleBoxFlat
var tab_style_hover: StyleBoxFlat
var tab_style_pressed: StyleBoxFlat
var tab_style_empty: StyleBoxEmpty
var _active_tab := TAB_SYSTEMS


func _ready() -> void:
	MimiThemeFactory.style_title(brand_label, 10)
	status_label.visible = false
	tab_style_selected = MimiThemeFactory.flat_box(MimiPalette.DEEP, MimiPalette.ACCENT, 1, 0)
	tab_style_normal = MimiThemeFactory.flat_box(MimiPalette.INK, MimiPalette.SLATE, 1, 0)
	tab_style_hover = MimiThemeFactory.flat_box(MimiPalette.DEEP, MimiPalette.MIST, 1, 0)
	tab_style_pressed = MimiThemeFactory.flat_box(MimiPalette.SLATE, MimiPalette.ACCENT, 1, 0)
	tab_style_empty = StyleBoxEmpty.new()
	for index in tab_buttons.size():
		var tab := tab_buttons[index]
		tab.pressed.connect(func() -> void: tab_pressed.emit(index))
		SfxFeedback.attach(tab, "move")
	settings_button.pressed.connect(func() -> void: settings_pressed.emit())
	SfxFeedback.attach(settings_button, "accept")
	refresh_texts(_active_tab, 0.0)


func text_width(text: String, font_size: int = MimiThemeFactory.FONT_SIZE) -> float:
	var font := get_theme_font("font")
	if font == null:
		return text.length() * float(font_size) * 0.6
	return ceilf(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)


func refresh_texts(active_tab: int = TAB_SYSTEMS, search_width: float = 0.0) -> void:
	_active_tab = active_tab
	var settings_text := Locale.t("action.settings")
	settings_button.text = settings_text
	var button_width := maxf(48.0, text_width(settings_text) + 8.0)
	settings_button.custom_minimum_size = Vector2(button_width, CONTROL_HEIGHT)
	settings_button.size = Vector2(button_width, CONTROL_HEIGHT)
	settings_button.position = Vector2(CANVAS_WIDTH - 8 - button_width, 2)
	clock_label.position = Vector2(CANVAS_WIDTH - 8 - button_width - 49, 4)
	refresh_tabs()
	status_label.position.x = 52 + search_width + 4
	status_label.position.y = 4
	var tabs_start := CANVAS_WIDTH
	if not tab_buttons.is_empty():
		tabs_start = tab_buttons[0].position.x
	status_label.size = Vector2(maxf(40.0, tabs_start - 4.0 - status_label.position.x), 15)
	status_label.clip_text = true


func set_active_tab(index: int) -> void:
	_active_tab = index
	refresh_tabs()


func refresh_tabs() -> void:
	if tab_buttons.size() != TAB_COUNT:
		return
	var labels: Array[String] = [
		Locale.t("home.tab_systems"),
		Locale.t("home.tab_recent"),
		Locale.t("home.tab_favorites"),
	]
	var widths: Array[float] = []
	var total := 0.0
	for index in TAB_COUNT:
		var width: float = maxf(40.0, text_width(labels[index], MimiThemeFactory.SMALL_FONT_SIZE) + TAB_PAD)
		widths.append(width)
		total += width
	total += TAB_GAP * float(TAB_COUNT - 1)
	var x := floorf((CANVAS_WIDTH - total) / 2.0)
	for index in TAB_COUNT:
		var button: Button = tab_buttons[index]
		var active := index == _active_tab
		button.text = labels[index]
		button.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
		button.position = Vector2(x, 3)
		button.size = Vector2(widths[index], CONTROL_HEIGHT)
		button.add_theme_stylebox_override("normal", tab_style_selected if active else tab_style_normal)
		button.add_theme_stylebox_override("hover", tab_style_hover)
		button.add_theme_stylebox_override("pressed", tab_style_pressed)
		button.add_theme_stylebox_override("focus", tab_style_empty)
		button.add_theme_stylebox_override("disabled", tab_style_normal)
		button.add_theme_color_override("font_color", MimiPalette.WHITE if active else MimiPalette.MIST)
		button.add_theme_color_override("font_hover_color", MimiPalette.WHITE)
		button.add_theme_color_override("font_pressed_color", MimiPalette.WHITE)
		button.add_theme_color_override("font_focus_color", MimiPalette.WHITE)
		x += widths[index] + TAB_GAP
