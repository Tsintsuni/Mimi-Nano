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
	var regions := PlayerLayout.landscape_regions(size, insets)
	var safe: Rect2 = regions["safe"]
	var margin := 10.0 if (size.x < 700.0 or size.y < 300.0) else 12.0
	var left_x := safe.position.x + margin
	var right_x := safe.end.x - margin
	var top_h: float = regions["top_h"]
	var btn_h := clampf(top_h - 6.0, 48.0, 52.0)
	var top_y := safe.position.y + (top_h - btn_h) * 0.5

	# ---- top strip: shoulders/meta at the sides, transport dock centered ---
	var t_w := clampf(roundf(92.0 * scale), 48.0, 108.0)
	var sh_w := clampf(roundf(92.0 * scale), 56.0, 128.0)
	var sel_w := clampf(roundf(76.0 * scale), 62.0, 92.0)
	var start_w := clampf(roundf(68.0 * scale), 56.0, 84.0)
	var g_side := 8.0
	var g_meta := 10.0
	var g_dock := 8.0
	var fixed_gaps := g_meta * 2.0 + g_dock * 2.0 + (g_side * 2.0 if has_shoulders else 0.0)
	var available := maxf(200.0, right_x - left_x - fixed_gaps)
	var total := t_w * 3.0 + sel_w + start_w + (sh_w * 2.0 if has_shoulders else 0.0)
	if total > available:
		var factor := clampf(available / total, 0.0, 1.0)
		t_w = maxf(MIN_BUTTON, floorf(t_w * factor))
		sh_w = maxf(MIN_BUTTON, floorf(sh_w * factor))
		sel_w = maxf(MIN_BUTTON, floorf(sel_w * factor))
		start_w = maxf(MIN_BUTTON, floorf(start_w * factor))
		total = t_w * 3.0 + sel_w + start_w + (sh_w * 2.0 if has_shoulders else 0.0)
		var guard := 0
		while total > available and guard < 200:
			guard += 1
			var changed := false
			if has_shoulders and sh_w > MIN_BUTTON and total > available:
				sh_w -= 1.0
				total -= 2.0
				changed = true
			if t_w > MIN_BUTTON and total > available:
				t_w -= 1.0
				total -= 1.0
				changed = true
			if t_w > MIN_BUTTON and total > available:
				t_w -= 1.0
				total -= 1.0
				changed = true
			if t_w > MIN_BUTTON and total > available:
				t_w -= 1.0
				total -= 1.0
				changed = true
			if sel_w > MIN_BUTTON and total > available:
				sel_w -= 1.0
				total -= 1.0
				changed = true
			if start_w > MIN_BUTTON and total > available:
				start_w -= 1.0
				total -= 1.0
				changed = true
			if not changed:
				break
	var cursor := left_x
	if has_shoulders:
		buttons.append(_button("l", "shoulder", RETRO_L, "L", Rect2(cursor, top_y, sh_w, btn_h)))
		cursor += sh_w + g_side
	buttons.append(_button("select", "meta", RETRO_SELECT, "SEL", Rect2(cursor, top_y, sel_w, btn_h)))
	cursor += sel_w
	var rcursor := right_x
	if has_shoulders:
		buttons.append(_button("r", "shoulder", RETRO_R, "R", Rect2(rcursor - sh_w, top_y, sh_w, btn_h)))
		rcursor -= sh_w + g_side
	buttons.append(_button("start", "meta", RETRO_START, "START", Rect2(rcursor - start_w, top_y, start_w, btn_h)))
	rcursor -= start_w
	var dock_total := t_w * 3.0 + g_dock * 2.0
	var min_dock_x := cursor + g_meta
	var max_dock_x := maxf(min_dock_x, rcursor - g_meta - dock_total)
	var dock_x := clampf((left_x + right_x) * 0.5 - dock_total * 0.5, min_dock_x, max_dock_x)
	buttons.append(_button("rewind", "transport", -1, "REWIND", Rect2(dock_x, top_y, t_w, btn_h)))
	buttons.append(_button("pause", "transport", -1, "MENU", Rect2(dock_x + t_w + g_dock, top_y, t_w, btn_h)))
	buttons.append(_button("fast_forward", "transport", -1, "FF", Rect2(dock_x + (t_w + g_dock) * 2.0, top_y, t_w, btn_h)))
	_set_label_key(buttons, "rewind", "touch.rewind")
	_set_label_key(buttons, "pause", "touch.menu")
	_set_label_key(buttons, "fast_forward", "touch.fast_forward")
	_set_label_key(buttons, "select", "touch.select")
	_set_label_key(buttons, "start", "touch.start")

	# ---- side panels: D-pad left, face cluster right (never over video) ----
	var left_panel: Rect2 = regions["left"]
	var right_panel: Rect2 = regions["right"]
	var pad_margin_x := 4.0 if left_panel.size.x < 170.0 else 10.0
	var pad_margin_y := 8.0
	var max_cell_w := floorf((left_panel.size.x - pad_margin_x * 2.0) / 3.0)
	var max_cell_h := floorf((left_panel.size.y - pad_margin_y * 2.0) / 3.0)
	var cell := clampf(roundf(64.0 * scale), MIN_BUTTON, 84.0)
	cell = floorf(minf(cell, minf(max_cell_w, max_cell_h)))
	cell = maxf(cell, 1.0)
	var dsize := cell * 3.0
	var dx := left_panel.position.x + (left_panel.size.x - dsize) * 0.5
	var dy := left_panel.position.y + (left_panel.size.y - dsize) * 0.5
	buttons.append(_button("up", "dpad", RETRO_UP, "", Rect2(dx + cell, dy, cell, cell)))
	buttons.append(_button("left", "dpad", RETRO_LEFT, "", Rect2(dx, dy + cell, cell, cell)))
	buttons.append(_button("right", "dpad", RETRO_RIGHT, "", Rect2(dx + cell * 2.0, dy + cell, cell, cell)))
	buttons.append(_button("down", "dpad", RETRO_DOWN, "", Rect2(dx + cell, dy + cell * 2.0, cell, cell)))

	if sys == "SNES":
		var fx := right_panel.position.x + (right_panel.size.x - dsize) * 0.5
		var fy := right_panel.position.y + (right_panel.size.y - dsize) * 0.5
		buttons.append(_button("x", "face", RETRO_X, "X", Rect2(fx + cell, fy, cell, cell)))
		buttons.append(_button("y", "face", RETRO_Y, "Y", Rect2(fx, fy + cell, cell, cell)))
		buttons.append(_button("a", "face", RETRO_A, "A", Rect2(fx + cell * 2.0, fy + cell, cell, cell)))
		buttons.append(_button("b", "face", RETRO_B, "B", Rect2(fx + cell, fy + cell * 2.0, cell, cell)))
	else:
		var gap_ab := 10.0
		var fsize := clampf(roundf(72.0 * scale), 48.0, 96.0)
		var max_face_w := (right_panel.size.x - pad_margin_x * 2.0 - gap_ab) / 2.0
		var max_face_h := (right_panel.size.y - pad_margin_y * 2.0) / 1.32
		fsize = minf(fsize, minf(max_face_w, max_face_h))
		fsize = maxf(fsize, MIN_BUTTON)
		var raise := roundf(fsize * 0.32)
		var face_h := fsize + raise
		var ax := right_panel.end.x - pad_margin_x - fsize
		var bx := ax - fsize - gap_ab
		if bx < right_panel.position.x + 4.0:
			bx = right_panel.position.x + 4.0
			ax = bx + fsize + gap_ab
		var top_fy := right_panel.position.y + (right_panel.size.y - face_h) * 0.5
		buttons.append(_button("b", "face", RETRO_B, "B", Rect2(bx, top_fy + raise, fsize, fsize)))
		buttons.append(_button("a", "face", RETRO_A, "A", Rect2(ax, top_fy, fsize, fsize)))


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

	var t_gap := 8.0
	var transport_h := clampf(roundf(52.0 * minf(scale, 1.15)), 48.0, 60.0)
	var transport_w := floorf((deck_w - t_gap * 2.0) / 3.0)
	transport_w = clampf(transport_w, 48.0, 132.0)
	var transport_x := deck_left + (deck_w - (transport_w * 3.0 + t_gap * 2.0)) * 0.5
	buttons.append(_button("rewind", "transport", -1, "REWIND", Rect2(transport_x, deck_top, transport_w, transport_h)))
	buttons.append(_button("pause", "transport", -1, "MENU", Rect2(transport_x + transport_w + t_gap, deck_top, transport_w, transport_h)))
	buttons.append(_button("fast_forward", "transport", -1, "FF", Rect2(transport_x + (transport_w + t_gap) * 2.0, deck_top, transport_w, transport_h)))
	_set_label_key(buttons, "rewind", "touch.rewind")
	_set_label_key(buttons, "pause", "touch.menu")
	_set_label_key(buttons, "fast_forward", "touch.fast_forward")

	var top_block_bottom := deck_top + transport_h
	if has_shoulders:
		# Shoulders get their own row under the transport dock so they are not
		# adjacent to REWIND / FAST FORWARD.
		var sh_gap := 12.0
		var sh_y := deck_top + transport_h + sh_gap
		var sh_h := clampf(SHOULDER_HEIGHT, 44.0, 52.0)
		var sh_w := floorf((deck_w - 12.0) / 2.0)
		buttons.append(_button("l", "shoulder", RETRO_L, "L", Rect2(deck_left, sh_y, sh_w, sh_h)))
		buttons.append(_button("r", "shoulder", RETRO_R, "R", Rect2(deck_right - sh_w, sh_y, sh_w, sh_h)))
		top_block_bottom = sh_y + sh_h
	var pill_h := clampf(roundf(PILL_HEIGHT_PORTRAIT * minf(scale, 1.15)), 52.0, 64.0)
	var pill_w := clampf(roundf(PORTRAIT_PILL_WIDTH * minf(scale, 1.15)), 104.0, 170.0)
	var pill_gap := 16.0
	if pill_w * 2.0 + pill_gap > deck_w:
		pill_w = maxf(80.0, floorf((deck_w - pill_gap) / 2.0))
	var pills_total := pill_w * 2.0 + pill_gap
	var pills_x := (size.x - pills_total) * 0.5
	var pills_y := deck_bottom - pill_h

	# Keep a clear vertical gap between the transport/shoulders and the
	# gameplay clusters below (>= 40 px on the phone so an accidental slide
	# from the transport dock does not press D-pad/A/B).
	var cluster_top := top_block_bottom + 20.0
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

	buttons.append(_button("select", "meta", RETRO_SELECT, "SEL", Rect2(pills_x, pills_y, pill_w, pill_h)))
	buttons.append(_button("start", "meta", RETRO_START, "START", Rect2(pills_x + pill_w + pill_gap, pills_y, pill_w, pill_h)))
	_set_label_key(buttons, "select", "touch.select")
	_set_label_key(buttons, "start", "touch.start")


static func _set_label_key(buttons: Array, id: String, key: String) -> void:
	for raw: Variant in buttons:
		var button: Dictionary = raw
		if str(button.get("id", "")) == id:
			button["label_key"] = key
			return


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
