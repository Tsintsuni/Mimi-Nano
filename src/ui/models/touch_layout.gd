extends RefCounted

## Pure per-system on-screen gamepad layout in UI logical units (CSS px on the
## web). Two responsive compositions:
##
## Landscape: D-pad (bottom-left), face buttons (bottom-right), shoulder bars
## (top corners on SNES/GBA), MENU (top center) and SELECT/START pills (bottom
## center), all overlaid on the aspect-fit game video. Primary buttons are at
## least 48 logical px, scaling with the touch_scale setting and clamping so
## nothing overlaps or leaves the safe area on short landscape windows.
##
## Portrait: the portrait touch deck below the game video gets shoulders /
## MENU on its top row, big D-pad and face clusters in the middle and wide
## SELECT/START pills at the bottom. Nothing overlaps the picture.
##
## Button sets (no analog sticks, no L2/R2):
##   NES / Game Boy: D-pad, A, B, Select, Start, Pause
##   SNES: + X, Y, L, R
##   Game Boy Advance: + L, R
##
## build() options: { "size": Vector2, "insets": {left,top,right,bottom},
##                    "video_rect": Rect2 (portrait deck anchor) }
## Output: { "buttons": [ { id, group, libretro, label, rect: Rect2 } ],
##           "opacity": float, "scale": float, "system": String,
##           "orientation": String, "size": Vector2 }

const PlayerLayout = preload("res://src/ui/models/player_layout.gd")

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

const MIN_BUTTON := 44.0
const PRIMARY_BUTTON := 48.0
const LANDSCAPE_MARGIN_X := 12.0
const LANDSCAPE_MARGIN_TOP := 10.0
const LANDSCAPE_MARGIN_BOTTOM := 12.0
const PORTRAIT_EDGE := 12.0
const LANDSCAPE_CELL := 64.0
const LANDSCAPE_FACE := 74.0
const PORTRAIT_CELL := 64.0
const PORTRAIT_FACE := 78.0
const LANDSCAPE_PAUSE := Vector2(96.0, 48.0)
const PORTRAIT_PAUSE := Vector2(108.0, 52.0)
const SHOULDER_HEIGHT := 52.0
const PILL_HEIGHT_LANDSCAPE := 52.0
const PILL_HEIGHT_PORTRAIT := 56.0
const SELECT_WIDTH := 84.0
const START_WIDTH := 72.0
const PORTRAIT_PILL_WIDTH := 128.0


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


static func _button(id: String, group: String, libretro: int, label: String, rect: Rect2) -> Dictionary:
	return {
		"id": id,
		"group": group,
		"libretro": libretro,
		"label": label,
		"rect": rect,
	}


static func _insets_of(options: Dictionary) -> Dictionary:
	var raw: Variant = options.get("insets", {})
	if not raw is Dictionary:
		raw = {}
	var size: Vector2 = options.get("size", Vector2(914.0, 411.0))
	var d := raw as Dictionary
	return {
		"left": clampf(maxf(0.0, float(d.get("left", 0.0))), 0.0, size.x * 0.4),
		"top": clampf(maxf(0.0, float(d.get("top", 0.0))), 0.0, size.y * 0.4),
		"right": clampf(maxf(0.0, float(d.get("right", 0.0))), 0.0, size.x * 0.4),
		"bottom": clampf(maxf(0.0, float(d.get("bottom", 0.0))), 0.0, size.y * 0.4),
	}


static func build(system: String, opacity: int = 65, scale_percent: int = 100, options: Dictionary = {}) -> Dictionary:
	var sys := normalize_system(system)
	var scale := clamp_scale(scale_percent)
	var size: Vector2 = options.get("size", Vector2(914.0, 411.0))
	if size.x <= 0.0 or size.y <= 0.0:
		size = Vector2(914.0, 411.0)
	var insets := _insets_of(options)
	var portrait := size.y > size.x
	var buttons: Array = []
	if portrait:
		_build_portrait(buttons, sys, scale, size, insets, options)
	else:
		_build_landscape(buttons, sys, scale, size, insets)
	return {
		"buttons": buttons,
		"opacity": clamp_opacity(opacity),
		"scale": scale,
		"system": sys,
		"orientation": "portrait" if portrait else "landscape",
		"size": size,
	}


## ---- landscape ---------------------------------------------------------------

static func _build_landscape(buttons: Array, sys: String, scale: float, size: Vector2, insets: Dictionary) -> void:
	var has_shoulders := sys == "SNES" or sys == "Game Boy Advance"
	var left_x := float(insets["left"]) + LANDSCAPE_MARGIN_X
	var right_x := size.x - float(insets["right"]) - LANDSCAPE_MARGIN_X
	var top_y := float(insets["top"]) + LANDSCAPE_MARGIN_TOP
	var bottom_y := size.y - float(insets["bottom"]) - LANDSCAPE_MARGIN_BOTTOM
	var pause_size := Vector2(
		clampf(roundf(LANDSCAPE_PAUSE.x * minf(scale, 1.15)), 76.0, 120.0),
		clampf(roundf(LANDSCAPE_PAUSE.y * minf(scale, 1.15)), 48.0, 60.0)
	)
	var pill_h := clampf(roundf(PILL_HEIGHT_LANDSCAPE * minf(scale, 1.15)), 48.0, 60.0)
	var select_w := maxf(64.0, SELECT_WIDTH)
	var start_w := maxf(56.0, START_WIDTH)
	var pill_gap := 8.0
	var pills_total := select_w + pill_gap + start_w
	var pills_x := (size.x - pills_total) * 0.5
	var pills_y := bottom_y - pill_h
	var pills_end := pills_x + pills_total

	# Shoulders sit in the top corners on SNES / GBA.
	var shoulder_w := clampf(roundf(116.0 * scale), 96.0, 168.0)
	var shoulder_h := SHOULDER_HEIGHT
	var top_limit := top_y + (shoulder_h + 8.0 if has_shoulders else 0.0)

	# D-pad cell: base 64 scaled, clamped by vertical room below shoulders and
	# by horizontal room left of the centered pills.
	var max_cell_h := (bottom_y - top_limit) / 3.0
	var max_cell_w_left := (pills_x - 8.0 - left_x) / 3.0
	var max_cell_w_face := (right_x - (pills_end + 8.0)) / 3.0
	var cell_limit := minf(max_cell_h, max_cell_w_left)
	if sys == "SNES":
		cell_limit = minf(cell_limit, max_cell_w_face)
	var cell := clampf(roundf(LANDSCAPE_CELL * scale), MIN_BUTTON, 80.0)
	cell = minf(cell, maxf(MIN_BUTTON, floorf(cell_limit)))
	cell = maxf(cell, 1.0)
	var dsize := cell * 3.0
	var dx := left_x
	var dy := maxf(top_limit, bottom_y - dsize)

	buttons.append(_button("up", "dpad", RETRO_UP, "", Rect2(dx + cell, dy, cell, cell)))
	buttons.append(_button("left", "dpad", RETRO_LEFT, "", Rect2(dx, dy + cell, cell, cell)))
	buttons.append(_button("right", "dpad", RETRO_RIGHT, "", Rect2(dx + cell * 2.0, dy + cell, cell, cell)))
	buttons.append(_button("down", "dpad", RETRO_DOWN, "", Rect2(dx + cell, dy + cell * 2.0, cell, cell)))

	if sys == "SNES":
		var fx := right_x - dsize
		var fy := dy
		buttons.append(_button("x", "face", RETRO_X, "X", Rect2(fx + cell, fy, cell, cell)))
		buttons.append(_button("y", "face", RETRO_Y, "Y", Rect2(fx, fy + cell, cell, cell)))
		buttons.append(_button("a", "face", RETRO_A, "A", Rect2(fx + cell * 2.0, fy + cell, cell, cell)))
		buttons.append(_button("b", "face", RETRO_B, "B", Rect2(fx + cell, fy + cell * 2.0, cell, cell)))
	else:
		var face_limit := (right_x - (pills_end + 8.0) - 10.0) / 2.0
		var fsize := clampf(roundf(LANDSCAPE_FACE * scale), 56.0, 104.0)
		fsize = minf(fsize, maxf(PRIMARY_BUTTON, floorf(face_limit)))
		fsize = maxf(fsize, 1.0)
		var raise := roundf(fsize * 0.32)
		# If the raised A would rise above the shoulder row, lower the raise.
		var max_raise := maxf(0.0, bottom_y - fsize - top_limit)
		raise = minf(raise, max_raise)
		var ax := right_x - fsize
		var ay := bottom_y - fsize - raise
		var bx := ax - fsize - 10.0
		var by := bottom_y - fsize
		buttons.append(_button("b", "face", RETRO_B, "B", Rect2(bx, by, fsize, fsize)))
		buttons.append(_button("a", "face", RETRO_A, "A", Rect2(ax, ay, fsize, fsize)))

	if has_shoulders:
		buttons.append(_button("l", "shoulder", RETRO_L, "L", Rect2(left_x, top_y, shoulder_w, shoulder_h)))
		buttons.append(_button("r", "shoulder", RETRO_R, "R", Rect2(right_x - shoulder_w, top_y, shoulder_w, shoulder_h)))

	buttons.append(_button("pause", "pause", -1, "MENU", Rect2((size.x - pause_size.x) * 0.5, top_y, pause_size.x, pause_size.y)))
	buttons.append(_button("select", "meta", RETRO_SELECT, "SEL", Rect2(pills_x, pills_y, select_w, pill_h)))
	buttons.append(_button("start", "meta", RETRO_START, "START", Rect2(pills_x + select_w + pill_gap, pills_y, start_w, pill_h)))


## ---- portrait deck -----------------------------------------------------------

static func _build_portrait(buttons: Array, sys: String, scale: float, size: Vector2, insets: Dictionary, options: Dictionary) -> void:
	var has_shoulders := sys == "SNES" or sys == "Game Boy Advance"
	var video: Rect2 = options.get("video_rect", Rect2())
	if video.size.x <= 0.0 or video.size.y <= 0.0:
		var tex_probe: Vector2 = options.get("tex_size", Vector2.ZERO)
		video = PlayerLayout.video_rect(size, insets, tex_probe, options.get("geometry", {}), "core")
	var deck := PlayerLayout.deck_rect(size, insets, video)
	var deck_left := deck.position.x + PORTRAIT_EDGE
	var deck_right := deck.position.x + deck.size.x - PORTRAIT_EDGE
	var deck_w := maxf(120.0, deck_right - deck_left)
	var deck_top := deck.position.y + 8.0
	var deck_bottom := deck.position.y + deck.size.y - 10.0

	var pause_size := Vector2(
		clampf(roundf(PORTRAIT_PAUSE.x * minf(scale, 1.2)), 92.0, 140.0),
		clampf(roundf(PORTRAIT_PAUSE.y * minf(scale, 1.2)), 48.0, 64.0)
	)
	var top_row_h := maxf(pause_size.y, SHOULDER_HEIGHT)
	var pill_h := clampf(roundf(PILL_HEIGHT_PORTRAIT * minf(scale, 1.15)), 52.0, 64.0)
	var pill_w := clampf(roundf(PORTRAIT_PILL_WIDTH * minf(scale, 1.15)), 104.0, 170.0)
	var pill_gap := 16.0
	if pill_w * 2.0 + pill_gap > deck_w:
		pill_w = maxf(80.0, floorf((deck_w - pill_gap) / 2.0))
	var pills_total := pill_w * 2.0 + pill_gap
	var pills_x := (size.x - pills_total) * 0.5
	var pills_y := deck_bottom - pill_h

	var cluster_top := deck_top + top_row_h + 12.0
	var cluster_bottom := pills_y - 12.0
	var cluster_h := maxf(80.0, cluster_bottom - cluster_top)
	var cluster_mid := (cluster_top + cluster_bottom) * 0.5

	# D-pad cell: base 64 scaled; two 3-cell clusters + 16 gap must fit the
	# deck width and 3 cells must fit the cluster height.
	var cell := roundf(PORTRAIT_CELL * scale)
	var max_cell_w := floorf((deck_w - 16.0) / 6.0)
	var max_cell_h := floorf(cluster_h / 3.0)
	cell = clampf(cell, MIN_BUTTON, 92.0)
	cell = minf(cell, maxf(MIN_BUTTON, minf(max_cell_w, max_cell_h)))
	cell = maxf(cell, 1.0)
	var dsize := cell * 3.0
	var dx := deck_left
	var dy := cluster_mid - dsize * 0.5

	buttons.append(_button("up", "dpad", RETRO_UP, "", Rect2(dx + cell, dy, cell, cell)))
	buttons.append(_button("left", "dpad", RETRO_LEFT, "", Rect2(dx, dy + cell, cell, cell)))
	buttons.append(_button("right", "dpad", RETRO_RIGHT, "", Rect2(dx + cell * 2.0, dy + cell, cell, cell)))
	buttons.append(_button("down", "dpad", RETRO_DOWN, "", Rect2(dx + cell, dy + cell * 2.0, cell, cell)))

	if sys == "SNES":
		var fx := deck_right - dsize
		var fy := dy
		buttons.append(_button("x", "face", RETRO_X, "X", Rect2(fx + cell, fy, cell, cell)))
		buttons.append(_button("y", "face", RETRO_Y, "Y", Rect2(fx, fy + cell, cell, cell)))
		buttons.append(_button("a", "face", RETRO_A, "A", Rect2(fx + cell * 2.0, fy + cell, cell, cell)))
		buttons.append(_button("b", "face", RETRO_B, "B", Rect2(fx + cell, fy + cell * 2.0, cell, cell)))
	else:
		var face_limit_w := (deck_w - dsize - 16.0 - 10.0) / 2.0
		var face_limit_h := (cluster_h * 0.5) / 1.5
		var fsize := roundf(PORTRAIT_FACE * scale)
		fsize = clampf(fsize, 52.0, 104.0)
		fsize = minf(fsize, maxf(PRIMARY_BUTTON, minf(face_limit_w, face_limit_h * 2.0)))
		fsize = maxf(fsize, 1.0)
		var raise := roundf(fsize * 0.5)
		var face_h := fsize + raise
		var ay := cluster_mid - face_h * 0.5
		var ax := deck_right - fsize
		var bx := ax - fsize - 10.0
		var by := ay + raise
		buttons.append(_button("b", "face", RETRO_B, "B", Rect2(bx, by, fsize, fsize)))
		buttons.append(_button("a", "face", RETRO_A, "A", Rect2(ax, ay, fsize, fsize)))

	# Top row: MENU centered, shoulder bars left/right on SNES/GBA.
	var pause_x := (size.x - pause_size.x) * 0.5
	buttons.append(_button("pause", "pause", -1, "MENU", Rect2(pause_x, deck_top, pause_size.x, pause_size.y)))
	if has_shoulders:
		var sh_w := clampf(roundf((deck_w - pause_size.x - 24.0) * 0.5), 84.0, 160.0)
		var sh_w_max := floorf((deck_w - pause_size.x - 24.0) * 0.5)
		if sh_w_max > 0.0:
			sh_w = minf(sh_w, sh_w_max)
		sh_w = maxf(sh_w, 56.0)
		var sh_h := clampf(SHOULDER_HEIGHT, 44.0, maxf(44.0, pause_size.y))
		buttons.append(_button("l", "shoulder", RETRO_L, "L", Rect2(deck_left, deck_top, sh_w, sh_h)))
		buttons.append(_button("r", "shoulder", RETRO_R, "R", Rect2(deck_right - sh_w, deck_top, sh_w, sh_h)))

	buttons.append(_button("select", "meta", RETRO_SELECT, "SEL", Rect2(pills_x, pills_y, pill_w, pill_h)))
	buttons.append(_button("start", "meta", RETRO_START, "START", Rect2(pills_x + pill_w + pill_gap, pills_y, pill_w, pill_h)))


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
