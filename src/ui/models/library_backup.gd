extends RefCounted

## Pure model for Mimi Nano library portability (export/import of installed
## ROMs + metadata as a ZIP: `mimi-library.json` + `roms/<sha256>.<ext>`).
## Mirrors the validation done in web/mimi_bridge.js (validateLibraryManifest)
## so the preview/plan can be tested headlessly.

const RomFormat = preload("res://src/core/rom_format.gd")

const FORMAT_NAME := "mimi-nano-library"
const FORMAT_VERSION := 1
const MANIFEST_NAME := "mimi-library.json"
const MAX_GAMES := 1024
const MAX_ROM_BYTES := 64 * 1024 * 1024
const MAX_TOTAL_BYTES := 512 * 1024 * 1024


static func rom_path(rom_id: String, ext: String) -> String:
	return "roms/%s.%s" % [rom_id, ext]


static func is_valid_rom_id(rom_id: String) -> bool:
	if rom_id.length() != 64 or rom_id != rom_id.to_lower():
		return false
	for index in rom_id.length():
		var code := rom_id.unicode_at(index)
		var hex := (code >= 48 and code <= 57) or (code >= 97 and code <= 102)
		if not hex:
			return false
	return true


static func _to_int(value: Variant, fallback: int) -> int:
	if value is int:
		return int(value)
	if value is float:
		var number := float(value)
		if is_finite(number) and number == floorf(number):
			return int(number)
	return fallback


static func _clean_text(value: Variant, max_length: int, fallback: String) -> String:
	var text := str(value).strip_edges() if value != null else ""
	if text.is_empty():
		return fallback
	if text.length() > max_length:
		text = text.substr(0, max_length)
	return text


## Validates and normalizes a mimi-library.json payload. Returns {} when the
## manifest is malformed, empty or describes impossible sizes.
static func sanitize_manifest(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var source: Dictionary = raw
	if str(source.get("format", "")) != FORMAT_NAME:
		return {}
	if _to_int(source.get("version", -1), -1) != FORMAT_VERSION:
		return {}
	var raw_games: Variant = source.get("games", null)
	if not (raw_games is Array):
		return {}
	var games_in: Array = raw_games
	if games_in.is_empty() or games_in.size() > MAX_GAMES:
		return {}
	var games: Array = []
	var seen: Dictionary = {}
	var total := 0
	for raw_game: Variant in games_in:
		if not (raw_game is Dictionary):
			return {}
		var game_in: Dictionary = raw_game
		var rom_id := str(game_in.get("id", "")).strip_edges().to_lower()
		if not is_valid_rom_id(rom_id) or seen.has(rom_id):
			return {}
		seen[rom_id] = true
		var ext := RomFormat.normalize_ext(str(game_in.get("ext", "")))
		if not RomFormat.EXT_TABLE.has(ext):
			return {}
		var size := _to_int(game_in.get("size", 0), -1)
		if size <= 0 or size > MAX_ROM_BYTES:
			return {}
		total += size
		if total > MAX_TOTAL_BYTES:
			return {}
		var name := _clean_text(game_in.get("name", ""), 255, "")
		if name.is_empty():
			return {}
		var info: Dictionary = RomFormat.EXT_TABLE[ext]
		games.append({
			"id": rom_id,
			"name": name,
			"title": _clean_text(game_in.get("title", ""), 200, RomFormat.clean_title(name)),
			"ext": ext,
			"system": str(info["system"]),
			"size": size,
			"added_at": maxi(0, _to_int(game_in.get("addedAt", game_in.get("added_at", 0)), 0)),
		})
	return {
		"format": FORMAT_NAME,
		"version": FORMAT_VERSION,
		"app": _clean_text(source.get("app", "Mimi Nano"), 64, "Mimi Nano"),
		"created": maxi(0, _to_int(source.get("created", 0), 0)),
		"games": games,
		"total_bytes": total,
	}


## Plans an import against the locally installed games. Games already present
## (same ROM SHA-256 id) are skipped; the rest are added.
## Returns counts {total_games, new_games, duplicate_games, new_bytes} and
## new_ids (ids that would be added).
static func build_plan(manifest: Dictionary, local_games: Array) -> Dictionary:
	var local_ids: Dictionary = {}
	for raw_game: Variant in local_games:
		if raw_game is Dictionary:
			var id := str((raw_game as Dictionary).get("id", ""))
			if not id.is_empty():
				local_ids[id] = true
	var new_ids: Array = []
	var duplicates := 0
	var new_bytes := 0
	for raw_game: Variant in manifest.get("games", []):
		if not (raw_game is Dictionary):
			continue
		var game: Dictionary = raw_game
		var rom_id := str(game.get("id", ""))
		if local_ids.has(rom_id):
			duplicates += 1
			continue
		new_ids.append(rom_id)
		new_bytes += int(game.get("size", 0))
	var total := new_ids.size() + duplicates
	return {
		"new_ids": new_ids,
		"counts": {
			"total_games": total,
			"new_games": new_ids.size(),
			"duplicate_games": duplicates,
			"new_bytes": new_bytes,
		},
	}


static func filename_for_datetime(dt: Dictionary) -> String:
	return "MimiNano-Library-%04d%02d%02d-%02d%02d.zip" % [
		int(dt.get("year", 0)), int(dt.get("month", 0)), int(dt.get("day", 0)),
		int(dt.get("hour", 0)), int(dt.get("minute", 0)),
	]
