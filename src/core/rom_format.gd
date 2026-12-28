extends RefCounted

## Pure ROM import/classification rules mirrored by web/mimi_bridge.js.
## Keep both tables and limits identical (see docs/architecture.md).

const MAX_ROM_BYTES := 64 * 1024 * 1024
const MAX_ARCHIVE_BYTES := 128 * 1024 * 1024

const EXT_TABLE := {
	"nes": { "system": "NES", "core": "nestopia_libretro", "core_id": "nestopia" },
	"unf": { "system": "NES", "core": "nestopia_libretro", "core_id": "nestopia" },
	"sfc": { "system": "SNES", "core": "snes9x_libretro", "core_id": "snes9x" },
	"smc": { "system": "SNES", "core": "snes9x_libretro", "core_id": "snes9x" },
	"gba": { "system": "Game Boy Advance", "core": "mgba_libretro", "core_id": "mgba" },
	"gb": { "system": "Game Boy", "core": "gambatte_libretro", "core_id": "gambatte" },
	"gbc": { "system": "Game Boy", "core": "gambatte_libretro", "core_id": "gambatte" },
}

const ACCEPTED_EXTENSIONS: Array[String] = [
	".nes", ".unf", ".sfc", ".smc", ".gb", ".gbc", ".gba", ".zip",
]


static func normalize_ext(ext: String) -> String:
	return ext.strip_edges().trim_prefix(".").to_lower()


static func classify_extension(ext: String) -> Dictionary:
	return EXT_TABLE.get(normalize_ext(ext), {})


static func system_for_extension(ext: String) -> String:
	return str(classify_extension(ext).get("system", ""))


static func core_for_extension(ext: String) -> String:
	return str(classify_extension(ext).get("core", ""))


static func is_supported_rom_name(file_name: String) -> bool:
	return EXT_TABLE.has(normalize_ext(file_name.get_extension()))


static func is_zip_name(file_name: String) -> bool:
	return file_name.get_extension().to_lower() == "zip"


static func clean_title(file_name: String) -> String:
	var base := file_name.get_file().get_basename()
	if base.ends_with(".zip"):
		base = base.get_basename()
	base = base.replace("_", " ").strip_edges()
	while base.contains("  "):
		base = base.replace("  ", " ")
	return base if not base.is_empty() else "Game"


static func archive_entry_allowed(entry_name: String) -> bool:
	var normalized := entry_name.replace("\\", "/")
	if normalized.is_empty() or normalized.ends_with("/"):
		return false
	if normalized.begins_with("__MACOSX/") or normalized.contains("/__MACOSX/"):
		return false
	var base := normalized.get_file()
	if base.is_empty() or base.begins_with("."):
		return false
	return is_supported_rom_name(base)


## Picks the first supported ROM entry sorted by name (mirrors JS).
static func pick_archive_entry(entries: Array) -> String:
	var candidates: Array[String] = []
	for raw: Variant in entries:
		var name := str(raw)
		if archive_entry_allowed(name):
			candidates.append(name)
	candidates.sort()
	return candidates[0] if not candidates.is_empty() else ""


## Validates a metadata dictionary produced by the JS bridge. Returns a clean
## copy or {} when required fields are invalid.
static func sanitize_metadata(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {}
	var item: Dictionary = raw
	var id := str(item.get("id", "")).strip_edges().to_lower()
	if id.length() != 64 or not _is_hex(id):
		return {}
	var ext := normalize_ext(str(item.get("ext", "")))
	if not EXT_TABLE.has(ext):
		return {}
	var info: Dictionary = EXT_TABLE[ext]
	var original_name := str(item.get("original_name", item.get("name", ""))).strip_edges()
	var title := str(item.get("title", "")).strip_edges()
	if title.is_empty():
		title = clean_title(original_name)
	var size := int(item.get("size", 0))
	if size < 0:
		size = 0
	return {
		"id": id,
		"title": title,
		"original_name": original_name,
		"ext": ext,
		"system": str(info["system"]),
		"core": str(info["core"]),
		"size": size,
		"added_at": int(item.get("added_at", item.get("addedAt", 0))),
		"path": "rom://" + id,
	}


static func _is_hex(text: String) -> bool:
	if text.is_empty():
		return false
	for index in text.length():
		var code := text.unicode_at(index)
		var ok := (code >= 48 and code <= 57) or (code >= 97 and code <= 102)
		if not ok:
			return false
	return true
