extends RefCounted

## Pure model for Mimi Nano save backups: validates the backup manifest,
## describes canonical archive paths and turns a backup plus the installed
## library into an import plan with new/replaced counts. No node or network
## access so the same rules can be tested headlessly and used by the service.

const FORMAT_NAME := "mimi-nano-saves"
const FORMAT_VERSION := 1
const MANIFEST_NAME := "mimi-backup.json"
const SLOT_COUNT := 4
const MAX_GAMES := 4096
const MAX_BACKUP_FILE_BYTES := 32 * 1024 * 1024
const MAX_BACKUP_THUMB_BYTES := 4 * 1024 * 1024


static func save_path(rom_id: String) -> String:
	return "saves/%s.srm" % rom_id


## Optional RTC (real-time clock) bytes for cartridge-clock games. Older
## backups have no rtc_size and simply omit the file.
static func rtc_path(rom_id: String) -> String:
	return "saves/%s.rtc" % rom_id


static func state_path(rom_id: String, slot: int) -> String:
	return "states/%s/slot%d.state" % [rom_id, slot]


static func thumb_path(rom_id: String, slot: int) -> String:
	return "states/%s/slot%d.png" % [rom_id, slot]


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


## Validates and normalizes a decoded mimi-backup.json. Returns {} when the
## manifest is malformed, has duplicates or describes impossible sizes.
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
	var seen_ids: Dictionary = {}
	for raw_game: Variant in games_in:
		if not (raw_game is Dictionary):
			return {}
		var game_in: Dictionary = raw_game
		var rom_id := str(game_in.get("rom_id", "")).strip_edges()
		if not is_valid_rom_id(rom_id) or seen_ids.has(rom_id):
			return {}
		seen_ids[rom_id] = true
		var save_size := _to_int(game_in.get("save_size", 0), -1)
		if save_size < 0 or save_size > MAX_BACKUP_FILE_BYTES:
			return {}
		var rtc_size := 0
		if game_in.has("rtc_size"):
			rtc_size = _to_int(game_in.get("rtc_size", 0), -1)
			if rtc_size < 0 or rtc_size > MAX_BACKUP_FILE_BYTES:
				return {}
		var raw_slots: Variant = game_in.get("slots", null)
		if not (raw_slots is Array):
			return {}
		var slots_in: Array = raw_slots
		if slots_in.size() > SLOT_COUNT:
			return {}
		var slots: Array = []
		var seen_slots: Dictionary = {}
		for raw_slot: Variant in slots_in:
			if not (raw_slot is Dictionary):
				return {}
			var slot_in: Dictionary = raw_slot
			var slot := _to_int(slot_in.get("slot", -1), -1)
			if slot < 0 or slot >= SLOT_COUNT or seen_slots.has(slot):
				return {}
			seen_slots[slot] = true
			var state_size := _to_int(slot_in.get("state_size", 0), -1)
			if state_size <= 0 or state_size > MAX_BACKUP_FILE_BYTES:
				return {}
			var has_thumb_raw: Variant = slot_in.get("has_thumb", false)
			if not (has_thumb_raw is bool):
				return {}
			var has_thumb := bool(has_thumb_raw)
			var thumb_size := _to_int(slot_in.get("thumb_size", 0), -1)
			if has_thumb:
				if thumb_size <= 0 or thumb_size > MAX_BACKUP_THUMB_BYTES:
					return {}
			elif thumb_size != 0:
				return {}
			slots.append({
				"slot": slot,
				"time": maxi(0, _to_int(slot_in.get("time", 0), 0)),
				"playtime": maxi(0, _to_int(slot_in.get("playtime", 0), 0)),
				"state_size": state_size,
				"has_thumb": has_thumb,
				"thumb_size": thumb_size,
			})
		if save_size == 0 and rtc_size == 0 and slots.is_empty():
			return {}
		slots.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["slot"]) < int(b["slot"]))
		games.append({
			"rom_id": rom_id,
			"title": _clean_text(game_in.get("title", ""), 200, "Game"),
			"system": _clean_text(game_in.get("system", ""), 64, ""),
			"core": _clean_text(game_in.get("core", ""), 128, ""),
			"save_size": save_size,
			"rtc_size": rtc_size,
			"slots": slots,
		})
	return {
		"format": FORMAT_NAME,
		"version": FORMAT_VERSION,
		"app": _clean_text(source.get("app", "Mimi Nano"), 64, "Mimi Nano"),
		"app_version": _clean_text(source.get("app_version", ""), 64, ""),
		"created": maxi(0, _to_int(source.get("created", 0), 0)),
		"games": games,
	}


static func build_manifest(created: int, app_version: String, games: Array) -> Dictionary:
	return sanitize_manifest({
		"format": FORMAT_NAME,
		"version": FORMAT_VERSION,
		"app": "Mimi Nano",
		"app_version": app_version,
		"created": maxi(0, created),
		"games": games,
	})


## Lists every data file a valid manifest promises in the archive.
static func manifest_files(manifest: Dictionary) -> Array:
	var files: Array = []
	for raw_game: Variant in manifest.get("games", []):
		if not (raw_game is Dictionary):
			continue
		var game: Dictionary = raw_game
		var rom_id := str(game.get("rom_id", ""))
		var save_size := int(game.get("save_size", 0))
		if save_size > 0:
			files.append({ "path": save_path(rom_id), "kind": "save", "rom_id": rom_id, "slot": -1, "size": save_size })
		if int(game.get("rtc_size", 0)) > 0:
			files.append({ "path": rtc_path(rom_id), "kind": "rtc", "rom_id": rom_id, "slot": -1, "size": int(game.get("rtc_size", 0)) })
		for raw_slot: Variant in game.get("slots", []):
			if not (raw_slot is Dictionary):
				continue
			var slot_data: Dictionary = raw_slot
			var slot := int(slot_data.get("slot", -1))
			files.append({
				"path": state_path(rom_id, slot), "kind": "state", "rom_id": rom_id, "slot": slot,
				"size": int(slot_data.get("state_size", 0)),
			})
			if bool(slot_data.get("has_thumb", false)):
				files.append({
					"path": thumb_path(rom_id, slot), "kind": "thumb", "rom_id": rom_id, "slot": slot,
					"size": int(slot_data.get("thumb_size", 0)),
				})
	return files


## Builds the preview/import plan. local_games are Library game dictionaries
## (id, title, system, path). local_state maps rom_id ->
## { "save_exists": bool, "slots": [bool, bool, bool, bool] }.
static func build_import_plan(manifest: Dictionary, local_games: Array, local_state: Dictionary) -> Dictionary:
	var local_by_id: Dictionary = {}
	for raw_game: Variant in local_games:
		if raw_game is Dictionary:
			var game: Dictionary = raw_game
			var game_id := str(game.get("id", ""))
			if not game_id.is_empty():
				local_by_id[game_id] = game
	var matched: Array = []
	var unmatched: Array = []
	var counts := {
		"matched_games": 0,
		"unmatched_games": 0,
		"new_saves": 0,
		"replaced_saves": 0,
		"new_states": 0,
		"replaced_states": 0,
		"new_rtcs": 0,
		"replaced_rtcs": 0,
		"save_count": 0,
		"state_count": 0,
		"rtc_count": 0,
	}
	for raw_backup_game: Variant in manifest.get("games", []):
		if not (raw_backup_game is Dictionary):
			continue
		var backup_game: Dictionary = raw_backup_game
		var rom_id := str(backup_game.get("rom_id", ""))
		var local_variant: Variant = local_by_id.get(rom_id, null)
		if not (local_variant is Dictionary):
			unmatched.append({
				"rom_id": rom_id,
				"title": str(backup_game.get("title", "Game")),
				"system": str(backup_game.get("system", "")),
			})
			counts["unmatched_games"] = int(counts["unmatched_games"]) + 1
			continue
		var local: Dictionary = local_variant
		var state_info: Dictionary = {}
		if local_state.get(rom_id, {}) is Dictionary:
			state_info = local_state.get(rom_id, {})
		var save_exists := bool(state_info.get("save_exists", false))
		var local_slots: Array = state_info.get("slots", [])
		var save_size := int(backup_game.get("save_size", 0))
		var save_plan := {
			"present": save_size > 0,
			"size": save_size,
			"is_new": save_size > 0 and not save_exists,
			"replace": save_size > 0 and save_exists,
		}
		if save_size > 0:
			counts["save_count"] = int(counts["save_count"]) + 1
			if save_exists:
				counts["replaced_saves"] = int(counts["replaced_saves"]) + 1
			else:
				counts["new_saves"] = int(counts["new_saves"]) + 1
		var rtc_size := int(backup_game.get("rtc_size", 0))
		var rtc_exists := bool(state_info.get("rtc_exists", false))
		var rtc_plan := {
			"present": rtc_size > 0,
			"size": rtc_size,
			"is_new": rtc_size > 0 and not rtc_exists,
			"replace": rtc_size > 0 and rtc_exists,
		}
		if rtc_size > 0:
			counts["rtc_count"] = int(counts["rtc_count"]) + 1
			if rtc_exists:
				counts["replaced_rtcs"] = int(counts["replaced_rtcs"]) + 1
			else:
				counts["new_rtcs"] = int(counts["new_rtcs"]) + 1
		var slots_plan: Array = []
		for raw_slot: Variant in backup_game.get("slots", []):
			if not (raw_slot is Dictionary):
				continue
			var slot_data: Dictionary = raw_slot
			var slot := int(slot_data.get("slot", -1))
			var exists := slot >= 0 and slot < local_slots.size() and bool(local_slots[slot])
			slots_plan.append({
				"slot": slot,
				"time": int(slot_data.get("time", 0)),
				"playtime": int(slot_data.get("playtime", 0)),
				"state_size": int(slot_data.get("state_size", 0)),
				"has_thumb": bool(slot_data.get("has_thumb", false)),
				"thumb_size": int(slot_data.get("thumb_size", 0)),
				"is_new": not exists,
				"replace": exists,
			})
			counts["state_count"] = int(counts["state_count"]) + 1
			if exists:
				counts["replaced_states"] = int(counts["replaced_states"]) + 1
			else:
				counts["new_states"] = int(counts["new_states"]) + 1
		matched.append({
			"rom_id": rom_id,
			"local_path": str(local.get("path", "")),
			"title": str(local.get("title", backup_game.get("title", "Game"))),
			"system": str(local.get("system", backup_game.get("system", ""))),
			"backup_title": str(backup_game.get("title", "")),
			"save": save_plan,
			"rtc": rtc_plan,
			"slots": slots_plan,
		})
		counts["matched_games"] = int(counts["matched_games"]) + 1
	return {
		"matched": matched,
		"unmatched": unmatched,
		"counts": counts,
	}


## Merges imported slot metadata over the existing local map so untouched
## slots keep their timestamps/playtime.
static func merge_slot_metadata(existing_meta: Dictionary, imported_slots: Array) -> Dictionary:
	var merged: Dictionary = existing_meta.duplicate(true)
	for raw_slot: Variant in imported_slots:
		if not (raw_slot is Dictionary):
			continue
		var slot_data: Dictionary = raw_slot
		merged[str(int(slot_data.get("slot", 0)))] = {
			"time": int(slot_data.get("time", 0)),
			"playtime": int(slot_data.get("playtime", 0)),
		}
	return merged


static func filename_for_datetime(dt: Dictionary) -> String:
	return "MimiNano-Saves-%04d%02d%02d-%02d%02d.zip" % [
		int(dt.get("year", 0)), int(dt.get("month", 0)), int(dt.get("day", 0)),
		int(dt.get("hour", 0)), int(dt.get("minute", 0)),
	]
