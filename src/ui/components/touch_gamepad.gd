extends Control

## Touch-first on-screen gamepad for the 480x270 logical canvas.
## Per-system layouts (NES/GB: D-pad + A/B; SNES adds X/Y/L/R; GBA adds L/R),
## no analog sticks or L2/R2. Multi-touch by finger index with sliding between
## buttons, slider hysteresis-free release outside, haptics on new presses and
## opacity/scale/safe-area aware drawing. Layout math lives in the pure
## TouchLayout model (src/ui/models/touch_layout.gd).

signal pause_requested

const TouchLayout = preload("res://src/ui/models/touch_layout.gd")
const ScreenFit = preload("res://src/ui/models/screen_fit.gd")
const WebBridge = preload("res://src/web/web_bridge.gd")

const SAFE_POLL_SEC := 0.5
const HAPTIC_MS := 8

var _bridge: WebBridge
var _system := "NES"
var _layout: Dictionary = {"buttons": [], "opacity": 0.65, "scale": 1.0, "system": "NES"}
var _finger_button: Dictionary = {} # finger index -> button id ("" while sliding outside)
var _finger_pause := -1
var _pressed: Dictionary = {} # retro id -> true
var _safe_poll_accum := 0.0
var _safe_css: Dictionary = {"left": 0.0, "top": 0.0, "right": 0.0, "bottom": 0.0}
var _canvas_scale := Vector2.ONE
var _layout_signature := ""

# Test hooks for driving the layout headlessly without JS.
var test_force_active := false
var test_safe_css_override: Dictionary = {}
var test_canvas_scale_override: Vector2 = Vector2.ZERO
var _haptic_count := 0


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func _ready() -> void:
	_bridge = WebBridge.new()
	InputMode.mode_changed.connect(_on_external_state_changed)
	Config.changed.connect(_on_config_changed)
	Locale.locale_changed.connect(queue_redraw)
	_rebuild_layout(true)


func _process(delta: float) -> void:
	if not is_inside_tree():
		return
	_safe_poll_accum += delta
	if _safe_poll_accum < SAFE_POLL_SEC:
		return
	_safe_poll_accum = 0.0
	_rebuild_layout(false)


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


# ---- layout / safe area ----------------------------------------------------

func _read_safe_area() -> void:
	if not test_safe_css_override.is_empty():
		_safe_css = test_safe_css_override.duplicate()
		_canvas_scale = test_canvas_scale_override if test_canvas_scale_override != Vector2.ZERO else Vector2.ONE
		return
	if _bridge != null and _bridge.is_available():
		var css_parsed: Variant = JSON.parse_string(_bridge.get_safe_area_json())
		if css_parsed is Dictionary:
			_safe_css = css_parsed
		var metrics_parsed: Variant = JSON.parse_string(_bridge.get_js_metrics_json())
		if metrics_parsed is Dictionary:
			var vp: Variant = (metrics_parsed as Dictionary).get("viewport", [])
			if vp is Array and (vp as Array).size() == 2 and float((vp as Array)[0]) > 0.0 and float((vp as Array)[1]) > 0.0:
				var area := Vector2(float((vp as Array)[0]), float((vp as Array)[1]))
				var fitted := ScreenFit.compute(area, Config.get_display_mode())
				_canvas_scale = Vector2(fitted.size.x / TouchLayout.CANVAS_SIZE.x, fitted.size.y / TouchLayout.CANVAS_SIZE.y)
				return
	_canvas_scale = Vector2.ONE


func _rebuild_layout(force: bool) -> void:
	_read_safe_area()
	var insets_canvas := TouchLayout.canvas_insets(_safe_css, _canvas_scale)
	var opacity := Config.get_touch_opacity()
	var scale_percent := Config.get_touch_scale()
	var signature := "%s|%d|%d|%.1f,%.1f,%.1f,%.1f" % [
		_system, opacity, scale_percent,
		float(insets_canvas.get("left", 0.0)), float(insets_canvas.get("top", 0.0)),
		float(insets_canvas.get("right", 0.0)), float(insets_canvas.get("bottom", 0.0)),
	]
	if not force and signature == _layout_signature:
		return
	_layout_signature = signature
	_layout = TouchLayout.build(_system, opacity, scale_percent, insets_canvas)
	# Drop presses for buttons that no longer exist on this layout.
	for retro: Variant in _pressed.keys():
		if TouchLayout.button_for_libretro(_layout, int(retro)).is_empty():
			_pressed.erase(retro)
	queue_redraw()


func _on_config_changed(key: String) -> void:
	if key == "touch_opacity" or key == "touch_scale" or key == "display_mode" or key == "touch_controls" or key == "touch_haptics":
		_rebuild_layout(true)


func _on_external_state_changed(_mode: int) -> void:
	if not visible:
		reset_state()


# ---- queries (Player / tests) ----------------------------------------------

func reset_state() -> void:
	if _finger_button.is_empty() and _pressed.is_empty() and _finger_pause == -1:
		return
	_finger_button.clear()
	_finger_pause = -1
	_pressed.clear()
	queue_redraw()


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
	queue_redraw()
	if id == "pause":
		# Emit only after our own state is consistent: the Player pauses and
		# resets/hides the gamepad synchronously in the signal handler.
		pause_requested.emit()


func _handle_up(index: int) -> void:
	if not _finger_button.has(index):
		return
	var id := str(_finger_button.get(index, ""))
	_finger_button.erase(index)
	if not id.is_empty():
		_release_button_for_finger(index, id)
	queue_redraw()


func _handle_drag(index: int, position: Vector2) -> void:
	if not _finger_button.has(index):
		return
	var current_id := str(_finger_button.get(index, ""))
	if current_id == "pause":
		# Keep the pause button as a press-release control; sliding away does
		# not silently release or re-trigger it mid-gesture.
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
		queue_redraw()
		return
	if _is_button_held_by_other(next_id, index):
		_finger_button[index] = ""
		queue_redraw()
		return
	if not _press_button_for_finger(index, next_id):
		_finger_button[index] = ""
		queue_redraw()
		return
	_finger_button[index] = next_id
	_haptic()
	queue_redraw()
	if next_id == "pause":
		pause_requested.emit()


func _is_button_held_by_other(id: String, except_finger: int) -> bool:
	if id == "pause":
		return _finger_pause != -1 and _finger_pause != except_finger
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
		var fill: Color = _alpha(MimiPalette.ACCENT, 0.88 * opacity) if pressed else _alpha(MimiPalette.SLATE, 0.58 * opacity)
		var border: Color = _alpha(MimiPalette.WHITE, 0.95 * opacity) if pressed else _alpha(MimiPalette.STEEL, 0.9 * opacity)
		var text_color: Color = _alpha(MimiPalette.INK, minf(1.0, 0.95 + (1.0 - opacity) * 0.2)) if pressed else _alpha(MimiPalette.PAPER, 0.95 * opacity)
		if group == "face" or group == "dpad":
			var center := rect.position + rect.size * 0.5
			var radius := minf(rect.size.x, rect.size.y) * 0.5 - 1.0
			draw_circle(center, radius, fill)
			draw_arc(center, radius, 0.0, TAU, 24, border, 1.5, false)
		else:
			draw_rect(rect, fill, true)
			draw_rect(rect.grow(-0.75), border, false, 1.5)
		if group == "dpad":
			_draw_dpad_arrow(rect, id, text_color)
			continue
		var label := str(button.get("label", ""))
		if label.is_empty() or font == null:
			continue
		var font_size := MimiThemeFactory.SMALL_FONT_SIZE
		if group == "face" or group == "shoulder":
			font_size = MimiThemeFactory.FONT_SIZE
		var text_width := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		var pos := Vector2(rect.position.x + (rect.size.x - text_width) * 0.5, rect.position.y + (rect.size.y - font.get_height(font_size)) * 0.5 + font.get_ascent(font_size))
		draw_string(font, pos, label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, text_color)


func _is_button_pressed(id: String, button: Dictionary) -> bool:
	if id == "pause":
		return _finger_pause != -1
	var retro := int(button.get("libretro", -1))
	return retro >= 0 and bool(_pressed.get(retro, false))


func _draw_dpad_arrow(rect: Rect2, id: String, color: Color) -> void:
	var center := rect.position + rect.size * 0.5
	var half := minf(rect.size.x, rect.size.y) * 0.22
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
		"active_touch_count": get_active_touch_count(),
		"visible": visible,
		"safe_css": _safe_css.duplicate(),
		"canvas_scale": _canvas_scale,
		"haptic_count": _haptic_count,
		"test_force_active": test_force_active,
	}
