extends Control

## In-game pause menu overlay. Focusable buttons make every action reachable
## with a gamepad, keyboard or touch; Start/B are handled by the player root.

signal resume_requested
signal gallery_requested
signal rewind_requested
signal shaders_requested
signal core_settings_requested
signal fast_forward_toggled(enabled: bool)
signal reset_requested
signal exit_requested

const ActionHints = preload("res://src/ui/components/action_hints.gd")
const SfxFeedback = preload("res://src/ui/components/sfx_feedback.gd")
const CoreCatalog = preload("res://src/core/core_catalog.gd")
const BUTTON_ACTIONS := [
	{ "key": "player.resume", "id": "resume" },
	{ "key": "player.save_states", "id": "gallery" },
	{ "key": "player.rewind", "id": "rewind" },
	{ "key": "player.shaders", "id": "shaders" },
	{ "key": "player.core_settings", "id": "core_settings" },
	{ "key": "player.fast_forward", "id": "fast_forward" },
	{ "key": "player.reset", "id": "reset" },
	{ "key": "player.exit", "id": "exit" },
]
const HINT_ACTIONS := [
	{ "text": "action.select", "action": "mimi_accept", "keyboard": "ENTER" },
	{ "text": "action.back", "action": "mimi_back", "keyboard": "ESC" },
]

var _panel: PanelContainer
var _header: Label
var _message_label: Label
var _hints: Label
var _buttons: Array[Button] = []
var _message_key := ""
var _message_args: Array = []
var _fast_forward := false
var _live_capabilities: Dictionary = {}
var _core_path := ""
var _disabled_ids: Dictionary = {}
var _opened_ms := 0
## A touch that taps the in-game MENU button opens this menu on touch-down;
## its release arrives a few frames later over whatever button sits at that
## canvas position. Ignore activations in this short window after opening so
## the release cannot instantly trigger e.g. Resume.
const OPEN_GUARD_MS := 220


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build()


func _ready() -> void:
	Locale.locale_changed.connect(_on_locale_changed)
	_on_locale_changed()


func open() -> void:
	_opened_ms = Time.get_ticks_msec()
	_fast_forward = false
	_message_key = ""
	_message_args = []
	if not _disabled_ids.is_empty():
		_message_key = "player.some_unsupported"
	_refresh_button_texts()
	_refresh_message()
	visible = true
	if not _buttons.is_empty():
		_buttons[0].grab_focus()


func hide_menu() -> void:
	visible = false
	if _fast_forward:
		_fast_forward = false
		_refresh_button_texts()


func focus_button(index: int) -> void:
	if index < 0 or index >= _buttons.size():
		return
	if _buttons[index].visible and not _buttons[index].disabled and _buttons[index].focus_mode != Control.FOCUS_NONE:
		_buttons[index].grab_focus()


func focus_action(id: String) -> void:
	var index := _action_index(id)
	if index >= 0:
		focus_button(index)


func get_action_button(id: String) -> Button:
	var index := _action_index(id)
	return _buttons[index] if index >= 0 else null


func _action_index(id: String) -> int:
	for index in BUTTON_ACTIONS.size():
		if str((BUTTON_ACTIONS[index] as Dictionary).get("id", "")) == id:
			return index
	return -1


## Applies live session capabilities plus manifest gating. Save states/rewind
## stay visible but disabled with a note when the core cannot serialize.
func set_capabilities(capabilities: Dictionary, core_path: String = "") -> void:
	_live_capabilities = capabilities.duplicate(true)
	if not core_path.is_empty():
		_core_path = core_path
	var save_states := bool(_live_capabilities.get("save_states", true)) if not _live_capabilities.is_empty() else CoreCatalog.supports_save_states(_core_path)
	_set_action_disabled("gallery", not save_states)
	_set_action_disabled("rewind", not save_states)


func set_fast_forward(enabled: bool) -> void:
	_fast_forward = enabled
	_refresh_button_texts()


func set_body_text_size(size: int) -> void:
	if _message_label != null:
		MimiThemeFactory.style_body(_message_label, size)


func _set_action_disabled(id: String, disabled: bool) -> void:
	var button := get_action_button(id)
	if button == null:
		return
	button.disabled = disabled
	if disabled:
		_disabled_ids[id] = true
	else:
		_disabled_ids.erase(id)
	_refresh_button_texts()


func set_message_key(key: String, args: Array = []) -> void:
	_message_key = key
	_message_args = args
	_refresh_message()


func _build() -> void:
	var dim := ColorRect.new()
	var dim_color := MimiPalette.INK
	dim_color.a = 0.86
	dim.color = dim_color
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.position = Vector2(16, 2)
	_panel.size = Vector2(448, 240)
	add_child(_panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 1)
	_panel.add_child(column)

	_header = Label.new()
	_header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_header.add_theme_color_override("font_color", MimiPalette.ACCENT)
	column.add_child(_header)

	for item: Dictionary in BUTTON_ACTIONS:
		var button := Button.new()
		button.custom_minimum_size = Vector2(0, 16)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.size_flags_vertical = Control.SIZE_EXPAND_FILL
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		button.pressed.connect(_on_item_pressed.bind(str(item["id"])))
		SfxFeedback.attach(button, "accept")
		column.add_child(button)
		_buttons.append(button)

	_message_label = Label.new()
	_message_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message_label.add_theme_color_override("font_color", MimiPalette.MIST)
	MimiThemeFactory.style_body(_message_label, Config.get_body_text_size())
	_message_label.custom_minimum_size = Vector2(0, 20)
	column.add_child(_message_label)

	_hints = ActionHints.new()
	_hints.position = Vector2(0, 244)
	_hints.size = Vector2(480, 22)
	_hints.set_actions(HINT_ACTIONS)
	add_child(_hints)


func _on_item_pressed(id: String) -> void:
	if Time.get_ticks_msec() - _opened_ms < OPEN_GUARD_MS:
		return
	match id:
		"resume":
			resume_requested.emit()
		"gallery":
			if bool(_live_capabilities.get("save_states", true)):
				gallery_requested.emit()
		"rewind":
			if bool(_live_capabilities.get("save_states", true)):
				rewind_requested.emit()
		"shaders":
			shaders_requested.emit()
		"core_settings":
			core_settings_requested.emit()
		"fast_forward":
			_fast_forward = not _fast_forward
			_refresh_button_texts()
			fast_forward_toggled.emit(_fast_forward)
		"reset":
			reset_requested.emit()
		"exit":
			exit_requested.emit()


func _refresh_button_texts() -> void:
	_header.text = Locale.t("player.paused")
	for index in _buttons.size():
		var action: Dictionary = BUTTON_ACTIONS[index]
		var id := str(action["id"])
		var base_text := Locale.t(str(action["key"]))
		if id == "fast_forward":
			base_text = Locale.t("player.fast_forward_state", [Locale.t("common.on" if _fast_forward else "common.off")])
		elif _disabled_ids.has(id):
			base_text += Locale.t("player.unsupported_suffix")
		_buttons[index].text = base_text


func _refresh_message() -> void:
	if _message_label == null:
		return
	_message_label.text = "" if _message_key.is_empty() else Locale.t(_message_key, _message_args)


func _on_locale_changed() -> void:
	_refresh_button_texts()
	_refresh_message()


func get_ui_state() -> Dictionary:
	return {
		"panel": _panel,
		"header": _header,
		"message_label": _message_label,
		"hints": _hints,
		"buttons": _buttons,
		"message_key": _message_key,
		"message_args": _message_args,
		"fast_forward": _fast_forward,
		"live_capabilities": _live_capabilities,
		"core_path": _core_path,
		"disabled_ids": _disabled_ids,
	}
