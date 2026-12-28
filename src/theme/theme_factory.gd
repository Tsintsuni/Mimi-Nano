class_name MimiThemeFactory
extends RefCounted

## Builds the single UI theme: 16-color Picotron-inspired palette plus the
## bundled Press Start 2P pixel font for every frontend text role.

const FONT_PATH := "res://assets/fonts/PressStart2P-Regular.ttf"
# Responsive sizes in UI logical units (CSS px on the web). Press Start 2P is
# fixed-width (1em per glyph), so 12px body text stays readable on a phone and
# still fits the longest localized labels inside a 411px-wide portrait screen.
const FONT_SIZE := 12
const SMALL_FONT_SIZE := 11
const TITLE_FONT_SIZE := 16
const BODY_FONT_SIZE := 12
const BRAND_FONT_SIZE := 18
const CARD_FONT_SIZE := 12
const BUTTON_HEIGHT := 48.0
const ROW_HEIGHT := 48.0

static var _font: FontFile


static func ui_font() -> Font:
	if _font == null:
		_font = load(FONT_PATH) as FontFile
		if _font != null:
			_font.antialiasing = TextServer.FONT_ANTIALIASING_NONE
			_font.hinting = TextServer.HINTING_NONE
			_font.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
			_font.generate_mipmaps = false
	return _font


static func body_font() -> Font:
	return ui_font()


## Applies the shared prose font/size to help, status and prose controls.
static func style_body(control: Control, font_size: int = BODY_FONT_SIZE) -> void:
	var font := ui_font()
	if font == null or control == null:
		return
	if control is RichTextLabel:
		control.add_theme_font_override("normal_font", font)
		control.add_theme_font_override("bold_font", font)
		control.add_theme_font_size_override("normal_font_size", font_size)
		control.add_theme_font_size_override("bold_font_size", font_size)
	else:
		control.add_theme_font_override("font", font)
		control.add_theme_font_size_override("font_size", font_size)


static func style_title(control: Control, font_size: int = TITLE_FONT_SIZE) -> void:
	style_body(control, font_size)


static func build() -> Theme:
	var theme := Theme.new()
	var font := ui_font()
	if font != null:
		theme.default_font = font
	theme.default_font_size = FONT_SIZE

	theme.set_color("font_color", "Label", MimiPalette.PAPER)

	var panel := _flat(MimiPalette.DEEP, MimiPalette.SLATE, 1)
	theme.set_stylebox("panel", "PanelContainer", panel)
	theme.set_stylebox("panel", "Panel", panel)

	var normal := button_box(MimiPalette.SLATE, MimiPalette.STEEL, 1)
	var hover := button_box(MimiPalette.STEEL, MimiPalette.MIST, 1)
	var pressed := button_box(MimiPalette.ACCENT, MimiPalette.WHITE, 1)
	var focus := button_box(MimiPalette.DEEP, MimiPalette.ACCENT, 2)
	theme.set_stylebox("normal", "Button", normal)
	theme.set_stylebox("hover", "Button", hover)
	theme.set_stylebox("pressed", "Button", pressed)
	theme.set_stylebox("focus", "Button", focus)
	theme.set_stylebox("disabled", "Button", button_box(MimiPalette.INK, MimiPalette.SLATE, 1))
	theme.set_color("font_color", "Button", MimiPalette.PAPER)
	theme.set_color("font_hover_color", "Button", MimiPalette.WHITE)
	theme.set_color("font_pressed_color", "Button", MimiPalette.INK)
	theme.set_color("font_focus_color", "Button", MimiPalette.WHITE)
	theme.set_color("font_disabled_color", "Button", MimiPalette.STEEL)
	theme.set_font_size("font_size", "Button", FONT_SIZE)

	theme.set_stylebox("background", "ProgressBar", flat_box(MimiPalette.INK, MimiPalette.SLATE, 1))
	theme.set_stylebox("fill", "ProgressBar", flat_box(MimiPalette.ACCENT, MimiPalette.ACCENT, 0))

	# Path fields are buttons (the virtual keyboard edits them), but keep a
	# LineEdit style for any future text input that stays in-panel.
	for state: String in ["normal", "focus", "read_only"]:
		var field_style := flat_box(MimiPalette.INK, MimiPalette.STEEL, 1)
		if state == "focus":
			field_style = flat_box(MimiPalette.INK, MimiPalette.ACCENT, 2)
		theme.set_stylebox(state, "LineEdit", field_style)
	theme.set_color("font_color", "LineEdit", MimiPalette.PAPER)
	theme.set_color("font_placeholder_color", "LineEdit", MimiPalette.STEEL)
	theme.set_color("caret_color", "LineEdit", MimiPalette.ACCENT)
	theme.set_color("selection_color", "LineEdit", MimiPalette.STEEL)

	var scroll_panel := StyleBoxEmpty.new()
	theme.set_stylebox("panel", "ScrollContainer", scroll_panel)
	theme.set_stylebox("focus", "ScrollContainer", scroll_panel)
	theme.set_stylebox("scroll", "VScrollBar", flat_box(MimiPalette.INK, MimiPalette.SLATE, 1, 0))
	theme.set_stylebox("grabber", "VScrollBar", flat_box(MimiPalette.STEEL, MimiPalette.STEEL, 0, 0))
	theme.set_stylebox("grabber_highlight", "VScrollBar", flat_box(MimiPalette.MIST, MimiPalette.MIST, 0, 0))
	theme.set_stylebox("grabber_pressed", "VScrollBar", flat_box(MimiPalette.ACCENT, MimiPalette.ACCENT, 0, 0))
	return theme


static func flat_box(background: Color, border: Color, border_width: int, content_margin: int = 4) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = background
	style.border_color = border
	style.set_border_width_all(border_width)
	style.set_content_margin_all(content_margin)
	return style


## Button stylebox with comfortable horizontal/vertical label padding so
## touch-sized buttons never press the label against the border.
static func button_box(background: Color, border: Color, border_width: int, pad_x: float = 10.0, pad_y: float = 6.0) -> StyleBoxFlat:
	var style := flat_box(background, border, border_width, 0)
	style.content_margin_left = pad_x
	style.content_margin_right = pad_x
	style.content_margin_top = pad_y
	style.content_margin_bottom = pad_y
	return style


static func _flat(background: Color, border: Color, border_width: int) -> StyleBoxFlat:
	return flat_box(background, border, border_width)
