extends RefCounted

## Pure cheat models for the four libretro cores (retro_cheat_set/reset only):
## per-game profiles and RetroArch .cht parsing. No nodes or file access here.
## Profile shape: { "entries": [ { "name": String, "code": String, "enabled": bool } ] }
## Game keys are ROM ids (SHA-256 hex, the part after "rom://").

const MAX_ENTRIES := 128
const MAX_CODE_LENGTH := 8192
const MAX_NAME_LENGTH := 80


static func game_key_for_path(rom_path: String, fallback: String = "") -> String:
	var path := rom_path.strip_edges()
	if path.begins_with("rom://"):
		return path.substr("rom://".length())
	if not fallback.is_empty():
		return fallback
	return path


## Returns { "name", "code", "enabled" } or {} when the code is empty.
static func sanitize_entry(raw: Variant) -> Dictionary:
	if raw is not Dictionary:
		return {}
	var entry: Dictionary = raw
	var code := str(entry.get("code", "")).strip_edges()
	if code.is_empty():
		return {}
	if code.length() > MAX_CODE_LENGTH:
		code = code.substr(0, MAX_CODE_LENGTH)
	var name := str(entry.get("name", "")).strip_edges()
	if name.length() > MAX_NAME_LENGTH:
		name = name.substr(0, MAX_NAME_LENGTH)
	return {
		"name": name,
		"code": code,
		"enabled": bool(entry.get("enabled", false)),
	}


## Sanitizes one game's cheat profile; returns {} when no valid entries remain.
static func sanitize_profile(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {}
	var source: Dictionary = raw
	var entries: Array = []
	var seen := {}
	var raw_entries: Variant = source.get("entries", [])
	if raw_entries is Array:
		for raw_entry: Variant in raw_entries:
			var entry := sanitize_entry(raw_entry)
			if entry.is_empty():
				continue
			var key := str(entry["name"]) + "\n" + str(entry["code"])
			if seen.has(key):
				continue
			seen[key] = true
			entries.append(entry)
			if entries.size() >= MAX_ENTRIES:
				break
	return { "entries": entries } if not entries.is_empty() else {}


static func sanitize_map(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {}
	var out := {}
	for raw_key: Variant in raw:
		var key := str(raw_key).strip_edges()
		var entry: Variant = (raw as Dictionary)[raw_key]
		if key.is_empty() or not entry is Dictionary:
			continue
		var clean := sanitize_profile(entry)
		if not clean.is_empty():
			out[key] = clean
	return out


static func entries_of(profile: Dictionary) -> Array:
	var raw: Variant = profile.get("entries", [])
	var out: Array = []
	if raw is Array:
		for item: Variant in raw:
			var entry := sanitize_entry(item)
			if not entry.is_empty():
				out.append(entry)
	return out


## Plain list of enabled code strings in profile order (the order sent to
## retro_cheat_set; callers reset and re-set every code on each change).
static func enabled_codes(entries: Array) -> PackedStringArray:
	var codes := PackedStringArray()
	for raw: Variant in entries:
		if not raw is Dictionary:
			continue
		var entry: Dictionary = raw
		if bool(entry.get("enabled", false)) and not str(entry.get("code", "")).strip_edges().is_empty():
			codes.append(str(entry["code"]).strip_edges())
	return codes


static func has_enabled(entries: Array) -> bool:
	return not enabled_codes(entries).is_empty()


## Appends one cheat entry. Returns { "ok", "entries", "error" } where error is
## "invalid_code", "duplicate" or "full".
static func add_entry(entries: Array, raw_entry: Variant) -> Dictionary:
	var entry := sanitize_entry(raw_entry)
	if entry.is_empty():
		return { "ok": false, "entries": _clean_entries(entries), "error": "invalid_code" }
	var list := _clean_entries(entries)
	for existing: Dictionary in list:
		if str(existing["code"]) == str(entry["code"]):
			return { "ok": false, "entries": list, "error": "duplicate" }
	if list.size() >= MAX_ENTRIES:
		return { "ok": false, "entries": list, "error": "full" }
	list.append(entry)
	return { "ok": true, "entries": list, "error": "" }


## Toggles the entry at `index`; returns the new entries array (unchanged on
## bad index).
static func toggle_entry(entries: Array, index: int) -> Array:
	var list := _clean_entries(entries)
	if index < 0 or index >= list.size():
		return list
	var entry: Dictionary = list[index]
	entry["enabled"] = not bool(entry.get("enabled", false))
	list[index] = entry
	return list


static func remove_entry(entries: Array, index: int) -> Array:
	var list := _clean_entries(entries)
	if index < 0 or index >= list.size():
		return list
	list.remove_at(index)
	return list


## Adds parsed .cht entries to an existing array, skipping duplicate codes.
## Returns { "entries", "added", "skipped" }.
static func merge_entries(existing: Array, incoming: Array) -> Dictionary:
	var list := _clean_entries(existing)
	var seen := {}
	for entry: Dictionary in list:
		seen[str(entry["code"])] = true
	var added := 0
	var skipped := 0
	for raw: Variant in incoming:
		var entry := sanitize_entry(raw)
		if entry.is_empty():
			skipped += 1
			continue
		var code := str(entry["code"])
		if seen.has(code):
			skipped += 1
			continue
		if list.size() >= MAX_ENTRIES:
			skipped += 1
			continue
		seen[code] = true
		list.append(entry)
		added += 1
	return { "entries": list, "added": added, "skipped": skipped }


static func _clean_entries(entries: Array) -> Array:
	var out: Array = []
	var seen := {}
	for raw: Variant in entries:
		var entry := sanitize_entry(raw)
		if entry.is_empty():
			continue
		var key := str(entry["name"]) + "\n" + str(entry["code"])
		if seen.has(key):
			continue
		seen[key] = true
		out.append(entry)
		if out.size() >= MAX_ENTRIES:
			break
	return out


## Parses RetroArch .cht text (INI-style cheat descriptors). Returns
## { "ok": bool, "entries": Array, "error": String }.
static func parse_cht(text: String) -> Dictionary:
	var count := 0
	var has_count := false
	var fields := {} # index -> { desc, code, enable }
	for raw_line: String in text.replace("\r", "").split("\n"):
		var line := raw_line.strip_edges()
		if line.is_empty() or line.begins_with("#") or line.begins_with(";"):
			continue
		if line.begins_with("[") and line.ends_with("]"):
			continue
		var eq := line.find("=")
		if eq <= 0:
			continue
		var key := line.substr(0, eq).strip_edges().to_lower()
		var value := line.substr(eq + 1).strip_edges()
		if key == "cheats":
			has_count = true
			count = int(value)
			continue
		var match_parts := _cheat_field_key(key)
		if match_parts.is_empty():
			continue
		var index := int(match_parts[0])
		var field := str(match_parts[1])
		if not fields.has(index):
			fields[index] = { "desc": "", "code": "", "enable": false }
		var entry: Dictionary = fields[index]
		match field:
			"desc":
				entry["desc"] = _unquote(value)
			"code":
				entry["code"] = _unquote(value).replace("\\n", "\n")
			"enable":
				entry["enable"] = value.to_lower() in ["true", "1", "yes"]
	var indices: Array = fields.keys()
	indices.sort()
	var entries: Array = []
	for raw_index: Variant in indices:
		var idx := int(raw_index)
		if has_count and count > 0 and idx >= count:
			continue
		var field: Dictionary = fields[raw_index]
		var entry := sanitize_entry({
			"name": str(field["desc"]),
			"code": str(field["code"]),
			"enabled": bool(field["enable"]),
		})
		if entry.is_empty():
			continue
		var duplicate := false
		for existing: Dictionary in entries:
			if str(existing["name"]) == str(entry["name"]) and str(existing["code"]) == str(entry["code"]):
				duplicate = true
				break
		if duplicate:
			continue
		entries.append(entry)
		if entries.size() >= MAX_ENTRIES:
			break
	if entries.is_empty():
		return { "ok": false, "entries": [], "error": "empty" }
	return { "ok": true, "entries": entries, "error": "" }


static func _cheat_field_key(key: String) -> Array:
	if not key.begins_with("cheat"):
		return []
	var rest := key.substr(5)
	var sep := rest.find("_")
	if sep <= 0:
		return []
	var index_text := rest.substr(0, sep)
	for ch_index in index_text.length():
		var code := index_text.substr(ch_index, 1).unicode_at(0)
		if code < 48 or code > 57:
			return []
	var field := rest.substr(sep + 1)
	if not field in ["desc", "code", "enable"]:
		return []
	return [int(index_text), field]


static func _unquote(value: String) -> String:
	var text := value
	if text.length() >= 2 and text.begins_with("\"") and text.ends_with("\""):
		text = text.substr(1, text.length() - 2)
	return text.replace("\\\"", "\"").replace("\\\\", "\\")
