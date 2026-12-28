extends Control

## Scene-backed launch overlay (web version). ROM bytes live in IndexedDB and
## the worker loads the core asynchronously, so there is no content preflight:
## the overlay shows "STARTING CORE..." until Player dismisses it once the
## worker reports startup-ready (or failed).

signal ready_to_start(resolved: Dictionary)
signal cancelled

@onready var _label: Label = %Label
@onready var _cancel_button: Button = %CancelButton

var _active := false
var redraw_sink: Callable


func _ready() -> void:
	visible = false
	set_process(false)
	_cancel_button.pressed.connect(cancel)


func _notify_redraw() -> void:
	if redraw_sink.is_valid():
		redraw_sink.call()


func _set_label(text: String) -> void:
	if _label.text == text:
		return
	_label.text = text
	_notify_redraw()


func begin(_rom_path: String, _core_path: String = "") -> void:
	_active = true
	visible = true
	_set_label(Locale.t("player.starting_core"))
	_cancel_button.text = Locale.t("common.cancel")
	_cancel_button.disabled = false
	_cancel_button.grab_focus()
	_notify_redraw()


func is_active() -> bool:
	return _active


func is_preflighting() -> bool:
	return false


func cancel() -> void:
	if not _active:
		return
	cancelled.emit()


func show_starting_core() -> void:
	_set_label(Locale.t("player.starting_core"))
	_cancel_button.grab_focus()
	_notify_redraw()


func dismiss() -> void:
	_active = false
	visible = false
	set_process(false)
	_notify_redraw()


func get_ui_state() -> Dictionary:
	return {
		"label": _label,
		"cancel_button": _cancel_button,
		"active": _active,
	}
