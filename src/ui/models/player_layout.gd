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
# Landscape keeps controls in a reserved top transport strip and left/right
# side panels; the game video fits inside the remaining centre rect so no
# touch button ever covers the picture.
const LANDSCAPE_TOP_MIN := 54.0
const LANDSCAPE_TOP_MAX := 56.0
const LANDSCAPE_TOP_RATIO := 0.135
const LANDSCAPE_SIDE_MIN := 148.0
const LANDSCAPE_SIDE_MAX := 198.0
const LANDSCAPE_SIDE_RATIO := 0.21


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
	var regions := landscape_regions(size, insets)
	var container: Rect2 = regions["center"]
	var fitted := GameGeometry.fit_rect(container.size, tex_size, geometry, aspect_mode)
	if tex_size.x <= 0.0 or tex_size.y <= 0.0:
		return container
	return Rect2(container.position + fitted.position, fitted.size)


## Landscape chrome regions: a top band for transport/shoulders/meta buttons
## and left/right side panels for the D-pad and face clusters. The centre
## rect is reserved exclusively for the game video (and menu overlays).
static func landscape_regions(size: Vector2, insets: Dictionary) -> Dictionary:
	var safe := safe_area(size, insets)
	var top_h := clampf(roundf(safe.size.y * LANDSCAPE_TOP_RATIO), LANDSCAPE_TOP_MIN, LANDSCAPE_TOP_MAX)
	var side_w := clampf(roundf(safe.size.x * LANDSCAPE_SIDE_RATIO), LANDSCAPE_SIDE_MIN, LANDSCAPE_SIDE_MAX)
	# Never let the side panels squeeze the video below a usable width.
	var max_side := floorf((safe.size.x - 140.0) * 0.5)
	if max_side > 0.0:
		side_w = minf(side_w, maxf(120.0, max_side))
	side_w = minf(side_w, safe.size.x * 0.34)
	var panel_top := safe.position.y + top_h
	var panel_h := maxf(1.0, safe.size.y - top_h)
	var top := Rect2(safe.position.x, safe.position.y, safe.size.x, top_h)
	var left := Rect2(safe.position.x, panel_top, side_w, panel_h)
	var right := Rect2(safe.position.x + safe.size.x - side_w, panel_top, side_w, panel_h)
	var center := Rect2(safe.position.x + side_w, panel_top, maxf(1.0, safe.size.x - side_w * 2.0), panel_h)
	return {
		"safe": safe, "top": top, "left": left, "right": right, "center": center,
		"top_h": top_h, "side_w": side_w,
	}


## Portrait region below the game video reserved for touch controls.
## Returns an empty rect in landscape (landscape uses landscape_regions).
static func deck_rect(size: Vector2, insets: Dictionary, video: Rect2) -> Rect2:
	if size.y <= size.x:
		return Rect2()
	var safe := safe_area(size, insets)
	var safe_bottom := safe.position.y + safe.size.y
	var top := video.position.y + video.size.y + EDGE_GAP
	top = minf(top, safe_bottom - MIN_DECK_HEIGHT)
	top = maxf(top, safe.position.y)
	return Rect2(safe.position.x, top, safe.size.x, maxf(1.0, safe_bottom - top))
