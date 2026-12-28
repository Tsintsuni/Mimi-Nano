extends RefCounted

## Pure logic for the "Favorite games" home tab. Entries are dictionaries:
##   { "system": String, "path": String, "title": String }
## stored in Config.favorite_games. Sanitizing validates the shape, drops
## unusable rows, keeps the first copy of each system + ROM path and caps the
## list. `set_favorite` adds or removes one entry; `toggle` flips it.

const MAX_ENTRIES := 200


static func sanitize(value: Variant) -> Array:
	var out: Array = []
	if not (value is Array):
		return out
	var seen: Dictionary = {}
	for raw: Variant in value:
		if out.size() >= MAX_ENTRIES:
			break
		if not (raw is Dictionary):
			continue
		var entry: Dictionary = raw as Dictionary
		var system := str(entry.get("system", "")).strip_edges()
		var path := str(entry.get("path", "")).strip_edges()
		if system.is_empty() or path.is_empty():
			continue
		var key := _key(system, path)
		if seen.has(key):
			continue
		seen[key] = true
		var title := str(entry.get("title", "")).strip_edges()
		if title.is_empty():
			title = path.get_file().get_basename()
		out.append({
			"system": system,
			"path": path,
			"title": title,
		})
	return out


static func is_favorite(entries: Array, system: String, path: String) -> bool:
	var key := _key(system.strip_edges(), path.strip_edges())
	if key.is_empty() or key == "|":
		return false
	for existing: Variant in sanitize(entries):
		if _key(str(existing.get("system", "")), str(existing.get("path", ""))) == key:
			return true
	return false


## Adds or removes one favorite. Adding an existing entry keeps its order;
## removing returns the remaining list unchanged.
static func set_favorite(entries: Array, system: String, path: String, title: String, favorite: bool, limit: int = MAX_ENTRIES) -> Array:
	var clean := sanitize(entries)
	var trimmed_system := system.strip_edges()
	var trimmed_path := path.strip_edges()
	if trimmed_system.is_empty() or trimmed_path.is_empty():
		return clean
	var key := _key(trimmed_system, trimmed_path)
	var out: Array = []
	var found := false
	for existing: Variant in clean:
		var existing_key := _key(str(existing.get("system", "")), str(existing.get("path", "")))
		if existing_key == key:
			found = true
			if not favorite:
				continue
		out.append(existing)
	if favorite and not found:
		var display_title := title.strip_edges()
		if display_title.is_empty():
			display_title = trimmed_path.get_file().get_basename()
		out.append({
			"system": trimmed_system,
			"path": trimmed_path,
			"title": display_title,
		})
	var max_count := maxi(1, mini(limit, MAX_ENTRIES))
	if out.size() > max_count:
		out.resize(max_count)
	return out


static func toggle(entries: Array, system: String, path: String, title: String, limit: int = MAX_ENTRIES) -> Array:
	return set_favorite(entries, system, path, title, not is_favorite(entries, system, path), limit)


## Moves the favorite `system/path` directly before or after the visible
## neighbor `target_system/target_path` while preserving the relative order of
## every other entry (including favorites hidden because their file is missing).
static func move_relative(entries: Array, system: String, path: String, target_system: String, target_path: String, after: bool) -> Array:
	var clean := sanitize(entries)
	var moving_key := _key(system.strip_edges(), path.strip_edges())
	var target_key := _key(target_system.strip_edges(), target_path.strip_edges())
	if moving_key.is_empty() or target_key.is_empty() or moving_key == target_key:
		return clean
	var moving_index := -1
	var target_index := -1
	for index in clean.size():
		var entry_key := _key(str((clean[index] as Dictionary).get("system", "")), str((clean[index] as Dictionary).get("path", "")))
		if entry_key == moving_key:
			moving_index = index
		elif entry_key == target_key:
			target_index = index
	if moving_index < 0 or target_index < 0:
		return clean
	var moving: Dictionary = clean[moving_index]
	clean.remove_at(moving_index)
	var target_pos := -1
	for index in clean.size():
		if _key(str((clean[index] as Dictionary).get("system", "")), str((clean[index] as Dictionary).get("path", ""))) == target_key:
			target_pos = index
			break
	if target_pos < 0:
		return sanitize(entries)
	clean.insert(target_pos + (1 if after else 0), moving)
	return clean


## Updates saved entries whose ROM path the latest library scan classified
## differently (for example an ambiguous `.iso` previously grouped as PSP and
## now detected as PlayStation 3). Keeps order, including hidden entries.
## `path_systems` maps ROM paths to system names.
static func reconcile_systems(entries: Array, path_systems: Dictionary) -> Array:
	var clean := sanitize(entries)
	if clean.is_empty() or path_systems.is_empty():
		return clean
	var mapped := {}
	for raw_path: Variant in path_systems:
		var map_key := _path_key(str(raw_path))
		var map_system := str(path_systems[raw_path]).strip_edges()
		if not map_key.is_empty() and not map_system.is_empty():
			mapped[map_key] = map_system
	var out: Array = []
	var seen: Dictionary = {}
	for entry: Dictionary in clean:
		var path := str(entry.get("path", ""))
		var system := str(mapped.get(_path_key(path), str(entry.get("system", ""))))
		var row_key := _key(system, path)
		if row_key == "|" or seen.has(row_key):
			continue
		seen[row_key] = true
		var updated: Dictionary = entry.duplicate()
		updated["system"] = system
		out.append(updated)
	return out


static func _path_key(path: String) -> String:
	return path.strip_edges().replace("\\", "/").trim_suffix("/").to_lower()


static func _key(system: String, path: String) -> String:
	if system.is_empty() or path.is_empty():
		return ""
	return system.to_lower() + "|" + path.replace("\\", "/").to_lower()
