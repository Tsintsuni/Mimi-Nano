extends RefCounted

## Pure per-core option definition cache helpers shared by the Settings probe
## (main thread) and the background session cache worker. Cache files embed
## the source core size/modification time so unchanged cores skip recapturing
## and rewriting definitions on every game launch.

const Storage = preload("res://src/core/storage.gd")
const CACHE_VERSION := 2


static func sanitize_definitions(raw: Variant) -> Array:
	var out: Array = []
	if not raw is Array:
		return out
	for raw_definition: Variant in raw:
		if not raw_definition is Dictionary:
			continue
		var definition: Dictionary = raw_definition
		var key := str(definition.get("key", ""))
		if key.is_empty():
			continue
		var values: Array = []
		var raw_values: Variant = definition.get("values", [])
		if raw_values is Array:
			for raw_value: Variant in raw_values:
				if not raw_value is Dictionary:
					continue
				var value: Dictionary = raw_value
				var value_id := str(value.get("value", ""))
				if value_id.is_empty():
					continue
				values.append({
					"value": value_id,
					"label": str(value.get("label", value_id)),
				})
		var default_value := str(definition.get("default", ""))
		if default_value.is_empty() and not values.is_empty():
			default_value = str((values[0] as Dictionary)["value"])
		out.append({
			"key": key,
			"label": str(definition.get("label", key)),
			"info": str(definition.get("info", "")),
			"category_key": str(definition.get("category_key", "")),
			"category_label": str(definition.get("category_label", "")),
			"default": default_value,
			"values": values,
		})
	return out


static func encode(definitions: Array, core_path: String) -> String:
	var clean := sanitize_definitions(definitions)
	var payload := {
		"cache_version": CACHE_VERSION,
		"core_path": core_path.replace("\\", "/"),
		"core_size": FileAccess.get_size(core_path) if not core_path.is_empty() else 0,
		"core_modified": FileAccess.get_modified_time(core_path) if not core_path.is_empty() else 0,
		"definitions": clean,
	}
	return JSON.stringify(payload)


## True when the cache file exists and its embedded source-core metadata
## matches the current binary. Reads only the prefix holding the metadata.
static func is_current(cache_path: String, core_path: String) -> bool:
	if core_path.is_empty():
		return false
	var absolute_cache := ProjectSettings.globalize_path(cache_path)
	if not FileAccess.file_exists(absolute_cache):
		return false
	var absolute_core := ProjectSettings.globalize_path(core_path)
	if not FileAccess.file_exists(absolute_core):
		return false
	var file := FileAccess.open(absolute_cache, FileAccess.READ)
	if file == null:
		return false
	var size := file.get_length()
	var peek := file.get_buffer(mini(4096, size)).get_string_from_utf8()
	file.close()
	var core_size := FileAccess.get_size(absolute_core)
	var core_modified := FileAccess.get_modified_time(absolute_core)
	return (
		peek.contains("\"cache_version\":%d" % CACHE_VERSION)
		and peek.contains("\"core_size\":%d" % core_size)
		and peek.contains("\"core_modified\":%d" % core_modified)
	)


## Writes atomically without keeping a backup copy; safe from a worker thread
## because it only uses file IO and pure sanitization.
static func write_cache(cache_path: String, definitions: Array, core_path: String) -> bool:
	var clean := sanitize_definitions(definitions)
	if clean.is_empty():
		return false
	return Storage.write_text_atomic(cache_path, encode(clean, core_path), false)
