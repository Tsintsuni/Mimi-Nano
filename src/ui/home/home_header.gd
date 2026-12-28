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
	var portrait := Ui.is_portrait()
	var compact := Ui.is_short()
	var two_rows := portrait or wide < 700.0
	var brand_font := MimiThemeFactory.BRAND_FONT_SIZE if not compact else 16
	var btn_font := MimiThemeFactory.FONT_SIZE if not compact else MimiThemeFactory.SMALL_FONT_SIZE
	var tab_font := MimiThemeFactory.SMALL_FONT_SIZE if not compact else 10
	var settings_text := Locale.t("action.settings")
	var search_text := Locale.t("action.search")
	var settings_w := _button_width(settings_text, btn_font)
	var search_w := _button_width(search_text, btn_font)
	var clock_text := clock_label.text if clock_label != null else "00:00"
	var clock_w := maxf(48.0, TextFit.measure(clock_text, tab_font))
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
		"button_h": 36.0 if compact and not portrait else (44.0 if two_rows else 48.0),
		"brand": Rect2(), "search": Rect2(), "status": Rect2(), "clock": Rect2(), "settings": Rect2(), "tabs": [],
	}
	if two_rows:
		# Row 1: brand | search | clock | settings. Row 2: three equal tabs.
		var row1_h := 48.0 if not compact else 40.0
		var row2_h := 44.0 if not compact else 38.0
		var pad := 2.0
		var brand_rect := Rect2(rect.position.x + pad, rect.position.y, brand_w, row1_h)
		out["brand"] = brand_rect
		var btn_h := minf(row1_h - 2.0, 44.0) if not compact else row1_h - 2.0
		var btn_y := rect.position.y + (row1_h - btn_h) * 0.5
		var settings_rect := Rect2(rect.end.x - pad - settings_w, btn_y, settings_w, btn_h)
		out["settings"] = settings_rect
		var clock_rect := Rect2(settings_rect.position.x - 6.0 - clock_w, rect.position.y, clock_w, row1_h)
		out["clock"] = clock_rect
		var search_w2 := _button_width(search_text, btn_font)
		var search_x: float = brand_rect.end.x + 8.0
		out["search"] = Rect2(search_x, btn_y, search_w2, btn_h)
		out["status"] = Rect2()
		var tabs_y := rect.position.y + row1_h + 6.0
		var tabs_w := rect.size.x - 4.0
		var each := floorf((tabs_w - tab_gap * float(TAB_COUNT - 1)) / float(TAB_COUNT))
		var x := rect.position.x + 2.0
		var tabs: Array = []
		for i in TAB_COUNT:
			tabs.append(Rect2(x, tabs_y, each, row2_h))
			x += each + tab_gap
		out["tabs"] = tabs
	else:
		var row_h := rect.size.y
		var btn_h := minf(row_h - 2.0, 48.0)
		var y := rect.position.y + (row_h - btn_h) * 0.5
		var brand_rect2 := Rect2(rect.position.x, rect.position.y, brand_w, row_h)
		out["brand"] = brand_rect2
		var search_rect_l := Rect2(brand_rect2.end.x + 8.0, y, search_w, btn_h)
		out["search"] = search_rect_l
		var settings_rect_l := Rect2(rect.end.x - settings_w, y, settings_w, btn_h)
		out["settings"] = settings_rect_l
		var clock_rect_l := Rect2(settings_rect_l.position.x - 8.0 - clock_w, rect.position.y, clock_w, row_h)
		out["clock"] = clock_rect_l
		var tabs_total2 := 0.0
		var tab_widths2: Array[float] = []
		for label: String in tab_labels:
			var w := maxf(40.0, TextFit.measure(label, tab_font) + 14.0)
			tab_widths2.append(w)
			tabs_total2 += w
		tabs_total2 += tab_gap * float(TAB_COUNT - 1)
		var tabs_x: float = clock_rect_l.position.x - 8.0 - tabs_total2
		var x2 := tabs_x
		var tabs2: Array = []
		for i in TAB_COUNT:
			var tab_h := minf(btn_h, row_h - 4.0)
			tabs2.append(Rect2(x2, rect.position.y + (row_h - tab_h) * 0.5, tab_widths2[i], tab_h))
			x2 += tab_widths2[i] + tab_gap
		out["tabs"] = tabs2
		var status_x: float = search_rect_l.end.x + 8.0
		var status_w := maxf(0.0, tabs_x - 8.0 - status_x)
		out["status"] = Rect2(status_x, rect.position.y, status_w, row_h)
		out["status_visible"] = status_w >= 36.0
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
