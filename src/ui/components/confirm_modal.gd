extends Control

## Reusable destructive-action confirmation built on MimiModal.
## The Cancel button is focused first so a held A/Enter on a menu cannot
## accidentally confirm a reset, delete or overwrite. B/Esc cancels too.

signal confirmed
signal cancelled

const MimiModal = preload("res://src/ui/components/mimi_modal.gd")
const ActionHints = preload("res://src/ui/components/action_hints.gd")
const TextFit = preload("res://src/ui/models/text_fit.gd")
const EdgeSwipeBack = preload("res://src/ui/components/edge_swipe_back.gd")

var modal: MimiModal
var _title_plain := ""
var _body_plain := ""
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
	Ui.changed.connect(_relayout)
	var column: VBoxContainer = modal.content
	column.add_theme_constant_override("separation", 8)
	_title = Label.new()
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.autowrap_mode = TextServer.AUTOWRAP_OFF
	_title.add_theme_color_override("font_color", MimiPalette.ACCENT)
	MimiThemeFactory.style_title(_title)
	column.add_child(_title)
	_body = Label.new()
	_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_body.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_body.autowrap_mode = TextServer.AUTOWRAP_OFF
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_color_override("font_color", MimiPalette.PAPER)
	MimiThemeFactory.style_body(_body, MimiThemeFactory.BODY_FONT_SIZE)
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
	var edge_back := EdgeSwipeBack.new()
	edge_back.name = "EdgeSwipeBack"
	add_child(edge_back)
	edge_back.call("setup", Callable(self, "cancel"), Callable(self, "_edge_active"))
	_refresh_texts()


func _make_button() -> Button:
	var button := Button.new()
	button.custom_minimum_size = Vector2(0, MimiThemeFactory.BUTTON_HEIGHT)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.clip_text = true
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return button


func _relayout() -> void:
	if modal == null:
		return
	# Wrap title/body into explicit lines (autowrap labels in a container report
	# a huge minimum height at zero width and inflate the panel off-screen).
	var width := clampf(Ui.size.x * 0.84, 300.0, 560.0)
	width = minf(width, Ui.content_rect(12.0).size.x)
	var inner := width - 24.0
	_title.text = TextFit.wrap_text(_title_plain, inner, MimiThemeFactory.TITLE_FONT_SIZE)
	_body.text = TextFit.wrap_text(_body_plain, inner, MimiThemeFactory.BODY_FONT_SIZE)
	modal.fit_to_ui(0.84, 0.56, 300.0, 560.0)
	# Confirm buttons sit side by side; shrink their copy to 11px only when a
	# narrow portrait modal cannot fit the longest labels at body size.
	var half := (inner - 4.0) * 0.5
	var font_size := MimiThemeFactory.FONT_SIZE
	for text_now: String in [_confirm_button.text, _cancel_button.text]:
		if text_now.length() * font_size > half - 12.0:
			font_size = MimiThemeFactory.SMALL_FONT_SIZE
	if _confirm_button.text.length() * font_size > half - 10.0 or _cancel_button.text.length() * font_size > half - 10.0:
		font_size = 10
	_confirm_button.add_theme_font_size_override("font_size", font_size)
	_cancel_button.add_theme_font_size_override("font_size", font_size)


func ask(title_text: String, body_text: String, confirm_text: String, return_focus: Control = null) -> void:
	_title_plain = title_text
	_body_plain = body_text
	_confirm_button.text = confirm_text
	_cancel_button.text = Locale.t("common.cancel")
	_relayout()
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


func _edge_active() -> bool:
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
