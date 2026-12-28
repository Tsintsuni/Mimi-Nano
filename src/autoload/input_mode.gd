extends Node

## Tracks the device that most recently produced input so hints and optional
## touch UI can adapt. Actual touchscreens set `touch_active`; mouse clicks
## only switch the hint mode (and never pop up the virtual gamepad).

enum Device { CONTROLLER, KEYBOARD, TOUCH }

signal mode_changed(mode: int)

var mode: int = Device.CONTROLLER
var touch_active := false


func _ready() -> void:
	Config.changed.connect(_on_config_changed)


func _input(event: InputEvent) -> void:
	process_input_event(event)


## Applies device-mode tracking for a synthetic or real input event.
func process_input_event(event: InputEvent) -> void:
	if event is InputEventJoypadButton:
		if (event as InputEventJoypadButton).pressed:
			_set_mode(Device.CONTROLLER, false)
	elif event is InputEventJoypadMotion:
		if absf((event as InputEventJoypadMotion).axis_value) > 0.5:
			_set_mode(Device.CONTROLLER, false)
	elif event is InputEventKey:
		if (event as InputEventKey).pressed and not (event as InputEventKey).echo:
			_set_mode(Device.KEYBOARD, false)
	elif event is InputEventScreenTouch:
		if (event as InputEventScreenTouch).pressed:
			_set_mode(Device.TOUCH, true)
	elif event is InputEventScreenDrag:
		_set_mode(Device.TOUCH, true)
	elif event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		# Godot emulates mouse events from touches (device -1); those must not
		# clear touch_active or the auto touch gamepad would hide itself right
		# after the first tap. Only a real (non-emulated) mouse switches mode.
		if mouse.pressed and mouse.device != -1:
			_set_mode(Device.TOUCH, false)


## Actual touch screens always count as touch activity, even while dragging.
func note_touch_activity() -> void:
	if mode != Device.TOUCH or not touch_active:
		_set_mode(Device.TOUCH, true)


func note_non_touch_activity() -> void:
	if touch_active or mode != Device.CONTROLLER:
		_set_mode(Device.CONTROLLER, false)


func is_touch_active() -> bool:
	return touch_active


func should_show_touch_gamepad() -> bool:
	var pref := Config.get_touch_controls()
	if pref == "on":
		return true
	if pref == "off":
		return false
	return mode == Device.TOUCH and touch_active


## Test/support hook: simulates a device switch without synthesizing events.
func set_mode_for_test(new_mode: int, touch: bool = false) -> void:
	_set_mode(new_mode, touch)


func _on_config_changed(key: String) -> void:
	if key == "touch_controls":
		mode_changed.emit(mode)


func _set_mode(new_mode: int, touch: bool) -> void:
	var changed := mode != new_mode or touch_active != touch
	mode = new_mode
	touch_active = touch
	if changed:
		mode_changed.emit(mode)
