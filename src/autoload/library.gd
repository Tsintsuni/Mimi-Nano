extends Node

## Web library: imported ROMs live in JS IndexedDB (mimi-nano / roms) and are
## exposed to GDScript as metadata JSON through window.MimiBridge. Logical game
## paths are "rom://<sha256>". Recent/favorite history persists in Config.
## Replaces Mimi's filesystem scanner; keeps the public method names used by
## Home, Player, Settings and the pure models so screens port with few edits.

signal changed
signal scan_finished
signal import_finished(status: Dictionary)

const CoreCatalog = preload("res://src/core/core_catalog.gd")
const CORE_CATALOG: Array = CoreCatalog.CORE_CATALOG
const FIRMWARE: Dictionary = CoreCatalog.FIRMWARE
const SYSTEM_DEFS: Dictionary = CoreCatalog.SYSTEM_DEFS
const SYSTEM_ORDER: Array = CoreCatalog.SYSTEM_ORDER
const FOLDER_MAP: Dictionary = CoreCatalog.FOLDER_MAP
const RecentGames = preload("res://src/ui/models/recent_games.gd")
const FavoriteGames = preload("res://src/ui/models/favorite_games.gd")
const GameKey = preload("res://src/ui/models/game_key.gd")
const Storage = preload("res://src/core/storage.gd")
const RomFormat = preload("res://src/core/rom_format.gd")
const StateStore = preload("res://src/ui/player/state_store.gd")

const SAVES_DIR := "user://saves"
const STATES_DIR := "user://states"

var _bridge: WebBridge
var _systems: Dictionary = {} # system -> Array[Dictionary]
var _games_by_path: Dictionary = {}
var _games_by_id: Dictionary = {}
var _all_games: Array = []
var _library_rev: int = -1
var _library_ready: bool = false
var _poll_accum: float = 0.0
var _import_status: Dictionary = {"busy": false, "total": 0, "done": 0, "added": 0, "skippedDuplicates": 0, "skippedUnsupported": 0, "errors": [], "lastAddedId": ""}
var _was_import_busy: bool = false
var _storage_info: Dictionary = {"usage": 0, "quota": 0, "persisted": false, "supported": false}
var _bridge_seen: bool = false
var _test_games: Array = []
var _using_test_games: bool = false

# Compatibility properties (Mimi settings/data scripts referenced these).
var rom_root: String:
	get:
		return ""
var rom_roots: Array:
	get:
		return []
var cores_root: String:
	get:
		return "cores"


func _ready() -> void:
	_bridge = WebBridge.new()
	_bridge_seen = _bridge.is_available()
	refresh()
	set_process(true)


func _process(delta: float) -> void:
	if _using_test_games:
		return
	_poll_accum += delta
	if _poll_accum < 0.25:
		return
	_poll_accum = 0.0
	if not _bridge.is_available():
		return
	_poll_import()
	refresh_if_needed()


## Refreshes only when the JS library revision changed (or first time).
func refresh_if_needed() -> void:
	if not _bridge.is_available():
		return
	var rev := _bridge.get_library_rev()
	if rev != _library_rev or (not _library_ready and _bridge.is_library_ready()):
		_library_rev = rev
		_library_ready = _bridge.is_library_ready()
		refresh()


func refresh() -> void:
	if _using_test_games:
		_rebuild_from_games(_test_games)
		return
	_library_ready = _bridge.is_available() and _bridge.is_library_ready()
	if not _bridge.is_available():
		_rebuild_from_games([])
		return
	_library_rev = _bridge.get_library_rev()
	var parsed: Variant = JSON.parse_string(_bridge.list_roms_json())
	var list: Array = parsed if parsed is Array else []
	_rebuild_from_games(list)


func _rebuild_from_games(list: Array) -> void:
	var systems: Dictionary = {}
	for system: String in SYSTEM_ORDER:
		systems[system] = []
	var by_path: Dictionary = {}
	var by_id: Dictionary = {}
	var all: Array = []
	for raw: Variant in list:
		if not raw is Dictionary:
			continue
		var item: Dictionary = raw
		var meta := RomFormat.sanitize_metadata({
			"id": item.get("id", ""),
			"ext": item.get("ext", ""),
			"title": item.get("title", ""),
			"original_name": item.get("original_name", item.get("name", "")),
			"size": item.get("size", 0),
			"added_at": item.get("added_at", item.get("addedAt", 0)),
		})
		if meta.is_empty():
			continue
		var id := str(meta["id"])
		var system := str(meta["system"])
		if not SYSTEM_DEFS.has(system):
			continue
		var core := str(SYSTEM_DEFS[system].get("core", ""))
		var path := "rom://" + id
		var game := {
			"id": id,
			"path": path,
			"title": str(meta["title"]),
			"system": system,
			"core": core,
			"ext": str(meta["ext"]),
			"size": int(meta["size"]),
			"original_name": str(meta["original_name"]),
			"added_at": int(meta["added_at"]),
		}
		(systems[system] as Array).append(game)
		by_path[path] = game
		by_id[id] = game
		all.append(game)
	for system: String in systems:
		(systems[system] as Array).sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return str(a.get("title", "")).nocasecmp_to(str(b.get("title", ""))) < 0
		)
	all.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var c := str(a.get("system", "")).nocasecmp_to(str(b.get("system", "")))
		if c != 0:
			return c < 0
		return str(a.get("title", "")).nocasecmp_to(str(b.get("title", ""))) < 0
	)
	_systems = systems
	_games_by_path = by_path
	_games_by_id = by_id
	_all_games = all
	changed.emit()
	scan_finished.emit()


## Test hook: replace the library with synthetic game dicts (headless UI tests).
func set_games_for_test(games: Array) -> void:
	_using_test_games = true
	_test_games = games.duplicate(true)
	_rebuild_from_games(_test_games)


func clear_test_games() -> void:
	_using_test_games = false
	_test_games = []
	refresh()


func get_systems() -> Array[String]:
	var available: Array[String] = []
	for system: String in SYSTEM_ORDER:
		if _systems.has(system) and not (_systems[system] as Array).is_empty():
			available.append(system)
	return available


func get_games(system: String) -> Array:
	return _systems.get(system, [])


func get_total_games() -> int:
	var total := 0
	for system: String in _systems:
		total += (_systems[system] as Array).size()
	return total


func get_all_games() -> Array:
	return _all_games.duplicate()


func path_exists(path: String) -> bool:
	return _games_by_path.has(path)


func get_game_by_path(path: String) -> Dictionary:
	return _games_by_path.get(path, {})


func get_game_by_id(id: String) -> Dictionary:
	return _games_by_id.get(id, {})


# ---- recent / favorites ----------------------------------------------------

func get_recent_games() -> Array:
	var out: Array = []
	for entry: Dictionary in Config.get_recent_games():
		var path := str(entry.get("path", ""))
		if path.is_empty() or not path_exists(path):
			continue
		var game: Dictionary = _games_by_path.get(path, {})
		var title := str(entry.get("title", ""))
		if title.is_empty():
			title = str(game.get("title", ""))
		out.append({
			"system": str(game.get("system", entry.get("system", ""))),
			"path": path,
			"title": title,
			"time": int(entry.get("time", 0)),
		})
	return out


func record_recent(system: String, path: String, title: String = "", extra_updates: Dictionary = {}) -> bool:
	var updated := RecentGames.record(Config.get_recent_games(), system, path, title, int(Time.get_unix_time_from_system()))
	var values := extra_updates.duplicate()
	values["recent_games"] = updated
	return Config.update(values)


func get_favorite_games() -> Array:
	return get_visible_favorites(Config.get_favorite_games())


func get_visible_favorites(entries: Array) -> Array:
	var out: Array = []
	for entry: Variant in entries:
		if not (entry is Dictionary):
			continue
		var item: Dictionary = entry
		var path := str(item.get("path", ""))
		if path.is_empty() or not path_exists(path):
			continue
		var game: Dictionary = _games_by_path.get(path, {})
		var title := str(item.get("title", ""))
		if title.is_empty():
			title = str(game.get("title", ""))
		out.append({
			"system": str(game.get("system", item.get("system", ""))),
			"path": path,
			"title": title,
		})
	return out


func is_favorite(system: String, path: String) -> bool:
	return FavoriteGames.is_favorite(Config.get_favorite_games(), system, path)


func toggle_favorite(system: String, path: String, title: String = "") -> bool:
	var current := Config.get_favorite_games()
	var favorite := not FavoriteGames.is_favorite(current, system, path)
	var updated := FavoriteGames.set_favorite(current, system, path, title, favorite)
	Config.set_favorite_games(updated)
	return FavoriteGames.is_favorite(Config.get_favorite_games(), system, path)


# ---- cores -----------------------------------------------------------------

func get_core_catalog() -> Array:
	return CORE_CATALOG


func get_core_name(base_or_path: String) -> String:
	var core := CoreCatalog.find_core(base_or_path)
	if not core.is_empty():
		return str(core.get("name", base_or_path))
	return str(base_or_path)


func get_core_info_by_system(system: String) -> Dictionary:
	var core_base := str(SYSTEM_DEFS.get(system, {}).get("core", ""))
	for core: Dictionary in CORE_CATALOG:
		if str(core["base"]) == core_base:
			return core
	return {}


func resolve_core_base(system: String) -> String:
	if SYSTEM_DEFS.has(system):
		return str(SYSTEM_DEFS[system].get("core", ""))
	if CoreCatalog.has_core(system):
		return CoreCatalog.core_base(system)
	if system.begins_with("rom://"):
		var game := get_game_by_path(system)
		return str(game.get("core", ""))
	return ""


func resolve_core(system: String) -> String:
	return resolve_core_base(system)


func find_core_file(base: String) -> String:
	return base if CoreCatalog.has_core(base) else ""


func core_filename(base: String) -> String:
	return CoreCatalog.core_base(base)


func core_extension() -> String:
	return "js"


func get_installed_cores() -> Array:
	var out: Array = []
	for core: Dictionary in CORE_CATALOG:
		out.append({
			"base": str(core["base"]),
			"id": str(core["id"]),
			"name": str(core["name"]),
			"path": str(core["base"]),
		})
	return out


func get_recommended_options(core_path: String) -> Dictionary:
	var core := CoreCatalog.find_core(core_path)
	if core.has("recommended_options"):
		return (core["recommended_options"] as Dictionary).duplicate(true)
	return {}


func apply_recommended_options(host: Variant, core_path: String) -> void:
	if host == null:
		return
	var options := get_recommended_options(core_path)
	for key: String in options:
		host.set_core_option(key, str(options[key]))


func get_recommended_rewind_bytes(core_path: String) -> int:
	var core := CoreCatalog.find_core(core_path)
	if core.has("recommended_rewind_mb"):
		return int(core["recommended_rewind_mb"]) * 1024 * 1024
	return 0


func get_core_hardware_apis(_base: String) -> Array:
	return []


func resolve_graphics_backend(_core_path: String) -> String:
	return "auto"


func get_core_retropad_overrides(_core_path: String) -> Dictionary:
	return {}


func is_scanning() -> bool:
	return bool(_import_status.get("busy", false))


func start_scan() -> void:
	# No filesystem scan on web; refresh metadata from the bridge.
	refresh()


# ---- import / storage ------------------------------------------------------

func start_import() -> Dictionary:
	if not _bridge.is_available():
		return {"ok": false, "error": "web_bridge_unavailable"}
	if bool(_import_status.get("busy", false)):
		return {"ok": false, "error": "import_busy"}
	var raw: Variant = JSON.parse_string(_bridge.pick_rom_files())
	if raw is Dictionary and not bool((raw as Dictionary).get("ok", false)):
		return raw
	return {"ok": true}


## Triggers the hidden file input directly (used by ADD GAMES buttons).
## Must be called from a user gesture (tap / accept) for the browser picker.
func pick_rom_files() -> bool:
	var result := start_import()
	return bool(result.get("ok", false))


func _poll_import() -> void:
	var parsed: Variant = JSON.parse_string(_bridge.get_import_status_json())
	if not parsed is Dictionary:
		return
	var next_status: Dictionary = parsed
	var status_key := "%s|%s|%s|%s|%s|%s" % [
		str(next_status.get("busy", false)), str(next_status.get("total", 0)), str(next_status.get("done", 0)),
		str(next_status.get("added", 0)), str(next_status.get("skippedDuplicates", 0)), str((next_status.get("errors", []) as Array).size()),
	]
	if status_key == _last_import_key:
		return
	_last_import_key = status_key
	_import_status = next_status
	var busy := bool(_import_status.get("busy", false))
	var was_busy := _was_import_busy
	_was_import_busy = busy
	if was_busy and not busy:
		refresh()
		import_finished.emit(_import_status.duplicate(true))
	changed.emit()


var _last_import_key := ""


func get_import_status() -> Dictionary:
	return _import_status.duplicate(true)


func refresh_storage_estimate() -> void:
	if not _bridge.is_available():
		return
	var parsed: Variant = JSON.parse_string(_bridge.get_storage_estimate_json())
	if parsed is Dictionary:
		_storage_info = parsed


func get_storage_estimate() -> Dictionary:
	refresh_storage_estimate()
	return _storage_info.duplicate(true)


func request_persistent_storage() -> void:
	if _bridge.is_available():
		_bridge.request_persist()


func get_total_rom_bytes() -> int:
	if _bridge.is_available() and not _using_test_games:
		refresh_storage_estimate()
		return _bridge.get_total_rom_bytes()
	var total := 0
	for game: Dictionary in _all_games:
		total += int(game.get("size", 0))
	return total


## Deletes a game from IndexedDB, its SRAM/save states and recent/favorites.
func delete_game(id: String) -> bool:
	if id.is_empty():
		return false
	var game := get_game_by_id(id)
	var path := "rom://" + id
	if _using_test_games:
		var kept_test: Array = []
		for raw_game: Variant in _test_games:
			if raw_game is Dictionary and str((raw_game as Dictionary).get("id", "")) == id:
				continue
			kept_test.append(raw_game)
		_test_games = kept_test
	elif _bridge.is_available():
		_bridge.delete_rom(id)
	# Saves
	for ext: String in ["srm", "rtc"]:
		var save_path := "%s/%s.%s" % [SAVES_DIR, id, ext]
		if FileAccess.file_exists(save_path):
			DirAccess.remove_absolute(save_path)
	if not game.is_empty():
		var store := StateStore.new(str(game.get("path", path)), str(game.get("system", "")), str(game.get("title", "")))
		_delete_state_files(store.key)
	# History
	var recents: Array = Config.get_recent_games()
	var kept_recent: Array = []
	for entry: Variant in recents:
		if entry is Dictionary and str((entry as Dictionary).get("path", "")) == path:
			continue
		kept_recent.append(entry)
	var favorites: Array = Config.get_favorite_games()
	var kept_favorites: Array = []
	for entry: Variant in favorites:
		if entry is Dictionary and str((entry as Dictionary).get("path", "")) == path:
			continue
		kept_favorites.append(entry)
	Config.update({"recent_games": kept_recent, "favorite_games": kept_favorites})
	var game_options: Dictionary = Config.get_game_core_options()
	if game_options.has(id):
		game_options.erase(id)
		Config.set_game_core_options(game_options)
	Config.clear_cheats(id)
	if _bridge.is_available():
		Config.flush_web_fs()
		refresh_if_needed()
	else:
		refresh()
	return true


func _delete_state_files(key: String) -> void:
	if key.is_empty():
		return
	var dir := DirAccess.open(STATES_DIR)
	if dir == null:
		return
	dir.list_dir_begin()
	var file_name := dir.get_next()
	while not file_name.is_empty():
		if not dir.current_is_dir() and file_name.begins_with(key + "."):
			DirAccess.remove_absolute("%s/%s" % [STATES_DIR, file_name])
		file_name = dir.get_next()
	dir.list_dir_end()


func remove_state_files(key: String) -> void:
	_delete_state_files(key)
