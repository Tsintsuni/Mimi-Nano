extends RefCounted

## Pure logic for the "Recently played" home tab. Entries are dictionaries:
##   { "system": String, "path": String, "title": String, "time": int }
## stored newest-first in Config.recent_games. Sanitizing validates the shape,
## drops unusable rows, keeps the newest copy of each system + ROM path and
## caps the list. `record` moves a freshly launched game to the front.

const MAX_ENTRIES := 20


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
		var raw_time: Variant = entry.get("time", 0)
		var stamp := 0
		if raw_time is int or raw_time is float:
			stamp = maxi(0, int(raw_time))
		out.append({
			"system": system,
			"path": path,
			"title": title,
			"time": stamp,
		})
	return out


static func record(entries: Array, system: String, path: String, title: String, timestamp: int, limit: int = MAX_ENTRIES) -> Array:
	var clean := sanitize(entries)
	var trimmed_system := system.strip_edges()
	var trimmed_path := path.strip_edges()
	if trimmed_system.is_empty() or trimmed_path.is_empty():
		return clean
	var display_title := title.strip_edges()
	if display_title.is_empty():
		display_title = trimmed_path.get_file().get_basename()
	var key := _key(trimmed_system, trimmed_path)
	var out: Array = [{
		"system": trimmed_system,
		"path": trimmed_path,
		"title": display_title,
		"time": maxi(0, timestamp),
	}]
	for existing: Variant in clean:
		if _key(str(existing.get("system", "")), str(existing.get("path", ""))) == key:
			continue
		out.append(existing)
	var max_count := maxi(1, mini(limit, MAX_ENTRIES))
	if out.size() > max_count:
		out.resize(max_count)
	return out


## Updates saved entries whose ROM path the latest library scan classified
## differently (for example an ambiguous `.iso` previously grouped as PSP and
## now detected as PlayStation 3). Keeps order and drops duplicate rows created
## by the correction. `path_systems` maps ROM paths to system names.
static func reconcile_systems(entries: Array, path_systems: Dictionary) -> Array:
	var clean := sanitize(entries)
	if clean.is_empty() or path_systems.is_empty():
		return clean
	var mapped := {}
	for raw_path: Variant in path_systems:
		var key := _path_key(str(raw_path))
		var system := str(path_systems[raw_path]).strip_edges()
		if not key.is_empty() and not system.is_empty():
			mapped[key] = system
	var out: Array = []
	var seen: Dictionary = {}
	for entry: Dictionary in clean:
		var path := str(entry.get("path", ""))
		var key := _path_key(path)
		var system := str(mapped.get(key, str(entry.get("system", ""))))
		var row_key := _key(system, path)
		if seen.has(row_key):
			continue
		seen[row_key] = true
		var updated: Dictionary = entry.duplicate()
		updated["system"] = system
		out.append(updated)
	return out


static func _path_key(path: String) -> String:
	return path.strip_edges().replace("\\", "/").trim_suffix("/").to_lower()


static func _key(system: String, path: String) -> String:
	return system.to_lower() + "|" + path.replace("\\", "/").to_lower()
