extends Control

## Switch-style responsive home: system strip on top, game rail (landscape)
## or paged cover grid (portrait) below. Controller, keyboard, mouse and touch
## all work; horizontal swipes change the selected system/game, vertical
## swipes page through the portrait grid. Tabs: SYSTEMS / RECENT / FAVORITES
## (L/R or tap). ADD GAMES opens the browser file picker; INSTALL APP calls the
## PWA install prompt when Chrome offers it. Imported ROMs live in the JS
## IndexedDB library.

signal play_requested(core_path: String, rom_path: String, system: String)
signal settings_requested

const CardButton = preload("res://src/ui/components/card_button.gd")
const NavRepeat = preload("res://src/ui/models/nav_repeat.gd")
const CoreCatalog = preload("res://src/core/core_catalog.gd")
const HomeLayoutScene = preload("res://src/ui/home/home_layout.tscn")
const WebBridge = preload("res://src/web/web_bridge.gd")
const TextFit = preload("res://src/ui/models/text_fit.gd")

const SWIPE_THRESHOLD := 26.0
const SWIPE_SUPPRESS_MS := 250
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
	_update_clock()


func _process(delta: float) -> void:
	_update_clock()
	_install_accum += delta
	if _install_accum >= INSTALL_POLL_SEC:
		_install_accum = 0.0
		_update_install_cta()


func _on_ui_changed() -> void:
	_swipe_index = -1
	refresh_systems()
	refresh_games()
	_refresh_hints()


func _update_install_cta() -> void:
	if _layout == null or _bridge == null:
		return
	var can := false
	if _bridge.is_available() and not _bridge.is_standalone():
		can = _bridge.can_install()
	if can != _install_offered:
		_install_offered = can
		_layout.set_installable(can)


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
	if not (event is InputEventScreenTouch):
		return
	var touch := event as InputEventScreenTouch
	if touch.pressed:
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
		_message_key = ""
		_move(1 if delta.x < 0.0 else -1)
	elif absf(delta.y) >= SWIPE_THRESHOLD and absf(delta.y) > absf(delta.x) * 1.2 and _is_grid_mode():
		_suppress_card_until_ms = Time.get_ticks_msec() + SWIPE_SUPPRESS_MS
		_message_key = ""
		_move_grid(1 if delta.y < 0.0 else -1)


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
	_carousel.begin_game_refresh()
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
	_game_title.visible = not _games.is_empty()
	if _games.is_empty():
		return
	var compact := bool(geom.get("compact", false))
	var caption_font := MimiThemeFactory.SMALL_FONT_SIZE if compact else MimiThemeFactory.FONT_SIZE
	if bool(geom.get("portrait", false)):
		_refresh_grid(geom, selected_index, caption_font)
	else:
		_refresh_rail(geom, selected_index, caption_font)
	# Title below the rail / grid.
	var selected_entry: Dictionary = _games[selected_index]
	_game_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_game_title.max_lines_visible = 1 if compact else 2
	var title_text := str(selected_entry.get("title", ""))
	if _tab == TAB_RECENT or _tab == TAB_FAVORITES:
		if compact:
			_game_title.text = title_text
		else:
			var meta_text := ""
			if _tab == TAB_RECENT:
				meta_text = Locale.t("home.recent_meta", [
					str(selected_entry.get("system", "")),
					_format_recent_time(int(selected_entry.get("time", 0))),
				])
			else:
				meta_text = Locale.t("home.favorite_meta", [str(selected_entry.get("system", ""))])
			_game_title.text = "%s\n%s" % [title_text, meta_text]
	else:
		_game_title.text = title_text


func _refresh_grid(geom: Dictionary, selected_index: int, caption_font: int) -> void:
	var grid: Dictionary = geom["grid"]
	var cols := int(grid["cols"])
	var rows := int(grid["rows"])
	var card_size: Vector2 = grid["card"]
	var gap: float = grid["gap"]
	var origin: Vector2 = grid["origin"]
	var body: Rect2 = geom["body"]
	var page_size := cols * rows
	var page := selected_index / page_size
	var first := page * page_size
	for slot in page_size:
		var index := first + slot
		if index >= _games.size():
			break
		var col := slot % cols
		var row := slot / cols
		var entry: Dictionary = _games[index]
		var card: CardButton = _carousel.ensure_game_card(slot)
		_carousel.clear_card_badge(card)
		card.set_art_texture(null)
		card.set_meta("index", index)
		card.set_meta("kind", "recent" if _tab == TAB_RECENT else ("favorite" if _tab == TAB_FAVORITES else "game"))
		card.position = origin - body.position + Vector2(col * (card_size.x + gap), row * (card_size.y + gap))
		card.size = card_size
		card.selected = index == selected_index
		card.set_tag_color(_entry_color(entry))
		_configure_game_card(card, entry, caption_font)
		card.visible = true
		if index == selected_index and not bool(geom.get("compact", false)):
			_carousel.configure_favorite_badge(card, card_size, _entry_system(entry), str(entry.get("path", "")), str(entry.get("title", "")))


func _refresh_rail(geom: Dictionary, selected_index: int, caption_font: int) -> void:
	var rail: Dictionary = geom["rail"]
	var body: Rect2 = geom["body"]
	var card_size: Vector2 = rail["card"]
	var neighbor_size: Vector2 = rail["neighbor"]
	var spacing: float = rail["spacing"]
	var neighbors := int(rail["neighbors"])
	var base_y: float = float(rail["y"]) - body.position.y
	for offset in range(-neighbors, neighbors + 1):
		var index := selected_index + offset
		if index < 0 or index >= _games.size():
			continue
		var selected := offset == 0
		var size_now: Vector2 = card_size if selected else neighbor_size
		var x := (body.size.x - size_now.x) * 0.5 + float(offset) * spacing
		var y := base_y + (card_size.y - size_now.y) * 0.5
		var entry: Dictionary = _games[index]
		var slot := offset + neighbors
		var card: CardButton = _carousel.ensure_game_card(slot)
		_carousel.clear_card_badge(card)
		card.set_art_texture(null)
		card.set_meta("index", index)
		card.set_meta("kind", "recent" if _tab == TAB_RECENT else ("favorite" if _tab == TAB_FAVORITES else "game"))
		card.position = Vector2(x, y)
		card.size = size_now
		card.selected = selected
		card.set_tag_color(_entry_color(entry))
		_configure_game_card(card, entry, caption_font)
		card.visible = true
		if selected and not bool(geom.get("compact", false)):
			_carousel.configure_favorite_badge(card, size_now, _entry_system(entry), str(entry.get("path", "")), str(entry.get("title", "")))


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
	var caption_font := 10 if compact else MimiThemeFactory.SMALL_FONT_SIZE
	if portrait:
		var visible := mini(3, count)
		var gap := 8.0
		var card_w := floorf((rect.size.x - gap * float(visible - 1)) / float(visible))
		var first := clampi(_system_index - visible / 2, 0, count - visible)
		var total_w := float(visible) * card_w + float(visible - 1) * gap
		var start_x := (rect.size.x - total_w) * 0.5
		for slot in visible:
			var index := first + slot
			var selected := index == _system_index
			var card_h := (minf(58.0, rect.size.y - 2.0)) if selected else (minf(48.0, rect.size.y - 8.0))
			var y := (rect.size.y - card_h) * 0.5
			var card: CardButton = _carousel.add_system_card(_systems[index], Vector2(start_x + slot * (card_w + gap), y), Vector2(card_w, card_h), selected and not _focus_games, _system_color(_system_sort_index(index)), index)
			_configure_system_card(card, caption_font)
			_system_cards.append(card)
	else:
		var visible := mini(5, count)
		var first := clampi(_system_index - visible / 2, 0, count - visible)
		var gap := 10.0
		var card_w := 150.0 if not compact else 112.0
		var total_w := float(visible) * card_w + float(visible - 1) * gap
		if total_w > rect.size.x:
			card_w = maxf(60.0, floorf((rect.size.x - float(visible - 1) * gap) / float(visible)))
			total_w = float(visible) * card_w + float(visible - 1) * gap
		var start_x := (rect.size.x - total_w) * 0.5
		for slot in visible:
			var index := first + slot
			var selected := index == _system_index
			var card_h := (rect.size.y - 2.0) if selected else (rect.size.y - 8.0)
			var y := (rect.size.y - card_h) * 0.5
			var card: CardButton = _carousel.add_system_card(_systems[index], Vector2(start_x + slot * (card_w + gap), y), Vector2(card_w, card_h), selected and not _focus_games, _system_color(_system_sort_index(index)), index)
			_configure_system_card(card, caption_font)
			_system_cards.append(card)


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
	_refresh_message()
	refresh_games()
	refresh_systems()
	_refresh_tabs()
	_refresh_hints()


func _on_system_card_pressed(index: int) -> void:
	if Time.get_ticks_msec() < _suppress_card_until_ms:
		return
	if index != _system_index:
		_system_index = index
		_game_index = 0
		_focus_games = false
		_set_message("")
		refresh_games()
		refresh_systems()
		_refresh_hints()
		return
	if not _games.is_empty():
		_focus_games = true
		_set_message("")
		refresh_systems()


func _on_game_card_pressed(index: int) -> void:
	if Time.get_ticks_msec() < _suppress_card_until_ms:
		return
	var current := _game_index
	if _tab == TAB_RECENT:
		current = _recent_index
	elif _tab == TAB_FAVORITES:
		current = _favorite_index
	if index != current:
		if _tab == TAB_RECENT:
			_recent_index = index
		elif _tab == TAB_FAVORITES:
			_favorite_index = index
		else:
			_game_index = index
			_focus_games = true
		_set_message("")
		refresh_games()
		refresh_systems()
		_refresh_hints()
		return
	_focus_games = true
	_accept()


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
		return
	if _games.is_empty():
		return
	var system := _systems[_system_index]
	var core := Library.resolve_core(system)
	var rom: String = _games[_game_index]["path"]
	if core.is_empty() or not CoreCatalog.has_core(core):
		Sfx.play("error")
		_set_message("home.core_missing", [core])
		_refresh_hints()
		return
	Sfx.play("launch")
	play_requested.emit(core, rom, system)


func _accept_saved_entry(entries: Array, index: int) -> void:
	if entries.is_empty() or index < 0 or index >= entries.size():
		return
	var entry: Dictionary = entries[index]
	var system := str(entry.get("system", ""))
	var rom := str(entry.get("path", ""))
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
	Sfx.play("launch")
	play_requested.emit(core, rom, system)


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


func _on_search_accepted(query: String) -> void:
	_query = query
	_game_index = 0
	_recent_index = 0
	_favorite_index = 0
	refresh_games()
	refresh_systems()
	_refresh_hints()
	_refresh_tabs()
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
		"geom": geom_summary,
	}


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
		"layout": _layout,
		"last_clock": _last_clock,
		"swipe_index": _swipe_index,
		"swipe_start": _swipe_start,
		"suppress_card_until_ms": _suppress_card_until_ms,
		"nav": _nav,
	}
