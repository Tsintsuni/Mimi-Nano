extends Node

## Single source of truth for user configuration (user://config.json).
## Unknown keys are preserved, known keys are validated, and writes go
## through a temporary file before replacing the real one. On web the IDBFS
## store is flushed after the atomic write (JavaScriptBridge.force_fs_sync).

signal changed(key: String)
signal loaded

const ControllerBindings = preload("res://src/ui/models/controller_bindings.gd")
const RecentGames = preload("res://src/ui/models/recent_games.gd")
const FavoriteGames = preload("res://src/ui/models/favorite_games.gd")
const ShaderLibrary = preload("res://src/ui/models/shader_library.gd")
const FlashGuard = preload("res://src/ui/models/flash_guard.gd")
const CheatModel = preload("res://src/ui/models/cheat_model.gd")
const Storage = preload("res://src/core/storage.gd")

const CONFIG_PATH := "user://config.json"
const SUPPORTED_LOCALES: Array[String] = ["en", "es_MX"]
const TOUCH_CHOICES: Array[String] = ["auto", "on", "off"]
const SOUND_CHOICES: Array[String] = ["off", "low", "medium", "high"]
## The UI is always responsive full-window now; legacy pixel/fill/stretch
## values from older configs sanitize to "responsive".
const DISPLAY_MODES: Array[String] = ["responsive"]
const ASPECT_MODES: Array[String] = ["core", "raw", "4:3", "16:9"]
const BODY_TEXT_SIZES := [11, 12, 13]
const BODY_TEXT_DEFAULT := 12
const TOUCH_OPACITY_MIN := 30
const TOUCH_OPACITY_MAX := 100
const TOUCH_OPACITY_DEFAULT := 65
const TOUCH_SCALE_MIN := 80
const TOUCH_SCALE_MAX := 130
const TOUCH_SCALE_DEFAULT := 100
## Rewind presets: keyframe interval in emulated frames and ring size in MiB.
const REWIND_INTERVALS: Array[int] = [15, 30, 60]
const REWIND_INTERVAL_DEFAULT := 30
const REWIND_BUDGETS_MB: Array[int] = [16, 32, 64]
const REWIND_BUDGET_DEFAULT := 32
## A/V sync vs. input responsiveness. "sync" keeps video delayed to match the
## device's audio output latency; "low_latency" presents frames immediately.
const AUDIO_LATENCY_MODES: Array[String] = ["sync", "balanced", "low_latency"]
const AUDIO_LATENCY_DEFAULT := "sync"

const DEFAULTS := {
	"pause_hint_seen": false,
	"locale": "",
	"touch_controls": "auto",
	"touch_opacity": TOUCH_OPACITY_DEFAULT,
	"touch_scale": TOUCH_SCALE_DEFAULT,
	"touch_haptics": true,
	"ui_sound": "low",
	"ui_effects": true,
	"body_text_size": BODY_TEXT_DEFAULT,
	"display_mode": "responsive",
	"aspect_mode": "core",
	"controller_bindings": {},
	"core_options": {},
	"game_core_options": {},
	"rewind_enabled": true,
	"rewind_interval_frames": REWIND_INTERVAL_DEFAULT,
	"rewind_budget_mb": REWIND_BUDGET_DEFAULT,
	"quick_resume": true,
	"audio_latency_mode": AUDIO_LATENCY_DEFAULT,
	"recent_games": [],
	"favorite_games": [],
	"shader_default": {},
	"shader_profiles": {},
	"flash_guard": "standard",
	"cheats": {},
}

var data: Dictionary = {}


func _ready() -> void:
	reload()


func reload() -> void:
	var previous := data.duplicate(true)
	data = _defaults()
	if FileAccess.file_exists(CONFIG_PATH):
		var parsed: Variant = _parse_json(Storage.read_text(CONFIG_PATH, false))
		if not (parsed is Dictionary) and FileAccess.file_exists(CONFIG_PATH + ".bak"):
			var backup_parsed: Variant = _parse_json(Storage.read_text(CONFIG_PATH + ".bak", false))
			if backup_parsed is Dictionary:
				push_warning("Config: restored %s from backup." % CONFIG_PATH)
				parsed = backup_parsed
		if parsed is Dictionary:
			data = _sanitize(parsed)
		else:
			push_warning("Config: ignoring malformed %s; using defaults." % CONFIG_PATH)
	loaded.emit()
	if previous != data:
		for key: String in DEFAULTS:
			if previous.get(key) != data.get(key):
				changed.emit(key)


func get_value(key: String) -> Variant:
	return data.get(key, DEFAULTS.get(key))


func get_pause_hint_seen() -> bool:
	return bool(data.get("pause_hint_seen", false))


func get_locale() -> String:
	return str(data.get("locale", ""))


func set_locale(locale: String) -> bool:
	return set_value("locale", locale)


func get_touch_controls() -> String:
	return str(data.get("touch_controls", "auto"))


func set_touch_controls(mode: String) -> bool:
	return set_value("touch_controls", mode)


func get_touch_opacity() -> int:
	return clampi(int(data.get("touch_opacity", TOUCH_OPACITY_DEFAULT)), TOUCH_OPACITY_MIN, TOUCH_OPACITY_MAX)


func set_touch_opacity(value: int) -> bool:
	return set_value("touch_opacity", clampi(value, TOUCH_OPACITY_MIN, TOUCH_OPACITY_MAX))


func get_touch_scale() -> int:
	return clampi(int(data.get("touch_scale", TOUCH_SCALE_DEFAULT)), TOUCH_SCALE_MIN, TOUCH_SCALE_MAX)


func set_touch_scale(value: int) -> bool:
	return set_value("touch_scale", clampi(value, TOUCH_SCALE_MIN, TOUCH_SCALE_MAX))


func get_touch_haptics() -> bool:
	return bool(data.get("touch_haptics", true))


func set_touch_haptics(enabled: bool) -> bool:
	return set_value("touch_haptics", enabled)


func get_ui_sound() -> String:
	return str(data.get("ui_sound", "low"))


func set_ui_sound(level: String) -> bool:
	return set_value("ui_sound", level)


func get_ui_effects() -> bool:
	return bool(data.get("ui_effects", true))


func set_ui_effects(enabled: bool) -> bool:
	return set_value("ui_effects", enabled)


func get_body_text_size() -> int:
	var value := int(data.get("body_text_size", BODY_TEXT_DEFAULT))
	return value if value in BODY_TEXT_SIZES else BODY_TEXT_DEFAULT


func set_body_text_size(size: int) -> bool:
	return set_value("body_text_size", size)


func get_display_mode() -> String:
	return "responsive"


func set_display_mode(_mode: String) -> bool:
	return set_value("display_mode", "responsive")


func get_aspect_mode() -> String:
	var mode := str(data.get("aspect_mode", "core"))
	return mode if mode in ASPECT_MODES else "core"


func set_aspect_mode(mode: String) -> bool:
	return set_value("aspect_mode", mode)


func get_controller_bindings() -> Dictionary:
	return (data.get("controller_bindings", {}) as Dictionary).duplicate(true)


func set_controller_bindings(profiles: Dictionary) -> bool:
	return set_value("controller_bindings", profiles)


func get_core_options() -> Dictionary:
	return (data.get("core_options", {}) as Dictionary).duplicate(true)


func set_core_options(options: Dictionary) -> bool:
	return set_value("core_options", options)


func get_game_core_options() -> Dictionary:
	return (data.get("game_core_options", {}) as Dictionary).duplicate(true)


func set_game_core_options(options: Dictionary) -> bool:
	return set_value("game_core_options", options)


func get_rewind_enabled() -> bool:
	return bool(data.get("rewind_enabled", true))


func set_rewind_enabled(enabled: bool) -> bool:
	return set_value("rewind_enabled", enabled)


func get_rewind_interval_frames() -> int:
	return int(data.get("rewind_interval_frames", REWIND_INTERVAL_DEFAULT))


func set_rewind_interval_frames(frames: int) -> bool:
	return set_value("rewind_interval_frames", frames)


func get_rewind_budget_mb() -> int:
	return int(data.get("rewind_budget_mb", REWIND_BUDGET_DEFAULT))


func set_rewind_budget_mb(megabytes: int) -> bool:
	return set_value("rewind_budget_mb", megabytes)


func get_rewind_budget_bytes() -> int:
	return get_rewind_budget_mb() * 1024 * 1024


func get_quick_resume() -> bool:
	return bool(data.get("quick_resume", true))


func set_quick_resume(enabled: bool) -> bool:
	return set_value("quick_resume", enabled)


func get_audio_latency_mode() -> String:
	var mode := str(data.get("audio_latency_mode", AUDIO_LATENCY_DEFAULT))
	return mode if mode in AUDIO_LATENCY_MODES else AUDIO_LATENCY_DEFAULT


func set_audio_latency_mode(mode: String) -> bool:
	return set_value("audio_latency_mode", mode)


func get_recent_games() -> Array:
	return (data.get("recent_games", []) as Array).duplicate(true)


func set_recent_games(entries: Array) -> bool:
	return set_value("recent_games", entries)


func get_favorite_games() -> Array:
	return (data.get("favorite_games", []) as Array).duplicate(true)


func set_favorite_games(entries: Array) -> bool:
	return set_value("favorite_games", entries)


func get_shader_default() -> Dictionary:
	return ShaderLibrary.sanitize_profile(data.get("shader_default", {}))


func set_shader_default(profile: Dictionary) -> bool:
	return set_value("shader_default", ShaderLibrary.sanitize_profile(profile))


func get_shader_profile(key: String) -> Dictionary:
	if key.is_empty():
		return {}
	var profiles: Dictionary = data.get("shader_profiles", {})
	if not profiles.has(key) or not profiles[key] is Dictionary:
		return {}
	return ShaderLibrary.sanitize_profile(profiles[key], true)


func set_shader_profile(key: String, profile: Dictionary) -> bool:
	if key.is_empty():
		return false
	var profiles := (data.get("shader_profiles", {}) as Dictionary).duplicate(true)
	if profile.is_empty():
		profiles.erase(key)
	else:
		profiles[key] = ShaderLibrary.sanitize_profile(profile, true)
	return set_value("shader_profiles", profiles)


func get_effective_shader_profile(key: String) -> Dictionary:
	var profile := get_shader_profile(key)
	if profile.is_empty():
		profile = get_shader_default()
	else:
		profile = ShaderLibrary.sanitize_profile(profile, true)
	return profile


func get_flash_guard_mode() -> String:
	return FlashGuard.sanitize_mode(data.get("flash_guard", "standard"))


func set_flash_guard_mode(mode: String) -> bool:
	var clean := FlashGuard.sanitize_mode(mode)
	if clean == "standard" and mode != "standard" and mode != "off" and mode != "strong":
		clean = "standard"
	return set_value("flash_guard", clean)


func get_effective_flash_guard_mode(key: String) -> String:
	var profile := get_shader_profile(key)
	var override := FlashGuard.sanitize_per_game_mode(profile.get("flash_guard", "inherit"))
	if override == "inherit":
		return get_flash_guard_mode()
	return override


func set_value(key: String, value: Variant) -> bool:
	return update({ key: value })


## Applies several values, writes at most once, and emits changed per key
## whose effective stored value actually changed.
func update(values: Dictionary) -> bool:
	var changed_keys: Array[String] = []
	var previous_values := {}
	for raw_key: Variant in values:
		var key := str(raw_key)
		if not DEFAULTS.has(key):
			continue
		var validated: Variant = _validate(key, values[raw_key])
		if data.get(key) != validated:
			previous_values[key] = data.get(key)
			data[key] = validated
			changed_keys.append(key)
	if changed_keys.is_empty():
		return false
	if not save():
		for key: String in changed_keys:
			if previous_values.has(key):
				data[key] = previous_values[key]
			else:
				data.erase(key)
		return false
	for key: String in changed_keys:
		changed.emit(key)
	return true


func save() -> bool:
	var text := JSON.stringify(data, "\t")
	if not Storage.write_text_atomic(CONFIG_PATH, text, true):
		push_warning("Config: cannot save %s." % CONFIG_PATH)
		return false
	flush_web_fs()
	return true


static func flush_web_fs() -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.force_fs_sync()


func get_snapshot() -> Dictionary:
	return data.duplicate(true)


func _defaults() -> Dictionary:
	return DEFAULTS.duplicate(true)


func _parse_json(text: String) -> Variant:
	if text.strip_edges().is_empty():
		return null
	var json := JSON.new()
	if json.parse(text) != OK:
		return null
	return json.data


func _sanitize(source: Dictionary) -> Dictionary:
	var out := _defaults()
	for raw_key: Variant in source:
		var key := str(raw_key)
		if not out.has(key):
			out[key] = source[raw_key]
	for key: String in DEFAULTS:
		if source.has(key):
			out[key] = _validate(key, source[key])
	return out


func _validate(key: String, value: Variant) -> Variant:
	match key:
		"pause_hint_seen":
			return bool(value) if value is bool else false
		"locale":
			var locale := str(value) if value != null else ""
			return locale if locale in SUPPORTED_LOCALES else ""
		"touch_controls":
			var mode := str(value) if value != null else ""
			return mode if mode in TOUCH_CHOICES else "auto"
		"touch_opacity":
			var opacity := int(value) if (value is int or value is float) else TOUCH_OPACITY_DEFAULT
			return clampi(opacity, TOUCH_OPACITY_MIN, TOUCH_OPACITY_MAX)
		"touch_scale":
			var scale_v := int(value) if (value is int or value is float) else TOUCH_SCALE_DEFAULT
			return clampi(scale_v, TOUCH_SCALE_MIN, TOUCH_SCALE_MAX)
		"touch_haptics":
			return bool(value) if value is bool else true
		"ui_sound":
			var level := str(value) if value != null else ""
			return level if level in SOUND_CHOICES else "low"
		"ui_effects":
			return bool(value) if value is bool else true
		"body_text_size":
			var body_size := int(value) if (value is int or value is float) else BODY_TEXT_DEFAULT
			return body_size if body_size in BODY_TEXT_SIZES else BODY_TEXT_DEFAULT
		"display_mode":
			return "responsive"
		"aspect_mode":
			var aspect_mode := str(value) if value != null else ""
			return aspect_mode if aspect_mode in ASPECT_MODES else "core"
		"controller_bindings":
			return ControllerBindings.sanitize_profiles(value)
		"core_options":
			return sanitize_core_options(value)
		"game_core_options":
			return sanitize_game_core_options(value)
		"rewind_enabled":
			return bool(value) if value is bool else true
		"rewind_interval_frames":
			var interval_v := int(value) if (value is int or value is float) else REWIND_INTERVAL_DEFAULT
			return interval_v if interval_v in REWIND_INTERVALS else REWIND_INTERVAL_DEFAULT
		"rewind_budget_mb":
			var budget_v := int(value) if (value is int or value is float) else REWIND_BUDGET_DEFAULT
			return budget_v if budget_v in REWIND_BUDGETS_MB else REWIND_BUDGET_DEFAULT
		"quick_resume":
			return bool(value) if value is bool else true
		"audio_latency_mode":
			var latency_mode := str(value) if value != null else ""
			return latency_mode if latency_mode in AUDIO_LATENCY_MODES else AUDIO_LATENCY_DEFAULT
		"recent_games":
			return RecentGames.sanitize(value)
		"favorite_games":
			return FavoriteGames.sanitize(value)
		"shader_default":
			return ShaderLibrary.sanitize_profile(value)
		"shader_profiles":
			return ShaderLibrary.sanitize_profiles_map(value)
		"flash_guard":
			return FlashGuard.sanitize_mode(value)
		"cheats":
			return CheatModel.sanitize_map(value)
	return DEFAULTS.get(key)


func sanitize_core_options(value: Variant) -> Dictionary:
	if not value is Dictionary:
		return {}
	var out := {}
	for raw_core: Variant in value:
		var core := str(raw_core).strip_edges()
		var raw_options: Variant = (value as Dictionary)[raw_core]
		if core.is_empty() or not raw_options is Dictionary:
			continue
		var options := {}
		for raw_key: Variant in raw_options:
			var option_key := str(raw_key).strip_edges()
			var option_value: Variant = (raw_options as Dictionary)[raw_key]
			if option_key.is_empty() or not (option_value is String or option_value is int or option_value is float or option_value is bool):
				continue
			options[option_key] = str(option_value)
		if not options.is_empty():
			out[core] = options
	return out


## Per-game core option overrides keyed by ROM SHA-256 id (64 hex chars).
func sanitize_game_core_options(value: Variant) -> Dictionary:
	if not value is Dictionary:
		return {}
	var out := {}
	for raw_game: Variant in value:
		var game_id := str(raw_game).strip_edges().to_lower()
		var raw_options: Variant = (value as Dictionary)[raw_game]
		if not _is_rom_id(game_id) or not raw_options is Dictionary:
			continue
		var options := {}
		for raw_key: Variant in raw_options:
			var option_key := str(raw_key).strip_edges()
			var option_value: Variant = (raw_options as Dictionary)[raw_key]
			if option_key.is_empty() or not (option_value is String or option_value is int or option_value is float or option_value is bool):
				continue
			options[option_key] = str(option_value)
		if not options.is_empty():
			out[game_id] = options
	return out


## Per-game cheat profiles keyed by ROM id (SHA-256 hex). Each profile is
## { "entries": [ {"name", "code", "enabled"} ] } stored only when non-empty.
func get_cheats(game_key: String) -> Dictionary:
	var raw: Variant = data.get("cheats", {})
	if not raw is Dictionary:
		return {}
	var profile: Variant = (raw as Dictionary).get(game_key, {})
	return CheatModel.sanitize_profile(profile)


func get_cheat_entries(game_key: String) -> Array:
	return CheatModel.entries_of(get_cheats(game_key))


func set_cheats(game_key: String, profile: Variant) -> bool:
	var key := game_key.strip_edges()
	if key.is_empty():
		return false
	var raw: Variant = data.get("cheats", {})
	var map: Dictionary = (raw as Dictionary).duplicate(true) if raw is Dictionary else {}
	var clean := CheatModel.sanitize_profile(profile)
	if clean.is_empty():
		map.erase(key)
	else:
		map[key] = clean
	return set_value("cheats", map)


func clear_cheats(game_key: String) -> bool:
	return set_cheats(game_key, {})


static func _is_rom_id(text: String) -> bool:
	if text.length() != 64:
		return false
	for index in text.length():
		var code := text.unicode_at(index)
		var hex := (code >= 48 and code <= 57) or (code >= 97 and code <= 102)
		if not hex:
			return false
	return true
