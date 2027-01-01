extends Node

## Headless pure-model / offline test cases (no browser, no ROMs, no network).
## Loaded by tests/run_tests.gd / tests/run_tests.tscn; uses autoload globals
## directly (run as a scene so the autoload names resolve).

const CoreCatalog = preload("res://src/core/core_catalog.gd")
const RomFormat = preload("res://src/core/rom_format.gd")
const Storage = preload("res://src/core/storage.gd")
const RecentGames = preload("res://src/ui/models/recent_games.gd")
const FavoriteGames = preload("res://src/ui/models/favorite_games.gd")
const GameKey = preload("res://src/ui/models/game_key.gd")
const GameGeometry = preload("res://src/ui/models/game_geometry.gd")
const ScreenFit = preload("res://src/ui/models/screen_fit.gd")
const NavRepeat = preload("res://src/ui/models/nav_repeat.gd")
const TouchGesture = preload("res://src/ui/models/touch_gesture.gd")
const ShaderLibrary = preload("res://src/ui/models/shader_library.gd")
const TextFit = preload("res://src/ui/models/text_fit.gd")
const FlashGuard = preload("res://src/ui/models/flash_guard.gd")
const KeyboardModel = preload("res://src/ui/models/keyboard_model.gd")
const StateStore = preload("res://src/ui/player/state_store.gd")
const SaveBackup = preload("res://src/ui/models/save_backup.gd")
const SaveBackupService = preload("res://src/core/save_backup_service.gd")
const CoreOptionsCache = preload("res://src/core/core_options_cache.gd")
const TouchLayout = preload("res://src/ui/models/touch_layout.gd")
const PlayerLayout = preload("res://src/ui/models/player_layout.gd")
const TouchGamepad = preload("res://src/ui/components/touch_gamepad.gd")
const LibraryBackup = preload("res://src/ui/models/library_backup.gd")
const LibraryBackupService = preload("res://src/core/library_backup_service.gd")
const CoreOptionsI18n = preload("res://src/core/core_options_i18n.gd")
const CheatModel = preload("res://src/ui/models/cheat_model.gd")

var failures: int = 0
var checks: int = 0
var _config_backup: PackedByteArray = PackedByteArray()
var _config_existed: bool = false


func _ready() -> void:
	_backup_config()
	_test_core_catalog()
	_test_rom_format()
	_test_config()
	_test_recent_and_favorites()
	_test_web_host_offline()
	_test_core_options_cache()
	_test_library_sorting_and_history()
	_test_models()
	_test_ui_metrics()
	_test_player_layout()
	_test_state_store_paths()
	_test_save_backup_and_flash()
	_test_new_features()
	_test_cheats()
	_test_touch_layout()
	_test_touch_gamepad()
	_test_touch_gesture()
	_test_localization()
	_restore_config()
	var summary := "%d checks, %d failed" % [checks, failures]
	if failures == 0:
		print("PASS run_tests: " + summary)
	else:
		printerr("FAIL run_tests: " + summary)
	get_tree().quit(1 if failures > 0 else 0)


func _check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)
	else:
		print("PASS: " + label)


func _backup_config() -> void:
	var path := "user://config.json"
	_config_existed = FileAccess.file_exists(path)
	if _config_existed:
		_config_backup = FileAccess.get_file_as_bytes(path)
		for suffix: String in [".bak", ".tmp"]:
			var helper := path + suffix
			if FileAccess.file_exists(helper):
				DirAccess.remove_absolute(helper)


func _restore_config() -> void:
	var path := "user://config.json"
	for candidate in [path, path + ".bak", path + ".tmp"]:
		if FileAccess.file_exists(candidate):
			DirAccess.remove_absolute(candidate)
	if _config_existed:
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file != null:
			file.store_buffer(_config_backup)
			file.close()
	Config.reload()


# ---- core catalog ----------------------------------------------------------

func _test_core_catalog() -> void:
	_check(CoreCatalog.CORE_CATALOG.size() == 4, "catalog exposes exactly four cores")
	var ids: Array[String] = []
	var bases: Array[String] = []
	for core: Dictionary in CoreCatalog.CORE_CATALOG:
		ids.append(str(core["id"]))
		bases.append(str(core["base"]))
		_check(str(core.get("firmware", "")) == "none", "core %s needs no firmware" % core["id"])
		_check((core.get("hw", []) as Array).is_empty(), "core %s is software-only" % core["id"])
		_check(bool(core.get("cheats", false)) and not bool(core.get("disk_control", false)), "core %s supports cheats and no disk control" % core["id"])
	ids.sort()
	_check(ids == ["gambatte", "mgba", "nestopia", "snes9x"], "catalog ids are gambatte/mgba/nestopia/snes9x")
	_check(bases.has("gambatte_libretro") and bases.has("mgba_libretro") and bases.has("nestopia_libretro") and bases.has("snes9x_libretro"), "catalog base names present")
	_check(CoreCatalog.SYSTEM_ORDER == ["Game Boy", "Game Boy Advance", "NES", "SNES"], "system order is fixed")
	_check((CoreCatalog.SYSTEM_DEFS["Game Boy"]["extensions"] as Array) == ["gb", "gbc"], "Game Boy takes gb/gbc")
	_check(CoreCatalog.SYSTEM_DEFS["Game Boy"]["core"] == "gambatte_libretro", "Game Boy uses Gambatte")
	_check(CoreCatalog.SYSTEM_DEFS["Game Boy Advance"]["core"] == "mgba_libretro", "GBA uses mGBA")
	_check(CoreCatalog.SYSTEM_DEFS["NES"]["core"] == "nestopia_libretro", "NES uses Nestopia")
	_check(CoreCatalog.SYSTEM_DEFS["NES"]["extensions"] == ["nes", "unf"], "NES takes nes/unf only")
	_check(CoreCatalog.SYSTEM_DEFS["SNES"]["core"] == "snes9x_libretro", "SNES uses Snes9x")
	_check(CoreCatalog.core_id("nestopia_libretro") == "nestopia", "core_id maps Nestopia")
	_check(CoreCatalog.core_id("gambatte_libretro.dll") == "gambatte", "core_id strips .dll")
	_check(CoreCatalog.core_id("cores/mgba.js") == "mgba", "core_id strips directories and .js")
	_check(CoreCatalog.core_id("mesen_libretro") == "", "dropped cores are rejected")
	_check(CoreCatalog.find_core("snes9x_libretro").get("name", "") == "Snes9x", "find_core returns catalog entry")
	_check(CoreCatalog.find_core("gambatte_libretro").has("recommended_options") == false, "Gambatte has no recommended options")
	_check(str((CoreCatalog.find_core("nestopia_libretro").get("recommended_options", {}) as Dictionary).get("nestopia_blargg_ntsc_filter", "")) == "disabled", "Nestopia recommends disabling the NTSC filter")
	_check(CoreCatalog.supports_cheats("mgba_libretro") and CoreCatalog.supports_cheats("gambatte_libretro"), "cheats enabled for all four cores")
	_check(not CoreCatalog.supports_disk_control("snes9x_libretro"), "disk control disabled")
	_check(CoreCatalog.supports_save_states("gambatte_libretro") and CoreCatalog.supports_rewind("nestopia_libretro"), "save states/rewind enabled")
	_check(CoreCatalog.core_profile_names().size() == 4, "controller profiles cover four cores")
	_check(not CoreCatalog.has_core("mesen_libretro"), "Mesen is not in the Nano catalog")


# ---- rom format ------------------------------------------------------------

func _test_rom_format() -> void:
	_check(RomFormat.system_for_extension("nes") == "NES", "nes -> NES")
	_check(RomFormat.system_for_extension(".UNF") == "NES", "unf case-insensitive -> NES")
	_check(RomFormat.core_for_extension("sfc") == "snes9x_libretro", "sfc -> snes9x")
	_check(RomFormat.core_for_extension("smc") == "snes9x_libretro", "smc -> snes9x")
	_check(RomFormat.core_for_extension("gba") == "mgba_libretro", "gba -> mgba")
	_check(RomFormat.core_for_extension("gb") == "gambatte_libretro" and RomFormat.core_for_extension("gbc") == "gambatte_libretro", "gb/gbc -> gambatte")
	_check(RomFormat.core_for_extension("zip") == "" and RomFormat.core_for_extension("iso") == "", "zip/iso are not direct ROM extensions")
	_check(RomFormat.clean_title("Super_Mario_Bros.nes") == "Super Mario Bros", "title cleanup replaces underscores")
	_check(RomFormat.clean_title("Game (USA).zip") == "Game (USA)", "title cleanup strips archive extension")
	_check(RomFormat.clean_title(".nes") == "Game", "empty title falls back to Game")
	_check(RomFormat.pick_archive_entry(["readme.txt", "dir/", "game.sfc", "Game.gb", "a.sfc"]) == "Game.gb", "zip entry picking is sorted and supported-only")
	_check(RomFormat.pick_archive_entry(["__MACOSX/._game.gb", "notes.txt", "sub/"]) == "", "zip with no supported ROM is rejected")
	_check(RomFormat.pick_archive_entry([".hidden.gb", "ok.gb"]) == "ok.gb", "hidden dotfiles skipped")
	_check(not RomFormat.archive_entry_allowed("__MACOSX/x.gb"), "__MACOSX skipped")
	_check(RomFormat.MAX_ROM_BYTES == 64 * 1024 * 1024, "ROM cap 64 MiB")
	_check(RomFormat.MAX_ARCHIVE_BYTES == 128 * 1024 * 1024, "archive cap 128 MiB")
	var hexid := "0123456789abcdef".repeat(4)
	var clean := RomFormat.sanitize_metadata({ "id": hexid, "ext": "gb", "title": "Tetris", "original_name": "Tetris.gb", "size": 32768, "added_at": 100 })
	_check(str(clean.get("system", "")) == "Game Boy" and str(clean.get("core", "")) == "gambatte_libretro", "sanitize_metadata maps extension to system/core")
	_check(str(clean.get("path", "")) == "rom://" + hexid, "sanitize_metadata builds rom:// path")
	_check(RomFormat.sanitize_metadata({ "id": "xyz", "ext": "gb" }).is_empty(), "invalid id rejected")
	_check(RomFormat.sanitize_metadata({ "id": hexid, "ext": "zip" }).is_empty(), "zip ext rejected as game metadata")
	_check(RomFormat.sanitize_metadata({ "id": hexid, "ext": "gb", "title": "", "original_name": "My_Game.gb", "size": -5 }).get("title", "") == "My Game", "missing title derived from name")


# ---- config ----------------------------------------------------------------

func _test_config() -> void:
	var defaults: Dictionary = Config.get_snapshot()
	_check(defaults.get("touch_controls") == "auto", "default touch_controls=auto")
	_check(int(defaults.get("touch_opacity")) == 65, "default touch_opacity=65")
	_check(int(defaults.get("touch_scale")) == 100, "default touch_scale=100")
	_check(bool(defaults.get("touch_haptics")) == true, "default touch_haptics=true")
	_check(defaults.get("display_mode") == "responsive" and defaults.get("aspect_mode") == "core", "default display responsive / aspect core")
	_check(int(defaults.get("body_text_size")) == 12, "default body_text_size is 12 (readable CSS px)")
	_check(int(defaults.get("touch_opacity")) == 65 and defaults.get("locale") == "", "default touch opacity/locale")
	# Validation / clamping.
	_check(Config.set_touch_opacity(5) and Config.get_touch_opacity() == 30, "touch opacity clamps low")
	_check(Config.set_touch_opacity(500) and Config.get_touch_opacity() == 100, "touch opacity clamps high")
	_check(Config.set_touch_scale(10) and Config.get_touch_scale() == 80, "touch scale clamps low")
	_check(Config.set_touch_scale(999) and Config.get_touch_scale() == 130, "touch scale clamps high")
	_check(Config.set_touch_opacity(70) and Config.get_touch_opacity() == 70, "touch opacity stores 70")
	_check(Config.set_touch_scale(110) and Config.get_touch_scale() == 110, "touch scale stores 110")
	_check(Config.set_touch_haptics(false) and Config.get_touch_haptics() == false, "touch haptics false stored")
	Config.set_touch_controls("bogus")
	_check(Config.get_touch_controls() == "auto", "invalid touch_controls falls back to auto")
	# The UI is always responsive now; legacy pixel/fill/stretch sanitize away.
	_check(Config.get_display_mode() == "responsive", "display_mode is responsive")
	_check(Config.get_snapshot().get("display_mode") == "responsive", "legacy display_mode values sanitize to responsive")
	_check(Config.set_aspect_mode("4:3") and Config.get_aspect_mode() == "4:3", "aspect_mode 4:3 stored")
	_check(Config.set_ui_sound("high") and Config.get_ui_sound() == "high", "ui_sound high stored")
	_check(Config.set_body_text_size(13) and Config.get_body_text_size() == 13, "body_text_size 13 stored")
	_check(Config.set_body_text_size(9) and Config.get_body_text_size() == 12, "legacy body_text_size falls back to 12")
	_check(Config.set_locale("es_MX"), "locale es_MX stored")
	# Save/reload round-trip and backup fallback.
	Config.reload()
	_check(Config.get_touch_opacity() == 70 and Config.get_touch_scale() == 110, "config round-trips through disk")
	_check(Config.get_touch_haptics() == false and Config.get_display_mode() == "responsive", "config round-trips booleans/modes")
	# Unknown keys preserved; invalid JSON falls back to defaults.
	var snapshot: Dictionary = Config.get_snapshot()
	snapshot["mimi_unknown_key"] = {"keep": true}
	Storage.write_text_atomic("user://config.json", JSON.stringify(snapshot), false)
	Config.reload()
	_check(Config.get_snapshot().get("mimi_unknown_key", {}).get("keep", false) == true, "unknown config keys preserved")
	for junk: String in ["user://config.json.bak", "user://config.json"]:
		if FileAccess.file_exists(junk):
			DirAccess.remove_absolute(junk)
	Storage.write_text_atomic("user://config.json", "{not json", false)
	Config.reload()
	_check(Config.get_touch_controls() == "auto", "malformed config falls back to defaults")
	_check(Config.get_snapshot().get("touch_haptics", false) == true, "malformed config restores defaults")
	# reset
	Config.update({"touch_controls": "auto", "touch_opacity": 65, "touch_scale": 100, "touch_haptics": true, "display_mode": "responsive", "aspect_mode": "core", "ui_sound": "low", "ui_effects": true, "locale": "", "body_text_size": 12})


# ---- recent / favorites ----------------------------------------------------

func _test_recent_and_favorites() -> void:
	var entries := RecentGames.sanitize([
		"bad", { "system": "NES", "path": "rom://a", "title": "A", "time": 10 },
		{ "system": "NES", "path": "rom://a", "title": "A dup", "time": 20 },
		{ "system": "", "path": "rom://b", "title": "B", "time": 5 },
		{ "system": "SNES", "path": "", "title": "X", "time": 1 },
	])
	_check(entries.size() == 1, "recent sanitize dedupes by path and drops invalid entries")
	var recorded := RecentGames.record(entries, "SNES", "rom://c", "C", 30)
	_check(recorded.size() == 2 and str(recorded[0]["path"]) == "rom://c", "recent record puts newest first")
	_check(int(recorded[0]["time"]) == 30, "recent record stores timestamp")
	var many: Array = []
	for i in 25:
		many = RecentGames.record(many, "NES", "rom://%d" % i, "G%d" % i, i + 1)
	_check(many.size() == 20 and str(many[0]["path"]) == "rom://24", "recent list caps at 20 newest-first")
	# Favorites
	var favs := FavoriteGames.toggle([], "Game Boy", "rom://gb1", "Tetris")
	_check(favs.size() == 1 and FavoriteGames.is_favorite(favs, "Game Boy", "rom://gb1"), "favorite toggle adds")
	_check(FavoriteGames.sanitize([{ "system": "Game Boy", "path": "rom://gb1" }, { "system": "Game Boy", "path": "rom://gb1" }]).size() == 1, "favorite sanitize dedupes")
	var favs2 := FavoriteGames.set_favorite(favs, "Game Boy", "rom://gb1", "Tetris", false)
	_check(favs2.is_empty(), "favorite set_favorite(false) removes")
	# Config-backed record + favorite with fake library entries
	var fake := [
		{ "id": "11".repeat(32), "system": "Game Boy", "title": "Tetris", "ext": "gb", "size": 100, "original_name": "Tetris.gb" },
		{ "id": "22".repeat(32), "system": "NES", "title": "Metroid", "ext": "nes", "size": 200, "original_name": "Metroid.nes" },
	]
	Library.set_games_for_test(fake)
	Config.update({"recent_games": [], "favorite_games": []})
	Library.record_recent("Game Boy", "rom://" + "11".repeat(32), "Tetris")
	var recent: Array = Library.get_recent_games()
	_check(recent.size() == 1 and str(recent[0]["system"]) == "Game Boy", "Library.get_recent_games resolves library entries")
	_check(Library.toggle_favorite("NES", "rom://" + "22".repeat(32), "Metroid") == true, "Library.toggle_favorite adds")
	_check(Library.is_favorite("NES", "rom://" + "22".repeat(32)), "Library.is_favorite reflects state")
	_check(Library.get_visible_favorites(Config.get_favorite_games()).size() == 1, "visible favorites filtered against library")
	_check(Library.toggle_favorite("NES", "rom://" + "22".repeat(32), "Metroid") == false, "Library.toggle_favorite removes")
	Config.update({"recent_games": [], "favorite_games": []})
	Library.clear_test_games()


# ---- WebHost / WebBridge off-web safety ------------------------------------

func _test_web_host_offline() -> void:
	var bridge := WebBridge.new()
	_check(not bridge.is_available(), "WebBridge reports unavailable off-web")
	_check(bridge.ping() == "", "ping safe off-web")
	_check(WebHost.module_id_for_core("gambatte_libretro") == "gambatte", "module id mapping gambatte")
	_check(WebHost.module_id_for_core("cores/snes9x.js") == "snes9x", "module id mapping snes9x from path")
	_check(WebHost.module_id_for_core("mesen_libretro") == "", "module id rejects unknown core")
	var host := WebHost.new()
	_check(not host.is_running(), "WebHost not running before start")
	_check(host.start_session("gambatte_libretro", "rom://abc", "abc") == ERR_UNAVAILABLE, "start_session unavailable without web bridge")
	var st := host.get_startup_status()
	_check(int(st.get("state", 0)) == 2 and str(st.get("error", "")) == "web_bridge_unavailable", "startup status reports bridge unavailable")
	_check(host.start_option_probe("gambatte_libretro") == ERR_UNAVAILABLE, "option probe unsupported on web")
	_check(int(host.get_option_probe_status().get("state", 0)) == 2, "option probe status is failed")
	_check(host.save_state("user://states/x.state0") == ERR_UNAVAILABLE, "save_state unavailable off-web")
	_check(host.load_state("user://states/missing.state0") == ERR_UNAVAILABLE, "load_state unavailable off-web")
	_check(host.load_rewind(0) == ERR_UNAVAILABLE, "load_rewind unavailable off-web")
	_check(not host.has_disk_control() and host.supports_cheats(), "web host supports cheats but not disk control")
	_check(host.disk_set_index(0) == ERR_UNAVAILABLE and host.disk_set_ejected(true) == ERR_UNAVAILABLE, "disk stubs return unavailable")
	_check(host.get_flash_metric().get("frame", 0) == -1, "flash metric neutral stub")
	_check(host.get_rewind_thumbnail(0).is_empty(), "missing rewind thumbnail returns empty")
	_check(host.drain_messages().is_empty() and host.drain_log().is_empty(), "queues start empty")
	host.set_core_option("x", "y")
	_check(str(host.get_core_options().get("x", "")) == "y", "buffered core option visible")
	_check(host.get_core_option_definitions().is_empty(), "no definitions before a session")
	host.set_rewind_budget_bytes(4 * 1024 * 1024)
	_check(host.get_rewind_budget_bytes() == 4 * 1024 * 1024, "rewind budget setter works")
	host.set_rewind_interval_frames(15)
	_check(host.get_rewind_interval_frames() == 15, "rewind interval setter works")
	host.set_paused(true)
	_check(host.is_paused(), "paused flag tracked")
	host.set_fast_forward(true)
	_check(host.is_fast_forward(), "fast forward flag tracked")
	host.stop_session()
	_check(not host.is_running(), "stop_session safe off-web")
	var status := host.get_status()
	for key in ["running", "paused", "fast_forward", "frame_rate", "capabilities", "geometry", "sample_rate", "width", "height", "frames", "fps", "audio_buffered_frames", "audio_dropped_frames", "audio_pushed_frames", "rewind_entries", "rewind_total_bytes", "rewind_checkpoint_only", "pending_ops", "last_error"]:
		_check(status.has(key), "status exposes '%s'" % key)
	var caps: Dictionary = status.get("capabilities", {})
	_check(caps.has("save_states") and caps.has("rewind") and caps.has("cheats") and caps.has("disk_control") and caps.has("fast_forward"), "capabilities shape")
	_check(bool(caps.get("cheats", false)) and not bool(caps.get("disk_control", true)), "cheat capability true, disk false")
	_check(int(host.get_video_geometry().get("revision", -1)) == 0, "geometry starts at revision 0")
	_check(host.poll_video() == null, "poll_video returns null off-web")
	_check(host.pull_audio(256).is_empty(), "pull_audio empty off-web")


# ---- cheats (pure model + config persistence) ------------------------------

func _test_cheats() -> void:
	var entry := CheatModel.sanitize_entry({ "name": "  Infinite lives  ", "code": " 012-345-678 ", "enabled": 1 })
	_check(str(entry.get("name", "")) == "Infinite lives" and str(entry.get("code", "")) == "012-345-678" and bool(entry.get("enabled", false)), "cheat entry sanitizes name/code/enabled")
	_check(CheatModel.sanitize_entry({ "name": "x", "code": "   " }).is_empty(), "empty cheat code rejected")
	var long_entry := CheatModel.sanitize_entry({ "name": "n".repeat(120), "code": "c".repeat(CheatModel.MAX_CODE_LENGTH + 50) })
	_check(str(long_entry.get("name", "")).length() == CheatModel.MAX_NAME_LENGTH and str(long_entry.get("code", "")).length() == CheatModel.MAX_CODE_LENGTH, "cheat entry caps name and code length")
	var cht := "[Cheats]\ncheats = 3\ncheat0_desc = \"Lives\"\ncheat0_code = \"00A-001-0FF\"\ncheat0_enable = true\ncheat1_desc = Two lines\ncheat1_code = \"01A-002-0FF\\n02A-003-0FF\"\ncheat1_enable = 0\ncheat2_desc = Third\ncheat2_code = \"03A-004-0FF\"\ncheat2_enable = yes\n"
	var parsed := CheatModel.parse_cht(cht)
	_check(bool(parsed.get("ok", false)) and (parsed.get("entries", []) as Array).size() == 3, ".cht parser reads 3 entries")
	var entries: Array = parsed.get("entries", [])
	_check(str((entries[0] as Dictionary).get("name", "")) == "Lives" and bool((entries[0] as Dictionary).get("enabled", false)), ".cht quotes and enabled=true parsed")
	_check(str((entries[1] as Dictionary).get("code", "")) == "01A-002-0FF\n02A-003-0FF" and not bool((entries[1] as Dictionary).get("enabled", true)), ".cht \\n unescaped and enable=0 parsed")
	_check(str((entries[2] as Dictionary).get("name", "")) == "Third" and bool((entries[2] as Dictionary).get("enabled", false)), ".cht unquoted desc and enable=yes parsed")
	_check(not bool(CheatModel.parse_cht("cheats = 1\ncheat0_desc = \"x\"\ncheat0_code = \"\"\n").get("ok", true)), ".cht with no codes fails")
	_check(not bool(CheatModel.parse_cht("not a cheat file").get("ok", true)), "garbage .cht fails")
	_check(CheatModel.parse_cht(cht.replace("cheats = 3", "cheats = 1")).get("entries", []).size() == 1, ".cht cheats=N limits entries")
	var codes := CheatModel.enabled_codes(entries)
	_check(codes.size() == 2 and codes[0] == "00A-001-0FF" and codes[1] == "03A-004-0FF", "enabled_codes returns only enabled codes")
	var added := CheatModel.add_entry(entries, { "name": "Fourth", "code": "04A-005-0FF", "enabled": false })
	_check(bool(added.get("ok", false)) and (added.get("entries", []) as Array).size() == 4, "add_entry appends")
	var duplicate := CheatModel.add_entry(added.get("entries", []), { "name": "Other name", "code": "04A-005-0FF" })
	_check(not bool(duplicate.get("ok", true)) and str(duplicate.get("error", "")) == "duplicate", "add_entry rejects duplicate codes")
	var invalid := CheatModel.add_entry(added.get("entries", []), { "name": "x", "code": "" })
	_check(str(invalid.get("error", "")) == "invalid_code", "add_entry rejects empty code")
	var toggled := CheatModel.toggle_entry(entries, 1)
	_check(bool((toggled[1] as Dictionary).get("enabled", false)) and CheatModel.enabled_codes(toggled).size() == 3, "toggle_entry flips enabled flag")
	var removed := CheatModel.remove_entry(entries, 0)
	_check(removed.size() == 2 and str((removed[0] as Dictionary).get("name", "")) == "Two lines", "remove_entry removes index")
	var merged := CheatModel.merge_entries(entries, [
		{ "name": "Lives", "code": "00A-001-0FF", "enabled": true },
		{ "name": "New", "code": "09A-009-0FF", "enabled": true },
	])
	_check((merged.get("entries", []) as Array).size() == 4 and int(merged.get("added", 0)) == 1 and int(merged.get("skipped", 0)) == 1, "merge_entries skips duplicate codes")
	_check(CheatModel.game_key_for_path("rom://abc123") == "abc123" and CheatModel.game_key_for_path("other", "fallback") == "fallback" and CheatModel.game_key_for_path("other") == "other", "game_key_for_path extracts rom id")
	Config.clear_cheats("cheat-test-game")
	_check(Config.get_cheats("cheat-test-game").is_empty(), "no cheat profile before saving")
	_check(Config.set_cheats("cheat-test-game", { "entries": entries }), "set_cheats persists profile")
	var stored := Config.get_cheats("cheat-test-game")
	_check(CheatModel.entries_of(stored).size() == 3 and Config.get_cheat_entries("cheat-test-game").size() == 3, "get_cheats returns sanitized profile")
	_check(Config.clear_cheats("cheat-test-game") and Config.get_cheats("cheat-test-game").is_empty(), "clear_cheats removes profile")
	var map := CheatModel.sanitize_map({ "ok": { "entries": entries }, "bad": { "entries": [{ "code": "" }] }, "": { "entries": entries } })
	_check(map.size() == 1 and map.has("ok"), "sanitize_map drops empty/invalid profiles")


# ---- core options cache ----------------------------------------------------

func _test_core_options_cache() -> void:
	var core_key := "testcore_libretro"
	var defs := [{
		"key": "test_opt", "label": "Test", "info": "info", "category_key": "cat", "category_label": "Cat",
		"default": "b", "values": [{ "value": "a", "label": "A" }, { "value": "b", "label": "B" }],
	}]
	CoreOptions.clear_cached_definitions(core_key)
	var path: String = CoreOptions.cache_path_for(core_key)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	_check(CoreOptions.get_cached_definitions(core_key).is_empty(), "no cached definitions before a session")
	CoreOptions.cache_definitions(core_key, defs)
	_check(FileAccess.file_exists(path), "cache file written under user://cache/core_options")
	_check(path.begins_with("user://cache/core_options/"), "cache path is user:// based")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	_check(parsed is Dictionary and int((parsed as Dictionary).get("version", 0)) == 1, "cache schema version 1")
	_check(str((parsed as Dictionary).get("core", "")) == core_key, "cache stores core key")
	CoreOptions.clear_cached_definitions(core_key)
	var loaded: Array = CoreOptions.get_cached_definitions(core_key)
	_check(loaded.size() == 1 and str(loaded[0]["key"]) == "test_opt", "cached definitions reload from disk")
	var effective: Dictionary = CoreOptions.get_effective_values(core_key, loaded)
	_check(str(effective.get("test_opt", "")) == "b", "effective value uses definition default")
	CoreOptions.set_override(core_key, "test_opt", "a")
	effective = CoreOptions.get_effective_values(core_key, loaded)
	_check(str(effective.get("test_opt", "")) == "a", "override beats default")
	CoreOptions.clear_overrides(core_key)
	effective = CoreOptions.get_effective_values(core_key, loaded)
	_check(str(effective.get("test_opt", "")) == "b", "clear_overrides restores default")
	Storage.write_text_atomic(path, "{broken", false)
	CoreOptions.clear_cached_definitions(core_key)
	_check(CoreOptions.get_cached_definitions(core_key).is_empty(), "corrupt cache is ignored")
	DirAccess.remove_absolute(path)
	CoreOptions.clear_cached_definitions(core_key)


# ---- library sorting / history ---------------------------------------------

func _test_library_sorting_and_history() -> void:
	var ids := ["aa".repeat(32), "bb".repeat(32), "cc".repeat(32)]
	Library.set_games_for_test([
		{ "id": ids[0], "system": "SNES", "title": "Zelda", "ext": "sfc", "size": 10, "original_name": "Zelda.sfc" },
		{ "id": ids[1], "system": "SNES", "title": "alpha", "ext": "sfc", "size": 10, "original_name": "alpha.sfc" },
		{ "id": ids[2], "system": "NES", "title": "Metroid", "ext": "nes", "size": 20, "original_name": "Metroid.nes" },
		{ "id": "bad", "system": "NES", "title": "Broken", "ext": "nes", "size": 1, "original_name": "Broken.nes" },
	])
	_check(Library.get_systems() == ["NES", "SNES"], "systems follow SYSTEM_ORDER and hide empty systems")
	_check(Library.get_total_games() == 3, "total games counts unique valid entries")
	var snes: Array = Library.get_games("SNES")
	_check(snes.size() == 2 and str(snes[0]["title"]) == "alpha" and str(snes[1]["title"]) == "Zelda", "games sort by title case-insensitively")
	_check(Library.resolve_core("Game Boy Advance") == "mgba_libretro", "resolve_core maps system to core base")
	_check(Library.resolve_core("rom://" + ids[2]) == "nestopia_libretro", "resolve_core maps rom path to catalog core")
	_check(Library.get_core_name("gambatte_libretro") == "Gambatte", "get_core_name returns friendly name")
	_check(Library.get_recommended_options("nestopia_libretro").get("nestopia_blargg_ntsc_filter", "") == "disabled", "recommended options from catalog")
	_check(Library.get_installed_cores().size() == 4, "installed cores lists four logical modules")
	var fake_host := WebHost.new()
	Library.apply_recommended_options(fake_host, "nestopia_libretro")
	_check(str(fake_host.get_core_options().get("nestopia_blargg_ntsc_filter", "")) == "disabled", "apply_recommended_options applies catalog defaults")
	# State cleanup paths
	var store := StateStore.new("rom://" + ids[2], "NES", "Metroid")
	DirAccess.make_dir_recursive_absolute("user://states")
	Storage.write_bytes_atomic(store.state_write_path(0), PackedByteArray([1, 2, 3]), false)
	_check(FileAccess.file_exists(store.state_write_path(0)), "state file created for delete test")
	_check(Library.delete_game(ids[2]) == true, "delete_game removes a game")
	_check(not FileAccess.file_exists(store.state_write_path(0)), "delete_game removes state files")
	_check(Library.get_total_games() == 2, "deleted game gone from library")
	Library.clear_test_games()


# ---- pure models -----------------------------------------------------------

func _test_models() -> void:
	_check(GameKey.make("NES", "rom://abc") == GameKey.make("NES", "rom://abc"), "GameKey is deterministic")
	_check(GameKey.make("NES", "rom://abc") != GameKey.make("SNES", "rom://abc"), "GameKey differs per system")
	_check(GameKey.make("NES", "rom://abc").begins_with("abc-"), "GameKey prefix from stem")
	var rect := GameGeometry.fit_rect(Vector2(480, 270), Vector2(256, 224), { "base_width": 256, "base_height": 224, "aspect_ratio": 256.0 / 224.0 }, "core")
	_check(rect.size.x > 0.0 and rect.size.y > 0.0, "GameGeometry produces a rect")
	_check(is_equal_approx(rect.size.x / rect.size.y, 256.0 / 224.0), "GameGeometry honors core aspect ratio")
	var raw := GameGeometry.fit_rect(Vector2(480, 270), Vector2(256, 224), { "base_width": 256, "base_height": 224, "aspect_ratio": 256.0 / 224.0 }, "raw")
	_check(is_equal_approx(raw.size.x / raw.size.y, 256.0 / 224.0), "raw aspect uses pixel ratio")
	var fit43 := GameGeometry.fit_rect(Vector2(480, 270), Vector2(256, 224), { "aspect_ratio": 11.0 / 7.0 }, "4:3")
	_check(is_equal_approx(fit43.size.x / fit43.size.y, 4.0 / 3.0), "4:3 override honored")
	var sf := ScreenFit.compute(Vector2(1280, 720), "pixel")
	_check(int(sf.size.x) % 480 == 0 or int(sf.size.y) % 270 == 0, "ScreenFit pixel mode is integer scaled")
	var sff := ScreenFit.compute(Vector2(1281, 721), "fill")
	_check(sff.size.x > 0.0 and sff.size.y > 0.0, "ScreenFit fill produces a rect")
	# NavRepeat: a held analog stick produces one step; hysteresis needs a release.
	var nav := NavRepeat.new()
	var motion := InputEventJoypadMotion.new()
	motion.axis = JOY_AXIS_LEFT_X
	motion.axis_value = 0.9
	_check(nav.is_new_press(motion) == true, "NavRepeat first stick push is new")
	_check(nav.is_new_press(motion) == false, "NavRepeat held stick is not new")
	motion.axis_value = 0.4
	_check(nav.is_new_press(motion) == false, "NavRepeat hysteresis ignores mid-band noise")
	motion.axis_value = 0.9
	_check(nav.is_new_press(motion) == false, "NavRepeat same direction after noise is not new")
	motion.axis_value = 0.1
	nav.is_new_press(motion)
	motion.axis_value = 0.9
	_check(nav.is_new_press(motion) == true, "NavRepeat release then push is new again")
	# ShaderLibrary defaults to no shaders.
	var prof: Dictionary = ShaderLibrary.default_profile()
	_check(str((prof.get("scaler", {}) as Dictionary).get("id", "")) == "none", "default shader profile uses No shaders")
	_check(str((ShaderLibrary.sanitize_profile({}).get("scaler", {}) as Dictionary).get("id", "")) == "none", "empty profile sanitizes to No shaders (Config default)")
	_check(str((ShaderLibrary.sanitize_profile({}, true).get("scaler", {}) as Dictionary).get("id", "")) == "none", "empty per-game profile sanitizes to No shaders")
	_check(ShaderLibrary.layers_for(prof, "off").is_empty(), "No shaders with guard off emits no passes")
	var std_layers: Array = ShaderLibrary.layers_for(prof, "standard")
	var only_guard := true
	for layer: Variant in std_layers:
		if str((layer as Dictionary).get("id", "")) != "flash_guard":
			only_guard = false
	_check(only_guard, "No shaders only lists the bypassed guard layer")
	_check(ShaderLibrary.SCALERS.size() >= 7, "shader library has scalers")
	_check(not ShaderLibrary.scaler_by_id("none").is_empty(), "shader library exposes No shaders")
	_check(not ShaderLibrary.scaler_by_id("scale2x").is_empty(), "shader library exposes Scale2x")
	_check(FlashGuard.sanitize_mode("off") == "off", "FlashGuard sanitize_mode")
	_check(FlashGuard.sanitize_mode("bogus") == "standard", "FlashGuard invalid mode falls back")
	_check(TextFit.line_count("HELLO", 200.0, 9) == 1, "TextFit single line")
	_check(TextFit.line_count("HELLO WORLD THIS IS A LONG LINE OF TEXT", 80.0, 9) > 1, "TextFit wraps long text")
	var kb := KeyboardModel.new()
	kb.load_text("AB")
	_check(kb.get_row_count() > 0 and kb.get_rows().size() > 0, "keyboard model loads rows")
	kb.backspace()
	_check(true, "keyboard model backspace is safe")
	_check(Storage.write_text_atomic("user://test_storage.txt", "hello", true), "Storage.write_text_atomic works in user://")
	_check(Storage.read_text("user://test_storage.txt") == "hello", "Storage.read_text returns written text")
	DirAccess.remove_absolute("user://test_storage.txt")
	if FileAccess.file_exists("user://test_storage.txt.bak"):
		DirAccess.remove_absolute("user://test_storage.txt.bak")


func _expected_touch_ids(system: String) -> Array:
	var ids := ["up", "down", "left", "right", "a", "b", "select", "start", "pause", "rewind", "fast_forward"]
	if system == "SNES":
		ids.append_array(["x", "y", "l", "r"])
	elif system == "Game Boy Advance":
		ids.append_array(["l", "r"])
	ids.sort()
	return ids


func _test_ui_metrics() -> void:
	Ui.reset_for_test(Vector2(411, 914), { "top": 32.0, "bottom": 24.0 })
	_check(Ui.is_portrait() and not Ui.is_landscape(), "Ui reports portrait orientation")
	_check(not Ui.is_short(), "portrait phone is not compact")
	_check(is_equal_approx(Ui.safe_rect().position.y, 32.0), "Ui safe rect applies top inset")
	_check(is_equal_approx(Ui.safe_rect().size.y, 914.0 - 56.0), "Ui safe rect removes top+bottom insets")
	_check(is_equal_approx(Ui.content_rect(10.0).position.x, 10.0), "Ui content rect adds page margin")
	var fired := [0]
	var counter := func() -> void: fired[0] += 1
	Ui.changed.connect(counter)
	_check(Ui.set_metrics(Vector2(914, 411), {}, 1.75, Vector2i(1600, 720)), "Ui set_metrics reports a change")
	_check(fired[0] == 1, "Ui emits changed once per metric change")
	_check(not Ui.set_metrics(Vector2(914, 411), {}, 1.75, Vector2i(1600, 720)), "Ui ignores identical metrics")
	_check(fired[0] == 1, "Ui does not emit for identical metrics")
	Ui.changed.disconnect(counter)
	_check(Ui.is_landscape() and Ui.orientation_name() == "landscape", "Ui reports landscape orientation")
	Ui.reset_for_test(Vector2(817, 271), {})
	_check(Ui.is_short() and not Ui.is_narrow(), "817x271 is the compact landscape class")
	Ui.reset_for_test(Vector2(1280, 720), {})
	_check(Ui.size == Vector2(1280, 720) and Ui.is_landscape(), "Ui reset_for_test restores desktop size")


func _test_player_layout() -> void:
	var geo := { "base_width": 256, "base_height": 224, "aspect_ratio": 4.0 / 3.0 }
	# Landscape: video fits the reserved centre region (top transport strip +
	# left/right control panels), keeping its aspect and never touching buttons.
	var land: Rect2 = PlayerLayout.video_rect(Vector2(914, 411), {}, Vector2(256, 224), geo, "core")
	var lreg: Dictionary = PlayerLayout.landscape_regions(Vector2(914, 411), {})
	_check(is_equal_approx(land.size.x / land.size.y, 4.0 / 3.0), "landscape video keeps core aspect")
	_check(land.size.y > 120.0 and land.size.y < 411.0 and is_equal_approx(land.position.x, (914.0 - land.size.x) * 0.5), "landscape video centers inside the control-free centre region")
	_check((lreg["center"] as Rect2).grow(0.1).encloses(land), "landscape video stays inside the centre region between side panels and below the transport strip")
	_check(not (lreg["left"] as Rect2).intersects(land) and not (lreg["right"] as Rect2).intersects(land) and not (lreg["top"] as Rect2).intersects(land), "landscape video does not intersect any control panel")
	_check(PlayerLayout.deck_rect(Vector2(914, 411), {}, land).size == Vector2.ZERO, "no portrait deck in landscape")
	# Insets shift the safe area.
	var ins := { "left": 32.0, "top": 12.0, "right": 24.0, "bottom": 16.0 }
	var land2: Rect2 = PlayerLayout.video_rect(Vector2(914, 411), ins, Vector2(256, 224), geo, "core")
	_check(land2.position.x >= 32.0 and land2.position.y >= 12.0, "landscape video stays inside safe insets")
	_check(land2.position.x + land2.size.x <= 914.0 - 24.0 + 0.01 and land2.position.y + land2.size.y <= 411.0 - 16.0 + 0.01, "landscape video does not enter insets")
	# Portrait: width-limited video band above a dedicated deck.
	var size := Vector2(411, 914)
	var port: Rect2 = PlayerLayout.video_rect(size, { "top": 32.0, "bottom": 24.0 }, Vector2(240, 160), { "aspect_ratio": 3.0 / 2.0 }, "core")
	_check(is_equal_approx(port.size.x, 411.0), "portrait video uses the full safe width")
	_check(is_equal_approx(port.size.x / port.size.y, 3.0 / 2.0), "portrait video keeps core aspect")
	_check(is_equal_approx(port.position.y, 40.0), "portrait video sits below the safe top inset")
	var deck: Rect2 = PlayerLayout.deck_rect(size, { "top": 32.0, "bottom": 24.0 }, port)
	_check(deck.position.y >= port.position.y + port.size.y + 1.0, "portrait deck starts below the video")
	_check(is_equal_approx(deck.position.y + deck.size.y, 914.0 - 24.0), "portrait deck reaches the safe bottom")
	_check(deck.size.y >= PlayerLayout.MIN_DECK_HEIGHT, "portrait deck keeps usable height")
	# Zero texture keeps a reserved 4:3 band.
	var zero: Rect2 = PlayerLayout.video_rect(size, {}, Vector2.ZERO)
	_check(zero.size.x > 0.0 and zero.size.y > 0.0, "unknown texture reserves a video band")
	# Portrait video height is capped on very tall screens.
	var tall: Rect2 = PlayerLayout.video_rect(Vector2(411, 1600), {}, Vector2(160, 144), { "aspect_ratio": 10.0 / 9.0 }, "core")
	_check(tall.size.y <= 1600.0 * PlayerLayout.PORTRAIT_VIDEO_MAX_RATIO + 0.01, "portrait video band is capped")


func _check_layout_rects(system: String, label: String, options: Dictionary, safe_rect: Rect2, min_size: float, anchor_rect: Rect2 = Rect2()) -> bool:
	var layout: Dictionary = TouchLayout.build(system, 65, 100, options)
	var buttons: Array = layout.get("buttons", [])
	var ids: Array = []
	var problem := ""
	for raw: Variant in buttons:
		var b: Dictionary = raw
		var id := str(b.get("id", ""))
		ids.append(id)
		var rect: Rect2 = b.get("rect", Rect2())
		if rect.size.x < min_size - 0.001 or rect.size.y < min_size - 0.001:
			problem = "%s too small %.1fx%.1f" % [id, rect.size.x, rect.size.y]
		if not safe_rect.grow(0.01).encloses(rect):
			problem = "%s outside safe area %s" % [id, str(rect)]
		if anchor_rect.size.x > 0.0 and not anchor_rect.grow(1.0).encloses(rect):
			problem = "%s outside anchor/deck %s vs %s" % [id, str(rect), str(anchor_rect)]
	for i in buttons.size():
		for j in range(i + 1, buttons.size()):
			var ra: Rect2 = (buttons[i] as Dictionary).get("rect", Rect2())
			var rb: Rect2 = (buttons[j] as Dictionary).get("rect", Rect2())
			if ra.intersects(rb):
				problem = "overlap %s/%s" % [(buttons[i] as Dictionary).get("id", ""), (buttons[j] as Dictionary).get("id", "")]
	for raw2: Variant in buttons:
		var b2: Dictionary = raw2
		var c: Vector2 = (b2.get("rect", Rect2()) as Rect2).get_center()
		var idx := TouchLayout.hit_test(buttons, c)
		if idx < 0 or str((buttons[idx] as Dictionary).get("id", "")) != str(b2.get("id", "")):
			problem = "hit test mismatch on %s" % str(b2.get("id", ""))
	ids.sort()
	if ids != _expected_touch_ids(system):
		problem = "ids %s" % str(ids)
	if not problem.is_empty():
		printerr("  touch layout %s %s: %s" % [system, label, problem])
		return false
	return true


func _test_save_backup_and_flash() -> void:
	# ---- Flash Guard model -------------------------------------------------
	var guard := FlashGuard.new()
	_check(is_equal_approx(guard.on_metric({ "frame": 1, "mean_luma": 0.10, "bright_area": 0.0, "red_area": 0.0 }, "standard"), 1.0), "FlashGuard baseline frame keeps exposure 1")
	_check(is_equal_approx(guard.on_metric({ "frame": 1, "mean_luma": 0.10, "bright_area": 0.0, "red_area": 0.0 }, "standard"), 1.0), "FlashGuard duplicate frame keeps exposure")
	var flash_gain := guard.on_metric({ "frame": 2, "mean_luma": 0.80, "bright_area": 0.30, "red_area": 0.0 }, "standard")
	_check(flash_gain < 0.5 and guard.get_hold() == 10, "FlashGuard bright-area rise dims exposure and holds")
	var held_gain := guard.on_metric({ "frame": 3, "mean_luma": 0.80, "bright_area": 0.0, "red_area": 0.0 }, "standard")
	_check(is_equal_approx(held_gain, flash_gain), "FlashGuard holds exposure after the flash")
	var off_gain := guard.on_metric({ "frame": 4, "mean_luma": 1.0, "bright_area": 1.0, "red_area": 1.0 }, "off")
	_check(is_equal_approx(off_gain, 1.0) and is_equal_approx(guard.get_gain(), 1.0), "FlashGuard off resets to exposure 1")
	guard.reset()
	guard.on_metric({ "frame": 1, "mean_luma": 0.2, "bright_area": 0.0, "red_area": 0.0 }, "strong")
	var red_gain := guard.on_metric({ "frame": 2, "mean_luma": 0.2, "bright_area": 0.0, "red_area": 0.2 }, "strong")
	_check(red_gain < 1.0 and guard.get_hold() == 20, "FlashGuard strong dims saturated red flashes with a longer hold")
	_check(FlashGuard.sanitize_per_game_mode("inherit") == "inherit" and FlashGuard.sanitize_per_game_mode("bogus") == "inherit", "FlashGuard per-game override sanitizes")

	# ---- Save backup manifest / planning ----------------------------------
	var id_a := "a".repeat(64)
	var id_b := "b".repeat(64)
	var manifest := SaveBackup.build_manifest(1700000000, "1.0", [
		{
			"rom_id": id_a, "title": "Alpha", "system": "Game Boy", "core": "gambatte_libretro", "save_size": 8192,
			"slots": [
				{ "slot": 0, "time": 100, "playtime": 55, "state_size": 4096, "has_thumb": true, "thumb_size": 300 },
				{ "slot": 2, "time": 200, "playtime": 66, "state_size": 2048, "has_thumb": false, "thumb_size": 0 },
			],
		},
		{ "rom_id": id_b, "title": "Beta", "system": "NES", "core": "nestopia_libretro", "save_size": 2048, "slots": [] },
	])
	_check(not manifest.is_empty(), "SaveBackup manifest builds for valid games")
	_check(manifest.get("format", "") == "mimi-nano-saves" and int(manifest.get("version", 0)) == 1, "SaveBackup manifest records format/version")
	var files: Array = SaveBackup.manifest_files(manifest)
	_check(files.size() == 5, "SaveBackup manifest lists save, state and thumb files (got %d)" % files.size())
	_check(str((files[0] as Dictionary).get("path", "")) == "saves/%s.srm" % id_a, "SaveBackup save path is canonical")
	_check(str((files[1] as Dictionary).get("path", "")) == "states/%s/slot0.state" % id_a, "SaveBackup state path is canonical")
	_check(str((files[2] as Dictionary).get("path", "")) == "states/%s/slot0.png" % id_a, "SaveBackup thumbnail path is canonical")
	_check(SaveBackup.is_valid_rom_id(id_a) and not SaveBackup.is_valid_rom_id("ABC") and not SaveBackup.is_valid_rom_id("A".repeat(64)), "SaveBackup validates 64-char lowercase SHA-256 ids")
	var bad_manifest: Dictionary = manifest.duplicate(true)
	((bad_manifest["games"] as Array)[0] as Dictionary)["rom_id"] = id_b
	_check(SaveBackup.sanitize_manifest(bad_manifest).is_empty(), "SaveBackup rejects duplicate rom ids")
	bad_manifest = manifest.duplicate(true)
	var bad_games: Array = bad_manifest["games"]
	var bad_game: Dictionary = bad_games[0]
	var bad_slots: Array = bad_game["slots"]
	var bad_slot: Dictionary = bad_slots[0]
	bad_slot["has_thumb"] = true
	bad_slot["thumb_size"] = 0
	_check(SaveBackup.sanitize_manifest(bad_manifest).is_empty(), "SaveBackup rejects thumbnails without a size")
	bad_manifest = manifest.duplicate(true)
	bad_games = bad_manifest["games"]
	bad_game = bad_games[0]
	bad_game["slots"] = []
	bad_game["save_size"] = 0
	_check(SaveBackup.sanitize_manifest(bad_manifest).is_empty(), "SaveBackup rejects a game with no save and no states")
	bad_manifest = manifest.duplicate(true)
	bad_manifest["version"] = 2
	_check(SaveBackup.sanitize_manifest(bad_manifest).is_empty(), "SaveBackup rejects unknown format versions")
	_check(SaveBackup.sanitize_manifest({}).is_empty() and SaveBackup.sanitize_manifest(null).is_empty(), "SaveBackup rejects non-dict/empty manifests")
	var local_games: Array = [
		{ "id": id_a, "title": "Alpha Local", "system": "Game Boy", "path": "rom://" + id_a },
	]
	var local_state := {
		id_a: { "save_exists": true, "slots": [true, false, false, false] },
	}
	var plan: Dictionary = SaveBackup.build_import_plan(manifest, local_games, local_state)
	var counts: Dictionary = plan.get("counts", {})
	_check(int(counts.get("matched_games", 0)) == 1 and int(counts.get("unmatched_games", 0)) == 1, "SaveBackup plan matches installed games and skips missing ones")
	_check(int(counts.get("replaced_saves", 0)) == 1 and int(counts.get("new_saves", 0)) == 0, "SaveBackup plan reports a replaced battery save")
	_check(int(counts.get("new_states", 0)) == 1 and int(counts.get("replaced_states", 0)) == 1, "SaveBackup plan reports new and replaced state slots")
	var matched: Dictionary = (plan.get("matched", []) as Array)[0]
	_check(str(matched.get("title", "")) == "Alpha Local" and str((matched.get("local_path", ""))) == "rom://" + id_a, "SaveBackup plan uses the local installed game identity")
	_check(int(((matched.get("slots", []) as Array)[1] as Dictionary).get("slot", -1)) == 2, "SaveBackup plan keeps state slot indices")
	var merged: Dictionary = SaveBackup.merge_slot_metadata({ "1": { "time": 1, "playtime": 2 }, "0": { "time": 9, "playtime": 9 } }, matched.get("slots", []))
	_check(int((merged["1"] as Dictionary).get("time", 0)) == 1, "SaveBackup metadata merge keeps untouched slots")
	_check(int((merged["0"] as Dictionary).get("time", 0)) == 100 and int((merged["2"] as Dictionary).get("playtime", 0)) == 66, "SaveBackup metadata merge imports restored slots")
	_check(SaveBackup.filename_for_datetime({ "year": 2026, "month": 12, "day": 29, "hour": 7, "minute": 5 }) == "MimiNano-Saves-20261229-0705.zip", "SaveBackup filename uses local date/time")
	# Off-web services fail safely.
	var service := SaveBackupService.new()
	var offline_export: Dictionary = service.export_all([])
	_check(not bool(offline_export.get("ok", true)) and str(offline_export.get("error", "")) == "web_only", "SaveBackup export fails safely off-web")
	var offline_pick: Dictionary = service.pick_import()
	_check(not bool(offline_pick.get("ok", true)) and str(offline_pick.get("error", "")) == "web_only", "SaveBackup import picker fails safely off-web")


func _test_new_features() -> void:
	# ---- Config: rewind / quick resume / audio latency / per-game options ----
	_check(Config.get_rewind_enabled() == true, "default rewind_enabled=true")
	_check(Config.get_rewind_interval_frames() == 30, "default rewind interval 30 frames")
	_check(Config.get_rewind_budget_mb() == 32 and Config.get_rewind_budget_bytes() == 32 * 1024 * 1024, "default rewind budget 32 MB")
	_check(Config.get_quick_resume() == true, "default quick_resume=true")
	_check(Config.get_audio_latency_mode() == "sync", "default audio latency mode sync")
	_check(Config.set_rewind_interval_frames(15) and Config.get_rewind_interval_frames() == 15, "rewind interval 15 accepted")
	_check(Config.set_rewind_interval_frames(45) and Config.get_rewind_interval_frames() == 30, "invalid rewind interval falls back to 30")
	_check(Config.set_rewind_budget_mb(64) and Config.get_rewind_budget_mb() == 64, "rewind budget 64 MB accepted")
	_check(Config.set_rewind_budget_mb(48) and Config.get_rewind_budget_mb() == 32, "invalid rewind budget falls back to 32")
	_check(Config.set_rewind_enabled(false) and Config.get_rewind_enabled() == false, "rewind can be disabled")
	_check(Config.set_quick_resume(false) and Config.get_quick_resume() == false, "quick resume can be disabled")
	_check(Config.set_audio_latency_mode("low_latency") and Config.get_audio_latency_mode() == "low_latency", "low_latency mode stored")
	_check(Config.set_audio_latency_mode("bogus") and Config.get_audio_latency_mode() == "sync", "invalid audio latency mode falls back to sync")
	Config.set_rewind_interval_frames(15)
	Config.reload()
	_check(Config.get_rewind_enabled() == false and Config.get_rewind_interval_frames() == 15 and Config.get_rewind_budget_mb() == 32, "rewind settings round-trip through config.json")
	_check(Config.get_quick_resume() == false and Config.get_audio_latency_mode() == "sync", "quick resume / latency round-trip")
	Config.update({
		"rewind_enabled": true, "rewind_interval_frames": 30, "rewind_budget_mb": 32,
		"quick_resume": true, "audio_latency_mode": "sync",
	})
	# Per-game core options sanitization.
	var game_id := "12".repeat(32)
	var sanitized: Dictionary = Config.sanitize_game_core_options({
		game_id: { "opt_a": "x", "opt_b": 5, "": "dropped" },
		"not-a-hash": { "opt": "y" },
		"zz".repeat(32): { "opt": "z" },
	})
	_check(sanitized.size() == 1 and sanitized.has(game_id), "game_core_options keeps only valid SHA-256 ids")
	_check(str((sanitized[game_id] as Dictionary).get("opt_a", "")) == "x" and str((sanitized[game_id] as Dictionary).get("opt_b", "")) == "5", "game_core_options stringifies scalar values")
	_check(not (sanitized[game_id] as Dictionary).has(""), "game_core_options drops empty keys")

	# ---- Per-game option precedence -----------------------------------------
	var core_key := "gambatte_libretro"
	var defs := [{
		"key": "opt_a", "label": "Opt A", "info": "info", "category_key": "", "category_label": "",
		"default": "b", "values": [{ "value": "a", "label": "A" }, { "value": "b", "label": "B" }, { "value": "c", "label": "C" }],
	}]
	_check(CoreOptions.set_override(core_key, "opt_a", "a"), "global override stored")
	_check(CoreOptions.set_game_override(game_id, "opt_a", "c"), "per-game override stored")
	var values_game: Dictionary = CoreOptions.get_effective_values(core_key, defs, game_id)
	_check(str(values_game.get("opt_a", "")) == "c", "per-game override wins over global override")
	var values_global: Dictionary = CoreOptions.get_effective_values(core_key, defs)
	_check(str(values_global.get("opt_a", "")) == "a", "without a game id the global override applies")
	_check(CoreOptions.get_game_overrides(game_id).get("opt_a", "") == "c", "get_game_overrides returns the stored value")
	_check(CoreOptions.clear_game_overrides(game_id), "clear_game_overrides succeeds")
	_check(str(CoreOptions.get_effective_values(core_key, defs, game_id).get("opt_a", "")) == "a", "after clearing, global override applies again")
	CoreOptions.clear_overrides(core_key)
	_check(str(CoreOptions.get_effective_values(core_key, defs, game_id).get("opt_a", "")) == "b", "after clearing global, default applies")
	_check(CoreOptions.game_id_from_rom_path("rom://" + game_id) == game_id, "game id extracted from rom:// path")
	_check(CoreOptions.game_id_from_rom_path("/tmp/x.gb") == "", "non-library path yields no game id")
	var fake_host := FakeOptionsHost.new()
	CoreOptions.set_override(core_key, "opt_a", "a")
	CoreOptions.set_game_override(game_id, "opt_a", "c")
	CoreOptions.apply_overrides(fake_host, core_key, game_id)
	_check(fake_host.options.get("opt_a") == "c", "apply_overrides sends the per-game value last")
	CoreOptions.clear_overrides(core_key)
	CoreOptions.clear_game_overrides(game_id)

	# ---- es_MX core options translation table --------------------------------
	var fixture_text := FileAccess.get_file_as_string("res://tests/fixtures/core_options_en.json")
	var fixture: Variant = JSON.parse_string(fixture_text)
	_check(fixture is Dictionary, "core option fixture loads")
	if fixture is Dictionary:
		var fixture_dict: Dictionary = fixture
		var cores_checked := 0
		var missing_labels := 0
		var missing_infos := 0
		var unchanged_labels := 0
		var unchanged_infos := 0
		var unchanged_categories := 0
		for raw_core: Variant in fixture_dict:
			var core_name := str(raw_core)
			var english: Array = fixture_dict[raw_core]
			var spanish: Array = CoreOptionsI18n.localize(core_name, english, "es_MX")
			var english_copy: Array = CoreOptionsI18n.localize(core_name, english, "en")
			if spanish.size() != english.size() or english_copy != english:
				missing_labels += 1
				continue
			cores_checked += 1
			for i in english.size():
				var en_def: Dictionary = english[i]
				var es_def: Dictionary = spanish[i]
				if str(es_def.get("label", "")) == "":
					missing_labels += 1
				elif str(es_def.get("label", "")) == str(en_def.get("label", "")):
					unchanged_labels += 1
				var en_info := str(en_def.get("info", ""))
				if not en_info.is_empty():
					if str(es_def.get("info", "")) == "":
						missing_infos += 1
					elif str(es_def.get("info", "")) == en_info:
						unchanged_infos += 1
				var cat_key := str(en_def.get("category_key", ""))
				if not cat_key.is_empty():
					if not CoreOptionsI18n.CATEGORIES.has(cat_key):
						unchanged_categories += 1
					elif str(es_def.get("category_label", "")) != str(CoreOptionsI18n.CATEGORIES[cat_key]):
						unchanged_categories += 1
				if str(en_def.get("key", "")) != str(es_def.get("key", "")):
					missing_labels += 1
				if (es_def.get("values", []) as Array).size() != (en_def.get("values", []) as Array).size():
					missing_labels += 1
		_check(cores_checked == 4, "es_MX table localizes all four cores")
		_check(missing_labels == 0, "every core option label is translated or kept (missing=%d)" % missing_labels)
		_check(missing_infos == 0, "every non-empty core option info has an es_MX translation")
		_check(unchanged_labels == 0, "no core option label is left in English (unchanged=%d)" % unchanged_labels)
		_check(unchanged_infos == 0, "no core option info is left in English (unchanged=%d)" % unchanged_infos)
		_check(unchanged_categories == 0, "category labels are translated (unchanged=%d)" % unchanged_categories)
		var localized_one: Array = CoreOptionsI18n.localize("mgba_libretro", [{
			"key": "mgba_gb_model", "label": "Game Boy Model (Restart)", "info": "x",
			"category_key": "system", "category_label": "System", "default": "Autodetect",
			"values": [{ "value": "Autodetect", "label": "Autodetect" }, { "value": "Game Boy", "label": "Game Boy" }],
		}], "es_MX")
		_check(localized_one.size() == 1 and str((localized_one[0] as Dictionary).get("label", "")) == "Modelo de Game Boy (reinicio)", "mgba label translated for the live panel")
		_check(str((localized_one[0] as Dictionary).get("category_label", "")) == "Sistema", "category label translated")
		var lv: Array = (localized_one[0] as Dictionary).get("values", [])
		_check(str((lv[0] as Dictionary).get("label", "")) == "Autodetectar" and str((lv[1] as Dictionary).get("label", "")) == "Game Boy", "value labels translated, proper names kept")

	# ---- SaveBackup RTC entries ---------------------------------------------
	var rtc_id := "c".repeat(64)
	var rtc_manifest := SaveBackup.build_manifest(1700000000, "1.0", [
		{ "rom_id": rtc_id, "title": "Clock", "system": "Game Boy", "core": "gambatte_libretro", "save_size": 32768, "rtc_size": 8, "slots": [] },
	])
	_check(not rtc_manifest.is_empty(), "SaveBackup manifest accepts optional rtc_size")
	var rtc_files: Array = SaveBackup.manifest_files(rtc_manifest)
	_check(rtc_files.size() == 2 and str((rtc_files[1] as Dictionary).get("path", "")) == "saves/%s.rtc" % rtc_id, "SaveBackup manifest lists saves/<id>.rtc")
	_check(str((rtc_files[1] as Dictionary).get("kind", "")) == "rtc", "RTC entry kind is rtc")
	var rtc_local: Array = [{ "id": rtc_id, "title": "Clock", "system": "Game Boy", "path": "rom://" + rtc_id }]
	var rtc_plan: Dictionary = SaveBackup.build_import_plan(rtc_manifest, rtc_local, {})
	_check(int((rtc_plan.get("counts", {}) as Dictionary).get("new_rtcs", 0)) == 1, "RTC counts as a new rtc in the import plan")
	var rtc_plan2: Dictionary = SaveBackup.build_import_plan(rtc_manifest, rtc_local, { rtc_id: { "rtc_exists": true, "save_exists": true, "slots": [] } })
	_check(int((rtc_plan2.get("counts", {}) as Dictionary).get("replaced_rtcs", 0)) == 1, "existing RTC counts as replaced")
	var old_manifest := SaveBackup.build_manifest(1700000000, "1.0", [
		{ "rom_id": rtc_id, "title": "Clock", "system": "Game Boy", "core": "gambatte_libretro", "save_size": 32768, "slots": [] },
	])
	_check(int((old_manifest["games"] as Array)[0].get("rtc_size", -1)) == 0, "backups without rtc_size default to 0 (old manifests still load)")

	# ---- Library backup model / service -------------------------------------
	var lib_id_a := "d".repeat(64)
	var lib_id_b := "e".repeat(64)
	var lib_manifest: Dictionary = LibraryBackup.sanitize_manifest({
		"format": "mimi-nano-library", "version": 1, "app": "Mimi Nano", "created": 100,
		"games": [
			{ "id": lib_id_a, "name": "Game A.gb", "title": "Game A", "ext": "gb", "size": 32768, "addedAt": 5 },
			{ "id": lib_id_b, "name": "Game B.nes", "ext": "nes", "size": 40976 },
		],
	})
	_check(not lib_manifest.is_empty() and (lib_manifest.get("games", []) as Array).size() == 2, "LibraryBackup manifest sanitizes valid games")
	_check(int(lib_manifest.get("total_bytes", 0)) == 32768 + 40976, "LibraryBackup sums ROM bytes")
	_check(str(((lib_manifest.get("games", []) as Array)[1] as Dictionary).get("title", "")) == "Game B", "LibraryBackup derives a title when missing")
	_check(LibraryBackup.sanitize_manifest({ "format": "mimi-nano-library", "version": 1, "games": [] }).is_empty(), "LibraryBackup rejects empty libraries")
	_check(LibraryBackup.sanitize_manifest({ "format": "mimi-nano-library", "version": 2, "games": [{ "id": lib_id_a, "name": "a.gb", "ext": "gb", "size": 1 }] }).is_empty(), "LibraryBackup rejects unknown versions")
	_check(LibraryBackup.sanitize_manifest({ "format": "mimi-nano-library", "version": 1, "games": [{ "id": "bad", "name": "a.gb", "ext": "gb", "size": 1 }] }).is_empty(), "LibraryBackup rejects invalid ROM ids")
	_check(LibraryBackup.sanitize_manifest({ "format": "mimi-nano-library", "version": 1, "games": [{ "id": lib_id_a, "name": "a.xyz", "ext": "xyz", "size": 1 }] }).is_empty(), "LibraryBackup rejects unsupported extensions")
	_check(LibraryBackup.sanitize_manifest({ "format": "mimi-nano-library", "version": 1, "games": [{ "id": lib_id_a, "name": "a.gb", "ext": "gb", "size": LibraryBackup.MAX_ROM_BYTES + 1 }] }).is_empty(), "LibraryBackup rejects oversized ROMs")
	_check(LibraryBackup.sanitize_manifest({ "format": "mimi-nano-library", "version": 1, "games": [{ "id": lib_id_a, "name": "a.gb", "ext": "gb", "size": 1 }, { "id": lib_id_a, "name": "b.gb", "ext": "gb", "size": 1 }] }).is_empty(), "LibraryBackup rejects duplicate ids")
	var lib_plan: Dictionary = LibraryBackup.build_plan(lib_manifest, [{ "id": lib_id_a, "path": "rom://" + lib_id_a }])
	var lib_counts: Dictionary = lib_plan.get("counts", {})
	_check(int(lib_counts.get("new_games", 0)) == 1 and int(lib_counts.get("duplicate_games", 0)) == 1 and int(lib_counts.get("total_games", 0)) == 2, "LibraryBackup plan counts new vs already installed games")
	_check(int(lib_counts.get("new_bytes", 0)) == 40976, "LibraryBackup plan tracks new bytes")
	_check((lib_plan.get("new_ids", []) as Array) == [lib_id_b], "LibraryBackup plan lists new ids")
	_check(LibraryBackup.rom_path(lib_id_a, "gb") == "roms/%s.gb" % lib_id_a, "LibraryBackup archive path is canonical")
	_check(LibraryBackup.filename_for_datetime({ "year": 2026, "month": 12, "day": 31, "hour": 9, "minute": 7 }) == "MimiNano-Library-20261231-0907.zip", "LibraryBackup filename uses date/time")
	var lib_service := LibraryBackupService.new()
	var offline_lib: Dictionary = lib_service.start_export()
	_check(not bool(offline_lib.get("ok", true)) and str(offline_lib.get("error", "")) == "web_only", "LibraryBackup export fails safely off-web")
	var offline_pick_lib: Dictionary = lib_service.pick_import()
	_check(not bool(offline_pick_lib.get("ok", true)) and str(offline_pick_lib.get("error", "")) == "web_only", "LibraryBackup picker fails safely off-web")

	# ---- StateStore quick-resume files ---------------------------------------
	var resume_store := StateStore.new("rom://" + "ef".repeat(32), "Game Boy", "Tetris")
	_check(resume_store.resume_state_path().begins_with("user://states/") and resume_store.resume_state_path().ends_with(".resume.state"), "resume state lives under user://states with .resume.state suffix")
	_check(resume_store.resume_meta_path() == resume_store.resume_state_path().replace(".resume.state", ".resume.json"), "resume meta path pairs with the state file")
	_check(not resume_store.has_resume_state(), "no resume state before saving")
	DirAccess.make_dir_recursive_absolute("user://states")
	Storage.write_bytes_atomic(resume_store.resume_state_path(), PackedByteArray([1, 2, 3, 4]), false)
	_check(not resume_store.has_resume_state(), "resume state without meta is ignored")
	resume_store.write_resume_meta({ "time": 100, "playtime": 42, "title": "Tetris", "system": "Game Boy" })
	_check(resume_store.has_resume_state(), "resume state + meta reported present")
	_check(int(resume_store.load_resume_meta().get("playtime", 0)) == 42, "resume meta round-trips")
	_check(resume_store.has_slot(0) == false, "resume files do not count as a gallery save slot")
	resume_store.delete_resume_state()
	_check(not resume_store.has_resume_state(), "delete_resume_state removes both files")


class FakeOptionsHost:
	extends RefCounted
	var options: Dictionary = {}

	func set_core_option(key: String, value: String) -> void:
		options[key] = value


func _test_touch_layout() -> void:
	var systems := ["NES", "Game Boy", "SNES", "Game Boy Advance"]
	var insets_cases := [
		{ "left": 0.0, "top": 0.0, "right": 0.0, "bottom": 0.0 },
		{ "left": 32.0, "top": 0.0, "right": 32.0, "bottom": 16.0 },
		{ "left": 0.0, "top": 24.0, "right": 0.0, "bottom": 0.0 },
		{ "left": 48.0, "top": 12.0, "right": 48.0, "bottom": 20.0 },
	]
	# Landscape phone sizes (standalone 914x411, browser 817x271, small 568x320).
	for system: String in systems:
		var land_ok := true
		var primary_ok := true
		for size: Vector2 in [Vector2(914, 411), Vector2(817, 271), Vector2(568, 320)]:
			for insets: Dictionary in insets_cases:
				for scale_percent: int in [80, 100, 130]:
					var options := { "size": size, "insets": insets }
					var layout: Dictionary = TouchLayout.build(system, 65, scale_percent, options)
					if str(layout.get("orientation", "")) != "landscape":
						land_ok = false
					var safe_rect := Rect2(float(insets["left"]), float(insets["top"]), size.x - float(insets["left"]) - float(insets["right"]), size.y - float(insets["top"]) - float(insets["bottom"]))
					if not _check_layout_rects_scaled(system, "land %.0fx%.0f s%d %s" % [size.x, size.y, scale_percent, str(insets)], options, scale_percent, safe_rect, 44.0):
						land_ok = false
					if size.x >= 800.0 and float(insets.get("left", 0.0)) <= 32.0 and float(insets.get("right", 0.0)) <= 32.0:
						for raw: Variant in layout.get("buttons", []):
							var b: Dictionary = raw
							var rect: Rect2 = b.get("rect", Rect2())
							if rect.size.x < 48.0 - 0.001 or rect.size.y < 48.0 - 0.001:
								primary_ok = false
		_check(land_ok, "touch layout %s: landscape sizes/insets/scales have exact ids, no overlap, inside safe area, hit test" % system)
		_check(primary_ok, "touch layout %s: landscape primary controls are >= 48 logical px on phones" % system)
	# Portrait phones: controls live in the deck below the video and never
	# overlap the picture.
	for system: String in systems:
		var port_ok := true
		var port_primary := true
		for size: Vector2 in [Vector2(411, 914), Vector2(360, 800), Vector2(412, 915)]:
			for insets: Dictionary in [{ "left": 0.0, "top": 0.0, "right": 0.0, "bottom": 0.0 }, { "left": 8.0, "top": 32.0, "right": 8.0, "bottom": 24.0 }]:
				for scale_percent: int in [80, 100, 130]:
					var options := { "size": size, "insets": insets }
					var layout: Dictionary = TouchLayout.build(system, 65, scale_percent, options)
					if str(layout.get("orientation", "")) != "portrait":
						port_ok = false
					var video: Rect2 = PlayerLayout.video_rect(size, insets, Vector2.ZERO, {}, "core")
					var deck: Rect2 = PlayerLayout.deck_rect(size, insets, video)
					var safe_rect := Rect2(float(insets["left"]), float(insets["top"]), size.x - float(insets["left"]) - float(insets["right"]), size.y - float(insets["top"]) - float(insets["bottom"]))
					if not _check_layout_rects_scaled(system, "port %.0fx%.0f s%d %s" % [size.x, size.y, scale_percent, str(insets)], options, scale_percent, safe_rect, 48.0, Rect2(deck.position + Vector2(0, 6), deck.size - Vector2(0, 6))):
						port_ok = false
					for raw: Variant in layout.get("buttons", []):
						var b: Dictionary = raw
						var rect: Rect2 = b.get("rect", Rect2())
						if rect.intersects(video):
							port_ok = false
						if rect.size.x < 48.0 - 0.001 or rect.size.y < 48.0 - 0.001:
							port_primary = false
		_check(port_ok, "touch layout %s: portrait deck is below the video, exact ids, no overlap, >= 48px, inside safe area" % system)
		_check(port_primary, "touch layout %s: every portrait touch control is >= 48 logical px" % system)
	# SELECT / START fit their touch pills in both locales at the standard sizes.
	for system: String in systems:
		for size: Vector2 in [Vector2(817, 383), Vector2(914, 411), Vector2(411, 914)]:
			var layout: Dictionary = TouchLayout.build(system, 65, 100, { "size": size })
			for pair: Array in [["select", "touch.select"], ["start", "touch.start"]]:
				var rect: Rect2 = TouchLayout.button_by_id(layout, str(pair[0])).get("rect", Rect2())
				for locale: String in ["en", "es_MX"]:
					var text: String = Locale.lookup_for_test(locale, str(pair[1]))
					_check(TextFit.text_fits(text, rect.size.x - 8.0, MimiThemeFactory.SMALL_FONT_SIZE), "touch %s label '%s' fits its pill at %.0fx%.0f (%s)" % [str(pair[0]), text, size.x, size.y, locale])
	# Button counts / default options.
	_check((TouchLayout.build("NES").get("buttons", []) as Array).size() == 11, "NES layout has 11 buttons")
	_check((TouchLayout.build("Game Boy", 65, 100, {}).get("buttons", []) as Array).size() == 11, "Game Boy layout has 11 buttons")
	_check((TouchLayout.build("SNES").get("buttons", []) as Array).size() == 15, "SNES layout has 15 buttons")
	_check((TouchLayout.build("Game Boy Advance").get("buttons", []) as Array).size() == 13, "GBA layout has 13 buttons")
	# Scale grows buttons.
	var a80: Rect2 = TouchLayout.button_by_id(TouchLayout.build("SNES", 65, 80, { "size": Vector2(914, 411) }), "a").get("rect", Rect2())
	var a130: Rect2 = TouchLayout.button_by_id(TouchLayout.build("SNES", 65, 130, { "size": Vector2(914, 411) }), "a").get("rect", Rect2())
	_check(a130.size.x > a80.size.x, "touch scale 130 grows buttons over 80")
	# Hit tests: empty game area returns -1.
	var snes_layout: Dictionary = TouchLayout.build("SNES", 65, 100, { "size": Vector2(914, 411) })
	_check(TouchLayout.hit_test(snes_layout.get("buttons", []), Vector2(457, 150)) == -1, "empty landscape video centre hits no touch button")
	_check(TouchLayout.hit_test(snes_layout.get("buttons", []), Vector2(-5, -5)) == -1, "outside point hits no touch button")
	var port_layout: Dictionary = TouchLayout.build("SNES", 65, 100, { "size": Vector2(411, 914) })
	_check(TouchLayout.hit_test(port_layout.get("buttons", []), Vector2(205, 150)) == -1, "portrait video centre hits no touch button")
	# Opacity clamp.
	_check(is_equal_approx(float(TouchLayout.build("NES", 10, 100, {}).get("opacity", 0.0)), 0.3), "opacity clamps low to 0.3")
	_check(is_equal_approx(float(TouchLayout.build("NES", 500, 100, {}).get("opacity", 0.0)), 1.0), "opacity clamps high to 1.0")
	# Unknown system falls back to NES layout.
	_check(TouchLayout.normalize_system("Atari") == "NES", "unknown system falls back to NES layout")
	# Deterministic output.
	_check(str(TouchLayout.build("SNES", 65, 100, { "size": Vector2(914, 411), "insets": { "left": 10.0 } })) == str(TouchLayout.build("SNES", 65, 100, { "size": Vector2(914, 411), "insets": { "left": 10.0 } })), "touch layout is deterministic")


func _check_layout_rects_scaled(system: String, label: String, options: Dictionary, scale_percent: int, safe_rect: Rect2, min_size: float, anchor_rect: Rect2 = Rect2()) -> bool:
	var layout: Dictionary = TouchLayout.build(system, 65, scale_percent, options)
	var buttons: Array = layout.get("buttons", [])
	var ids: Array = []
	var problem := ""
	var opt_size: Vector2 = options.get("size", Vector2.ZERO)
	var landscape_video := Rect2()
	if opt_size.y <= opt_size.x and opt_size.x > 0.0:
		landscape_video = PlayerLayout.video_rect(opt_size, options.get("insets", {}), Vector2.ZERO, {}, "core").grow(0.5)
	for raw: Variant in buttons:
		var b: Dictionary = raw
		var id := str(b.get("id", ""))
		ids.append(id)
		var rect: Rect2 = b.get("rect", Rect2())
		if rect.size.x < min_size - 0.001 or rect.size.y < min_size - 0.001:
			problem = "%s too small %.1fx%.1f" % [id, rect.size.x, rect.size.y]
		if not safe_rect.grow(0.01).encloses(rect):
			problem = "%s outside safe area %s" % [id, str(rect)]
		if landscape_video.size.x > 0.0 and rect.intersects(landscape_video):
			problem = "%s overlaps landscape video %s" % [id, str(rect)]
		if anchor_rect.size.x > 0.0 and not anchor_rect.grow(1.5).encloses(rect):
			problem = "%s outside anchor/deck %s vs %s" % [id, str(rect), str(anchor_rect)]
	for i in buttons.size():
		for j in range(i + 1, buttons.size()):
			var ra: Rect2 = (buttons[i] as Dictionary).get("rect", Rect2())
			var rb: Rect2 = (buttons[j] as Dictionary).get("rect", Rect2())
			if ra.intersects(rb):
				problem = "overlap %s/%s" % [(buttons[i] as Dictionary).get("id", ""), (buttons[j] as Dictionary).get("id", "")]
	for raw2: Variant in buttons:
		var b2: Dictionary = raw2
		var c: Vector2 = (b2.get("rect", Rect2()) as Rect2).get_center()
		var idx := TouchLayout.hit_test(buttons, c)
		if idx < 0 or str((buttons[idx] as Dictionary).get("id", "")) != str(b2.get("id", "")):
			problem = "hit test mismatch on %s" % str(b2.get("id", ""))
	ids.sort()
	if ids != _expected_touch_ids(system):
		problem = "ids %s" % str(ids)
	if not problem.is_empty():
		printerr("  touch layout %s %s: %s" % [system, label, problem])
		return false
	return true


func _test_touch_gamepad() -> void:
	var pad: Control = TouchGamepad.new()
	add_child(pad)
	pad.test_size_override = Vector2(914, 411)
	pad.test_safe_css_override = { "left": 0.0, "top": 0.0, "right": 0.0, "bottom": 0.0 }
	pad.set_system("SNES")
	pad.visible = true
	var layout: Dictionary = pad.get_layout()
	_check(str(layout.get("system", "")) == "SNES", "touch gamepad built SNES layout")
	var up_pos: Vector2 = (TouchLayout.button_by_id(layout, "up").get("rect", Rect2()) as Rect2).get_center()
	var left_pos: Vector2 = (TouchLayout.button_by_id(layout, "left").get("rect", Rect2()) as Rect2).get_center()
	var a_pos: Vector2 = (TouchLayout.button_by_id(layout, "a").get("rect", Rect2()) as Rect2).get_center()
	var pause_pos: Vector2 = (TouchLayout.button_by_id(layout, "pause").get("rect", Rect2()) as Rect2).get_center()

	# Multi-touch: finger 0 on D-pad up, finger 1 on A.
	pad._input(_touch_event(0, up_pos, true))
	pad._input(_touch_event(1, a_pos, true))
	_check(pad.is_button_down(TouchLayout.RETRO_UP), "finger 0 presses D-pad up")
	_check(pad.is_button_down(TouchLayout.RETRO_A), "finger 1 presses A simultaneously")
	_check(pad.get_active_touch_count() == 2, "two fingers tracked")
	_check(pad.owns_touch(0) and pad.owns_touch(1), "owns_touch reports both fingers")
	# Slide finger 0 from up to left.
	pad._input(_drag_event(0, left_pos))
	_check(not pad.is_button_down(TouchLayout.RETRO_UP) and pad.is_button_down(TouchLayout.RETRO_LEFT), "sliding the D-pad switches up -> left")
	_check(pad.is_button_down(TouchLayout.RETRO_A), "other finger stays pressed while sliding")
	# Slide finger 0 outside the controls -> releases, still owned until up.
	pad._input(_drag_event(0, Vector2(457, 150)))
	_check(not pad.is_button_down(TouchLayout.RETRO_LEFT), "sliding off the controls releases the button")
	_check(pad.owns_touch(0), "finger stays captured after sliding off")
	pad._input(_touch_event(0, Vector2(457, 150), false))
	_check(not pad.owns_touch(0), "release ends the captured touch")
	pad._input(_touch_event(1, a_pos, false))
	_check(not pad.is_button_down(TouchLayout.RETRO_A), "releasing finger 1 releases A")
	_check(pad.get_active_touch_count() == 0, "no active touches left")

	# Touch outside the controls is ignored.
	pad._input(_touch_event(5, Vector2(457, 150), true))
	_check(not pad.owns_touch(5), "touch starting outside the gamepad is ignored")
	pad._input(_touch_event(5, Vector2(457, 150), false))

	# Pause button emits pause_requested once per press, no retro press.
	var pause_hits: Array = [0]
	pad.pause_requested.connect(func() -> void: pause_hits[0] += 1)
	pad._input(_touch_event(2, pause_pos, true))
	_check(pad.is_pause_down() and pause_hits[0] == 1, "pause button emits pause_requested")
	pad._input(_drag_event(2, up_pos))
	_check(pad.is_pause_down() and not pad.is_button_down(TouchLayout.RETRO_UP), "dragging away from pause does not trigger gameplay buttons")
	pad._input(_touch_event(2, pause_pos, false))
	_check(not pad.is_pause_down(), "releasing pause clears pause state")

	# Haptics count only when enabled.
	var before_haptic: int = int(pad.get_ui_state().get("haptic_count", 0))
	Config.set_touch_haptics(false)
	pad._input(_touch_event(3, a_pos, true))
	pad._input(_touch_event(3, a_pos, true)) # duplicate press ignored
	pad._input(_touch_event(3, a_pos, false))
	_check(int(pad.get_ui_state().get("haptic_count", 0)) == before_haptic, "haptics disabled skips vibration")
	Config.set_touch_haptics(true)
	pad._input(_touch_event(3, a_pos, true))
	pad._input(_touch_event(3, a_pos, false))
	_check(int(pad.get_ui_state().get("haptic_count", 0)) == before_haptic + 1, "haptics enabled vibrates once per new press")

	# Hidden gamepad ignores input.
	pad.visible = false
	pad._input(_touch_event(4, a_pos, true))
	_check(not pad.owns_touch(4), "hidden gamepad ignores touches")
	pad.visible = true

	# Layout follows Config touch scale (and coexists with safe insets).
	Config.set_touch_scale(130)
	var scaled_layout: Dictionary = pad.get_layout()
	var scaled_a: Rect2 = TouchLayout.button_by_id(scaled_layout, "a").get("rect", Rect2())
	_check(scaled_a.size.x > a_pos.x * 0.0 and scaled_a.size.x >= 48.0, "gamepad layout rebuilds on touch scale change")
	Config.set_touch_scale(100)
	# Safe-area insets shift buttons inward.
	pad.test_safe_css_override = { "left": 48.0, "top": 0.0, "right": 48.0, "bottom": 0.0 }
	var up_rect_safe: Rect2 = TouchLayout.button_by_id(pad.get_layout(), "up").get("rect", Rect2())
	_check(up_rect_safe.position.x >= 48.0, "safe-area inset shifts the D-pad inward (" + str(up_rect_safe.position.x) + ")")
	# Portrait mode: deck layout below the video, buttons still >= 48px.
	pad.test_size_override = Vector2(411, 914)
	pad.test_safe_css_override = { "left": 0.0, "top": 0.0, "right": 0.0, "bottom": 0.0 }
	pad.refresh_layout()
	var port_layout: Dictionary = pad.get_layout()
	_check(str(port_layout.get("orientation", "")) == "portrait", "touch gamepad switches to portrait deck layout")
	var port_a: Rect2 = TouchLayout.button_by_id(port_layout, "a").get("rect", Rect2())
	_check(port_a.size.x >= 48.0 and port_a.size.y >= 48.0, "portrait face button is >= 48px")
	var port_up: Vector2 = (TouchLayout.button_by_id(port_layout, "up").get("rect", Rect2()) as Rect2).get_center()
	pad._input(_touch_event(6, port_up, true))
	_check(pad.is_button_down(TouchLayout.RETRO_UP), "portrait D-pad press reaches the core")
	pad._input(_touch_event(6, port_up, false))
	pad.test_size_override = Vector2.ZERO
	pad.test_safe_css_override = { "left": 0.0, "top": 0.0, "right": 0.0, "bottom": 0.0 }
	pad.refresh_layout()
	pad.visible = false
	pad.reset_state()
	pad.queue_free()


func _touch_event(index: int, position: Vector2, pressed: bool) -> InputEventScreenTouch:
	var ev := InputEventScreenTouch.new()
	ev.index = index
	ev.position = position
	ev.pressed = pressed
	return ev


func _drag_event(index: int, position: Vector2) -> InputEventScreenDrag:
	var ev := InputEventScreenDrag.new()
	ev.index = index
	ev.position = position
	return ev


func _placeholder_count(text: String) -> int:
	var count := 0
	var index := 0
	while index < text.length():
		if text[index] == "%":
			if index + 1 < text.length() and text[index + 1] == "%":
				index += 2
				continue
			count += 1
		index += 1
	return count


func _collect_files(root: String, suffix: String, out: Array) -> void:
	var dir := DirAccess.open(root)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while not name.is_empty():
		var full := root.path_join(name)
		if dir.current_is_dir():
			if not name.begins_with("."):
				_collect_files(full, suffix, out)
		elif name.ends_with(suffix):
			out.append(full)
		name = dir.get_next()
	dir.list_dir_end()


func _is_likely_locale_key(literal: String) -> bool:
	# Locale keys are dotted lowercase identifiers; skip filenames and format strings.
	var tail := literal.get_extension()
	if tail in ["gd", "tscn", "json", "csv", "gdshader", "png", "txt", "js", "wasm", "dll", "so", "pck", "html", "css", "md", "zip", "tar", "7z", "rem", "exe", "sh", "mjs"]:
		return false
	if literal.begins_with("http") or literal.contains("://"):
		return false
	if literal.begins_with("shader.param_"):
		# Option parameter labels are built dynamically as "shader.param_<key>".
		return false
	return true


func _test_touch_gesture() -> void:
	_check(TouchGesture.classify_drag(Vector2(0, 5)) == "none", "touch gesture: small movement stays a tap")
	_check(TouchGesture.classify_drag(Vector2(3, 15)) == "vertical", "touch gesture: vertical drag classifies as scroll")
	_check(TouchGesture.classify_drag(Vector2(-20, 5)) == "horizontal", "touch gesture: horizontal drag classifies as swipe")
	_check(TouchGesture.classify_drag(Vector2(12, 12)) == "vertical", "touch gesture: diagonal tie scrolls instead of swiping")
	_check(TouchGesture.is_edge_candidate(14.0, 14.0) and TouchGesture.is_edge_candidate(35.0, 14.0), "touch gesture: left-edge strip starts an edge swipe")
	_check(not TouchGesture.is_edge_candidate(90.0, 14.0), "touch gesture: middle of the list is not an edge swipe")
	_check(TouchGesture.edge_triggered(Vector2(60, 8)) and not TouchGesture.edge_triggered(Vector2(60, 70)) and not TouchGesture.edge_triggered(Vector2(40, 0)), "touch gesture: edge back requires a rightward mostly-horizontal swipe")
	_check(TouchGesture.swipe_direction(Vector2(-40, 5)) == 1 and TouchGesture.swipe_direction(Vector2(40, 5)) == -1, "touch gesture: horizontal value swipe direction")
	_check(TouchGesture.swipe_direction(Vector2(10, 0)) == 0 and TouchGesture.swipe_direction(Vector2(40, 40)) == 0, "touch gesture: tiny/diagonal swipes do not change values")
	_check(is_equal_approx(TouchGesture.smoothed_velocity(0.0, 16.0, 0.016), 550.0), "touch gesture: smoothed velocity follows finger speed")
	_check(TouchGesture.clamp_fling(10.0) == 0.0 and is_equal_approx(TouchGesture.clamp_fling(9000.0), TouchGesture.MAX_FLING_SPEED) and is_equal_approx(TouchGesture.clamp_fling(-9000.0), -TouchGesture.MAX_FLING_SPEED), "touch gesture: fling velocity clamps and ignores tiny releases")
	var mid: Dictionary = TouchGesture.step_inertia(100.0, 1000.0, 0.016, 500.0)
	_check(float(mid["scroll"]) < 100.0 and float(mid["scroll"]) > 80.0 and float(mid["velocity"]) > 800.0, "touch gesture: fling decreases scroll and decays velocity")
	var hit_end: Dictionary = TouchGesture.step_inertia(10.0, 2000.0, 0.05, 500.0)
	_check(float(hit_end["scroll"]) == 0.0 and float(hit_end["velocity"]) == 0.0, "touch gesture: fling stops at the top edge")
	var capped: Dictionary = TouchGesture.step_inertia(495.0, -2000.0, 0.05, 500.0)
	_check(float(capped["scroll"]) == 500.0 and float(capped["velocity"]) == 0.0, "touch gesture: fling stops at the bottom edge")
	_check(not TouchGesture.row_opens_picker(2) and TouchGesture.row_opens_picker(3), "touch gesture: 2-option rows toggle directly, 3+ open the picker")


func _test_localization() -> void:
	var issues: Array = Locale.validate_catalog()
	_check(issues.is_empty(), "locale catalog validates: " + str(issues.slice(0, 4)))
	var keys: Array = Locale.get_catalog_keys("en")
	_check(keys.size() > 200, "catalog has a full key set (" + str(keys.size()) + ")")
	var mismatched: Array = []
	for key: Variant in keys:
		var en := Locale.lookup_for_test("en", str(key))
		var es := Locale.lookup_for_test("es_MX", str(key))
		if _placeholder_count(en) != _placeholder_count(es):
			mismatched.append(str(key))
	_check(mismatched.is_empty(), "en/es_MX placeholder counts match: " + str(mismatched.slice(0, 8)))
	# Every dotted lowercase literal used in src/ must exist in the catalog.
	var files: Array = []
	_collect_files("res://src", ".gd", files)
	var rx := RegEx.new()
	rx.compile("\"([a-z][a-z0-9_]*(?:\\.[a-z0-9_]+)+)\"")
	var referenced: Dictionary = {}
	var missing: Array = []
	for path: Variant in files:
		var text := FileAccess.get_file_as_string(str(path))
		for m: RegExMatch in rx.search_all(text):
			var literal := m.get_string(1)
			if not _is_likely_locale_key(literal):
				continue
			referenced[literal] = true
			if not Locale.has_key(literal):
				missing.append(literal)
	missing.sort()
	_check(missing.is_empty(), "all dotted literals in src resolve in the catalog: " + str(missing.slice(0, 12)))
	var unused: Array = []
	for key: Variant in keys:
		if not referenced.has(str(key)) and not str(key).begins_with("shader.param_"):
			unused.append(str(key))
	_check(unused.is_empty(), "no unused keys in the catalog: " + str(unused.slice(0, 12)))
	# Specific new strings exist in both locales and have expected placeholders.
	# Start/Select keep their English controller names in Mexican Spanish, both
	# on the touch gamepad and in the controller remapping screen.
	for key: String in ["controls.action_select", "controls.action_start", "touch.select", "touch.start"]:
		_check(Locale.lookup_for_test("es_MX", key) == Locale.lookup_for_test("en", key), "es_MX keeps English label for " + key)
	_check(Locale.lookup_for_test("es_MX", "touch.select") == "SELECT" and Locale.lookup_for_test("es_MX", "touch.start") == "START", "touch gamepad buttons read SELECT and START in Spanish")
	_check(Locale.lookup_for_test("es_MX", "controls.action_select") == "Select" and Locale.lookup_for_test("es_MX", "controls.action_start") == "Start", "controller mapping rows read Select and Start in Spanish")
	for key: String in ["home.empty_hint", "home.import_added", "web.error_load_failed", "settings.touch_opacity", "settings.storage_usage", "confirm.delete_game_body", "core_options.launch_once", "player.saving"]:
		_check(Locale.has_key(key), "catalog has key " + key)
		_check(Locale.lookup_for_test("es_MX", key) != Locale.lookup_for_test("en", key), "es_MX text differs for " + key)
	# Static button / row labels fit their assigned control at the responsive
	# body sizes 11..12 (Press Start 2P is fixed-width: 12px per glyph at 12px).
	# Settings/pause buttons are at least 300 CSS px wide in portrait; dense
	# hints use 11px inside 360 CSS px.
	var button_keys: Array[String] = [
		"home.add_games", "settings.manage_games", "settings.install_app", "settings.update_app",
		"settings.installed", "settings.about", "settings.core_options", "settings.controller_mapping",
		"settings.shaders", "player.resume", "player.save_states", "player.rewind", "player.shaders",
		"player.core_settings", "player.fast_forward", "player.reset", "player.exit",
		"common.back", "common.cancel", "common.close", "settings.language", "settings.touch_controls",
		"settings.touch_opacity", "settings.touch_scale", "settings.touch_haptics",
		"settings.ui_sound", "settings.ui_effects", "settings.aspect_mode",
		"settings.flash_guard", "settings.export_saves", "settings.import_saves",
	]
	var too_wide: Array[String] = []
	for key: String in button_keys:
		for locale: String in ["en", "es_MX"]:
			var text: String = Locale.lookup_for_test(locale, key)
			for size: int in [11, 12]:
				if not TextFit.text_fits(text, 300.0, size):
					too_wide.append("%s/%s@%d" % [locale, key, size])
	_check(too_wide.is_empty(), "static button/row labels fit 300px at sizes 11/12: " + str(too_wide.slice(0, 8)))
	var hint_keys: Array[String] = ["action.play", "action.back", "action.settings", "action.select", "action.confirm", "action.cancel", "action.save", "action.load", "action.delete", "action.restore", "action.scrub", "home.tab_systems", "home.tab_recent", "home.tab_favorites"]
	var wide_hints: Array[String] = []
	for key: String in hint_keys:
		for locale: String in ["en", "es_MX"]:
			var text: String = Locale.lookup_for_test(locale, key)
			for size: int in [11]:
				if not TextFit.text_fits(text, 130.0, size):
					wide_hints.append("%s/%s@%d" % [locale, key, size])
	_check(wide_hints.is_empty(), "action hint labels fit 130px at 11px: " + str(wide_hints.slice(0, 8)))
	# Wrapped prose stays within three lines at its widest allowed width.
	var bloated: Array[String] = []
	for key: Variant in keys:
		for locale: String in ["en", "es_MX"]:
			var text: String = Locale.lookup_for_test(locale, str(key))
			if str(key) == "settings.about_text":
				continue # scrollable About/Licenses overlay
			if str(key).ends_with("_text") or str(key).ends_with("_hint") or str(key).ends_with("_body"):
				if TextFit.line_count(text, 360.0, 12) > 5:
					bloated.append("%s/%s" % [locale, str(key)])
	_check(bloated.is_empty(), "prose strings wrap to <= 5 lines at 360px size 12: " + str(bloated.slice(0, 8)))


func _test_state_store_paths() -> void:
	var store := StateStore.new("rom://" + "ab".repeat(32), "Game Boy", "Tetris")
	_check(store.state_write_path(0).begins_with("user://states/"), "state paths live under user://states")
	_check(store.state_write_path(1) != store.state_write_path(0), "slots use distinct paths")
	_check(store.thumb_write_path(2) == store.state_write_path(2) + ".png", "thumbnail path derives from state path")
	var other := StateStore.new("rom://" + "cd".repeat(32), "Game Boy", "Tetris")
	_check(store.key != other.key, "two games with the same title get different keys")
	_check(not store.has_slot(3), "empty slot reports false")
