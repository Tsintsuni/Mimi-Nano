extends Node

## Owns one WebHost session and the Godot-side plumbing around it: video
## polling, audio queueing, throttled log/message draining and cached input
## forwarding (only state changes reach the worker).

signal start_failed(code: int)
signal startup_failed(error: String)
signal geometry_changed(geometry: Dictionary)
signal capabilities_changed(capabilities: Dictionary)
signal core_message(text: String)

var host: WebHost
var playtime := 0.0
var audio_pulled_frames := 0
var resolved_rom_path := ""
var geometry: Dictionary = {}
var capabilities: Dictionary = {}
var _geometry_revision := -1
var _capability_poll := 0
var _geometry_poll := 0
var _message_poll := 0

var _display: TextureRect
var _audio_player: AudioStreamPlayer
var _generator: AudioStreamGenerator
var _playback: AudioStreamGeneratorPlayback
var _button_cache: Dictionary = {}
var _axis_cache: Dictionary = {}
var _log_counter := 0
var _startup_failure_emitted := false
var _options_cached := false
var _session_core_path := ""


func start_session(core_path: String, rom_path: String, display_node: TextureRect, audio_node: AudioStreamPlayer, extra_options: Dictionary = {}, cheat_codes: PackedStringArray = PackedStringArray()) -> int:
	_display = display_node
	_audio_player = audio_node
	playtime = 0.0
	geometry = {}
	capabilities = {}
	_geometry_revision = -1
	_capability_poll = 0
	_geometry_poll = 0
	_message_poll = 0
	_button_cache.clear()
	_axis_cache.clear()
	_log_counter = 0
	_startup_failure_emitted = false
	_options_cached = false
	_session_core_path = core_path
	resolved_rom_path = rom_path
	host = WebHost.new()
	host.set_preferred_hw_render("auto")
	var refresh_rate := 60.0
	if DisplayServer.get_name() != "headless":
		refresh_rate = DisplayServer.screen_get_refresh_rate(DisplayServer.window_get_current_screen())
	host.set_target_refresh_rate(refresh_rate if refresh_rate > 1.0 else 60.0)
	host.set_ui_language(Locale.current_locale)
	Library.apply_recommended_options(host, core_path)
	var game_id := CoreOptions.game_id_from_rom_path(rom_path)
	CoreOptions.apply_overrides(host, core_path, game_id)
	for option_key: Variant in extra_options:
		host.set_core_option(str(option_key), str(extra_options[option_key]))
	# Rewind settings from Config (on/off, keyframe interval, memory budget).
	host.set_rewind_enabled(Config.get_rewind_enabled())
	host.set_rewind_interval_frames(Config.get_rewind_interval_frames())
	var rewind_bytes := Config.get_rewind_budget_bytes()
	var recommended_rewind := Library.get_recommended_rewind_bytes(core_path)
	if recommended_rewind > rewind_bytes:
		rewind_bytes = recommended_rewind
	host.set_rewind_budget_bytes(rewind_bytes)
	# Enabled cheat codes for this game are applied before frame 0 (workers
	# reset and set each code after the core loads the ROM).
	host.apply_cheats(cheat_codes)
	var content_key := ""
	if rom_path.begins_with("rom://"):
		content_key = rom_path.substr("rom://".length())
	var err: int = host.start_session(core_path, rom_path, content_key)
	if err != OK:
		start_failed.emit(err)
	return err


func stop_session() -> void:
	if _audio_player != null and is_instance_valid(_audio_player):
		_audio_player.stop()
		_audio_player.stream = null
	_playback = null
	_generator = null
	if host != null:
		drain_log_now()
		host.stop_session()
		host = null
	_display = null
	_audio_player = null
	_session_core_path = ""
	geometry = {}
	capabilities = {}
	_geometry_revision = -1
	_button_cache.clear()
	_axis_cache.clear()


func is_running() -> bool:
	return host != null and host.is_running()


func has_session() -> bool:
	return host != null


func is_paused() -> bool:
	return host != null and host.is_paused()


func set_paused(value: bool) -> void:
	if host != null:
		host.set_paused(value)


func reset() -> void:
	if host != null:
		host.reset()


func clear_input_cache() -> void:
	_button_cache.clear()
	_axis_cache.clear()


func poll(delta: float) -> void:
	if host == null:
		return
	if not _startup_failure_emitted:
		var startup := host.get_startup_status()
		var startup_state := int(startup.get("state", 0))
		if startup_state == 2:
			_startup_failure_emitted = true
			startup_failed.emit(str(startup.get("error", "")))
			return
		if startup_state == 1 and not _options_cached:
			_options_cached = true
			_store_option_cache()
			_poll_geometry(true)
			_poll_capabilities()
	var texture := host.poll_video()
	if texture != null and _display != null and is_instance_valid(_display):
		_display.texture = texture
	_ensure_audio()
	_push_audio()
	if host.is_running() and not host.is_paused():
		playtime += delta
	_log_counter += 1
	if _log_counter >= 30:
		_log_counter = 0
		drain_log_now()
	_geometry_poll += 1
	_capability_poll += 1
	_message_poll += 1
	if _geometry_poll >= 4:
		_geometry_poll = 0
		_poll_geometry()
	if _capability_poll >= 12:
		_capability_poll = 0
		_poll_capabilities()
	if _message_poll >= 8 and host.is_running():
		_message_poll = 0
		for line: String in host.drain_messages():
			if not line.strip_edges().is_empty():
				core_message.emit(line)


func _poll_geometry(force: bool = false) -> void:
	if host == null:
		return
	var info: Dictionary = host.get_video_geometry()
	var revision := int(info.get("revision", 0))
	if force or revision != _geometry_revision:
		_geometry_revision = revision
		geometry = info
		geometry_changed.emit(info)


func _poll_capabilities() -> void:
	if host == null:
		return
	var caps: Dictionary = host.get_status().get("capabilities", {})
	if caps != capabilities:
		capabilities = caps.duplicate(true)
		capabilities_changed.emit(capabilities)


## Writes the option definitions reported by the running core to the web
## definition cache (user://cache/core_options/<core>.json) once per core,
## on the main thread (no WorkerThreadPool on single-threaded web builds).
func _store_option_cache() -> void:
	if host == null or _session_core_path.is_empty():
		return
	if CoreOptions.is_cache_current(_session_core_path):
		return
	var defs := host.get_core_option_definitions()
	if defs.is_empty():
		return
	CoreOptions.cache_definitions(CoreOptions.core_identifier(_session_core_path), defs)


func push_input(button_states: Dictionary, stick_states: Dictionary, port: int = 0) -> void:
	if host == null or port < 0 or port >= 8:
		return
	for button in 16:
		var desired := bool(button_states.get(button, false))
		var key := port * 16 + button
		if bool(_button_cache.get(key, false)) != desired:
			host.set_input_button(port, button, desired)
			_button_cache[key] = desired
	for stick: int in [0, 1]:
		var vector: Vector2 = stick_states.get(stick, Vector2.ZERO)
		var x_value := clampi(int(round(clampf(vector.x, -1.0, 1.0) * 32767.0)), -32768, 32767)
		var y_value := clampi(int(round(clampf(vector.y, -1.0, 1.0) * 32767.0)), -32768, 32767)
		for axis: int in [0, 1]:
			var value := x_value if axis == 0 else y_value
			var cache_key: int = port * 10 + stick * 2 + axis
			if int(_axis_cache.get(cache_key, 0)) != value:
				host.set_input_axis(port, stick, axis, value)
				_axis_cache[cache_key] = value


func push_pointers(points: Array) -> void:
	if host == null:
		return
	host.clear_input_pointers(0)
	var slot := 0
	for point: Variant in points:
		if slot >= 8:
			break
		if point is Vector2i:
			var value: Vector2i = point
			host.set_input_pointer(0, slot, true, value.x, value.y)
		elif point is Vector2:
			var vector: Vector2 = point
			host.set_input_pointer(0, slot, true, int(round(vector.x)), int(round(vector.y)))
		slot += 1


func drain_log_now() -> void:
	if host == null:
		return
	for line: String in host.drain_log():
		if line.is_empty():
			continue
		# Nestopia prints its full memory map at load; keep logs useful.
		if line.contains("memory map:") or line.contains("Custom palette path") or line.contains("NstDatabase.xml"):
			continue
		print(line)


## The core's sample rate is only known after the session has loaded it, so
## the audio generator is (re)created lazily until the rate is stable.
func _ensure_audio() -> void:
	if host == null or not host.is_running() or DisplayServer.get_name() == "headless":
		return
	if _audio_player == null:
		return
	if host.has_method("uses_web_audio") and bool(host.call("uses_web_audio")):
		# The JS bridge schedules PCM chunks straight into Web Audio (browser
		# audio thread with lookahead); no Godot AudioStreamGenerator needed.
		if _playback != null:
			_audio_player.stop()
			_audio_player.stream = null
			_generator = null
			_playback = null
		return
	var rate := float(host.get_audio_sample_rate())
	if rate <= 0.0:
		return
	if _generator != null and is_equal_approx(_generator.mix_rate, rate) and _playback != null:
		return
	_generator = AudioStreamGenerator.new()
	_generator.mix_rate = rate
	# Slightly deeper generator buffer on web hides main-thread hitches.
	_generator.buffer_length = 0.25 if JsEnv.is_web() else 0.1
	# An AudioStreamGenerator must be streamed: force STREAM playback so the
	# player never tries to register it as a sampled stream (that logs
	# "cannot be sampled" on web and produces silence).
	_audio_player.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
	_audio_player.stream = _generator
	_audio_player.play()
	_playback = _audio_player.get_stream_playback() as AudioStreamGeneratorPlayback


func _push_audio() -> void:
	if host == null:
		return
	if host.has_method("uses_web_audio") and bool(host.call("uses_web_audio")):
		audio_pulled_frames = int(host.call("get_audio_played_frames"))
		return
	if _playback == null:
		return
	var free_frames := _playback.get_frames_available()
	if free_frames <= 0:
		return
	var frames := host.pull_audio(free_frames)
	if frames.size() > 0:
		_playback.push_buffer(frames)
		audio_pulled_frames += frames.size()


func get_ui_state() -> Dictionary:
	return {
		"geometry_revision": _geometry_revision,
		"capability_poll": _capability_poll,
		"geometry_poll": _geometry_poll,
		"message_poll": _message_poll,
		"display": _display,
		"audio_player": _audio_player,
		"generator": _generator,
		"playback": _playback,
		"button_cache": _button_cache,
		"axis_cache": _axis_cache,
		"log_counter": _log_counter,
		"startup_failure_emitted": _startup_failure_emitted,
		"options_cached": _options_cached,
		"session_core_path": _session_core_path,
	}
