extends RefCounted

## Save-slot storage and metadata. New saves use a collision-safe key derived
## from the system + normalized ROM path, while reads/deletes still find the
## legacy `<stem>.stateN` files written by earlier Mimi versions.

const STATE_DIR := "user://states"
const Storage = preload("res://src/core/storage.gd")
const SLOT_COUNT := 4
const THUMB_SIZE := Vector2i(80, 45)

var stem := ""
var system_name := ""
var rom_path := ""
var key := ""


func _init(p_rom_path: String = "", p_system: String = "", p_stem: String = "") -> void:
	rom_path = p_rom_path
	system_name = p_system
	stem = p_stem if not p_stem.is_empty() else p_rom_path.get_file().get_basename()
	key = _build_key()


func legacy_state_path(slot: int) -> String:
	return "%s/%s.state%d" % [STATE_DIR, stem, slot]


func legacy_thumb_path(slot: int) -> String:
	return legacy_state_path(slot) + ".png"


func legacy_meta_path() -> String:
	return "%s/%s.meta.json" % [STATE_DIR, stem]


func state_write_path(slot: int) -> String:
	return "%s/%s.state%d" % [STATE_DIR, key, slot]


func thumb_write_path(slot: int) -> String:
	return state_write_path(slot) + ".png"


func state_read_path(slot: int) -> String:
	var modern := state_write_path(slot)
	if FileAccess.file_exists(modern):
		return modern
	var legacy := legacy_state_path(slot)
	if FileAccess.file_exists(legacy):
		return legacy
	return modern


func thumb_read_path(slot: int) -> String:
	var modern := thumb_write_path(slot)
	if FileAccess.file_exists(modern):
		return modern
	var legacy := legacy_thumb_path(slot)
	if FileAccess.file_exists(legacy):
		return legacy
	return modern


func meta_path() -> String:
	return "%s/%s.meta.json" % [STATE_DIR, key]


## Quick-resume snapshot (outside the 4 user-visible slots so the gallery and
## save backups never mix it with manual saves).
func resume_state_path() -> String:
	return "%s/%s.resume.state" % [STATE_DIR, key]


func resume_meta_path() -> String:
	return "%s/%s.resume.json" % [STATE_DIR, key]


func has_resume_state() -> bool:
	var state_path := resume_state_path()
	return (
		FileAccess.file_exists(state_path)
		and FileAccess.get_size(state_path) > 0
		and FileAccess.file_exists(resume_meta_path())
	)


func load_resume_meta() -> Dictionary:
	return _read_json_dict(resume_meta_path())


func write_resume_meta(entry: Dictionary) -> bool:
	DirAccess.make_dir_recursive_absolute(STATE_DIR)
	return _write_json_dict(resume_meta_path(), entry)


func delete_resume_state() -> void:
	_remove_if_exists(resume_state_path())
	_remove_if_exists(resume_state_path() + ".bak")
	_remove_if_exists(resume_meta_path())
	_remove_if_exists(resume_meta_path() + ".bak")
	Config.flush_web_fs()


func has_slot(slot: int) -> bool:
	return FileAccess.file_exists(state_write_path(slot)) or FileAccess.file_exists(state_write_path(slot) + ".bak") or FileAccess.file_exists(legacy_state_path(slot))


func get_meta_entry(slot: int) -> Dictionary:
	var all := load_meta()
	var entry: Variant = all.get(str(slot), {})
	return entry if entry is Dictionary else {}


## Legacy metadata is merged first and the current key's metadata overlays
## it, so slots written by an older Mimi version stay described until they
## are saved again with the new key.
func load_meta() -> Dictionary:
	var merged: Dictionary = {}
	if FileAccess.file_exists(legacy_meta_path()):
		merged = _read_json_dict(legacy_meta_path())
	if FileAccess.file_exists(meta_path()):
		var modern := _read_json_dict(meta_path())
		for key: Variant in modern:
			merged[key] = modern[key]
	return merged


func save_meta_entry(slot: int, entry: Dictionary) -> void:
	var all: Dictionary = _read_json_dict(meta_path())
	all[str(slot)] = entry
	DirAccess.make_dir_recursive_absolute(STATE_DIR)
	_write_json_dict(meta_path(), all)


func delete_slot(slot: int) -> void:
	for path in [
		state_write_path(slot), thumb_write_path(slot),
		legacy_state_path(slot), legacy_thumb_path(slot),
	]:
		_remove_if_exists(path)
	var modern_meta := meta_path()
	if FileAccess.file_exists(modern_meta):
		var all := _read_json_dict(modern_meta)
		if all.has(str(slot)):
			all.erase(str(slot))
			_write_json_dict(modern_meta, all)
	var legacy_meta := legacy_meta_path()
	if FileAccess.file_exists(legacy_meta):
		var legacy_all := _read_json_dict(legacy_meta)
		if legacy_all.has(str(slot)):
			legacy_all.erase(str(slot))
			_write_json_dict(legacy_meta, legacy_all)


func format_meta(entry: Dictionary) -> String:
	if entry.is_empty():
		return Locale.t("player.saved")
	var stamp := int(entry.get("time", 0))
	if stamp <= 0:
		return Locale.t("player.saved")
	var text := Time.get_datetime_string_from_unix_time(stamp, true)
	# "YYYY-MM-DD HH:MM:SS" -> "MM-DD HH:MM"
	if text.length() >= 16:
		text = text.substr(5, 11)
	var play := int(entry.get("playtime", 0))
	return Locale.t("player.played", [text, play / 60, play % 60])


func _build_key() -> String:
	var normalized := rom_path.replace("\\", "/").to_lower()
	var digest := ("%s|%s" % [system_name, normalized]).sha256_text().substr(0, 8)
	var safe := sanitize_stem(stem)
	return "%s-%s" % [safe, digest]


static func sanitize_stem(raw: String) -> String:
	var out := ""
	for index in raw.length():
		var ch := raw.substr(index, 1)
		var code := ch.unicode_at(0)
		if (code >= 48 and code <= 57) or (code >= 65 and code <= 90) or (code >= 97 and code <= 122):
			out += ch
		elif ch in [" ", "_", "-", ".", "(", ")", "'", ",", "&", "+"]:
			out += ch
		else:
			out += "_"
	out = out.strip_edges().trim_suffix(".").strip_edges()
	if out.is_empty():
		out = "game"
	if out.length() > 80:
		out = out.substr(0, 80).strip_edges()
	return out


func _read_json_dict(path: String) -> Dictionary:
	var parsed: Variant = Storage.read_json(path, true)
	return parsed if parsed is Dictionary else {}


func _write_json_dict(path: String, value: Dictionary) -> bool:
	if not Storage.write_text_atomic(path, JSON.stringify(value), true):
		push_warning("StateStore: cannot write %s." % path)
		return false
	Config.flush_web_fs()
	return true


func _remove_if_exists(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
