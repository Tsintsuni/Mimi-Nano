extends Node

## Topmost node inside the UI SubViewport. The app renders the UI on demand
## (UPDATE_ONCE per request, UPDATE_DISABLED at rest), so every input event
## that reaches the UI requests one repaint. Being the last child of the
## SubViewport it receives `_input` first and never consumes the event.


func _input(_event: InputEvent) -> void:
	Ui.request_redraw()
