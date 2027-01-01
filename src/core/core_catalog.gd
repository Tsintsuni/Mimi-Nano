extends RefCounted

## Single source of truth for the four Mimi Nano cores and systems.
## Pure data + static helpers; screens, autoloads and models read it directly.
##
## Core fields:
##   id/name/base          stable identifiers (base = libretro catalog name,
##                         id = Emscripten module id under web/cores/)
##   systems               console names (SYSTEM_DEFS keys)
##   firmware              always "none" on web
##   hw                    always [] (software video only)
##   recommended_options   defaults applied before user overrides
##   save_states/rewind    core capability
##   cheats                 all four cores implement retro_cheat_set/reset
##   disk_control           always false on web

const CORE_CATALOG := [
	{ "id": "gambatte", "name": "Gambatte", "base": "gambatte_libretro", "systems": ["Game Boy"], "firmware": "none", "hw": [], "save_states": true, "rewind": true, "cheats": true, "disk_control": false },
	{ "id": "mgba", "name": "mGBA", "base": "mgba_libretro", "systems": ["Game Boy Advance"], "firmware": "none", "hw": [], "save_states": true, "rewind": true, "cheats": true, "disk_control": false },
	{ "id": "nestopia", "name": "Nestopia", "base": "nestopia_libretro", "systems": ["NES"], "firmware": "none", "hw": [], "recommended_options": { "nestopia_blargg_ntsc_filter": "disabled" }, "save_states": true, "rewind": true, "cheats": true, "disk_control": false },
	{ "id": "snes9x", "name": "Snes9x", "base": "snes9x_libretro", "systems": ["SNES"], "firmware": "none", "hw": [], "save_states": true, "rewind": true, "cheats": true, "disk_control": false },
]

const FIRMWARE := {}

const SYSTEM_DEFS := {
	"Game Boy": { "extensions": ["gb", "gbc"], "core": "gambatte_libretro", "alternates": [] },
	"Game Boy Advance": { "extensions": ["gba"], "core": "mgba_libretro", "alternates": [] },
	"NES": { "extensions": ["nes", "unf"], "core": "nestopia_libretro", "alternates": [] },
	"SNES": { "extensions": ["sfc", "smc"], "core": "snes9x_libretro", "alternates": [] },
}

const SYSTEM_ORDER := ["Game Boy", "Game Boy Advance", "NES", "SNES"]

const FOLDER_MAP := {
	"gameboy": "Game Boy", "gb": "Game Boy", "gbc": "Game Boy", "game boy": "Game Boy", "gameboycolor": "Game Boy",
	"gba": "Game Boy Advance", "game boy advance": "Game Boy Advance", "gameboyadvance": "Game Boy Advance",
	"nes": "NES", "famicom": "NES", "nintendo entertainment system": "NES",
	"snes": "SNES", "super nintendo": "SNES",
}


static func core_base(core_path: String) -> String:
	var file := core_path.get_file()
	var base := file.get_basename()
	# Strip a module suffix like "gambatte_libretro.js" -> "gambatte_libretro".
	return base


static func core_id(core_path: String) -> String:
	var core := find_core(core_path)
	if core.is_empty():
		return ""
	return str(core.get("id", ""))


static func find_core(base_or_path: String) -> Dictionary:
	var base := core_base(base_or_path)
	for core: Dictionary in CORE_CATALOG:
		if str(core["base"]) == base or str(core["id"]) == base:
			return core
	return {}


static func has_core(base_or_path: String) -> bool:
	return not find_core(base_or_path).is_empty()


static func core_profile_names() -> Array[String]:
	var names: Array[String] = []
	for core: Dictionary in CORE_CATALOG:
		names.append(str(core["base"]))
	return names


static func supports_save_states(base_or_path: String) -> bool:
	return bool(find_core(base_or_path).get("save_states", true))


static func supports_rewind(base_or_path: String) -> bool:
	return bool(find_core(base_or_path).get("rewind", true))


static func supports_cheats(base_or_path: String) -> bool:
	return bool(find_core(base_or_path).get("cheats", false))


static func supports_disk_control(_base_or_path: String) -> bool:
	return false


static func screen_layout_kind(_base_or_path: String) -> String:
	return ""


static func supports_wii_controllers(_base_or_path: String) -> bool:
	return false


static func cheat_backend(_base_or_path: String) -> String:
	return ""


static func addon_kind(_base_or_path: String) -> String:
	return ""


static func data_mode(_base_or_path: String) -> String:
	return ""


static func retropad_overrides(_base_or_path: String) -> Dictionary:
	return {}


static func addon_systems() -> Array[String]:
	return []
