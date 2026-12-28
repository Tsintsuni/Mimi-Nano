extends RefCounted

## Filters directional menu input so analog stick movement produces one step
## per push. The InputMap maps a stick axis to an action, which makes
## `event.is_action_pressed()` true for every motion event while the stick is
## held or jittering. This model keeps per-axis hysteresis state and reports
## true only when a direction is newly entered; release and same-direction
## repeats are ignored. D-pad buttons and keys pass through normally.

const PRESS_THRESHOLD := 0.55
const RELEASE_THRESHOLD := 0.30

var _axis_direction: Dictionary = {}


func reset() -> void:
	_axis_direction.clear()


## Call once for every directional input event received by the handler.
func is_new_press(event: InputEvent) -> bool:
	if event is InputEventJoypadMotion:
		return _observe_motion(event as InputEventJoypadMotion)
	if event is InputEventKey:
		var key := event as InputEventKey
		return key.pressed and not key.echo
	return true


func _observe_motion(event: InputEventJoypadMotion) -> bool:
	var key := "%d:%d" % [event.device, event.axis]
	var previous: int = int(_axis_direction.get(key, 0))
	var next: int = previous
	if event.axis_value >= PRESS_THRESHOLD:
		next = 1
	elif event.axis_value <= -PRESS_THRESHOLD:
		next = -1
	elif absf(event.axis_value) <= RELEASE_THRESHOLD:
		next = 0
	# Between release and press thresholds the previous direction is kept so
	# stick noise around one threshold cannot retrigger a step.
	_axis_direction[key] = next
	return next != 0 and next != previous


## Public read-only UI snapshot for tests (avoids private-field access).
func get_ui_state() -> Dictionary:
	return {
		"axis_direction": _axis_direction,
	}
