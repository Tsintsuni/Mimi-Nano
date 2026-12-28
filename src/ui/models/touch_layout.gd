extends RefCounted

## Pure per-system on-screen gamepad layout for the 480x270 logical canvas.
## Inputs: system, opacity (30..100), scale percent (80..130) and safe-area
## insets in canvas units. Output: ordered button list with hit rects that
## never overlap and never leave the safe canvas area:
##   { "buttons": [ { "id", "group", "libretro", "label", "rect": Rect2 } ],
##     "opacity": float, "scale": float, "system": String }
## Touch is drawn and handled by src/ui/components/touch_gamepad.gd.
## Button sets (no analog sticks, no L2/R2):
##   NES / Game Boy: D-pad, A, B, Select, Start, Pause
##   SNES: + X, Y, L, R
##   Game Boy Advance: + L, R

const CANVAS_SIZE := Vector2(480, 270)
const MARGIN := 8.0
const TOP_MARGIN := 6.0
const MIN_BUTTON := 36.0
const MIN_CLUSTER_CELL := 40.0
const MAX_INSET_X := 48.0
const MAX_INSET_Y := 36.0
# 44px wide so the 5-glyph "START" label (Press Start 2P is fixed-width 8px at
# small size = 40px) keeps padding on both sides.
const PILL_SIZE := 44.0
const PAUSE_SIZE := 40.0
const SHOULDER_SIZE := Vector2(92.0, 40.0)

const RETRO_B := 0
const RETRO_Y := 1
const RETRO_SELECT := 2
const RETRO_START := 3
const RETRO_UP := 4
const RETRO_DOWN := 5
const RETRO_LEFT := 6
const RETRO_RIGHT := 7
const RETRO_A := 8
const RETRO_X := 9
const RETRO_L := 10
const RETRO_R := 11


static func normalize_system(system: String) -> String:
	match system:
		"Game Boy Advance", "GBA":
			return "Game Boy Advance"
		"Game Boy", "GB", "GBC", "Game Boy Color":
			return "Game Boy"
		"SNES", "Super Nintendo":
			return "SNES"
		"NES", "Famicom":
			return "NES"
	return "NES"


static func clamp_scale(scale_percent: int) -> float:
	return clampf(float(scale_percent) / 100.0, 0.8, 1.3)


static func clamp_opacity(opacity: int) -> float:
	return clampf(float(opacity) / 100.0, 0.3, 1.0)


## Converts CSS-pixel safe-area insets to clamped canvas units.
static func canvas_insets(css: Dictionary, canvas_scale: Vector2) -> Dictionary:
	var sx := canvas_scale.x if canvas_scale.x > 0.01 else 1.0
	var sy := canvas_scale.y if canvas_scale.y > 0.01 else 1.0
	return {
		"left": clampf(float(css.get("left", 0.0)) / sx, 0.0, MAX_INSET_X),
		"right": clampf(float(css.get("right", 0.0)) / sx, 0.0, MAX_INSET_X),
		"top": clampf(float(css.get("top", 0.0)) / sy, 0.0, MAX_INSET_Y),
		"bottom": clampf(float(css.get("bottom", 0.0)) / sy, 0.0, MAX_INSET_Y),
	}


static func _button(id: String, group: String, libretro: int, label: String, rect: Rect2) -> Dictionary:
	return {
		"id": id,
		"group": group,
		"libretro": libretro,
		"label": label,
		"rect": rect,
	}


static func build(system: String, opacity: int = 65, scale_percent: int = 100, insets: Dictionary = {}) -> Dictionary:
	var sys := normalize_system(system)
	var scale := clamp_scale(scale_percent)
	var left := clampf(float(insets.get("left", 0.0)), 0.0, MAX_INSET_X)
	var right := clampf(float(insets.get("right", 0.0)), 0.0, MAX_INSET_X)
	var top := clampf(float(insets.get("top", 0.0)), 0.0, MAX_INSET_Y)
	var bottom := clampf(float(insets.get("bottom", 0.0)), 0.0, MAX_INSET_Y)
	var buttons: Array = []

	var canvas_right := CANVAS_SIZE.x - right
	var canvas_bottom := CANVAS_SIZE.y - bottom

	# Center Start/Select pills (secondary action buttons keep a fixed size so
	# they always fit between the thumb clusters).
	var pill_y := canvas_bottom - MARGIN - PILL_SIZE
	var select_x := 240.0 - 4.0 - PILL_SIZE
	var start_x := 240.0 + 4.0

	# Shoulder bars sit in the top corners on SNES/GBA; their scaled height
	# eats into the vertical room left for the bottom clusters at 130% + large
	# safe-area insets, so cap the cluster scales to keep a gap below them.
	var has_shoulders := sys == "SNES" or sys == "Game Boy Advance"
	var bar_h := maxf(MIN_BUTTON, roundf(SHOULDER_SIZE.y * scale)) if has_shoulders else 0.0
	var cluster_top_limit := top + TOP_MARGIN + bar_h + 4.0
	var cluster_vspace := (canvas_bottom - MARGIN) - cluster_top_limit

	# ---- D-pad cluster (bottom-left) ----
	var dpad_avail := (select_x - 4.0) - (left + MARGIN)
	var dpad_scale := clampf(minf(scale, dpad_avail / 120.0), 0.8, 1.3)
	if has_shoulders:
		dpad_scale = clampf(minf(dpad_scale, cluster_vspace / 120.0), 0.8, 1.3)
	var dcell := maxf(MIN_CLUSTER_CELL, roundf(40.0 * dpad_scale))
	var dsize := dcell * 3.0
	var dx := left + MARGIN
	var dy := canvas_bottom - MARGIN - dsize
	buttons.append(_button("up", "dpad", RETRO_UP, "", Rect2(dx + dcell, dy, dcell, dcell)))
	buttons.append(_button("left", "dpad", RETRO_LEFT, "", Rect2(dx, dy + dcell, dcell, dcell)))
	buttons.append(_button("right", "dpad", RETRO_RIGHT, "", Rect2(dx + dcell * 2.0, dy + dcell, dcell, dcell)))
	buttons.append(_button("down", "dpad", RETRO_DOWN, "", Rect2(dx + dcell, dy + dcell * 2.0, dcell, dcell)))

	# ---- Face buttons (bottom-right) ----
	var face_avail := (canvas_right - MARGIN) - (start_x + PILL_SIZE + 4.0)
	var face_base_width := 120.0 if sys == "SNES" else 92.0
	var face_scale := clampf(minf(scale, face_avail / face_base_width), 0.8, 1.3)
	if has_shoulders:
		# SNES diamond is 3*40 tall; the 2-button cluster is 44 + 16 raised.
		var face_height_base := 120.0 if sys == "SNES" else 60.0
		face_scale = clampf(minf(face_scale, cluster_vspace / face_height_base), 0.8, 1.3)
	if sys == "SNES":
		var fcell := maxf(MIN_CLUSTER_CELL, roundf(40.0 * face_scale))
		var fsize := fcell * 3.0
		var fx := canvas_right - MARGIN - fsize
		var fy := canvas_bottom - MARGIN - fsize
		buttons.append(_button("x", "face", RETRO_X, "X", Rect2(fx + fcell, fy, fcell, fcell)))
		buttons.append(_button("y", "face", RETRO_Y, "Y", Rect2(fx, fy + fcell, fcell, fcell)))
		buttons.append(_button("a", "face", RETRO_A, "A", Rect2(fx + fcell * 2.0, fy + fcell, fcell, fcell)))
		buttons.append(_button("b", "face", RETRO_B, "B", Rect2(fx + fcell, fy + fcell * 2.0, fcell, fcell)))
	else:
		var fcell2 := maxf(44.0, roundf(44.0 * face_scale))
		var raise := roundf(16.0 * face_scale)
		var ax := canvas_right - MARGIN - fcell2
		var ay := canvas_bottom - MARGIN - fcell2 - raise
		var bx := ax - fcell2 - 4.0
		var by := canvas_bottom - MARGIN - fcell2
		buttons.append(_button("b", "face", RETRO_B, "B", Rect2(bx, by, fcell2, fcell2)))
		buttons.append(_button("a", "face", RETRO_A, "A", Rect2(ax, ay, fcell2, fcell2)))

	# ---- Shoulder bars (SNES / GBA) near the top corners ----
	if has_shoulders:
		var bar_w := roundf(SHOULDER_SIZE.x * scale)
		var bar_y := top + TOP_MARGIN
		buttons.append(_button("l", "shoulder", RETRO_L, "L", Rect2(left + TOP_MARGIN, bar_y, bar_w, bar_h)))
		buttons.append(_button("r", "shoulder", RETRO_R, "R", Rect2(canvas_right - TOP_MARGIN - bar_w, bar_y, bar_w, bar_h)))

	# ---- Pause (top center, clearly separated from Start/Select) ----
	buttons.append(_button("pause", "pause", -1, "MENU", Rect2(240.0 - PAUSE_SIZE * 0.5, top + TOP_MARGIN, PAUSE_SIZE, PAUSE_SIZE)))

	# ---- Start / Select pills (bottom center) ----
	buttons.append(_button("select", "meta", RETRO_SELECT, "SEL", Rect2(select_x, pill_y, PILL_SIZE, PILL_SIZE)))
	buttons.append(_button("start", "meta", RETRO_START, "START", Rect2(start_x, pill_y, PILL_SIZE, PILL_SIZE)))

	return {
		"buttons": buttons,
		"opacity": clamp_opacity(opacity),
		"scale": scale,
		"system": sys,
	}


static func hit_test(buttons: Array, pos: Vector2) -> int:
	for index in buttons.size():
		var rect: Rect2 = (buttons[index] as Dictionary).get("rect", Rect2())
		if rect.has_point(pos):
			return index
	return -1


static func button_at(layout: Dictionary, pos: Vector2) -> Dictionary:
	var buttons: Array = layout.get("buttons", [])
	var index := hit_test(buttons, pos)
	return buttons[index] if index >= 0 else {}


static func button_by_id(layout: Dictionary, id: String) -> Dictionary:
	for raw: Variant in layout.get("buttons", []):
		var button: Dictionary = raw
		if str(button.get("id", "")) == id:
			return button
	return {}


static func button_for_libretro(layout: Dictionary, retro_button: int) -> Dictionary:
	for raw: Variant in layout.get("buttons", []):
		var button: Dictionary = raw
		if int(button.get("libretro", -1)) == retro_button:
			return button
	return {}
