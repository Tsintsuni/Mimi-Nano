extends RefCounted

## Pure canvas-to-window fitting for the 480x270 SubViewport.
##   pixel   - crisp integer scale, centered (default; never below 1x)
##   fill    - largest uniform scale that fits, centered with letterboxing
##   stretch - fills the whole window, even if the aspect ratio changes

const CANVAS_SIZE := Vector2(480, 270)
const MODES: Array[String] = ["pixel", "fill", "stretch"]


static func normalize_mode(mode: String) -> String:
	return mode if mode in MODES else "pixel"


static func compute(area: Vector2, mode: String) -> Rect2:
	if area.x <= 0.0 or area.y <= 0.0:
		area = CANVAS_SIZE
	var normalized := normalize_mode(mode)
	if normalized == "stretch":
		return Rect2(Vector2.ZERO, area)
	var uniform_scale := minf(area.x / CANVAS_SIZE.x, area.y / CANVAS_SIZE.y)
	if normalized == "pixel":
		uniform_scale = maxf(1.0, floorf(uniform_scale))
	var shown := CANVAS_SIZE * uniform_scale
	var origin := ((area - shown) / 2.0).floor()
	return Rect2(origin, shown)
