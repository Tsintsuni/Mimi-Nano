extends RefCounted

## Library portability service: hands ZIP export/import to the JS bridge
## (which owns ROM bytes and IndexedDB) and validates the manifest through the
## pure LibraryBackup model for the confirmation preview.

const LibraryBackup = preload("res://src/ui/models/library_backup.gd")
const WebBridge = preload("res://src/web/web_bridge.gd")

var bridge: WebBridge


func _init(p_bridge: WebBridge = null) -> void:
	bridge = p_bridge if p_bridge != null else WebBridge.new()


static func _parse_dict(text: String) -> Dictionary:
	if text.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	return parsed if parsed is Dictionary else {}


## Starts building the ZIP in the bridge (async; poll_export() reports when
## the download has been triggered).
func start_export() -> Dictionary:
	if bridge == null or not bridge.is_available():
		return { "ok": false, "error": "web_only" }
	var filename := LibraryBackup.filename_for_datetime(Time.get_datetime_dict_from_system())
	var result := _parse_dict(bridge.library_export_finish(filename))
	if not bool(result.get("ok", false)):
		return { "ok": false, "error": str(result.get("error", "export_failed")) }
	return { "ok": true, "filename": filename }


func poll_export() -> Dictionary:
	if bridge == null or not bridge.is_available():
		return { "ready": true, "ok": false, "error": "web_only" }
	return _parse_dict(bridge.library_export_status_json())


func pick_import() -> Dictionary:
	if bridge == null or not bridge.is_available():
		return { "ok": false, "error": "web_only" }
	var result := _parse_dict(bridge.pick_library_file())
	if not bool(result.get("ok", false)):
		return { "ok": false, "error": str(result.get("error", "pick_failed")) }
	return result


func poll_import() -> Dictionary:
	if bridge == null or not bridge.is_available():
		return { "ready": true, "busy": false, "ok": false, "error": "web_only" }
	var status := _parse_dict(bridge.library_import_status_json())
	if bool(status.get("ready", false)) and bool(status.get("ok", false)):
		var manifest := LibraryBackup.sanitize_manifest(status.get("manifest", {}))
		if manifest.is_empty():
			status["ok"] = false
			status["error"] = "invalid_manifest"
		status["manifest"] = manifest
	return status


func discard_import() -> void:
	if bridge != null and bridge.is_available():
		bridge.library_import_discard()


func build_plan(manifest: Dictionary, local_games: Array) -> Dictionary:
	return LibraryBackup.build_plan(manifest, local_games)


## Starts writing the verified imported games into IndexedDB.
func start_commit() -> Dictionary:
	if bridge == null or not bridge.is_available():
		return { "ok": false, "error": "web_only" }
	var result := _parse_dict(bridge.library_import_commit())
	if not bool(result.get("ok", false)):
		return { "ok": false, "error": str(result.get("error", "not_ready")) }
	return { "ok": true, "started": true }


func poll_commit() -> Dictionary:
	if bridge == null or not bridge.is_available():
		return { "done": true, "ok": false, "error": "web_only", "added": 0, "skippedDuplicates": 0 }
	var status := _parse_dict(bridge.library_import_status_json())
	var commit: Variant = status.get("commit", {})
	if commit is Dictionary:
		return commit
	return { "done": true, "ok": false, "error": "invalid_status", "added": 0, "skippedDuplicates": 0 }
