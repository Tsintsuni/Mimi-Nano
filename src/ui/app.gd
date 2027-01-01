extends Control

## Root shell: owns the responsive full-window UI SubViewport (logical units
## are CSS pixels, rendered at device-pixel resolution), the theme, the
## App-level GameSurface/post-process layers and screen switching. Web extras:
## debug state publishing for tests, on-screen debug overlay (?mimi_debug=1),
## Android back-gesture guard, visibility auto-pause, screen wake lock and PWA
## update flag.

const HOME_SCENE := preload("res://src/ui/home/home.tscn")
const SETTINGS_SCENE := preload("res://src/ui/settings/settings.tscn")
const CONTROLLER_SCENE := preload("res://src/ui/settings/controller_settings.tscn")
const CORE_SETTINGS_SCENE := preload("res://src/ui/settings/core_settings.tscn")
const PLAYER_SCENE := preload("res://src/ui/player/player.tscn")
const ScreenWipe = preload("res://src/ui/components/screen_wipe.gd")
const InputWatcher = preload("res://src/ui/components/ui_input_watcher.gd")
const PixelBackdrop = preload("res://src/ui/components/pixel_backdrop.gd")
const PlayerLayout = preload("res://src/ui/models/player_layout.gd")
const GameKey = preload("res://src/ui/models/game_key.gd")
const GameGeometry = preload("res://src/ui/models/game_geometry.gd")
const ShaderLibrary = preload("res://src/ui/models/shader_library.gd")
const GamePostProcess = preload("res://src/ui/player/game_post_process.gd")
const WebBridge = preload("res://src/web/web_bridge.gd")
const Storage = preload("res://src/core/storage.gd")

const CANVAS_SIZE := Vector2(480, 270)
const CAPTURE_FRAMES := 12
const METRICS_POLL_SEC := 0.25

@onready var pixel_viewport: SubViewportContainer = %PixelViewport
@onready var screen_host: Control = %ScreenHost

var _wipe: Control
var _current_screen: Control
var _ui_subviewport: SubViewport
var _ui_update_mode := SubViewport.UPDATE_DISABLED
var _ui_continuous := false
var _ui_redraw_dirty := false
var _ui_once_count := 0
var _ui_redraw_requests := 0
var _ui_continuous_frames := 0
var _game_surface: TextureRect
var _home_backdrop_holder: Control
var _post_process: Node
var _game_source_texture: Texture2D
var _home_state: Dictionary = {}
var _settings_state: Dictionary = {}
var _game_geometry: Dictionary = {}
var _effects_profile: Dictionary = {}
var _effects_guard_mode := "standard"

var _bridge: WebBridge
var _screen_name := "home"
var _active_game: Dictionary = {}
var _debug_enabled := false
var _debug_label: Label
var _debug_accum := 0.0
var _last_debug_json := ""
var _last_visibility_seq := -1
var _last_frame_ms: int = 0
var _wake_lock_on := false
var _service_accum := 0.0
var _back_guard_on := false
var _back_poll_accum := 0.6
var _update_available := false
var _frames_presented_total := 0
var _audio_frames_pulled_total := 0
var _standalone := false
var _offline_ready := false
var _boot_count := -1
var _ui_scale_to_root := 1.0
var _ui_root_size := Vector2(1280, 720)
var _ui_density := 1.0
var _metrics_accum := 0.0
var _metrics_signature := ""


func _ready() -> void:
	process_priority = 100
	_apply_capture_window_size()
	theme = MimiThemeFactory.build()
	screen_host.theme = theme
	_ui_subviewport = pixel_viewport.get_node("SubViewport") as SubViewport
	Ui.subviewport = _ui_subviewport
	_bridge = WebBridge.new()
	_effects_profile = Config.get_shader_default()

	var background := ColorRect.new()
	background.color = MimiPalette.INK
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)
	move_child(background, 0)

	# Game frames are presented at window resolution below the 480x270 UI
	# canvas instead of being shrunk into the SubViewport and upscaled.
	_game_surface = TextureRect.new()
	_game_surface.name = "GameSurface"
	_game_surface.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_game_surface.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_game_surface.stretch_mode = TextureRect.STRETCH_SCALE
	_game_surface.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_game_surface.visible = false
	add_child(_game_surface)
	move_child(_game_surface, 1)

	_post_process = GamePostProcess.new()
	_post_process.name = "GamePostProcess"
	add_child(_post_process)

	_home_backdrop_holder = Control.new()
	_home_backdrop_holder.name = "HomeBackdrop"
	_home_backdrop_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_home_backdrop_holder.size = get_viewport_rect().size
	_home_backdrop_holder.visible = false
	add_child(_home_backdrop_holder)
	var home_backdrop: Control = PixelBackdrop.new()
	home_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_home_backdrop_holder.add_child(home_backdrop)
	move_child(_home_backdrop_holder, 1)
	move_child(_game_surface, 2)

	_wipe = ScreenWipe.new()
	_wipe.name = "ScreenWipe"
	_ui_subviewport.add_child(_wipe)

	Ui.redraw_sink = Callable(self, "request_ui_redraw")
	_ui_subviewport.gui_focus_changed.connect(_on_ui_focus_changed)
	var input_watcher: Node = InputWatcher.new()
	input_watcher.name = "InputWatcher"
	_ui_subviewport.add_child(input_watcher)

	if JsEnv.is_web():
		_debug_enabled = _bridge.get_query_flag("mimi_debug")
		if _debug_enabled:
			_build_debug_label()
		if JavaScriptBridge.has_signal("pwa_update_available"):
			JavaScriptBridge.pwa_update_available.connect(_on_pwa_update_available)
		_standalone = _bridge.is_standalone()
		if _bridge.get_query_flag("mimi_test"):
			_run_boot_probe()
	_update_service_flags()

	get_viewport().size_changed.connect(_on_window_resized)
	Config.changed.connect(_on_config_changed)
	Library.changed.connect(_refresh_debug_state)
	Library.changed.connect(request_ui_redraw)
	Locale.locale_changed.connect(_refresh_debug_state)
	Locale.locale_changed.connect(request_ui_redraw)
	_apply_audio_latency_mode()
	_fit_viewport()
	_show_home()
	if not OS.get_environment("MIMI_CAPTURE_DIR").is_empty():
		_run_capture_sequence()


func _build_debug_label() -> void:
	_debug_label = Label.new()
	_debug_label.name = "DebugOverlay"
	_debug_label.position = Vector2(8, 8)
	_debug_label.size = Vector2(900, 120)
	_debug_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_debug_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_debug_label.add_theme_font_size_override("font_size", 12)
	_debug_label.add_theme_color_override("font_color", Color("#ffe8ecf4"))
	_debug_label.add_theme_color_override("font_shadow_color", Color("#ff000000"))
	_debug_label.add_theme_constant_override("shadow_offset_x", 1)
	_debug_label.add_theme_constant_override("shadow_offset_y", 1)
	add_child(_debug_label)
	move_child(_debug_label, get_child_count() - 1)


func _on_pwa_update_available() -> void:
	_update_available = true
	request_ui_redraw()


## Test-only IDBFS probe (?mimi_test=1): counts page boots in user:// so the
## E2E suite can verify user:// persistence across reloads (IDBFS + sync).
func _run_boot_probe() -> void:
	var path := "user://probe_boot.json"
	var count := 0
	if FileAccess.file_exists(path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if parsed is Dictionary:
			count = int((parsed as Dictionary).get("count", 0))
	count += 1
	_boot_count = count
	Storage.write_text_atomic(path, JSON.stringify({ "count": count }), false)
	JsEnv.force_fs_sync()


func _apply_capture_window_size() -> void:
	var requested := OS.get_environment("MIMI_CAPTURE_SIZE").strip_edges().to_lower()
	if requested.is_empty():
		return
	var parts := requested.split("x")
	if parts.size() != 2:
		return
	var width := int(parts[0])
	var height := int(parts[1])
	if width <= 0 or height <= 0:
		return
	var window := get_window()
	if window != null:
		window.borderless = true
		window.size = Vector2i(width, height)


func _on_ui_focus_changed(_control: Control) -> void:
	request_ui_redraw()


func _on_config_changed(key: String) -> void:
	if key == "display_mode" or key == "aspect_mode":
		_fit_viewport()
	elif key == "audio_latency_mode":
		_apply_audio_latency_mode()
	request_ui_redraw()


## Tells the JS bridge how much video delay to trade for A/V sync
## (Config.audio_latency_mode: sync / balanced / low_latency).
func _apply_audio_latency_mode() -> void:
	if _bridge == null or not _bridge.is_available():
		return
	_bridge.set_audio_latency_mode(Config.get_audio_latency_mode())


func request_ui_redraw() -> void:
	_ui_redraw_dirty = true
	_ui_redraw_requests += 1


func _input(event: InputEvent) -> void:
	if _current_screen == null:
		return
	if not _current_screen.has_method("wants_ui_redraw_for_input"):
		request_ui_redraw()
		return
	if bool(_current_screen.call("wants_ui_redraw_for_input", event)):
		request_ui_redraw()


func _process(delta: float) -> void:
	if _ui_subviewport == null:
		return
	var now_ms := Time.get_ticks_msec()
	# Chrome Android needs ~1 s to finish the HOME transition even with a
	# debugger attached, so the suspended render loop gap can be just over a
	# second; treat >= 0.9 s as a background return (normal UI frames are
	# < 20 ms, rotations < 300 ms).
	if _last_frame_ms > 0 and now_ms - _last_frame_ms >= 900:
		_on_frame_gap()
	_last_frame_ms = now_ms
	_service_accum += delta
	_metrics_accum += delta
	if _metrics_accum >= METRICS_POLL_SEC:
		_metrics_accum = 0.0
		_poll_window_metrics()
	if _service_accum >= 0.25:
		_service_accum = 0.0
		_poll_web_services()
		_refresh_debug_state()
	if _debug_enabled:
		_debug_accum += delta
		if _debug_accum >= 0.5:
			_debug_accum = 0.0
			_update_debug_overlay()
	_process_ui_gating()


## On-demand UI rendering: the UI SubViewport is only rendered when something
## requested a repaint (UPDATE_ONCE) or while an animation/screen wipe is
## active (UPDATE_ALWAYS). At rest it stays UPDATE_DISABLED so the browser
## does not composite a fresh UI frame every vsync while nothing changes.
func _process_ui_gating() -> void:
	var continuous := _wipe != null and _wipe.visible
	if not continuous and _current_screen != null and _current_screen.has_method("needs_continuous_ui_redraw"):
		continuous = bool(_current_screen.call("needs_continuous_ui_redraw"))
	if continuous:
		if _ui_update_mode != SubViewport.UPDATE_ALWAYS:
			_ui_update_mode = SubViewport.UPDATE_ALWAYS
			_ui_subviewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		_ui_continuous = true
		_ui_continuous_frames += 1
		_ui_redraw_dirty = false
		return
	if _ui_continuous:
		_ui_continuous = false
		_ui_redraw_dirty = true
	if _ui_redraw_dirty:
		_ui_redraw_dirty = false
		_ui_update_mode = SubViewport.UPDATE_ONCE
		_ui_once_count += 1
		_ui_subviewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	elif _ui_update_mode != SubViewport.UPDATE_DISABLED:
		_ui_update_mode = SubViewport.UPDATE_DISABLED
		_ui_subviewport.render_target_update_mode = SubViewport.UPDATE_DISABLED


func _on_window_resized() -> void:
	_fit_viewport()


## Reads the window metrics used by the responsive UI. On the web these are
## CSS pixels from window.innerWidth/innerHeight, devicePixelRatio and the
## env(safe-area-inset-*) probe; off-web the Godot window rect is used 1:1.
func _read_window_metrics() -> Dictionary:
	var root_size := get_viewport_rect().size
	var css := root_size
	var dpr := 1.0
	var insets := { "left": 0.0, "top": 0.0, "right": 0.0, "bottom": 0.0 }
	if _bridge != null and _bridge.is_available():
		var parsed: Variant = JSON.parse_string(_bridge.get_js_metrics_json())
		if parsed is Dictionary:
			var metrics := parsed as Dictionary
			var vp: Variant = metrics.get("viewport", [])
			if vp is Array and (vp as Array).size() == 2 and float((vp as Array)[0]) > 0.0 and float((vp as Array)[1]) > 0.0:
				css = Vector2(float((vp as Array)[0]), float((vp as Array)[1]))
			dpr = maxf(0.5, float(metrics.get("dpr", 1.0)))
			var sa: Variant = metrics.get("safeArea", {})
			if sa is Dictionary:
				var s := sa as Dictionary
				insets = {
					"left": maxf(0.0, float(s.get("left", 0.0))),
					"top": maxf(0.0, float(s.get("top", 0.0))),
					"right": maxf(0.0, float(s.get("right", 0.0))),
					"bottom": maxf(0.0, float(s.get("bottom", 0.0))),
				}
	var physical := Vector2i(maxi(1, roundi(css.x * dpr)), maxi(1, roundi(css.y * dpr)))
	return {
		"css": css,
		"dpr": dpr,
		"insets": insets,
		"physical": physical,
		"root": root_size,
		"signature": "%s|%.3f|%s|%s" % [str(css), dpr, str(insets), str(root_size)],
	}


func _poll_window_metrics() -> void:
	if _bridge == null or not _bridge.is_available():
		return
	var metrics := _read_window_metrics()
	if str(metrics["signature"]) != _metrics_signature:
		_fit_viewport()


func _fit_viewport() -> void:
	if _ui_subviewport == null:
		return
	var metrics := _read_window_metrics()
	_metrics_signature = str(metrics["signature"])
	var root_size: Vector2 = metrics["root"]
	var css: Vector2 = metrics["css"]
	var phys: Vector2i = metrics["physical"]
	var insets: Dictionary = metrics["insets"]
	_ui_root_size = root_size
	_ui_density = float(metrics["dpr"])
	_ui_scale_to_root = root_size.y / maxf(1.0, css.y)
	Ui.set_metrics(css, insets, _ui_density, phys)
	# Render the UI at physical device-pixel resolution with a CSS-pixel
	# logical canvas, then map the SubViewport texture onto the whole window.
	_ui_subviewport.size = phys
	_ui_subviewport.size_2d_override = Vector2i(maxi(1, roundi(css.x)), maxi(1, roundi(css.y)))
	_ui_subviewport.size_2d_override_stretch = true
	pixel_viewport.stretch = false
	pixel_viewport.position = Vector2.ZERO
	pixel_viewport.size = Vector2(phys)
	pixel_viewport.scale = Vector2(root_size.x / float(maxi(1, phys.x)), root_size.y / float(maxi(1, phys.y)))
	if _home_backdrop_holder != null:
		_home_backdrop_holder.scale = Vector2.ONE
		_home_backdrop_holder.position = Vector2.ZERO
		_home_backdrop_holder.size = root_size
	_layout_game_surface()
	request_ui_redraw()


func show_game_video(texture: Texture2D) -> void:
	if _game_surface == null:
		return
	_game_source_texture = texture
	_present_game_video()


func set_game_effects(profile: Dictionary, guard_mode: String) -> void:
	_effects_profile = ShaderLibrary.sanitize_profile(profile)
	_effects_guard_mode = guard_mode if guard_mode in ShaderLibrary.GUARD_MODES else "standard"
	if _game_source_texture != null:
		_present_game_video()


func set_game_video_geometry(geometry: Dictionary) -> void:
	if geometry == _game_geometry:
		return
	_game_geometry = geometry.duplicate(true)
	if _game_source_texture != null:
		_present_game_video()


func set_game_flash_exposure(gain: float) -> void:
	if _post_process != null:
		var changed: bool = _post_process.set_exposure(gain)
		if changed and _game_source_texture != null:
			_present_game_video()


func clear_game_video() -> void:
	if _game_surface == null:
		return
	_game_source_texture = null
	_game_geometry = {}
	if _post_process != null:
		_post_process.clear()
	_game_surface.texture = null
	_game_surface.visible = false


func _present_game_video() -> void:
	if _game_surface == null or _post_process == null:
		return
	var source := _game_source_texture
	if source == null:
		_game_surface.texture = null
		_game_surface.visible = false
		return
	_post_process.set_configuration(_effects_profile, _effects_guard_mode)
	_post_process.set_source(source)
	_layout_game_surface()


## Game video rect in UI logical units (CSS px on the web).
func _game_css_rect(tex_size: Vector2) -> Rect2:
	return PlayerLayout.video_rect(Ui.size, Ui.insets, tex_size, _game_geometry, Config.get_aspect_mode())


func _layout_game_surface() -> void:
	if _game_surface == null:
		return
	if _post_process != null and _game_source_texture != null:
		var css_rect := _game_css_rect(_game_source_texture.get_size())
		_post_process.set_output_size(Vector2i(
			maxi(1, roundi(css_rect.size.x * _ui_density)),
			maxi(1, roundi(css_rect.size.y * _ui_density))
		))
		var final_texture: Texture2D = _post_process.get_final_texture()
		_game_surface.texture = final_texture if final_texture != null else _game_source_texture
	if _game_surface.texture == null or _game_source_texture == null:
		_game_surface.visible = false
		return
	var css_rect := _game_css_rect(_game_source_texture.get_size())
	_game_surface.position = css_rect.position * _ui_scale_to_root
	_game_surface.size = css_rect.size * _ui_scale_to_root
	_game_surface.visible = true


func current_fit_rect() -> Rect2:
	return Rect2(pixel_viewport.position, pixel_viewport.size * pixel_viewport.scale)


func _set_screen(screen: Control, show_home_backdrop: bool = false) -> void:
	clear_game_video()
	if _home_backdrop_holder != null:
		_home_backdrop_holder.visible = show_home_backdrop
	for child: Node in screen_host.get_children():
		(child as Control).hide()
		child.queue_free()
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	screen_host.add_child(screen)
	_current_screen = screen
	if _wipe != null:
		_wipe.play()
	_update_back_guard()
	_update_wake_lock(true)
	request_ui_redraw()
	_refresh_debug_state()


func _capture_home_state() -> void:
	if _current_screen != null and is_instance_valid(_current_screen) and _current_screen.has_method("get_nav_state"):
		_home_state = _current_screen.call("get_nav_state")


func _show_home() -> void:
	Controls.activate_profile(ControllerBindings.PROFILE_DEFAULT)
	_active_game = {}
	_screen_name = "home"
	var home: Control = HOME_SCENE.instantiate()
	home.connect("play_requested", Callable(self, "_on_play_requested"))
	home.connect("play_fresh_requested", Callable(self, "_on_play_fresh_requested"))
	home.connect("settings_requested", Callable(self, "_show_settings"))
	if not _home_state.is_empty():
		home.set("initial_state", _home_state.duplicate(true))
	_set_screen(home, true)


func _capture_settings_state() -> void:
	if _current_screen != null and is_instance_valid(_current_screen) and _current_screen.has_method("get_settings_state"):
		_settings_state = _current_screen.call("get_settings_state")


func _show_settings() -> void:
	_capture_home_state()
	# Coming from Home starts a fresh Settings visit; returning from a
	# sub-screen (controller mapping / core options) restores the remembered
	# focus row and scroll offset via restore_state.
	if _current_screen != null and is_instance_valid(_current_screen) and _current_screen.has_method("get_nav_state"):
		_settings_state = {}
	Controls.activate_profile(ControllerBindings.PROFILE_DEFAULT)
	_screen_name = "settings"
	var settings: Control = SETTINGS_SCENE.instantiate()
	if not _settings_state.is_empty():
		settings.set("restore_state", _settings_state.duplicate(true))
	settings.connect("back_requested", Callable(self, "_show_home"))
	settings.connect("controller_requested", Callable(self, "_show_controller_settings"))
	settings.connect("core_settings_requested", Callable(self, "_show_core_settings"))
	_set_screen(settings)


func _show_controller_settings() -> void:
	_capture_settings_state()
	Controls.activate_profile(ControllerBindings.PROFILE_DEFAULT)
	_screen_name = "controller_settings"
	var controller: Control = CONTROLLER_SCENE.instantiate()
	controller.connect("back_requested", Callable(self, "_show_settings"))
	_set_screen(controller)


func _show_core_settings() -> void:
	_capture_settings_state()
	Controls.activate_profile(ControllerBindings.PROFILE_DEFAULT)
	_screen_name = "core_settings"
	var core_settings: Control = CORE_SETTINGS_SCENE.instantiate()
	core_settings.connect("back_requested", Callable(self, "_show_settings"))
	_set_screen(core_settings)


func _on_play_requested(core_path: String, rom_path: String, system_name: String) -> void:
	_start_player(core_path, rom_path, system_name, true)


func _on_play_fresh_requested(core_path: String, rom_path: String, system_name: String) -> void:
	_start_player(core_path, rom_path, system_name, false)


func _start_player(core_path: String, rom_path: String, system_name: String, resume_on_load: bool) -> void:
	_capture_home_state()
	Controls.activate_profile(ControllerBindings.profile_for_core(core_path))
	var effects_key := GameKey.make(system_name, rom_path)
	var shader_profile := Config.get_effective_shader_profile(effects_key)
	var guard_mode := Config.get_effective_flash_guard_mode(effects_key)
	set_game_effects(shader_profile, guard_mode)
	_screen_name = "player"
	_active_game = {"core": core_path, "rom": rom_path, "system": system_name}
	var player: Control = PLAYER_SCENE.instantiate()
	player.set("core_path", core_path)
	player.set("rom_path", rom_path)
	player.set("system_name", system_name)
	player.set("resume_on_load", resume_on_load)
	player.set("video_sink", Callable(self, "show_game_video"))
	player.set("video_clear", Callable(self, "clear_game_video"))
	player.set("video_geometry_sink", Callable(self, "set_game_video_geometry"))
	player.set("effects_apply", Callable(self, "set_game_effects"))
	player.set("flash_exposure_apply", Callable(self, "set_game_flash_exposure"))
	player.set("ui_redraw_sink", Callable(self, "request_ui_redraw"))
	player.connect("exit_requested", Callable(self, "_show_home"))
	_settings_state = {}
	_set_screen(player)


# ---- Android/browser services ---------------------------------------------

func _poll_web_services() -> void:
	if not _bridge.is_available():
		return
	var seq := _bridge.get_visibility_seq()
	if seq != _last_visibility_seq:
		var first := _last_visibility_seq == -1
		_last_visibility_seq = seq
		if not first and _bridge.is_hidden():
			_on_page_hidden()
		elif not first:
			_on_page_visible()
	_update_wake_lock(false)
	if _bridge.is_available() and _bridge.take_hidden_pause():
		# JS paused the worker when the page was hidden (rAF stops in the
		# background on Android Chrome). Open the pause overlay in sync.
		if _screen_name == "player" and _current_screen != null and _current_screen.has_method("on_app_hidden"):
			_current_screen.call("on_app_hidden")
		_update_wake_lock(true)
	if _bridge.take_back_request():
		# Browser/Android back is handled in _process (outside the input
		# pipeline), so request a repaint explicitly for whatever it closes.
		request_ui_redraw()
		_handle_back_request()


## A main-loop gap of 1.5 s or more means the page was suspended in the
## background (Android Chrome stops requestAnimationFrame; with DevTools
## attached it also suppresses visibilitychange). Pause the game and open the
## pause overlay on return.
func _on_frame_gap() -> void:
	if _screen_name != "player" or _current_screen == null or not is_instance_valid(_current_screen):
		return
	if not _current_screen.has_method("on_app_hidden"):
		return
	_current_screen.call("on_app_hidden")
	_update_wake_lock(true)
	_refresh_debug_state()


func _on_page_hidden() -> void:
	if _screen_name == "player" and _current_screen != null and _current_screen.has_method("on_app_hidden"):
		_current_screen.call("on_app_hidden")
	_update_wake_lock(true)


func _on_page_visible() -> void:
	_refresh_debug_state()


func _handle_back_request() -> void:
	if _current_screen == null:
		return
	if _current_screen.has_method("request_back"):
		var handled: bool = bool(_current_screen.call("request_back"))
		if handled:
			return
	if _screen_name == "player":
		return
	if _screen_name == "home":
		return
	_pop_screen()


func _pop_screen() -> void:
	if _screen_name == "settings":
		_show_home()
	elif _screen_name == "controller_settings" or _screen_name == "core_settings":
		_show_settings()
	else:
		_show_home()


func _wants_back_guard() -> bool:
	if _screen_name != "home":
		return true
	if _current_screen != null:
		if _current_screen.has_method("has_back_action"):
			return bool(_current_screen.call("has_back_action"))
		if _current_screen.has_method("is_modal_open"):
			return bool(_current_screen.call("is_modal_open"))
	return false


func _update_back_guard() -> void:
	if not _bridge.is_available():
		return
	var want := _wants_back_guard()
	if want == _back_guard_on:
		return
	_back_guard_on = want
	_bridge.set_back_guard(want)


func _update_wake_lock(force: bool) -> void:
	if not _bridge.is_available():
		return
	var want := false
	if _screen_name == "player" and _current_screen != null and not _bridge.is_hidden():
		var player_state: Dictionary = _current_screen.call("get_ui_state")
		var host_variant: Variant = player_state.get("host", null)
		if host_variant != null and host_variant is WebHost:
			var host := host_variant as WebHost
			want = host.is_running() and not host.is_paused()
	if want == _wake_lock_on and not force:
		return
	_wake_lock_on = want
	_bridge.set_wake_lock(want)


func _update_service_flags() -> void:
	if not _bridge.is_available():
		return
	_standalone = _bridge.is_standalone()
	_offline_ready = true


# ---- debug state / overlay -------------------------------------------------

func _refresh_debug_state() -> void:
	if not _bridge.is_available():
		return
	var ps: Dictionary = {}
	if _screen_name == "player" and _current_screen != null and is_instance_valid(_current_screen):
		ps = _current_screen.call("get_ui_state")
	var host_variant: Variant = ps.get("host", null)
	var startup_state := 3
	var worker_frames := 0
	var audio_pulled := _audio_frames_pulled_total
	var audio_dropped := 0
	var last_error := ""
	var rewind_entries := 0
	var pending_ops := 0
	var frames_presented := _frames_presented_total
	if host_variant != null and host_variant is WebHost:
		var h := host_variant as WebHost
		if h.is_running():
			startup_state = 1
		var status: Dictionary = h.get_status()
		worker_frames = int(status.get("frames", frames_presented))
		frames_presented = int(status.get("frames", frames_presented))
		audio_pulled = _player_audio_pulled()
		audio_dropped = int(status.get("audio_dropped_frames", 0))
		last_error = str(status.get("last_error", ""))
		rewind_entries = int(status.get("rewind_entries", 0))
		pending_ops = int(status.get("pending_ops", 0))
		if startup_state == 3:
			var st: Dictionary = h.get_startup_status()
			startup_state = int(st.get("state", 0))
	var sram_size_on_disk := 0
	var rtc_size_on_disk := 0
	var active_rom := str(_active_game.get("rom", ""))
	if active_rom.begins_with("rom://"):
		var active_id := active_rom.substr("rom://".length())
		var sram_path := "user://saves/%s.srm" % active_id
		if FileAccess.file_exists(sram_path):
			sram_size_on_disk = FileAccess.get_size(sram_path)
		var rtc_path := "user://saves/%s.rtc" % active_id
		if FileAccess.file_exists(rtc_path):
			rtc_size_on_disk = FileAccess.get_size(rtc_path)
	var resume_files := 0
	var states_dir := DirAccess.open("user://states")
	if states_dir != null:
		states_dir.list_dir_begin()
		var entry_name := states_dir.get_next()
		while not entry_name.is_empty():
			if not states_dir.current_is_dir() and entry_name.ends_with(".resume.state"):
				var full := "user://states/" + entry_name
				if FileAccess.get_size(full) > 0 and FileAccess.file_exists(full.replace(".resume.state", ".resume.json")):
					resume_files += 1
			entry_name = states_dir.get_next()
		states_dir.list_dir_end()
	var panel := _player_panel_name(ps)
	var state_slots: Array = []
	var store_variant: Variant = ps.get("state_store", null)
	if store_variant != null and store_variant.has_method("has_slot"):
		for slot in 4:
			state_slots.append(bool(store_variant.call("has_slot", slot)))
	var screen_extra: Dictionary = {}
	if _current_screen != null and is_instance_valid(_current_screen) and _current_screen.has_method("get_debug_summary"):
		var raw_extra: Variant = _current_screen.call("get_debug_summary")
		if raw_extra is Dictionary:
			screen_extra = raw_extra
	var post_state: Dictionary = _post_process.get_ui_state() if _post_process != null else {}
	var state := {
		"ui": screen_extra,
		"panel": panel,
		"state_slots": state_slots,
		"sram_size_on_disk": sram_size_on_disk,
		"rtc_size_on_disk": rtc_size_on_disk,
		"resume_files": resume_files,
		"screen": _screen_name,
		"active_rom_id": active_rom.substr("rom://".length()) if active_rom.begins_with("rom://") else "",
		"locale": Locale.current_locale,
		"library_count": Library.get_total_games(),
		"recent_count": Library.get_recent_games().size(),
		"favorite_count": Library.get_visible_favorites(Config.get_favorite_games()).size(),
		"recent_paths": _collect_paths(Library.get_recent_games()),
		"favorite_paths": _collect_paths(Library.get_visible_favorites(Config.get_favorite_games())),
		"active_game": str(_active_game.get("rom", "")),
		"core": str(_active_game.get("core", "")),
		"startup_state": startup_state,
		"frames_presented": frames_presented,
		"worker_frames": worker_frames,
		"audio_frames_pulled": audio_pulled,
		"audio_dropped": audio_dropped,
		"last_error": last_error,
		"rewind_entries": rewind_entries,
		"pending_ops": pending_ops,
		"offline_ready": _offline_ready,
		"standalone": _standalone,
		"boot_count": _boot_count,
		"update_available": _update_available or JsEnv.pwa_needs_update(),
		"touch_controls": Config.get_touch_controls(),
		"wake_lock_on": _wake_lock_on,
		"back_guard_on": _back_guard_on,
		"viewport": [int(get_viewport_rect().size.x), int(get_viewport_rect().size.y)],
		"fit_rect": _debug_fit_rect(),
		"ui_size": [Ui.size.x, Ui.size.y],
		"ui_insets": Ui.insets.duplicate(),
		"ui_orientation": Ui.orientation_name(),
		"ui_density": Ui.density,
		"ui_root_scale": _ui_scale_to_root,
		"ui_update_mode": _ui_update_mode,
		"ui_continuous": _ui_continuous,
		"ui_continuous_frames": _ui_continuous_frames,
		"ui_once_count": _ui_once_count,
		"ui_redraw_requests": _ui_redraw_requests,
		"video_rect": _debug_video_rect(),
		"flash_guard_exposure": float(post_state.get("exposure", 1.0)),
		"flash_guard_bypass": bool(post_state.get("guard_bypass", true)),
		"flash_guard_built": bool(post_state.get("built_guard", false)),
	}
	var json := JSON.stringify(state)
	if json != _last_debug_json:
		_last_debug_json = json
		_bridge.set_debug_state(json)


## Full UI canvas rect in UI logical units (the screen is filled edge to edge
## up to the safe-area insets; screens lay out inside Ui.content_rect()).
func _debug_fit_rect() -> Dictionary:
	return {"x": 0.0, "y": 0.0, "w": Ui.size.x, "h": Ui.size.y}


func _debug_video_rect() -> Dictionary:
	var tex_size := Vector2.ZERO
	if _game_source_texture != null:
		tex_size = _game_source_texture.get_size()
	var r := PlayerLayout.video_rect(Ui.size, Ui.insets, tex_size, _game_geometry, Config.get_aspect_mode())
	return {"x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y}


func _collect_paths(entries: Array) -> Array:
	var out: Array = []
	for raw: Variant in entries:
		if raw is Dictionary:
			out.append(str((raw as Dictionary).get("path", "")))
	return out


func _player_panel_name(ps: Dictionary) -> String:
	for entry: Array in [
		["start_error", "start_error"],
		["confirm_modal", "confirm"],
		["pause_menu", "pause"],
		["gallery", "gallery"],
		["rewind_panel", "rewind"],
		["core_options_panel", "core_options"],
		["shader_panel", "shaders"],
		["cheats_panel", "cheats"],
	]:
		var node: Variant = ps.get(entry[0], null)
		if node != null and node is CanvasItem and (node as CanvasItem).visible:
			if entry[0] == "confirm_modal" and not (node as Control).visible:
				continue
			return str(entry[1])
	if _screen_name == "player":
		var launch: Variant = ps.get("launch", null)
		if launch != null and launch.has_method("is_active") and bool(launch.call("is_active")):
			return "launch"
	return ""


func _player_audio_pulled() -> int:
	if _current_screen == null or not _current_screen.has_method("get_audio_stats"):
		return _audio_frames_pulled_total
	var stats: Dictionary = _current_screen.call("get_audio_stats")
	return int(stats.get("pulled", _audio_frames_pulled_total))


func _update_debug_overlay() -> void:
	if _debug_label == null:
		return
	_refresh_debug_state()
	var parsed: Variant = JSON.parse_string(_last_debug_json)
	if not parsed is Dictionary:
		return
	var st: Dictionary = parsed
	_debug_label.text = "DEBUG %s %s | lib %d | core %s | startup %d | frames %d | audio %d | drop %d | rewind %d | err %s" % [
		str(st.get("screen", "")), str(st.get("locale", "")), int(st.get("library_count", 0)),
		str(st.get("core", "")), int(st.get("startup_state", 0)), int(st.get("frames_presented", 0)),
		int(st.get("audio_frames_pulled", 0)), int(st.get("audio_dropped", 0)), int(st.get("rewind_entries", 0)),
		str(st.get("last_error", "")),
	]


# ---- dev capture harness ---------------------------------------------------

const CAPTURE_BUTTONS := {
	"up": JOY_BUTTON_DPAD_UP,
	"down": JOY_BUTTON_DPAD_DOWN,
	"left": JOY_BUTTON_DPAD_LEFT,
	"right": JOY_BUTTON_DPAD_RIGHT,
	"accept": JOY_BUTTON_A,
	"back": JOY_BUTTON_B,
	"menu": JOY_BUTTON_START,
	"select": JOY_BUTTON_BACK,
	"x": JOY_BUTTON_X,
	"y": JOY_BUTTON_Y,
	"l": JOY_BUTTON_LEFT_SHOULDER,
	"r": JOY_BUTTON_RIGHT_SHOULDER,
}


func _run_capture_sequence() -> void:
	var directory := OS.get_environment("MIMI_CAPTURE_DIR")
	DirAccess.make_dir_recursive_absolute(directory)
	var sequence := OS.get_environment("MIMI_CAPTURE_SEQUENCE")
	if sequence.is_empty():
		sequence = "shot:home"
	for raw_step in sequence.split(";"):
		var step := raw_step.strip_edges()
		if step.is_empty():
			continue
		if step.begins_with("shot:"):
			await _wait_frames(CAPTURE_FRAMES)
			await _wait_for_wipe()
			await RenderingServer.frame_post_draw
			var image := get_viewport().get_texture().get_image()
			image.save_png(directory.path_join(step.substr(5) + ".png"))
		elif step.begins_with("wait:"):
			await _wait_frames(int(step.substr(5)))
		elif CAPTURE_BUTTONS.has(step):
			var press := InputEventJoypadButton.new()
			press.device = 0
			press.button_index = CAPTURE_BUTTONS[step]
			press.pressed = true
			Input.parse_input_event(press)
			await _wait_frames(3)
			var release := InputEventJoypadButton.new()
			release.device = 0
			release.button_index = CAPTURE_BUTTONS[step]
			release.pressed = false
			Input.parse_input_event(release)
			await _wait_frames(3)
		else:
			push_warning("Unknown capture step: " + step)
	get_tree().quit()


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_for_wipe() -> void:
	if _wipe == null:
		return
	for i in 360:
		if not _wipe.visible:
			return
		await get_tree().process_frame


func get_ui_state() -> Dictionary:
	return {
		"wipe": _wipe,
		"game_surface": _game_surface,
		"home_backdrop_holder": _home_backdrop_holder,
		"post_process": _post_process,
		"ui_subviewport": _ui_subviewport,
		"current_screen": _current_screen,
		"screen_name": _screen_name,
		"ui_update_mode": _ui_update_mode,
		"ui_continuous": _ui_continuous,
		"ui_redraw_dirty": _ui_redraw_dirty,
		"ui_once_count": _ui_once_count,
		"ui_redraw_requests": _ui_redraw_requests,
		"ui_continuous_frames": _ui_continuous_frames,
		"game_source_texture": _game_source_texture,
		"game_geometry": _game_geometry,
		"effects_profile": _effects_profile,
		"effects_guard_mode": _effects_guard_mode,
		"debug_label": _debug_label,
		"wake_lock_on": _wake_lock_on,
		"back_guard_on": _back_guard_on,
		"update_available": _update_available,
	}
