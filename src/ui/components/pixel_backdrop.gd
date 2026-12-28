extends Control

## Static Picotron backdrop shared by menus: a tiled 1px dither pattern,
## a 1px frame, orange corner brackets and a title rule. No per-frame work
## and no hardcoded colors outside MimiPalette.

static var _dither_texture: ImageTexture

var show_title_rule := true


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()


func _build() -> void:
	var tile := TextureRect.new()
	tile.texture = _get_dither_texture()
	tile.stretch_mode = TextureRect.STRETCH_TILE
	tile.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	tile.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	tile.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tile.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tile)

	# 1px outer frame.
	_rect(MimiPalette.SLATE, Vector2(0, 0), Vector2(480, 1))
	_rect(MimiPalette.SLATE, Vector2(0, 269), Vector2(480, 1))
	_rect(MimiPalette.SLATE, Vector2(0, 1), Vector2(1, 268))
	_rect(MimiPalette.SLATE, Vector2(479, 1), Vector2(1, 268))

	# Orange corner brackets.
	for corner: Vector2 in [Vector2(2, 2), Vector2(468, 2), Vector2(2, 258), Vector2(468, 258)]:
		var horizontal_x := corner.x if corner.x < 240.0 else corner.x + 2.0
		_rect(MimiPalette.ACCENT, Vector2(horizontal_x, corner.y), Vector2(10, 2))
		_rect(MimiPalette.ACCENT, Vector2(corner.x, corner.y), Vector2(2, 10))

	if show_title_rule:
		_rect(MimiPalette.ACCENT, Vector2(16, 21), Vector2(24, 2))
		_rect(MimiPalette.SLATE, Vector2(40, 22), Vector2(424, 1))


func _rect(color: Color, position: Vector2, rect_size: Vector2) -> void:
	var rect := ColorRect.new()
	rect.color = color
	rect.position = position
	rect.size = rect_size
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(rect)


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
