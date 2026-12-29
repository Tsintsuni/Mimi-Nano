extends Control

## Core options browser (web version): lists the four catalog cores and opens
## the shared options panel with definitions cached from the last session
## (user://cache/core_options/<core>.json). There is no isolated option probe
## on web; cores without a cache show a localized hint to launch a game once.

signal back_requested

const ActionHints = preload("res://src/ui/components/action_hints.gd")
const CoreOptionsPanel = preload("res://src/ui/components/core_options_panel.gd")
const PixelBackdrop = preload("res://src/ui/components/pixel_backdrop.gd")
const SfxFeedback = preload("res://src/ui/components/sfx_feedback.gd")
const CoreCatalog = preload("res://src/core/core_catalog.gd")
const OptionPickerSheet = preload("res://src/ui/components/option_picker_sheet.gd")
const TouchScroll = preload("res://src/ui/components/touch_scroll.gd")

var _title_label: Label
var _scroll: ScrollContainer
var _list: VBoxContainer
var _status_label: Label
var _back_button: Button
var _hints: Label
var _panel: Control
var _touch_scroll: Control
var _core_buttons: Dictionary = {}
var _selected_button: Button
var _status_key := ""
var _status_args: Array = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()
	_refresh_texts()
	_refresh_status()
	_build_core_list()
	Locale.locale_changed.connect(_on_locale_changed)
	Ui.changed.connect(_apply_layout)
	_apply_layout()
	if not _core_buttons.is_empty():
		(_core_buttons.values()[0] as Button).grab_focus()
	else:
		_back_button.grab_focus()


func request_back() -> bool:
	if OptionPickerSheet.has_active():
		OptionPickerSheet.close_active()
		return true
	if _panel.visible:
		_panel.handle_input(_back_event())
		return true
	_on_back_pressed()
	return true


func _back_event() -> InputEventAction:
	var ev := InputEventAction.new()
	ev.action = "mimi_back"
	ev.pressed = true
	return ev


func _unhandled_input(event: InputEvent) -> void:
	if _panel.visible:
		if _panel.handle_input(event):
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("mimi_back"):
		_on_back_pressed()
		get_viewport().set_input_as_handled()


func _build() -> void:
	var background := ColorRect.new()
	background.color = MimiPalette.INK
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)
	add_child(PixelBackdrop.new())

	_title_label = Label.new()
	MimiThemeFactory.style_title(_title_label, MimiThemeFactory.TITLE_FONT_SIZE)
	_title_label.add_theme_color_override("font_color", MimiPalette.ACCENT)
	_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(_title_label)

	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.follow_focus = true
	add_child(_scroll)

	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 8)
	_scroll.add_child(_list)

	_status_label = Label.new()
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_status_label.add_theme_color_override("font_color", MimiPalette.MIST)
	_status_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	add_child(_status_label)

	_back_button = Button.new()
	_back_button.clip_text = true
	_back_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_back_button.pressed.connect(_on_back_pressed)
	SfxFeedback.attach(_back_button, "back")
	add_child(_back_button)

	_hints = ActionHints.new()
	_hints.set_actions([
		{ "text": "action.select", "action": "mimi_accept", "keyboard": "ENTER" },
		{ "text": "action.back", "action": "mimi_back", "keyboard": "ESC" },
	])
	add_child(_hints)

	_touch_scroll = TouchScroll.new()
	_touch_scroll.name = "TouchScroll"
	add_child(_touch_scroll)
	_touch_scroll.call("setup", _scroll, null, Callable(self, "request_back"))


## Responsive layout: title, scrolling core list, hint and full-width BACK.
func _apply_layout() -> void:
	if _title_label == null:
		return
	var content := Ui.content_rect(10.0)
	var portrait := Ui.is_portrait()
	var compact := Ui.is_short() and not portrait
	var title_h := 22.0
	_title_label.position = Vector2(content.position.x + 4.0, content.position.y + 2.0)
	_title_label.size = Vector2(content.size.x - 8.0, title_h)
	var hints_h := 16.0 if compact else 18.0
	_hints.position = Vector2(content.position.x + 4.0, content.end.y - hints_h)
	_hints.size = Vector2(content.size.x - 8.0, hints_h)
	var back_h := 44.0 if compact else 48.0
	_back_button.position = Vector2(content.position.x + 4.0, _hints.position.y - 6.0 - back_h)
	_back_button.size = Vector2(content.size.x - 8.0, back_h)
	var status_h := 22.0 if compact else 44.0
	_status_label.position = Vector2(content.position.x + 4.0, _back_button.position.y - 6.0 - status_h)
	_status_label.size = Vector2(content.size.x - 8.0, status_h)
	var scroll_y := _title_label.position.y + title_h + 6.0
	_scroll.position = Vector2(content.position.x + 4.0, scroll_y)
	_scroll.size = Vector2(content.size.x - 8.0, maxf(60.0, _status_label.position.y - 6.0 - scroll_y))
	_list.custom_minimum_size = Vector2(_scroll.size.x, 0.0)
	var core_h := 48.0 if compact else 56.0
	for base: String in _core_buttons:
		(_core_buttons[base] as Button).custom_minimum_size = Vector2(0, core_h)

	if _panel == null:
		_panel = CoreOptionsPanel.new()
		_panel.name = "CoreOptionsPanel"
		add_child(_panel)
		_panel.closed.connect(_on_panel_closed)
		_touch_scroll.blockers.append(_panel)
		move_child(_touch_scroll, get_child_count() - 1)


func _refresh_texts() -> void:
	_title_label.text = Locale.t("core_options.screen_title")
	_back_button.text = Locale.t("common.back")


func _refresh_status() -> void:
	_status_label.text = "" if _status_key.is_empty() else Locale.t(_status_key, _status_args)


func _set_status(key: String, args: Array = []) -> void:
	_status_key = key
	_status_args = args
	_refresh_status()


func _on_locale_changed() -> void:
	_refresh_texts()
	_refresh_status()
	for base: String in _core_buttons:
		var button: Button = _core_buttons[base]
		button.text = _core_label(base)


func _core_label(base: String) -> String:
	var core := CoreCatalog.find_core(base)
	var core_name := str(core.get("name", base))
	var defs := CoreOptions.get_cached_definitions(base)
	if defs.is_empty():
		return "%s (%s)" % [core_name, Locale.t("core_options.no_cache_short")]
	return "%s (%d)" % [core_name, defs.size()]


func _build_core_list() -> void:
	for child: Node in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	_core_buttons.clear()
	for core: Dictionary in CoreCatalog.CORE_CATALOG:
		var base := str(core["base"])
		var button := Button.new()
		button.custom_minimum_size = Vector2(0, 52.0)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.clip_text = true
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		button.text = _core_label(base)
		button.pressed.connect(_on_core_selected.bind(base, button))
		SfxFeedback.attach(button, "accept")
		_list.add_child(button)
		_core_buttons[base] = button


func _on_core_selected(base: String, button: Button) -> void:
	_selected_button = button
	var defs := CoreOptions.get_cached_definitions(base)
	if defs.is_empty():
		var missing_name := str(CoreCatalog.find_core(base).get("name", base))
		_set_status("core_options.launch_once", [missing_name])
		return
	_set_status("")
	var core_name := str(CoreCatalog.find_core(base).get("name", base))
	_panel.open_static(base, core_name, base, defs, button)


func _on_panel_closed() -> void:
	for base: String in _core_buttons:
		(_core_buttons[base] as Button).text = _core_label(base)
	if _selected_button != null and is_instance_valid(_selected_button):
		_selected_button.grab_focus()


func _on_back_pressed() -> void:
	Sfx.play("back")
	back_requested.emit()


func _rect_dict(c: Variant) -> Dictionary:
	if c == null or not c is Control or not is_instance_valid(c) or not (c as Control).is_visible_in_tree():
		return {}
	var r := (c as Control).get_global_rect()
	return { "x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y }


func get_debug_summary() -> Dictionary:
	var rects: Array = []
	for base: String in _core_buttons:
		var rect := _rect_dict(_core_buttons[base])
		if not rect.is_empty():
			rect["id"] = base
			rects.append(rect)
	return {
		"core_rects": rects,
		"back_rect": _rect_dict(_back_button),
		"scroll_rect": _rect_dict(_scroll),
		"scroll_vertical": _scroll.scroll_vertical,
		"scroll_max": int(_touch_scroll.call("_max_scroll")) if _touch_scroll != null else 0,
		"touch": _touch_scroll.call("get_ui_state") if _touch_scroll != null else {},
		"panel_open": _panel != null and _panel.visible,
		"picker_open": OptionPickerSheet.has_active(),
		"picker": OptionPickerSheet.active_debug(),
	}


func get_ui_state() -> Dictionary:
	return {
		"title_label": _title_label,
		"scroll": _scroll,
		"list": _list,
		"status_label": _status_label,
		"back_button": _back_button,
		"hints": _hints,
		"panel": _panel,
		"touch_scroll": _touch_scroll,
		"core_buttons": _core_buttons,
		"selected_button": _selected_button,
		"status_key": _status_key,
		"status_args": _status_args,
	}
