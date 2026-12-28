extends Control

## Static Picotron backdrop shared by menus: a tiled 1px dither pattern,
## a 1px frame, orange corner brackets and a title rule sized to the current
## responsive canvas (UI logical units). No per-frame work and no hardcoded
## colors outside MimiPalette.

static var _dither_texture: ImageTexture

var show_title_rule := true

var _tile: TextureRect
var _frame: Array[ColorRect] = []
var _brackets: Array[ColorRect] = []
var _rule_accent: ColorRect
var _rule_line: ColorRect


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()


func _build() -> void:
	_tile = TextureRect.new()
	_tile.texture = _get_dither_texture()
	_tile.stretch_mode = TextureRect.STRETCH_TILE
	_tile.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	_tile.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_tile.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_tile.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_tile)

	for i in 4:
		_frame.append(_make_rect(MimiPalette.SLATE))
	for i in 8:
		_brackets.append(_make_rect(MimiPalette.ACCENT))
	_rule_accent = _make_rect(MimiPalette.ACCENT)
	_rule_line = _make_rect(MimiPalette.SLATE)
	_layout()


func _make_rect(color: Color) -> ColorRect:
	var rect := ColorRect.new()
	rect.color = color
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(rect)
	return rect


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_layout()


func _layout() -> void:
	if _frame.size() != 4:
		return
	var w := maxf(size.x, 24.0)
	var h := maxf(size.y, 24.0)
	_frame[0].position = Vector2(0, 0)
	_frame[0].size = Vector2(w, 1)
	_frame[1].position = Vector2(0, h - 1)
	_frame[1].size = Vector2(w, 1)
	_frame[2].position = Vector2(0, 1)
	_frame[2].size = Vector2(1, h - 2)
	_frame[3].position = Vector2(w - 1, 1)
	_frame[3].size = Vector2(1, h - 2)
	var corners := [Vector2(2, 2), Vector2(w - 12, 2), Vector2(2, h - 12), Vector2(w - 12, h - 12)]
	for index in 4:
		var c: Vector2 = corners[index]
		var h_rect := _brackets[index * 2]
		var v_rect := _brackets[index * 2 + 1]
		h_rect.position = c
		h_rect.size = Vector2(10, 2)
		v_rect.position = c
		v_rect.size = Vector2(2, 10)
	var show_rule := show_title_rule and w > 140.0 and h > 70.0
	_rule_accent.visible = show_rule
	_rule_line.visible = show_rule
	if show_rule:
		_rule_accent.position = Vector2(16, 46)
		_rule_accent.size = Vector2(24, 2)
		_rule_line.position = Vector2(40, 47)
		_rule_line.size = Vector2(maxf(1.0, w - 56), 1)


static func _get_dither_texture() -> ImageTexture:
	if _dither_texture != null:
		return _dither_texture
	var image := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var dark := MimiPalette.DEEP
	dark.a = 1.0
	var light := MimiPalette.SLATE
	light.a = 0.55
	for point: Vector2i in [Vector2i(8, 8), Vector2i(24, 24)]:
		image.set_pixel(point.x, point.y, dark)
		image.set_pixel(point.x + 1, point.y, dark)
		image.set_pixel(point.x, point.y + 1, light)
	image.set_pixel(0, 16, dark)
	image.set_pixel(16, 0, dark)
	_dither_texture = ImageTexture.create_from_image(image)
	return _dither_texture
