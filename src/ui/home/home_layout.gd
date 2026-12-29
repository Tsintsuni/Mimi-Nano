extends Control

## Scene-backed Home chrome composition: header, carousel, footer message,
## ADD GAMES / INSTALL APP buttons, adaptive hints and the search modal.
## Home owns selection/filtering/launch state; this component owns the
## responsive geometry for the current window size/orientation. All rects are
## UI logical units (CSS px on the web), inside Ui.insets.

signal add_games_pressed
signal install_pressed

const TextFit = preload("res://src/ui/models/text_fit.gd")
const HINT_ACTIONS := [
	{ "text": "action.play", "action": "mimi_accept", "keyboard": "ENTER" },
	{ "text": "action.back", "action": "mimi_back", "keyboard": "ESC", "touch": false },
	{ "text": "action.settings", "action": "mimi_y", "keyboard": "V" },
	{ "text": "action.tabs", "action": "mimi_l", "keyboard": "Q / E", "touch": false },
]

@onready var header: Control = $Header
@onready var carousel: Control = $Carousel
@onready var message_label: Label = $MessageLabel
@onready var add_button: Button = $AddButton
@onready var empty_add_button: Button = $EmptyAddButton
@onready var hints: Label = $Hints
@onready var search: Control = $Search

var geom: Dictionary = {}
var header_geom: Dictionary = {}
var _install_button: Button
var _install_visible := false
var _empty := false
var _tab := 2
var _last_actions: Array = []


func _ready() -> void:
	_style_button(add_button)
	_style_button(empty_add_button)
	_install_button = Button.new()
	_install_button.name = "InstallButton"
	_install_button.visible = false
	_style_button(_install_button)
	add_child(_install_button)
	add_button.pressed.connect(func() -> void: add_games_pressed.emit())
	empty_add_button.pressed.connect(func() -> void: add_games_pressed.emit())
	_install_button.pressed.connect(func() -> void: install_pressed.emit())
	hints.set_show_on_touch(true)
	message_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	message_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	message_label.clip_text = true
	message_label.max_lines_visible = 2
	empty_add_button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	empty_add_button.clip_text = false
	_refresh_hints([])
	Ui.changed.connect(_on_ui_changed)
	refresh_texts()
	_apply_layout()


func _apply_layout() -> void:
	if header == null or carousel == null:
		return
	var geom_tab := _tab if _tab == 0 else 1
	geom = compute_geometry(geom_tab)
	header_geom = header.compute_layout(geom["header"])
	# Bottom navigation: three equal tabs (Systems / Recent / Favorites).
	var nav: Rect2 = geom.get("nav", Rect2())
	var nav_gap := 6.0
	var tab_w := floorf((nav.size.x - nav_gap * 2.0) / 3.0)
	var tab_rects: Array = []
	for i in 3:
		tab_rects.append(Rect2(nav.position.x + float(i) * (tab_w + nav_gap), nav.position.y, tab_w, nav.size.y))
	header_geom["tabs"] = tab_rects
	header_geom["tab_font"] = 10 if nav.size.x < 360.0 else 11
	header.apply_layout(header_geom)
	header.set_status(header.status_label.text if header.status_label != null else "")
	header.set_active_tab(_tab)
	# Search button lives in its own component; place it on the header's rect.
	var search_rect: Rect2 = header_geom.get("search", Rect2())
	search.button.position = search_rect.position
	search.button.size = search_rect.size
	search.button.clip_text = true
	var btn_font := int(header_geom.get("btn_font", MimiThemeFactory.FONT_SIZE))
	search.apply_font(btn_font)
	header.settings_button.add_theme_font_size_override("font_size", btn_font)
	# Compact ADD button next to SEARCH in the top bar (header style).
	var add_font := btn_font
	var add_pad := 20.0 if geom["wide"] < 375.0 else 22.0
	var add_text := Locale.t("home.add_short")
	var add_w := TextFit.measure(add_text, add_font) + add_pad
	var settings_rect: Rect2 = header_geom.get("settings", Rect2())
	# Shrink the label font if the narrowest phone width is tight.
	while add_w > settings_rect.position.x - (search_rect.end.x + 6.0) - 4.0 and add_font > 8:
		add_font -= 1
		add_w = TextFit.measure(add_text, add_font) + add_pad
	var add_rect := Rect2(search_rect.end.x + 6.0, search_rect.position.y, add_w, search_rect.size.y)
	geom["add"] = add_rect
	add_button.position = add_rect.position
	add_button.size = add_rect.size
	add_button.text = add_text
	add_button.add_theme_font_size_override("font_size", add_font)
	add_button.visible = not _empty
	# Install call-to-action stays visible on a fresh (empty) library too.
	_install_button.visible = _install_visible
	if _install_visible:
		_install_button.position = geom["install"].position
		_install_button.size = geom["install"].size
	empty_add_button.position = empty_add_rect().position
	empty_add_button.size = empty_add_rect().size
	message_label.position = geom["message"].position
	message_label.size = geom["message"].size
	hints.visible = false
	hints.position = Rect2(0, 0, 0, 0).position
	hints.size = Vector2.ZERO
	var body: Rect2 = geom["body"]
	carousel.system_row.position = geom["systems"].position
	carousel.system_row.size = geom["systems"].size
	carousel.system_row.visible = _tab == 0
	carousel.game_row.position = body.position
	carousel.game_row.size = body.size
	carousel.game_row.clip_contents = true
	carousel.game_title.visible = false
	carousel.game_title.position = geom["title"].position
	carousel.game_title.size = Vector2(geom["title"].size.x, 0)
	var empty_block := _empty_block()
	var empty_label_rect: Rect2 = empty_block["label"]
	carousel.empty_label.position = empty_label_rect.position
	carousel.empty_label.size = empty_label_rect.size
	carousel.empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	carousel.empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	carousel.empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	carousel.empty_label.clip_text = true
	carousel.empty_label.max_lines_visible = -1
	carousel.empty_label.add_theme_font_size_override("font_size", MimiThemeFactory.SMALL_FONT_SIZE if _is_compact() else MimiThemeFactory.FONT_SIZE)
	queue_redraw()


func _style_button(button: Button) -> void:
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.clip_text = true
	var normal := MimiThemeFactory.button_box(MimiPalette.DEEP, MimiPalette.ACCENT, 1, 10, 6)
	var hover := MimiThemeFactory.button_box(MimiPalette.SLATE, MimiPalette.WHITE, 1, 10, 6)
	var pressed := MimiThemeFactory.button_box(MimiPalette.ACCENT, MimiPalette.WHITE, 1, 10, 6)
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", pressed)
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	button.add_theme_color_override("font_color", MimiPalette.WHITE)
	button.add_theme_color_override("font_hover_color", MimiPalette.WHITE)
	button.add_theme_color_override("font_pressed_color", MimiPalette.INK)


func refresh_texts() -> void:
	if add_button == null:
		return
	add_button.text = Locale.t("home.add_games")
	empty_add_button.text = Locale.t("home.add_games")
	if _install_button != null:
		_install_button.text = Locale.t("settings.install_app")
	var font_size := _button_font_size()
	add_button.add_theme_font_size_override("font_size", font_size)
	empty_add_button.add_theme_font_size_override("font_size", font_size + 2)
	_install_button.add_theme_font_size_override("font_size", font_size)
	message_label.add_theme_font_size_override("font_size", MimiThemeFactory.FONT_SIZE if not _is_compact() else MimiThemeFactory.SMALL_FONT_SIZE)
	_apply_layout()
	_refresh_hints(_last_actions)


func _is_compact() -> bool:
	return Ui.is_short() and not Ui.is_portrait()


func _button_font_size() -> int:
	return MimiThemeFactory.SMALL_FONT_SIZE if _is_compact() else MimiThemeFactory.FONT_SIZE


func _header_two_rows(wide: float) -> bool:
	return Ui.is_portrait() or wide < 700.0


## Responsive Home geometry for the current window: Android-style single-row
## top bar, scrollable content and a bottom navigation bar. Shared by Home for
## card placement and by the layout for chrome placement.
func compute_geometry(tab: int) -> Dictionary:
	var size := Ui.size
	var safe := Ui.safe_rect()
	var portrait := Ui.is_portrait()
	var compact := _is_compact()
	var margin := 10.0 if compact else 12.0
	var wide := maxf(120.0, safe.size.x - margin * 2.0)
	var nav_h := 48.0 if compact else 56.0
	var nav_rect := Rect2(safe.position.x + margin, safe.end.y - nav_h, wide, nav_h)
	var header_h := 48.0 if compact and not portrait else 56.0
	var header_rect := Rect2(safe.position.x + margin, safe.position.y + (2.0 if compact else 4.0), wide, header_h)
	# Small status/message band sits just above the bottom navigation bar.
	var msg_h := 22.0 if compact else 26.0
	var message_rect := Rect2(safe.position.x + margin, nav_rect.position.y - msg_h - 2.0, wide, msg_h)
	var top_limit := message_rect.position.y - 4.0
	var install_h := 44.0 if compact else 48.0
	var install_rect := Rect2()
	if _install_visible:
		install_rect = Rect2(safe.position.x + margin, top_limit - install_h, wide, install_h)
		top_limit = install_rect.position.y - 4.0
	var add_rect := Rect2()
	var content_top := header_rect.end.y + (4.0 if compact else 6.0)
	var content := Rect2(safe.position.x + margin, content_top, wide, maxf(80.0, top_limit - content_top))
	var systems_h := (100.0 if portrait else (44.0 if compact else 50.0))
	var systems_rect := Rect2()
	var body_top := content.position.y
	if tab == 0:
		systems_rect = Rect2(content.position.x, content.position.y, content.size.x, systems_h)
		body_top = systems_rect.end.y + (6.0 if compact else 8.0)
	var body_rect := Rect2(content.position.x, body_top, content.size.x, maxf(60.0, content.end.y - body_top))
	# No separate title row: captions live inside the cover tiles (Android
	# list style); title_rect is kept zero-height for debug compatibility.
	var title_rect := Rect2(content.position.x, content.end.y, content.size.x, 0.0)
	var gap := 10.0 if not compact else 8.0
	var cols := 3
	if not portrait:
		if compact:
			cols = 6 if body_rect.size.x >= 720.0 else 5
		else:
			cols = 5 if body_rect.size.x >= 760.0 else 4
	var card_w := floorf((body_rect.size.x - gap * float(cols - 1)) / float(cols))
	var card_h := roundf(card_w * 4.0 / 3.0)
	if not portrait:
		# In short landscape windows keep one full row visible and scroll.
		card_h = clampf(card_h, 110.0, maxf(110.0, body_rect.size.y - 2.0))
		if card_h < card_w * 0.9:
			card_w = floorf(card_h * 0.9)
		else:
			card_w = card_h * 0.75
		var total_w := cols * card_w + gap * (cols - 1)
		if total_w > body_rect.size.x:
			cols = maxi(1, int(floorf((body_rect.size.x + gap) / (card_w + gap))))
	var visible_rows := maxi(1, int(floorf((body_rect.size.y + gap) / (card_h + gap))))
	var grid := {
		"cols": cols, "rows": visible_rows, "card": Vector2(card_w, card_h), "gap": gap,
		"origin": body_rect.position,
	}
	return {
		"size": size, "portrait": portrait, "compact": compact, "two_rows": false,
		"margin": margin, "wide": wide, "header": header_rect, "hints": Rect2(),
		"add": add_rect, "install": install_rect, "message": message_rect,
		"content": content, "systems": systems_rect, "title": title_rect, "body": body_rect,
		"grid": grid, "rail": {}, "body_top": body_top,
		"nav": nav_rect, "nav_h": nav_h,
	}


## Empty-state block: wrapped hint label above a large ADD GAMES button,
## centered in the body region and never overlapping each other.
func _empty_block() -> Dictionary:
	var body: Rect2 = geom.get("body", Ui.content_rect())
	var compact := _is_compact()
	var label_w := minf(body.size.x - 16.0, 440.0 if not compact else 620.0)
	var btn_h := 44.0 if compact else 56.0
	var gap := 6.0 if compact else 12.0
	var label_fs := MimiThemeFactory.SMALL_FONT_SIZE if compact else MimiThemeFactory.FONT_SIZE
	var hint_h := TextFit.required_height(Locale.t("home.empty_hint"), label_w, label_fs) + label_fs + 4
	var want_label_h := minf(maxf(hint_h, 24.0), 64.0 if compact else 96.0)
	if not compact and label_fs <= 12:
		want_label_h = minf(maxf(hint_h, 24.0), 112.0)
	var label_h := clampf(body.size.y - btn_h - gap, 18.0, want_label_h)
	var block_h := label_h + gap + btn_h
	var top := body.position.y + maxf(0.0, (body.size.y - block_h) * 0.5)
	var label_rect := Rect2(body.position.x + (body.size.x - label_w) * 0.5, top, label_w, label_h)
	var btn_w := minf(360.0, maxf(140.0, body.size.x - 24.0))
	var btn_rect := Rect2(body.position.x + (body.size.x - btn_w) * 0.5, top + label_h + gap, btn_w, btn_h)
	return { "label": label_rect, "button": btn_rect }


func empty_add_rect() -> Rect2:
	return _empty_block()["button"]


func _on_ui_changed() -> void:
	_apply_layout()


func set_tab(tab: int) -> void:
	_tab = tab
	_apply_layout()


func set_installable(visible_now: bool) -> void:
	if _install_visible == visible_now:
		return
	_install_visible = visible_now
	_apply_layout()


func is_install_visible() -> bool:
	return _install_visible and _install_button != null and _install_button.visible


func _refresh_hints(actions: Array) -> void:
	_last_actions = actions.duplicate(true)
	if actions.is_empty():
		actions = HINT_ACTIONS.duplicate(true)
	hints.set_actions(actions)
	hints.set_show_on_touch(true)


func set_empty(empty: bool) -> void:
	var changed := _empty != empty
	_empty = empty
	# Always apply visibility: a fresh Home instance built from the scene has
	# EmptyAddButton visible by default even when the library is not empty.
	empty_add_button.visible = empty
	if changed:
		_apply_layout()


func update_hints(is_empty_library: bool, tab: int) -> void:
	var actions: Array = []
	if is_empty_library:
		actions = [
			{ "text": "home.add_games", "action": "mimi_menu", "keyboard": "TAB" },
		]
	elif tab == 0:
		actions = HINT_ACTIONS.duplicate(true)
	else:
		actions = [
			{ "text": "action.play", "action": "mimi_accept", "keyboard": "ENTER" },
			{ "text": "action.back", "action": "mimi_back", "keyboard": "ESC", "touch": false },
			{ "text": "action.settings", "action": "mimi_y", "keyboard": "V" },
			{ "text": "action.tabs", "action": "mimi_l", "keyboard": "Q / E", "touch": false },
		]
	_refresh_hints(actions)
