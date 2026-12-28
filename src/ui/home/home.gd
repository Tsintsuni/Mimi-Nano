extends Control

## Switch-style web home: system carousel on top, game rail below.
## Controller, keyboard, mouse and touch all work; horizontal swipes change
## the selected system/game. Tabs: SYSTEMS / RECENT / FAVORITES (L/R or tap).
## ADD GAMES (footer button, empty-state button, Start/TAB) opens the browser
## file picker; imported ROMs live in the JS IndexedDB library.

signal play_requested(core_path: String, rom_path: String, system: String)
signal settings_requested

const CardButton = preload("res://src/ui/components/card_button.gd")
const NavRepeat = preload("res://src/ui/models/nav_repeat.gd")
const CoreCatalog = preload("res://src/core/core_catalog.gd")
const HomeLayoutScene = preload("res://src/ui/home/home_layout.tscn")

const CANVAS := Vector2(480, 270)
const SYSTEM_CARD := Vector2(88, 54)
const SYSTEM_VISIBLE := 5
const SYSTEM_SPACING := 8
const GAME_SELECTED_SIZE := Vector2(72, 96)
const GAME_NEIGHBOR_SIZE := Vector2(56, 75)
const GAME_SELECTED_Y := 0.0
const GAME_NEIGHBOR_Y := 10.0
const GAME_SPACING := 100.0
const SWIPE_THRESHOLD := 26.0
const SWIPE_SUPPRESS_MS := 250
const TAB_SYSTEMS := 0
const TAB_RECENT := 1
const TAB_FAVORITES := 2
const TAB_COUNT := 3
const PAGE_JUMP := 10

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

## App can pass the previous Home navigation snapshot before adding the node,
## so returning from Settings or a game keeps the last tab/selection.
var initial_state: Dictionary = {}

var _last_clock := ""
var _swipe_index := -1
var _swipe_start := Vector2.ZERO
var _suppress_card_until_ms := 0
var _nav := NavRepeat.new()


func _ready() -> void:
	if not initial_state.is_empty():
		_restore_nav_state(initial_state)
	_build_layout()
	Library.changed.connect(_on_library_changed)
	Library.import_finished.connect(_on_import_finished)
	Locale.locale_changed.connect(_on_locale_changed)
	_refresh_all()
	_refresh_labels()
	_update_clock()


func _process(_delta: float) -> void:
	_update_clock()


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
		_switch_zone()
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


func _build_layout() -> void:
	_layout = HomeLayoutScene.instantiate()
	_layout.name = "HomeLayout"
	add_child(_layout)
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
	_header.refresh_texts(_tab, _search.get_width())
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
	_carousel.begin_game_refresh()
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
	if _layout != null:
		_layout.set_empty(library_empty)
	_game_title.text = ""
	_game_title.visible = not _games.is_empty()
	if _games.is_empty():
		return
	for offset: int in [-1, 0, 1]:
		var index: int = selected_index + offset
		if index < 0 or index >= _games.size():
			continue
		var slot := offset + 1
		var selected: bool = offset == 0
		var entry: Dictionary = _games[index]
		var card_size: Vector2 = GAME_SELECTED_SIZE if selected else GAME_NEIGHBOR_SIZE
		var x: float = CANVAS.x / 2.0 - card_size.x / 2.0 + float(offset) * GAME_SPACING
		var y: float = GAME_SELECTED_Y if selected else GAME_NEIGHBOR_Y
		var card: CardButton = _carousel.ensure_game_card(slot)
		_carousel.clear_card_badge(card)
		card.set_art_texture(null)
		card.set_meta("index", index)
		card.set_meta("kind", "recent" if _tab == TAB_RECENT else ("favorite" if _tab == TAB_FAVORITES else "game"))
		card.position = Vector2(x, y)
		card.size = card_size
		card.selected = selected
		card.set_tag_color(_entry_color(entry))
		_configure_game_card(card, entry)
		card.visible = true
		if selected:
			_carousel.configure_favorite_badge(card, card_size, _entry_system(entry), str(entry.get("path", "")), str(entry.get("title", "")))
	if _tab == TAB_RECENT or _tab == TAB_FAVORITES:
		var selected_entry: Dictionary = _games[selected_index]
		_game_title.autowrap_mode = TextServer.AUTOWRAP_OFF
		_game_title.position = Vector2(16, 193)
		_game_title.size = Vector2(CANVAS.x - 32, 32)
		var meta_text := ""
		if _tab == TAB_RECENT:
			meta_text = Locale.t("home.recent_meta", [
				str(selected_entry.get("system", "")),
				_format_recent_time(int(selected_entry.get("time", 0))),
			])
		else:
			meta_text = Locale.t("home.favorite_meta", [str(selected_entry.get("system", ""))])
		_game_title.text = "%s\n%s" % [str(selected_entry.get("title", "")), meta_text]
	else:
		_game_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_game_title.position = Vector2(16, 196)
		_game_title.size = Vector2(CANVAS.x - 32, 28)
		_game_title.text = str(_games[selected_index]["title"])


func _configure_game_card(card: CardButton, entry: Dictionary) -> void:
	var caption := card.get_caption_label()
	if caption != null:
		caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		caption.add_theme_font_size_override("font_size", MimiThemeFactory.FONT_SIZE)
		caption.offset_left = 2
		caption.offset_top = 2
		caption.offset_right = -2
		caption.offset_bottom = -2
		caption.add_theme_color_override("font_color", MimiPalette.WHITE if card.selected else MimiPalette.MIST)
		if card.selected:
			caption.add_theme_color_override("font_shadow_color", MimiPalette.INK)
			caption.add_theme_constant_override("shadow_offset_x", 1)
			caption.add_theme_constant_override("shadow_offset_y", 1)
	card.set_caption(str(entry.get("title", "")))


func refresh_systems() -> void:
	_carousel.clear_systems()
	_system_row.visible = _tab == TAB_SYSTEMS
	if _tab != TAB_SYSTEMS or _systems.is_empty():
		return
	var total_width := SYSTEM_VISIBLE * SYSTEM_CARD.x + (SYSTEM_VISIBLE - 1) * SYSTEM_SPACING
	var start_x := (CANVAS.x - total_width) / 2.0
	var first := _system_index - SYSTEM_VISIBLE / 2
	for slot in SYSTEM_VISIBLE:
		var index := first + slot
		if index < 0 or index >= _systems.size():
			continue
		var selected := index == _system_index
		var x := start_x + slot * (SYSTEM_CARD.x + SYSTEM_SPACING)
		var y := 0.0 if selected and not _focus_games else 4.0
		_carousel.add_system_card(_systems[index], Vector2(x, y), SYSTEM_CARD, selected and not _focus_games, _system_color(index), index)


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
	if _layout != null:
		_layout.set_empty(library_empty and _query.is_empty())
		_layout.update_hints(library_empty, _tab)
	_refresh_message()


func _refresh_message() -> void:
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
		"system_name": _systems[_system_index] if _system_index >= 0 and _system_index < _systems.size() else "",
		"add_button_rect": _add_button_rect_for_debug(),
	}


func _add_button_rect_for_debug() -> Dictionary:
	var button: Button = null
	if _add_button != null and _add_button.visible:
		button = _add_button
	elif _empty_add_button != null and _empty_add_button.visible:
		button = _empty_add_button
	if button == null:
		return {}
	return {"x": button.position.x, "y": button.position.y, "w": button.size.x, "h": button.size.y}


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
