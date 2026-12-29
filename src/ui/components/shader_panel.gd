extends Control

## In-game shader stack editor. Edits the global default profile or a per-game
## override (scaler, ordered effect stack with parameters, Flash Guard mode).
## Changes persist immediately and emit profile_changed so the running game
## repaints live. All rows are focusable buttons/ChoiceRows for controller,
## keyboard and touch use.

signal closed
signal profile_changed(profile: Dictionary, guard_mode: String)

const ChoiceRow = preload("res://src/ui/components/choice_row.gd")
const ActionHints = preload("res://src/ui/components/action_hints.gd")
const SfxFeedback = preload("res://src/ui/components/sfx_feedback.gd")
const ShaderLibrary = preload("res://src/ui/models/shader_library.gd")
const FlashGuard = preload("res://src/ui/models/flash_guard.gd")
const TextFit = preload("res://src/ui/models/text_fit.gd")
const TouchScroll = preload("res://src/ui/components/touch_scroll.gd")

var _return_focus: Control
var _game_key := ""
var _game_title := ""
var _global_mode := false
var _has_override := false
var _profile: Dictionary = ShaderLibrary.default_profile()
var _guard_override := "inherit"

var _dim: ColorRect
var _panel: PanelContainer
var _column: VBoxContainer
var _title_label: Label
var _game_label: Label
var _scroll: ScrollContainer
var _list: VBoxContainer
var _info_label: Label
var _actions_grid: GridContainer
var _reset_button: Button
var _close_button: Button
var _hints: Label
var _touch_scroll: Control
var _live_layout := false


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build()


func _ready() -> void:
	Locale.locale_changed.connect(_on_locale_changed)
	Ui.changed.connect(_on_ui_changed)


func _on_ui_changed() -> void:
	if _panel != null and _panel.is_inside_tree():
		_apply_layout(_live_layout)


func _build() -> void:
	_dim = ColorRect.new()
	var dim_color := MimiPalette.INK
	dim_color.a = 0.88
	_dim.color = dim_color
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_dim)

	_panel = PanelContainer.new()
	add_child(_panel)

	_column = VBoxContainer.new()
	_column.add_theme_constant_override("separation", 6)
	_panel.add_child(_column)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 6)
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.add_child(header)

	_title_label = Label.new()
	_title_label.add_theme_color_override("font_color", MimiPalette.ACCENT)
	_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(_title_label)
	MimiThemeFactory.style_title(_title_label, MimiThemeFactory.TITLE_FONT_SIZE)

	_game_label = Label.new()
	_game_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_game_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_game_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_game_label.clip_text = true
	_game_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_game_label.add_theme_color_override("font_color", MimiPalette.MIST)
	_game_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	header.add_child(_game_label)

	_scroll = ScrollContainer.new()
	_scroll.custom_minimum_size = Vector2(0, 48)
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.follow_focus = true
	_column.add_child(_scroll)

	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 6)
	_scroll.add_child(_list)

	_info_label = Label.new()
	_info_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_info_label.clip_text = true
	_info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info_label.max_lines_visible = 2
	_info_label.custom_minimum_size = Vector2(0, 30)
	_info_label.add_theme_color_override("font_color", MimiPalette.MIST)
	_info_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	_column.add_child(_info_label)

	_actions_grid = GridContainer.new()
	_actions_grid.columns = 2
	_actions_grid.add_theme_constant_override("h_separation", 6)
	_actions_grid.add_theme_constant_override("v_separation", 6)
	_column.add_child(_actions_grid)

	_reset_button = _make_button("ResetButton")
	_reset_button.pressed.connect(reset_profile)
	_actions_grid.add_child(_reset_button)

	_close_button = _make_button("CloseButton")
	_close_button.pressed.connect(close)
	_actions_grid.add_child(_close_button)

	_hints = ActionHints.new()
	_hints.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hints.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	_hints.set_actions([
		{ "text": "core_options.hint_change", "action": "mimi_accept", "keyboard": "ENTER" },
		{ "text": "core_options.hint_adjust", "controller": "< >", "keyboard": "LEFT/RIGHT" },
		{ "text": "action.back", "action": "mimi_back", "keyboard": "ESC" },
	])
	_column.add_child(_hints)

	_touch_scroll = TouchScroll.new()
	_touch_scroll.name = "TouchScroll"
	add_child(_touch_scroll)
	_touch_scroll.call("setup", _scroll, null, Callable(self, "close"))


func _make_button(node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.custom_minimum_size = Vector2(0, MimiThemeFactory.BUTTON_HEIGHT)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.clip_text = true
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	SfxFeedback.attach(button, "accept")
	return button


func open_override(game_key: String, game_title: String, return_focus: Control = null) -> void:
	_global_mode = false
	_game_key = game_key
	_game_title = game_title
	_return_focus = return_focus if return_focus != null else get_viewport().gui_get_focus_owner()
	var stored := Config.get_shader_profile(game_key)
	_has_override = not stored.is_empty()
	_profile = stored.duplicate(true) if _has_override else Config.get_shader_default().duplicate(true)
	_guard_override = FlashGuard.sanitize_per_game_mode(_profile.get("flash_guard", "inherit"))
	_profile = ShaderLibrary.sanitize_profile(_profile, true)
	visible = true
	_refresh_texts()
	_apply_layout(true)
	_rebuild_rows("")


func open_default(return_focus: Control = null) -> void:
	_global_mode = true
	_game_key = ""
	_game_title = ""
	_return_focus = return_focus if return_focus != null else get_viewport().gui_get_focus_owner()
	_has_override = false
	_profile = Config.get_shader_default().duplicate(true)
	_guard_override = "inherit"
	visible = true
	_refresh_texts()
	_apply_layout(false)
	_rebuild_rows("")


func close() -> void:
	if not visible:
		return
	visible = false
	var target := _return_focus
	_return_focus = null
	if target != null and is_instance_valid(target) and target.is_inside_tree() and target.focus_mode != Control.FOCUS_NONE:
		target.grab_focus()
	closed.emit()


func handle_input(event: InputEvent) -> bool:
	if not visible:
		return false
	if event.is_action_pressed("mimi_back"):
		close()
		return true
	return false


## In-game edits use a bottom sheet so the live game frame stays visible above
## the panel without the pause menu's opaque dim overlay. Settings keeps the
## full-canvas modal.
func _apply_layout(live_preview: bool) -> void:
	_live_layout = live_preview
	_dim.visible = not live_preview
	var content := Ui.content_rect(4.0)
	var portrait := Ui.is_portrait()
	var compact := Ui.is_short() and not portrait
	var width := content.size.x
	var top := content.position.y
	if live_preview:
		# Keep the live game frame visible above the sheet: landscape reserves
		# the top ~40% of the window, portrait leaves the video band (~40%).
		var fraction := 0.42 if portrait else (0.32 if compact else 0.40)
		top = maxf(content.position.y, floorf(Ui.size.y * fraction))
	_panel.position = Vector2(content.position.x, top)
	_panel.size = Vector2(width, maxf(150.0, content.end.y - top))
	_actions_grid.columns = 2 if not portrait else 1
	var btn_h := 44.0 if compact else 48.0
	_reset_button.custom_minimum_size = Vector2(0, btn_h)
	_close_button.custom_minimum_size = Vector2(0, btn_h)
	_scroll.custom_minimum_size = Vector2(0, 44.0 if compact else 56.0)
	_info_label.custom_minimum_size = Vector2(0, 20.0 if compact else 30.0)
	_hints.visible = not compact and not Ui.is_narrow()
	_column.add_theme_constant_override("separation", 4 if compact else 6)
	_list.add_theme_constant_override("separation", 4 if compact else 6)
	# Fit footer button labels to their cell at 12px, falling back to 10px.
	var inner_w := width - 16.0
	var cell_w := (inner_w - 6.0) * 0.5 if _actions_grid.columns == 2 else inner_w
	for button: Button in [_reset_button, _close_button]:
		var font_size := MimiThemeFactory.FONT_SIZE
		if float(button.text.length()) * float(font_size) > cell_w - 20.0:
			font_size = MimiThemeFactory.SMALL_FONT_SIZE
		if float(button.text.length()) * float(font_size) > cell_w - 20.0:
			font_size = 10
		button.add_theme_font_size_override("font_size", font_size)


func _refresh_texts() -> void:
	_title_label.text = Locale.t("shader.default_title") if _global_mode else Locale.t("shader.title")
	_game_label.text = Locale.t("shader.default_profile") if _global_mode else _game_title
	_reset_button.text = Locale.t("shader.use_default")
	_reset_button.visible = not _global_mode
	_close_button.text = Locale.t("common.close")


func _on_locale_changed() -> void:
	if not visible:
		return
	_refresh_texts()
	_rebuild_rows("")


func _effective_guard_mode() -> String:
	if _global_mode:
		return Config.get_flash_guard_mode()
	if not _has_override or _guard_override == "inherit":
		return Config.get_flash_guard_mode()
	return _guard_override


func _commit(focus_id: String = "") -> void:
	if _global_mode:
		_profile.erase("flash_guard")
		Config.set_shader_default(_profile)
		_profile = Config.get_shader_default()
	else:
		if not _has_override:
			_has_override = true
		_profile["flash_guard"] = _guard_override
		Config.set_shader_profile(_game_key, _profile)
		_profile = ShaderLibrary.sanitize_profile(Config.get_shader_profile(_game_key), true)
	profile_changed.emit(_profile, _effective_guard_mode())
	_refresh_texts()
	_rebuild_rows(focus_id)


func _scaler_options() -> Array:
	var options: Array = []
	for entry: Dictionary in ShaderLibrary.SCALERS:
		options.append({ "value": str(entry["id"]), "text_key": str(entry["label_key"]) })
	return options


func _available_effect_options() -> Array:
	var options: Array = [{ "value": "", "text_key": "shader.add_effect" }]
	var present := {}
	for entry: Dictionary in _profile.get("effects", []):
		present[str(entry["id"])] = true
	for entry: Dictionary in ShaderLibrary.EFFECTS:
		if not present.has(str(entry["id"])):
			options.append({ "value": str(entry["id"]), "text_key": str(entry["label_key"]) })
	return options


func _param_options(param: Dictionary) -> Array:
	var options: Array = []
	for choice: Variant in param["choices"]:
		options.append({ "value": str(choice), "text": _format_number(str(choice)) })
	return options


func _format_number(value: String) -> String:
	if value.contains("."):
		var trimmed := value.rstrip("0").trim_suffix(".")
		return trimmed
	return value


func _rebuild_rows(focus_id: String) -> void:
	if _list == null or not visible:
		return
	for child: Node in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	_scroll.scroll_vertical = 0
	var compact := Ui.is_short() and not Ui.is_portrait()
	var row_h := 52.0 if compact else 56.0
	var scaler: Dictionary = _profile["scaler"]
	var scaler_row := ChoiceRow.new()
	scaler_row.custom_minimum_size = Vector2(0, row_h)
	scaler_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scaler_row.configure("shader.scaler", _scaler_options(), str(scaler["id"]))
	scaler_row.selection_changed.connect(apply_scaler)
	_list.add_child(scaler_row)
	if focus_id == "scaler":
		scaler_row.call_deferred("grab_focus")

	var scaler_id := str(scaler["id"])
	var scaler_def := ShaderLibrary.scaler_by_id(scaler_id)
	for raw_param: Variant in scaler_def.get("params", []):
		var param: Dictionary = raw_param
		var row := ChoiceRow.new()
		row.custom_minimum_size = Vector2(0, row_h)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.configure("shader.param_" + str(param["key"]), _param_options(param), str((scaler["params"] as Dictionary).get(str(param["key"]), param["default"])))
		row.selection_changed.connect(_on_scaler_param_changed.bind(str(param["key"])))
		_list.add_child(row)
		if focus_id == "scaler_param_" + str(param["key"]):
			row.call_deferred("grab_focus")

	var effects: Array = _profile.get("effects", [])
	if scaler_id != "none":
		for index in effects.size():
			var effect: Dictionary = effects[index]
			var effect_id := str(effect["id"])
			var definition := ShaderLibrary.effect_by_id(effect_id)
			var box := VBoxContainer.new()
			box.add_theme_constant_override("separation", 4)
			box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			box.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_list.add_child(box)
			var toggle := Button.new()
			toggle.custom_minimum_size = Vector2(0, row_h)
			toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			toggle.clip_text = true
			toggle.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
			toggle.text = "%s: %s" % [Locale.t(str(definition["label_key"])), Locale.t("shader.effect_on" if bool(effect.get("enabled", true)) else "shader.effect_off")]
			toggle.pressed.connect(toggle_effect.bind(index))
			SfxFeedback.attach(toggle, "toggle")
			box.add_child(toggle)
			var tools := HBoxContainer.new()
			tools.add_theme_constant_override("separation", 4)
			box.add_child(tools)
			var up := _small_button(Locale.t("shader.move_up"), compact)
			up.disabled = index == 0
			up.pressed.connect(move_effect.bind(index, -1))
			tools.add_child(up)
			var down := _small_button(Locale.t("shader.move_down"), compact)
			down.disabled = index == effects.size() - 1
			down.pressed.connect(move_effect.bind(index, 1))
			tools.add_child(down)
			var remove := _small_button(Locale.t("shader.remove"), compact)
			remove.pressed.connect(remove_effect.bind(index))
			tools.add_child(remove)
			if focus_id == "effect_" + str(index):
				toggle.call_deferred("grab_focus")
			for raw_param: Variant in definition.get("params", []):
				var param: Dictionary = raw_param
				var param_row := ChoiceRow.new()
				param_row.custom_minimum_size = Vector2(0, row_h)
				param_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				param_row.configure("shader.param_" + str(param["key"]), _param_options(param), str((effect["params"] as Dictionary).get(str(param["key"]), param["default"])))
				param_row.selection_changed.connect(set_effect_param.bind(index, str(param["key"])))
				_list.add_child(param_row)
				if focus_id == "effect_%d_param_%s" % [index, str(param["key"])]:
					param_row.call_deferred("grab_focus")

		var add_row := ChoiceRow.new()
		add_row.custom_minimum_size = Vector2(0, row_h)
		add_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_row.configure("shader.effects", _available_effect_options(), "")
		add_row.selection_changed.connect(add_effect)
		_list.add_child(add_row)
		if focus_id == "add":
			add_row.call_deferred("grab_focus")

	if not _global_mode:
		var guard_row := ChoiceRow.new()
		guard_row.custom_minimum_size = Vector2(0, row_h)
		guard_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		guard_row.configure("shader.flash_guard", [
			{ "value": "inherit", "text_key": "shader.guard_inherit" },
			{ "value": "off", "text_key": "shader.guard_off" },
			{ "value": "standard", "text_key": "shader.guard_standard" },
			{ "value": "strong", "text_key": "shader.guard_strong" },
		], _guard_override)
		guard_row.selection_changed.connect(set_guard_override)
		_list.add_child(guard_row)
		if focus_id == "guard":
			guard_row.call_deferred("grab_focus")

	if focus_id.is_empty() and scaler_row != null:
		scaler_row.call_deferred("grab_focus")
	_update_info()


func _small_button(text: String, compact: bool = false) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 44.0 if compact else 48.0)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.clip_text = true
	button.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	SfxFeedback.attach(button, "toggle")
	return button


func _update_info() -> void:
	var scaler_id := str((_profile["scaler"] as Dictionary).get("id", "nearest"))
	var definition := ShaderLibrary.scaler_by_id(scaler_id)
	var base := Locale.t(str(definition.get("info_key", "shader.info_nearest")))
	_info_label.text = base


func apply_scaler(value: Variant) -> void:
	var id := str(value)
	if ShaderLibrary.scaler_by_id(id).is_empty():
		return
	_profile["scaler"] = { "id": id, "params": {} }
	if id == "none":
		_profile["effects"] = []
	_commit("scaler")


func _on_scaler_param_changed(value: Variant, param_key: String) -> void:
	(_profile["scaler"]["params"] as Dictionary)[param_key] = str(value)
	_commit("scaler_param_" + param_key)


func add_effect(value: Variant) -> void:
	var id := str(value)
	var definition := ShaderLibrary.effect_by_id(id)
	if definition.is_empty():
		return
	if str((_profile["scaler"] as Dictionary).get("id", "nearest")) == "none":
		return
	var effects: Array = _profile["effects"]
	if effects.size() >= ShaderLibrary.MAX_EFFECTS:
		Sfx.play("error")
		_rebuild_rows("add")
		return
	var params := {}
	for raw_param: Variant in definition.get("params", []):
		params[str((raw_param as Dictionary)["key"])] = str((raw_param as Dictionary)["default"])
	effects.append({ "id": id, "enabled": true, "params": params })
	Sfx.play("accept")
	_commit("effect_" + str(effects.size() - 1))


func toggle_effect(index: int) -> void:
	var effects: Array = _profile["effects"]
	if index < 0 or index >= effects.size():
		return
	(effects[index] as Dictionary)["enabled"] = not bool((effects[index] as Dictionary).get("enabled", true))
	_commit("effect_" + str(index))


func move_effect(index: int, direction: int) -> void:
	var effects: Array = _profile["effects"]
	var target := index + direction
	if index < 0 or index >= effects.size() or target < 0 or target >= effects.size():
		return
	var item: Variant = effects[index]
	effects[index] = effects[target]
	effects[target] = item
	_commit("effect_" + str(target))


func remove_effect(index: int) -> void:
	var effects: Array = _profile["effects"]
	if index < 0 or index >= effects.size():
		return
	effects.remove_at(index)
	_commit("add")


func set_effect_param(value: Variant, index: int, param_key: String) -> void:
	var effects: Array = _profile["effects"]
	if index < 0 or index >= effects.size():
		return
	((effects[index] as Dictionary)["params"] as Dictionary)[param_key] = str(value)
	_commit("effect_%d_param_%s" % [index, param_key])


func set_guard_override(value: Variant) -> void:
	_guard_override = FlashGuard.sanitize_per_game_mode(str(value))
	_commit("guard")


func reset_profile() -> void:
	if _global_mode:
		_profile = ShaderLibrary.default_profile()
		Config.set_shader_default(_profile)
		profile_changed.emit(_profile, Config.get_flash_guard_mode())
	else:
		_has_override = false
		Config.set_shader_profile(_game_key, {})
		_profile = Config.get_shader_default().duplicate(true)
		_guard_override = "inherit"
		profile_changed.emit(_profile, Config.get_flash_guard_mode())
	Sfx.play("reset")
	_refresh_texts()
	_rebuild_rows("scaler")


## Debug helper for phone/E2E scripts: row id of the focused shader row, if any.
func get_focus_id_for_debug() -> String:
	if _list == null or not is_visible_in_tree():
		return ""
	var owner: Control = get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if owner == null:
		return ""
	if not _list.is_ancestor_of(owner):
		return "button:" + str(owner.name)
	for child: Node in _list.get_children():
		if child == owner or child.is_ancestor_of(owner):
			return "row:" + str(_list.get_children().find(child))
	return ""


## Public read-only snapshot used by automated UI tests instead of reaching
## into private fields directly.
func get_touch_debug() -> Dictionary:
	var rows: Array = []
	if _list != null:
		for child: Node in _list.get_children():
			var target: Control = child as Control
			if child is VBoxContainer and child.get_child_count() > 0:
				target = child.get_child(0) as Control
			if target != null and target.is_visible_in_tree():
				var r := target.get_global_rect()
				rows.append({ "x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y })
	return {
		"panel_rect": _rect_dict(_panel),
		"scroll_rect": _rect_dict(_scroll),
		"rows": rows,
		"touch": _touch_scroll.call("get_ui_state") if _touch_scroll != null else {},
		"scroll_vertical": _scroll.scroll_vertical if _scroll != null else 0,
	}


func _rect_dict(control: Control) -> Dictionary:
	if control == null or not is_instance_valid(control) or not control.is_visible_in_tree():
		return {}
	var rect := control.get_global_rect()
	return { "x": rect.position.x, "y": rect.position.y, "w": rect.size.x, "h": rect.size.y }


func get_ui_state() -> Dictionary:
	return {
		"return_focus": _return_focus,
		"game_key": _game_key,
		"game_title": _game_title,
		"global_mode": _global_mode,
		"has_override": _has_override,
		"profile": _profile,
		"guard_override": _guard_override,
		"dim": _dim,
		"panel": _panel,
		"title_label": _title_label,
		"game_label": _game_label,
		"scroll": _scroll,
		"list": _list,
		"info_label": _info_label,
		"reset_button": _reset_button,
		"close_button": _close_button,
		"touch_scroll": _touch_scroll,
	}
