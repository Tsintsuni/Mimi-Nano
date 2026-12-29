extends RefCounted

## Pure gesture math shared by the touch list scroller and headless tests.
## Keeps tap-vs-drag, edge-back, horizontal value swipes and fling inertia
## deterministic without depending on nodes or the browser.

const TOUCH_SLOP := 10.0
const SWIPE_TRIGGER := 28.0
const EDGE_ZONE := 26.0
const EDGE_TRIGGER := 58.0
const SCROLL_FRICTION := 5.0
const MAX_FLING_SPEED := 3200.0
const MIN_FLING_SPEED := 40.0
const STOP_SPEED := 8.0


## "none" until the finger moves past slop, then "horizontal" or "vertical"
## along the dominant axis. A tie counts as vertical (scrolling is safer).
static func classify_drag(total: Vector2, slop: float = TOUCH_SLOP) -> String:
	if total.length() < slop:
		return "none"
	if absf(total.x) > absf(total.y) * 1.2:
		return "horizontal"
	return "vertical"


## True when a touch starts inside the left edge strip of a list.
static func is_edge_candidate(x: float, rect_left: float, zone: float = EDGE_ZONE) -> bool:
	return x >= rect_left - 2.0 and x <= rect_left + zone


## A rightward swipe from the left edge that stays mostly horizontal.
static func edge_triggered(total: Vector2, threshold: float = EDGE_TRIGGER) -> bool:
	return total.x >= threshold and absf(total.y) <= total.x * 0.8


## Horizontal swipe on a value row: -1 for swipe right (previous value),
## +1 for swipe left (next value), 0 when the gesture is still too small or
## too vertical.
static func swipe_direction(total: Vector2, threshold: float = SWIPE_TRIGGER) -> int:
	if absf(total.x) < threshold or absf(total.x) <= absf(total.y) * 1.3:
		return 0
	return 1 if total.x < 0.0 else -1


## Smoothed finger velocity in pixels per second (positive = downward).
static func smoothed_velocity(previous: float, dy: float, dt: float, alpha: float = 0.55) -> float:
	if dt <= 0.0:
		return previous
	return lerpf(previous, dy / dt, alpha)


## Clamp release velocity; slow releases do not fling.
static func clamp_fling(velocity: float, max_speed: float = MAX_FLING_SPEED, min_speed: float = MIN_FLING_SPEED) -> float:
	if absf(velocity) < min_speed:
		return 0.0
	return clampf(velocity, -max_speed, max_speed)


## One fling step. Returns { "scroll": float, "velocity": float }; velocity is
## the finger velocity (drag down = positive, content scroll decreases).
static func step_inertia(scroll: float, velocity: float, delta: float, max_scroll: float) -> Dictionary:
	var limit := maxf(0.0, max_scroll)
	if limit <= 0.0 or absf(velocity) <= STOP_SPEED or delta <= 0.0:
		return { "scroll": clampf(scroll, 0.0, limit), "velocity": 0.0 }
	var next_scroll := clampf(scroll - velocity * delta, 0.0, limit)
	var next_velocity := velocity * exp(-SCROLL_FRICTION * delta)
	if next_scroll <= 0.0 or next_scroll >= limit:
		next_velocity = 0.0
	elif absf(next_velocity) <= STOP_SPEED:
		next_velocity = 0.0
	return { "scroll": next_scroll, "velocity": next_velocity }


## Value rows with two choices toggle directly on tap; three or more open the
## single-choice bottom sheet.
static func row_opens_picker(option_count: int) -> bool:
	return option_count > 2
