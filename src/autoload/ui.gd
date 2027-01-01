extends Node

## Responsive UI metrics shared by App and every screen/overlay.
##
## Logical UI units are CSS pixels on the web (window.innerWidth/innerHeight),
## so 12 logical px of text renders as 12 CSS px (21 physical px at DPR 1.75)
## and a 48 logical px touch target is 48 CSS px regardless of device DPR.
## App sets these values from the JS bridge metrics (or the Godot window
## rect off-web) and emits `changed` whenever size, orientation, density or
## the safe-area insets change. Screens relayout in place; nothing is
## recreated on rotation.
##
## `insets` are the display cutout / gesture insets in logical units
## (env(safe-area-inset-*) CSS px on the web).

signal changed

const PlayerLayoutScript = preload("res://src/ui/models/player_layout.gd")

const MIN_TOUCH := 48.0
const TOUCH_COMFORT := 52.0
const PAGE_MARGIN := 12.0

var size := Vector2(1280.0, 720.0)
var insets: Dictionary = { "left": 0.0, "top": 0.0, "right": 0.0, "bottom": 0.0 }
var density := 1.0
var physical := Vector2i(1280, 720)
var subviewport: SubViewport
## Set by App. Requests one UI SubViewport repaint (the app renders the UI
## on demand: UPDATE_ONCE when requested, UPDATE_DISABLED at rest).
var redraw_sink: Callable


func request_redraw() -> void:
	if redraw_sink.is_valid():
		redraw_sink.call()


## Applies new window metrics. Returns true when anything changed.
func set_metrics(p_size: Vector2, p_insets: Dictionary, p_density: float, p_physical: Vector2i) -> bool:
	var clean_size := Vector2(maxf(1.0, p_size.x), maxf(1.0, p_size.y))
	var max_x := maxf(0.0, clean_size.x * 0.45)
	var max_y := maxf(0.0, clean_size.y * 0.45)
	var clean_insets := {
		"left": clampf(float(p_insets.get("left", 0.0)), 0.0, max_x),
		"top": clampf(float(p_insets.get("top", 0.0)), 0.0, max_y),
		"right": clampf(float(p_insets.get("right", 0.0)), 0.0, max_x),
		"bottom": clampf(float(p_insets.get("bottom", 0.0)), 0.0, max_y),
	}
	var clean_density := clampf(p_density, 0.25, 8.0)
	var clean_physical := Vector2i(maxi(1, p_physical.x), maxi(1, p_physical.y))
	if (
		clean_size == size and clean_insets == insets and is_equal_approx(clean_density, density)
		and clean_physical == physical
	):
		return false
	size = clean_size
	insets = clean_insets
	density = clean_density
	physical = clean_physical
	changed.emit()
	return true


## Test helper: sets logical size/insets without touching the web bridge.
func reset_for_test(p_size: Vector2 = Vector2(1280.0, 720.0), p_insets: Dictionary = {}) -> void:
	set_metrics(p_size, p_insets, 1.0, Vector2i(maxi(1, roundi(p_size.x)), maxi(1, roundi(p_size.y))))


func is_portrait() -> bool:
	return size.y > size.x


func is_landscape() -> bool:
	return size.x >= size.y


## Short landscape (phone browser with toolbars, e.g. 817x271) needs compact
## chrome; a phone in standalone landscape is ~411 high and uses the normal
## touch-sized layout.
func is_short() -> bool:
	return size.y < 360.0


func is_narrow() -> bool:
	return size.x < 560.0


## Area inside the display cutout / gesture insets, in logical units.
func safe_rect() -> Rect2:
	var left := float(insets.get("left", 0.0))
	var top := float(insets.get("top", 0.0))
	var right := float(insets.get("right", 0.0))
	var bottom := float(insets.get("bottom", 0.0))
	return Rect2(left, top, maxf(1.0, size.x - left - right), maxf(1.0, size.y - top - bottom))


## Safe area shrunk by `margin` on every side.
func content_rect(margin: float = PAGE_MARGIN) -> Rect2:
	var safe := safe_rect()
	var width := maxf(1.0, safe.size.x - margin * 2.0)
	var height := maxf(1.0, safe.size.y - margin * 2.0)
	return Rect2(safe.position + Vector2(margin, margin), Vector2(width, height))


func orientation_name() -> String:
	return "portrait" if is_portrait() else "landscape"


## Where App draws the game video for the current window (logical units).
func player_video_rect(tex_size: Vector2, geometry: Dictionary = {}, aspect_mode: String = "core") -> Rect2:
	return PlayerLayoutScript.video_rect(size, insets, tex_size, geometry, aspect_mode)
