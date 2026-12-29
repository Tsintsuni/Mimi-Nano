extends Node

## Left-edge swipe-right back gesture for overlays without a scroll list
## (confirmation modals, controller capture modal). Only claims touches that
## begin in the narrow left edge strip of the safe area, so regular buttons
## keep native touch behavior.

const TouchGesture = preload("res://src/ui/models/touch_gesture.gd")

var callback: Callable = Callable()
var active_check: Callable = Callable()

var _finger := -1
var _start := Vector2.ZERO
var _triggered := false


func setup(p_callback: Callable, p_active_check: Callable = Callable()) -> void:
	callback = p_callback
	active_check = p_active_check


func _is_active() -> bool:
	if not callback.is_valid():
		return false
	if active_check.is_valid() and not bool(active_check.call()):
		return false
	return true


func _input(event: InputEvent) -> void:
	if not _is_active():
		_finger = -1
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			if _finger != -1:
				return
			var safe := Ui.safe_rect()
			if touch.position.x < safe.position.x - 2.0 or touch.position.x > safe.position.x + TouchGesture.EDGE_ZONE:
				return
			_finger = touch.index
			_start = touch.position
			_triggered = false
			if is_inside_tree():
				get_viewport().set_input_as_handled()
		elif touch.index == _finger:
			_finger = -1
			_triggered = false
			if is_inside_tree():
				get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag and _finger != -1:
		var drag := event as InputEventScreenDrag
		if drag.index != _finger:
			return
		if not _triggered and TouchGesture.edge_triggered(drag.position - _start):
			_triggered = true
			_finger = -1
			var cb := callback
			if cb.is_valid():
				cb.call_deferred()
		if is_inside_tree():
			get_viewport().set_input_as_handled()
