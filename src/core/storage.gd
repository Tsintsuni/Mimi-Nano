extends RefCounted

## Shared crash-recoverable file replacement for user data, caches and config.
## Works with res:// / user:// paths directly (web IDBFS uses user://), writes
## `<path>.tmp`, verifies it, optionally copies the old file to `<path>.bak`,
## then renames the temp file over the destination.

static var fail_next_write := false


static func write_bytes_atomic(path: String, bytes: PackedByteArray, keep_backup: bool = true) -> bool:
	if fail_next_write:
		fail_next_write = false
		push_warning("MimiStorage: injected write failure for %s." % path)
		return false
	var base_dir := path.get_base_dir()
	if not base_dir.is_empty():
		DirAccess.make_dir_recursive_absolute(base_dir)
	var temp := path + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		push_warning("MimiStorage: cannot open %s (error %d)." % [temp, FileAccess.get_open_error()])
		return false
	file.store_buffer(bytes)
	file.flush()
	file.close()
	if not FileAccess.file_exists(temp) or FileAccess.get_file_as_bytes(temp).size() != bytes.size():
		_remove_if_exists(temp)
		push_warning("MimiStorage: temp verification failed for %s." % path)
		return false
	var backup := path + ".bak"
	if keep_backup and FileAccess.file_exists(path):
		DirAccess.copy_absolute(path, backup)
	var had_target := FileAccess.file_exists(path)
	if had_target:
		var remove_err := DirAccess.remove_absolute(path)
		if remove_err != OK:
			_remove_if_exists(temp)
			push_warning("MimiStorage: cannot replace %s (error %d)." % [path, remove_err])
			return false
	var rename_err := DirAccess.rename_absolute(temp, path)
	if rename_err != OK:
		_remove_if_exists(temp)
		if had_target and FileAccess.file_exists(backup):
			DirAccess.rename_absolute(backup, path)
		push_warning("MimiStorage: rename failed for %s (error %d)." % [path, rename_err])
		return false
	return true


static func write_text_atomic(path: String, text: String, keep_backup: bool = true) -> bool:
	return write_bytes_atomic(path, text.to_utf8_buffer(), keep_backup)


static func copy_file_atomic(source_path: String, destination_path: String, keep_backup: bool = true) -> bool:
	if fail_next_write:
		fail_next_write = false
		push_warning("MimiStorage: injected copy failure for %s." % destination_path)
		return false
	if not FileAccess.file_exists(source_path):
		return false
	var bytes := FileAccess.get_file_as_bytes(source_path)
	return write_bytes_atomic(destination_path, bytes, keep_backup)


static func read_bytes(path: String, fallback_backup: bool = true) -> PackedByteArray:
	if FileAccess.file_exists(path):
		var bytes := FileAccess.get_file_as_bytes(path)
		if not bytes.is_empty() or FileAccess.get_size(path) == 0:
			return bytes
	if fallback_backup and FileAccess.file_exists(path + ".bak"):
		return FileAccess.get_file_as_bytes(path + ".bak")
	return PackedByteArray()


static func read_text(path: String, fallback_backup: bool = true) -> String:
	if FileAccess.file_exists(path):
		var text := FileAccess.get_file_as_string(path)
		if not text.is_empty():
			return text
	if fallback_backup and FileAccess.file_exists(path + ".bak"):
		return FileAccess.get_file_as_string(path + ".bak")
	return ""


static func read_json(path: String, fallback_backup: bool = true) -> Variant:
	for candidate in [path, path + ".bak"]:
		if not fallback_backup and candidate != path:
			continue
		if not FileAccess.file_exists(candidate):
			continue
		var text := FileAccess.get_file_as_string(candidate)
		if text.strip_edges().is_empty():
			continue
		var parsed: Variant = JSON.parse_string(text)
		if parsed != null:
			return parsed
	return null


static func _remove_if_exists(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
