extends Button

## Tappable, selectable card used by the home carousels, save-state gallery
## and rewind timeline. Changing the selected card plays a brief rainbow sweep
## (0.8 s) on its border and corner brackets, then settles on the static accent
## color; a drop shadow and an optional system color tag round it out. With UI
## EFFECTS off the selection stays orange immediately. The sweep only runs
## while active and requests UI repaints through Ui.request_redraw(), so an
## idle selected card costs no redraws.
## Navigation uses the screens' own action handling, so cards default to
## FOCUS_NONE; focusable screens may opt in.

const RAINBOW_CYCLE_SECONDS := 8.0
const SWEEP_SECONDS := 0.8

var selected := false:
	set(value):
		var changed := selected != value
		selected = value
		if changed and selected:
			_rainbow_phase = 0.0
			_sweep_elapsed = 0.0
			_sweeping = true
		elif not selected:
			_sweeping = false
		_refresh_state()

var _caption: Label
var _art: TextureRect
var _art_texture: Texture2D
var _window_surface_art := false
var _shadow: ColorRect
var _corners: Array[ColorRect] = []
var _tag: ColorRect
var _tag_color := Color(0, 0, 0, 0)
var _normal_style: StyleBoxFlat
var _hover_style: StyleBoxFlat
var _pressed_style: StyleBoxFlat
var _rainbow_phase := 0.0
var _effects_enabled := true
var _sweeping := false
var _sweep_elapsed := 0.0


func _init() -> void:
	focus_mode = Control.FOCUS_NONE
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	_normal_style = MimiThemeFactory.flat_box(MimiPalette.INK, MimiPalette.SLATE, 1, 0)
	_hover_style = MimiThemeFactory.flat_box(MimiPalette.INK, MimiPalette.MIST, 1, 0)
	_pressed_style = MimiThemeFactory.flat_box(MimiPalette.STEEL, MimiPalette.ACCENT, 1, 0)
	add_theme_stylebox_override("normal", _normal_style)
	add_theme_stylebox_override("hover", _hover_style)
	add_theme_stylebox_override("pressed", _pressed_style)
	add_theme_stylebox_override("disabled", _normal_style)
	add_theme_stylebox_override("focus", StyleBoxEmpty.new())

	_shadow = ColorRect.new()
	_shadow.color = MimiPalette.DEEP
	_shadow.show_behind_parent = true
	_shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shadow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_shadow.offset_left = 2
	_shadow.offset_top = 2
	add_child(_shadow)

	_art = TextureRect.new()
	_art.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_art.offset_left = 2
	_art.offset_top = 2
	_art.offset_right = -2
	_art.offset_bottom = -2
	_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_art.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_art.visible = false
	add_child(_art)

	_caption = Label.new()
	_caption.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_caption.offset_left = 2
	_caption.offset_top = 2
	_caption.offset_right = -2
	_caption.offset_bottom = -2
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_caption.clip_text = true
	_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_caption)

	for corner: Vector2 in [Vector2(3, 3), Vector2(1, 1), Vector2(0, 0), Vector2(0, 0)]:
		var dot := ColorRect.new()
		dot.size = Vector2(2, 2)
		dot.color = MimiPalette.STEEL
		dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(dot)
		_corners.append(dot)

	_tag = ColorRect.new()
	_tag.size = Vector2(8, 2)
	_tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tag.visible = false
	add_child(_tag)

	_refresh_state()


func _ready() -> void:
	_effects_enabled = Config.get_ui_effects()
	Config.changed.connect(_on_config_changed)
	_layout_ornaments()
	_refresh_state()


func _process(delta: float) -> void:
	advance_animation(delta)


## Advances the selection-border sweep by `delta` seconds. Once the short
## sweep ends the border settles on the static accent color and processing
## stops (no idle redraws).
func advance_animation(delta: float) -> void:
	if not selected or not _effects_enabled or not _sweeping:
		set_process(false)
		return
	_sweep_elapsed += delta
	_rainbow_phase = clampf(_sweep_elapsed / SWEEP_SECONDS, 0.0, 1.0)
	if _sweep_elapsed >= SWEEP_SECONDS:
		_sweeping = false
		_refresh_state()
		set_process(false)
		Ui.request_redraw()
		return
	_apply_animation_color()
	Ui.request_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_layout_ornaments()


func _layout_ornaments() -> void:
	if _corners.size() != 4:
		return
	_corners[0].position = Vector2(3, 3)
	_corners[1].position = Vector2(maxf(3.0, size.x - 5.0), 3)
	_corners[2].position = Vector2(3, maxf(3.0, size.y - 5.0))
	_corners[3].position = Vector2(maxf(3.0, size.x - 5.0), maxf(3.0, size.y - 5.0))
	_tag.position = Vector2(5, 5)


func set_caption(value: String) -> void:
	_caption.text = value


func get_caption() -> String:
	return _caption.text


func get_caption_label() -> Label:
	return _caption


## Shows a cover image inside the card (behind the caption, corners and tag)
## and hides the text caption while art is present. Pass null to fall back to
## the caption-only card.
## If window_surface is true the caller draws the art at window resolution
## beneath the transparent 480x270 canvas (App art surface): the in-canvas art
## layer stays hidden and the card's own background goes transparent so the
## surface shows through, while the border, corners, tag and badge stay above.
func set_art_texture(texture: Texture2D, window_surface: bool = false) -> void:
	_art_texture = texture
	_window_surface_art = texture != null and window_surface
	_art.texture = null if _window_surface_art else texture
	_art.visible = texture != null and not _window_surface_art
	_caption.visible = texture == null
	_refresh_state()


func get_art_texture() -> Texture2D:
	return _art_texture


func has_art() -> bool:
	return _art_texture != null


func uses_window_art() -> bool:
	return _window_surface_art


func get_art_rect_node() -> TextureRect:
	return _art


func set_tag_color(color: Color) -> void:
	_tag_color = color
	_tag.color = color
	_tag.visible = color.a > 0.0


## Adds custom content (thumbnail, meta label) above the default caption.
## The caller can clear the caption when laying out its own children.
func add_custom_content(node: Control) -> void:
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(node)


func _on_config_changed(key: String) -> void:
	if key != "ui_effects":
		return
	_effects_enabled = Config.get_ui_effects()
	_refresh_state()


func _selection_color() -> Color:
	if not _effects_enabled or not _sweeping:
		return MimiPalette.ACCENT
	return MimiPalette.rainbow(_rainbow_phase)


func _refresh_state() -> void:
	if _normal_style == null:
		return
	var active := selected
	var selection_color := _selection_color() if active else MimiPalette.SLATE
	var background := MimiPalette.DEEP if active else MimiPalette.INK
	var border_width := 2 if active else 1
	if _window_surface_art:
		# Window-resolution art sits beneath the transparent canvas; keep only
		# the border/ornaments here so the surface shows through the card.
		var clear := Color(background.r, background.g, background.b, 0.0)
		var pressed_clear := Color(MimiPalette.STEEL.r, MimiPalette.STEEL.g, MimiPalette.STEEL.b, 0.0)
		_apply_style(_normal_style, clear, selection_color, border_width)
		_apply_style(_hover_style, clear, selection_color if active else MimiPalette.MIST, border_width)
		_apply_style(_pressed_style, pressed_clear, MimiPalette.ACCENT, border_width)
	else:
		_apply_style(_normal_style, background, selection_color, border_width)
		_apply_style(_hover_style, background, selection_color if active else MimiPalette.MIST, border_width)
		_apply_style(_pressed_style, MimiPalette.STEEL, MimiPalette.ACCENT, border_width)
	if _caption != null:
		_caption.add_theme_color_override("font_color", MimiPalette.WHITE if active else MimiPalette.MIST)
	if _shadow != null:
		_shadow.color = MimiPalette.SLATE if active else MimiPalette.DEEP
		_shadow.visible = active and not _window_surface_art
	if _corners.size() == 4:
		var corner_color := selection_color if active else MimiPalette.STEEL
		for dot: ColorRect in _corners:
			dot.color = corner_color
	_layout_ornaments()
	if is_inside_tree():
		set_process(active and _sweeping and _effects_enabled and DisplayServer.get_name() != "headless")


## Per-frame animation path: mutate the existing stylebox resources and corner
## colors instead of allocating new ones.
func _apply_animation_color() -> void:
	var color := _selection_color()
	_normal_style.border_color = color
	_hover_style.border_color = color
	for dot: ColorRect in _corners:
		dot.color = color


func _apply_style(style: StyleBoxFlat, background: Color, border: Color, border_width: int) -> void:
	style.bg_color = background
	style.border_color = border
	style.set_border_width_all(border_width)


## Public read-only snapshot used by automated UI tests instead of reaching
## into private fields directly.
func get_ui_state() -> Dictionary:
	return {
		"caption": _caption,
		"art": _art,
		"art_texture": _art_texture,
		"window_surface_art": _window_surface_art,
		"shadow": _shadow,
		"corners": _corners,
		"tag": _tag,
		"tag_color": _tag_color,
		"normal_style": _normal_style,
		"hover_style": _hover_style,
		"pressed_style": _pressed_style,
		"rainbow_phase": _rainbow_phase,
		"effects_enabled": _effects_enabled,
	}
