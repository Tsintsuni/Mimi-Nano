extends Control

## Settings screen (web version): scrollable list of rows for language, screen,
## sound, touch controls, core options, controller mapping, shaders, games
## (import / manage / storage), install/update and about/licenses.
## Focus-follow scrolling, touch friendly rows, semantic focus IDs and
## get_settings_state()/restore_state for App round-trips.

signal back_requested
signal controller_requested
signal core_settings_requested

const ActionHints = preload("res://src/ui/components/action_hints.gd")
const ChoiceRow = preload("res://src/ui/components/choice_row.gd")
const ConfirmModal = preload("res://src/ui/components/confirm_modal.gd")
const MimiModal = preload("res://src/ui/components/mimi_modal.gd")
const OptionPickerSheet = preload("res://src/ui/components/option_picker_sheet.gd")
const PixelBackdrop = preload("res://src/ui/components/pixel_backdrop.gd")
const SfxFeedback = preload("res://src/ui/components/sfx_feedback.gd")
const ShaderPanel = preload("res://src/ui/components/shader_panel.gd")
const TouchScroll = preload("res://src/ui/components/touch_scroll.gd")
const WebBridge = preload("res://src/web/web_bridge.gd")
const SaveBackupService = preload("res://src/core/save_backup_service.gd")
const LibraryBackupService = preload("res://src/core/library_backup_service.gd")
const TextFit = preload("res://src/ui/models/text_fit.gd")

const ROW_HEIGHT := 56.0
const TOUCH_OPACITY_STEPS := [30, 40, 50, 60, 65, 70, 80, 90, 100]
const TOUCH_SCALE_STEPS := [80, 90, 100, 110, 120, 130]
const HINT_ACTIONS := [
	{ "text": "action.select", "action": "mimi_accept", "keyboard": "ENTER" },
	{ "text": "action.back", "action": "mimi_back", "keyboard": "ESC" },
]

## App sets this before adding the node.
var restore_state: Dictionary = {}

var _bridge: WebBridge
var _backup_service: RefCounted
var _backup_import_pending := false
var _backup_import_started_ms := 0
var _backup_import_plan: Dictionary = {}
var _backup_last_export: Dictionary = {}
var _backup_last_import: Dictionary = {}
var _library_service: RefCounted
var _library_export_pending := false
var _library_export_started_ms := 0
var _library_last_export: Dictionary = {}
var _library_import_pending := false
var _library_import_started_ms := 0
var _library_import_plan: Dictionary = {}
var _library_commit_pending := false
var _library_last_import: Dictionary = {}
var _rows_by_id: Dictionary = {}
var _row_order: Array[String] = []
var _title: Label
var _scroll: ScrollContainer
var _list: GridContainer
var _help_label: Label
var _hints: Label
var _back_button: Button
var _status_key := ""
var _status_args: Array = []
var _status_until_ms := 0
var _shader_panel: Control
var _confirm: Control
var _pending_confirm: Callable
var _manage_overlay: Control
var _manage_scroll: ScrollContainer
var _manage_list: VBoxContainer
var _manage_focus_nodes: Array[Button] = []
var _manage_info: Label
var _about_overlay: Control
var _about_scroll: ScrollContainer
var _about_text: Label
var _about_close: Button
var _manage_close: Button
var _touch_main: Control
var _touch_manage: Control
var _touch_about: Control
var _help_width := 320.0
var _help_single_line := false

# Value rows (ChoiceRow / Button) keyed by focus id.
var _controls: Dictionary = {}


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_bridge = WebBridge.new()
	_backup_service = SaveBackupService.new(_bridge)
	_library_service = LibraryBackupService.new(_bridge)
	_build()
	_refresh_texts()
	_refresh_values()
	Locale.locale_changed.connect(_on_locale_changed)
	Config.changed.connect(_on_config_changed)
	Library.changed.connect(_on_library_changed)
	Ui.changed.connect(_apply_layout)
	_apply_layout()
	_restore_or_focus.call_deferred()


func _build() -> void:
	var background := ColorRect.new()
	background.color = MimiPalette.INK
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)
	add_child(PixelBackdrop.new())

	_title = Label.new()
	MimiThemeFactory.style_title(_title, MimiThemeFactory.TITLE_FONT_SIZE)
	_title.add_theme_color_override("font_color", MimiPalette.ACCENT)
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(_title)

	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.follow_focus = true
	add_child(_scroll)

	_list = GridContainer.new()
	_list.columns = 1
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 8)
	_list.add_theme_constant_override("h_separation", 8)
	_scroll.add_child(_list)

	# Value rows
	_add_choice("language", "settings.language", "settings.language_help")
	_add_choice("aspect_mode", "settings.aspect_mode", "settings.aspect_mode_help")
	_add_choice("ui_sound", "settings.ui_sound", "settings.ui_sound_help")
	_add_choice("ui_effects", "settings.ui_effects", "settings.ui_effects_help")
	_add_choice("touch_controls", "settings.touch_controls", "settings.touch_controls_help")
	_add_choice("touch_opacity", "settings.touch_opacity", "settings.touch_opacity_help")
	_add_choice("touch_scale", "settings.touch_scale", "settings.touch_scale_help")
	_add_choice("touch_haptics", "settings.touch_haptics", "settings.touch_haptics_help")
	_add_choice("flash_guard", "settings.flash_guard", "settings.flash_guard_help")
	_add_choice("audio_latency", "settings.audio_latency", "settings.audio_latency_help")
	_add_choice("quick_resume", "settings.quick_resume", "settings.quick_resume_help")
	_add_choice("rewind_enabled", "settings.rewind", "settings.rewind_help")
	_add_choice("rewind_interval", "settings.rewind_interval", "settings.rewind_interval_help")
	_add_choice("rewind_memory", "settings.rewind_memory", "settings.rewind_memory_help")
	# Action rows
	_add_button("core_options", "settings.core_options", "settings.core_options_help", Callable(self, "_on_core_options_pressed"))
	_add_button("controller_mapping", "settings.controller_mapping", "settings.controller_mapping_help", Callable(self, "_on_controller_pressed"))
	_add_button("shaders", "settings.shaders", "settings.shaders_help", Callable(self, "_on_shaders_pressed"))
	_add_button("add_games", "home.add_games", "settings.add_games_help", Callable(self, "_on_add_games_pressed"))
	_add_button("manage_games", "settings.manage_games", "settings.manage_games_help", Callable(self, "_on_manage_games_pressed"))
	_add_button("export_library", "settings.export_library", "settings.export_library_help", Callable(self, "_on_export_library_pressed"))
	_add_button("import_library", "settings.import_library", "settings.import_library_help", Callable(self, "_on_import_library_pressed"))
	_add_button("export_saves", "settings.export_saves", "settings.export_saves_help", Callable(self, "_on_export_saves_pressed"))
	_add_button("import_saves", "settings.import_saves", "settings.import_saves_help", Callable(self, "_on_import_saves_pressed"))
	_add_button("install", "settings.install_app", "settings.install_app_help", Callable(self, "_on_install_pressed"))
	_add_button("update", "settings.update_app", "settings.update_app_help", Callable(self, "_on_update_pressed"))
	_add_button("about", "settings.about", "settings.about_help", Callable(self, "_on_about_pressed"))

	_help_label = Label.new()
	_help_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_help_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_help_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_help_label.clip_text = false
	_help_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	_help_label.add_theme_color_override("font_color", MimiPalette.MIST)
	_help_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_help_label)

	_back_button = Button.new()
	_back_button.clip_text = true
	_back_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_back_button.pressed.connect(_on_back_pressed)
	_back_button.focus_entered.connect(func() -> void: _on_row_focus("", "action.back"))
	SfxFeedback.attach(_back_button, "back")
	add_child(_back_button)

	_hints = ActionHints.new()
	_hints.set_actions(HINT_ACTIONS)
	add_child(_hints)

	_shader_panel = ShaderPanel.new()
	_shader_panel.name = "ShaderPanel"
	add_child(_shader_panel)
	_shader_panel.closed.connect(_on_shader_panel_closed)
	_shader_panel.profile_changed.connect(_on_shader_profile_changed)

	_confirm = ConfirmModal.new()
	_confirm.name = "ConfirmModal"
	add_child(_confirm)
	_confirm.confirmed.connect(_on_confirm_accepted)
	_confirm.cancelled.connect(_on_confirm_cancelled)

	_manage_overlay = _build_overlay("ManageGames")
	_manage_list = VBoxContainer.new()
	_manage_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_manage_list.add_theme_constant_override("separation", 2)
	_manage_scroll = _manage_overlay.get_node("Panel/Column/Scroll") as ScrollContainer
	_manage_scroll.add_child(_manage_list)
	_manage_info = _manage_overlay.get_node("Panel/Column/Info") as Label
	_manage_close = _manage_overlay.get_node("Panel/Column/CloseButton") as Button
	_manage_close.pressed.connect(func() -> void: _close_overlay(_manage_overlay))

	_about_overlay = _build_overlay("AboutOverlay")
	_about_scroll = _about_overlay.get_node("Panel/Column/Scroll") as ScrollContainer
	_about_text = _about_overlay.get_node("Panel/Column/Scroll/Text") as Label
	_about_close = _about_overlay.get_node("Panel/Column/CloseButton") as Button
	_about_close.pressed.connect(func() -> void: _close_overlay(_about_overlay))

	# Touch gesture layers: drag/fling anywhere over the rows (including
	# starting on a row), tap/direct-toggle/bottom-sheet, horizontal value
	# swipe and left-edge swipe back. Overlays block the layers underneath.
	_touch_main = TouchScroll.new()
	_touch_main.name = "TouchScrollMain"
	add_child(_touch_main)
	_touch_main.call("setup", _scroll, null, Callable(self, "request_back"))
	_touch_main.blockers.append(_shader_panel)
	_touch_main.blockers.append(_confirm)
	_touch_main.blockers.append(_manage_overlay)
	_touch_main.blockers.append(_about_overlay)

	_touch_manage = TouchScroll.new()
	_touch_manage.name = "TouchScrollManage"
	_manage_overlay.add_child(_touch_manage)
	_touch_manage.call("setup", _manage_scroll, null, Callable(self, "request_back"))
	_touch_manage.blockers.append(_confirm)

	_touch_about = TouchScroll.new()
	_touch_about.name = "TouchScrollAbout"
	_about_overlay.add_child(_touch_about)
	_touch_about.call("setup", _about_scroll, null, Callable(self, "request_back"))


func _build_overlay(node_name: String) -> Control:
	var root := Control.new()
	root.name = node_name
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.visible = false
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(MimiPalette.INK, 0.92)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(dim)
	var panel := PanelContainer.new()
	panel.name = "Panel"
	root.add_child(panel)
	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 6)
	panel.add_child(column)
	var header := Label.new()
	header.name = "Header"
	header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	header.add_theme_color_override("font_color", MimiPalette.ACCENT)
	MimiThemeFactory.style_title(header, MimiThemeFactory.TITLE_FONT_SIZE)
	column.add_child(header)
	var info := Label.new()
	info.name = "Info"
	info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info.autowrap_mode = TextServer.AUTOWRAP_OFF
	info.add_theme_color_override("font_color", MimiPalette.MIST)
	info.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	column.add_child(info)
	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.follow_focus = true
	column.add_child(scroll)
	var text := Label.new()
	text.name = "Text"
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.autowrap_mode = TextServer.AUTOWRAP_OFF
	text.add_theme_color_override("font_color", MimiPalette.PAPER)
	MimiThemeFactory.style_body(text, MimiThemeFactory.FONT_SIZE)
	scroll.add_child(text)
	var close := Button.new()
	close.name = "CloseButton"
	close.custom_minimum_size = Vector2(0, MimiThemeFactory.BUTTON_HEIGHT)
	close.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	SfxFeedback.attach(close, "back")
	column.add_child(close)
	return root


## Responsive layout: title, scrollable row grid (1 column portrait, 2 columns
## on wide landscape), single-line help band, full-width BACK and hints.
func _apply_layout() -> void:
	if _title == null:
		return
	var content := Ui.content_rect(10.0)
	var portrait := Ui.is_portrait()
	var compact := Ui.is_short() and not portrait
	var title_h := 22.0
	_title.position = Vector2(content.position.x + 4.0, content.position.y + 2.0)
	_title.size = Vector2(content.size.x - 8.0, title_h)
	var hints_h := 16.0 if compact else 18.0
	_hints.position = Vector2(content.position.x + 4.0, content.end.y - hints_h)
	_hints.size = Vector2(content.size.x - 8.0, hints_h)
	var back_h := 44.0 if compact else 48.0
	_back_button.position = Vector2(content.position.x + 4.0, _hints.position.y - 6.0 - back_h)
	_back_button.size = Vector2(content.size.x - 8.0, back_h)
	var help_h := 16.0 if compact else (32.0 if portrait else 28.0)
	_help_label.position = Vector2(content.position.x + 4.0, _back_button.position.y - 6.0 - help_h)
	_help_label.size = Vector2(content.size.x - 8.0, help_h)
	var scroll_x := content.position.x + 4.0
	var scroll_y := _title.position.y + title_h + 4.0
	var scroll_w := content.size.x - 8.0
	var scroll_h := maxf(80.0, _help_label.position.y - 6.0 - scroll_y)
	_scroll.position = Vector2(scroll_x, scroll_y)
	_scroll.size = Vector2(scroll_w, scroll_h)
	_help_width = maxf(80.0, scroll_w - 2.0)
	_help_single_line = compact
	_refresh_help()
	# Always one column: ChoiceRow consumes Left/Right to change its value, so
	# a second column would be unreachable with a gamepad/keyboard.
	_list.columns = 1
	_list.size = Vector2(scroll_w, 0.0)
	_list.custom_minimum_size = Vector2(scroll_w, 0.0)
	var row_h := 52.0 if compact else ROW_HEIGHT
	for id: String in _rows_by_id:
		var node: Control = _rows_by_id[id]
		node.custom_minimum_size = Vector2(0, row_h)
	# Overlays fill the safe area.
	for overlay: Control in [_manage_overlay, _about_overlay]:
		if overlay == null:
			continue
		var panel := overlay.get_node_or_null("Panel") as PanelContainer
		if panel != null:
			panel.position = content.position + Vector2(4.0, 4.0)
			panel.size = content.size - Vector2(8.0, 8.0)


func _add_choice(id: String, title_key: String, help_key: String) -> ChoiceRow:
	var row := ChoiceRow.new()
	row.custom_minimum_size = Vector2(0, ROW_HEIGHT)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.configure(title_key, [])
	row.set_meta("help_key", help_key)
	row.focus_entered.connect(_on_row_focus.bind(id, help_key))
	row.selection_changed.connect(_on_choice_changed.bind(id))
	_list.add_child(row)
	_rows_by_id[id] = row
	_row_order.append(id)
	_controls[id] = row
	return row


func _add_button(id: String, title_key: String, help_key: String, on_press: Callable) -> Button:
	var button := Button.new()
	button.custom_minimum_size = Vector2(0, ROW_HEIGHT)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.clip_text = true
	button.alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.focus_entered.connect(_on_row_focus.bind(id, help_key))
	button.pressed.connect(on_press)
	SfxFeedback.attach(button, "accept")
	_list.add_child(button)
	_rows_by_id[id] = button
	_row_order.append(id)
	_controls[id] = button
	return button


# ---- texts / values --------------------------------------------------------

func _refresh_texts() -> void:
	_title.text = Locale.t("settings.title")
	_back_button.text = Locale.t("common.back")
	for id: String in _rows_by_id:
		var node: Control = _rows_by_id[id]
		if node is ChoiceRow:
			continue
		var button := node as Button
		match id:
			"core_options": button.text = Locale.t("settings.core_options")
			"controller_mapping": button.text = Locale.t("settings.controller_mapping")
			"shaders": button.text = Locale.t("settings.shaders")
			"add_games": button.text = Locale.t("home.add_games")
			"manage_games": button.text = Locale.t("settings.manage_games")
			"export_library": button.text = Locale.t("settings.export_library")
			"import_library": button.text = Locale.t("settings.import_library")
			"export_saves": button.text = Locale.t("settings.export_saves")
			"import_saves": button.text = Locale.t("settings.import_saves")
			"install": button.text = Locale.t("settings.install_app") if not (_bridge.is_available() and _bridge.is_standalone()) else Locale.t("settings.installed")
			"update": button.text = Locale.t("settings.update_app")
			"about": button.text = Locale.t("settings.about")
	_refresh_install_visibility()
	_refresh_help()


func _refresh_install_visibility() -> void:
	var install_button: Button = _rows_by_id.get("install", null)
	var update_button: Button = _rows_by_id.get("update", null)
	if update_button != null:
		update_button.visible = JsEnv.pwa_needs_update()
	if install_button != null:
		install_button.visible = not (_bridge.is_available() and _bridge.is_standalone())


func _refresh_values() -> void:
	var lang_row: ChoiceRow = _rows_by_id["language"]
	lang_row.configure("settings.language", [
		{ "value": "en", "text": "English" },
		{ "value": "es_MX", "text": "Español (México)" },
	], Locale.current_locale)
	var aspect_row: ChoiceRow = _rows_by_id["aspect_mode"]
	aspect_row.configure("settings.aspect_mode", [
		{ "value": "core", "text": Locale.t("settings.aspect_core") },
		{ "value": "raw", "text": Locale.t("settings.aspect_raw") },
		{ "value": "4:3", "text": "4:3" },
		{ "value": "16:9", "text": "16:9" },
	], Config.get_aspect_mode())
	var sound_row: ChoiceRow = _rows_by_id["ui_sound"]
	sound_row.configure("settings.ui_sound", [
		{ "value": "off", "text": Locale.t("common.off") },
		{ "value": "low", "text": Locale.t("settings.sound_low") },
		{ "value": "medium", "text": Locale.t("settings.sound_medium") },
		{ "value": "high", "text": Locale.t("settings.sound_high") },
	], Config.get_ui_sound())
	var fx_row: ChoiceRow = _rows_by_id["ui_effects"]
	fx_row.configure("settings.ui_effects", _on_off_options(), Config.get_ui_effects())
	var touch_row: ChoiceRow = _rows_by_id["touch_controls"]
	touch_row.configure("settings.touch_controls", [
		{ "value": "auto", "text": Locale.t("settings.touch_auto") },
		{ "value": "on", "text": Locale.t("common.on") },
		{ "value": "off", "text": Locale.t("common.off") },
	], Config.get_touch_controls())
	var opacity_row: ChoiceRow = _rows_by_id["touch_opacity"]
	var opacity_options: Array = []
	for step: int in TOUCH_OPACITY_STEPS:
		opacity_options.append({ "value": step, "text": "%d%%" % step })
	opacity_row.configure("settings.touch_opacity", opacity_options, Config.get_touch_opacity())
	var scale_row: ChoiceRow = _rows_by_id["touch_scale"]
	var scale_options: Array = []
	for step: int in TOUCH_SCALE_STEPS:
		scale_options.append({ "value": step, "text": "%d%%" % step })
	scale_row.configure("settings.touch_scale", scale_options, Config.get_touch_scale())
	var haptics_row: ChoiceRow = _rows_by_id["touch_haptics"]
	haptics_row.configure("settings.touch_haptics", _on_off_options(), Config.get_touch_haptics())
	var guard_row: ChoiceRow = _rows_by_id["flash_guard"]
	guard_row.configure("settings.flash_guard", [
		{ "value": "off", "text": Locale.t("shader.guard_off") },
		{ "value": "standard", "text": Locale.t("shader.guard_standard") },
		{ "value": "strong", "text": Locale.t("shader.guard_strong") },
	], Config.get_flash_guard_mode())
	var latency_row: ChoiceRow = _rows_by_id["audio_latency"]
	latency_row.configure("settings.audio_latency", [
		{ "value": "sync", "text": Locale.t("settings.audio_latency_sync") },
		{ "value": "balanced", "text": Locale.t("settings.audio_latency_balanced") },
		{ "value": "low_latency", "text": Locale.t("settings.audio_latency_low") },
	], Config.get_audio_latency_mode())
	var resume_row: ChoiceRow = _rows_by_id["quick_resume"]
	resume_row.configure("settings.quick_resume", _on_off_options(), Config.get_quick_resume())
	var rewind_row: ChoiceRow = _rows_by_id["rewind_enabled"]
	rewind_row.configure("settings.rewind", _on_off_options(), Config.get_rewind_enabled())
	var interval_row: ChoiceRow = _rows_by_id["rewind_interval"]
	var interval_options: Array = []
	for frames: int in Config.REWIND_INTERVALS:
		interval_options.append({ "value": frames, "text": Locale.t("settings.rewind_interval_v", [frames]) })
	interval_row.configure("settings.rewind_interval", interval_options, Config.get_rewind_interval_frames())
	var memory_row: ChoiceRow = _rows_by_id["rewind_memory"]
	var memory_options: Array = []
	for megabytes: int in Config.REWIND_BUDGETS_MB:
		memory_options.append({ "value": megabytes, "text": Locale.t("settings.rewind_memory_v", [megabytes]) })
	memory_row.configure("settings.rewind_memory", memory_options, Config.get_rewind_budget_mb())


func _on_off_options() -> Array:
	return [
		{ "value": true, "text": Locale.t("common.on") },
		{ "value": false, "text": Locale.t("common.off") },
	]


func _on_choice_changed(value: Variant, id: String) -> void:
	match id:
		"language":
			Locale.set_locale(str(value))
		"aspect_mode":
			Config.set_aspect_mode(str(value))
		"ui_sound":
			Config.set_ui_sound(str(value))
		"ui_effects":
			Config.set_ui_effects(bool(value))
		"touch_controls":
			Config.set_touch_controls(str(value))
		"touch_opacity":
			Config.set_touch_opacity(int(value))
		"touch_scale":
			Config.set_touch_scale(int(value))
		"touch_haptics":
			Config.set_touch_haptics(bool(value))
		"flash_guard":
			Config.set_flash_guard_mode(str(value))
		"audio_latency":
			Config.set_audio_latency_mode(str(value))
		"quick_resume":
			Config.set_quick_resume(bool(value))
		"rewind_enabled":
			Config.set_rewind_enabled(bool(value))
		"rewind_interval":
			Config.set_rewind_interval_frames(int(value))
		"rewind_memory":
			Config.set_rewind_budget_mb(int(value))
	Sfx.play("toggle")


func _on_config_changed(key: String) -> void:
	if key in [
		"locale", "aspect_mode", "ui_sound", "ui_effects", "touch_controls",
		"touch_opacity", "touch_scale", "touch_haptics", "flash_guard",
		"audio_latency_mode", "quick_resume", "rewind_enabled",
		"rewind_interval_frames", "rewind_budget_mb",
	]:
		_refresh_values()


# ---- focus / state ---------------------------------------------------------

func _on_row_focus(id: String, help_key: String) -> void:
	_last_help_key = help_key
	_refresh_help()


var _last_help_key := ""


func _refresh_help() -> void:
	if _help_label == null:
		return
	var raw := ""
	if not _status_key.is_empty() and Time.get_ticks_msec() < _status_until_ms:
		raw = Locale.t(_status_key, _status_args)
		_help_label.add_theme_color_override("font_color", MimiPalette.ACCENT)
	else:
		_help_label.add_theme_color_override("font_color", MimiPalette.MIST)
		raw = "" if _last_help_key.is_empty() else Locale.t(_last_help_key)
	_help_label.clip_text = _help_single_line
	if _help_single_line or raw.is_empty():
		_help_label.text = raw
		Ui.request_redraw()
		return
	var wrapped := TextFit.wrap_text(raw, _help_width, MimiThemeFactory.SMALL_FONT_SIZE)
	var lines := wrapped.split("\n")
	if lines.size() > 2:
		_help_label.text = lines[0] + "\n" + lines[1]
	else:
		_help_label.text = wrapped
	Ui.request_redraw()


func _set_status(key: String, args: Array = [], duration_ms: int = 2600) -> void:
	_status_key = key
	_status_args = args
	_status_until_ms = Time.get_ticks_msec() + duration_ms
	_refresh_help()
	get_tree().create_timer(float(duration_ms) / 1000.0).timeout.connect(_refresh_help)


func _restore_or_focus() -> void:
	var focus_id := str(restore_state.get("focus_id", "language"))
	var node: Control = _controls.get(focus_id, null)
	if node == null and not _row_order.is_empty():
		focus_id = _row_order[0]
		node = _controls.get(focus_id, null)
	if node != null and is_instance_valid(node) and node.is_visible_in_tree():
		node.grab_focus()
	else:
		_back_button.grab_focus()
	_scroll.scroll_vertical = int(restore_state.get("scroll", 0))


func get_settings_state() -> Dictionary:
	var focus_id := ""
	var focus := get_viewport().gui_get_focus_owner()
	if focus != null:
		for id: String in _controls:
			if _controls[id] == focus:
				focus_id = id
				break
	return {
		"focus_id": focus_id if not focus_id.is_empty() else "language",
		"scroll": _scroll.scroll_vertical if _scroll != null else 0,
	}


func request_back() -> bool:
	if OptionPickerSheet.has_active():
		OptionPickerSheet.close_active()
		return true
	if _confirm != null and _confirm.visible:
		_confirm.cancel()
		return true
	if _backup_import_pending:
		_backup_import_pending = false
		if _backup_service != null:
			_backup_service.discard_import()
		_set_status("settings.import_cancelled")
		return true
	if _shader_panel != null and _shader_panel.visible:
		_shader_panel.handle_input(_back_event())
		return true
	if _manage_overlay != null and _manage_overlay.visible:
		_close_overlay(_manage_overlay)
		return true
	if _about_overlay != null and _about_overlay.visible:
		_close_overlay(_about_overlay)
		return true
	_on_back_pressed()
	return true


func _back_event() -> InputEventAction:
	var ev := InputEventAction.new()
	ev.action = "mimi_back"
	ev.pressed = true
	return ev


func _unhandled_input(event: InputEvent) -> void:
	if _confirm != null and _confirm.visible:
		if _confirm.handle_input(event):
			get_viewport().set_input_as_handled()
		return
	if _shader_panel != null and _shader_panel.visible:
		if _shader_panel.handle_input(event):
			get_viewport().set_input_as_handled()
		return
	if _manage_overlay != null and _manage_overlay.visible:
		if event.is_action_pressed("mimi_back"):
			_close_overlay(_manage_overlay)
			get_viewport().set_input_as_handled()
		elif event.is_action_pressed("ui_down") or event.is_action_pressed("mimi_down"):
			_move_manage_focus(1)
			get_viewport().set_input_as_handled()
		elif event.is_action_pressed("ui_up") or event.is_action_pressed("mimi_up"):
			_move_manage_focus(-1)
			get_viewport().set_input_as_handled()
		elif event.is_action_pressed("ui_accept") or event.is_action_pressed("mimi_accept"):
			# Let the focused list/close button handle accept itself, but stop
			# the event from leaking into hidden Settings rows behind us.
			var focused := get_viewport().gui_get_focus_owner()
			if focused == null or not _is_inside_manage(focused):
				_focus_manage(0)
				get_viewport().set_input_as_handled()
		return
	if _about_overlay != null and _about_overlay.visible:
		if event.is_action_pressed("mimi_back"):
			_close_overlay(_about_overlay)
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("mimi_back"):
		_on_back_pressed()
		get_viewport().set_input_as_handled()


func _on_back_pressed() -> void:
	Sfx.play("back")
	back_requested.emit()


func _on_locale_changed() -> void:
	_refresh_texts()
	_refresh_values()
	_refresh_manage_texts()
	_refresh_about_text()
	_refresh_help()


func _on_library_changed() -> void:
	_refresh_install_visibility()
	if _manage_overlay != null and _manage_overlay.visible and (_confirm == null or not _confirm.visible):
		_rebuild_manage_list()
		if _manage_focus_nodes.size() > 0 and not _is_inside_manage(get_viewport().gui_get_focus_owner()):
			_focus_manage(0)


# ---- row actions -----------------------------------------------------------

func _on_core_options_pressed() -> void:
	core_settings_requested.emit()


func _on_controller_pressed() -> void:
	controller_requested.emit()


func _on_shaders_pressed() -> void:
	_shader_panel.open_default(self)


func _on_shader_panel_closed() -> void:
	_focus_control("shaders")


func _on_shader_profile_changed(profile: Dictionary, guard_mode: String) -> void:
	Config.set_shader_default(profile)
	_set_status("settings.shaders_saved")


func _on_add_games_pressed() -> void:
	var result: Dictionary = Library.start_import()
	if bool(result.get("ok", false)):
		_set_status("home.import_choose")
	else:
		_set_status("home.import_unavailable")


func _on_install_pressed() -> void:
	if _bridge.is_available() and _bridge.is_standalone():
		_set_status("settings.install_installed")
		return
	if _bridge.is_available() and _bridge.can_install():
		_bridge.prompt_install()
		_set_status("settings.install_prompt")
	else:
		_set_status("settings.install_hint")


func _on_update_pressed() -> void:
	if JsEnv.pwa_needs_update():
		JsEnv.pwa_update()
	else:
		_set_status("settings.update_none")


func _on_export_saves_pressed() -> void:
	if _backup_service == null:
		return
	var result: Dictionary = _backup_service.export_all(Library.get_all_games())
	_backup_last_export = result
	if bool(result.get("ok", false)):
		_set_status("settings.export_done", [int(result.get("games_count", 0))], 4200)
		Sfx.play("save")
	else:
		var error := str(result.get("error", "export_failed"))
		if error == "nothing_to_export":
			_set_status("settings.export_none", [], 4200)
		else:
			_set_status("settings.export_failed", [], 4200)
		Sfx.play("error")
	request_ui_redraw()


func _on_import_saves_pressed() -> void:
	if _backup_service == null or _backup_import_pending:
		return
	if _confirm != null and _confirm.visible:
		return
	var result: Dictionary = _backup_service.pick_import()
	if not bool(result.get("ok", false)):
		_set_status("settings.import_invalid", [], 4200)
		Sfx.play("error")
		return
	_backup_import_pending = true
	_backup_import_started_ms = Time.get_ticks_msec()
	_backup_import_plan = {}
	_set_status("settings.import_choose", [], 120000)
	request_ui_redraw()


func _poll_backup_import() -> void:
	if _backup_service == null:
		_backup_import_pending = false
		return
	var status: Dictionary = _backup_service.poll_import()
	if not bool(status.get("ready", false)):
		if Time.get_ticks_msec() - _backup_import_started_ms > 120000:
			_backup_import_pending = false
			_backup_service.discard_import()
			_set_status("settings.import_invalid", [], 4200)
		return
	_backup_import_pending = false
	if not bool(status.get("ok", false)):
		_backup_service.discard_import()
		var error := str(status.get("error", ""))
		if error == "cancelled":
			_set_status("settings.import_cancelled", [], 3600)
		else:
			_set_status("settings.import_invalid", [], 4200)
			Sfx.play("error")
		request_ui_redraw()
		return
	var manifest: Dictionary = status.get("manifest", {})
	if manifest.is_empty():
		_backup_service.discard_import()
		_set_status("settings.import_invalid", [], 4200)
		Sfx.play("error")
		return
	var plan: Dictionary = _backup_service.build_plan(manifest, Library.get_all_games())
	var counts: Dictionary = plan.get("counts", {})
	if int(counts.get("matched_games", 0)) == 0:
		_backup_service.discard_import()
		_set_status("settings.import_no_match", [], 4500)
		Sfx.play("error")
		request_ui_redraw()
		return
	_backup_import_plan = plan
	var body := Locale.t("confirm.import_body", [
		int(counts.get("matched_games", 0)), int(counts.get("unmatched_games", 0)),
		int(counts.get("new_saves", 0)), int(counts.get("replaced_saves", 0)),
		int(counts.get("new_states", 0)), int(counts.get("replaced_states", 0)),
	])
	var return_focus: Control = _controls.get("import_saves", null)
	_pending_confirm = Callable(self, "_apply_backup_import")
	_confirm.ask(Locale.t("confirm.import_title"), body, Locale.t("confirm.import_confirm"), return_focus)
	_confirm.get_cancel_button().grab_focus()
	request_ui_redraw()


func _apply_backup_import() -> void:
	var plan := _backup_import_plan
	_backup_import_plan = {}
	if plan.is_empty() or _backup_service == null:
		return
	var result: Dictionary = _backup_service.apply_plan(plan)
	_backup_last_import = result
	_backup_service.discard_import()
	if bool(result.get("ok", false)):
		_set_status("settings.import_done", [
			int(result.get("games", 0)), int(result.get("saves", 0)), int(result.get("states", 0)),
		], 4800)
		Sfx.play("load")
	else:
		_set_status("settings.import_failed", [], 4500)
		Sfx.play("error")
	_focus_control("import_saves")
	request_ui_redraw()


# ---- library export / import ----------------------------------------------

func _on_export_library_pressed() -> void:
	if _library_service == null or _library_export_pending:
		return
	var result: Dictionary = _library_service.start_export()
	if not bool(result.get("ok", false)):
		_library_last_export = result
		var err := str(result.get("error", "export_failed"))
		if err == "empty_library":
			_set_status("settings.library_export_none", [], 4200)
		else:
			_set_status("settings.library_export_failed", [], 4200)
		Sfx.play("error")
	else:
		_library_export_pending = true
		_library_export_started_ms = Time.get_ticks_msec()
		_set_status("settings.library_export_busy", [], 60000)
	request_ui_redraw()


func _poll_library_export() -> void:
	if _library_service == null:
		_library_export_pending = false
		return
	var status: Dictionary = _library_service.poll_export()
	if not bool(status.get("ready", false)):
		if Time.get_ticks_msec() - _library_export_started_ms > 180000:
			_library_export_pending = false
			_set_status("settings.library_export_failed", [], 4200)
		return
	_library_export_pending = false
	_library_last_export = status
	if bool(status.get("ok", false)):
		_set_status("settings.library_export_done", [int(status.get("games", 0))], 4200)
		Sfx.play("save")
	else:
		var err := str(status.get("error", "export_failed"))
		if err == "empty_library":
			_set_status("settings.library_export_none", [], 4200)
		elif err == "too_large":
			_set_status("settings.library_export_large", [], 4200)
		else:
			_set_status("settings.library_export_failed", [], 4200)
		Sfx.play("error")
	request_ui_redraw()


func _on_import_library_pressed() -> void:
	if _library_service == null or _library_import_pending or _library_commit_pending:
		return
	if _confirm != null and _confirm.visible:
		return
	var result: Dictionary = _library_service.pick_import()
	if not bool(result.get("ok", false)):
		_set_status("settings.library_import_invalid", [], 4200)
		Sfx.play("error")
		return
	_library_import_pending = true
	_library_import_started_ms = Time.get_ticks_msec()
	_library_import_plan = {}
	_set_status("settings.library_import_choose", [], 120000)
	request_ui_redraw()


func _poll_library_import() -> void:
	if _library_service == null:
		_library_import_pending = false
		return
	var status: Dictionary = _library_service.poll_import()
	if not bool(status.get("ready", false)):
		if Time.get_ticks_msec() - _library_import_started_ms > 120000:
			_library_import_pending = false
			_library_service.discard_import()
			_set_status("settings.library_import_invalid", [], 4200)
		return
	_library_import_pending = false
	if not bool(status.get("ok", false)):
		_library_service.discard_import()
		var err := str(status.get("error", ""))
		if err == "cancelled":
			_set_status("settings.library_import_cancelled", [], 3600)
		else:
			_set_status("settings.library_import_invalid", [], 4200)
			Sfx.play("error")
		request_ui_redraw()
		return
	var manifest: Dictionary = status.get("manifest", {})
	if manifest.is_empty():
		_library_service.discard_import()
		_set_status("settings.library_import_invalid", [], 4200)
		Sfx.play("error")
		return
	var plan: Dictionary = _library_service.build_plan(manifest, Library.get_all_games())
	var counts: Dictionary = plan.get("counts", {})
	if int(counts.get("new_games", 0)) == 0:
		_library_service.discard_import()
		_set_status("settings.library_import_duplicates", [], 4500)
		Sfx.play("error")
		request_ui_redraw()
		return
	_library_import_plan = plan
	var new_mb := float(int(counts.get("new_bytes", 0))) / (1024.0 * 1024.0)
	var body := Locale.t("confirm.library_import_body", [
		int(counts.get("new_games", 0)), "%.1f" % new_mb, int(counts.get("duplicate_games", 0)),
	])
	var return_focus: Control = _controls.get("import_library", null)
	_pending_confirm = Callable(self, "_apply_library_import")
	_confirm.ask(Locale.t("confirm.library_import_title"), body, Locale.t("confirm.library_import_confirm"), return_focus)
	_confirm.get_cancel_button().grab_focus()
	request_ui_redraw()


func _apply_library_import() -> void:
	if _library_import_plan.is_empty() or _library_service == null:
		return
	var result: Dictionary = _library_service.start_commit()
	if not bool(result.get("ok", false)):
		_library_service.discard_import()
		_library_import_plan = {}
		_set_status("settings.library_import_failed", [], 4500)
		Sfx.play("error")
		return
	_library_commit_pending = true
	_set_status("settings.library_import_busy", [], 120000)
	request_ui_redraw()


func _poll_library_commit() -> void:
	if _library_service == null:
		_library_commit_pending = false
		return
	var commit: Dictionary = _library_service.poll_commit()
	if not bool(commit.get("done", false)):
		return
	_library_commit_pending = false
	_library_import_plan = {}
	_library_last_import = commit
	_library_service.discard_import()
	if bool(commit.get("ok", false)):
		Library.refresh()
		_set_status("settings.library_import_done", [int(commit.get("added", 0))], 4800)
		Sfx.play("load")
	else:
		_set_status("settings.library_import_failed", [], 4500)
		Sfx.play("error")
	_focus_control("import_library")
	request_ui_redraw()


func _focus_control(id: String) -> void:
	var node: Control = _controls.get(id, null)
	if node != null and is_instance_valid(node) and node.is_visible_in_tree():
		node.grab_focus()


# ---- manage games overlay --------------------------------------------------

func _on_manage_games_pressed() -> void:
	_manage_overlay.visible = true
	(_manage_overlay.get_node("Panel/Column/Header") as Label).text = Locale.t("settings.manage_games")
	_manage_close.text = Locale.t("common.back")
	_refresh_manage_texts()
	_rebuild_manage_list()
	_focus_manage(0)
	request_ui_redraw()


func _is_inside_manage(node: Control) -> bool:
	return node == _manage_close or _manage_focus_nodes.has(node as Button)


func _focus_manage(index: int) -> void:
	if _manage_focus_nodes.is_empty():
		_manage_close.grab_focus()
		return
	var idx := clampi(index, 0, _manage_focus_nodes.size() - 1)
	_manage_focus_nodes[idx].grab_focus()


func _move_manage_focus(delta: int) -> void:
	if _manage_focus_nodes.is_empty():
		return
	var current := get_viewport().gui_get_focus_owner()
	var index := -1
	for i in _manage_focus_nodes.size():
		if _manage_focus_nodes[i] == current:
			index = i
			break
	if index < 0:
		index = 0
	else:
		index = posmod(index + delta, _manage_focus_nodes.size())
	_manage_focus_nodes[index].grab_focus()
	Sfx.play("move")


func _refresh_manage_texts() -> void:
	if _manage_overlay == null:
		return
	(_manage_overlay.get_node("Panel/Column/Header") as Label).text = Locale.t("settings.manage_games")
	_manage_close.text = Locale.t("common.back")
	_refresh_manage_info()


func _refresh_manage_info() -> void:
	if _manage_info == null:
		return
	var info: Dictionary = Library.get_storage_estimate()
	var used_mb := float(int(info.get("usage", 0))) / (1024.0 * 1024.0)
	var quota_mb := float(int(info.get("quota", 0))) / (1024.0 * 1024.0)
	var persisted := bool(info.get("persisted", false))
	var text := ""
	if quota_mb > 0.0:
		text = Locale.t("settings.storage_usage", ["%.1f" % used_mb, "%.0f" % quota_mb])
		if persisted:
			text += " - " + Locale.t("settings.storage_persistent")
	_manage_info.text = text
	_manage_info.visible = not text.is_empty()


func _rebuild_manage_list() -> void:
	if _manage_list == null:
		return
	for child: Node in _manage_list.get_children():
		_manage_list.remove_child(child)
		child.queue_free()
	_manage_focus_nodes.clear()
	var games: Array = Library.get_all_games()
	if games.is_empty():
		var empty := Label.new()
		empty.text = Locale.t("settings.manage_empty")
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty.add_theme_color_override("font_color", MimiPalette.MIST)
		empty.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_manage_list.add_child(empty)
		_manage_focus_nodes.append(_manage_close)
		return
	for raw: Variant in games:
		if not raw is Dictionary:
			continue
		var game: Dictionary = raw
		var button := Button.new()
		button.custom_minimum_size = Vector2(0, ROW_HEIGHT)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.clip_text = true
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		var size_bytes := int(game.get("size", 0))
		var size_text := "%d KB" % maxi(1, roundi(float(size_bytes) / 1024.0)) if size_bytes < 1024 * 1024 else "%.1f MB" % (float(size_bytes) / (1024.0 * 1024.0))
		button.text = "%s (%s) - %s" % [str(game.get("title", "")), str(game.get("system", "")), size_text]
		button.set_meta("game_id", str(game.get("id", "")))
		button.pressed.connect(_on_manage_game_pressed.bind(str(game.get("id", "")), button))
		SfxFeedback.attach(button, "accept")
		_manage_list.add_child(button)
		_manage_focus_nodes.append(button)
	_manage_focus_nodes.append(_manage_close)


func _on_manage_game_pressed(id: String, button: Button) -> void:
	var game: Dictionary = Library.get_game_by_id(id)
	var title := str(game.get("title", "?"))
	_pending_confirm = func() -> void: _delete_game_confirmed(id)
	_confirm.ask(
		Locale.t("confirm.delete_game_title"),
		Locale.t("confirm.delete_game_body", [title]),
		Locale.t("action.delete"),
		button
	)
	_confirm.get_cancel_button().grab_focus()


func _delete_game_confirmed(id: String) -> void:
	Library.delete_game(id)
	_refresh_manage_info()
	_rebuild_manage_list()
	_set_status("settings.game_deleted")
	_focus_manage(0)


func _on_confirm_accepted() -> void:
	var action := _pending_confirm
	_pending_confirm = Callable()
	if action.is_valid():
		action.call()


func _on_confirm_cancelled() -> void:
	_pending_confirm = Callable()
	if not _backup_import_plan.is_empty():
		_backup_import_plan = {}
		if _backup_service != null:
			_backup_service.discard_import()
		_set_status("settings.import_cancelled", [], 3600)
		_focus_control("import_saves")
		request_ui_redraw()
		return
	if not _library_import_plan.is_empty():
		_library_import_plan = {}
		if _library_service != null:
			_library_service.discard_import()
		_set_status("settings.library_import_cancelled", [], 3600)
		_focus_control("import_library")
		request_ui_redraw()
		return
	if _manage_overlay != null and _manage_overlay.visible:
		_focus_manage(0)


# ---- about overlay ---------------------------------------------------------

func _on_about_pressed() -> void:
	_about_overlay.visible = true
	(_about_overlay.get_node("Panel/Column/Header") as Label).text = Locale.t("settings.about")
	_about_close.text = Locale.t("common.close")
	_refresh_about_text()
	_about_close.grab_focus()
	request_ui_redraw()


func _refresh_about_text() -> void:
	if _about_text == null:
		return
	# Manual wrap (Label autowrap in a container inflates the overlay).
	var inner_w := maxf(160.0, Ui.content_rect(10.0).size.x - 48.0)
	_about_text.text = TextFit.wrap_text(Locale.t("settings.about_text"), inner_w, MimiThemeFactory.FONT_SIZE)


func _close_overlay(overlay: Control) -> void:
	if overlay != null:
		overlay.visible = false
	request_ui_redraw()


func request_ui_redraw() -> void:
	Ui.request_redraw()


# ---- misc ------------------------------------------------------------------

func _process(_delta: float) -> void:
	if not _status_key.is_empty() and Time.get_ticks_msec() >= _status_until_ms:
		_status_key = ""
		_refresh_help()
		request_ui_redraw()
	if _backup_import_pending:
		_poll_backup_import()
	if _library_export_pending:
		_poll_library_export()
	if _library_import_pending:
		_poll_library_import()
	if _library_commit_pending:
		_poll_library_commit()


func get_debug_summary() -> Dictionary:
	var focus_id := ""
	var f := get_viewport().gui_get_focus_owner()
	if f != null:
		for id: String in _controls:
			if _controls[id] == f:
				focus_id = id
				break
		if f == _back_button:
			focus_id = "back"
		if _manage_close != null and f == _manage_close:
			focus_id = "manage_close"
		if _manage_list != null:
			for child: Node in _manage_list.get_children():
				if child == f:
					focus_id = "manage_item"
	var row_rects: Array = []
	for id: String in _row_order:
		var node: Variant = _rows_by_id.get(id, null)
		if node is Control and (node as Control).is_visible_in_tree():
			var rect: Rect2 = (node as Control).get_global_rect()
			row_rects.append({ "id": id, "x": rect.position.x, "y": rect.position.y, "w": rect.size.x, "h": rect.size.y })
	var scroll_rect: Rect2 = _scroll.get_global_rect()
	var back_rect: Rect2 = _back_button.get_global_rect()
	var help_rect: Rect2 = _help_label.get_global_rect()
	var picker_state: Dictionary = {}
	if OptionPickerSheet.has_active():
		picker_state = OptionPickerSheet.active_debug()
	return {
		"focus_id": focus_id,
		"row_rects": row_rects,
		"scroll_rect": { "x": scroll_rect.position.x, "y": scroll_rect.position.y, "w": scroll_rect.size.x, "h": scroll_rect.size.y },
		"back_rect": { "x": back_rect.position.x, "y": back_rect.position.y, "w": back_rect.size.x, "h": back_rect.size.y },
		"help_rect": { "x": help_rect.position.x, "y": help_rect.position.y, "w": help_rect.size.x, "h": help_rect.size.y },
		"help_text": _help_label.text,
		"help_single_line": _help_single_line,
		"scroll_vertical": _scroll.scroll_vertical,
		"scroll_max": int(_touch_main.call("_max_scroll")) if _touch_main != null else 0,
		"touch_main": _touch_main.call("get_ui_state") if _touch_main != null else {},
		"picker_open": OptionPickerSheet.has_active(),
		"picker": picker_state if not picker_state.is_empty() else { "open": false },
		"shader_panel": _shader_panel.call("get_touch_debug") if _shader_panel != null and _shader_panel.visible else {},
		"values": {
			"locale": Locale.current_locale,
			"aspect_mode": Config.get_aspect_mode(),
			"ui_sound": Config.get_ui_sound(),
			"ui_effects": Config.get_ui_effects(),
			"touch_controls": Config.get_touch_controls(),
			"touch_opacity": Config.get_touch_opacity(),
			"touch_scale": Config.get_touch_scale(),
			"touch_haptics": Config.get_touch_haptics(),
			"flash_guard": Config.get_flash_guard_mode(),
			"audio_latency_mode": Config.get_audio_latency_mode(),
			"quick_resume": Config.get_quick_resume(),
			"rewind_enabled": Config.get_rewind_enabled(),
			"rewind_interval_frames": Config.get_rewind_interval_frames(),
			"rewind_budget_mb": Config.get_rewind_budget_mb(),
		},
		"backup_import_pending": _backup_import_pending,
		"library_export_pending": _library_export_pending,
		"library_import_pending": _library_import_pending,
		"library_commit_pending": _library_commit_pending,
		"library_plan": _library_import_plan.get("counts", {}) if not _library_import_plan.is_empty() else {},
		"library_last_export": _library_last_export,
		"library_last_import": _library_last_import,
		"backup_plan": _backup_import_plan.get("counts", {}) if not _backup_import_plan.is_empty() else {},
		"backup_last_export": _backup_last_export,
		"backup_last_import": _backup_last_import,
		"confirm_title": _confirm_title_text(),
		"confirm_body": _confirm_body_text(),
		"confirm_actions": _confirm_actions_debug(),
		"manage_scroll_rect": _rect_dict(_manage_scroll),
		"about_scroll_rect": _rect_dict(_about_scroll),
		"manage_scroll_vertical": _manage_scroll.scroll_vertical if _manage_scroll != null else 0,
		"about_scroll_vertical": _about_scroll.scroll_vertical if _about_scroll != null else 0,
		"manage_open": _manage_overlay != null and _manage_overlay.visible,
		"about_open": _about_overlay != null and _about_overlay.visible,
		"confirm_open": _confirm != null and _confirm.visible,
		"shader_open": _shader_panel != null and _shader_panel.visible,
		"manage_items": _manage_list.get_child_count() if _manage_list != null else 0,
		"status_key": _status_key,
		"install_visible": (_rows_by_id.get("install", null) as Button).visible if _rows_by_id.get("install", null) != null else false,
		"update_visible": (_rows_by_id.get("update", null) as Button).visible if _rows_by_id.get("update", null) != null else false,
	}


func _confirm_title_text() -> String:
	if _confirm == null or not _confirm.visible:
		return ""
	var state: Dictionary = _confirm.call("get_ui_state")
	var label: Variant = state.get("title", null)
	return label.text if label is Label else ""


func _confirm_body_text() -> String:
	if _confirm == null or not _confirm.visible:
		return ""
	var state: Dictionary = _confirm.call("get_ui_state")
	var label: Variant = state.get("body", null)
	return label.text if label is Label else ""


func _confirm_actions_debug() -> Dictionary:
	if _confirm == null or not _confirm.visible:
		return {}
	var state: Dictionary = _confirm.call("get_ui_state")
	var out: Dictionary = {}
	var confirm_button: Variant = state.get("confirm_button", null)
	var cancel_button: Variant = state.get("cancel_button", null)
	if confirm_button is Control:
		out["confirm"] = _rect_dict(confirm_button as Control)
	if cancel_button is Control:
		out["cancel"] = _rect_dict(cancel_button as Control)
	return out


func _rect_dict(control: Control) -> Dictionary:
	if control == null or not is_instance_valid(control) or not control.is_visible_in_tree():
		return {}
	var rect := control.get_global_rect()
	return { "x": rect.position.x, "y": rect.position.y, "w": rect.size.x, "h": rect.size.y }


func get_ui_state() -> Dictionary:
	return {
		"title": _title,
		"scroll": _scroll,
		"list": _list,
		"help_label": _help_label,
		"hints": _hints,
		"back_button": _back_button,
		"rows": _rows_by_id,
		"controls": _controls,
		"row_order": _row_order,
		"shader_panel": _shader_panel,
		"confirm": _confirm,
		"manage_overlay": _manage_overlay,
		"about_overlay": _about_overlay,
		"touch_main": _touch_main,
		"touch_manage": _touch_manage,
		"touch_about": _touch_about,
		"status_key": _status_key,
	}
