class_name WebBridge
extends RefCounted

## Typed GDScript wrappers around window.MimiBridge (web/mimi_bridge.js).
## Off-web every method returns a safe empty value so pure tests can
## instantiate WebHost/WebBridge without JavaScriptBridge.

var _j: Variant = null


func _init() -> void:
	_j = JsEnv.bridge()


func is_available() -> bool:
	return _j != null


# ---- basic / library ------------------------------------------------------

func ping() -> String:
	if _j == null:
		return ""
	return str(_j.ping())


func get_query_flag(flag_name: String) -> bool:
	if _j == null:
		return false
	return bool(_j.getQueryFlag(flag_name))


func list_roms_json() -> String:
	if _j == null:
		return "[]"
	return str(_j.listRoms())


func get_library_rev() -> int:
	if _j == null:
		return 0
	return int(_j.getLibraryRev())


func is_library_ready() -> bool:
	if _j == null:
		return false
	return bool(_j.isLibraryReady())


func pick_rom_files() -> String:
	if _j == null:
		return "{\"ok\":false}"
	return str(_j.pickRomFiles())


func get_import_status_json() -> String:
	if _j == null:
		return "{}"
	return str(_j.getImportStatus())


func delete_rom(rom_id: String) -> String:
	if _j == null:
		return "{\"ok\":false}"
	return str(_j.deleteRom(rom_id))


func get_rom_meta_json(rom_id: String) -> String:
	if _j == null:
		return "{}"
	return str(_j.getRomMeta(rom_id))


func get_total_rom_bytes() -> int:
	if _j == null:
		return 0
	return int(_j.getTotalRomBytes())


func refresh_library() -> void:
	if _j != null:
		_j.refreshLibrary()


func get_storage_estimate_json() -> String:
	if _j == null:
		return "{}"
	return str(_j.getStorageEstimate())


func request_persist() -> void:
	if _j != null:
		_j.requestPersist()


# ---- debug / test hooks ---------------------------------------------------

func set_debug_state(json: String) -> void:
	if _j != null:
		_j.setDebugState(json)


func get_debug_state_json() -> String:
	if _j == null:
		return "{}"
	return str(_j.getDebugState())


func get_js_metrics_json() -> String:
	if _j == null:
		return "{}"
	return str(_j.getJsMetrics())


func write_sram_base64(b64: String) -> void:
	if _j != null:
		_j.writeSramBase64(b64)


func read_sram_base64(request_id: int) -> bool:
	if _j == null:
		return false
	return int(_j.readSramBase64(request_id)) == 1


func take_sram_read_json(request_id: int) -> String:
	if _j == null:
		return "{\"ready\":false,\"dataB64\":\"\"}"
	return str(_j.takeSramRead(request_id))


# ---- browser services -----------------------------------------------------

func get_visibility_seq() -> int:
	if _j == null:
		return 0
	return int(_j.getVisibilitySeq())


func is_hidden() -> bool:
	if _j == null:
		return false
	return int(_j.isHidden()) == 1


func set_wake_lock(on: bool) -> void:
	if _j != null:
		_j.setWakeLock(on)


func set_back_guard(on: bool) -> void:
	if _j != null:
		_j.setBackGuard(on)


func take_back_request() -> bool:
	if _j == null:
		return false
	return int(_j.takeBackRequest()) == 1


func take_hidden_pause() -> bool:
	if _j == null:
		return false
	return int(_j.takeHiddenPause()) == 1


func vibrate(ms: int) -> bool:
	if _j == null:
		return false
	return int(_j.vibrate(ms)) == 1


func get_safe_area_json() -> String:
	if _j == null:
		return "{\"left\":0,\"top\":0,\"right\":0,\"bottom\":0}"
	return str(_j.getSafeArea())


func can_install() -> bool:
	if _j == null:
		return false
	return int(_j.canInstall()) == 1


func prompt_install() -> String:
	if _j == null:
		return "{\"ok\":false}"
	return str(_j.promptInstall())


func is_standalone() -> bool:
	if _j == null:
		return false
	return int(_j.isStandalone()) == 1


func was_installed() -> bool:
	if _j == null:
		return false
	return int(_j.wasInstalled()) == 1


func is_audio_unlocked() -> bool:
	if _j == null:
		return false
	return int(_j.isAudioUnlocked()) == 1


func set_audio_latency_mode(mode: String) -> String:
	if _j == null:
		return "sync"
	return str(_j.setAudioLatencyMode(mode))


# ---- session --------------------------------------------------------------

func start_session(args_json: String) -> String:
	if _j == null:
		return "{\"ok\":false,\"error\":\"web_bridge_unavailable\"}"
	return str(_j.startSession(args_json))


func stop_session() -> void:
	if _j != null:
		_j.stopSession()


func session_command(cmd_json: String) -> String:
	if _j == null:
		return "{\"ok\":false,\"error\":\"web_bridge_unavailable\"}"
	return str(_j.sessionCommand(cmd_json))


func input_button(port: int, button: int, pressed: bool) -> void:
	if _j != null:
		_j.inputButton(port, button, pressed)


func input_axis(port: int, stick: int, axis: int, value: int) -> void:
	if _j != null:
		_j.inputAxis(port, stick, axis, value)


func get_session_state_json() -> String:
	if _j == null:
		return "{}"
	return str(_j.getSessionState())


func get_frame_meta_json() -> String:
	if _j == null:
		return "{\"available\":false}"
	return str(_j.getFrameMeta())


func take_frame_buffer() -> Variant:
	if _j == null:
		return null
	return _j.takeFrameBuffer()


func take_audio(max_frames: int) -> Variant:
	if _j == null:
		return null
	return _j.takeAudio(max_frames)


func state_result_info_json(op_id: int) -> String:
	if _j == null:
		return "{\"ready\":false}"
	return str(_j.stateResultInfo(op_id))


func take_state_buffer(op_id: int) -> Variant:
	if _j == null:
		return null
	return _j.takeStateBuffer(op_id)


func drop_state_result(op_id: int) -> void:
	if _j != null:
		_j.dropStateResult(op_id)


func thumb_info_json(frame: int) -> String:
	if _j == null:
		return "{\"cached\":false}"
	return str(_j.thumbInfo(frame))


func take_thumb_buffer(frame: int) -> Variant:
	if _j == null:
		return null
	return _j.takeThumbBuffer(frame)


func thumb_request(frame: int) -> void:
	if _j != null:
		_j.thumbRequest(frame)


func poll_session_events_json() -> String:
	if _j == null:
		return "{\"messages\":[],\"logs\":[],\"errors\":[]}"
	return str(_j.pollSessionEvents())


func sram_pending_info_json() -> String:
	if _j == null:
		return "{\"available\":false,\"bytes\":0}"
	return str(_j.sramPendingInfo())


func take_sram_buffer() -> Variant:
	if _j == null:
		return null
	return _j.takeSramBuffer()


func rtc_pending_info_json() -> String:
	if _j == null:
		return "{\"available\":false,\"bytes\":0}"
	return str(_j.rtcPendingInfo())


func take_rtc_buffer() -> Variant:
	if _j == null:
		return null
	return _j.takeRtcBuffer()


# ---- save backups ---------------------------------------------------------

func backup_export_begin() -> bool:
	if _j == null:
		return false
	return int(_j.backupExportBegin()) == 1


func backup_export_add_b64(name: String, b64: String) -> bool:
	if _j == null:
		return false
	return int(_j.backupExportAddB64(name, b64)) == 1


func backup_export_finish(filename: String) -> String:
	if _j == null:
		return "{\"ok\":false,\"error\":\"web_bridge_unavailable\"}"
	return str(_j.backupExportFinish(filename))


func backup_export_status_json() -> String:
	if _j == null:
		return "{\"active\":false}"
	return str(_j.backupExportStatus())


func pick_backup_file() -> String:
	if _j == null:
		return "{\"ok\":false,\"error\":\"web_bridge_unavailable\"}"
	return str(_j.pickBackupFile())


func backup_import_status_json() -> String:
	if _j == null:
		return "{\"busy\":false,\"ready\":false,\"ok\":false,\"error\":\"web_bridge_unavailable\"}"
	return str(_j.backupImportStatus())


func take_backup_file(path: String) -> Variant:
	if _j == null:
		return null
	return _j.backupImportTakeFile(path)


func backup_import_discard() -> void:
	if _j != null:
		_j.backupImportDiscard()


# ---- cheat file picker (.cht) ---------------------------------------------

func pick_cheat_file() -> String:
	if _j == null:
		return "{\"ok\":false,\"error\":\"web_bridge_unavailable\"}"
	return str(_j.pickCheatFile())


func cheat_import_status_json() -> String:
	if _j == null:
		return "{\"busy\":false,\"ready\":false,\"ok\":false,\"error\":\"web_bridge_unavailable\"}"
	return str(_j.cheatImportStatus())


func take_cheat_text() -> String:
	if _j == null:
		return ""
	return str(_j.takeCheatText())


func cheat_import_discard() -> void:
	if _j != null:
		_j.cheatImportDiscard()


# ---- library export / import ----------------------------------------------

func library_export_finish(filename: String) -> String:
	if _j == null:
		return "{\"ok\":false,\"error\":\"web_bridge_unavailable\"}"
	return str(_j.libraryExportFinish(filename))


func library_export_status_json() -> String:
	if _j == null:
		return "{\"ready\":true,\"ok\":false,\"error\":\"web_bridge_unavailable\"}"
	return str(_j.libraryExportStatus())


func pick_library_file() -> String:
	if _j == null:
		return "{\"ok\":false,\"error\":\"web_bridge_unavailable\"}"
	return str(_j.pickLibraryFile())


func library_import_status_json() -> String:
	if _j == null:
		return "{\"busy\":false,\"ready\":true,\"ok\":false,\"error\":\"web_bridge_unavailable\"}"
	return str(_j.libraryImportStatus())


func library_import_commit() -> String:
	if _j == null:
		return "{\"ok\":false,\"error\":\"web_bridge_unavailable\"}"
	return str(_j.libraryImportCommit())


func library_import_discard() -> void:
	if _j != null:
		_j.libraryImportDiscard()


# ---- buffer helpers -------------------------------------------------------

static func buffer_to_bytes(value: Variant) -> PackedByteArray:
	if value == null:
		return PackedByteArray()
	if not JsEnv.is_web():
		return PackedByteArray()
	if JavaScriptBridge.is_js_buffer(value):
		return JavaScriptBridge.js_buffer_to_packed_byte_array(value)
	return PackedByteArray()
