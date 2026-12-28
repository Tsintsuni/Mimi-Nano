extends Control

## Short pixel-dissolve reveal drawn over the 480x270 canvas when screens
## switch. The new screen is active immediately; this only covers it briefly
## while cells clear in a deterministic diagonal pattern. Disabled headless
## and when UI EFFECTS is off.

const CELL := 16
const DURATION := 0.18

var progress := 1.0:
	set(value):
		progress = clampf(value, 0.0, 1.0)
		queue_redraw()

var _tween: Tween


func _init() -> void:
	position = Vector2.ZERO
	size = Vector2(480, 270)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func play() -> void:
	if not Config.get_ui_effects() or DisplayServer.get_name() == "headless":
		visible = false
		return
	if _tween != null and _tween.is_valid():
		_tween.kill()
	progress = 1.0
	visible = true
	_tween = create_tween()
	_tween.tween_property(self, "progress", 0.0, DURATION).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_tween.finished.connect(func() -> void: visible = false)


func _draw() -> void:
	if progress <= 0.0:
		return
	var cols := int(ceil(480.0 / CELL))
	var rows := int(ceil(270.0 / CELL))
	for row in rows:
		for col in cols:
			var h := float((col * 7 + row * 13 + (col ^ row) * 3) % 24) / 24.0
			if h >= progress:
				continue
			var color := MimiPalette.INK
			if h >= progress - 0.07:
				color = MimiPalette.ACCENT
			draw_rect(Rect2(col * CELL, row * CELL, CELL, CELL), color, true)


## Public read-only UI snapshot for tests (avoids private-field access).
func get_ui_state() -> Dictionary:
	return {
		"tween": _tween,
	}
