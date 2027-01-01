extends Control

## Visual save-state gallery: four focusable/tappable slots with thumbnails
## and metadata, a visible action bar (Load/Save, Overwrite, Delete, Back)
## plus the classic X/Y/B shortcuts. The player root routes unhandled input.

signal closed
signal state_loaded

const CardButton = preload("res://src/ui/components/card_button.gd")
const ActionHints = preload("res://src/ui/components/action_hints.gd")
const ConfirmModal = preload("res://src/ui/components/confirm_modal.gd")
const Storage = preload("res://src/core/storage.gd")
const SLOT_COUNT := 4

var _host: WebHost
var _store: RefCounted
var _thumb_provider: Callable
var _playtime_provider: Callable
var _pending_slot := -1
var _pending_started_ms := 0
const PENDING_SAVE_TIMEOUT_MS := 6000

var _title: Label
var _grid: GridContainer
var _status_label: Label
var _action_bar: GridContainer
var _primary_button: Button
var _overwrite_button: Button
var _delete_button: Button
var _back_button: Button
var _hints: Label
var _slot_cards: Array[Button] = []
var _slot_labels: Array[Label] = []
var _selected_slot := 0
var _status_key := ""
var _status_args: Array = []
var _confirm: Control
var _pending_confirm: Callable
var _current_slot := 0


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build()
	_confirm = ConfirmModal.new()
	_confirm.name = "ConfirmModal"
	add_child(_confirm)
	_confirm.confirmed.connect(_on_confirm_accepted)
	_confirm.cancelled.connect(_on_confirm_cancelled)


func _ready() -> void:
	Locale.locale_changed.connect(_on_locale_changed)
	Ui.changed.connect(_apply_layout)
	_apply_layout()


func open(p_host: WebHost, p_store: RefCounted, thumb_provider: Callable, playtime_provider: Callable, _return_focus: Control = null) -> void:
	_host = p_host
	_store = p_store
	_thumb_provider = thumb_provider
	_playtime_provider = playtime_provider
	_selected_slot = 0
	_status_key = ""
	_status_args = []
	_status_label.text = ""
	_apply_layout()
	visible = true
	_refresh_title()
	_refresh_slots()
	_focus_slot(0)


func close(emit_signal: bool = true) -> void:
	if not visible:
		return
	if _confirm != null and _confirm.visible:
		_confirm.cancel()
	visible = false
	_pending_confirm = Callable()
	if emit_signal:
		closed.emit()


func handle_input(event: InputEvent) -> bool:
	if not visible:
		return false
	if _confirm != null and _confirm.visible:
		if _confirm.handle_input(event):
			return true
		return false
	if event.is_action_pressed("mimi_x"):
		_on_overwrite_pressed()
		return true
	if event.is_action_pressed("mimi_y"):
		_on_delete_pressed()
		return true
	if event.is_action_pressed("mimi_back"):
		close()
		return true
	return false


func _build() -> void:
	var dim := ColorRect.new()
	dim.color = MimiPalette.INK
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	_title = Label.new()
	MimiThemeFactory.style_title(_title, MimiThemeFactory.TITLE_FONT_SIZE)
	_title.clip_text = true
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title.add_theme_color_override("font_color", MimiPalette.ACCENT)
	add_child(_title)

	_grid = GridContainer.new()
	_grid.columns = 2
	_grid.add_theme_constant_override("h_separation", 8)
	_grid.add_theme_constant_override("v_separation", 8)
	add_child(_grid)

	_status_label = Label.new()
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_status_label.add_theme_color_override("font_color", MimiPalette.MIST)
	_status_label.clip_text = true
	_status_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	add_child(_status_label)

	_action_bar = GridContainer.new()
	_action_bar.columns = 4
	_action_bar.add_theme_constant_override("h_separation", 6)
	_action_bar.add_theme_constant_override("v_separation", 6)
	add_child(_action_bar)

	_primary_button = _make_action_button()
	_primary_button.pressed.connect(_on_primary_pressed)
	_action_bar.add_child(_primary_button)

	_overwrite_button = _make_action_button()
	_overwrite_button.pressed.connect(_on_overwrite_pressed)
	_action_bar.add_child(_overwrite_button)

	_delete_button = _make_action_button()
	_delete_button.pressed.connect(_on_delete_pressed)
	_action_bar.add_child(_delete_button)

	_back_button = _make_action_button()
	_back_button.pressed.connect(func() -> void: close())
	_action_bar.add_child(_back_button)

	_hints = ActionHints.new()
	add_child(_hints)


func _make_action_button() -> Button:
	var button := Button.new()
	button.custom_minimum_size = Vector2(0, MimiThemeFactory.BUTTON_HEIGHT)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	button.clip_text = true
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return button


## Responsive layout: 4 cards across in landscape, 2x2 grid in portrait;
## action buttons in 4 columns (landscape) or 2x2 (portrait), all >= 48px.
func _apply_layout() -> void:
	if _title == null:
		return
	var content := Ui.content_rect(8.0)
	var portrait := Ui.is_portrait()
	var compact := Ui.is_short() and not portrait
	var title_h := 22.0
	_title.position = Vector2(content.position.x + 2.0, content.position.y)
	_title.size = Vector2(content.size.x - 4.0, title_h)
	_hints.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	var hints_h := 34.0 if portrait else (16.0 if compact else 18.0)
	if compact:
		hints_h = 0.0
	_hints.visible = hints_h > 0.0
	_hints.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if portrait else TextServer.AUTOWRAP_OFF
	_hints.position = Vector2(content.position.x + 2.0, content.end.y - hints_h)
	_hints.size = Vector2(content.size.x - 4.0, maxf(1.0, hints_h))
	var btn_h := 44.0 if compact else 48.0
	var action_rows := 2 if portrait else 1
	_action_bar.columns = 2 if portrait else 4
	var actions_h := float(action_rows) * btn_h + float(action_rows - 1) * 6.0
	var actions_y := _hints.position.y - (4.0 if compact else 6.0) - actions_h
	_action_bar.position = Vector2(content.position.x + 2.0, actions_y)
	_action_bar.size = Vector2(content.size.x - 4.0, actions_h)
	for button: Button in [_primary_button, _overwrite_button, _delete_button, _back_button]:
		button.custom_minimum_size = Vector2(0, btn_h)
	var status_h := 18.0 if compact else 22.0
	_status_label.position = Vector2(content.position.x + 2.0, actions_y - 4.0 - status_h)
	_status_label.size = Vector2(content.size.x - 4.0, status_h)
	var grid_y := _title.position.y + title_h + 6.0
	_grid.columns = 2 if portrait else 4
	_grid.position = Vector2(content.position.x + 2.0, grid_y)
	_grid.size = Vector2(content.size.x - 4.0, maxf(90.0, _status_label.position.y - 6.0 - grid_y))
	for card: Variant in _slot_cards:
		if card is Control and is_instance_valid(card):
			var c := card as Control
			c.custom_minimum_size = Vector2(0, 88.0)
			c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			c.size_flags_vertical = Control.SIZE_EXPAND_FILL


func _refresh_title() -> void:
	if _store == null:
		return
	_title.text = Locale.t("player.gallery_title", [_store.stem])


func _refresh_slots() -> void:
	if _store == null:
		return
	_clear_grid()
	_slot_cards.clear()
	_slot_labels.clear()
	for slot in SLOT_COUNT:
		var card := CardButton.new()
		card.focus_mode = Control.FOCUS_ALL
		card.custom_minimum_size = Vector2(0, 88.0)
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.size_flags_vertical = Control.SIZE_EXPAND_FILL
		card.selected = slot == _selected_slot
		card.set_caption("")
		card.get_caption_label().visible = false
		card.pressed.connect(_on_slot_activated.bind(slot))
		card.focus_entered.connect(_on_slot_focused.bind(slot))
		_grid.add_child(card)

		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", 4)
		card.add_custom_content(column)
		column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		column.offset_left = 6
		column.offset_top = 6
		column.offset_right = -6
		column.offset_bottom = -6

		var thumb := TextureRect.new()
		thumb.custom_minimum_size = Vector2(0, 40)
		thumb.size_flags_vertical = Control.SIZE_EXPAND_FILL
		thumb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		thumb.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_child(thumb)

		var info := Label.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info.custom_minimum_size = Vector2(0, 34)
		info.mouse_filter = Control.MOUSE_FILTER_IGNORE
		info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		info.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		info.clip_text = true
		info.max_lines_visible = 3
		info.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
		column.add_child(info)

		var exists: bool = _store.has_slot(slot)
		if exists:
			var thumb_path: String = _store.thumb_read_path(slot)
			if FileAccess.file_exists(thumb_path):
				var image := Image.load_from_file(thumb_path)
				if image != null and not image.is_empty():
					thumb.texture = ImageTexture.create_from_image(image)
			info.text = Locale.t("player.slot_meta", [slot + 1, _store.format_meta(_store.get_meta_entry(slot))])
			info.add_theme_color_override("font_color", MimiPalette.PAPER)
		else:
			info.text = Locale.t("player.slot_empty_meta", [slot + 1])
			info.add_theme_color_override("font_color", MimiPalette.MIST)
		_slot_cards.append(card)
		_slot_labels.append(info)
	_refresh_action_texts()
	_refresh_hints()
	Ui.request_redraw()


func _clear_grid() -> void:
	for child: Node in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()


func _on_slot_focused(slot: int) -> void:
	_set_selected_slot(slot)


func _set_selected_slot(slot: int) -> void:
	_selected_slot = clampi(slot, 0, SLOT_COUNT - 1)
	for index in _slot_cards.size():
		if is_instance_valid(_slot_cards[index]):
			_slot_cards[index].selected = index == _selected_slot
	_refresh_action_texts()
	_refresh_hints()


func _focus_slot(slot: int) -> void:
	_set_selected_slot(slot)
	if slot >= 0 and slot < _slot_cards.size() and is_instance_valid(_slot_cards[slot]):
		_slot_cards[slot].grab_focus()


func _refresh_action_texts() -> void:
	if _primary_button == null or _store == null:
		return
	var exists := false
	if _store != null:
		exists = _store.has_slot(_selected_slot)
	_primary_button.text = Locale.t("action.load" if exists else "action.save")
	_overwrite_button.text = Locale.t("action.overwrite")
	_delete_button.text = Locale.t("action.delete")
	_back_button.text = Locale.t("action.back")


func _refresh_hints() -> void:
	if _hints == null or _store == null:
		return
	var exists: bool = _store.has_slot(_selected_slot)
	_hints.set_actions([
		{ "text": "action.load" if exists else "action.save", "action": "mimi_accept", "keyboard": "ENTER" },
		{ "text": "action.overwrite", "action": "mimi_x", "keyboard": "C" },
		{ "text": "action.delete", "action": "mimi_y", "keyboard": "V" },
		{ "text": "action.back", "action": "mimi_back", "keyboard": "ESC" },
	])


func _on_slot_activated(slot: int) -> void:
	_selected_slot = slot
	if _store.has_slot(slot):
		_ask_confirmation("confirm.load_title", "confirm.load_body", "action.load", _load_slot.bind(slot))
	else:
		_save_slot(slot)


func _on_primary_pressed() -> void:
	if _store == null or _host == null:
		return
	if _store.has_slot(_selected_slot):
		_ask_confirmation("confirm.load_title", "confirm.load_body", "action.load", _load_slot.bind(_selected_slot))
	else:
		_save_slot(_selected_slot)


func _on_overwrite_pressed() -> void:
	if _store == null or _host == null:
		return
	if _store.has_slot(_selected_slot):
		_ask_confirmation("confirm.overwrite_title", "confirm.overwrite_body", "action.overwrite", _save_slot.bind(_selected_slot))
	else:
		_save_slot(_selected_slot)


func _on_delete_pressed() -> void:
	if _store == null or _host == null:
		return
	if _store.has_slot(_selected_slot):
		_ask_confirmation("confirm.delete_title", "confirm.delete_body", "action.delete", _delete_slot.bind(_selected_slot))


func _ask_confirmation(title_key: String, body_key: String, confirm_key: String, action: Callable) -> void:
	_current_slot = _selected_slot
	_pending_confirm = action
	var return_focus: Control = _slot_cards[_current_slot] if _current_slot >= 0 and _current_slot < _slot_cards.size() else null
	_confirm.ask(Locale.t(title_key), Locale.t(body_key, [_current_slot + 1]), Locale.t(confirm_key), return_focus)
	_confirm.get_cancel_button().grab_focus()


func _on_confirm_accepted() -> void:
	var action := _pending_confirm
	_pending_confirm = Callable()
	if action.is_valid():
		action.call()


func _on_confirm_cancelled() -> void:
	_pending_confirm = Callable()
	_focus_slot(_selected_slot)


func _save_slot(slot: int) -> void:
	if _store == null or _host == null:
		return
	DirAccess.make_dir_recursive_absolute("user://states")
	var err := _host.save_state(_store.state_write_path(slot))
	if err != OK:
		Sfx.play("error")
		_set_status_key("player.save_failed", [err])
		return
	# WebHost serializes asynchronously in the worker: the placeholder file
	# exists now and the real bytes arrive within a frame or two. Finish the
	# thumbnail/meta/status work in _process once pending ops drain.
	_pending_slot = slot
	_pending_started_ms = Time.get_ticks_msec()
	set_process(true)
	_set_status_key("player.saving")
	_refresh_slots()
	_focus_slot(slot)


func _process(_delta: float) -> void:
	if _pending_slot < 0:
		set_process(false)
		return
	if _store == null or _host == null:
		_pending_slot = -1
		set_process(false)
		return
	var timed_out := Time.get_ticks_msec() - _pending_started_ms > PENDING_SAVE_TIMEOUT_MS
	if _host.has_pending_state_ops() and not timed_out:
		return
	var slot := _pending_slot
	_pending_slot = -1
	set_process(false)
	var state_path: String = _store.state_write_path(slot)
	var ok := not timed_out and FileAccess.file_exists(state_path) and FileAccess.get_file_as_bytes(state_path).size() > 0
	if not ok:
		Sfx.play("error")
		_set_status_key("player.save_failed", [-1])
		_refresh_slots()
		_focus_slot(slot)
		return
	if _thumb_provider.is_valid():
		var image: Variant = _thumb_provider.call()
		if image is Image and not (image as Image).is_empty():
			var png := (image as Image).save_png_to_buffer()
			if Storage.write_bytes_atomic(_store.thumb_write_path(slot), png, true):
				Config.flush_web_fs()
	var playtime := 0
	if _playtime_provider.is_valid():
		playtime = int(_playtime_provider.call())
	_store.save_meta_entry(slot, {
		"time": int(Time.get_unix_time_from_system()),
		"playtime": playtime,
	})
	_selected_slot = slot
	_refresh_slots()
	if visible:
		_focus_slot(slot)
	Sfx.play("save")
	_set_status_key("player.slot_saved", [slot + 1])


func _load_slot(slot: int) -> void:
	if _store == null or _host == null:
		return
	var err := _host.load_state(_store.state_read_path(slot))
	if err != OK:
		Sfx.play("error")
		_set_status_key("player.load_failed", [err])
		return
	_host.clear_rewind()
	Sfx.play("load")
	_set_status_key("player.slot_loaded", [slot + 1])
	state_loaded.emit()


func _delete_slot(slot: int) -> void:
	if _store == null:
		return
	_store.delete_slot(slot)
	_refresh_slots()
	_focus_slot(slot)
	Sfx.play("back")
	_set_status_key("player.slot_deleted", [slot + 1])


func _set_status_key(key: String, args: Array = []) -> void:
	_status_key = key
	_status_args = args
	_refresh_status()


func _refresh_status() -> void:
	if _status_label == null:
		return
	_status_label.text = "" if _status_key.is_empty() else Locale.t(_status_key, _status_args)
	Ui.request_redraw()


func _on_locale_changed() -> void:
	if _store == null:
		return
	_refresh_title()
	if visible:
		var keep_slot := _selected_slot
		_refresh_slots()
		_focus_slot(keep_slot)
	_refresh_status()


## Public read-only snapshot used by automated UI tests instead of reaching
## into private fields directly.
func get_ui_state() -> Dictionary:
	return {
		"host": _host,
		"store": _store,
		"thumb_provider": _thumb_provider,
		"playtime_provider": _playtime_provider,
		"title": _title,
		"grid": _grid,
		"status_label": _status_label,
		"action_bar": _action_bar,
		"primary_button": _primary_button,
		"overwrite_button": _overwrite_button,
		"delete_button": _delete_button,
		"back_button": _back_button,
		"hints": _hints,
		"slot_cards": _slot_cards,
		"slot_labels": _slot_labels,
		"selected_slot": _selected_slot,
		"status_key": _status_key,
		"status_args": _status_args,
		"confirm": _confirm,
		"pending_confirm": _pending_confirm,
		"current_slot": _current_slot,
	}
