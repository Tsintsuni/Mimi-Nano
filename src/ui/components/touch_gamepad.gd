extends Control

## Touch-first on-screen gamepad drawn in UI logical units (CSS px on web).
## Per-system layouts (NES/GB: D-pad + A/B; SNES adds X/Y/L/R; GBA adds L/R),
## no analog sticks or L2/R2. Multi-touch by finger index with sliding between
## buttons, slider hysteresis-free release outside, haptics on new presses and
## opacity/scale/safe-area aware drawing. Landscape overlays the video edges;
## portrait lays out a dedicated deck under the game video.
## Layout math lives in the pure TouchLayout model (src/ui/models/touch_layout.gd).

signal pause_requested
signal transport_pressed(action: String)
signal transport_released(action: String)

const TouchLayout = preload("res://src/ui/models/touch_layout.gd")
const PlayerLayout = preload("res://src/ui/models/player_layout.gd")
const WebBridge = preload("res://src/web/web_bridge.gd")

const HAPTIC_MS := 8

var _bridge: WebBridge
var _system := "NES"
var _layout: Dictionary = {"buttons": [], "opacity": 0.65, "scale": 1.0, "system": "NES"}
var _finger_button: Dictionary = {} # finger index -> button id ("" while sliding outside)
var _finger_pause := -1
var _transport_fingers: Dictionary = {} # "rewind"/"fast_forward" -> finger index
var _pressed: Dictionary = {} # retro id -> true
var _safe_css: Dictionary = {"left": 0.0, "top": 0.0, "right": 0.0, "bottom": 0.0}
var _area_video_rect := Rect2()
var _layout_signature := ""
var _haptic_count := 0
var _dirty_requests := 0

# Test hooks for driving the layout headlessly without the App/JS metrics.
var test_force_active := false
var test_size_override: Vector2 = Vector2.ZERO
var test_safe_css_override: Dictionary = {}
var test_video_rect_override: Rect2 = Rect2()


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


## Marks the overlay dirty AND asks App to repaint the cached UI SubViewport
## (idle gameplay uses UPDATE_DISABLED, so a bare queue_redraw() would keep
## the stale pre-rotation/pre-geometry button positions on screen).
func _mark_dirty() -> void:
	_dirty_requests += 1
	queue_redraw()
	var node: Node = get_parent()
	while node != null:
		if node.has_method("_request_ui_redraw"):
			node.call("_request_ui_redraw")
			return
		node = node.get_parent()


func _ready() -> void:
	_bridge = WebBridge.new()
	InputMode.mode_changed.connect(_on_external_state_changed)
	Config.changed.connect(_on_config_changed)
	Locale.locale_changed.connect(_mark_dirty)
	Ui.changed.connect(_on_ui_changed)
	_rebuild_layout(true)


func set_system(system_name: String) -> void:
	var normalized := TouchLayout.normalize_system(system_name)
	if normalized == _system:
		return
	_system = normalized
	reset_state()
	_rebuild_layout(true)


func get_system() -> String:
	return _system


func get_layout() -> Dictionary:
	return _layout


## Rebuilds the layout from the current metrics (tests changing the test
## overrides synchronously, and explicit refreshes).
func refresh_layout() -> void:
	_rebuild_layout(true)


## Player pushes the current game-video rect (logical units) so the portrait
## deck anchors right below the picture.
func set_video_rect(rect: Rect2) -> void:
	if rect == _area_video_rect:
		return
	_area_video_rect = rect
	_rebuild_layout(true)


# ---- layout / safe area ----------------------------------------------------

func _area_options() -> Dictionary:
	if test_size_override != Vector2.ZERO:
		_safe_css = {
			"left": float(test_safe_css_override.get("left", 0.0)),
			"top": float(test_safe_css_override.get("top", 0.0)),
			"right": float(test_safe_css_override.get("right", 0.0)),
			"bottom": float(test_safe_css_override.get("bottom", 0.0)),
		}
		var video := test_video_rect_override
		if video.size.x <= 0.0 or video.size.y <= 0.0:
			video = PlayerLayout.video_rect(test_size_override, _safe_css, Vector2.ZERO, {}, "core")
		return { "size": test_size_override, "insets": _safe_css, "video_rect": video }
	var insets := {
		"left": float(Ui.insets.get("left", 0.0)),
		"top": float(Ui.insets.get("top", 0.0)),
		"right": float(Ui.insets.get("right", 0.0)),
		"bottom": float(Ui.insets.get("bottom", 0.0)),
	}
	_safe_css = insets.duplicate()
	var video_rect := _area_video_rect
	if video_rect.size.x <= 0.0 or video_rect.size.y <= 0.0:
		video_rect = PlayerLayout.video_rect(Ui.size, insets, Vector2.ZERO, {}, "core")
	return { "size": Ui.size, "insets": insets, "video_rect": video_rect }


func _rebuild_layout(force: bool) -> void:
	var options := _area_options()
	var area_size: Vector2 = options["size"]
	var ins: Dictionary = options["insets"]
	var video: Rect2 = options["video_rect"]
	var opacity := Config.get_touch_opacity()
	var scale_percent := Config.get_touch_scale()
	var signature := "%s|%d|%d|%.1fx%.1f|%.1f,%.1f,%.1f,%.1f|%.1f,%.1f,%.1f,%.1f" % [
		_system, opacity, scale_percent, area_size.x, area_size.y,
		float(ins.get("left", 0.0)), float(ins.get("top", 0.0)), float(ins.get("right", 0.0)), float(ins.get("bottom", 0.0)),
		video.position.x, video.position.y, video.size.x, video.size.y,
	]
	if not force and signature == _layout_signature:
		return
	_layout_signature = signature
	_layout = TouchLayout.build(_system, opacity, scale_percent, options)
	# Drop presses for buttons that no longer exist on this layout.
	for retro: Variant in _pressed.keys():
		if TouchLayout.button_for_libretro(_layout, int(retro)).is_empty():
			_pressed.erase(retro)
	_mark_dirty()


func _on_ui_changed() -> void:
	_rebuild_layout(true)


func _on_config_changed(key: String) -> void:
	if key == "touch_opacity" or key == "touch_scale" or key == "touch_controls" or key == "touch_haptics" or key == "aspect_mode":
		_rebuild_layout(true)


func _on_external_state_changed(_mode: int) -> void:
	if not visible:
		reset_state()


# ---- queries (Player / tests) ----------------------------------------------

func reset_state() -> void:
	if _finger_button.is_empty() and _pressed.is_empty() and _finger_pause == -1 and _transport_fingers.is_empty():
		return
	var held_transport: Array = _transport_fingers.keys()
	_finger_button.clear()
	_finger_pause = -1
	_transport_fingers.clear()
	_pressed.clear()
	_mark_dirty()
	for raw: Variant in held_transport:
		transport_released.emit(str(raw))


func is_button_down(retro_button: int) -> bool:
	return bool(_pressed.get(retro_button, false))


func is_pause_down() -> bool:
	return _finger_pause != -1


func get_stick(_stick: int) -> Vector2:
	# The four supported systems have digital pads only.
	return Vector2.ZERO


func get_active_touch_count() -> int:
	return _finger_button.size()


func consumes_point(position: Vector2) -> bool:
	return not TouchLayout.button_at(_layout, position).is_empty()


func owns_touch(index: int) -> bool:
	return _finger_button.has(index)


func get_button_rect(retro_button: int) -> Rect2:
	var button := TouchLayout.button_for_libretro(_layout, retro_button)
	return button.get("rect", Rect2()) if not button.is_empty() else Rect2()


# ---- input -----------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		InputMode.note_touch_activity()
		if touch.pressed:
			_handle_down(touch.index, touch.position)
		else:
			_handle_up(touch.index)
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		InputMode.note_touch_activity()
		_handle_drag(drag.index, drag.position)


func _handle_down(index: int, position: Vector2) -> void:
	if _finger_button.has(index):
		return
	var button := TouchLayout.button_at(_layout, position)
	if button.is_empty():
		return
	var id := str(button.get("id", ""))
	if _is_button_held_by_other(id, index):
		return
	if not _press_button_for_finger(index, id):
		return
	_finger_button[index] = id
	_haptic()
	_mark_dirty()
	if id == "pause":
		# Emit only after our own state is consistent: the Player pauses and
		# resets/hides the gamepad synchronously in the signal handler.
		pause_requested.emit()
	elif id == "rewind" or id == "fast_forward":
		transport_pressed.emit(id)


func _handle_up(index: int) -> void:
	if not _finger_button.has(index):
		return
	var id := str(_finger_button.get(index, ""))
	_finger_button.erase(index)
	if not id.is_empty():
		_release_button_for_finger(index, id)
	_mark_dirty()


func _handle_drag(index: int, position: Vector2) -> void:
	if not _finger_button.has(index):
		return
	var current_id := str(_finger_button.get(index, ""))
	if current_id == "pause" or current_id == "rewind" or current_id == "fast_forward":
		# Pause and transport buttons are press-release controls; sliding away
		# does not silently release or re-trigger them mid-gesture.
		return
	var button := TouchLayout.button_at(_layout, position)
	var next_id := str(button.get("id", "")) if not button.is_empty() else ""
	if next_id == current_id:
		return
	# Release the previous control (finger stays captured while sliding).
	if not current_id.is_empty():
		_release_button_for_finger(index, current_id)
	if next_id.is_empty():
		_finger_button[index] = ""
		_mark_dirty()
		return
	if _is_button_held_by_other(next_id, index):
		_finger_button[index] = ""
		_mark_dirty()
		return
	if not _press_button_for_finger(index, next_id):
		_finger_button[index] = ""
		_mark_dirty()
		return
	_finger_button[index] = next_id
	_haptic()
	_mark_dirty()
	if next_id == "pause":
		pause_requested.emit()


func _is_button_held_by_other(id: String, except_finger: int) -> bool:
	if id == "pause":
		return _finger_pause != -1 and _finger_pause != except_finger
	if _transport_fingers.has(id):
		return int(_transport_fingers[id]) != except_finger
	for finger: Variant in _finger_button:
		if int(finger) == except_finger:
			continue
		if str(_finger_button[finger]) == id:
			return true
	return false


func _press_button_for_finger(index: int, id: String) -> bool:
	if id == "pause":
		if _finger_pause != -1:
			return false
		_finger_pause = index
		return true
	if id == "rewind" or id == "fast_forward":
		if _transport_fingers.has(id):
			return false
		if _is_button_held_by_other(id, index):
			return false
		_transport_fingers[id] = index
		return true
	var button := TouchLayout.button_by_id(_layout, id)
	if button.is_empty():
		return false
	var retro := int(button.get("libretro", -1))
	if retro < 0:
		return false
	_pressed[retro] = true
	return true


func _release_button_for_finger(_index: int, id: String) -> void:
	if id == "pause":
		if _finger_pause != -1:
			_finger_pause = -1
		return
	if id == "rewind" or id == "fast_forward":
		if _transport_fingers.has(id):
			_transport_fingers.erase(id)
			transport_released.emit(id)
		return
	var button := TouchLayout.button_by_id(_layout, id)
	if button.is_empty():
		return
	var retro := int(button.get("libretro", -1))
	if retro >= 0:
		_pressed.erase(retro)


func _haptic() -> void:
	if not Config.get_touch_haptics():
		return
	_haptic_count += 1
	if _bridge != null and _bridge.is_available():
		_bridge.vibrate(HAPTIC_MS)


# ---- drawing ---------------------------------------------------------------

static func _alpha(color: Color, alpha: float) -> Color:
	return Color(color.r, color.g, color.b, clampf(alpha, 0.0, 1.0))


func _draw() -> void:
	var buttons: Array = _layout.get("buttons", [])
	if buttons.is_empty():
		return
	var opacity := float(_layout.get("opacity", 0.65))
	var font := MimiThemeFactory.ui_font()
	for raw: Variant in buttons:
		var button: Dictionary = raw
		var rect: Rect2 = button.get("rect", Rect2())
		var id := str(button.get("id", ""))
		var group := str(button.get("group", ""))
		var pressed := _is_button_pressed(id, button)
		var fill_alpha := clampf(0.35 + 0.65 * opacity, 0.5, 1.0)
		var fill: Color = _alpha(MimiPalette.ACCENT, 0.95 * opacity) if pressed else _alpha(MimiPalette.SLATE, fill_alpha)
		var border: Color = _alpha(MimiPalette.WHITE, 0.98 * opacity) if pressed else _alpha(MimiPalette.STEEL, 0.98 * opacity)
		var text_color: Color = _alpha(MimiPalette.INK, minf(1.0, 0.95 + (1.0 - opacity) * 0.2)) if pressed else _alpha(MimiPalette.PAPER, 1.0)
		if group == "face" or group == "dpad":
			var center := rect.position + rect.size * 0.5
			var radius := minf(rect.size.x, rect.size.y) * 0.5 - 1.0
			draw_circle(center, radius, fill)
			draw_arc(center, radius, 0.0, TAU, 32, border, 2.0, true)
		else:
			draw_rect(rect, fill, true)
			draw_rect(rect.grow(-1.0), border, false, 2.0)
		if group == "dpad":
			_draw_dpad_arrow(rect, id, text_color)
			continue
		var label_key := str(button.get("label_key", ""))
		var label := Locale.t(label_key) if not label_key.is_empty() else str(button.get("label", ""))
		if label.is_empty() or font == null:
			continue
		var font_size := MimiThemeFactory.SMALL_FONT_SIZE
		if group == "face" or group == "shoulder":
			font_size = MimiThemeFactory.FONT_SIZE
		if group == "meta":
			font_size = MimiThemeFactory.SMALL_FONT_SIZE
			# SELECT/START are full words in both locales; shrink slightly if a
			# compact landscape window narrows the target below the label.
			while font_size > 8 and font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > rect.size.x - 8.0:
				font_size -= 1
		if group == "transport":
			# Long localized labels must fit inside the touch target: shrink
			# the pixel font (down to 8) until it fits with 8 px padding.
			font_size = MimiThemeFactory.SMALL_FONT_SIZE
			while font_size > 8 and font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > rect.size.x - 8.0:
				font_size -= 1
		var text_width := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		var pos := Vector2(rect.position.x + (rect.size.x - text_width) * 0.5, rect.position.y + (rect.size.y - font.get_height(font_size)) * 0.5 + font.get_ascent(font_size))
		draw_string(font, pos, label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, text_color)


func _is_button_pressed(id: String, button: Dictionary) -> bool:
	if id == "pause":
		return _finger_pause != -1
	if id == "rewind" or id == "fast_forward":
		return _transport_fingers.has(id)
	var retro := int(button.get("libretro", -1))
	return retro >= 0 and bool(_pressed.get(retro, false))


func _draw_dpad_arrow(rect: Rect2, id: String, color: Color) -> void:
	var center := rect.position + rect.size * 0.5
	var half := minf(rect.size.x, rect.size.y) * 0.24
	var points := PackedVector2Array()
	match id:
		"up":
			points = PackedVector2Array([center + Vector2(0, -half), center + Vector2(half, half * 0.6), center + Vector2(-half, half * 0.6)])
		"down":
			points = PackedVector2Array([center + Vector2(0, half), center + Vector2(half, -half * 0.6), center + Vector2(-half, -half * 0.6)])
		"left":
			points = PackedVector2Array([center + Vector2(-half, 0), center + Vector2(half * 0.6, half), center + Vector2(half * 0.6, -half)])
		"right":
			points = PackedVector2Array([center + Vector2(half, 0), center + Vector2(-half * 0.6, half), center + Vector2(-half * 0.6, -half)])
		_:
			return
	draw_colored_polygon(points, color)


func get_ui_state() -> Dictionary:
	return {
		"system": _system,
		"layout": _layout,
		"finger_button": _finger_button.duplicate(),
		"pressed": _pressed.duplicate(),
		"pause_down": _finger_pause != -1,
		"finger_pause": _finger_pause,
		"transport_held": _transport_fingers.duplicate(),
		"active_touch_count": get_active_touch_count(),
		"visible": visible,
		"safe_css": _safe_css.duplicate(),
		"video_rect": _area_video_rect,
		"haptic_count": _haptic_count,
		"dirty_requests": _dirty_requests,
		"test_force_active": test_force_active,
	}
