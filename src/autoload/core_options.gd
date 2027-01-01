extends Node

## Per-core option persistence and definition cache (web version).
## Global overrides live in Config.core_options keyed by core base name;
## per-game overrides live in Config.game_core_options keyed by ROM SHA-256
## and take precedence over the global ones. Option definitions are reported
## by the running core over the worker bridge and cached under
## user://cache/core_options/<core>.json so Settings can show them before a
## launch. There is no isolated native probe on web.
##
## Cache file schema (version 1):
##   { "version": 1, "core": "<core base name>", "definitions": [ ... ] }
## Definitions use the same shape as WebHost.get_core_option_definitions().
## The cache keeps the core's English definitions; display code localizes
## them through CoreOptionsI18n with the current UI language.

signal overrides_changed(core_key: String)

const CACHE_DIR := "user://cache/core_options"
const CACHE_VERSION := 1
const Storage = preload("res://src/core/storage.gd")
const CoreOptionsCache = preload("res://src/core/core_options_cache.gd")
const CoreCatalog = preload("res://src/core/core_catalog.gd")
const CoreOptionsI18n = preload("res://src/core/core_options_i18n.gd")

var _overrides: Dictionary = {}
var _game_overrides: Dictionary = {}
var _cache: Dictionary = {}
var _probe_state := 0


func _ready() -> void:
	_overrides = Config.get_core_options()
	_game_overrides = Config.get_game_core_options()
	Config.changed.connect(_on_config_changed)


func _exit_tree() -> void:
	cancel_probe()


func _on_config_changed(key: String) -> void:
	if key == "core_options":
		_overrides = Config.get_core_options()
	elif key == "game_core_options":
		_game_overrides = Config.get_game_core_options()


func core_identifier(core_path: String) -> String:
	if core_path.is_empty():
		return ""
	var base := CoreCatalog.core_base(core_path)
	return base


func get_overrides(core_key: String) -> Dictionary:
	return ((_overrides.get(core_key, {}) as Dictionary)).duplicate(true)


func set_override(core_key: String, option_key: String, value: String) -> bool:
	if core_key.is_empty() or option_key.is_empty():
		return false
	var updated := _overrides.duplicate(true)
	if not updated.has(core_key) or not updated[core_key] is Dictionary:
		updated[core_key] = {}
	(updated[core_key] as Dictionary)[option_key] = value
	var saved := Config.set_core_options(updated)
	if saved:
		overrides_changed.emit(core_key)
	return saved


func clear_overrides(core_key: String) -> bool:
	if not _overrides.has(core_key):
		return false
	var updated := _overrides.duplicate(true)
	updated.erase(core_key)
	var saved := Config.set_core_options(updated)
	if saved:
		overrides_changed.emit(core_key)
	return saved


## Applies stored overrides after recommended defaults, before start. Global
## overrides apply first and per-game overrides (when game_id is given) win.
func apply_overrides(host: Variant, core_path: String, game_id: String = "") -> void:
	if host == null:
		return
	var overrides := get_overrides(core_identifier(core_path))
	for key: String in overrides:
		host.set_core_option(key, str(overrides[key]))
	if not game_id.is_empty():
		var game := get_game_overrides(game_id)
		for key: String in game:
			host.set_core_option(key, str(game[key]))


## Extracts the ROM SHA-256 id from a `rom://<id>` content path.
static func game_id_from_rom_path(rom_path: String) -> String:
	if rom_path.begins_with("rom://"):
		return rom_path.substr("rom://".length())
	return ""


func get_game_overrides(game_id: String) -> Dictionary:
	if game_id.is_empty() or not _game_overrides.has(game_id) or not _game_overrides[game_id] is Dictionary:
		return {}
	return (_game_overrides[game_id] as Dictionary).duplicate(true)


func set_game_override(game_id: String, option_key: String, value: String) -> bool:
	if game_id.is_empty() or option_key.is_empty():
		return false
	var updated := _game_overrides.duplicate(true)
	if not updated.has(game_id) or not updated[game_id] is Dictionary:
		updated[game_id] = {}
	(updated[game_id] as Dictionary)[option_key] = value
	var saved := Config.set_game_core_options(updated)
	if saved:
		overrides_changed.emit(game_id)
	return saved


func clear_game_overrides(game_id: String) -> bool:
	if game_id.is_empty() or not _game_overrides.has(game_id):
		return false
	var updated := _game_overrides.duplicate(true)
	updated.erase(game_id)
	var saved := Config.set_game_core_options(updated)
	if saved:
		overrides_changed.emit(game_id)
	return saved


## Drops stored per-game overrides when a game is deleted from the library.
func clear_for_game(game_id: String) -> void:
	clear_game_overrides(game_id)


## Display copy of core definitions translated for the current UI locale.
func localize_definitions(core_key: String, definitions: Array) -> Array:
	return CoreOptionsI18n.localize(core_key, definitions, Locale.current_locale)


func get_recommended_for(core_key: String) -> Dictionary:
	for core: Dictionary in CoreCatalog.CORE_CATALOG:
		if str(core["base"]) == core_key and core.has("recommended_options"):
			return (core["recommended_options"] as Dictionary).duplicate(true)
	return {}


## Effective option values for UI: game override > global override >
## recommended > definition default.
func get_effective_values(core_path: String, definitions: Array, game_id: String = "") -> Dictionary:
	var core_key := core_identifier(core_path)
	var recommended := get_recommended_for(core_key)
	var overrides := get_overrides(core_key)
	var game := get_game_overrides(game_id)
	var values := {}
	for raw_definition: Variant in definitions:
		if not raw_definition is Dictionary:
			continue
		var definition: Dictionary = raw_definition
		var key := str(definition.get("key", ""))
		if key.is_empty():
			continue
		var value := str(definition.get("default", ""))
		if recommended.has(key):
			value = str(recommended[key])
		if overrides.has(key):
			value = str(overrides[key])
		if game.has(key):
			value = str(game[key])
		values[key] = value
	return values


# --- Definition cache -------------------------------------------------------

func is_cache_current(core_path: String) -> bool:
	if core_path.is_empty():
		return false
	var path := cache_path_for(core_identifier(core_path))
	return FileAccess.file_exists(path)


## Stores sanitized definitions in memory and in the version 1 cache file.
func cache_definitions(core_key: String, definitions: Array, _core_path: String = "") -> void:
	if core_key.is_empty() or definitions.is_empty():
		return
	var clean := CoreOptionsCache.sanitize_definitions(definitions)
	if clean.is_empty():
		return
	_cache[core_key] = clean
	var target := cache_path_for(core_key)
	DirAccess.make_dir_recursive_absolute(target.get_base_dir())
	var payload := {
		"version": CACHE_VERSION,
		"core": core_key,
		"definitions": clean,
	}
	if not Storage.write_text_atomic(target, JSON.stringify(payload), false):
		push_warning("CoreOptions: cannot write cache %s" % target)
		return
	Config.flush_web_fs()


func cache_from_host(core_path: String, host: Variant) -> void:
	if host == null:
		return
	cache_definitions(core_identifier(core_path), host.get_core_option_definitions(), core_path)


func clear_cached_definitions(core_key: String) -> void:
	_cache.erase(core_key)


func get_cached_definitions(core_key: String) -> Array:
	if core_key.is_empty():
		return []
	if _cache.has(core_key):
		return (_cache[core_key] as Array).duplicate(true)
	var path := cache_path_for(core_key)
	if not FileAccess.file_exists(path):
		return []
	var text := Storage.read_text(path)
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary:
		return []
	var payload: Dictionary = parsed
	if int(payload.get("version", 0)) != CACHE_VERSION:
		return []
	if str(payload.get("core", "")) != core_key:
		return []
	var raw: Variant = payload.get("definitions", [])
	if not raw is Array:
		return []
	var clean := CoreOptionsCache.sanitize_definitions(raw)
	if not clean.is_empty():
		_cache[core_key] = clean
	return clean.duplicate(true)


func cache_path_for(core_key: String) -> String:
	var safe := ""
	for index in core_key.length():
		var character := core_key.substr(index, 1)
		if character.is_valid_identifier() or (character >= "0" and character <= "9") or character == "_" or character == "-":
			safe += character
		else:
			safe += "_"
	if safe.is_empty():
		safe = "core"
	return "%s/%s.json" % [CACHE_DIR, safe]


## Deprecated compatibility wrapper; sanitization lives in CoreOptionsCache.
func _sanitize_definitions(raw: Variant) -> Array:
	return CoreOptionsCache.sanitize_definitions(raw)


# --- Isolated probe (not supported on web) ----------------------------------

func start_probe(core_key: String, _core_path: String) -> int:
	_probe_state = 2
	return ERR_UNAVAILABLE


func is_probe_active() -> bool:
	return false


func poll_probe() -> Dictionary:
	return { "state": 2, "error": "option_probe_unsupported" }


func cancel_probe() -> void:
	_probe_state = 0
