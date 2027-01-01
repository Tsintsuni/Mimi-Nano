extends RefCounted

## Coordinates save backup export/import between user:// files (GDScript) and
## the browser bridge (ZIP download / file picker / pending extracted files).
## Validation and planning stay in the pure SaveBackup model; this class does
## filesystem I/O and the JS bridge hand-off.

const SaveBackup = preload("res://src/ui/models/save_backup.gd")
const StateStore = preload("res://src/ui/player/state_store.gd")
const Storage = preload("res://src/core/storage.gd")
const WebBridge = preload("res://src/web/web_bridge.gd")
const JsEnv = preload("res://src/web/js_env.gd")

const SAVES_DIR := "user://saves"

var bridge: WebBridge


func _init(p_bridge: WebBridge = null) -> void:
	bridge = p_bridge if p_bridge != null else WebBridge.new()


static func _parse_dict(text: String) -> Dictionary:
	if text.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	return parsed if parsed is Dictionary else {}


func export_all(games: Array) -> Dictionary:
	if bridge == null or not bridge.is_available():
		return { "ok": false, "error": "web_only" }
	var created := int(Time.get_unix_time_from_system())
	var specs: Array = []
	var game_entries: Array = []
	for raw_game: Variant in games:
		if not (raw_game is Dictionary):
			continue
		var game: Dictionary = raw_game
		var rom_id := str(game.get("id", ""))
		if not SaveBackup.is_valid_rom_id(rom_id):
			continue
		var path := str(game.get("path", "rom://%s" % rom_id))
		var system := str(game.get("system", ""))
		var title := str(game.get("title", "Game"))
		var store := StateStore.new(path, system, title)
		var save_disk := "%s/%s.srm" % [SAVES_DIR, rom_id]
		var save_size := 0
		if FileAccess.file_exists(save_disk):
			save_size = FileAccess.get_size(save_disk)
			if save_size > SaveBackup.MAX_BACKUP_FILE_BYTES:
				return { "ok": false, "error": "too_large" }
		var slots: Array = []
		var game_specs: Array = []
		if save_size > 0:
			game_specs.append({ "path": SaveBackup.save_path(rom_id), "source": save_disk, "size": save_size })
		var rtc_disk := "%s/%s.rtc" % [SAVES_DIR, rom_id]
		var rtc_size := 0
		if FileAccess.file_exists(rtc_disk):
			rtc_size = FileAccess.get_size(rtc_disk)
			if rtc_size > SaveBackup.MAX_BACKUP_FILE_BYTES:
				return { "ok": false, "error": "too_large" }
			if rtc_size > 0:
				game_specs.append({ "path": SaveBackup.rtc_path(rom_id), "source": rtc_disk, "size": rtc_size })
		for slot in SaveBackup.SLOT_COUNT:
			var state_disk: String = store.state_read_path(slot)
			if not FileAccess.file_exists(state_disk):
				continue
			var state_size := FileAccess.get_size(state_disk)
			if state_size <= 0:
				continue
			if state_size > SaveBackup.MAX_BACKUP_FILE_BYTES:
				return { "ok": false, "error": "too_large" }
			var meta: Dictionary = store.get_meta_entry(slot)
			var thumb_disk: String = store.thumb_read_path(slot)
			var has_thumb := FileAccess.file_exists(thumb_disk) and FileAccess.get_size(thumb_disk) > 0
			var thumb_size := FileAccess.get_size(thumb_disk) if has_thumb else 0
			if has_thumb and thumb_size > SaveBackup.MAX_BACKUP_THUMB_BYTES:
				has_thumb = false
				thumb_size = 0
			slots.append({
				"slot": slot,
				"time": maxi(0, int(meta.get("time", 0))),
				"playtime": maxi(0, int(meta.get("playtime", 0))),
				"state_size": state_size,
				"has_thumb": has_thumb,
				"thumb_size": thumb_size,
			})
			game_specs.append({
				"path": SaveBackup.state_path(rom_id, slot),
				"source": state_disk, "size": state_size,
			})
			if has_thumb:
				game_specs.append({
					"path": SaveBackup.thumb_path(rom_id, slot),
					"source": thumb_disk, "size": thumb_size,
				})
		if save_size <= 0 and slots.is_empty() and rtc_size <= 0:
			continue
		game_entries.append({
			"rom_id": rom_id,
			"title": title,
			"system": system,
			"core": str(game.get("core", "")),
			"save_size": save_size,
			"rtc_size": rtc_size,
			"slots": slots,
		})
		specs.append_array(game_specs)
	if game_entries.is_empty():
		return { "ok": false, "error": "nothing_to_export" }
	var manifest := SaveBackup.build_manifest(created, "1.0", game_entries)
	if manifest.is_empty():
		return { "ok": false, "error": "invalid_manifest" }
	if not bridge.backup_export_begin():
		return { "ok": false, "error": "export_failed" }
	var manifest_b64 := Marshalls.raw_to_base64(JSON.stringify(manifest).to_utf8_buffer())
	if not bridge.backup_export_add_b64(SaveBackup.MANIFEST_NAME, manifest_b64):
		return { "ok": false, "error": "export_failed" }
	for raw_spec: Variant in specs:
		var spec: Dictionary = raw_spec
		var source := str(spec.get("source", ""))
		var expected := int(spec.get("size", 0))
		if not FileAccess.file_exists(source) or FileAccess.get_size(source) != expected:
			return { "ok": false, "error": "read_failed" }
		var bytes := FileAccess.get_file_as_bytes(source)
		if bytes.size() != expected:
			return { "ok": false, "error": "read_failed" }
		if not bridge.backup_export_add_b64(str(spec.get("path", "")), Marshalls.raw_to_base64(bytes)):
			return { "ok": false, "error": "too_large" }
	var filename := SaveBackup.filename_for_datetime(Time.get_datetime_dict_from_system())
	var result := _parse_dict(bridge.backup_export_finish(filename))
	if not bool(result.get("ok", false)):
		result["ok"] = false
		if str(result.get("error", "")).is_empty():
			result["error"] = "download_failed"
		return result
	result["games_count"] = game_entries.size()
	return result


func pick_import() -> Dictionary:
	if bridge == null or not bridge.is_available():
		return { "ok": false, "error": "web_only" }
	var result := _parse_dict(bridge.pick_backup_file())
	if not bool(result.get("ok", false)):
		return { "ok": false, "error": str(result.get("error", "pick_failed")) }
	return result


func poll_import() -> Dictionary:
	if bridge == null or not bridge.is_available():
		return { "ready": true, "busy": false, "ok": false, "error": "web_only" }
	var status := _parse_dict(bridge.backup_import_status_json())
	if not bool(status.get("ready", false)):
		return status
	if not bool(status.get("ok", false)):
		return status
	var manifest := SaveBackup.sanitize_manifest(status.get("manifest", {}))
	if manifest.is_empty():
		status["ok"] = false
		status["error"] = "invalid_manifest"
		status["manifest"] = {}
	else:
		status["manifest"] = manifest
	return status


func discard_import() -> void:
	if bridge != null and bridge.is_available():
		bridge.backup_import_discard()


func build_plan(manifest: Dictionary, games: Array) -> Dictionary:
	var manifest_ids: Dictionary = {}
	for raw_game: Variant in manifest.get("games", []):
		if raw_game is Dictionary:
			manifest_ids[str((raw_game as Dictionary).get("rom_id", ""))] = true
	var local_state: Dictionary = {}
	for raw_game: Variant in games:
		if not (raw_game is Dictionary):
			continue
		var game: Dictionary = raw_game
		var rom_id := str(game.get("id", ""))
		if not manifest_ids.has(rom_id):
			continue
		var store := StateStore.new(str(game.get("path", "")), str(game.get("system", "")), str(game.get("title", "")))
		var save_path := "%s/%s.srm" % [SAVES_DIR, rom_id]
		var save_exists := FileAccess.file_exists(save_path) and FileAccess.get_size(save_path) > 0
		var rtc_path := "%s/%s.rtc" % [SAVES_DIR, rom_id]
		var rtc_exists := FileAccess.file_exists(rtc_path) and FileAccess.get_size(rtc_path) > 0
		var slots: Array = []
		for slot in SaveBackup.SLOT_COUNT:
			var state_path: String = store.state_read_path(slot)
			slots.append(FileAccess.file_exists(state_path) and FileAccess.get_size(state_path) > 0)
		local_state[rom_id] = { "save_exists": save_exists, "rtc_exists": rtc_exists, "slots": slots }
	return SaveBackup.build_import_plan(manifest, games, local_state)


func _take_file(archive_path: String) -> PackedByteArray:
	if bridge == null or not bridge.is_available():
		return PackedByteArray()
	var raw: Variant = bridge.take_backup_file(archive_path)
	return WebBridge.buffer_to_bytes(raw)


func apply_plan(plan: Dictionary) -> Dictionary:
	if bridge == null or not bridge.is_available():
		return { "ok": false, "error": "web_only" }
	var fetched: Array = []
	for raw_match: Variant in plan.get("matched", []):
		if not (raw_match is Dictionary):
			continue
		var match: Dictionary = raw_match
		var rom_id := str(match.get("rom_id", ""))
		var save_info: Dictionary = match.get("save", {})
		var save_bytes := PackedByteArray()
		if bool(save_info.get("present", false)):
			save_bytes = _take_file(SaveBackup.save_path(rom_id))
			if save_bytes.size() != int(save_info.get("size", -1)) or save_bytes.is_empty():
				return { "ok": false, "error": "missing_file" }
		var rtc_info: Dictionary = match.get("rtc", {})
		var rtc_bytes := PackedByteArray()
		if bool(rtc_info.get("present", false)):
			rtc_bytes = _take_file(SaveBackup.rtc_path(rom_id))
			if rtc_bytes.size() != int(rtc_info.get("size", -1)) or rtc_bytes.is_empty():
				return { "ok": false, "error": "missing_file" }
		var slot_payloads: Array = []
		for raw_slot: Variant in match.get("slots", []):
			if not (raw_slot is Dictionary):
				continue
			var slot: Dictionary = raw_slot
			var slot_index := int(slot.get("slot", -1))
			if slot_index < 0 or slot_index >= SaveBackup.SLOT_COUNT:
				return { "ok": false, "error": "invalid_manifest" }
			var state_bytes := _take_file(SaveBackup.state_path(rom_id, slot_index))
			if state_bytes.size() != int(slot.get("state_size", -1)) or state_bytes.is_empty():
				return { "ok": false, "error": "missing_file" }
			var thumb_bytes := PackedByteArray()
			if bool(slot.get("has_thumb", false)):
				thumb_bytes = _take_file(SaveBackup.thumb_path(rom_id, slot_index))
				if thumb_bytes.size() != int(slot.get("thumb_size", -1)) or thumb_bytes.is_empty():
					return { "ok": false, "error": "missing_file" }
			slot_payloads.append({ "meta": slot, "state": state_bytes, "thumb": thumb_bytes })
		fetched.append({ "match": match, "save": save_bytes, "rtc": rtc_bytes, "slots": slot_payloads })
	var games_written := 0
	var saves_written := 0
	var states_written := 0
	var rtcs_written := 0
	for raw_entry: Variant in fetched:
		var entry: Dictionary = raw_entry
		var match: Dictionary = entry.get("match", {})
		var rom_id := str(match.get("rom_id", ""))
		var save_bytes: PackedByteArray = entry.get("save", PackedByteArray())
		if not save_bytes.is_empty():
			var save_dest := "%s/%s.srm" % [SAVES_DIR, rom_id]
			if not Storage.write_bytes_atomic(save_dest, save_bytes, false):
				return { "ok": false, "error": "write_failed" }
			saves_written += 1
		var rtc_bytes: PackedByteArray = entry.get("rtc", PackedByteArray())
		if not rtc_bytes.is_empty():
			var rtc_dest := "%s/%s.rtc" % [SAVES_DIR, rom_id]
			if not Storage.write_bytes_atomic(rtc_dest, rtc_bytes, false):
				return { "ok": false, "error": "write_failed" }
			rtcs_written += 1
		var slot_payloads: Array = entry.get("slots", [])
		if not slot_payloads.is_empty():
			var store := StateStore.new(
				str(match.get("local_path", "rom://%s" % rom_id)),
				str(match.get("system", "")),
				str(match.get("title", ""))
			)
			var imported_slots: Array = []
			for raw_payload: Variant in slot_payloads:
				var payload: Dictionary = raw_payload
				var meta: Dictionary = payload.get("meta", {})
				var slot_index := int(meta.get("slot", -1))
				var state_dest: String = store.state_write_path(slot_index)
				if not Storage.write_bytes_atomic(state_dest, payload.get("state", PackedByteArray()), false):
					return { "ok": false, "error": "write_failed" }
				var thumb_write: String = store.thumb_write_path(slot_index)
				if bool(meta.get("has_thumb", false)):
					if not Storage.write_bytes_atomic(thumb_write, payload.get("thumb", PackedByteArray()), false):
						return { "ok": false, "error": "write_failed" }
				else:
					for thumb_path: String in [thumb_write, thumb_write + ".bak", store.legacy_thumb_path(slot_index)]:
						if FileAccess.file_exists(thumb_path):
							DirAccess.remove_absolute(thumb_path)
				imported_slots.append(meta)
				states_written += 1
			var existing_meta: Dictionary = store.load_meta()
			var merged_meta := SaveBackup.merge_slot_metadata(existing_meta, imported_slots)
			if not Storage.write_text_atomic(store.meta_path(), JSON.stringify(merged_meta), true):
				return { "ok": false, "error": "write_failed" }
		# Restored saves/states supersede any automatic quick-resume snapshot.
		var resume_store := StateStore.new(
			str(match.get("local_path", "rom://%s" % rom_id)),
			str(match.get("system", "")),
			str(match.get("title", ""))
		)
		resume_store.delete_resume_state()
		games_written += 1
	JsEnv.force_fs_sync()
	return {
		"ok": true,
		"games": games_written,
		"saves": saves_written,
		"states": states_written,
		"rtcs": rtcs_written,
	}
