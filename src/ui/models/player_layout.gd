extends RefCounted

## Pure responsive geometry for game video and the portrait touch deck.
## All inputs/outputs are UI logical units (CSS px on the web).
##
## Landscape: the game video is aspect-fit inside the whole safe area; the
## touch gamepad overlays the left/right/top/bottom edges (like a handheld).
## Portrait: the game video is aspect-fit across the top of the safe area and
## the touch deck (shoulders/pause, D-pad, face buttons, Select/Start) gets the
## remaining lower region, so buttons never cover the picture.

const GameGeometry = preload("res://src/ui/models/game_geometry.gd")

const EDGE_GAP := 8.0
const PORTRAIT_VIDEO_MAX_RATIO := 0.56
const MIN_DECK_HEIGHT := 150.0


static func _insets_dict(insets: Dictionary) -> Dictionary:
	return {
		"left": maxf(0.0, float(insets.get("left", 0.0))),
		"top": maxf(0.0, float(insets.get("top", 0.0))),
		"right": maxf(0.0, float(insets.get("right", 0.0))),
		"bottom": maxf(0.0, float(insets.get("bottom", 0.0))),
	}


static func safe_area(size: Vector2, insets: Dictionary) -> Rect2:
	var ins := _insets_dict(insets)
	var width := maxf(1.0, size.x - ins["left"] - ins["right"])
	var height := maxf(1.0, size.y - ins["top"] - ins["bottom"])
	return Rect2(float(ins["left"]), float(ins["top"]), width, height)


## Video rect in UI logical units. `tex_size` may be zero before the first
## frame; the core aspect is then unknown and a 4:3 band is reserved.
static func video_rect(
	size: Vector2,
	insets: Dictionary,
	tex_size: Vector2,
	geometry: Dictionary = {},
	aspect_mode: String = "core"
) -> Rect2:
	if size.x <= 0.0 or size.y <= 0.0:
		return Rect2(Vector2.ZERO, Vector2(480.0, 270.0))
	var safe := safe_area(size, insets)
	if size.y > size.x:
		var aspect := GameGeometry.resolved_aspect(tex_size, geometry, aspect_mode)
		if aspect <= 0.01:
			aspect = 4.0 / 3.0
		var max_h := maxf(80.0, safe.size.y * PORTRAIT_VIDEO_MAX_RATIO)
		var band_h := clampf(safe.size.x / aspect, 80.0, max_h)
		var band := Rect2(safe.position + Vector2(0.0, EDGE_GAP), Vector2(safe.size.x, band_h))
		var fit := GameGeometry.fit_rect(band.size, tex_size, geometry, aspect_mode)
		if tex_size.x <= 0.0 or tex_size.y <= 0.0:
			fit = Rect2(Vector2.ZERO, band.size)
		return Rect2(band.position + fit.position, fit.size)
	var fitted := GameGeometry.fit_rect(safe.size, tex_size, geometry, aspect_mode)
	return Rect2(safe.position + fitted.position, fitted.size)


## Portrait region below the game video reserved for touch controls.
## Returns an empty rect in landscape.
static func deck_rect(size: Vector2, insets: Dictionary, video: Rect2) -> Rect2:
	if size.y <= size.x:
		return Rect2()
	var safe := safe_area(size, insets)
	var safe_bottom := safe.position.y + safe.size.y
	var top := video.position.y + video.size.y + EDGE_GAP
	top = minf(top, safe_bottom - MIN_DECK_HEIGHT)
	top = maxf(top, safe.position.y)
	return Rect2(safe.position.x, top, safe.size.x, maxf(1.0, safe_bottom - top))
