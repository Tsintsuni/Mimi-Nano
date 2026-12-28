extends Control

## Reusable destructive-action confirmation built on MimiModal.
## The Cancel button is focused first so a held A/Enter on a menu cannot
## accidentally confirm a reset, delete or overwrite. B/Esc cancels too.

signal confirmed
signal cancelled

const MimiModal = preload("res://src/ui/components/mimi_modal.gd")
const ActionHints = preload("res://src/ui/components/action_hints.gd")

var modal: Control
var _title: Label
var _body: Label
var _confirm_button: Button
var _cancel_button: Button
var _hints: Control


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	modal = MimiModal.new()
	modal.configure(Rect2(84, 56, 312, 150))
	add_child(modal)
	var column: VBoxContainer = modal.content
	_title = Label.new()
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.add_theme_color_override("font_color", MimiPalette.ACCENT)
	MimiThemeFactory.style_title(_title)
	column.add_child(_title)
	_body = Label.new()
	_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_theme_color_override("font_color", MimiPalette.PAPER)
	column.add_child(_body)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 4)
	column.add_child(actions)
	_cancel_button = _make_button()
	_cancel_button.pressed.connect(_on_cancel_pressed)
	actions.add_child(_cancel_button)
	_confirm_button = _make_button()
	_confirm_button.pressed.connect(_on_confirm_pressed)
	actions.add_child(_confirm_button)
	# Explicit horizontal focus neighbors so Right/Left always toggles
	# Cancel <-> Confirm even when other screens have focusable rows behind.
	_cancel_button.focus_neighbor_right = _cancel_button.get_path_to(_confirm_button)
	_confirm_button.focus_neighbor_left = _confirm_button.get_path_to(_cancel_button)
	_hints = ActionHints.new()
	_hints.custom_minimum_size = Vector2(0, 12)
	_hints.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hints.set_actions([
		{ "text": "action.confirm", "action": "mimi_accept", "keyboard": "ENTER" },
		{ "text": "action.cancel", "action": "mimi_back", "keyboard": "ESC" },
	])
	column.add_child(_hints)
	_refresh_texts()


func _make_button() -> Button:
	var button := Button.new()
	button.custom_minimum_size = Vector2(0, 20)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.clip_text = true
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return button


func ask(title_text: String, body_text: String, confirm_text: String, return_focus: Control = null) -> void:
	_title.text = title_text
	_body.text = body_text
	_confirm_button.text = confirm_text
	_cancel_button.text = Locale.t("common.cancel")
	visible = true
	modal.open(return_focus)
	_cancel_button.grab_focus()


func cancel() -> void:
	if not visible:
		return
	visible = false
	modal.close()
	cancelled.emit()


func is_open() -> bool:
	return visible


func get_confirm_button() -> Button:
	return _confirm_button


func get_cancel_button() -> Button:
	return _cancel_button


func handle_input(event: InputEvent) -> bool:
	if not visible:
		return false
	if event.is_action_pressed("mimi_back"):
		cancel()
		return true
	return false


func _on_cancel_pressed() -> void:
	cancel()


func _on_confirm_pressed() -> void:
	if not visible:
		return
	visible = false
	modal.close()
	confirmed.emit()


func _refresh_texts() -> void:
	if _cancel_button != null:
		_cancel_button.text = Locale.t("common.cancel")


## Public read-only UI snapshot for tests (avoids private-field access).
func get_ui_state() -> Dictionary:
	return {
		"title": _title,
		"body": _body,
		"confirm_button": _confirm_button,
		"cancel_button": _cancel_button,
		"hints": _hints,
	}
