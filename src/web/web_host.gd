class_name WebHost
extends RefCounted

## Web replacement for Mimi's native LibretroHost. Mimics the subset of the
## LibretroHost API used by SessionBridge/Player/SaveGallery/RewindCarousel/
## CoreOptionsPanel. All real emulation happens in a Web Worker (mimi_worker.js)
## behind window.MimiBridge (web/mimi_bridge.js); this class only exchanges
## small JSON messages and buffer views. Off-web every method fails safely.

const Storage = preload("res://src/core/storage.gd")

## Maps a logical catalog core base name / module id to the Emscripten module id.
## (Single table until CoreCatalog.core_id() replaces this body in Phase 3.5.)
const CORE_MODULE_IDS := {
	"nestopia_libretro": "nestopia",
	"nestopia": "nestopia",
	"snes9x_libretro": "snes9x",
	"snes9x": "snes9x",
	"mgba_libretro": "mgba",
	"mgba": "mgba",
	"gambatte_libretro": "gambatte",
	"gambatte": "gambatte",
}

const SRAM_DIR := "user://saves"

## libretro joypad button ids (same values as libretro.h RETRO_DEVICE_ID_JOYPAD_*).
const RETRO_JOYPAD_B := 0
const RETRO_JOYPAD_Y := 1
const RETRO_JOYPAD_SELECT := 2
const RETRO_JOYPAD_START := 3
const RETRO_JOYPAD_UP := 4
const RETRO_JOYPAD_DOWN := 5
const RETRO_JOYPAD_LEFT := 6
const RETRO_JOYPAD_RIGHT := 7
const RETRO_JOYPAD_A := 8
const RETRO_JOYPAD_X := 9
const RETRO_JOYPAD_L := 10
const RETRO_JOYPAD_R := 11
const RETRO_JOYPAD_L2 := 12
const RETRO_JOYPAD_R2 := 13
const RETRO_JOYPAD_L3 := 14
const RETRO_JOYPAD_R3 := 15
const RETRO_JOYPAD_MASK := 256

var _bridge: WebBridge


# ---- config buffered before start -----------------------------------------

var _preferred_hw: String = "auto"
var _target_refresh_rate: float = 60.0
var _locale: String = "en"
var _rewind_enabled: bool = true
var _rewind_budget: int = 32 * 1024 * 1024
var _rewind_interval: int = 30
var _options: Dictionary = {} # user overrides set before/after start
var _cheat_codes: PackedStringArray = PackedStringArray() # enabled codes, sent live


# ---- session state ---------------------------------------------------------

var _session_live: bool = false
var _core_path: String = ""
var _core_id: String = ""
var _game_id: String = ""
var _startup_state: int = 0
var _startup_error: String = ""
var _running: bool = false
var _paused: bool = false
var _fast_forward: bool = false
var _last_error: String = ""
var _sample_rate: int = 0
var _fps: float = 60.0
var _capabilities: Dictionary = {"saveStates": false, "rewind": false, "cheats": false, "diskControl": false}
var _core_info: Dictionary = {"name": "", "version": ""}
var _option_defs: Array = []
var _geometry: Dictionary = {
	"base_width": 0, "base_height": 0, "max_width": 0, "max_height": 0,
	"aspect_ratio": 0.0, "revision": 0,
}
var _geometry_rev: int = 0

var _texture: ImageTexture
var _texture_size: Vector2i = Vector2i.ZERO
var _frame_width: int = 0
var _frame_height: int = 0
var _frames_presented: int = 0
var _last_frame_serial: int = 0
var _flash_metric: Dictionary = {"frame": -1, "mean_luma": 0.0, "bright_area": 0.0, "red_area": 0.0}

var _messages: PackedStringArray = PackedStringArray()
var _logs: PackedStringArray = PackedStringArray()

var _rewind_entries: Array = []
var _rewind_total_bytes: int = 0
var _rewind_thumb_cache: Dictionary = {} # frame -> {width, height, data}
var _rewind_thumb_inflight: Dictionary = {} # frame -> true

var _next_op_id: int = 1
var _pending_state_ops: Dictionary = {} # id -> {kind, path/index}
var _queued_loads: Dictionary = {} # path -> true (load queued behind a pending save)

var _audio_pushed_frames: int = 0
var _audio_dropped_frames: int = 0
var _audio_queued_frames: int = 0
var _audio_played_frames: int = 0
var _audio_mode: String = ""
var _audio_pipeline_ms: int = 0
var _audio_under_runs: int = 0
var _rewind_held: bool = false

var _input_buttons: Dictionary = {} # port*16+button -> bool

## Runtime files written during play (SRAM, RTC) are flushed to IDBFS at most
## once every few seconds instead of on every change, to keep phone storage
## writes and battery use low. Session exit flushes immediately.
const FS_SYNC_MIN_INTERVAL_MS := 5000
var _last_fs_sync_ms: int = 0
var _fs_sync_pending: bool = false


func _init() -> void:
	_bridge = WebBridge.new()


static func module_id_for_core(core_path: String) -> String:
	var key := core_path.get_file() if (core_path.contains("/") or core_path.contains("\\")) else core_path
	if key.ends_with(".dll") or key.ends_with(".so") or key.ends_with(".js"):
		key = key.get_basename()
	return str(CORE_MODULE_IDS.get(key, ""))


# ---- lifecycle / config ----------------------------------------------------

func set_preferred_hw_render(backend: String) -> void:
	_preferred_hw = backend


func get_preferred_hw_render() -> String:
	return _preferred_hw


func set_target_refresh_rate(hz: float) -> void:
	_target_refresh_rate = hz if hz > 1.0 else 60.0


func get_target_refresh_rate() -> float:
	return _target_refresh_rate


func set_ui_language(locale: String) -> void:
	_locale = locale


func get_ui_language() -> String:
	return _locale


func set_rewind_enabled(enabled: bool) -> void:
	_rewind_enabled = enabled
	if _session_live:
		_send_command({"type": "rewind_config", "enabled": _rewind_enabled, "budgetBytes": _rewind_budget, "intervalFrames": _rewind_interval})


func is_rewind_enabled() -> bool:
	return _rewind_enabled


func set_rewind_budget_bytes(bytes: int) -> void:
	_rewind_budget = maxi(bytes, 256 * 1024)
	if _session_live:
		_send_command({"type": "rewind_config", "enabled": _rewind_enabled, "budgetBytes": _rewind_budget, "intervalFrames": _rewind_interval})


func get_rewind_budget_bytes() -> int:
	return _rewind_budget


func set_rewind_interval_frames(frames: int) -> void:
	_rewind_interval = maxi(frames, 1)
	if _session_live:
		_send_command({"type": "rewind_config", "enabled": _rewind_enabled, "budgetBytes": _rewind_budget, "intervalFrames": _rewind_interval})


func get_rewind_interval_frames() -> int:
	return _rewind_interval


func _sram_path(game_id: String) -> String:
	return "%s/%s.srm" % [SRAM_DIR, game_id]


func _rtc_path(game_id: String) -> String:
	return "%s/%s.rtc" % [SRAM_DIR, game_id]


func _flush_fs_sync(force: bool = false) -> void:
	if not _fs_sync_pending:
		return
	var now := Time.get_ticks_msec()
	if not force and _last_fs_sync_ms > 0 and now - _last_fs_sync_ms < FS_SYNC_MIN_INTERVAL_MS:
		return
	JsEnv.force_fs_sync()
	_last_fs_sync_ms = now
	_fs_sync_pending = false


func _write_saved_bytes(path: String, bytes: PackedByteArray) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if not Storage.write_bytes_atomic(path, bytes, false):
		return false
	_fs_sync_pending = true
	_flush_fs_sync(false)
	return true


func start_session(core_path: String, rom_path: String, content_key: String = "") -> int:
	if not _bridge.is_available():
		_startup_state = 2
		_startup_error = "web_bridge_unavailable"
		return ERR_UNAVAILABLE
	var module_id := module_id_for_core(core_path)
	if module_id.is_empty():
		_startup_state = 2
		_startup_error = "unknown_core"
		return ERR_INVALID_PARAMETER
	var game_id := content_key
	if game_id.is_empty():
		if rom_path.begins_with("rom://"):
			game_id = rom_path.substr("rom://".length())
		else:
			game_id = rom_path
	if game_id.is_empty():
		_startup_state = 2
		_startup_error = "missing_rom_id"
		return ERR_INVALID_PARAMETER
	_reset_session_fields()
	_session_live = true
	_core_path = core_path
	_core_id = module_id
	_game_id = game_id
	var meta: Dictionary = _parse_dict(_bridge.get_rom_meta_json(game_id))
	var ext := str(meta.get("ext", ""))
	var rom_name := str(meta.get("name", rom_path.get_file()))
	var sram_b64 := ""
	var sram_path := _sram_path(game_id)
	if FileAccess.file_exists(sram_path):
		var sram_bytes := FileAccess.get_file_as_bytes(sram_path)
		if not sram_bytes.is_empty():
			sram_b64 = Marshalls.raw_to_base64(sram_bytes)
	var rtc_b64 := ""
	var rtc_path := _rtc_path(game_id)
	if FileAccess.file_exists(rtc_path):
		var rtc_bytes := FileAccess.get_file_as_bytes(rtc_path)
		if not rtc_bytes.is_empty():
			rtc_b64 = Marshalls.raw_to_base64(rtc_bytes)
	var args := {
		"core": module_id,
		"romId": game_id,
		"romName": rom_name,
		"romExt": ext,
		"locale": _locale,
		"options": _options.duplicate(true),
		"cheats": Array(_cheat_codes),
		"sramB64": sram_b64,
		"rtcB64": rtc_b64,
		"rewind": {
			"enabled": _rewind_enabled,
			"budgetBytes": _rewind_budget,
			"intervalFrames": _rewind_interval,
		},
	}
	var result: Dictionary = _parse_dict(_bridge.start_session(JSON.stringify(args)))
	if not bool(result.get("ok", false)):
		_session_live = false
		_startup_state = 2
		_startup_error = str(result.get("error", "start_failed"))
		return FAILED
	return OK


func _reset_session_fields() -> void:
	_startup_state = 0
	_startup_error = ""
	_running = false
	_paused = false
	_fast_forward = false
	_last_error = ""
	_sample_rate = 0
	_fps = 60.0
	_capabilities = {"saveStates": false, "rewind": false, "cheats": false, "diskControl": false}
	_core_info = {"name": "", "version": ""}
	_option_defs = []
	_geometry = {"base_width": 0, "base_height": 0, "max_width": 0, "max_height": 0, "aspect_ratio": 0.0, "revision": 0}
	_geometry_rev = 0
	_texture = null
	_texture_size = Vector2i.ZERO
	_frame_width = 0
	_frame_height = 0
	_frames_presented = 0
	_last_frame_serial = 0
	_flash_metric = {"frame": -1, "mean_luma": 0.0, "bright_area": 0.0, "red_area": 0.0}
	_messages = PackedStringArray()
	_logs = PackedStringArray()
	_rewind_entries = []
	_rewind_total_bytes = 0
	_rewind_thumb_cache.clear()
	_rewind_thumb_inflight.clear()
	_next_op_id = 1
	_pending_state_ops.clear()
	_queued_loads.clear()
	_audio_pushed_frames = 0
	_audio_dropped_frames = 0
	_audio_queued_frames = 0
	_audio_played_frames = 0
	_audio_mode = ""
	_audio_pipeline_ms = 0
	_audio_under_runs = 0
	_rewind_held = false
	_input_buttons.clear()
	_fs_sync_pending = false


func stop_session() -> void:
	if _bridge.is_available():
		_poll_sram()
		_poll_rtc()
	_flush_fs_sync(true)
	if _bridge.is_available():
		_bridge.stop_session()
	_session_live = false
	_running = false
	_paused = false
	_fast_forward = false
	_startup_state = 0
	_startup_error = ""
	_audio_played_frames = 0
	_audio_mode = ""
	_audio_pipeline_ms = 0
	_audio_under_runs = 0
	_rewind_held = false
	_cheat_codes = PackedStringArray()
	_pending_state_ops.clear()
	_rewind_entries = []
	_rewind_total_bytes = 0
	_rewind_thumb_cache.clear()
	_rewind_thumb_inflight.clear()
	_texture = null
	_texture_size = Vector2i.ZERO
	_frame_width = 0
	_frame_height = 0
	_flash_metric = {"frame": -1, "mean_luma": 0.0, "bright_area": 0.0, "red_area": 0.0}


func is_running() -> bool:
	return _running and _startup_state == 1


func is_paused() -> bool:
	return _paused


func set_paused(paused: bool) -> void:
	if paused and _rewind_held:
		stop_rewind()
	_paused = paused
	if _session_live:
		_send_command({"type": "set_paused", "paused": paused})


func reset() -> void:
	if _session_live:
		_send_command({"type": "reset"})


func set_fast_forward(enabled: bool) -> void:
	if enabled and _rewind_held:
		stop_rewind()
	_fast_forward = enabled
	if _session_live:
		_send_command({"type": "set_fast_forward", "enabled": enabled})


func is_fast_forward() -> bool:
	return _fast_forward


func get_startup_status() -> Dictionary:
	if not _session_live:
		return {"state": 2 if not _startup_error.is_empty() else 0, "error": _startup_error}
	_poll_events()
	_apply_session_state(_parse_dict(_bridge.get_session_state_json()))
	return {"state": _startup_state, "error": _startup_error}


func get_core_info() -> Dictionary:
	return _core_info.duplicate()


func get_capabilities() -> Dictionary:
	return _capabilities.duplicate()


func get_status() -> Dictionary:
	if _session_live:
		_poll_async()
	return {
		"running": is_running(),
		"paused": _paused,
		"fast_forward": _fast_forward,
		"frame_rate": _fps,
		"capabilities": _capabilities_for_ui(),
		"geometry": get_video_geometry(),
		"sample_rate": _sample_rate,
		"width": _frame_width,
		"height": _frame_height,
		"frames": _frames_presented,
		"fps": _fps,
		"audio_buffered_frames": _audio_queued_frames,
		"audio_dropped_frames": _audio_dropped_frames,
		"audio_pushed_frames": _audio_pushed_frames,
		"audio_played_frames": _audio_played_frames,
		"audio_mode": _audio_mode,
		"audio_pipeline_ms": _audio_pipeline_ms,
		"audio_underruns": _audio_under_runs,
		"rewind_entries": _rewind_entries.size(),
		"rewind_held": _rewind_held,
		"rewind_total_bytes": _rewind_total_bytes,
		"rewind_checkpoint_only": false,
		"pending_ops": _pending_state_ops.size(),
		"last_error": _last_error,
	}


func _capabilities_for_ui() -> Dictionary:
	return {
		"save_states": bool(_capabilities.get("saveStates", true)),
		"rewind": bool(_capabilities.get("rewind", _rewind_enabled)) and _rewind_enabled,
		"cheats": bool(_capabilities.get("cheats", false)) if _session_live else true,
		"disk_control": false,
		"fast_forward": true,
	}


# ---- video / audio ---------------------------------------------------------

func poll_video() -> Texture2D:
	if not _bridge.is_available() or not _session_live:
		return null
	var meta: Dictionary = _parse_dict(_bridge.get_frame_meta_json())
	if not bool(meta.get("available", false)):
		return null
	var raw: Variant = _bridge.take_frame_buffer()
	var bytes := WebBridge.buffer_to_bytes(raw)
	var w := int(meta.get("width", 0))
	var h := int(meta.get("height", 0))
	if w <= 0 or h <= 0 or bytes.size() < w * h * 4:
		return null
	var image := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, bytes)
	if _texture == null or _texture_size != Vector2i(w, h):
		_texture = ImageTexture.create_from_image(image)
		_texture_size = Vector2i(w, h)
	else:
		_texture.update(image)
	_frame_width = w
	_frame_height = h
	_frames_presented += 1
	_last_frame_serial = int(meta.get("serial", 0))
	var flash: Variant = meta.get("flash", null)
	if flash is Dictionary:
		var f: Dictionary = flash
		var frame_no := int(f.get("frame", -1))
		if frame_no >= 0:
			_flash_metric = {
				"frame": frame_no,
				"mean_luma": clampf(float(f.get("mean_luma", 0.0)), 0.0, 1.0),
				"bright_area": clampf(float(f.get("bright_area", 0.0)), 0.0, 1.0),
				"red_area": clampf(float(f.get("red_area", 0.0)), 0.0, 1.0),
			}
	return _texture


func get_video_size() -> Vector2i:
	return Vector2i(_frame_width, _frame_height)


func get_video_geometry() -> Dictionary:
	return _geometry.duplicate()


## True when the JS bridge streams core audio straight into Web Audio
## (AudioBufferSourceNode scheduling). In that mode GDScript must not build an
## AudioStreamGenerator; it reads consumed frames from get_audio_played_frames().
func uses_web_audio() -> bool:
	return _audio_mode == "web_audio"


func get_audio_played_frames() -> int:
	return _audio_played_frames


func pull_audio(max_frames: int) -> PackedVector2Array:
	if _audio_mode == "web_audio":
		return PackedVector2Array()
	if not _bridge.is_available() or not _session_live or max_frames <= 0:
		return PackedVector2Array()
	var raw: Variant = _bridge.take_audio(max_frames)
	var bytes := WebBridge.buffer_to_bytes(raw)
	var count := bytes.size() / 4
	if count <= 0:
		return PackedVector2Array()
	var out := PackedVector2Array()
	out.resize(count)
	for i in count:
		var l := float(bytes.decode_s16(i * 4)) / 32768.0
		var r := float(bytes.decode_s16(i * 4 + 2)) / 32768.0
		out[i] = Vector2(l, r)
	return out


func get_audio_sample_rate() -> int:
	return _sample_rate


func get_audio_pushed_frames() -> int:
	return _audio_pushed_frames


func get_dropped_audio_frames() -> int:
	return _audio_dropped_frames


func get_audio_dropped_frames() -> int:
	return _audio_dropped_frames


# ---- input -----------------------------------------------------------------

func set_input_button(port: int, button: int, pressed: bool) -> void:
	_input_buttons[port * 16 + button] = pressed
	if _session_live and _bridge.is_available():
		_bridge.input_button(port, button, pressed)


func get_input_button(port: int, button: int) -> bool:
	return bool(_input_buttons.get(port * 16 + button, false))


func set_input_axis(port: int, stick: int, axis: int, value: int) -> void:
	if _session_live and _bridge.is_available():
		_bridge.input_axis(port, stick, axis, value)


func set_input_pointer(_port: int, _slot: int, _active: bool, _x: int, _y: int) -> void:
	pass


func clear_input_pointers(_port: int = 0) -> void:
	pass


func clear_input() -> void:
	_input_buttons.clear()
	if _session_live:
		_send_command({"type": "clear_input"})


# ---- core options ----------------------------------------------------------

func set_core_option(key: String, value: String) -> void:
	_options[key] = value
	if _session_live:
		_send_command({"type": "set_option", "key": key, "value": value})


func get_core_options() -> Dictionary:
	var out: Dictionary = {}
	for def: Variant in _option_defs:
		if def is Dictionary:
			out[str(def.get("key", ""))] = str(def.get("default", ""))
	for key: Variant in _options:
		out[str(key)] = str(_options[key])
	return out


func get_core_option_definitions() -> Array:
	return _option_defs.duplicate(true)


func notify_options_changed() -> void:
	if _session_live:
		_send_command({"type": "options_changed"})


func start_option_probe(_core_path: String) -> Error:
	return ERR_UNAVAILABLE


func get_option_probe_status() -> Dictionary:
	return {"state": 2, "error": "option_probe_unsupported"}


func stop_option_probe() -> void:
	pass


# ---- save states -----------------------------------------------------------

func _pending_save_paths() -> Dictionary:
	var out: Dictionary = {}
	for id: Variant in _pending_state_ops:
		var op: Dictionary = _pending_state_ops[id]
		if str(op.get("kind", "")) == "save":
			out[str(op.get("path", ""))] = true
	return out


func save_state(path: String) -> Error:
	if not _session_live or not _bridge.is_available():
		return ERR_UNAVAILABLE
	if not path.begins_with("user://"):
		return ERR_FILE_CANT_WRITE
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	# Zero-byte placeholder so StateStore.has_slot() is true immediately.
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return ERR_FILE_CANT_WRITE
	file.close()
	var op_id := _next_op_id
	_next_op_id += 1
	_pending_state_ops[op_id] = {"kind": "save", "path": path}
	_send_command({"type": "serialize", "id": op_id})
	return OK


func load_state(path: String) -> Error:
	if not _session_live or not _bridge.is_available():
		return ERR_UNAVAILABLE
	if not FileAccess.file_exists(path):
		return ERR_FILE_NOT_FOUND
	if _pending_save_paths().has(path):
		# Queue the load until the pending save bytes are written.
		_queued_loads[path] = true
		return OK
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return ERR_FILE_CORRUPT
	var op_id := _next_op_id
	_next_op_id += 1
	_pending_state_ops[op_id] = {"kind": "load", "path": path}
	_send_command({"type": "unserialize", "id": op_id, "dataB64": Marshalls.raw_to_base64(bytes)})
	return OK


func flush_save_ram() -> void:
	if _session_live:
		_send_command({"type": "flush_sram"})
		_poll_sram()


func has_pending_state_ops() -> bool:
	return not _pending_state_ops.is_empty()


# ---- rewind ----------------------------------------------------------------

func get_rewind_entries() -> Array:
	if _session_live:
		_refresh_session_state()
	return _rewind_entries.duplicate(true)


func get_rewind_thumbnail(frame: int) -> Dictionary:
	if _rewind_thumb_cache.has(frame):
		return _rewind_thumb_cache[frame]
	if not _session_live or not _bridge.is_available():
		return {}
	var info: Dictionary = _parse_dict(_bridge.thumb_info_json(frame))
	if bool(info.get("cached", false)):
		_rewind_thumb_inflight.erase(frame)
		if not bool(info.get("found", false)):
			return {}
		var raw: Variant = _bridge.take_thumb_buffer(frame)
		var bytes := WebBridge.buffer_to_bytes(raw)
		var w := int(info.get("width", 0))
		var h := int(info.get("height", 0))
		if w <= 0 or h <= 0 or bytes.size() < w * h * 4:
			return {}
		var entry := {"width": w, "height": h, "data": bytes}
		_rewind_thumb_cache[frame] = entry
		return entry
	if not _rewind_thumb_inflight.has(frame):
		_rewind_thumb_inflight[frame] = true
		_bridge.thumb_request(frame)
	return {}


func load_rewind(index: int) -> Error:
	if not _session_live or not _bridge.is_available():
		return ERR_UNAVAILABLE
	if index < 0 or index >= _rewind_entries.size():
		return ERR_UNAVAILABLE
	var op_id := _next_op_id
	_next_op_id += 1
	_pending_state_ops[op_id] = {"kind": "rewind_load", "index": index}
	_send_command({"type": "rewind_load", "id": op_id, "index": index})
	return OK


func clear_rewind() -> void:
	if _session_live:
		_send_command({"type": "rewind_clear"})
	_rewind_held = false
	_rewind_thumb_cache.clear()
	_rewind_thumb_inflight.clear()


## Hold-to-rewind: while held the worker scrubs backwards through captured
## keyframes; releasing keeps the restored point and resumes forward play.
func start_rewind() -> bool:
	if not _session_live or _paused or _fast_forward or _rewind_entries.size() == 0:
		return false
	if _rewind_held:
		return true
	_rewind_held = true
	_send_command({"type": "rewind_start"})
	return true


func stop_rewind() -> void:
	if not _rewind_held:
		return
	_rewind_held = false
	if _session_live:
		_send_command({"type": "rewind_stop"})


func is_rewinding() -> bool:
	return _rewind_held


# ---- messages / stubs ------------------------------------------------------

func drain_messages() -> PackedStringArray:
	if _session_live:
		_poll_events()
	var out := _messages.duplicate()
	_messages = PackedStringArray()
	return out


func drain_log() -> PackedStringArray:
	if _session_live:
		_poll_events()
		_refresh_session_state()
		_poll_state_results()
		_poll_sram()
	var out := _logs.duplicate()
	_logs = PackedStringArray()
	return out


func drain_rumble_events() -> Array:
	return []


func get_flash_metric() -> Dictionary:
	return _flash_metric.duplicate()


func reset_flash_metric() -> void:
	_flash_metric = {"frame": -1, "mean_luma": 0.0, "bright_area": 0.0, "red_area": 0.0}
	if _session_live:
		_send_command({"type": "flash_reset"})


## Stores the enabled cheat codes and forwards them to the worker (reset +
## set each code). Before the session is ready they are buffered and sent
## with the start message instead (see start_session).
func apply_cheats(codes: PackedStringArray) -> void:
	var clean := PackedStringArray()
	for raw: String in codes:
		var code := raw.strip_edges()
		if code.is_empty():
			continue
		clean.append(code)
		if clean.size() >= 128:
			break
	_cheat_codes = clean
	if _session_live and _running and _startup_state == 1:
		_send_command({"type": "cheats_apply", "codes": Array(clean)})


func supports_cheats() -> bool:
	return true


func has_disk_control() -> bool:
	return false


func get_disk_control_info() -> Dictionary:
	return {}


func disk_set_index(_index: int) -> Error:
	return ERR_UNAVAILABLE


func disk_set_ejected(_ejected: bool) -> Error:
	return ERR_UNAVAILABLE


func read_memory_region(_region: int) -> PackedByteArray:
	return PackedByteArray()


# ---- internals -------------------------------------------------------------

func _send_command(cmd: Dictionary) -> void:
	if _bridge.is_available():
		_bridge.session_command(JSON.stringify(cmd))


func _poll_async() -> void:
	if not _bridge.is_available() or not _session_live:
		return
	_poll_events()
	_refresh_session_state()
	_poll_state_results()
	_poll_sram()
	_poll_rtc()
	_flush_fs_sync(false)


func _poll_events() -> void:
	var events: Dictionary = _parse_dict(_bridge.poll_session_events_json())
	for msg: Variant in events.get("messages", []):
		_messages.append(str(msg))
		if _messages.size() > 200:
			_messages = _messages.slice(_messages.size() - 200)
	for line: Variant in events.get("logs", []):
		_logs.append(str(line))
		if _logs.size() > 400:
			_logs = _logs.slice(_logs.size() - 400)
	for err: Variant in events.get("errors", []):
		var text := str(err)
		if not text.is_empty():
			_last_error = text
			_logs.append("ERROR: " + text)


func _refresh_session_state() -> void:
	_apply_session_state(_parse_dict(_bridge.get_session_state_json()))


func _apply_session_state(st: Dictionary) -> void:
	if st.is_empty():
		return
	if not bool(st.get("hasSession", false)):
		if _session_live and _startup_state == 0:
			_startup_state = 2
			_startup_error = "session_lost"
		return
	_startup_state = int(st.get("startupState", _startup_state))
	if _startup_state == 2:
		var err := str(st.get("startupError", ""))
		if not err.is_empty():
			_startup_error = err
	_running = bool(st.get("running", false))
	_sample_rate = int(st.get("sampleRate", _sample_rate))
	_fps = float(st.get("fps", _fps))
	_audio_pushed_frames = int(st.get("audioPushedFrames", _audio_pushed_frames))
	_audio_dropped_frames = int(st.get("audioDroppedFrames", _audio_dropped_frames))
	_audio_queued_frames = int(st.get("audioQueuedFrames", _audio_queued_frames))
	_audio_played_frames = int(st.get("audioPlayedFrames", _audio_played_frames))
	_audio_mode = str(st.get("audioMode", _audio_mode))
	_audio_pipeline_ms = int(st.get("audioPipelineMs", _audio_pipeline_ms))
	_audio_under_runs = int(st.get("audioUnderruns", _audio_under_runs))
	if bool(st.get("rewindHeld", false)) != _rewind_held:
		# The worker stops a rewind hold itself at the oldest keyframe or on
		# pause; reflect that without sending another command.
		_rewind_held = bool(st.get("rewindHeld", false))
	var caps: Variant = st.get("capabilities", null)
	if caps is Dictionary:
		_capabilities = (caps as Dictionary).duplicate()
	var core_info: Variant = st.get("coreInfo", null)
	if core_info is Dictionary:
		_core_info = {"name": str(core_info.get("name", "")), "version": str(core_info.get("version", ""))}
	var geo: Variant = st.get("geometry", null)
	if geo is Dictionary:
		var g: Dictionary = geo
		var bw := int(g.get("base_width", 0))
		var bh := int(g.get("base_height", 0))
		var mw := int(g.get("max_width", 0))
		var mh := int(g.get("max_height", 0))
		var ar := float(g.get("aspect_ratio", 0.0))
		if bw != int(_geometry.get("base_width", 0)) or bh != int(_geometry.get("base_height", 0)) or mw != int(_geometry.get("max_width", 0)) or mh != int(_geometry.get("max_height", 0)) or not is_equal_approx(ar, float(_geometry.get("aspect_ratio", 0.0))):
			_geometry_rev += 1
			_geometry = {
				"base_width": bw, "base_height": bh, "max_width": mw, "max_height": mh,
				"aspect_ratio": ar, "revision": _geometry_rev,
			}
	var defs: Variant = st.get("optionDefinitions", null)
	if defs is Array and _option_defs.is_empty() and not (defs as Array).is_empty():
		_option_defs = (defs as Array).duplicate(true)
	var entries: Variant = st.get("rewindEntries", null)
	if entries is Array:
		_rewind_entries = (entries as Array).duplicate(true)
		var live_frames: Dictionary = {}
		for e: Variant in _rewind_entries:
			if e is Dictionary:
				live_frames[int((e as Dictionary).get("frame", -1))] = true
		for frame: Variant in _rewind_thumb_cache.keys():
			if not live_frames.has(frame):
				_rewind_thumb_cache.erase(frame)
		for frame: Variant in _rewind_thumb_inflight.keys():
			if not live_frames.has(frame):
				_rewind_thumb_inflight.erase(frame)
	_rewind_total_bytes = int(st.get("rewindTotalBytes", _rewind_total_bytes))
	var last_err := str(st.get("lastError", ""))
	if not last_err.is_empty():
		_last_error = last_err


func _poll_state_results() -> void:
	if _pending_state_ops.is_empty():
		return
	for id: Variant in _pending_state_ops.keys():
		var op: Dictionary = _pending_state_ops[id]
		var info: Dictionary = _parse_dict(_bridge.state_result_info_json(int(id)))
		if not bool(info.get("ready", false)):
			continue
		var ok := bool(info.get("ok", false))
		var kind := str(op.get("kind", ""))
		var path := str(op.get("path", ""))
		if kind == "save":
			if ok:
				var raw: Variant = _bridge.take_state_buffer(int(id))
				var bytes := WebBridge.buffer_to_bytes(raw)
				if bytes.is_empty():
					ok = false
					_last_error = "empty_state_data"
				elif not Storage.write_bytes_atomic(path, bytes, false):
					ok = false
					_last_error = "state_write_failed"
			if not ok:
				var err := str(info.get("error", "save_state_failed"))
				if not err.is_empty():
					_last_error = err
				if FileAccess.file_exists(path) and FileAccess.get_file_as_bytes(path).is_empty():
					DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
				_bridge.drop_state_result(int(id))
			else:
				JsEnv.force_fs_sync()
			_pending_state_ops.erase(id)
			if _queued_loads.has(path):
				_queued_loads.erase(path)
				load_state(path)
		elif kind == "load":
			if not ok:
				var err2 := str(info.get("error", "load_state_failed"))
				_last_error = err2 if not err2.is_empty() else "load_state_failed"
				_logs.append("load_state failed: " + _last_error)
			_bridge.drop_state_result(int(id))
			_pending_state_ops.erase(id)
		elif kind == "rewind_load":
			if not ok:
				var err3 := str(info.get("error", "rewind_load_failed"))
				_last_error = err3 if not err3.is_empty() else "rewind_load_failed"
			else:
				_rewind_thumb_inflight.clear()
			_bridge.drop_state_result(int(id))
			_pending_state_ops.erase(id)
		else:
			_bridge.drop_state_result(int(id))
			_pending_state_ops.erase(id)


func _poll_sram() -> void:
	if not _bridge.is_available() or not _session_live:
		return
	if _game_id.is_empty():
		return
	var info: Dictionary = _parse_dict(_bridge.sram_pending_info_json())
	if not bool(info.get("available", false)):
		return
	var raw: Variant = _bridge.take_sram_buffer()
	var bytes := WebBridge.buffer_to_bytes(raw)
	if bytes.is_empty():
		return
	_write_saved_bytes(_sram_path(_game_id), bytes)


func _poll_rtc() -> void:
	if not _bridge.is_available() or not _session_live:
		return
	if _game_id.is_empty():
		return
	var info: Dictionary = _parse_dict(_bridge.rtc_pending_info_json())
	if not bool(info.get("available", false)):
		return
	var raw: Variant = _bridge.take_rtc_buffer()
	var bytes := WebBridge.buffer_to_bytes(raw)
	if bytes.is_empty():
		return
	_write_saved_bytes(_rtc_path(_game_id), bytes)


static func _parse_dict(text: String) -> Dictionary:
	if text.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		return parsed
	return {}
