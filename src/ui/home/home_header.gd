extends Control

## Scene-backed Home top bar and tab strip: brand, library status, clock,
## SETTINGS button and the SYSTEMS / RECENT / FAVORITES tabs. Owns only
## presentation and emits semantic signals to Home. Geometry is applied by
## HomeLayout for the current responsive size/orientation.

signal tab_pressed(index: int)
signal settings_pressed

const SfxFeedback = preload("res://src/ui/components/sfx_feedback.gd")
const TextFit = preload("res://src/ui/models/text_fit.gd")
const TAB_SYSTEMS := 0
const TAB_RECENT := 1
const TAB_FAVORITES := 2
const TAB_COUNT := 3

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
var _tab_font_size := MimiThemeFactory.SMALL_FONT_SIZE
var _btn_font_size := MimiThemeFactory.FONT_SIZE


func _ready() -> void:
	brand_label.add_theme_font_override("font", MimiThemeFactory.ui_font())
	brand_label.add_theme_font_size_override("font_size", MimiThemeFactory.BRAND_FONT_SIZE)
	brand_label.add_theme_color_override("font_color", MimiPalette.ACCENT)
	brand_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	brand_label.clip_text = true
	status_label.visible = false
	status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	status_label.clip_text = true
	status_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	clock_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	clock_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	clock_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	clock_label.clip_text = true
	settings_button.clip_text = true
	tab_style_selected = MimiThemeFactory.button_box(MimiPalette.DEEP, MimiPalette.ACCENT, 1, 6, 4)
	tab_style_normal = MimiThemeFactory.button_box(MimiPalette.INK, MimiPalette.SLATE, 1, 6, 4)
	tab_style_hover = MimiThemeFactory.button_box(MimiPalette.DEEP, MimiPalette.MIST, 1, 6, 4)
	tab_style_pressed = MimiThemeFactory.button_box(MimiPalette.SLATE, MimiPalette.ACCENT, 1, 6, 4)
	tab_style_empty = StyleBoxEmpty.new()
	for index in tab_buttons.size():
		var tab := tab_buttons[index]
		tab.focus_mode = Control.FOCUS_NONE
		tab.pressed.connect(func() -> void: tab_pressed.emit(index))
		SfxFeedback.attach(tab, "move")
	settings_button.pressed.connect(func() -> void: settings_pressed.emit())
	SfxFeedback.attach(settings_button, "accept")
	refresh_texts(_active_tab)


func _button_width(text: String, font_size: int) -> float:
	return TextFit.measure(text, font_size) + 20.0


## Computes header element rects for `rect` (the header band, already inside
## the safe area). Returns { brand, search, status, clock, settings, tabs[],
## brand_font, btn_font, tab_font, button_h, two_rows }.
func compute_layout(rect: Rect2) -> Dictionary:
	var wide := rect.size.x
	var compact := Ui.is_short()
	# Header is always a single row now; tabs live in the bottom navigation bar
	# owned by HomeLayout geometry.
	var two_rows := false
	var narrow := wide < 420.0
	var very_narrow := wide < 375.0
	var brand_font := 16 if (narrow or compact) else MimiThemeFactory.BRAND_FONT_SIZE
	# Press Start 2P is fixed-width and the button stylebox adds 10 px of
	# horizontal content margin per side, so widths include 20-22 px padding.
	var btn_font := 10 if very_narrow else (11 if narrow else (MimiThemeFactory.FONT_SIZE if not compact else MimiThemeFactory.SMALL_FONT_SIZE))
	var tab_font := 10 if narrow else 11
	var pad_x := 20.0 if very_narrow else 22.0
	var gap := 4.0 if very_narrow else (5.0 if narrow else 8.0)
	var settings_text := Locale.t("action.settings")
	var search_text := Locale.t("action.search")
	var settings_w := TextFit.measure(settings_text, btn_font) + pad_x
	var search_w := TextFit.measure(search_text, btn_font) + pad_x
	var clock_text := clock_label.text if clock_label != null else "00:00"
	var clock_w := maxf(42.0, TextFit.measure(clock_text, tab_font))
	var show_clock := wide >= 620.0
	var brand_text := brand_label.text if brand_label != null else "Mimi"
	var brand_w := TextFit.measure(brand_text, brand_font)
	var tab_labels: Array[String] = [
		Locale.t("home.tab_systems"),
		Locale.t("home.tab_recent"),
		Locale.t("home.tab_favorites"),
	]
	var tab_gap := 6.0
	var tab_widths: Array[float] = []
	var tabs_total := 0.0
	for label: String in tab_labels:
		var want := TextFit.measure(label, tab_font) + 14.0
		tab_widths.append(want)
		tabs_total += want
	tabs_total += tab_gap * float(TAB_COUNT - 1)

	var out := {
		"two_rows": two_rows,
		"brand_font": brand_font,
		"btn_font": btn_font,
		"tab_font": tab_font,
		"button_h": 48.0,
		"brand": Rect2(), "search": Rect2(), "status": Rect2(), "clock": Rect2(), "settings": Rect2(), "tabs": [],
	}
	# Single row: brand | search | add (HomeLayout) | clock | settings.
	var row_h := rect.size.y
	var btn_h := minf(row_h - 4.0, 48.0)
	var y := rect.position.y + (row_h - btn_h) * 0.5
	var brand_rect2 := Rect2(rect.position.x, rect.position.y, brand_w, row_h)
	out["brand"] = brand_rect2
	var search_rect_l := Rect2(brand_rect2.end.x + gap, y, search_w, btn_h)
	out["search"] = search_rect_l
	var settings_rect_l := Rect2(rect.end.x - settings_w, y, settings_w, btn_h)
	out["settings"] = settings_rect_l
	if show_clock:
		var clock_rect_l := Rect2(settings_rect_l.position.x - 8.0 - clock_w, rect.position.y, clock_w, row_h)
		out["clock"] = clock_rect_l
		out["clock_visible"] = true
	else:
		out["clock"] = Rect2()
		out["clock_visible"] = false
	out["tabs"] = [] # placed by HomeLayout in the bottom navigation bar
	out["status"] = Rect2()
	out["status_visible"] = false
	return out


func apply_layout(header_geom: Dictionary) -> void:
	if header_geom.is_empty():
		return
	var brand_font := int(header_geom.get("brand_font", MimiThemeFactory.BRAND_FONT_SIZE))
	brand_label.add_theme_font_size_override("font_size", brand_font)
	_apply_rect(brand_label, header_geom.get("brand", Rect2()))
	status_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	var status_rect: Rect2 = header_geom.get("status", Rect2())
	_apply_rect(status_label, status_rect)
	status_label.visible = bool(header_geom.get("status_visible", false)) and not status_label.text.is_empty() and status_rect.size.x >= 36.0
	_apply_rect(clock_label, header_geom.get("clock", Rect2()))
	clock_label.visible = bool(header_geom.get("clock_visible", false)) and (header_geom.get("clock", Rect2()) as Rect2).size.x > 0.0
	var btn_font := int(header_geom.get("btn_font", MimiThemeFactory.FONT_SIZE))
	settings_button.add_theme_font_size_override("font_size", btn_font)
	_apply_rect(settings_button, header_geom.get("settings", Rect2()))
	_tab_font_size = int(header_geom.get("tab_font", MimiThemeFactory.SMALL_FONT_SIZE))
	_btn_font_size = btn_font
	var tabs: Array = header_geom.get("tabs", [])
	for index in tab_buttons.size():
		var button := tab_buttons[index]
		button.add_theme_font_size_override("font_size", _tab_font_size)
		if index < tabs.size():
			_apply_rect(button, tabs[index])
	refresh_tabs()


func _apply_rect(control: Control, rect: Rect2) -> void:
	control.position = rect.position
	control.size = rect.size


func refresh_texts(active_tab: int = TAB_SYSTEMS) -> void:
	_active_tab = active_tab
	settings_button.text = Locale.t("action.settings")
	refresh_tabs()


func set_status(text: String) -> void:
	if status_label == null:
		return
	status_label.text = text
	status_label.visible = not text.is_empty() and status_label.size.x >= 36.0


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
	for index in TAB_COUNT:
		var button: Button = tab_buttons[index]
		var active := index == _active_tab
		button.text = labels[index]
		button.add_theme_font_size_override("font_size", _tab_font_size)
		button.add_theme_stylebox_override("normal", tab_style_selected if active else tab_style_normal)
		button.add_theme_stylebox_override("hover", tab_style_hover)
		button.add_theme_stylebox_override("pressed", tab_style_pressed)
		button.add_theme_stylebox_override("focus", tab_style_empty)
		button.add_theme_stylebox_override("disabled", tab_style_normal)
		button.add_theme_color_override("font_color", MimiPalette.WHITE if active else MimiPalette.MIST)
		button.add_theme_color_override("font_hover_color", MimiPalette.WHITE)
		button.add_theme_color_override("font_pressed_color", MimiPalette.WHITE)
		button.add_theme_color_override("font_focus_color", MimiPalette.WHITE)
