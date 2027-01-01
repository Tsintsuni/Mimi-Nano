extends Control

## Rewind carousel: thumbnail timeline of captured keyframes. Scrub with
## D-pad/left stick, keyboard arrows, tapping a thumbnail or swiping;
## restore with A/Enter/Restore button; back with B/Esc/Back button.
## The player root routes unhandled input and pauses/resumes around it.

signal closed
signal restored

const CardButton = preload("res://src/ui/components/card_button.gd")
const ActionHints = preload("res://src/ui/components/action_hints.gd")
const NavRepeat = preload("res://src/ui/models/nav_repeat.gd")
const SWIPE_THRESHOLD := 26.0
const SWIPE_SUPPRESS_MS := 250
const HINT_ACTIONS := [
	{ "text": "action.scrub", "controller": "â†â†’", "keyboard": "â†â†’" },
	{ "text": "action.restore", "action": "mimi_accept", "keyboard": "ENTER" },
	{ "text": "action.back", "action": "mimi_back", "keyboard": "ESC" },
]

var _host: WebHost
var _thumb_provider: Callable
var _frames: Array[int] = []
var _thumbs: Dictionary = {}
var _sel := 0

var _title: Label
var _status_label: Label
var _empty_label: Label
var _row: Control
var _message_label: Label
var _hints: Label
var _actions_grid: GridContainer
var _card_geom: Dictionary = {}
var _prev_button: Button
var _restore_button: Button
var _next_button: Button
var _back_button: Button
var _status_key := ""
var _status_args: Array = []

var _swipe_index := -1
var _swipe_start := Vector2.ZERO
var _suppress_card_until_ms := 0
var _nav := NavRepeat.new()


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build()


func _ready() -> void:
	Locale.locale_changed.connect(_on_locale_changed)
	Ui.changed.connect(_on_ui_changed)


func _on_ui_changed() -> void:
	_apply_layout()
	if visible:
		_refresh_cards()
		_refresh_actions()
		_refresh_status()


func open(p_host: WebHost, thumb_provider: Callable, _return_focus: Control = null) -> void:
	_host = p_host
	_thumb_provider = thumb_provider
	_nav.reset()
	_apply_layout()
	visible = true
	_sel = maxi(0, _frames.size() - 1)
	_status_key = ""
	_status_args = []
	poll_timeline()
	_sel = maxi(0, _frames.size() - 1)
	_refresh_all()


func close(emit_signal: bool = true) -> void:
	if not visible:
		return
	visible = false
	_nav.reset()
	_swipe_index = -1
	if emit_signal:
		closed.emit()


func clear_timeline() -> void:
	_frames.clear()
	_thumbs.clear()
	_sel = 0
	if visible:
		_refresh_all()


func handle_input(event: InputEvent) -> bool:
	if not visible:
		return false
	var fresh := _nav.is_new_press(event)
	if event.is_action_pressed("mimi_left"):
		if fresh:
			_move(-1)
		return true
	if event.is_action_pressed("mimi_right"):
		if fresh:
			_move(1)
		return true
	if event.is_action_pressed("mimi_accept"):
		_restore_selected()
		return true
	if event.is_action_pressed("mimi_back"):
		close()
		return true
	return false


func _input(event: InputEvent) -> void:
	if not visible or not (event is InputEventScreenTouch):
		return
	var touch := event as InputEventScreenTouch
	if touch.pressed:
		InputMode.note_touch_activity()
		if _swipe_index == -1:
			_swipe_index = touch.index
			_swipe_start = touch.position
		return
	if touch.index != _swipe_index:
		return
	_swipe_index = -1
	var delta := touch.position - _swipe_start
	if absf(delta.x) >= SWIPE_THRESHOLD and absf(delta.x) > absf(delta.y) * 1.2:
		_suppress_card_until_ms = Time.get_ticks_msec() + SWIPE_SUPPRESS_MS
		_move(1 if delta.x < 0.0 else -1)


func _build() -> void:
	var dim := ColorRect.new()
	dim.color = MimiPalette.INK
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	_title = Label.new()
	MimiThemeFactory.style_title(_title, MimiThemeFactory.TITLE_FONT_SIZE)
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title.add_theme_color_override("font_color", MimiPalette.ACCENT)
	add_child(_title)

	_status_label = Label.new()
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_status_label.add_theme_color_override("font_color", MimiPalette.MIST)
	_status_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	add_child(_status_label)

	_row = Control.new()
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_row)

	_empty_label = Label.new()
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.add_theme_color_override("font_color", MimiPalette.MIST)
	add_child(_empty_label)

	_actions_grid = GridContainer.new()
	_actions_grid.columns = 4
	_actions_grid.add_theme_constant_override("h_separation", 6)
	_actions_grid.add_theme_constant_override("v_separation", 6)
	add_child(_actions_grid)

	_prev_button = _make_action_button()
	_prev_button.pressed.connect(_on_prev_pressed)
	_actions_grid.add_child(_prev_button)

	_restore_button = _make_action_button()
	_restore_button.pressed.connect(_restore_selected)
	_actions_grid.add_child(_restore_button)

	_next_button = _make_action_button()
	_next_button.pressed.connect(_on_next_pressed)
	_actions_grid.add_child(_next_button)

	_back_button = _make_action_button()
	_back_button.pressed.connect(func() -> void: close())
	_actions_grid.add_child(_back_button)

	_message_label = Label.new()
	_message_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_message_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_message_label.add_theme_color_override("font_color", MimiPalette.ACCENT)
	_message_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	add_child(_message_label)

	_hints = ActionHints.new()
	_hints.set_actions(HINT_ACTIONS)
	add_child(_hints)


func _make_action_button() -> Button:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(0, MimiThemeFactory.BUTTON_HEIGHT)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.clip_text = true
	button.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE if Ui.is_portrait() else MimiThemeFactory.FONT_SIZE)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return button


## Responsive layout: a centered timeline of 5 (landscape) or 3 (portrait)
## large thumbnails between the title and the message/action area; action
## buttons in one row (landscape) or 2x2 (portrait).
func _apply_layout() -> void:
	if _title == null:
		return
	var content := Ui.content_rect(8.0)
	var portrait := Ui.is_portrait()
	var compact := Ui.is_short() and not portrait
	var title_h := 22.0
	_title.position = Vector2(content.position.x + 2.0, content.position.y)
	_title.size = Vector2(content.size.x - 4.0, title_h)
	_status_label.position = Vector2(content.position.x + 2.0, _title.position.y + title_h + 2.0)
	_status_label.size = Vector2(content.size.x - 4.0, 16.0)
	_hints.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	var hints_h := 32.0 if portrait else (0.0 if compact else 18.0)
	_hints.visible = hints_h > 0.0
	_hints.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if portrait else TextServer.AUTOWRAP_OFF
	_hints.position = Vector2(content.position.x + 2.0, content.end.y - hints_h)
	_hints.size = Vector2(content.size.x - 4.0, maxf(1.0, hints_h))
	var btn_h := 44.0 if compact else 48.0
	var action_rows := 2 if portrait else 1
	_actions_grid.columns = 2 if portrait else 4
	var actions_h := float(action_rows) * btn_h + float(action_rows - 1) * 6.0
	var actions_y := _hints.position.y - (4.0 if compact else 6.0) - actions_h
	_actions_grid.position = Vector2(content.position.x + 2.0, actions_y)
	_actions_grid.size = Vector2(content.size.x - 4.0, actions_h)
	for button: Button in [_prev_button, _restore_button, _next_button, _back_button]:
		button.custom_minimum_size = Vector2(0, btn_h)
		button.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
	_message_label.position = Vector2(content.position.x + 2.0, actions_y - 4.0 - 18.0)
	_message_label.size = Vector2(content.size.x - 4.0, 18.0)
	var row_y := _status_label.position.y + 16.0 + 6.0
	var row_h := maxf(66.0, _message_label.position.y - 6.0 - row_y)
	_row.position = Vector2(content.position.x + 2.0, row_y)
	_row.size = Vector2(content.size.x - 4.0, row_h)
	_empty_label.position = _row.position
	_empty_label.size = _row.size
	_empty_label.add_theme_font_size_override("font_size", MimiThemeFactory.FONT_SIZE)
	var visible_cards := 3 if portrait else 5
	if compact and content.size.x < 640.0:
		visible_cards = 3
	var slot_w := _row.size.x / float(visible_cards)
	var selected_h := clampf(roundf(slot_w * 0.75), 48.0, 120.0)
	selected_h = minf(selected_h, maxf(48.0, row_h - 12.0))
	var selected_w := roundf(selected_h * 4.0 / 3.0)
	var neighbor_h := roundf(selected_h * 0.8)
	var neighbor_w := roundf(neighbor_h * 4.0 / 3.0)
	_card_geom = {
		"visible": visible_cards, "selected": Vector2(selected_w, selected_h),
		"neighbor": Vector2(neighbor_w, neighbor_h),
	}


func poll_timeline() -> void:
	if _host == null or not _host.is_running():
		return
	var entries := _host.get_rewind_entries()
	var frames: Array[int] = []
	for entry: Dictionary in entries:
		frames.append(int(entry["frame"]))
	if frames == _frames:
		return
	var kept: Dictionary = {}
	for frame in frames:
		if _thumbs.has(frame):
			kept[frame] = _thumbs[frame]
	_thumbs = kept
	_frames = frames
	# Newly observed frames fetch the thumbnail captured with that rewind
	# keyframe from the native host. Only if a keyframe has no thumbnail (for
	# example a core that produced no video frame yet) fall back to the
	# current screen so every card still renders.
	var unresolved: Array[int] = []
	if not frames.is_empty():
		for frame in frames:
			if _thumbs.has(frame):
				continue
			var texture := _host_thumbnail_texture(frame)
			if texture != null:
				_thumbs[frame] = texture
			else:
				unresolved.append(frame)
		if not unresolved.is_empty() and _thumb_provider.is_valid():
			var image: Variant = _thumb_provider.call()
			if image is Image and not (image as Image).is_empty():
				var fallback := ImageTexture.create_from_image(image as Image)
				for frame in unresolved:
					_thumbs[frame] = fallback
	_sel = clampi(_sel, 0, maxi(0, frames.size() - 1))
	if visible:
		_refresh_all()
	Ui.request_redraw()


func _host_thumbnail_texture(frame: int) -> ImageTexture:
	if _host == null:
		return null
	var info: Dictionary = _host.get_rewind_thumbnail(frame)
	var width := int(info.get("width", 0))
	var height := int(info.get("height", 0))
	var raw: Variant = info.get("data", null)
	if width <= 0 or height <= 0 or not (raw is PackedByteArray):
		return null
	var bytes: PackedByteArray = raw
	if bytes.size() != width * height * 4:
		return null
	var image := Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, bytes)
	if image == null or image.is_empty():
		return null
	return ImageTexture.create_from_image(image)


func _move(direction: int) -> void:
	if _frames.is_empty():
		return
	_sel = clampi(_sel + direction, 0, _frames.size() - 1)
	_refresh_cards()
	_refresh_actions()
	_refresh_status()


func _restore_selected() -> void:
	if _frames.is_empty() or _host == null:
		return
	var frame := _frames[_sel]
	var entries := _host.get_rewind_entries()
	if _sel < entries.size() and int(entries[_sel]["frame"]) == frame:
		if _host.load_rewind(_sel) == OK:
			_frames.resize(_sel + 1)
			_sel = _frames.size() - 1
			Sfx.play("load")
			_set_status_key("")
			restored.emit()
			return
	Sfx.play("error")
	_set_status_key("player.rewind_failed")


func _on_prev_pressed() -> void:
	_move(-1)


func _on_next_pressed() -> void:
	_move(1)


func _on_card_pressed(index: int) -> void:
	if Time.get_ticks_msec() < _suppress_card_until_ms:
		return
	if index < 0 or index >= _frames.size():
		return
	_sel = index
	_refresh_cards()
	_refresh_actions()
	_refresh_status()


func _refresh_all() -> void:
	_title.text = Locale.t("player.rewind")
	_empty_label.text = Locale.t("player.rewind_empty")
	_prev_button.text = Locale.t("action.prev")
	_restore_button.text = Locale.t("action.restore")
	_next_button.text = Locale.t("action.next")
	_back_button.text = Locale.t("action.back")
	_refresh_cards()
	_refresh_actions()
	_refresh_status()


func _refresh_cards() -> void:
	for child: Node in _row.get_children():
		_row.remove_child(child)
		child.queue_free()
	_empty_label.visible = _frames.is_empty()
	if _frames.is_empty():
		return
	var count := _frames.size()
	var visible_cards := int(_card_geom.get("visible", 5))
	var selected_size: Vector2 = _card_geom.get("selected", Vector2(120, 90))
	var neighbor_size: Vector2 = _card_geom.get("neighbor", Vector2(96, 72))
	var row_size := _row.size
	var first := clampi(_sel - visible_cards / 2, 0, maxi(0, count - visible_cards))
	var newest_frame := _frames[count - 1]
	for slot in visible_cards:
		var index := first + slot
		if index < 0 or index >= count:
			continue
		var selected := index == _sel
		var card_size := selected_size if selected else neighbor_size
		# Evenly spaced slots keep every card (including the larger selected one
		# at the first/last slot) fully inside the row.
		var slot_center := row_size.x * (float(slot) + 0.5) / float(visible_cards)
		var x := slot_center - card_size.x * 0.5
		var y := (row_size.y - card_size.y) * 0.5
		var frame := _frames[index]

		var card := CardButton.new()
		card.position = Vector2(x, y)
		card.size = card_size
		card.selected = selected
		card.set_caption("")
		card.get_caption_label().visible = false
		card.pressed.connect(_on_card_pressed.bind(index))
		_row.add_child(card)

		if _thumbs.has(frame):
			var rect := TextureRect.new()
			rect.texture = _thumbs[frame]
			rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
			rect.position = Vector2(3, 3)
			rect.size = Vector2(card_size.x - 6.0, maxf(8.0, card_size.y - 20.0))
			card.add_custom_content(rect)

		var label := Label.new()
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.position = Vector2(0, card_size.y - 19)
		label.size = Vector2(card_size.x, 16)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE)
		label.add_theme_color_override("font_color", MimiPalette.WHITE if selected else MimiPalette.MIST)
		if index == count - 1:
			label.text = Locale.t("player.now")
		else:
			label.text = Locale.t("player.ago", [float(newest_frame - frame) / 60.0])
		card.add_custom_content(label)


func _refresh_actions() -> void:
	var empty := _frames.is_empty()
	_prev_button.disabled = empty or _sel <= 0
	_restore_button.disabled = empty
	_next_button.disabled = empty or _sel >= _frames.size() - 1
	_back_button.disabled = false


func _refresh_status() -> void:
	if _frames.is_empty():
		_status_label.text = ""
	else:
		_status_label.text = Locale.t("player.frame_status", [_sel + 1, _frames.size()])
	_refresh_message()


func _refresh_message() -> void:
	_message_label.text = "" if _status_key.is_empty() else Locale.t(_status_key, _status_args)


func _set_status_key(key: String, args: Array = []) -> void:
	_status_key = key
	_status_args = args
	_refresh_message()


func _on_locale_changed() -> void:
	if _title == null:
		return
	_refresh_all()


## Public read-only snapshot used by automated UI tests instead of reaching
## into private fields directly.
func get_ui_state() -> Dictionary:
	return {
		"host": _host,
		"thumb_provider": _thumb_provider,
		"frames": _frames,
		"thumbs": _thumbs,
		"sel": _sel,
		"title": _title,
		"status_label": _status_label,
		"empty_label": _empty_label,
		"row": _row,
		"message_label": _message_label,
		"hints": _hints,
		"prev_button": _prev_button,
		"restore_button": _restore_button,
		"next_button": _next_button,
		"back_button": _back_button,
		"status_key": _status_key,
		"status_args": _status_args,
		"swipe_index": _swipe_index,
		"swipe_start": _swipe_start,
		"suppress_card_until_ms": _suppress_card_until_ms,
		"nav": _nav,
	}
