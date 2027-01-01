extends Control

## Switch-style responsive home: system strip on top, game rail (landscape)
## or paged cover grid (portrait) below. Controller, keyboard, mouse and touch
## all work; horizontal swipes change the selected system/game, vertical
## swipes page through the portrait grid. Tabs: SYSTEMS / RECENT / FAVORITES
## (L/R or tap). ADD GAMES opens the browser file picker; INSTALL APP calls the
## PWA install prompt when Chrome offers it. Imported ROMs live in the JS
## IndexedDB library.

signal play_requested(core_path: String, rom_path: String, system: String)
signal play_fresh_requested(core_path: String, rom_path: String, system: String)
signal settings_requested

const CardButton = preload("res://src/ui/components/card_button.gd")
const StateStore = preload("res://src/ui/player/state_store.gd")
const NavRepeat = preload("res://src/ui/models/nav_repeat.gd")
const CoreCatalog = preload("res://src/core/core_catalog.gd")
const HomeLayoutScene = preload("res://src/ui/home/home_layout.tscn")
const WebBridge = preload("res://src/web/web_bridge.gd")
const TextFit = preload("res://src/ui/models/text_fit.gd")
const MimiModal = preload("res://src/ui/components/mimi_modal.gd")

const SWIPE_THRESHOLD := 26.0
const SWIPE_SUPPRESS_MS := 250
const TOUCH_SLOP := 10.0
const LONG_PRESS_MS := 550
const SCROLL_FRICTION := 5.0
const MAX_FLING_SPEED := 3200.0
const TAB_SYSTEMS := 0
const TAB_RECENT := 1
const TAB_FAVORITES := 2
const TAB_COUNT := 3
const PAGE_JUMP := 10
const INSTALL_POLL_SEC := 0.4

var _systems: Array[String] = []
var _games: Array = []
var _recent: Array = []
var _favorites: Array = []
var _system_index := 0
var _game_index := 0
var _recent_index := 0
var _favorite_index := 0
var _tab := TAB_FAVORITES
var _focus_games := false
var _message_key := ""
var _message_args: Array = []
var _query := ""
var _layout: Control
var _header: Control
var _carousel: Control
var _search: Control
var _bridge: WebBridge

var _clock_label: Label
var _status_label: Label
var _status_text := ""
var _settings_button: Button
var _add_button: Button
var _empty_add_button: Button
var _tab_buttons: Array[Button] = []
var _tab_style_selected: StyleBoxFlat
var _tab_style_normal: StyleBoxFlat
var _tab_style_hover: StyleBoxFlat
var _tab_style_pressed: StyleBoxFlat
var _tab_style_empty: StyleBoxEmpty
var _system_row: Control
var _game_row: Control
var _game_card_pool: Array = []
var _game_title: Label
var _empty_label: Label
var _message_label: Label
var _hints: Label
var _system_cards: Array = []

## App can pass the previous Home navigation snapshot before adding the node,
## so returning from Settings or a game keeps the last tab/selection.
var initial_state: Dictionary = {}

var _last_clock := ""
var _swipe_index := -1
var _swipe_start := Vector2.ZERO
var _suppress_card_until_ms := 0
var _nav := NavRepeat.new()
var _install_accum := 0.0
var _install_offered := false
# Android-style vertical fling scrolling of the game grid.
var _scroll_offset := 0.0
var _scroll_velocity := 0.0
var _scroll_dragging := false
var _scroll_horizontal := false
var _scroll_last_y := 0.0
var _scroll_last_t := 0
var _scroll_touch_index := -1
var _long_press_card := -1
var _touch_down_ms := 0
# Long-press bottom action sheet (Play / Favorite / Cancel).
var _favorite_sheet: Control
var _sheet_title: Label
var _sheet_play: Button
var _sheet_favorite: Button
var _sheet_cancel: Button
var _sheet_system := ""
var _sheet_path := ""
var _sheet_title_text := ""
# Quick-resume bottom sheet (Continue / Start fresh / Cancel).
var _resume_sheet: Control
var _resume_title: Label
var _resume_continue: Button
var _resume_new: Button
var _resume_cancel: Button
var _resume_system := ""
var _resume_path := ""
var _resume_title_text := ""


func _ready() -> void:
	if not initial_state.is_empty():
		_restore_nav_state(initial_state)
	_bridge = WebBridge.new()
	_build_layout()
	Library.changed.connect(_on_library_changed)
	Library.import_finished.connect(_on_import_finished)
	Locale.locale_changed.connect(_on_locale_changed)
	Ui.changed.connect(_on_ui_changed)
	_refresh_all()
	_refresh_labels()
	_build_favorite_sheet()
	_build_resume_sheet()
	_update_clock()


func _process(delta: float) -> void:
	_update_clock()
	_update_scroll_inertia(delta)
	_install_accum += delta
	if _install_accum >= INSTALL_POLL_SEC:
		_install_accum = 0.0
		_update_install_cta()


func _on_ui_changed() -> void:
	_swipe_index = -1
	_scroll_touch_index = -1
	_scroll_dragging = false
	_scroll_velocity = 0.0
	_scroll_offset = 0.0
	refresh_systems()
	refresh_games()
	_refresh_hints()
	_refresh_sheet_layout()


func _update_install_cta() -> void:
	if _layout == null or _bridge == null:
		return
	var can := false
	if _bridge.is_available() and not _bridge.is_standalone():
		can = _bridge.can_install()
	if can != _install_offered:
		_install_offered = can
		_layout.set_installable(can)
		Ui.request_redraw()


func _on_install_pressed() -> void:
	if _bridge == null or not _bridge.is_available():
		return
	Sfx.play("accept")
	if _bridge.can_install():
		_bridge.prompt_install()
		_set_message("settings.install_prompt")
	else:
		_set_message("settings.install_hint")
	_update_install_cta()


func _input(event: InputEvent) -> void:
	if _search != null and _search.is_open():
		return
	if _resume_sheet != null and _resume_sheet.visible:
		var resume_rect: Rect2 = _resume_sheet.panel.get_global_rect()
		if event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed and not resume_rect.has_point((event as InputEventScreenTouch).position):
			_close_resume_sheet()
		elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed and not resume_rect.has_point((event as InputEventMouseButton).position):
			_close_resume_sheet()
		return
	if _favorite_sheet != null and _favorite_sheet.visible:
		var panel_rect: Rect2 = _favorite_sheet.panel.get_global_rect()
		if event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed and not panel_rect.has_point((event as InputEventScreenTouch).position):
			_close_favorite_sheet()
		elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed and not panel_rect.has_point((event as InputEventMouseButton).position):
			_close_favorite_sheet()
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			if _swipe_index != -1:
				return
			_swipe_index = touch.index
			_scroll_touch_index = touch.index
			_swipe_start = touch.position
			_scroll_last_y = touch.position.y
			_scroll_last_t = Time.get_ticks_msec()
			_touch_down_ms = _scroll_last_t
			_scroll_dragging = false
			_scroll_horizontal = false
			_scroll_velocity = 0.0
			_long_press_card = _card_at_position(touch.position)
			return
		if touch.index != _swipe_index:
			return
		_swipe_index = -1
		_scroll_touch_index = -1
		var now := Time.get_ticks_msec()
		var delta := touch.position - _swipe_start
		if _scroll_dragging:
			_scroll_dragging = false
			_suppress_card_until_ms = now + 350
			if absf(_scroll_velocity) > 40.0:
				_scroll_velocity = clampf(_scroll_velocity, -MAX_FLING_SPEED, MAX_FLING_SPEED)
			else:
				_scroll_velocity = 0.0
			_long_press_card = -1
			return
		if _scroll_horizontal and absf(delta.x) >= SWIPE_THRESHOLD:
			_suppress_card_until_ms = now + SWIPE_SUPPRESS_MS
			_message_key = ""
			var step := 1 if delta.x < 0.0 else -1
			_set_tab(wrapi(_tab + step, 0, TAB_COUNT))
			_long_press_card = -1
			return
		if absf(delta.x) >= SWIPE_THRESHOLD and absf(delta.x) > absf(delta.y) * 1.2:
			_suppress_card_until_ms = now + SWIPE_SUPPRESS_MS
			_message_key = ""
			var step2 := 1 if delta.x < 0.0 else -1
			_set_tab(wrapi(_tab + step2, 0, TAB_COUNT))
			_long_press_card = -1
			return
		# Long press on a game tile opens the Android-style action sheet.
		if _long_press_card >= 0 and now - _touch_down_ms >= LONG_PRESS_MS and delta.length() < TOUCH_SLOP * 1.5:
			var card_index := _long_press_card
			_suppress_card_until_ms = now + 450
			_long_press_card = -1
			_open_favorite_sheet(card_index)
			return
		_long_press_card = -1
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index != _swipe_index:
			return
		_update_scroll_drag(drag.position)


func _body_rect() -> Rect2:
	if _layout == null:
		return Rect2()
	return _layout.geom.get("body", Rect2())


func _update_scroll_drag(position: Vector2) -> void:
	var total := position - _swipe_start
	if not _scroll_dragging and not _scroll_horizontal:
		if total.length() < TOUCH_SLOP:
			return
		if absf(total.x) > absf(total.y) * 1.3:
			_scroll_horizontal = true
			_long_press_card = -1
			return
		if not _body_rect().has_point(_swipe_start):
			return
		_scroll_dragging = true
		_scroll_velocity = 0.0
		_scroll_last_y = _swipe_start.y
		_scroll_last_t = Time.get_ticks_msec()
		_suppress_card_until_ms = Time.get_ticks_msec() + 350
		_long_press_card = -1
	if not _scroll_dragging:
		return
	var now := Time.get_ticks_msec()
	var dt := maxf(0.001, float(now - _scroll_last_t) / 1000.0)
	var dy := position.y - _scroll_last_y
	_scroll_last_y = position.y
	_scroll_last_t = now
	_scroll_offset = clampf(_scroll_offset - dy, 0.0, _grid_max_scroll())
	var instant_v := dy / dt
	_scroll_velocity = lerpf(_scroll_velocity, instant_v, 0.55)
	_render_grid(true)


func _update_scroll_inertia(delta: float) -> void:
	if _scroll_dragging or _layout == null:
		return
	if absf(_scroll_velocity) <= 8.0:
		_scroll_velocity = 0.0
		return
	_scroll_offset = clampf(_scroll_offset - _scroll_velocity * delta, 0.0, _grid_max_scroll())
	_scroll_velocity *= exp(-SCROLL_FRICTION * delta)
	if _scroll_offset <= 0.0 or _scroll_offset >= _grid_max_scroll():
		_scroll_velocity = 0.0
	_render_grid(true)
	Ui.request_redraw()


func _grid_max_scroll() -> float:
	if _layout == null or _games.is_empty():
		return 0.0
	var geom: Dictionary = _layout.geom
	var grid: Dictionary = geom.get("grid", {})
	var cols := maxi(1, int(grid.get("cols", 3)))
	var card_size: Vector2 = grid.get("card", Vector2.ZERO)
	var gap: float = float(grid.get("gap", 10.0))
	var body: Rect2 = geom.get("body", Rect2())
	var rows := int(ceil(float(_games.size()) / float(cols)))
	var content_h := float(rows) * card_size.y + float(maxi(0, rows - 1)) * gap
	return maxf(0.0, content_h - body.size.y + 2.0)


func _card_at_position(position: Vector2) -> int:
	if _carousel == null or _layout == null or _games.is_empty():
		return -1
	var body: Rect2 = _layout.geom.get("body", Rect2())
	if not body.has_point(position):
		return -1
	for raw: Variant in _game_card_pool:
		var card := raw as Control
		if card == null or not card.visible:
			continue
		var rect := Rect2(body.position + card.position, card.size)
		if rect.has_point(position):
			return int(card.get_meta("index", -1))
	return -1


func _reset_scroll() -> void:
	_scroll_offset = 0.0
	_scroll_velocity = 0.0
	_scroll_dragging = false
	_scroll_horizontal = false
	_long_press_card = -1


func _is_grid_mode() -> bool:
	return _layout != null and bool(_layout.geom.get("portrait", false))


func _grid_cols() -> int:
	if _layout == null:
		return 3
	var grid: Dictionary = _layout.geom.get("grid", {})
	return maxi(1, int(grid.get("cols", 3)))


func _unhandled_input(event: InputEvent) -> void:
	var fresh := _nav.is_new_press(event)
	if _search != null and _search.is_open():
		return
	if _resume_sheet != null and _resume_sheet.visible:
		if event.is_action_pressed("mimi_back") or event.is_action_pressed("ui_cancel"):
			_close_resume_sheet()
			get_viewport().set_input_as_handled()
		return
	if _favorite_sheet != null and _favorite_sheet.visible:
		if event.is_action_pressed("mimi_back") or event.is_action_pressed("ui_cancel"):
			_close_favorite_sheet()
			get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN or mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			var step := 90.0 if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN else -90.0
			_scroll_offset = clampf(_scroll_offset + step, 0.0, _grid_max_scroll())
			_scroll_velocity = 0.0
			_render_grid(true)
			get_viewport().set_input_as_handled()
			return
	if event.is_action_pressed("mimi_l") or event.is_action_pressed("mimi_r"):
		if not fresh:
			get_viewport().set_input_as_handled()
			return
		var step := -1 if event.is_action_pressed("mimi_l") else 1
		_set_tab(wrapi(_tab + step, 0, TAB_COUNT))
	elif event.is_action_pressed("mimi_right"):
		if not fresh:
			get_viewport().set_input_as_handled()
			return
		_move(1)
	elif event.is_action_pressed("mimi_left"):
		if not fresh:
			get_viewport().set_input_as_handled()
			return
		_move(-1)
	elif event.is_action_pressed("mimi_r2") or event.is_action_pressed("mimi_l2"):
		if not fresh:
			get_viewport().set_input_as_handled()
			return
		_move_by(PAGE_JUMP if event.is_action_pressed("mimi_r2") else -PAGE_JUMP)
	elif event.is_action_pressed("mimi_down") or event.is_action_pressed("mimi_up"):
		if not fresh:
			get_viewport().set_input_as_handled()
			return
		_handle_vertical(1 if event.is_action_pressed("mimi_down") else -1)
	elif event.is_action_pressed("mimi_accept"):
		_accept()
	elif event.is_action_pressed("mimi_back"):
		_back()
	elif event.is_action_pressed("mimi_y"):
		Sfx.play("accept")
		settings_requested.emit()
	elif event.is_action_pressed("mimi_x"):
		_toggle_favorite()
	elif event.is_action_pressed("mimi_menu"):
		_on_add_games_pressed()
	elif event.is_action_pressed("mimi_select"):
		_open_search()
	else:
		return
	get_viewport().set_input_as_handled()


## Up/down: in the portrait cover grid this moves a row (or leaves the grid
## for the system strip); otherwise the SYSTEMS tab toggles zones.
func _handle_vertical(direction: int) -> void:
	if not _is_grid_mode():
		_switch_zone()
		return
	if _tab == TAB_SYSTEMS and not _focus_games:
		_switch_zone()
		return
	if _games.is_empty():
		return
	var step := direction * _grid_cols()
	var index := _current_grid_index()
	var target := index + step
	if target < 0 and _tab == TAB_SYSTEMS:
		# Moving up from the first row returns to the system cards.
		_switch_zone()
		return
	target = clampi(target, 0, _games.size() - 1)
	if target == index:
		return
	_set_grid_index(target)
	Sfx.play("move")
	refresh_games()
	_refresh_hints()


func _current_grid_index() -> int:
	if _tab == TAB_RECENT:
		return _recent_index
	if _tab == TAB_FAVORITES:
		return _favorite_index
	return _game_index


func _set_grid_index(index: int) -> void:
	if _tab == TAB_RECENT:
		_recent_index = index
	elif _tab == TAB_FAVORITES:
		_favorite_index = index
	else:
		_game_index = index
		_focus_games = true


func _move_grid(direction: int) -> void:
	if _games.is_empty():
		return
	var cols := _grid_cols()
	var target := clampi(_current_grid_index() + direction * cols, 0, _games.size() - 1)
	if target == _current_grid_index():
		return
	_set_grid_index(target)
	Sfx.play("move")
	refresh_games()
	_refresh_hints()


func _build_layout() -> void:
	_layout = HomeLayoutScene.instantiate()
	_layout.name = "HomeLayout"
	add_child(_layout)
	# Sync the layout with the tab restored from initial_state (e.g. Systems).
	_layout.set_tab(_tab)
	_header = _layout.header
	_carousel = _layout.carousel
	_search = _layout.search
	_clock_label = _header.clock_label
	_status_label = _header.status_label
	_settings_button = _header.settings_button
	_add_button = _layout.add_button
	_empty_add_button = _layout.empty_add_button
	_tab_buttons = _header.tab_buttons
	_tab_style_selected = _header.tab_style_selected
	_tab_style_normal = _header.tab_style_normal
	_tab_style_hover = _header.tab_style_hover
	_tab_style_pressed = _header.tab_style_pressed
	_tab_style_empty = _header.tab_style_empty
	_system_row = _carousel.system_row
	_game_row = _carousel.game_row
	_game_card_pool = _carousel.game_card_pool
	_game_title = _carousel.game_title
	_empty_label = _carousel.empty_label
	_message_label = _layout.message_label
	_hints = _layout.hints
	_header.tab_pressed.connect(_on_tab_pressed)
	_header.settings_pressed.connect(_on_settings_pressed)
	_search.search_requested.connect(_on_search_pressed)
	_search.query_changed.connect(_on_search_accepted)
	_carousel.system_card_pressed.connect(_on_system_card_pressed)
	_carousel.game_card_pressed.connect(_on_game_card_pressed)
	_carousel.favorite_badge_pressed.connect(_on_favorite_badge_pressed)
	_layout.add_games_pressed.connect(_on_add_games_pressed)
	_layout.install_pressed.connect(_on_install_pressed)
	_search.keyboard.cancelled.connect(_request_back_guard_refresh)


func _on_library_changed() -> void:
	if not is_inside_tree():
		return
	_refresh_all()


func _on_import_finished(status: Dictionary) -> void:
	var added := int(status.get("added", 0))
	var duplicates := int(status.get("skippedDuplicates", 0))
	var errors: Array = status.get("errors", []) if status.get("errors", []) is Array else []
	if not errors.is_empty():
		_set_message("home.import_errors", [errors.size()])
	elif added > 0:
		_set_message("home.import_added", [added])
	elif duplicates > 0:
		_set_message("home.import_duplicates")
	else:
		_set_message("home.import_none")
	_refresh_all()


func _refresh_all() -> void:
	_systems = Library.get_systems()
	_recent = Library.get_recent_games()
	_favorites = Library.get_visible_favorites(Config.get_favorite_games())
	_system_index = clampi(_system_index, 0, maxi(_systems.size() - 1, 0))
	_recent_index = clampi(_recent_index, 0, maxi(_recent.size() - 1, 0))
	_favorite_index = clampi(_favorite_index, 0, maxi(_favorites.size() - 1, 0))
	refresh_games()
	refresh_systems()
	_refresh_tabs()
	_refresh_hints()


func _restore_nav_state(state: Dictionary) -> void:
	_tab = clampi(int(state.get("tab", TAB_FAVORITES)), 0, TAB_COUNT - 1)
	_system_index = maxi(0, int(state.get("system_index", 0)))
	_game_index = maxi(0, int(state.get("game_index", 0)))
	_recent_index = maxi(0, int(state.get("recent_index", 0)))
	_favorite_index = maxi(0, int(state.get("favorite_index", 0)))
	_focus_games = bool(state.get("focus_games", _tab == TAB_SYSTEMS))


func get_nav_state() -> Dictionary:
	return {
		"tab": _tab,
		"system_index": _system_index,
		"game_index": _game_index,
		"recent_index": _recent_index,
		"favorite_index": _favorite_index,
		"focus_games": _focus_games,
	}


func _refresh_labels() -> void:
	_layout.refresh_texts()
	_search.refresh_texts()
	_header.refresh_texts(_tab)
	_refresh_sheet_texts()
	_refresh_sheet_layout()
	_refresh_message()


func _refresh_tabs() -> void:
	if _header != null:
		_header.set_active_tab(_tab)


func _filter_entries(entries: Array) -> Array:
	if _query.is_empty():
		return entries
	var out: Array = []
	for raw_entry: Variant in entries:
		if raw_entry is Dictionary and str((raw_entry as Dictionary).get("title", "")).to_lower().contains(_query):
			out.append(raw_entry)
	return out


func refresh_games() -> void:
	if _layout == null or _carousel == null:
		return
	var geom: Dictionary = _layout.geom
	var selected_index := _game_index
	if _tab == TAB_RECENT:
		_recent = _filter_entries(Library.get_recent_games())
		_recent_index = clampi(_recent_index, 0, maxi(_recent.size() - 1, 0))
		_games = _recent
		selected_index = _recent_index
	elif _tab == TAB_FAVORITES:
		_favorites = _filter_entries(Library.get_visible_favorites(Config.get_favorite_games()))
		_favorite_index = clampi(_favorite_index, 0, maxi(_favorites.size() - 1, 0))
		_games = _favorites
		selected_index = _favorite_index
	else:
		_games = [] if _systems.is_empty() else _filter_entries(Library.get_games(_systems[_system_index]))
		_game_index = clampi(_game_index, 0, maxi(_games.size() - 1, 0))
		selected_index = _game_index
	var empty_key := "home.no_games"
	if not _query.is_empty():
		empty_key = "home.no_matches"
	elif _tab == TAB_RECENT:
		empty_key = "home.no_recent"
	elif _tab == TAB_FAVORITES:
		empty_key = "home.no_favorites"
	var library_empty := Library.get_total_games() == 0 and _query.is_empty()
	if library_empty:
		empty_key = "home.empty_hint"
	_empty_label.text = Locale.t(empty_key)
	_empty_label.visible = _games.is_empty()
	_layout.set_empty(library_empty)
	_game_title.text = ""
	_game_title.visible = false
	if _games.is_empty():
		_carousel.begin_game_refresh()
		_reset_scroll()
		Ui.request_redraw()
		return
	_render_grid(false)


## Renders the visible slice of the scrollable cover grid (portrait and
## landscape alike) with one-row buffer above and below the viewport.
func _render_grid(during_scroll: bool) -> void:
	if _layout == null or _carousel == null or _games.is_empty():
		return
	var geom: Dictionary = _layout.geom
	var grid: Dictionary = geom.get("grid", {})
	var cols := maxi(1, int(grid.get("cols", 3)))
	var card_size: Vector2 = grid.get("card", Vector2(120, 160))
	var gap: float = float(grid.get("gap", 10.0))
	var body: Rect2 = geom.get("body", Rect2())
	var row_h := card_size.y + gap
	var total_rows := int(ceil(float(_games.size()) / float(cols)))
	var content_h := float(total_rows) * card_size.y + float(maxi(0, total_rows - 1)) * gap
	var max_scroll := maxf(0.0, content_h - body.size.y + 2.0)
	_scroll_offset = clampf(_scroll_offset, 0.0, max_scroll)
	var selected_index := _current_grid_index()
	if not during_scroll:
		# Keyboard / selection movement keeps the selected tile visible.
		var sel_row := selected_index / cols
		var top := float(sel_row) * row_h
		var bottom := top + card_size.y
		if top < _scroll_offset:
			_scroll_offset = top
		elif bottom > _scroll_offset + body.size.y:
			_scroll_offset = bottom - body.size.y
		_scroll_offset = clampf(_scroll_offset, 0.0, max_scroll)
	else:
		# While dragging, the selected tile follows the viewport (it never
		# stays off-screen, so debug/controller navigation has a target).
		var sel_row2 := selected_index / cols
		var top2 := float(sel_row2) * row_h
		var bottom2 := top2 + card_size.y
		if top2 < _scroll_offset - 0.5 or bottom2 > _scroll_offset + body.size.y + 0.5:
			var first_visible := clampi(int(floor((_scroll_offset + 4.0) / row_h)) * cols, 0, _games.size() - 1)
			_set_grid_index(first_visible)
			selected_index = first_visible
	# Title / selected-entry metadata is no longer a separate footer line.
	_game_title.text = ""
	_carousel.begin_game_refresh()
	var caption_font := 10 if card_size.x < 140.0 else MimiThemeFactory.SMALL_FONT_SIZE
	if bool(geom.get("compact", false)):
		caption_font = 9
	var total_w := float(cols) * card_size.x + float(cols - 1) * gap
	var offset_x := maxf(0.0, (body.size.x - total_w) * 0.5)
	var first_row := maxi(0, int(floor(_scroll_offset / row_h)) - 1)
	var last_row := mini(total_rows - 1, int(floor((_scroll_offset + body.size.y) / row_h)) + 1)
	var slot := 0
	for row in range(first_row, last_row + 1):
		for col in cols:
			var index := row * cols + col
			if index >= _games.size():
				break
			var entry: Dictionary = _games[index]
			var card: CardButton = _carousel.ensure_game_card(slot)
			slot += 1
			_carousel.clear_card_badge(card)
			card.set_art_texture(null)
			card.set_meta("index", index)
			card.set_meta("kind", "recent" if _tab == TAB_RECENT else ("favorite" if _tab == TAB_FAVORITES else "game"))
			card.position = Vector2(offset_x + float(col) * (card_size.x + gap), float(row) * row_h - _scroll_offset)
			card.size = card_size
			card.selected = index == selected_index
			card.set_tag_color(_entry_color(entry))
			_configure_game_card(card, entry, caption_font)
			card.visible = true
			if index == selected_index and not bool(geom.get("compact", false)):
				_carousel.configure_favorite_badge(card, card_size, _entry_system(entry), str(entry.get("path", "")), str(entry.get("title", "")))
	Ui.request_redraw()


func _configure_game_card(card: CardButton, entry: Dictionary, caption_font: int) -> void:
	var caption := card.get_caption_label()
	if caption != null:
		caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		caption.clip_text = true
		caption.add_theme_font_size_override("font_size", caption_font)
		caption.offset_left = 4
		caption.offset_top = 4
		caption.offset_right = -4
		caption.offset_bottom = -4
		caption.add_theme_color_override("font_color", MimiPalette.WHITE if card.selected else MimiPalette.MIST)
		if card.selected:
			caption.add_theme_color_override("font_shadow_color", MimiPalette.INK)
			caption.add_theme_constant_override("shadow_offset_x", 1)
			caption.add_theme_constant_override("shadow_offset_y", 1)
	card.set_caption(str(entry.get("title", "")))


func refresh_systems() -> void:
	if _layout == null or _carousel == null:
		return
	_carousel.clear_systems()
	_system_cards.clear()
	if _tab != TAB_SYSTEMS or _systems.is_empty():
		_system_row.visible = false
		return
	_system_row.visible = true
	var geom: Dictionary = _layout.geom
	var rect: Rect2 = geom.get("systems", Rect2())
	var portrait := bool(geom.get("portrait", false))
	var compact := bool(geom.get("compact", false))
	var count := _systems.size()
	var gap := 8.0
	if portrait:
		# 2x2 grid of large chips so every system is visible and >=48 px high.
		var cols := 2 if count > 1 else 1
		var rows := int(ceil(float(count) / float(cols)))
		var card_w := floorf((rect.size.x - gap * float(cols - 1)) / float(cols))
		var card_h := floorf((rect.size.y - gap * float(rows - 1)) / float(rows))
		for index in count:
			var col := index % cols
			var row := index / cols
			var card: CardButton = _carousel.add_system_card(_system_caption(index), Vector2(float(col) * (card_w + gap), float(row) * (card_h + gap)), Vector2(card_w, card_h), index == _system_index, _system_color(_system_sort_index(index)), index)
			_configure_system_card(card, 10 if card_w >= 150.0 else 9)
			_system_cards.append(card)
	else:
		# One row of four chips, left aligned inside the safe width.
		var cols2 := mini(count, 4)
		var card_w2 := 150.0 if not compact else 112.0
		var total_w := float(cols2) * card_w2 + float(cols2 - 1) * gap
		if total_w > rect.size.x:
			card_w2 = maxf(60.0, floorf((rect.size.x - float(cols2 - 1) * gap) / float(cols2)))
			total_w = float(cols2) * card_w2 + float(cols2 - 1) * gap
		var start_x := (rect.size.x - total_w) * 0.5
		for index in cols2:
			var card2: CardButton = _carousel.add_system_card(_system_caption(index), Vector2(start_x + float(index) * (card_w2 + gap), 0.0), Vector2(card_w2, rect.size.y), index == _system_index, _system_color(_system_sort_index(index)), index)
			_configure_system_card(card2, 10 if compact else MimiThemeFactory.SMALL_FONT_SIZE)
			_system_cards.append(card2)


func _system_caption(index: int) -> String:
	if index < 0 or index >= _systems.size():
		return ""
	var system := _systems[index]
	var label := system
	if system == "Game Boy Advance":
		label = "GBA"
	elif system == "Game Boy":
		label = "GB"
	var count := Library.get_games(system).size()
	if count > 0:
		return "%s\n%d" % [label, count]
	return label


func _system_sort_index(index: int) -> int:
	return index


func _configure_system_card(card: CardButton, caption_font: int) -> void:
	var caption := card.get_caption_label()
	if caption != null:
		caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		caption.clip_text = true
		caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		caption.add_theme_font_size_override("font_size", caption_font)
		caption.offset_left = 4
		caption.offset_top = 4
		caption.offset_right = -4
		caption.offset_bottom = -4


func _refresh_hints() -> void:
	var library_empty := Library.get_total_games() == 0
	if Library.is_scanning():
		_status_text = Locale.t("home.importing")
	elif not _query.is_empty():
		_status_text = Locale.t("home.search_count", [_games.size(), _query])
	elif _tab == TAB_RECENT:
		_status_text = Locale.t("home.recent_count_one") if _recent.size() == 1 else Locale.t("home.recent_count", [_recent.size()])
	elif _tab == TAB_FAVORITES:
		_status_text = Locale.t("home.favorite_count_one") if _favorites.size() == 1 else Locale.t("home.favorite_count", [_favorites.size()])
	else:
		_status_text = "" if _systems.is_empty() else (Locale.t("home.game_count_one") if Library.get_total_games() == 1 else Locale.t("home.game_count", [Library.get_total_games()]))
	if _status_label != null:
		_status_label.text = _status_text
	if _header != null and _header.has_method("set_status"):
		_header.set_status(_status_text)
	if _layout != null:
		_layout.set_empty(library_empty and _query.is_empty())
		_layout.update_hints(library_empty, _tab)
	_refresh_message()


func _refresh_message() -> void:
	if _message_label == null:
		return
	if not _message_key.is_empty():
		_message_label.text = Locale.t(_message_key, _message_args)
		_message_label.add_theme_color_override("font_color", MimiPalette.ACCENT)
	elif not _status_text.is_empty():
		_message_label.text = _status_text
		_message_label.add_theme_color_override("font_color", MimiPalette.MIST)
	else:
		_message_label.text = ""
		_message_label.add_theme_color_override("font_color", MimiPalette.ACCENT)


func _set_message(key: String, args: Array = []) -> void:
	_message_key = key
	_message_args = args
	_refresh_message()


func _on_locale_changed() -> void:
	_refresh_labels()
	_refresh_all()
	refresh_games()


func _on_add_games_pressed() -> void:
	if Time.get_ticks_msec() < _suppress_card_until_ms:
		return
	Sfx.play("accept")
	var result: Dictionary = Library.start_import()
	if not bool(result.get("ok", false)):
		if str(result.get("error", "")) == "import_busy":
			_set_message("home.importing")
		else:
			_set_message("home.import_unavailable")
		return
	_set_message("home.import_choose")


func _on_tab_pressed(index: int) -> void:
	if Time.get_ticks_msec() < _suppress_card_until_ms:
		return
	if index == _tab:
		return
	_set_tab(index)


func _set_tab(index: int) -> void:
	var next := clampi(index, 0, TAB_COUNT - 1)
	if next == _tab:
		return
	_tab = next
	_focus_games = _tab != TAB_SYSTEMS
	_message_key = ""
	_message_args = []
	_nav.reset()
	Sfx.play("move")
	_layout.set_tab(_tab)
	_reset_scroll()
	if _favorite_sheet != null and _favorite_sheet.visible:
		_close_favorite_sheet()
	_refresh_message()
	refresh_systems()
	refresh_games()
	_refresh_tabs()
	_refresh_hints()
	_request_back_guard_refresh()


func _on_system_card_pressed(index: int) -> void:
	if Time.get_ticks_msec() < _suppress_card_until_ms:
		return
	if index < 0 or index >= _systems.size():
		return
	_system_index = index
	_game_index = 0
	_focus_games = true
	_reset_scroll()
	_set_message("")
	Sfx.play("move")
	refresh_games()
	refresh_systems()
	_refresh_hints()
	_request_back_guard_refresh()


## Single tap launches the game immediately (Android list behavior); long
## press opened the action sheet separately.
func _on_game_card_pressed(index: int) -> void:
	if _scroll_dragging or absf(_scroll_velocity) > 30.0:
		return
	if Time.get_ticks_msec() < _suppress_card_until_ms:
		return
	if index < 0 or index >= _games.size():
		return
	if _tab == TAB_RECENT:
		_recent_index = index
	elif _tab == TAB_FAVORITES:
		_favorite_index = index
	else:
		_game_index = index
	_focus_games = true
	_set_message("")
	_launch_game_index(index)


func _move_by(step: int) -> void:
	if step == 0:
		return
	_set_message("")
	if _tab == TAB_RECENT:
		if _recent.is_empty():
			return
		_recent_index = posmod(_recent_index + step, _recent.size())
		Sfx.play("move")
		refresh_games()
		_refresh_hints()
		return
	if _tab == TAB_FAVORITES:
		if _favorites.is_empty():
			return
		_favorite_index = posmod(_favorite_index + step, _favorites.size())
		Sfx.play("move")
		refresh_games()
		_refresh_hints()
		return
	if _focus_games:
		if _games.is_empty():
			return
		_game_index = posmod(_game_index + step, _games.size())
		Sfx.play("move")
		refresh_games()
		_refresh_hints()
		return
	if _systems.is_empty():
		return
	_system_index = posmod(_system_index + step, _systems.size())
	_game_index = 0
	_reset_scroll()
	Sfx.play("move")
	refresh_games()
	refresh_systems()
	_refresh_hints()


func _move(direction: int) -> void:
	_move_by(direction)


func _switch_zone() -> void:
	if _tab != TAB_SYSTEMS:
		return
	if _systems.is_empty() or _games.is_empty():
		return
	_focus_games = not _focus_games
	Sfx.play("move")
	refresh_systems()
	refresh_games()
	_request_back_guard_refresh()


func _accept() -> void:
	if Library.get_total_games() == 0 and _query.is_empty():
		_on_add_games_pressed()
		return
	if _tab == TAB_RECENT:
		_accept_saved_entry(_recent, _recent_index)
		return
	if _tab == TAB_FAVORITES:
		_accept_saved_entry(_favorites, _favorite_index)
		return
	if _systems.is_empty():
		return
	if not _focus_games:
		if not _games.is_empty():
			_focus_games = true
			Sfx.play("accept")
			refresh_systems()
			_request_back_guard_refresh()
		return
	if _games.is_empty():
		return
	_launch_game_index(_game_index)


func _launch_game_index(index: int) -> void:
	if index < 0 or index >= _games.size():
		return
	var entry: Dictionary = _games[index]
	var system := _entry_system(entry)
	var rom := str(entry.get("path", ""))
	_launch_entry(system, rom)


func _launch_entry(system: String, rom: String, skip_resume_prompt: bool = false) -> void:
	var core := Library.resolve_core(system)
	if core.is_empty() or not CoreCatalog.has_core(core):
		Sfx.play("error")
		_set_message("home.core_missing", [core])
		_refresh_hints()
		return
	if rom.is_empty() or not Library.path_exists(rom):
		Sfx.play("error")
		_set_message("home.recent_missing", [rom.get_file()])
		_refresh_hints()
		return
	if not skip_resume_prompt and Config.get_quick_resume():
		var game: Dictionary = Library.get_game_by_path(rom)
		var title := str(game.get("title", ""))
		if title.is_empty():
			title = rom.get_file().get_basename()
		var store := StateStore.new(rom, system, title)
		if store.has_resume_state():
			_open_resume_sheet(system, rom, title)
			return
	Sfx.play("launch")
	play_requested.emit(core, rom, system)


# ---- quick-resume sheet ----------------------------------------------------

func _build_resume_sheet() -> void:
	_resume_sheet = MimiModal.new()
	_resume_sheet.name = "ResumeSheet"
	_resume_sheet.visible = false
	add_child(_resume_sheet)
	var modal_state: Dictionary = _resume_sheet.get_ui_state()
	var dim := modal_state.get("dim") as ColorRect
	if dim != null:
		dim.color = Color(MimiPalette.INK.r, MimiPalette.INK.g, MimiPalette.INK.b, 0.72)
		dim.gui_input.connect(_on_resume_dim_input)
	_resume_sheet.panel.add_theme_stylebox_override("panel", MimiThemeFactory.button_box(MimiPalette.DEEP, MimiPalette.ACCENT, 2, 16.0, 14.0))
	var col: VBoxContainer = _resume_sheet.content
	col.add_theme_constant_override("separation", 10)
	_resume_title = Label.new()
	_resume_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_resume_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_resume_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_resume_title.clip_text = true
	_resume_title.max_lines_visible = 2
	MimiThemeFactory.style_body(_resume_title, MimiThemeFactory.SMALL_FONT_SIZE)
	_resume_title.add_theme_color_override("font_color", MimiPalette.WHITE)
	col.add_child(_resume_title)
	_resume_continue = _make_sheet_button("Continue")
	_resume_continue.pressed.connect(_on_resume_continue_pressed)
	col.add_child(_resume_continue)
	_resume_new = _make_sheet_button("StartFresh")
	_resume_new.pressed.connect(_on_resume_new_pressed)
	col.add_child(_resume_new)
	_resume_cancel = _make_sheet_button("Cancel")
	_resume_cancel.pressed.connect(_close_resume_sheet)
	col.add_child(_resume_cancel)
	_refresh_resume_texts()


func _refresh_resume_texts() -> void:
	if _resume_sheet == null:
		return
	_resume_continue.text = Locale.t("home.resume_continue")
	_resume_new.text = Locale.t("home.resume_new")
	_resume_cancel.text = Locale.t("home.sheet_cancel")
	_resume_title.text = Locale.t("home.resume_title", [_resume_title_text])


func _refresh_resume_layout() -> void:
	if _resume_sheet == null:
		return
	var safe := Ui.safe_rect()
	var margin := 12.0
	var width := maxf(120.0, safe.size.x - margin * 2.0)
	var height := minf(300.0, maxf(236.0, safe.size.y - margin * 2.0))
	var pos := Vector2(safe.position.x + margin, safe.end.y - height - 8.0)
	_resume_sheet.configure(Rect2(pos, Vector2(width, height)))
	var title_h := 44.0 if width < 400.0 else 34.0
	_resume_title.custom_minimum_size = Vector2(width - 32.0, title_h)
	var font_size := 11 if width < 400.0 else MimiThemeFactory.FONT_SIZE
	for button: Button in [_resume_continue, _resume_new, _resume_cancel]:
		button.add_theme_font_size_override("font_size", font_size)


func _open_resume_sheet(system: String, rom: String, title: String) -> void:
	_resume_system = system
	_resume_path = rom
	_resume_title_text = title
	_scroll_velocity = 0.0
	_refresh_resume_texts()
	_refresh_resume_layout()
	_resume_sheet.visible = true
	_resume_sheet.open(_search.get("button") if _search != null else null)
	_resume_continue.grab_focus()
	Sfx.play("move")
	_request_back_guard_refresh()


func _close_resume_sheet() -> void:
	if _resume_sheet == null or not _resume_sheet.visible:
		return
	_resume_sheet.close()
	_suppress_card_until_ms = Time.get_ticks_msec() + 250
	_request_back_guard_refresh()


func _on_resume_dim_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		_close_resume_sheet()


func _on_resume_continue_pressed() -> void:
	var system := _resume_system
	var path := _resume_path
	_close_resume_sheet()
	var core := Library.resolve_core(system)
	if core.is_empty():
		return
	Sfx.play("launch")
	play_requested.emit(core, path, system)


func _on_resume_new_pressed() -> void:
	var system := _resume_system
	var path := _resume_path
	var title := _resume_title_text
	_close_resume_sheet()
	var store := StateStore.new(path, system, title)
	store.delete_resume_state()
	var core := Library.resolve_core(system)
	if core.is_empty():
		return
	Sfx.play("launch")
	play_fresh_requested.emit(core, path, system)


func _accept_saved_entry(entries: Array, index: int) -> void:
	if entries.is_empty() or index < 0 or index >= entries.size():
		return
	var entry: Dictionary = entries[index]
	_launch_entry(str(entry.get("system", "")), str(entry.get("path", "")))


func _back() -> void:
	if _tab != TAB_SYSTEMS:
		Sfx.play("back")
		_set_tab(TAB_SYSTEMS)
		return
	if _focus_games:
		Sfx.play("back")
		_focus_games = false
		refresh_systems()
		refresh_games()
		_request_back_guard_refresh()


func _entry_system(entry: Dictionary) -> String:
	if _tab == TAB_SYSTEMS:
		return _systems[_system_index] if _system_index < _systems.size() else ""
	return str(entry.get("system", ""))


func _entry_color(entry: Dictionary) -> Color:
	if _tab != TAB_SYSTEMS:
		var system := str(entry.get("system", ""))
		return _system_color(maxi(0, _systems.find(system)))
	return _system_color(_system_index)


func _on_settings_pressed() -> void:
	if Time.get_ticks_msec() < _suppress_card_until_ms:
		return
	Sfx.play("accept")
	settings_requested.emit()


func _on_search_pressed() -> void:
	if Time.get_ticks_msec() < _suppress_card_until_ms:
		return
	_open_search()


func _open_search() -> void:
	if _search == null:
		return
	if Library.get_total_games() == 0:
		return
	_nav.reset()
	_search.open(_search.get("button"))
	_request_back_guard_refresh()


func _on_search_accepted(query: String) -> void:
	_query = query
	_game_index = 0
	_recent_index = 0
	_favorite_index = 0
	_reset_scroll()
	refresh_games()
	refresh_systems()
	_refresh_hints()
	_request_back_guard_refresh()
	Sfx.play("accept")


func _toggle_favorite() -> void:
	if _tab == TAB_RECENT:
		if _recent.is_empty():
			return
		var recent_entry: Dictionary = _recent[_recent_index]
		_set_favorite(str(recent_entry.get("system", "")), str(recent_entry.get("path", "")), str(recent_entry.get("title", "")))
		return
	if _tab == TAB_FAVORITES:
		if _favorites.is_empty():
			return
		var favorite_entry: Dictionary = _favorites[_favorite_index]
		_set_favorite(str(favorite_entry.get("system", "")), str(favorite_entry.get("path", "")), str(favorite_entry.get("title", "")))
		return
	if _systems.is_empty() or _games.is_empty():
		return
	var game: Dictionary = _games[_game_index]
	_set_favorite(_systems[_system_index], str(game.get("path", "")), str(game.get("title", "")))


func _on_favorite_badge_pressed(system: String, path: String, title: String) -> void:
	if Time.get_ticks_msec() < _suppress_card_until_ms:
		return
	_set_favorite(system, path, title)


func _set_favorite(system: String, path: String, title: String) -> void:
	if system.is_empty() or path.is_empty():
		return
	var favorite := Library.toggle_favorite(system, path, title)
	_favorites = Library.get_visible_favorites(Config.get_favorite_games())
	_favorite_index = clampi(_favorite_index, 0, maxi(_favorites.size() - 1, 0))
	Sfx.play("toggle" if favorite else "back")
	_set_message("home.favorite_added" if favorite else "home.favorite_removed")
	refresh_games()
	_refresh_hints()


func _build_favorite_sheet() -> void:
	_favorite_sheet = MimiModal.new()
	_favorite_sheet.name = "FavoriteSheet"
	_favorite_sheet.visible = false
	add_child(_favorite_sheet)
	var modal_state: Dictionary = _favorite_sheet.get_ui_state()
	var dim := modal_state.get("dim") as ColorRect
	if dim != null:
		dim.color = Color(MimiPalette.INK.r, MimiPalette.INK.g, MimiPalette.INK.b, 0.72)
		dim.gui_input.connect(_on_sheet_dim_input)
	_favorite_sheet.panel.add_theme_stylebox_override("panel", MimiThemeFactory.button_box(MimiPalette.DEEP, MimiPalette.ACCENT, 2, 16.0, 14.0))
	var col: VBoxContainer = _favorite_sheet.content
	col.add_theme_constant_override("separation", 10)
	_sheet_title = Label.new()
	_sheet_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sheet_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_sheet_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sheet_title.clip_text = true
	_sheet_title.max_lines_visible = 2
	MimiThemeFactory.style_body(_sheet_title, MimiThemeFactory.SMALL_FONT_SIZE)
	_sheet_title.add_theme_color_override("font_color", MimiPalette.WHITE)
	col.add_child(_sheet_title)
	_sheet_play = _make_sheet_button("Play")
	_sheet_play.pressed.connect(_on_sheet_play_pressed)
	col.add_child(_sheet_play)
	_sheet_favorite = _make_sheet_button("Favorite")
	_sheet_favorite.pressed.connect(_on_sheet_favorite_pressed)
	col.add_child(_sheet_favorite)
	_sheet_cancel = _make_sheet_button("Cancel")
	_sheet_cancel.pressed.connect(_close_favorite_sheet)
	col.add_child(_sheet_cancel)
	_refresh_sheet_texts()


func _make_sheet_button(node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.custom_minimum_size = Vector2(0.0, 52.0)
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.clip_text = true
	button.add_theme_stylebox_override("normal", MimiThemeFactory.button_box(MimiPalette.SLATE, MimiPalette.STEEL, 1, 10, 8))
	button.add_theme_stylebox_override("hover", MimiThemeFactory.button_box(MimiPalette.STEEL, MimiPalette.MIST, 1, 10, 8))
	button.add_theme_stylebox_override("pressed", MimiThemeFactory.button_box(MimiPalette.ACCENT, MimiPalette.WHITE, 1, 10, 8))
	button.add_theme_stylebox_override("focus", MimiThemeFactory.button_box(MimiPalette.SLATE, MimiPalette.ACCENT, 2, 10, 8))
	button.add_theme_color_override("font_color", MimiPalette.WHITE)
	button.add_theme_color_override("font_hover_color", MimiPalette.WHITE)
	button.add_theme_color_override("font_focus_color", MimiPalette.WHITE)
	button.add_theme_color_override("font_pressed_color", MimiPalette.INK)
	button.add_theme_font_size_override("font_size", MimiThemeFactory.FONT_SIZE)
	return button


func _refresh_sheet_texts() -> void:
	if _favorite_sheet == null:
		return
	_sheet_play.text = Locale.t("home.sheet_play")
	_sheet_cancel.text = Locale.t("home.sheet_cancel")
	var fav := Library.is_favorite(_sheet_system, _sheet_path)
	_sheet_favorite.text = Locale.t("home.sheet_favorite_remove" if fav else "home.sheet_favorite_add")
	_sheet_title.text = _sheet_title_text
	_refresh_resume_texts()


func _refresh_sheet_layout() -> void:
	if _resume_sheet != null:
		_refresh_resume_layout()
	if _favorite_sheet == null:
		return
	var safe := Ui.safe_rect()
	var margin := 12.0
	var width := maxf(120.0, safe.size.x - margin * 2.0)
	var height := minf(280.0, maxf(210.0, safe.size.y - margin * 2.0))
	var pos := Vector2(safe.position.x + margin, safe.end.y - height - 8.0)
	_favorite_sheet.configure(Rect2(pos, Vector2(width, height)))
	var title_h := 44.0 if width < 400.0 else 34.0
	_sheet_title.custom_minimum_size = Vector2(width - 32.0, title_h)
	var font_size := 11 if width < 400.0 else MimiThemeFactory.FONT_SIZE
	for button: Button in [_sheet_play, _sheet_favorite, _sheet_cancel]:
		button.add_theme_font_size_override("font_size", font_size)


func _open_favorite_sheet(index: int) -> void:
	if index < 0 or index >= _games.size():
		return
	var entry: Dictionary = _games[index]
	_sheet_system = _entry_system(entry)
	_sheet_path = str(entry.get("path", ""))
	_sheet_title_text = str(entry.get("title", ""))
	_scroll_velocity = 0.0
	_refresh_sheet_texts()
	_refresh_sheet_layout()
	_favorite_sheet.visible = true
	_favorite_sheet.open(_search.get("button") if _search != null else null)
	_sheet_play.grab_focus()
	Sfx.play("move")
	_request_back_guard_refresh()


func _close_favorite_sheet() -> void:
	if _favorite_sheet == null or not _favorite_sheet.visible:
		return
	_favorite_sheet.close()
	_suppress_card_until_ms = Time.get_ticks_msec() + 250
	_request_back_guard_refresh()


func _on_sheet_dim_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		_close_favorite_sheet()


func _on_sheet_play_pressed() -> void:
	var system := _sheet_system
	var path := _sheet_path
	_close_favorite_sheet()
	# Long-press "Play" launches directly, continuing from a quick-resume
	# snapshot when one exists instead of asking.
	_launch_entry(system, path, true)


func _on_sheet_favorite_pressed() -> void:
	var system := _sheet_system
	var path := _sheet_path
	var title := _sheet_title_text
	_close_favorite_sheet()
	_set_favorite(system, path, title)
	_refresh_sheet_texts()


func _request_back_guard_refresh() -> void:
	# Walk up to App (Home may be parented under the screen host container).
	var node: Node = get_parent()
	while node != null:
		if node.has_method("_update_back_guard"):
			node.call("_update_back_guard")
			return
		node = node.get_parent()


func is_modal_open() -> bool:
	if _favorite_sheet != null and _favorite_sheet.visible:
		return true
	if _resume_sheet != null and _resume_sheet.visible:
		return true
	return _search != null and _search.is_open()


func has_back_action() -> bool:
	# At the SYSTEMS root the browser/Android back gesture leaves the app
	# (back guard off); modal layers and other tabs intercept it first.
	if is_modal_open():
		return true
	if _tab != TAB_SYSTEMS:
		return true
	return false


## Android back gesture / browser back: close sheet/search, leave the current
## tab for Sistemas, or drop game focus before letting the browser exit.
func request_back() -> bool:
	if _resume_sheet != null and _resume_sheet.visible:
		_close_resume_sheet()
		return true
	if _favorite_sheet != null and _favorite_sheet.visible:
		_close_favorite_sheet()
		return true
	if _search != null and _search.is_open():
		_search.cancel()
		_request_back_guard_refresh()
		return true
	if _tab != TAB_SYSTEMS:
		_set_tab(TAB_SYSTEMS)
		return true
	if _focus_games:
		_back()
		return true
	return false


func _format_recent_time(stamp: int) -> String:
	if stamp <= 0:
		return "--"
	var bias_minutes := int(Time.get_time_zone_from_system().get("bias", 0))
	var local_text := Time.get_datetime_string_from_unix_time(stamp + bias_minutes * 60, true)
	if local_text.length() >= 16:
		return local_text.substr(5, 11)
	return local_text


func _system_color(index: int) -> Color:
	match posmod(index, 10):
		0: return MimiPalette.ACCENT
		1: return MimiPalette.SKY
		2: return MimiPalette.GOLD
		3: return MimiPalette.LIME
		4: return MimiPalette.VIOLET
		5: return MimiPalette.TEAL
		6: return MimiPalette.ORANGE
		7: return MimiPalette.ROSE
		8: return MimiPalette.GREEN
	return MimiPalette.ACCENT


func _update_clock() -> void:
	var now := Time.get_time_string_from_system().substr(0, 5)
	if now != _last_clock:
		_last_clock = now
		if _clock_label != null:
			_clock_label.text = now
			Ui.request_redraw()


func set_ui_state_for_test(field: String, value: Variant) -> void:
	match field:
		"system_index":
			_system_index = int(value)
		"game_index":
			_game_index = int(value)
		"recent_index":
			_recent_index = int(value)
		"favorite_index":
			_favorite_index = int(value)
		"focus_games":
			_focus_games = bool(value)
		_:
			push_warning("Home: unknown test state field '%s'." % field)


func get_debug_summary() -> Dictionary:
	var geom: Dictionary = _layout.geom if _layout != null else {}
	var game_rects: Array = []
	var body_pos: Vector2 = (geom.get("body", Rect2()) as Rect2).position
	for raw: Variant in _game_card_pool:
		var card := raw as Control
		if card == null or not card.visible:
			continue
		var idx := int(card.get_meta("index", -1))
		if idx < 0:
			continue
		game_rects.append({
			"index": idx, "x": body_pos.x + card.position.x, "y": body_pos.y + card.position.y,
			"w": card.size.x, "h": card.size.y, "selected": bool(card.get("selected")),
		})
	var sys_rects: Array = []
	var sys_pos: Vector2 = (geom.get("systems", Rect2()) as Rect2).position
	for raw: Variant in _system_cards:
		var card := raw as Control
		if card == null or not is_instance_valid(card) or not card.visible:
			continue
		sys_rects.append({
			"index": int(card.get_meta("index", -1)), "x": sys_pos.x + card.position.x, "y": sys_pos.y + card.position.y,
			"w": card.size.x, "h": card.size.y, "selected": bool(card.get("selected")),
		})
	var tab_rects: Array = []
	var header_geom: Dictionary = _layout.header_geom if _layout != null else {}
	var tabs: Array = header_geom.get("tabs", [])
	for i in tabs.size():
		var r: Rect2 = tabs[i]
		tab_rects.append({"x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y})
	var settings_rect: Rect2 = header_geom.get("settings", Rect2())
	var search_rect: Rect2 = header_geom.get("search", Rect2())
	var install_rect: Rect2 = geom.get("install", Rect2())
	var geom_summary := {}
	if _layout != null:
		var body: Rect2 = geom.get("body", Rect2())
		var title: Rect2 = geom.get("title", Rect2())
		var systems: Rect2 = geom.get("systems", Rect2())
		geom_summary = {
			"portrait": bool(geom.get("portrait", false)),
			"compact": bool(geom.get("compact", false)),
			"two_rows": bool(geom.get("two_rows", false)),
			"body": { "x": body.position.x, "y": body.position.y, "w": body.size.x, "h": body.size.y },
			"title": { "x": title.position.x, "y": title.position.y, "w": title.size.x, "h": title.size.y },
			"systems": { "x": systems.position.x, "y": systems.position.y, "w": systems.size.x, "h": systems.size.y },
			"grid": geom.get("grid", {}),
			"rail": geom.get("rail", {}),
		}
	return {
		"tab": _tab,
		"focus_games": _focus_games,
		"game_index": _game_index,
		"recent_index": _recent_index,
		"favorite_index": _favorite_index,
		"game_count": _games.size(),
		"message_key": _message_key,
		"system_index": _system_index,
		"system_count": _systems.size(),
		"systems": _systems.duplicate(),
		"system_name": _systems[_system_index] if _system_index >= 0 and _system_index < _systems.size() else "",
		"add_button_rect": _add_button_rect_for_debug(),
		"library_empty": Library.get_total_games() == 0,
		"install_visible": _layout.is_install_visible() if _layout != null else false,
		"install_rect": _rect_dict(install_rect),
		"game_rects": game_rects,
		"system_rects": sys_rects,
		"tab_rects": tab_rects,
		"settings_rect": _rect_dict(settings_rect),
		"search_rect": _rect_dict(search_rect),
		"search_open": _search.is_open() if _search != null else false,
		"keyboard": _keyboard_debug(),
		"sheet_open": _favorite_sheet != null and _favorite_sheet.visible,
		"sheet_title": _sheet_title_text,
		"sheet_system": _sheet_system,
		"sheet_buttons": _sheet_buttons_debug(),
		"resume_sheet_open": _resume_sheet != null and _resume_sheet.visible,
		"resume_sheet_title": _resume_title_text,
		"resume_sheet_buttons": _resume_sheet_buttons_debug(),
		"scroll_offset": _scroll_offset,
		"scroll_velocity": _scroll_velocity,
		"scroll_dragging": _scroll_dragging,
		"scroll_max": _grid_max_scroll(),
		"suppress_until_ms": _suppress_card_until_ms,
		"empty_label_visible": _empty_label != null and _empty_label.visible,
		"empty_label_text": _empty_label.text if _empty_label != null else "",
		"empty_label_rect": _rect_dict(Rect2(_empty_label.position, _empty_label.size)) if _empty_label != null else {},
		"geom": geom_summary,
	}


func _resume_sheet_buttons_debug() -> Dictionary:
	if _resume_sheet == null or not _resume_sheet.visible:
		return {}
	var out := {}
	for pair: Array in [["continue", _resume_continue], ["new", _resume_new], ["cancel", _resume_cancel]]:
		var b := pair[1] as Button
		if b != null:
			var r := b.get_global_rect()
			out[pair[0]] = {"x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y}
	var panel_rect: Rect2 = _resume_sheet.panel.get_global_rect()
	out["panel"] = {"x": panel_rect.position.x, "y": panel_rect.position.y, "w": panel_rect.size.x, "h": panel_rect.size.y}
	return out


func _sheet_buttons_debug() -> Dictionary:
	if _favorite_sheet == null or not _favorite_sheet.visible:
		return {}
	var out := {}
	for pair: Array in [["play", _sheet_play], ["favorite", _sheet_favorite], ["cancel", _sheet_cancel]]:
		var b := pair[1] as Button
		if b != null:
			var r := b.get_global_rect()
			out[pair[0]] = {"x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y}
	var panel_rect: Rect2 = _favorite_sheet.panel.get_global_rect()
	out["panel"] = {"x": panel_rect.position.x, "y": panel_rect.position.y, "w": panel_rect.size.x, "h": panel_rect.size.y}
	return out


func _keyboard_debug() -> Dictionary:
	if _search == null or not _search.is_open():
		return {}
	var kst: Dictionary = _search.get_ui_state().get("keyboard").get_ui_state()
	var keys: Array = []
	for raw: Variant in kst.get("key_buttons", []):
		if not raw is Button:
			continue
		var b := raw as Button
		if not b.visible:
			continue
		var r := b.get_global_rect()
		keys.append({ "text": b.text, "x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y })
	return {
		"keys": keys,
		"accept": _ctrl_rect(kst.get("accept_button", null)),
		"cancel": _ctrl_rect(kst.get("cancel_button", null)),
		"clear": _ctrl_rect(kst.get("clear_button", null)),
		"space": _ctrl_rect(kst.get("space_button", null)),
		"panel": _ctrl_rect(kst.get("panel", null)),
	}


func _ctrl_rect(c: Variant) -> Dictionary:
	if c == null or not c is Control or not is_instance_valid(c):
		return {}
	var r := (c as Control).get_global_rect()
	return { "x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y }


func _rect_dict(r: Rect2) -> Dictionary:
	return {"x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y}


func _add_button_rect_for_debug() -> Dictionary:
	var button: Button = null
	if _add_button != null and _add_button.visible:
		button = _add_button
	elif _empty_add_button != null and _empty_add_button.visible:
		button = _empty_add_button
	if button == null:
		return {}
	return _rect_dict(Rect2(button.position, button.size))


func get_ui_state() -> Dictionary:
	return {
		"systems": _systems,
		"games": _games,
		"recent": _recent,
		"favorites": _favorites,
		"system_index": _system_index,
		"game_index": _game_index,
		"recent_index": _recent_index,
		"favorite_index": _favorite_index,
		"tab": _tab,
		"focus_games": _focus_games,
		"message_key": _message_key,
		"message_args": _message_args,
		"query": _query,
		"search": _search,
		"clock_label": _clock_label,
		"status_label": _status_label,
		"settings_button": _settings_button,
		"add_button": _add_button,
		"empty_add_button": _empty_add_button,
		"tab_buttons": _tab_buttons,
		"tab_style_selected": _tab_style_selected,
		"tab_style_normal": _tab_style_normal,
		"tab_style_hover": _tab_style_hover,
		"tab_style_pressed": _tab_style_pressed,
		"tab_style_empty": _tab_style_empty,
		"system_row": _system_row,
		"game_row": _game_row,
		"game_card_pool": _game_card_pool,
		"game_title": _game_title,
		"empty_label": _empty_label,
		"message_label": _message_label,
		"hints": _hints,
		"favorite_sheet": _favorite_sheet,
		"layout": _layout,
		"last_clock": _last_clock,
		"swipe_index": _swipe_index,
		"swipe_start": _swipe_start,
		"suppress_card_until_ms": _suppress_card_until_ms,
		"nav": _nav,
	}
